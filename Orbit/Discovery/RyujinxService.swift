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

    /// Ryujinx has written ISO dates, with and without a zone, and older US-style text.
    static func date(_ text: String) -> Date? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        // Seven fraction digits are more than the parsers accept.
        let whole = trimmed.replacing(/(:\d{2})\.\d+/) { String($0.output.1) }
        if let date = try? Date(whole, strategy: .iso8601) { return date }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        for format in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm:ss", "M/d/yyyy h:mm:ss a", "M/d/yyyy HH:mm:ss"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: whole) { return date }
        }
        return nil
    }

    /// A total from a number of seconds, numeric text or a time span. Nil if it makes no sense.
    static func playtime(_ value: Any?) -> TimeInterval? {
        let seconds: TimeInterval?
        switch value {
        case let number as NSNumber where CFGetTypeID(number) != CFBooleanGetTypeID():
            seconds = number.doubleValue
        case let text as String:
            seconds = self.seconds(timeSpan: text) ?? Double(text)
        default:
            seconds = nil
        }
        // A century is more than any real total.
        guard let seconds, seconds.isFinite, seconds >= 0, seconds < 3_153_600_000 else { return nil }
        return seconds
    }

    static func record(titleID: String, metadata data: Data) -> RyujinxRecord? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        // Keys differ between versions in case and underscores.
        var fields: [String: Any] = [:]
        for (key, value) in json { fields[key.lowercased().replacingOccurrences(of: "_", with: "")] = value }

        // A newer file can keep a zero span beside an older total, so the larger one wins.
        let seconds = ["timespanplayed", "timeplayed"].compactMap { playtime(fields[$0]) }.max() ?? 0
        let played = ["lastplayedutc", "lastplayed"].lazy.compactMap { (fields[$0] as? String).flatMap(date) }.first
        return RyujinxRecord(titleID: titleID.uppercased(), name: fields["title"] as? String ?? "", seconds: seconds, lastPlayed: played)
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
