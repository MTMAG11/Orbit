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

    var errorDescription: String? {
        switch self {
        case .nothingToBackUp: "There are no save files to back up."
        case .archive(let message): "The archive could not be processed. \(message)"
        case .verification: "The backup does not match its record, so it was not used."
        case .differentFolders: "The emulator's save folders have changed since this backup. Nothing was restored."
        }
    }
}

/// Zip backups of save data. Callers must check the game is closed first.
struct SaveBackupManager: Sendable {
    let root: URL

    static func key(for game: Game) -> String { SaveLocator.titleID(of: game) ?? game.id.uuidString }

    private func folder(_ key: String) -> URL { root.appending(path: key) }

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
        let staging = files.temporaryDirectory.appending(path: "nexus-save-\(UUID().uuidString)")
        defer { try? files.removeItem(at: staging) }
        try files.createDirectory(at: staging, withIntermediateDirectories: true)

        // Copies are instant on APFS and give the archive a stable view.
        let items = set.items.filter { files.fileExists(atPath: set.root.appending(path: $0).path) }
        for item in items {
            try files.copyItem(at: set.root.appending(path: item), to: staging.appending(path: item))
        }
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

    /// Replaces the current save with a backup, after backing up what is there now.
    /// Returns the safety backup, or nil if there was nothing to lose.
    @discardableResult
    func restore(_ backup: SaveBackup, into set: SaveSet) throws -> SaveBackup? {
        let files = FileManager.default
        let manifest = backup.manifest
        // Numbered emulator folders must still be the same ones.
        if set.platform == .ryujinx && !set.isUserChosen && Set(set.items) != Set(manifest.items) {
            throw SaveError.differentFolders
        }

        let extracted = try extract(backup.archive)
        defer { try? files.removeItem(at: extracted) }
        guard try Self.hashes(in: extracted).0 == manifest.files else { throw SaveError.verification }

        var safety: SaveBackup?
        do {
            safety = try backUp(set, gameKey: manifest.gameKey, title: manifest.gameTitle, reason: "before-restore")
        } catch SaveError.nothingToBackUp {}

        // Set the current files aside next to the originals, so a failure can put them back.
        try files.createDirectory(at: set.root, withIntermediateDirectories: true)
        let aside = set.root.appending(path: ".nexus-restore-\(UUID().uuidString)")
        try files.createDirectory(at: aside, withIntermediateDirectories: false)
        var moved: [String] = []
        var placed: [String] = []
        do {
            for item in set.items where files.fileExists(atPath: set.root.appending(path: item).path) {
                try files.moveItem(at: set.root.appending(path: item), to: aside.appending(path: item))
                moved.append(item)
            }
            for item in manifest.items where files.fileExists(atPath: extracted.appending(path: item).path) {
                try files.copyItem(at: extracted.appending(path: item), to: set.root.appending(path: item))
                placed.append(item)
            }
        } catch {
            placed.forEach { try? files.removeItem(at: set.root.appending(path: $0)) }
            moved.forEach { try? files.moveItem(at: aside.appending(path: $0), to: set.root.appending(path: $0)) }
            if (try? files.contentsOfDirectory(atPath: aside.path))?.isEmpty == true { try? files.removeItem(at: aside) }
            throw error
        }
        try? files.removeItem(at: aside)
        return safety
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
        guard let items = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey]) else { return ([:], 0) }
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
        return (result, bytes)
    }
}
