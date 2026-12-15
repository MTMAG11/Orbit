import Foundation

/// The JSON files that make up the library.
enum DataFile: String, CaseIterable, Sendable {
    case games = "games.json"
    case sessions = "sessions.json"
    case settings = "settings.json"
    case collections = "collections.json"
}

struct BackupInfo: Identifiable, Hashable, Sendable {
    var url: URL
    var date: Date
    var reason: String
    var id: URL { url }
}

/// Versioned JSON storage with atomic writes, backups and corruption recovery.
/// All file access goes through one serial queue, so writes keep their order.
final class PersistenceManager: @unchecked Sendable {
    static let schemaVersion = 3
    static let keptBackups = 20
    static let keptDailyBackups = 14

    let root: URL
    var backupsURL: URL { root.appending(path: "Backups", directoryHint: .isDirectory) }

    private let queue = DispatchQueue(label: "Orbit.persistence", qos: .userInitiated)
    /// Files that must not be overwritten (newer schema, or unreadable). Queue-confined.
    private var readOnly: Set<DataFile> = []
    /// Set when a file from an older version was read. Queue-confined.
    private var foundOlderSchema = false
    private let fileManager = FileManager.default

    init(root: URL) {
        self.root = root
    }

    static var defaultRoot: URL {
        let environment = ProcessInfo.processInfo.environment
        if let override = environment["ORBIT_DATA_DIR"], !override.isEmpty {
            return URL(filePath: override, directoryHint: .isDirectory)
        }
        // Unit tests are hosted in the app and must never touch the real library.
        if environment["XCTestConfigurationFilePath"] != nil {
            return URL.temporaryDirectory.appending(path: "OrbitTestHost", directoryHint: .isDirectory)
        }
        let support = URL.applicationSupportDirectory.appending(path: "Orbit", directoryHint: .isDirectory)
        carryOver(from: URL.applicationSupportDirectory.appending(path: "Nexus", directoryHint: .isDirectory), to: support)
        return root(support: support)
    }

    /// The app was called Nexus in version 1.3. Its library is copied once, and the old folder left as it was.
    @discardableResult
    static func carryOver(from old: URL, to new: URL) -> Bool {
        let files = FileManager.default
        guard !files.fileExists(atPath: new.path),
              files.fileExists(atPath: old.appending(path: "games.json").path)
                || files.fileExists(atPath: old.appending(path: "location.txt").path) else { return false }
        return (try? files.copyItem(at: old, to: new)) != nil
    }

    /// The support folder, unless a `location.txt` in it names another data folder that exists.
    static func root(support: URL) -> URL {
        guard let text = try? String(contentsOf: support.appending(path: "location.txt"), encoding: .utf8) else { return support }
        let path = (text.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
        var isFolder: ObjCBool = false
        guard path.hasPrefix("/"), FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue else {
            return support
        }
        return URL(filePath: path, directoryHint: .isDirectory)
    }

    func prepareDirectories() throws {
        for path in ["Artwork/Covers", "Artwork/Heroes", "Backups"] {
            try fileManager.createDirectory(at: root.appending(path: path), withIntermediateDirectories: true)
        }
    }

    // MARK: - Loading

    struct LoadResult<Value> {
        /// Nil when there is nothing usable on disk.
        var value: Value?
        /// Something the user should be told.
        var notice: String?
    }

    private struct Envelope<Value: Codable>: Codable {
        var schemaVersion: Int
        var data: Value
    }

    private struct Header: Decodable {
        var schemaVersion: Int
    }

    func load<Value: Codable>(_ type: Value.Type, from file: DataFile) -> LoadResult<Value> {
        queue.sync {
            readOnly.remove(file)
            let url = root.appending(path: file.rawValue)
            guard fileManager.fileExists(atPath: url.path) else { return LoadResult() }

            let data: Data
            do {
                data = try Data(contentsOf: url)
            } catch {
                readOnly.insert(file)
                return LoadResult(notice: "\(file.rawValue) could not be read (\(error.localizedDescription)). It will not be changed.")
            }

            if let header = try? Self.decoder.decode(Header.self, from: data), header.schemaVersion > Self.schemaVersion {
                readOnly.insert(file)
                let value = try? Self.decoder.decode(Envelope<Value>.self, from: data).data
                return LoadResult(value: value, notice: "\(file.rawValue) was written by a newer version of Orbit. It is open read-only.")
            }

            // Versions 2 and 3 only add optional fields and cases, so older data decodes as it is.
            // A later format that changes a field transforms `data` here.
            if let envelope = try? Self.decoder.decode(Envelope<Value>.self, from: data) {
                if envelope.schemaVersion < Self.schemaVersion { foundOlderSchema = true }
                return LoadResult(value: envelope.data)
            }
            return recover(type, file: file, url: url)
        }
    }

    private func recover<Value: Codable>(_ type: Value.Type, file: DataFile, url: URL) -> LoadResult<Value> {
        let quarantine = root.appending(path: "\(file.rawValue).corrupt-\(Self.stamp(Date()))")
        do {
            try fileManager.moveItem(at: url, to: quarantine)
        } catch {
            readOnly.insert(file)
            return LoadResult(notice: "\(file.rawValue) is damaged and could not be set aside. It will not be changed.")
        }

        for backup in listBackups() {
            let candidate = backup.url.appending(path: file.rawValue)
            guard let data = try? Data(contentsOf: candidate),
                  let envelope = try? Self.decoder.decode(Envelope<Value>.self, from: data),
                  envelope.schemaVersion <= Self.schemaVersion,
                  (try? data.write(to: url, options: .atomic)) != nil
            else { continue }
            return LoadResult(value: envelope.data, notice: "\(file.rawValue) was damaged. The backup from \(backup.date.formatted()) was restored; the damaged file is \(quarantine.lastPathComponent).")
        }
        return LoadResult(notice: "\(file.rawValue) was damaged and no backup was usable. It was kept as \(quarantine.lastPathComponent).")
    }

    // MARK: - Saving

    func save<Value: Codable & Sendable>(_ value: Value, to file: DataFile, onError: @escaping @Sendable (String) -> Void) {
        queue.async { [self] in
            guard !readOnly.contains(file) else {
                onError("\(file.rawValue) is read-only, so this change was not saved.")
                return
            }
            do {
                let data = try Self.encoder.encode(Envelope(schemaVersion: Self.schemaVersion, data: value))
                try data.write(to: root.appending(path: file.rawValue), options: .atomic)
            } catch {
                onError("Could not save \(file.rawValue): \(error.localizedDescription)")
            }
        }
    }

    /// True once after older files were loaded, so they can be backed up before any write.
    func takeUpgradeFlag() -> Bool {
        queue.sync {
            defer { foundOlderSchema = false }
            return foundOlderSchema
        }
    }

    /// Waits until every queued write has finished.
    func flush() {
        queue.sync {}
    }

    // MARK: - Backups

    func backup(reason: String) throws {
        try queue.sync { try makeBackup(reason: reason) }
    }

    func backupDailyIfNeeded() throws {
        try queue.sync {
            let hasToday = listBackups().contains { $0.reason == "daily" && Calendar.current.isDateInToday($0.date) }
            if !hasToday { try makeBackup(reason: "daily") }
        }
    }

    func backups() -> [BackupInfo] {
        queue.sync { listBackups() }
    }

    /// Replaces the current files with the backup's, after backing up the current ones.
    func restore(_ backup: BackupInfo) throws {
        try queue.sync {
            let contents = try DataFile.allCases.compactMap { file -> (DataFile, Data)? in
                let source = backup.url.appending(path: file.rawValue)
                guard fileManager.fileExists(atPath: source.path) else { return nil }
                return (file, try Data(contentsOf: source))
            }
            try makeBackup(reason: "before-restore")
            for (file, data) in contents {
                try data.write(to: root.appending(path: file.rawValue), options: .atomic)
            }
        }
    }

    private func makeBackup(reason: String) throws {
        let sources = DataFile.allCases
            .map { root.appending(path: $0.rawValue) }
            .filter { fileManager.fileExists(atPath: $0.path) }
        guard !sources.isEmpty else { return }

        var date = Date()
        var folder: URL
        repeat {
            folder = backupsURL.appending(path: "\(Self.stamp(date))_\(reason)", directoryHint: .isDirectory)
            date += 0.001
        } while fileManager.fileExists(atPath: folder.path)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        for source in sources {
            try fileManager.copyItem(at: source, to: folder.appending(path: source.lastPathComponent))
        }
        prune()
    }

    private func prune() {
        let all = listBackups()
        let expired = all.filter { $0.reason != "daily" && $0.reason != "upgrade" }.dropFirst(Self.keptBackups)
            + all.filter { $0.reason == "daily" }.dropFirst(Self.keptDailyBackups)
        for backup in expired {
            try? fileManager.removeItem(at: backup.url)
        }
    }

    /// Newest first.
    private func listBackups() -> [BackupInfo] {
        let folders = (try? fileManager.contentsOfDirectory(at: backupsURL, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { url in
            let parts = url.lastPathComponent.split(separator: "_", maxSplits: 2).map(String.init)
            guard parts.count == 3, let date = Self.stampFormatter().date(from: "\(parts[0])_\(parts[1])") else { return nil }
            return BackupInfo(url: url, date: date, reason: parts[2])
        }
        .sorted { $0.url.lastPathComponent > $1.url.lastPathComponent }
    }

    // MARK: - Coding

    private static func stampFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss.SSS"
        return formatter
    }

    private static func stamp(_ date: Date) -> String {
        stampFormatter().string(from: date)
    }

    static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
