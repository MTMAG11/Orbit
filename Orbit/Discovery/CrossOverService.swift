import Foundation

/// CrossOver support, following its documented bottle layout. Not verified against an installation.
struct CrossOverService: Sendable {
    var bottlesFolder: URL = URL.applicationSupportDirectory.appending(path: "CrossOver/Bottles")
    var appPath = "/Applications/CrossOver.app"

    var wine: URL { URL(filePath: appPath).appending(path: "Contents/SharedSupport/CrossOver/bin/wine") }

    struct Program: Equatable, Sendable {
        var url: URL
        /// Starts another program, which is the one that should be timed.
        var isLauncher: Bool
    }

    /// Wine's own processes, which run in every bottle and are never the game.
    static let helperPrograms: Set = [
        "wineserver", "services.exe", "explorer.exe", "winedevice.exe", "plugplay.exe", "rpcss.exe", "svchost.exe",
        "conhost.exe", "cmd.exe", "start.exe", "winewrapper.exe", "wineboot.exe", "winemenubuilder.exe", "rundll32.exe",
        "tabtip.exe", "winedbg.exe",
    ]

    private static let unwanted = [
        "unins", "setup", "install", "redist", "vcredist", "vc_redist", "dxsetup", "directx", "dotnet", "crashhandler",
        "crashpad", "crashreport", "helper", "updater", "update.exe", "activation", "cleanup", "benchmark",
        "iexplore", "wmplayer", "wordpad", "notepad",
    ]

    static func isUtility(_ fileName: String) -> Bool {
        let name = fileName.lowercased()
        return helperPrograms.contains(name) || unwanted.contains(where: name.contains)
    }

    /// The last part of a Windows or Mac path, lower-cased.
    static func programName(_ path: String) -> String {
        String(path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last ?? "").lowercased()
    }

    /// Whether a process's command line shows it running `program`. Only the first .exe named is
    /// what the process runs; a later one is being passed to a wrapper.
    static func runs(_ program: String, arguments: [String]) -> Bool {
        guard let running = arguments.prefix(3).first(where: { $0.lowercased().hasSuffix(".exe") }) else { return false }
        let name = programName(running)
        return name == programName(program) && !helperPrograms.contains(name)
    }

    func bottles() -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(at: bottlesFolder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        return items.filter { FileManager.default.fileExists(atPath: $0.appending(path: "drive_c").path) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Programs installed in a bottle, without installers and helpers.
    func programs(bottle: URL) -> [Program] {
        var result: [Program] = []
        for folder in ["drive_c/Program Files", "drive_c/Program Files (x86)", "drive_c/GOG Games"] {
            guard let items = FileManager.default.enumerator(at: bottle.appending(path: folder), includingPropertiesForKeys: nil, options: .skipsHiddenFiles) else { continue }
            for case let url as URL in items {
                let name = url.lastPathComponent.lowercased()
                if items.level >= 4 || ["common files", "internet explorer", "windows nt", "_commonredist", "redist"].contains(name) {
                    items.skipDescendants()
                }
                guard url.pathExtension.lowercased() == "exe", !Self.isUtility(name) else { continue }
                result.append(Program(url: url, isLauncher: name.contains("launcher")))
            }
        }
        // Likely games first, so the limit cuts launchers before games.
        return Array(result.sorted { ($0.isLauncher ? 1 : 0, $0.url.path) < ($1.isLauncher ? 1 : 0, $1.url.path) }.prefix(60))
    }
}
