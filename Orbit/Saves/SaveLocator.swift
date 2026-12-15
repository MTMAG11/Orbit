import Foundation

/// The files that make up one game's save on one platform.
struct SaveSet: Hashable, Sendable, Identifiable {
    var platform: Platform
    var root: URL
    /// Top-level entries of `root` that belong to the save.
    var items: [String]
    var isUserChosen = false

    var id: String { "\(platform.rawValue)|\(root.path)" }
}

struct SaveLocator: Sendable {
    var nxnativeData: URL = URL.applicationSupportDirectory.appending(path: "nxnative")
    var ryujinx: RyujinxService

    /// nxnative keeps every user slot in one folder per title: save, save_user2 and their work copies.
    static func isNxnativeSaveItem(_ name: String) -> Bool {
        name.wholeMatch(of: /save(_user\d+)?(\.work)?|save\.users/) != nil
    }

    static func contents(of folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0 != ".DS_Store" && !$0.hasPrefix(".orbit-restore-") }.sorted()
    }

    static func titleID(of game: Game) -> String? {
        if let id = game.titleID { return id }
        for profile in game.profiles {
            switch profile.target {
            case .appBundle(let path): if let id = NxnativeService.titleID(appPath: path) { return id }
            case .ryujinx(_, let rom): if let id = RyujinxService.titleID(inFileName: (rom as NSString).lastPathComponent) { return id }
            default: break
            }
        }
        return nil
    }

    /// Profiles of one game share these: saves belong to the game, not to a profile.
    func saveSets(for game: Game) -> [SaveSet] {
        var platforms: [Platform] = []
        for profile in game.activeProfiles where !platforms.contains(profile.platform) { platforms.append(profile.platform) }
        let titleID = Self.titleID(of: game)

        return platforms.compactMap { platform in
            if let chosen = game.saveFolders?[platform.rawValue] {
                let root = URL(filePath: chosen)
                return SaveSet(platform: platform, root: root, items: Self.contents(of: root), isUserChosen: true)
            }
            guard let titleID else { return nil }
            switch platform {
            case .nxnative:
                let root = nxnativeData.appending(path: titleID)
                let items = Self.contents(of: root).filter(Self.isNxnativeSaveItem)
                return items.isEmpty ? nil : SaveSet(platform: platform, root: root, items: items)
            case .ryujinx:
                let items = ryujinx.saveFolderNames(titleID: titleID)
                return items.isEmpty ? nil : SaveSet(platform: platform, root: ryujinx.saveRoot, items: items)
            default:
                return nil
            }
        }
    }

    /// Keeps a mistaken choice from replacing a whole user folder.
    static func refusal(forChosenFolder url: URL, ports: [URL] = []) -> String? {
        let path = url.standardizedFileURL.path
        let home = URL.homeDirectory.standardizedFileURL.path
        let support = "Library/Application Support"
        let broad = ["", "Desktop", "Documents", "Downloads", "Library", support, "Applications", "Games",
                     "\(support)/Ryujinx", "\(support)/nxnative", "\(support)/Steam", "\(support)/CrossOver",
                     "\(support)/CrossOver/Bottles"]
            .map { URL(filePath: home).appending(path: $0).standardizedFileURL.path }
            + ports.map { $0.standardizedFileURL.path }
        if broad.contains(path) || path.split(separator: "/").count < 3 || home.hasPrefix(path + "/") {
            return "Choose the game's own save folder, not a folder that holds many things."
        }
        return nil
    }

    /// Whether the game, or the emulator that holds its save, is open.
    static func isRunning(_ game: Game, platform: Platform, processes: [ProcessSnapshot]) -> Bool {
        var bundles: [String] = []
        for profile in game.profiles where profile.platform == platform {
            switch profile.target {
            case .appBundle(let path): bundles.append(path)
            case .ryujinx(let emulator, _): bundles.append(emulator)
            case .steam(_, let install): if !install.isEmpty { bundles.append(install) }
            case .epic(_, let install): bundles.append(install)
            case .crossover: break
            }
        }
        return processes.contains { process in
            let name = URL(filePath: process.path).lastPathComponent
            if platform == .nxnative && name == "dmhost" { return true }
            if platform == .ryujinx && name == "Ryujinx" { return true }
            if platform == .crossover && name.hasPrefix("wine") { return true }
            return bundles.contains { process.path.hasPrefix(URL(filePath: $0).resolvingSymlinksInPath().path + "/") }
        }
    }
}
