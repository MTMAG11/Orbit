import Foundation

struct RyujinxRecord: Equatable, Sendable {
    var titleID: String
    var name: String
    var seconds: TimeInterval
    var lastPlayed: Date?
}

struct RyujinxROM: Equatable, Sendable {
    var path: String
    var titleID: String?
    var name: String
}

struct RyujinxService: Sendable {
    var dataFolder: URL

    static func defaultDataFolder(appPath: String) -> URL {
        let app = URL(filePath: appPath)
        // A "portable" folder beside the app or its executable replaces the usual location.
        let portable = [app.appending(path: "Contents/MacOS/portable"), app.deletingLastPathComponent().appending(path: "portable")]
        return portable.first { FileManager.default.fileExists(atPath: $0.path) }
            ?? URL.applicationSupportDirectory.appending(path: "Ryujinx")
    }

    func gameFolders() -> [URL] {
        guard let data = try? Data(contentsOf: dataFolder.appending(path: "Config.json")),
              let config = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let folders = config["game_dirs"] as? [String] else { return [] }
        return folders.map { URL(filePath: $0) }
    }

    // MARK: - Title IDs

    /// A 16-digit ID in square brackets, as dump tools write it.
    static func titleID(inFileName name: String) -> String? {
        name.firstMatch(of: /\[(01[0-9A-Fa-f]{14})\]/).map { String($0.1).uppercased() }
    }

    static func name(fromFileName file: String) -> String {
        var name = (file as NSString).deletingPathExtension
        if let bracket = name.firstIndex(of: "[") { name = String(name[..<bracket]) }
        name = name.replacing(/\s+v?\d+\.\d+(\.\d+)?\s*$/, with: "")
        return name.trimmingCharacters(in: .whitespaces)
    }

    func roms() -> [RyujinxROM] {
        var result: [RyujinxROM] = []
        for folder in gameFolders() {
            guard let items = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) else { continue }
            for case let url as URL in items {
                if items.level >= 4 { items.skipDescendants() }
                guard ["nsp", "xci", "nca", "nro"].contains(url.pathExtension.lowercased()) else { continue }
                let file = url.lastPathComponent
                let id = Self.titleID(inFileName: file)
                // IDs ending in 800 are updates, not games.
                if id?.hasSuffix("800") == true { continue }
                result.append(RyujinxROM(path: url.path, titleID: id, name: Self.name(fromFileName: file)))
            }
        }
        return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: - Playtime

    /// .NET time span: [d.]hh:mm:ss[.fffffff]
    static func seconds(timeSpan: String) -> TimeInterval? {
        guard let match = timeSpan.wholeMatch(of: /(?:(\d+)\.)?(\d{1,2}):(\d{2}):(\d{2}(?:\.\d+)?)/),
              let hours = Double(match.2), let minutes = Double(match.3), let seconds = Double(match.4) else { return nil }
        return (match.1.flatMap { Double($0) } ?? 0) * 86400 + hours * 3600 + minutes * 60 + seconds
    }

    static func date(_ text: String) -> Date? {
        // Seven fraction digits are more than the ISO parser accepts.
        let trimmed = text.replacing(/\.\d+/, with: "")
        return try? Date(trimmed, strategy: .iso8601)
    }

    static func record(titleID: String, metadata data: Data) -> RyujinxRecord? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        // Current versions write a time span; older ones wrote seconds.
        let seconds = (json["timespan_played"] as? String).flatMap(Self.seconds(timeSpan:))
            ?? (json["time_played"] as? Double) ?? 0
        let played = (json["last_played_utc"] as? String ?? json["last_played"] as? String).flatMap(Self.date)
        return RyujinxRecord(titleID: titleID.uppercased(), name: json["title"] as? String ?? "", seconds: seconds, lastPlayed: played)
    }

    /// Keyed by upper-case title ID.
    func records() -> [String: RyujinxRecord] {
        let games = dataFolder.appending(path: "games")
        let ids = (try? FileManager.default.contentsOfDirectory(atPath: games.path)) ?? []
        return ids.reduce(into: [:]) { result, id in
            guard let data = try? Data(contentsOf: games.appending(path: "\(id)/gui/metadata.json")),
                  let record = Self.record(titleID: id, metadata: data) else { return }
            result[record.titleID] = record
        }
    }

    // MARK: - Saves

    var saveRoot: URL { dataFolder.appending(path: "bis/user/save") }

    /// Save folders are numbered; each one's ExtraData starts with the title ID it belongs to.
    func saveFolderNames(titleID: String) -> [String] {
        guard let wanted = UInt64(titleID, radix: 16) else { return [] }
        let folders = (try? FileManager.default.contentsOfDirectory(atPath: saveRoot.path)) ?? []
        return folders.filter { folder in
            ["ExtraData0", "ExtraData1"].contains { file in
                guard let data = try? Data(contentsOf: saveRoot.appending(path: "\(folder)/\(file)")), data.count >= 8 else { return false }
                return data.prefix(8).reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) } == wanted
            }
        }.sorted()
    }
}
