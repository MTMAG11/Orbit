import Foundation

struct SteamGame: Hashable, Sendable {
    var appID: Int
    var name: String
    var installPath: String
    var isInstalled: Bool
    var isMacCompatible: Bool
    var lastPlayed: Date?
}

struct SteamAccount: Hashable, Sendable {
    var id: String
    var name: String
}

struct SteamService: Sendable {
    var root: URL = URL.applicationSupportDirectory.appending(path: "Steam")

    private static let tools: Set<Int> = [228980]

    func libraries() -> [URL] {
        let folders = VDF(contentsOf: root.appending(path: "steamapps/libraryfolders.vdf"))?["libraryfolders"]
        let listed = (folders?.children.values.compactMap { $0.string("path") } ?? []).map { URL(filePath: $0) }
        var seen = Set<String>()
        return ([root] + listed).filter { seen.insert($0.standardizedFileURL.path).inserted }
    }

    func games() -> [SteamGame] {
        var result: [Int: SteamGame] = [:]
        for library in libraries() {
            let apps = library.appending(path: "steamapps")
            let files = (try? FileManager.default.contentsOfDirectory(at: apps, includingPropertiesForKeys: nil)) ?? []
            for file in files where file.lastPathComponent.hasPrefix("appmanifest_") && file.pathExtension == "acf" {
                guard let state = VDF(contentsOf: file)?["AppState"],
                      let id = state.string("appid").flatMap(Int.init),
                      let name = state.string("name"),
                      let folder = state.string("installdir"), !folder.isEmpty,
                      !Self.tools.contains(id), !name.hasPrefix("Proton"), !name.hasPrefix("Steam Linux Runtime")
                else { continue }
                let install = apps.appending(path: "common/\(folder)").path
                let flags = state.string("StateFlags").flatMap(Int.init) ?? 0
                let played = state.string("LastPlayed").flatMap(Double.init).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
                result[id] = SteamGame(appID: id, name: name, installPath: install,
                                       isInstalled: flags & 4 != 0 && FileManager.default.fileExists(atPath: install),
                                       isMacCompatible: Self.containsMacApp(install), lastPlayed: played)
            }
        }
        return result.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func containsMacApp(_ folder: String) -> Bool {
        guard let items = FileManager.default.enumerator(at: URL(filePath: folder), includingPropertiesForKeys: nil) else { return false }
        for case let url as URL in items {
            if url.pathExtension == "app" { return true }
            if items.level >= 3 { items.skipDescendants() }
        }
        return false
    }

    /// Games the account has played that are not installed here.
    func playedGames(account: String, excluding installed: Set<Int>) -> [SteamGame] {
        guard let data = try? Data(contentsOf: root.appending(path: "appcache/appinfo.vdf")) else { return [] }
        let info = SteamAppInfoReader.read(data)
        let totals = playtime(account: account)
        let played = Set(totals.filter { $0.value.seconds > 0 }.keys)
        // Steam keeps artwork for what is in the library, which covers games never played.
        let cached = (try? FileManager.default.contentsOfDirectory(atPath: root.appending(path: "appcache/librarycache").path)) ?? []
        let owned = Set(cached.compactMap { Int($0) }).filter { info[$0]?.type.lowercased() == "game" }
        return played.union(owned).compactMap { id -> SteamGame? in
            guard !installed.contains(id), let app = info[id], app.isGame else { return nil }
            return SteamGame(appID: id, name: app.name, installPath: "", isInstalled: false,
                             isMacCompatible: app.runsOnMac, lastPlayed: totals[id]?.lastPlayed)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Where a game is installed now, or nil.
    func installFolder(appID: Int) -> String? {
        games().first { $0.appID == appID && $0.isInstalled }?.installPath
    }

    func accounts() -> [SteamAccount] {
        let users = VDF(contentsOf: root.appending(path: "config/loginusers.vdf"))?["users"] ?? VDF()
        var names: [String: String] = [:]
        for (id64, user) in users.children {
            // Account folders use the low 32 bits of the 64-bit Steam ID.
            guard let id = UInt64(id64) else { continue }
            names[String(id & 0xFFFF_FFFF)] = user.string("PersonaName")
        }
        let folders = (try? FileManager.default.contentsOfDirectory(atPath: root.appending(path: "userdata").path)) ?? []
        return folders.filter { $0 != "0" && UInt64($0) != nil }.sorted().map {
            SteamAccount(id: $0, name: names[$0] ?? "Account \($0)")
        }
    }

    /// The account that signed in last, as a folder name under `userdata`.
    func signedInAccount() -> String? {
        let users = VDF(contentsOf: root.appending(path: "config/loginusers.vdf"))?["users"] ?? VDF()
        let latest = users.children.max { a, b in
            (a.value.string("Timestamp").flatMap(Double.init) ?? 0) < (b.value.string("Timestamp").flatMap(Double.init) ?? 0)
        }
        return latest.flatMap { UInt64($0.key) }.map { String($0 & 0xFFFF_FFFF) }
    }

    /// Totals are stored per account, in minutes. Manifests do not carry them.
    func playtime(account: String) -> [Int: (seconds: TimeInterval, lastPlayed: Date?)] {
        let file = root.appending(path: "userdata/\(account)/config/localconfig.vdf")
        guard let config = VDF(contentsOf: file) else { return [:] }
        var result: [Int: (TimeInterval, Date?)] = [:]
        for (key, app) in config["UserLocalConfigStore", "Software", "Valve", "Steam", "apps"].children {
            guard let id = Int(key) else { continue }
            let minutes = app.string("Playtime").flatMap(Double.init) ?? 0
            let played = app.string("LastPlayed").flatMap(Double.init).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
            if minutes > 0 || played != nil { result[id] = (minutes * 60, played) }
        }
        return result
    }
}
