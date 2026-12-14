import Foundation

/// Something found on the Mac that could become a library profile.
struct Candidate: Identifiable, Sendable {
    var platform: Platform
    var gameTitle: String
    var profileName: String
    var titleID: String?
    var target: LaunchTarget
    var environment: [EnvVar] = []
    var isModded = false
    var playtime: ImportSource?
    var note: String?
    /// Why it cannot be imported.
    var problem: String?

    var id: String { GameDiscovery.identity(target: target, environment: environment) }
}

enum CandidateStatus: Equatable, Sendable {
    case new
    /// Another version or mod of a game already in the library.
    case newProfile(gameID: UUID, title: String)
    case inLibrary(profileID: UUID)
    case removed(profileID: UUID)
}

struct DiscoveryPaths: Sendable {
    var nxnative = NxnativeService()
    var ryujinxApp = LaunchTarget.defaultRyujinxPath
    var ryujinxData: URL
    var steam = SteamService()
    var crossOver = CrossOverService()
    var appFolders: [URL] = [URL(filePath: "/Applications"), URL.homeDirectory.appending(path: "Applications")]
    /// Folders the user added; every app in them is offered.
    var extraFolders: [URL] = []

    init(settings: AppSettings) {
        ryujinxApp = settings.ryujinxAppPath
        ryujinxData = settings.ryujinxDataPath.map { URL(filePath: $0) }
            ?? RyujinxService.defaultDataFolder(appPath: settings.ryujinxAppPath)
        extraFolders = settings.appFolders.map { URL(filePath: $0) }
    }
}

enum GameDiscovery {
    // MARK: - Identity

    /// Stable across scans, so nothing is imported twice.
    static func identity(target: LaunchTarget, environment: [EnvVar]) -> String {
        func path(_ value: String) -> String { URL(filePath: value).resolvingSymlinksInPath().path }
        switch target {
        case .appBundle(let app):
            let overlay = environment.filter { $0.isEnabled && $0.key == "DM_ROMFS_OVERLAY" }
                .flatMap { $0.value.split(separator: ":").map { path(String($0)) } }
                .sorted()
            return "app:\(path(app))|\(overlay.joined(separator: ":"))"
        case .ryujinx(_, let rom):
            return "ryujinx:\(RyujinxService.titleID(inFileName: (rom as NSString).lastPathComponent) ?? path(rom))"
        case .steam(let id, _):
            return "steam:\(id)"
        case .crossover(let bottle, let executable):
            return "crossover:\(path(bottle))|\(path(executable))"
        }
    }

    static func normalized(_ title: String) -> String {
        title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .filter { $0.isLetter || $0.isNumber }
    }

    private static func titleIDs(of game: Game) -> [String] {
        var ids = game.titleID.map { [$0] } ?? []
        for profile in game.profiles {
            switch profile.target {
            case .appBundle(let path): if let id = NxnativeService.titleID(appPath: path) { ids.append(id) }
            case .ryujinx(_, let rom): if let id = RyujinxService.titleID(inFileName: (rom as NSString).lastPathComponent) { ids.append(id) }
            default: break
            }
        }
        return ids
    }

    static func status(of candidate: Candidate, in games: [Game]) -> CandidateStatus {
        for game in games {
            if let profile = game.profiles.first(where: { identity(target: $0.target, environment: $0.environment) == candidate.id }) {
                return game.archivedAt == nil && profile.archivedAt == nil ? .inLibrary(profileID: profile.id) : .removed(profileID: profile.id)
            }
        }
        let related = games.filter { $0.archivedAt == nil }.first { game in
            if let id = candidate.titleID, titleIDs(of: game).contains(id) { return true }
            return normalized(game.title) == normalized(candidate.gameTitle)
        }
        return related.map { .newProfile(gameID: $0.id, title: $0.title) } ?? .new
    }

    // MARK: - Scanning

    static func nxnative(_ service: NxnativeService) -> [Candidate] {
        service.apps().flatMap { app -> [Candidate] in
            let base = Candidate(platform: .nxnative, gameTitle: app.name, profileName: "Stock", titleID: app.titleID, target: .appBundle(path: app.path))
            let mods = app.titleID.map(service.mods) ?? []
            return [base] + mods.map { mod in
                var candidate = base
                candidate.profileName = mod.name
                candidate.isModded = true
                candidate.environment = [EnvVar(key: "DM_ROMFS_OVERLAY", value: mod.overlay, isPathList: true)]
                candidate.note = "Mod folder. Check it is one you want."
                return candidate
            }
        }
    }

    static func ryujinx(_ service: RyujinxService, appPath: String) -> [Candidate] {
        var records = service.records()
        var result: [Candidate] = []

        for rom in service.roms() {
            let record = rom.titleID.flatMap { records[$0] }
                ?? records.values.first { normalized($0.name) == normalized(rom.name) }
            if let record { records[record.titleID] = nil }
            let title = record.map(\.name).flatMap { $0.isEmpty ? nil : $0 } ?? rom.name
            var candidate = Candidate(platform: .ryujinx, gameTitle: title, profileName: "Ryujinx",
                                      titleID: record?.titleID ?? rom.titleID, target: .ryujinx(emulatorPath: appPath, romPath: rom.path))
            if let record, record.seconds > 0 || record.lastPlayed != nil {
                candidate.playtime = ImportSource(platform: .ryujinx, externalID: record.titleID,
                                                  totalSeconds: record.seconds, lastPlayed: record.lastPlayed)
            }
            result.append(candidate)
        }
        // Played games whose file is no longer in a game folder.
        for record in records.values where record.seconds > 0 {
            var candidate = Candidate(platform: .ryujinx, gameTitle: record.name, profileName: "Ryujinx", titleID: record.titleID,
                                      target: .ryujinx(emulatorPath: appPath, romPath: "[\(record.titleID)]"))
            candidate.problem = "No ROM file found in Ryujinx's game folders"
            result.append(candidate)
        }
        return result
    }

    static func steam(_ service: SteamService, account: String?) -> [Candidate] {
        let totals = account.map(service.playtime) ?? [:]
        let installed = service.games()
        let others = account.map { service.playedGames(account: $0, excluding: Set(installed.map(\.appID))) } ?? []
        return (installed + others).map { game in
            var candidate = Candidate(platform: .steam, gameTitle: game.name, profileName: "Steam",
                                      target: .steam(appID: game.appID, installPath: game.installPath))
            let total = totals[game.appID]
            let played = total?.lastPlayed ?? game.lastPlayed
            if total != nil || played != nil {
                candidate.playtime = ImportSource(platform: .steam, externalID: String(game.appID), account: account ?? "",
                                                  totalSeconds: total?.seconds ?? 0, lastPlayed: played)
            }
            if !game.isInstalled {
                candidate.note = game.isMacCompatible ? "Not installed" : "Not installed · no Mac version found"
            } else if !game.isMacCompatible {
                candidate.note = "No Mac app in its folder"
            }
            return candidate
        }
    }

    /// Steam puts small launcher apps in ~/Applications; they are the Steam games again.
    static func isSteamShortcut(_ app: URL) -> Bool {
        guard let script = try? String(contentsOf: app.appending(path: "Contents/MacOS/run.sh"), encoding: .utf8) else { return false }
        return script.contains("steam://run")
    }

    static func macApps(folders: [URL], extraFolders: [URL], excluding: String) -> [Candidate] {
        let skipped: Set = ["com.valvesoftware.steam", "org.ryujinx.Ryujinx", "local.nexus.app", "com.codeweavers.CrossOver"]
        var result: [Candidate] = []
        var seen = Set<String>()
        for (folder, takeAll) in extraFolders.map({ ($0, true) }) + folders.map({ ($0, false) }) {
            guard let items = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) else { continue }
            for case let url as URL in items {
                if items.level >= 3 { items.skipDescendants() }
                guard url.pathExtension == "app" else { continue }
                items.skipDescendants()
                let path = url.path
                guard !path.hasPrefix(excluding + "/"), !isSteamShortcut(url), seen.insert(path).inserted else { continue }
                let info = NxnativeService.info(appPath: path)
                let bundleID = info["CFBundleIdentifier"] as? String ?? ""
                let category = info["LSApplicationCategoryType"] as? String ?? ""
                guard !skipped.contains(bundleID), takeAll || category.hasSuffix("games") else { continue }
                let name = info["CFBundleDisplayName"] as? String ?? info["CFBundleName"] as? String ?? url.deletingPathExtension().lastPathComponent
                result.append(Candidate(platform: .mac, gameTitle: name, profileName: "Mac", target: .appBundle(path: path)))
            }
        }
        return result.sorted { $0.gameTitle.localizedStandardCompare($1.gameTitle) == .orderedAscending }
    }

    static func crossOver(_ service: CrossOverService) -> [Candidate] {
        service.bottles().flatMap { bottle in
            service.executables(bottle: bottle).map { exe in
                var candidate = Candidate(platform: .crossover, gameTitle: exe.deletingPathExtension().lastPathComponent,
                                          profileName: "CrossOver", target: .crossover(bottlePath: bottle.path, executable: exe.path))
                candidate.note = "Bottle: \(bottle.lastPathComponent)"
                return candidate
            }
        }
    }

    static func scan(_ paths: DiscoveryPaths, steamAccount: String?) -> [Candidate] {
        let all = nxnative(paths.nxnative)
            + ryujinx(RyujinxService(dataFolder: paths.ryujinxData), appPath: paths.ryujinxApp)
            + steam(paths.steam, account: steamAccount)
            + macApps(folders: paths.appFolders, extraFolders: paths.extraFolders, excluding: paths.nxnative.root.path)
            + crossOver(paths.crossOver)
        return merged(all)
    }

    /// The same game installed twice is listed once, with the other copy noted.
    static func merged(_ candidates: [Candidate]) -> [Candidate] {
        var result: [Candidate] = []
        var index: [String: Int] = [:]
        for candidate in candidates {
            if let existing = index[candidate.id] {
                if case .ryujinx(_, let other) = candidate.target {
                    result[existing].note = "Also at \(other)"
                }
            } else {
                index[candidate.id] = result.count
                result.append(candidate)
            }
        }
        return result
    }
}

extension GameLibraryManager {
    /// Adds the chosen candidates. Running it again with the same choices changes nothing.
    @discardableResult
    func importCandidates(_ candidates: [Candidate]) -> [UUID] {
        guard !candidates.isEmpty else { return [] }
        var touched: [UUID] = []
        batch("import") { importEach(candidates, &touched) }
        return touched
    }

    private func importEach(_ candidates: [Candidate], _ touched: inout [UUID]) {
        for candidate in candidates where candidate.problem == nil {
            var profile = LaunchProfile(name: candidate.profileName, platformLabel: candidate.platform.label,
                                        isModded: candidate.isModded, target: candidate.target, environment: candidate.environment)
            var profileID = profile.id
            switch GameDiscovery.status(of: candidate, in: games) {
            case .inLibrary(let existing):
                profileID = existing
            case .removed(let existing):
                restore(profileID: existing)
                profileID = existing
            case .newProfile(let gameID, _):
                guard var game = games.first(where: { $0.id == gameID }) else { continue }
                game.titleID = game.titleID ?? candidate.titleID
                upsert(profile, in: game)
                touched.append(profileID)
            case .new:
                var game = Game(title: candidate.gameTitle)
                game.titleID = candidate.titleID
                profile.sortIndex = 0
                upsert(profile, in: game)
                touched.append(profileID)
            }
            if let playtime = candidate.playtime { importPlaytime(playtime, profileID: profileID) }
        }
    }
}
