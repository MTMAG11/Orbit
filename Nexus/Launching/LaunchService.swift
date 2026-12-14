import AppKit

enum LaunchError: LocalizedError, Equatable {
    case missingApp(String)
    case notAnApp(String)
    case missingROM(String)
    case missingPath(variable: String, path: String)
    case badVariable(String)
    case missingSteam
    case notInstalled(String)
    case missingCrossOver
    case missingBottle(String)
    case missingProgram(String)
    case system(String)

    var errorDescription: String? {
        switch self {
        case .missingApp(let path): "The application was not found:\n\(path)"
        case .notAnApp(let path): "This is not a runnable Mac app:\n\(path)"
        case .missingROM(let path): "The ROM file was not found:\n\(path)"
        case .missingPath(let variable, let path): "\(variable) points to something that does not exist:\n\(path)"
        case .badVariable(let key): "“\(key)” is not a valid environment variable name."
        case .missingSteam: "Steam is not installed."
        case .notInstalled: "The game is not installed. Install it in Steam first."
        case .missingCrossOver: "CrossOver was not found in Applications."
        case .missingBottle(let path): "The CrossOver bottle was not found:\n\(path)"
        case .missingProgram(let path): "The Windows program was not found:\n\(path)"
        case .system(let message): "macOS could not start the game: \(message)"
        }
    }
}

struct LaunchedGame: Sendable {
    var pid: Int32
    var bundlePath: String
    var engineName: String?
    var matchArgument: String?
    var appearBy: Date?
}

/// Starts a profile's game. Original apps are never modified.
@MainActor
struct LaunchService {
    nonisolated static let engineName = "dmhost"

    static func validate(_ profile: LaunchProfile) throws {
        let files = FileManager.default
        let app: String
        switch profile.target {
        case .appBundle(let path):
            app = path
        case .ryujinx(let emulator, let rom):
            app = emulator
            guard files.fileExists(atPath: rom) else { throw LaunchError.missingROM(rom) }
        case .steam(let id, let install):
            guard NSWorkspace.shared.urlForApplication(toOpen: steamURL(id)) != nil else { throw LaunchError.missingSteam }
            guard steamFolder(appID: id, stored: install) != nil else { throw LaunchError.notInstalled(profile.name) }
            return
        case .epic(_, let install):
            guard files.fileExists(atPath: install) else { throw LaunchError.missingApp(install) }
            return
        case .crossover(let bottle, let executable):
            guard files.isExecutableFile(atPath: CrossOverService().wine.path) else { throw LaunchError.missingCrossOver }
            guard files.fileExists(atPath: bottle) else { throw LaunchError.missingBottle(bottle) }
            guard files.fileExists(atPath: executable) else { throw LaunchError.missingProgram(executable) }
            return
        }
        guard files.fileExists(atPath: app) else { throw LaunchError.missingApp(app) }
        guard Bundle(url: URL(filePath: app))?.executableURL != nil else { throw LaunchError.notAnApp(app) }

        for variable in profile.environment where variable.isEnabled {
            guard EnvVar.isValidKey(variable.key) else { throw LaunchError.badVariable(variable.key) }
            guard variable.isPathList else { continue }
            for path in variable.value.split(separator: ":").map(String.init) where !files.fileExists(atPath: path) {
                throw LaunchError.missingPath(variable: variable.key, path: path)
            }
        }
    }

    /// The stored folder, or wherever Steam has put the game since it was imported.
    static func steamFolder(appID: Int, stored: String) -> String? {
        if !stored.isEmpty && FileManager.default.fileExists(atPath: stored) { return stored }
        return SteamService().installFolder(appID: appID)
    }

    /// Steam still has to run, but its windows are kept out of the way.
    static func startInBackground(_ appID: Int) async throws {
        let workspace = NSWorkspace.shared
        guard let steam = workspace.urlForApplication(toOpen: steamURL(appID)) else { throw LaunchError.missingSteam }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: "com.valvesoftware.steam").first
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.hides = running == nil
        // Only read when Steam is starting: go to the menu bar without opening its window.
        configuration.arguments = ["-silent"]
        do {
            _ = try await workspace.open([steamURL(appID)], withApplicationAt: steam, configuration: configuration)
        } catch {
            throw LaunchError.system(error.localizedDescription)
        }
        running?.hide()
    }

    static func steamInstallURL(_ appID: Int) -> URL { URL(string: "steam://install/\(appID)")! }

    static func steamURL(_ appID: Int) -> URL { URL(string: "steam://run/\(appID)")! }

    /// How long Steam or CrossOver may take, including updates.
    static let startupAllowance: TimeInterval = 5 * 60

    nonisolated static func environment(for profile: LaunchProfile) -> [String: String] {
        profile.environment.filter(\.isEnabled).reduce(into: [:]) { $0[$1.key] = $1.value }
    }

    /// A launched app inherits our environment, so anything a profile could set is removed first.
    static func scrubEnvironment(keys: some Sequence<String>) {
        let inherited = ProcessInfo.processInfo.environment.keys.filter { $0.hasPrefix("DM_") }
        for key in Set(keys).union(inherited) where !["HOME", "PATH", "USER", "TMPDIR"].contains(key) {
            unsetenv(key)
        }
    }

    func launch(_ profile: LaunchProfile) async throws -> LaunchedGame {
        try Self.validate(profile)

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.activates = true
        configuration.environment = Self.environment(for: profile)

        let bundlePath: String
        switch profile.target {
        case .appBundle(let path):
            bundlePath = path
        case .ryujinx(let emulator, let rom):
            bundlePath = emulator
            configuration.arguments = [rom]
        case .steam(let id, let install):
            // Steam itself is never tracked; only processes running from the game's folder are.
            try await Self.startInBackground(id)
            let folder = Self.steamFolder(appID: id, stored: install) ?? install
            return LaunchedGame(pid: 0, bundlePath: folder, engineName: nil,
                                appearBy: .now.addingTimeInterval(Self.startupAllowance))
        case .epic(let id, let install):
            guard let url = LauncherLibraries.epicURL(id), NSWorkspace.shared.urlForApplication(toOpen: url) != nil else {
                throw LaunchError.system("The Epic Games Launcher is not installed.")
            }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            do {
                _ = try await NSWorkspace.shared.open(url, configuration: configuration)
            } catch {
                throw LaunchError.system(error.localizedDescription)
            }
            return LaunchedGame(pid: 0, bundlePath: install, engineName: nil,
                                appearBy: .now.addingTimeInterval(Self.startupAllowance))
        case .crossover(let bottle, let executable):
            let process = Process()
            process.executableURL = CrossOverService().wine
            let folder = URL(filePath: bottle)
            process.arguments = ["--bottle", folder.lastPathComponent, executable]
            var environment = ProcessInfo.processInfo.environment
            environment["CX_BOTTLE_PATH"] = folder.deletingLastPathComponent().path
            environment.merge(Self.environment(for: profile)) { _, new in new }
            process.environment = environment
            do {
                try process.run()
            } catch {
                throw LaunchError.system(error.localizedDescription)
            }
            return LaunchedGame(pid: process.processIdentifier, bundlePath: bottle, engineName: nil,
                                matchArgument: profile.processName.flatMap { $0.isEmpty ? nil : $0 }
                                    ?? URL(filePath: executable).lastPathComponent,
                                appearBy: .now.addingTimeInterval(Self.startupAllowance))
        }

        do {
            let app = try await NSWorkspace.shared.openApplication(at: URL(filePath: bundlePath), configuration: configuration)
            let engine = URL(filePath: bundlePath).appending(path: "Contents/MacOS/\(Self.engineName)")
            return LaunchedGame(
                pid: app.processIdentifier,
                bundlePath: bundlePath,
                engineName: FileManager.default.fileExists(atPath: engine.path) ? Self.engineName : nil
            )
        } catch {
            throw LaunchError.system(error.localizedDescription)
        }
    }
}
