import Foundation

/// Looks for games among installed apps. Reads bundle contents; never runs anything.
struct MacAppScanner: Sendable {
    struct App: Equatable, Sendable {
        var path: String
        var name: String
        /// Why it looks like a game, or nil if nothing says it is one.
        var reason: String?
        var store: Platform?
        var isLauncher = false
    }

    private static let skipped: Set = [
        "com.valvesoftware.steam", "org.ryujinx.Ryujinx", "local.orbit.app", "local.nexus.app", "com.codeweavers.CrossOver",
    ]

    var folders: [URL]
    /// Folders the user added; everything in them is offered.
    var extraFolders: [URL] = []
    /// Offer apps with no sign of being a game as well.
    var includeEverything = false
    /// Apps inside these folders belong to another source.
    var excluding: [String] = []

    /// Signs left in a bundle by common game engines and libraries.
    static func gameSign(in app: URL) -> String? {
        let files = FileManager.default
        func has(_ path: String) -> Bool { files.fileExists(atPath: app.appending(path: path).path) }
        func names(_ path: String) -> [String] {
            ((try? files.contentsOfDirectory(atPath: app.appending(path: path).path)) ?? []).map { $0.lowercased() }
        }
        let frameworks = names("Contents/Frameworks")
        let resources = names("Contents/Resources")
        let programs = names("Contents/MacOS")

        if frameworks.contains("unityplayer.dylib") || has("Contents/Resources/Data/Managed") || has("Contents/Resources/Data/globalgamemanagers") {
            return "Unity game"
        }
        if has("Contents/UE4") || has("Contents/UE") { return "Unreal game" }
        if (resources + programs).contains(where: { $0.hasSuffix(".pck") }) { return "Godot game" }
        if resources.contains(where: { $0.hasSuffix(".love") }) { return "LÖVE game" }
        if resources.contains("game.ios") { return "GameMaker game" }
        if (frameworks + programs).contains(where: { $0.hasPrefix("libsteam_api") }) { return "Uses Steam" }
        if (programs + resources).contains(where: { $0 == "fna.dll" || $0 == "monogame.framework.dll" }) { return "FNA or MonoGame" }
        return nil
    }

    /// Steam puts small launcher apps in ~/Applications; they are the Steam games again.
    static func isSteamShortcut(_ app: URL) -> Bool {
        guard let script = try? String(contentsOf: app.appending(path: "Contents/MacOS/run.sh"), encoding: .utf8) else { return false }
        return script.contains("steam://run")
    }

    func scan() -> [App] {
        var result: [App] = []
        var seen = Set<String>()
        for (folder, takeAll) in extraFolders.map({ ($0, true) }) + folders.map({ ($0, false) }) {
            // A folder that cannot be read is passed over.
            guard let items = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) else { continue }
            for case let url as URL in items {
                if items.level >= 3 { items.skipDescendants() }
                guard url.pathExtension == "app" else { continue }
                items.skipDescendants()
                let path = url.path
                // nxnative ports are found by their own reader.
                guard !excluding.contains(where: { path.hasPrefix($0 + "/") }), !Self.isSteamShortcut(url),
                      NxnativeService.titleID(appPath: path) == nil,
                      seen.insert(url.resolvingSymlinksInPath().path).inserted else { continue }
                let info = NxnativeService.info(appPath: path)
                let bundleID = info["CFBundleIdentifier"] as? String ?? ""
                guard !Self.skipped.contains(bundleID) else { continue }

                let category = info["LSApplicationCategoryType"] as? String ?? ""
                let isLauncher = LauncherLibraries.isLauncher(bundleID: bundleID)
                let store = isLauncher ? nil : LauncherLibraries.store(app: url, bundleID: bundleID)
                var reason = category.hasSuffix("games") ? "Listed as a game" : Self.gameSign(in: url)
                if let store { reason = "Installed from \(store.label)" }
                if isLauncher { reason = "Opens games, but is not one itself" }
                guard reason != nil || takeAll || (includeEverything && !bundleID.hasPrefix("com.apple.")) else { continue }
                let name = LauncherLibraries.gogName(app: url)
                    ?? info["CFBundleDisplayName"] as? String ?? info["CFBundleName"] as? String
                    ?? url.deletingPathExtension().lastPathComponent
                result.append(App(path: path, name: name, reason: reason, store: store, isLauncher: isLauncher))
            }
        }
        return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
