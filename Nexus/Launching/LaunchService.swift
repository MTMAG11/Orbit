import AppKit

enum LaunchError: LocalizedError, Equatable {
    case missingApp(String)
    case notAnApp(String)
    case missingROM(String)
    case missingPath(variable: String, path: String)
    case badVariable(String)
    case system(String)

    var errorDescription: String? {
        switch self {
        case .missingApp(let path): "The application was not found:\n\(path)"
        case .notAnApp(let path): "This is not a runnable Mac app:\n\(path)"
        case .missingROM(let path): "The ROM file was not found:\n\(path)"
        case .missingPath(let variable, let path): "\(variable) points to something that does not exist:\n\(path)"
        case .badVariable(let key): "“\(key)” is not a valid environment variable name."
        case .system(let message): "macOS could not start the game: \(message)"
        }
    }
}

struct LaunchedGame: Sendable {
    var pid: Int32
    var bundlePath: String
    var engineName: String?
}

/// Starts a profile's game. Original apps are never modified.
@MainActor
struct LaunchService {
    static let engineName = "dmhost"

    static func validate(_ profile: LaunchProfile) throws {
        let files = FileManager.default
        let app: String
        switch profile.target {
        case .appBundle(let path):
            app = path
        case .ryujinx(let emulator, let rom):
            app = emulator
            guard files.fileExists(atPath: rom) else { throw LaunchError.missingROM(rom) }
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

    static func environment(for profile: LaunchProfile) -> [String: String] {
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
