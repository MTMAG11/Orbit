import XCTest
@testable import Nexus

/// Restores that fail, stop part way or meet bad files. Uses made-up saves only.
final class SaveSafetyTests: XCTestCase {
    private var root: URL!
    private var saves: URL { root.appending(path: "nx/TITLE") }
    private var store: URL { root.appending(path: "SaveBackups") }

    override func setUp() {
        root = URL.temporaryDirectory.appending(path: "NexusTests-\(UUID())", directoryHint: .isDirectory).resolvingSymlinksInPath()
    }

    override func tearDown() {
        for path in ["nx/TITLE/save/locked", "nx/TITLE/save"] {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.appending(path: path).path)
        }
        try? FileManager.default.removeItem(at: root)
    }

    private func write(_ path: String, _ text: String) throws {
        let url = root.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func text(_ path: String) -> String? { try? String(contentsOf: root.appending(path: path), encoding: .utf8) }

    private func set() -> SaveSet {
        SaveSet(platform: .nxnative, root: saves, items: SaveLocator.contents(of: saves).filter(SaveLocator.isNxnativeSaveItem))
    }

    /// A backup of "old" saves in two slots, with "new" saves now on disk.
    private func makeBackup() throws -> (SaveBackupManager, SaveBackup) {
        try write("nx/TITLE/save/game.sav", "old one")
        try write("nx/TITLE/save.users", "old users")
        let manager = SaveBackupManager(root: store)
        let backup = try manager.backUp(set(), gameKey: "TITLE", title: "Game")
        try write("nx/TITLE/save/game.sav", "new one")
        try write("nx/TITLE/save.users", "new users")
        return (manager, backup)
    }

    private var leftovers: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: saves.path)) ?? []).filter { $0.hasPrefix(".nexus") }
    }

    private struct Failure: Error {}

    func testAFailureDuringTheSwapPutsEverythingBack() throws {
        let (original, backup) = try makeBackup()
        // Fail on each of the four moves in turn.
        for failing in 0..<4 {
            var manager = original
            let count = Counter()
            manager.willMove = { _ in if count.next() == failing { throw Failure() } }
            XCTAssertThrowsError(try manager.restore(backup, into: set()), "move \(failing)")
            XCTAssertEqual(text("nx/TITLE/save/game.sav"), "new one", "move \(failing)")
            XCTAssertEqual(text("nx/TITLE/save.users"), "new users", "move \(failing)")
            XCTAssertNil(manager.pendingRestore())
            XCTAssertEqual(leftovers, [])
        }
    }

    func testARestoreCutShortByAQuitIsUndoneNextTime() throws {
        let (original, backup) = try makeBackup()
        let copy = root.appending(path: "as-it-was")
        for stopAt in 0..<4 {
            try? FileManager.default.removeItem(at: copy)
            var manager = original
            let count = Counter(), saves = saves, journal = store.appending(path: "restore-journal.json")
            // Keep the disk as it stands at this move, then put it back after, as a crash would leave it.
            manager.willMove = { _ in
                guard count.next() == stopAt else { return }
                try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: saves, to: copy.appending(path: "saves"))
                try FileManager.default.copyItem(at: journal, to: copy.appending(path: "journal"))
            }
            _ = try manager.restore(backup, into: set())
            try FileManager.default.removeItem(at: saves)
            try FileManager.default.copyItem(at: copy.appending(path: "saves"), to: saves)
            try FileManager.default.copyItem(at: copy.appending(path: "journal"), to: journal)

            XCTAssertThrowsError(try original.backUp(set(), gameKey: "TITLE", title: "Game")) {
                XCTAssertEqual($0 as? SaveError, .interrupted)
            }
            XCTAssertNotNil(original.recoverInterruptedRestore())
            XCTAssertEqual(text("nx/TITLE/save/game.sav"), "new one", "stopped at \(stopAt)")
            XCTAssertEqual(text("nx/TITLE/save.users"), "new users", "stopped at \(stopAt)")
            XCTAssertNil(original.pendingRestore())
            XCTAssertEqual(leftovers, [])
        }
    }

    func testRecoveryWaitsWhileTheGameIsOpen() throws {
        let (original, _) = try makeBackup()
        let journal = RestoreJournal(gameKey: "TITLE", platform: .nxnative, saveRoot: saves.path,
                                     aside: saves.appending(path: ".nexus-restore-x").path, old: ["save"], new: ["save"])
        try JSONEncoder().encode(journal).write(to: store.appending(path: "restore-journal.json"))
        var manager = original
        manager.isRunning = { _ in true }
        XCTAssertNotNil(manager.recoverInterruptedRestore())
        XCTAssertNotNil(manager.pendingRestore())
    }

    func testNothingHappensWhileTheGameIsOpen() throws {
        var (manager, backup) = try makeBackup()
        manager.isRunning = { _ in true }
        XCTAssertThrowsError(try manager.restore(backup, into: set())) { XCTAssertEqual($0 as? SaveError, .gameRunning) }
        XCTAssertThrowsError(try manager.backUp(set(), gameKey: "TITLE", title: "Game"))
        XCTAssertEqual(text("nx/TITLE/save/game.sav"), "new one")
        XCTAssertEqual(manager.backups(gameKey: "TITLE").count, 1)
    }

    func testAGameStartedDuringARestoreStopsItBeforeAnythingMoves() throws {
        var (manager, backup) = try makeBackup()
        let count = Counter()
        // Closed for the first checks, open by the one before the swap.
        manager.isRunning = { _ in count.next() >= 3 }
        XCTAssertThrowsError(try manager.restore(backup, into: set())) { XCTAssertEqual($0 as? SaveError, .gameRunning) }
        XCTAssertEqual(text("nx/TITLE/save/game.sav"), "new one")
        XCTAssertEqual(leftovers, [])
    }

    func testAUserSlotMadeSinceIsKept() throws {
        let (manager, backup) = try makeBackup()
        try write("nx/TITLE/save_user2/game.sav", "second player")
        _ = try manager.restore(backup, into: set())
        XCTAssertEqual(text("nx/TITLE/save/game.sav"), "old one")
        XCTAssertEqual(text("nx/TITLE/save_user2/game.sav"), "second player")
        XCTAssertEqual(text("nx/TITLE/save.users"), "new users")
    }

    func testDamagedArchivesAreRejected() throws {
        let (manager, backup) = try makeBackup()
        try Data("not a zip".utf8).write(to: backup.archive)
        XCTAssertThrowsError(try manager.restore(backup, into: set()))
        XCTAssertEqual(text("nx/TITLE/save/game.sav"), "new one")

        var outside = backup
        outside.manifest.items = ["../elsewhere"]
        XCTAssertThrowsError(try manager.restore(outside, into: set())) { XCTAssertEqual($0 as? SaveError, .verification) }
    }

    func testUnreadableFilesStopTheBackup() throws {
        try write("nx/TITLE/save/locked/game.sav", "x")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: saves.appending(path: "save/locked").path)
        let manager = SaveBackupManager(root: store)
        XCTAssertThrowsError(try manager.backUp(set(), gameKey: "TITLE", title: "Game"))
        XCTAssertTrue(manager.backups(gameKey: "TITLE").isEmpty)
    }

    func testLinkedSavesAreRefused() throws {
        try write("elsewhere/game.sav", "x")
        try FileManager.default.createDirectory(at: saves, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: saves.appending(path: "save"), withDestinationURL: root.appending(path: "elsewhere"))
        XCTAssertThrowsError(try SaveBackupManager(root: store).backUp(set(), gameKey: "TITLE", title: "Game")) {
            XCTAssertEqual($0 as? SaveError, .links("save"))
        }
    }

    func testAMissingChosenFolderIsNotRecreated() throws {
        let (manager, backup) = try makeBackup()
        let gone = SaveSet(platform: .nxnative, root: root.appending(path: "unplugged/save"), items: [], isUserChosen: true)
        XCTAssertThrowsError(try manager.restore(backup, into: gone)) { XCTAssertEqual($0 as? SaveError, .missingFolder) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: gone.root.path))
    }

    func testOlderBackupsFiledUnderTheGameAreStillListed() throws {
        let (manager, _) = try makeBackup()
        var game = Game(title: "Game")
        _ = try manager.backUp(set(), gameKey: game.id.uuidString, title: "Game")
        game.titleID = "TITLE"
        XCTAssertEqual(manager.backups(for: game).count, 2)
    }

    func testEmulatorDataFoldersAreRefused() {
        for name in ["Ryujinx", "nxnative", "Steam", "CrossOver/Bottles"] {
            let url = URL.homeDirectory.appending(path: "Library/Application Support/\(name)")
            XCTAssertNotNil(SaveLocator.refusal(forChosenFolder: url), name)
        }
    }
}

private final class Counter: @unchecked Sendable {
    private var value = -1
    func next() -> Int {
        value += 1
        return value
    }
}
