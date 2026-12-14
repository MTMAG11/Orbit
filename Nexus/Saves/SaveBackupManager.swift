import CryptoKit
import Foundation

struct SaveManifest: Codable, Hashable, Sendable {
    var version = 1
    var gameKey: String
    var gameTitle: String
    var platform: Platform
    var sourcePath: String
    var items: [String]
    var date: Date
    var reason: String
    /// Relative path to SHA-256.
    var files: [String: String]
    var totalBytes: Int64
}

struct SaveBackup: Identifiable, Hashable, Sendable {
    var archive: URL
    var manifest: SaveManifest
    var id: URL { archive }
}

enum SaveError: LocalizedError, Equatable {
    case nothingToBackUp
    case archive(String)
    case verification
    case differentFolders
    case gameRunning
    case links(String)
    case unreadable(String)
    case missingFolder
    case interrupted

    var errorDescription: String? {
        switch self {
        case .nothingToBackUp: "There are no save files to back up."
        case .archive(let message): "The archive could not be processed. \(message)"
        case .verification: "The backup does not match its record, so it was not used."
        case .differentFolders: "The emulator's save folders have changed since this backup. Nothing was restored."
        case .gameRunning: "Close the game first, then try again."
        case .links(let name): "\(name) is a link to somewhere else. Nexus does not back up or replace linked files; choose the real folder."
        case .unreadable(let name): "\(name) could not be read."
        case .missingFolder: "The save folder is not there. Reconnect the drive or choose the folder again."
        case .interrupted: "An earlier restore did not finish. Close the game and reopen Nexus so it can be undone."
        }
    }
}

/// What an unfinished restore has to be undone from.
struct RestoreJournal: Codable, Equatable, Sendable {
    var gameKey: String
    var platform: Platform
    var saveRoot: String
    /// Holds `old`, the files that were there, and `new`, those not yet in place.
    var aside: String
    var old: [String]
    var new: [String]
}

/// Zip backups of save data.
struct SaveBackupManager: Sendable {
    let root: URL
    /// Whether the game or its emulator is open. Asked before anything is read or replaced.
    var isRunning: @Sendable (Platform) -> Bool = { _ in false }
    /// Lets tests fail or observe a restore part way through.
    var willMove: @Sendable (String) throws -> Void = { _ in }

    static func key(for game: Game) -> String { SaveLocator.titleID(of: game) ?? game.id.uuidString }

    private func folder(_ key: String) -> URL { root.appending(path: key) }
    private var journalFile: URL { root.appending(path: "restore-journal.json") }

    /// Backups made before a title ID was known are filed under the game's own ID.
    func backups(for game: Game) -> [SaveBackup] {
        var keys = [Self.key(for: game)]
        if keys[0] != game.id.uuidString { keys.append(game.id.uuidString) }
        return keys.flatMap(backups(gameKey:)).sorted { $0.manifest.date > $1.manifest.date }
    }

    func backups(gameKey: String) -> [SaveBackup] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder(gameKey), includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return files.filter { $0.pathExtension == "json" }.compactMap { file -> SaveBackup? in
            let archive = file.deletingPathExtension().appendingPathExtension("zip")
            guard FileManager.default.fileExists(atPath: archive.path), let data = try? Data(contentsOf: file),
                  let manifest = try? decoder.decode(SaveManifest.self, from: data) else { return nil }
            return SaveBackup(archive: archive, manifest: manifest)
        }.sorted { $0.manifest.date > $1.manifest.date }
    }

    // MARK: - Backup

    @discardableResult
    func backUp(_ set: SaveSet, gameKey: String, title: String, reason: String = "manual", now: Date = .now) throws -> SaveBackup {
        let files = FileManager.default
        guard !isRunning(set.platform) else { throw SaveError.gameRunning }
        guard pendingRestore() == nil else { throw SaveError.interrupted }
        let source = set.root.resolvingSymlinksInPath()
        let items = try Self.existing(set.items, in: source)
        for item in items { try Self.refuseLinks(source.appending(path: item)) }

        let staging = files.temporaryDirectory.appending(path: "nexus-save-\(UUID().uuidString)")
        defer { try? files.removeItem(at: staging) }
        try files.createDirectory(at: staging, withIntermediateDirectories: true)

        // Copies are instant on APFS and give the archive a stable view.
        for item in items {
            try files.copyItem(at: source.appending(path: item), to: staging.appending(path: item))
        }
        // A game started during the copy may have left it half written.
        guard !isRunning(set.platform) else { throw SaveError.gameRunning }
        let (hashes, bytes) = try Self.hashes(in: staging)
        guard !hashes.isEmpty else { throw SaveError.nothingToBackUp }

        try files.createDirectory(at: folder(gameKey), withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HHmmss"
        var archive = folder(gameKey).appending(path: "\(formatter.string(from: now))_\(set.platform.rawValue)_\(reason).zip")
        var number = 2
        while files.fileExists(atPath: archive.path) {
            archive = folder(gameKey).appending(path: "\(formatter.string(from: now))_\(set.platform.rawValue)_\(reason)_\(number).zip")
            number += 1
        }

        do {
            try Self.ditto(["-c", "-k", staging.path, archive.path])
            let check = try extract(archive)
            defer { try? files.removeItem(at: check) }
            guard try Self.hashes(in: check).0 == hashes else { throw SaveError.verification }

            let manifest = SaveManifest(gameKey: gameKey, gameTitle: title, platform: set.platform, sourcePath: set.root.path,
                                        items: items, date: now, reason: reason, files: hashes, totalBytes: bytes)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(manifest).write(to: archive.deletingPathExtension().appendingPathExtension("json"), options: .atomic)
            return SaveBackup(archive: archive, manifest: manifest)
        } catch {
            try? files.removeItem(at: archive)
            throw error
        }
    }

    // MARK: - Restore

    /// The current entries a restore replaces. nxnative's user slots are separate saves,
    /// so a slot the backup never held is left alone.
    static func replaced(current: [String], backup: [String], set: SaveSet) -> (old: [String], new: [String]) {
        guard set.platform == .nxnative && !set.isUserChosen else { return (current, backup) }
        var new = backup
        let added = current.contains { $0 != "save.users" && !$0.hasSuffix(".work") && !backup.contains($0) }
        // The list of users has to keep naming the slots that stay.
        if added && current.contains("save.users") { new.removeAll { $0 == "save.users" } }
        let old = current.filter { name in new.contains(name) || new.contains { "\($0).work" == name } }
        return (old, new)
    }

    /// Replaces the current save with a backup, after backing up what is there now.
    /// Returns the safety backup, or nil if there was nothing to lose.
    @discardableResult
    func restore(_ backup: SaveBackup, into set: SaveSet) throws -> SaveBackup? {
        let files = FileManager.default
        let manifest = backup.manifest
        guard !isRunning(set.platform) else { throw SaveError.gameRunning }
        guard pendingRestore() == nil else { throw SaveError.interrupted }
        // Names are used as paths, so a damaged record must not reach outside the folder.
        guard manifest.items.allSatisfy({ !$0.contains("/") && !["", ".", ".."].contains($0) }) else { throw SaveError.verification }
        // Numbered emulator folders must still be the same ones.
        if set.platform == .ryujinx && !set.isUserChosen && Set(set.items) != Set(manifest.items) {
            throw SaveError.differentFolders
        }
        let destination = set.root.resolvingSymlinksInPath()
        if set.isUserChosen && !files.fileExists(atPath: destination.path) { throw SaveError.missingFolder }

        let extracted = try extract(backup.archive)
        defer { try? files.removeItem(at: extracted) }
        guard try Self.hashes(in: extracted).0 == manifest.files else { throw SaveError.verification }

        var safety: SaveBackup?
        do {
            safety = try backUp(set, gameKey: manifest.gameKey, title: manifest.gameTitle, reason: "before-restore")
        } catch SaveError.nothingToBackUp {}

        let current = try Self.existing(set.items, in: destination)
        let inBackup = manifest.items.filter { files.fileExists(atPath: extracted.appending(path: $0).path) }
        let plan = Self.replaced(current: current, backup: inBackup, set: set)

        // Everything is copied next to the save first, so the swap itself is only renames.
        try files.createDirectory(at: destination, withIntermediateDirectories: true)
        let aside = destination.appending(path: ".nexus-restore-\(UUID().uuidString)")
        let journal = RestoreJournal(gameKey: manifest.gameKey, platform: set.platform, saveRoot: destination.path,
                                     aside: aside.path, old: plan.old, new: plan.new)
        do {
            for name in ["old", "new"] {
                try files.createDirectory(at: aside.appending(path: name), withIntermediateDirectories: true)
            }
            for item in plan.new {
                try files.copyItem(at: extracted.appending(path: item), to: aside.appending(path: "new/\(item)"))
            }
            guard !isRunning(set.platform) else { throw SaveError.gameRunning }
            try files.createDirectory(at: root, withIntermediateDirectories: true)
            try JSONEncoder().encode(journal).write(to: journalFile, options: .atomic)
        } catch {
            try? files.removeItem(at: aside)
            throw error
        }

        do {
            for item in plan.old {
                try willMove(item)
                try files.moveItem(at: destination.appending(path: item), to: aside.appending(path: "old/\(item)"))
            }
            for item in plan.new {
                try willMove(item)
                try files.moveItem(at: aside.appending(path: "new/\(item)"), to: destination.appending(path: item))
            }
        } catch {
            try rollBack(journal)
            throw error
        }
        try files.removeItem(at: journalFile)
        try? files.removeItem(at: aside)
        return safety
    }

    // MARK: - Interrupted restores

    func pendingRestore() -> RestoreJournal? {
        (try? Data(contentsOf: journalFile)).flatMap { try? JSONDecoder().decode(RestoreJournal.self, from: $0) }
    }

    /// Puts back what a restore that never finished had moved. Returns what to tell the user.
    func recoverInterruptedRestore() -> String? {
        guard let journal = pendingRestore() else { return nil }
        if isRunning(journal.platform) {
            return "A save restore did not finish. Close the game and reopen Nexus to undo it."
        }
        do {
            guard FileManager.default.fileExists(atPath: journal.saveRoot) else { throw SaveError.missingFolder }
            try rollBack(journal)
            return "A save restore did not finish, so the save was put back as it was before."
        } catch {
            return "A save restore did not finish and could not be undone yet. \(error.localizedDescription) "
                + "The files are in \(journal.aside)."
        }
    }

    private func rollBack(_ journal: RestoreJournal) throws {
        let files = FileManager.default
        let destination = URL(filePath: journal.saveRoot), aside = URL(filePath: journal.aside)
        // Without the set-aside folder there is no telling which files are which.
        guard files.fileExists(atPath: aside.path) else { return try files.removeItem(at: journalFile) }

        for item in Set(journal.old + journal.new) {
            let current = destination.appending(path: item), old = aside.appending(path: "old/\(item)")
            if files.fileExists(atPath: old.path) {
                if files.fileExists(atPath: current.path) { try files.removeItem(at: current) }
                try files.moveItem(at: old, to: current)
            } else if !journal.old.contains(item) && !files.fileExists(atPath: aside.appending(path: "new/\(item)").path)
                        && files.fileExists(atPath: current.path) {
                try files.removeItem(at: current)
            }
        }
        try files.removeItem(at: journalFile)
        try? files.removeItem(at: aside)
    }

    // MARK: - File helpers

    /// The listed entries that exist. A folder that cannot be listed is an error, not an empty one.
    private static func existing(_ items: [String], in folder: URL) throws -> [String] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        do {
            let present = Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
            return items.filter(present.contains)
        } catch {
            throw SaveError.unreadable(folder.lastPathComponent)
        }
    }

    private static func refuseLinks(_ url: URL) throws {
        func isLink(_ url: URL) -> Bool {
            (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true
        }
        if isLink(url) { throw SaveError.links(url.lastPathComponent) }
        let items = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isSymbolicLinkKey])
        while let child = items?.nextObject() as? URL {
            if isLink(child) { throw SaveError.links(child.lastPathComponent) }
        }
    }

    // MARK: - Archive helpers

    private func extract(_ archive: URL) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "nexus-extract-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Self.ditto(["-x", "-k", archive.path, folder.path])
        return folder
    }

    private static func ditto(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/ditto")
        process.arguments = arguments
        let errors = Pipe()
        process.standardError = errors
        try process.run()
        let message = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw SaveError.archive(String(decoding: message, as: UTF8.self)) }
    }

    /// Hashes every regular file, reading in chunks so large saves stay out of memory.
    static func hashes(in folder: URL) throws -> ([String: String], Int64) {
        var result: [String: String] = [:]
        var bytes: Int64 = 0
        let base = folder.resolvingSymlinksInPath().pathComponents.count
        var failed: String?
        guard let items = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey], errorHandler: { url, _ in
            failed = url.lastPathComponent
            return false
        }) else { throw SaveError.unreadable(folder.lastPathComponent) }
        for case let url as URL in items {
            guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true, url.lastPathComponent != ".DS_Store" else { continue }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            var hash = SHA256()
            while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
                hash.update(data: chunk)
                bytes += Int64(chunk.count)
            }
            let relative = url.resolvingSymlinksInPath().pathComponents.dropFirst(base).joined(separator: "/")
            result[relative] = hash.finalize().map { String(format: "%02x", $0) }.joined()
        }
        if let failed { throw SaveError.unreadable(failed) }
        return (result, bytes)
    }
}
