import Foundation

/// What other game launchers leave on disk about installed games. Everything here only reads.
enum LauncherLibraries {
    struct EpicGame: Equatable, Sendable {
        var name: String
        /// namespace:item:app, as the launcher's own links use.
        var appID: String
        var installPath: String
    }

    static var epicManifests: URL {
        URL.applicationSupportDirectory.appending(path: "Epic/EpicGamesLauncher/Data/Manifests")
    }

    /// Apps that only lead to games. They are listed apart, never as games.
    static let launchers: Set<String> = [
        "com.epicgames.eglv2", "com.epicgames.epicgameslauncher", "com.gog.galaxy", "net.battle.app",
        "com.blizzard.bnetlauncher", "com.nvidia.gfnpc.mall", "org.openemu.openemu", "org.dolphin-emu.dolphin",
        "org.prismlauncher.prismlauncher", "com.yuzu-emu.yuzu", "com.heroicgameslauncher.hgl", "com.libretro.retroarch",
        "com.ubisoft.uplay", "com.microsoft.xbox", "info.cemu.cemu", "org.ppsspp.ppsspp",
    ]

    static func isLauncher(bundleID: String) -> Bool { launchers.contains(bundleID.lowercased()) }

    /// The store that published or installed a Mac app, when its files say so.
    static func store(app: URL, bundleID: String) -> Platform? {
        if gogName(app: app) != nil { return .gog }
        let id = bundleID.lowercased()
        if id.contains("blizzard") { return .battlenet }
        if id.contains("gaijin") { return .gaijin }
        return nil
    }

    /// GOG puts a `goggame-<id>.info` file inside the games it installs.
    static func gogName(app: URL) -> String? {
        let resources = app.appending(path: "Contents/Resources")
        let files = (try? FileManager.default.contentsOfDirectory(atPath: resources.path)) ?? []
        guard let file = files.first(where: { $0.hasPrefix("goggame-") && $0.hasSuffix(".info") }),
              let data = try? Data(contentsOf: resources.appending(path: file)),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let name = json["name"] as? String, !name.isEmpty else { return nil }
        return name
    }

    static func epicGames(manifests: URL = epicManifests) -> [EpicGame] {
        let files = (try? FileManager.default.contentsOfDirectory(at: manifests, includingPropertiesForKeys: nil)) ?? []
        let games = files.filter { $0.pathExtension == "item" }.compactMap { file -> EpicGame? in
            guard let data = try? Data(contentsOf: file),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let name = json["DisplayName"] as? String, let folder = json["InstallLocation"] as? String,
                  let namespace = json["CatalogNamespace"] as? String, let item = json["CatalogItemId"] as? String,
                  let app = json["AppName"] as? String,
                  json["bIsIncompleteInstall"] as? Bool != true,
                  (json["AppCategories"] as? [String])?.contains("games") != false,
                  FileManager.default.fileExists(atPath: folder) else { return nil }
            return EpicGame(name: name, appID: "\(namespace):\(item):\(app)", installPath: folder)
        }
        return games.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func epicURL(_ appID: String) -> URL? {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_.")
        guard let encoded = appID.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: "com.epicgames.launcher://apps/\(encoded)?action=launch&silent=true")
    }
}
