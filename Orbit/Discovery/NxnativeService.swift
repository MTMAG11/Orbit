import Foundation

struct NxnativeApp: Equatable, Sendable {
    var path: String
    var name: String
    var titleID: String?
}

struct NxnativeMod: Equatable, Sendable {
    var name: String
    /// Value for DM_ROMFS_OVERLAY.
    var overlay: String
}

struct NxnativeService: Sendable {
    var root: URL

    /// Where ports are looked for: folders the user chose, those that already hold ports
    /// in the library, and the usual places.
    static func folders(chosen: [String], games: [Game]) -> [URL] {
        var result = chosen.map { URL(filePath: $0) }
        for profile in games.flatMap(\.profiles) where profile.platform == .nxnative {
            guard case .appBundle(let path) = profile.target else { continue }
            // Ports usually sit at <folder>/<game>/<app>, with mods beside the game folders.
            result.append(URL(filePath: path).deletingLastPathComponent().deletingLastPathComponent())
        }
        result += [URL.homeDirectory.appending(path: "Games"), URL.homeDirectory.appending(path: "Applications"),
                   URL(filePath: "/Applications")]
        var seen = Set<String>()
        return result.filter { seen.insert($0.resolvingSymlinksInPath().path).inserted }
    }

    static func info(appPath: String) -> [String: Any] {
        let url = URL(filePath: appPath).appending(path: "Contents/Info.plist")
        guard let data = try? Data(contentsOf: url) else { return [:] }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] ?? [:]
    }

    static func titleID(appPath: String) -> String? {
        (info(appPath: appPath)["DMTitleID"] as? String)?.uppercased()
    }

    /// Bundles that carry a title ID or the nxnative engine.
    func apps() -> [NxnativeApp] {
        guard let items = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) else { return [] }
        var result: [NxnativeApp] = []
        for case let url as URL in items {
            if url.lastPathComponent == "LauncherData" || items.level >= 4 { items.skipDescendants() }
            guard url.pathExtension == "app" else { continue }
            items.skipDescendants()
            let info = Self.info(appPath: url.path)
            let titleID = (info["DMTitleID"] as? String)?.uppercased()
            guard titleID != nil || FileManager.default.fileExists(atPath: url.appending(path: "Contents/MacOS/dmhost").path) else { continue }
            let name = info["CFBundleDisplayName"] as? String ?? info["CFBundleName"] as? String ?? url.deletingPathExtension().lastPathComponent
            result.append(NxnativeApp(path: url.path, name: name, titleID: titleID))
        }
        return result.sorted { $0.path < $1.path }
    }

    /// Base game, update and add-on content IDs differ only in the low 13 bits.
    static func sameTitle(_ a: String, _ b: String) -> Bool {
        guard let x = UInt64(a, radix: 16), let y = UInt64(b, radix: 16) else { return false }
        return x & ~0x1FFF == y & ~0x1FFF
    }

    /// Folders laid out as mods/<game>/<mod>/contents/<title ID>/romfs with files inside.
    func mods(titleID: String) -> [NxnativeMod] {
        let files = FileManager.default
        func folders(_ url: URL) -> [URL] {
            ((try? files.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? [])
                .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
        }

        return folders(root.appending(path: "mods")).flatMap(folders).compactMap { mod in
            let romfs = folders(mod.appending(path: "contents"))
                .filter { Self.sameTitle($0.lastPathComponent, titleID) }
                .map { $0.appending(path: "romfs") }
                .filter { !((try? files.contentsOfDirectory(atPath: $0.path)) ?? []).isEmpty }
            guard !romfs.isEmpty else { return nil }
            // Built from `root`, not the enumerated URLs, so paths stay as the user knows them.
            let paths = romfs.map { url in
                let parts = url.pathComponents.suffix(6)
                return root.appending(path: parts.joined(separator: "/")).path(percentEncoded: false)
            }
            return NxnativeMod(name: mod.lastPathComponent, overlay: paths.map { $0.hasSuffix("/") ? String($0.dropLast()) : $0 }.joined(separator: ":"))
        }
    }
}
