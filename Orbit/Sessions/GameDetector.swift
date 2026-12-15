import Foundation

/// Recognises a library game that was started outside Orbit.
struct GameDetector: Sendable {
    struct Match: Sendable {
        var entry: LibraryEntry
        var processes: [ProcessSnapshot]
        var bundlePath: String
        var engineName: String?
        var matchArgument: String?
    }

    var arguments: @Sendable (Int32) -> [String] = { ProcessTable.arguments(pid: $0) }
    var environment: @Sendable (Int32) -> [String: String] = { ProcessTable.environment(pid: $0) }

    /// Looks at the app in front and what started it, so a game counts only once it is being used.
    func match(entries: [LibraryEntry], frontmost: Int32, processes: [ProcessSnapshot]) -> Match? {
        let byPID = Dictionary(processes.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        var next = byPID[frontmost]
        var seen = Set<Int32>()
        while let process = next, process.pid > 1, seen.insert(process.pid).inserted {
            if let match = match(entries: entries, process: process) { return match }
            next = byPID[process.parent]
        }
        return nil
    }

    private func match(entries: [LibraryEntry], process: ProcessSnapshot) -> Match? {
        let name = URL(filePath: process.path).lastPathComponent
        var commandLine: [String]?
        func args() -> [String] {
            if commandLine == nil { commandLine = arguments(process.pid) }
            return commandLine ?? []
        }
        func resolved(_ path: String) -> String { URL(filePath: path).resolvingSymlinksInPath().path }
        // Both sides, because macOS names some folders two ways.
        let location = resolved(process.path)
        func inside(_ folder: String) -> Bool { location.hasPrefix(resolved(folder) + "/") }

        let found: [Match] = entries.compactMap { entry in
            var match = Match(entry: entry, processes: [process], bundlePath: "")
            switch entry.profile.target {
            case .appBundle(let path):
                guard inside(path), !GameTracker.isCrashReporter(name) else { return nil }
                // An nxnative app's own window is its settings; only the engine is the game.
                if entry.profile.platform == .nxnative {
                    guard name == LaunchService.engineName else { return nil }
                    match.engineName = LaunchService.engineName
                }
                match.bundlePath = path
            case .steam(_, let install):
                guard !install.isEmpty, inside(install), !GameTracker.isCrashReporter(name) else { return nil }
                match.bundlePath = install
            case .epic(_, let install):
                guard inside(install), !GameTracker.isCrashReporter(name) else { return nil }
                match.bundlePath = install
            case .ryujinx(let emulator, let rom):
                // Only a ROM on the command line says which game an emulator is running.
                guard inside(emulator), args().dropFirst().contains(where: { resolved($0) == resolved(rom) }) else { return nil }
                match.bundlePath = emulator
            case .crossover(let bottle, let executable):
                let program = entry.profile.processName.flatMap { $0.isEmpty ? nil : $0 }
                    ?? URL(filePath: executable).lastPathComponent
                guard name.hasPrefix("wine"), CrossOverService.runs(program, arguments: args()) else { return nil }
                match.bundlePath = bottle
                match.matchArgument = program
            }
            return match
        }

        // Two games that look alike cannot be told apart, and a wrong guess is worse than none.
        guard let first = found.first, found.allSatisfy({ $0.entry.game.id == first.entry.game.id }) else { return nil }
        guard found.count > 1 else { return first }
        // Mods of one app differ by the folders they overlay.
        let running = overlay(environment(process.pid)["DM_ROMFS_OVERLAY"])
        return found.first { overlay(LaunchService.environment(for: $0.entry.profile)["DM_ROMFS_OVERLAY"]) == running }
            ?? found.first { !$0.entry.profile.isModded } ?? first
    }

    private func overlay(_ value: String?) -> Set<String> {
        Set((value ?? "").split(separator: ":").map { URL(filePath: String($0)).resolvingSymlinksInPath().path })
    }
}
