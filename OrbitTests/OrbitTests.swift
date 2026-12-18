import AppKit
import XCTest
@testable import Orbit

@MainActor
final class LibraryTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = URL.temporaryDirectory.appending(path: "OrbitTests-\(UUID())", directoryHint: .isDirectory)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func open() -> GameLibraryManager {
        GameLibraryManager(persistence: PersistenceManager(root: root), initialGames: SeedData.games())
    }

    func testFirstRunSeedsBothEntriesAndPersistsThem() throws {
        let library = open()
        XCTAssertEqual(library.entries.map(\.title), [
            "The Legend of Zelda: Breath of the Wild (Stock)",
            "Zelda's Ballad (BotW Mod)",
        ])
        library.persistence.flush()
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appending(path: "games.json").path))
        XCTAssertEqual(open().games, library.games)
    }

    func testSeededLaunchConfigurationMatchesTheOriginalCommands() {
        let entries = open().entries
        let folder = NSHomeDirectory() + "/Games"
        let app = "\(folder)/BOTW/BOTW Stock.app"
        XCTAssertEqual(entries[0].profile.target, .appBundle(path: app))
        XCTAssertEqual(entries[1].profile.target, .appBundle(path: app))
        XCTAssertTrue(entries[0].profile.environment.isEmpty)
        XCTAssertEqual(entries[1].profile.environment.map(\.key), ["DM_ROMFS_OVERLAY"])
        XCTAssertEqual(
            entries[1].profile.environment.first?.value,
            "\(folder)/mods/Breath of the Wild/Zeldas Ballad/contents/01007EF00011E000/romfs:\(folder)/mods/Breath of the Wild/Zeldas Ballad/contents/01007EF00011F001/romfs"
        )
    }

    func testRemovingKeepsHistoryAndCanBeUndone() throws {
        let persistence = PersistenceManager(root: root)
        let library = open()
        let id = library.entries[0].id
        let gameID = library.entries[0].game.id
        var log = SessionLog()
        let start = Date(timeIntervalSince1970: 1_000_000)
        log.sessions = [PlaySession(gameID: gameID, profileID: id, titleSnapshot: "t", profileSnapshot: "p",
                                    start: start, end: start + 3600, lastHeartbeat: start + 3600, excludedSeconds: 600)]
        persistence.save(log, to: .sessions) { XCTFail($0) }
        persistence.flush()

        let reopened = open()
        reopened.remove(profileID: id)
        XCTAssertEqual(reopened.entries.count, 1)
        XCTAssertEqual(reopened.log, log)
        XCTAssertEqual(reopened.summary(profileID: id).totalSeconds, 3000)

        reopened.restore(profileID: id)
        XCTAssertEqual(reopened.entries.count, 2)
    }

    func testManualTimeIsCountedSeparately() {
        let id = UUID()
        var log = SessionLog()
        log.adjustments = [TimeAdjustment(profileID: id, seconds: 7200, date: .now, kind: .imported)]
        let summary = PlaytimeSummary(log: log, profileIDs: [id])
        XCTAssertEqual(summary.manualSeconds, 7200)
        XCTAssertEqual(summary.trackedSeconds, 0)
        XCTAssertEqual(summary.sessionCount, 0)
        XCTAssertNil(summary.lastPlayed)
    }

    func testCorruptedFileIsKeptAndRestoredFromBackup() throws {
        let library = open()
        library.duplicate(profileID: library.entries[0].id)   // makes a backup of the seeded file
        library.persistence.flush()
        try Data("{ not json".utf8).write(to: root.appending(path: "games.json"))

        let recovered = open()
        XCTAssertEqual(recovered.entries.count, 2)
        XCTAssertEqual(recovered.notices.count, 1)
        let names = try FileManager.default.contentsOfDirectory(atPath: root.path)
        XCTAssertTrue(names.contains { $0.hasPrefix("games.json.corrupt-") })
    }

    func testNewerSchemaIsNeverOverwritten() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appending(path: "games.json")
        let newer = Data(#"{"schemaVersion":99,"data":{"something":"else"}}"#.utf8)
        try newer.write(to: url)

        let library = open()
        library.duplicate(profileID: library.entries[0].id)
        library.persistence.flush()
        XCTAssertEqual(try Data(contentsOf: url), newer)
    }

    func testBackupsArePruned() throws {
        let library = open()
        library.persistence.flush()
        for _ in 0..<(PersistenceManager.keptBackups + 5) {
            try library.persistence.backup(reason: "manual")
        }
        let manual = library.persistence.backups().filter { $0.reason == "manual" }
        XCTAssertEqual(manual.count, PersistenceManager.keptBackups)
    }

    func testReorderingSearchAndDuplicate() throws {
        let library = open()
        let stock = library.entries[0].id
        library.moveProfile(stock, by: 1)
        XCTAssertEqual(library.entries.last?.id, stock)
        XCTAssertEqual(library.entries(matching: "ballad").count, 1)

        let copy = try XCTUnwrap(library.duplicate(profileID: library.entries[0].id))
        let original = library.entries[0].profile
        let duplicated = try XCTUnwrap(library.entry(copy)?.profile)
        XCTAssertEqual(duplicated.environment.map(\.value), original.environment.map(\.value))
        XCTAssertNotEqual(duplicated.environment.map(\.id), original.environment.map(\.id))
    }

    func testDraftValidation() {
        let library = open()
        var draft = ProfileDraft(request: .newGame, library: library)
        XCTAssertNotNil(draft.problem)
        draft.game.title = "Game"
        draft.appPath = "/Applications/Missing.app"
        XCTAssertNil(draft.problem)
        XCTAssertEqual(draft.missingPaths, ["/Applications/Missing.app"])
        draft.profile.environment = [EnvVar(key: "BAD NAME", value: "")]
        XCTAssertNotNil(draft.problem)
        draft.profile.environment = [EnvVar(key: "A", value: "1"), EnvVar(key: "A", value: "2")]
        XCTAssertNotNil(draft.problem)
        draft.profile.environment[1].isEnabled = false
        XCTAssertNil(draft.problem)
    }

    func testArtworkIsCopiedAndNonImagesAreRejected() throws {
        let library = open()
        XCTAssertThrowsError(try library.artwork.save(Data("text".utf8), kind: .cover))

        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let name = try library.artwork.save(png, kind: .cover)
        XCTAssertTrue(name.hasSuffix(".png"))
        XCTAssertNotNil(ArtworkStore.thumbnail(at: library.artwork.url(for: name, kind: .cover), maxPixel: 100))
    }

    // MARK: - Launching

    func testEnvironmentIsIsolatedPerProfile() {
        let entries = open().entries
        XCTAssertTrue(LaunchService.environment(for: entries[0].profile).isEmpty)
        XCTAssertEqual(Array(LaunchService.environment(for: entries[1].profile).keys), ["DM_ROMFS_OVERLAY"])

        setenv("DM_LEFTOVER", "1", 1)
        setenv("CUSTOM_FROM_PROFILE", "1", 1)
        LaunchService.scrubEnvironment(keys: ["CUSTOM_FROM_PROFILE"])
        XCTAssertNil(getenv("DM_LEFTOVER"))
        XCTAssertNil(getenv("CUSTOM_FROM_PROFILE"))
    }

    func testValidationNamesWhatIsMissing() {
        var profile = LaunchProfile(name: "p", platformLabel: "x", target: .appBundle(path: "/nope.app"))
        XCTAssertThrowsError(try LaunchService.validate(profile)) { XCTAssertEqual($0 as? LaunchError, .missingApp("/nope.app")) }
        profile.target = .appBundle(path: "/System/Applications/Chess.app")
        XCTAssertNoThrow(try LaunchService.validate(profile))
        profile.environment = [EnvVar(key: "DM_ROMFS_OVERLAY", value: "/tmp:/no such dir", isPathList: true)]
        XCTAssertThrowsError(try LaunchService.validate(profile)) {
            XCTAssertEqual($0 as? LaunchError, .missingPath(variable: "DM_ROMFS_OVERLAY", path: "/no such dir"))
        }
        profile.environment[0].isEnabled = false
        XCTAssertNoThrow(try LaunchService.validate(profile))
    }

    // MARK: - Tracking

    private let launched = Date(timeIntervalSince1970: 2_000_000)

    private func process(_ pid: Int32, parent: Int32 = 1, after seconds: TimeInterval = 0, _ path: String) -> ProcessSnapshot {
        ProcessSnapshot(pid: pid, parent: parent, start: launched + seconds, path: path)
    }

    /// `begin` needs the root process in its list, so seed it through a fixed source.
    private func manager(_ library: GameLibraryManager, engine: String?) -> SessionManager {
        let root = process(500, "/G.app/Contents/MacOS/nxnative")
        let manager = SessionManager(library: library, processes: { [root] })
        manager.begin(LaunchedGame(pid: 500, bundlePath: "/G.app", engineName: engine), entry: library.entries[0], launchDate: launched)
        return manager
    }

    func testOnlyTheEngineCountsAsPlaytime() {
        let library = open()
        let sessions = manager(library, engine: "dmhost")
        let root = process(500, "/G.app/Contents/MacOS/nxnative")
        XCTAssertEqual(sessions.phase, .waiting)
        XCTAssertTrue(library.log.sessions.isEmpty)

        // Play pressed 100 s later; the engine lives outside the bundle.
        let engine = process(501, parent: 500, after: 100, "/somewhere/build/tools/dmhost")
        sessions.apply([root, engine], now: launched + 101)
        XCTAssertEqual(sessions.phase, .playing)

        // Settings window closes first; the engine keeps the session alive.
        var orphan = engine
        orphan.parent = 1
        sessions.apply([orphan], now: launched + 400)
        XCTAssertEqual(sessions.phase, .playing)

        sessions.apply([], now: launched + 700)
        XCTAssertEqual(sessions.phase, .idle)
        XCTAssertEqual(library.log.sessions.count, 1)
        XCTAssertEqual(library.log.sessions[0].duration, 600, accuracy: 0.01)
        XCTAssertNil(library.log.pending)
    }

    func testSleepIsExcluded() {
        let library = open()
        let sessions = manager(library, engine: nil)
        sessions.willSleep(at: launched + 100)
        sessions.didWake(at: launched + 1100)
        sessions.apply([], now: launched + 1200)
        XCTAssertEqual(library.log.sessions[0].duration, 200, accuracy: 1)
    }

    func testClosingBeforeTheGameStartsRecordsNothing() {
        let library = open()
        let sessions = manager(library, engine: "dmhost")
        sessions.apply([], now: launched + 20)
        XCTAssertTrue(library.log.sessions.isEmpty)
        XCTAssertEqual(sessions.phase, .idle)
    }

    func testReusedProcessIDIsNotMistakenForTheGame() {
        var tracker = GameTracker(bundlePath: "/G.app", engineName: nil, launchDate: launched,
                                  known: [process(500, "/G.app/x").identity])
        XCTAssertFalse(tracker.update([process(500, after: 999, "/bin/other")]).anyAlive)
    }

    func testInterruptedSessionIsRecoveredAtItsLastHeartbeat() {
        let library = open()
        let entry = library.entries[0]
        library.updateLog {
            $0.sessions = [PlaySession(gameID: entry.game.id, profileID: entry.id, titleSnapshot: "t", profileSnapshot: "p",
                                       start: self.launched, lastHeartbeat: self.launched + 90)]
        }
        _ = SessionManager(library: library, processes: { [] })
        XCTAssertEqual(library.log.sessions[0].end, launched + 90)
        XCTAssertEqual(library.log.sessions[0].endReason, .recovered)
    }

    func testRunningGameIsReattached() {
        let library = open()
        _ = manager(library, engine: nil)
        library.persistence.flush()

        let reopened = open()
        let root = process(500, "/G.app/Contents/MacOS/nxnative")
        let sessions = SessionManager(library: reopened, processes: { [root] })
        XCTAssertEqual(sessions.phase, .playing)
        XCTAssertEqual(reopened.log.sessions.count, 1)
        XCTAssertNil(reopened.log.sessions[0].end)
    }

    // MARK: - Statistics

    func testCorrectionsImportsAndStreak() {
        let library = open()
        let entry = library.entries[0]
        let now = Date.now
        let noon = Calendar.current.startOfDay(for: now).addingTimeInterval(-12 * 3600)
        library.updateLog { log in
            log.sessions = [0, 1].map { day in
                let start = noon - Double(day) * 86400
                return PlaySession(gameID: entry.game.id, profileID: entry.id, titleSnapshot: "t", profileSnapshot: "p",
                                   start: start, end: start + 3600, lastHeartbeat: start + 3600)
            }
        }
        library.correct(sessionID: library.log.sessions[0].id, to: 600)
        library.addImportedTime(profileID: entry.id, seconds: 7200)

        let summary = library.summary(profileID: entry.id)
        XCTAssertEqual(summary.trackedSeconds, 4200)
        XCTAssertEqual(summary.manualSeconds, 7200)
        XCTAssertEqual(summary.longestSeconds, 3600)
        XCTAssertEqual(Statistics.streak(log: library.log, profileIDs: [entry.id], now: now), 2)
        let week = Statistics.daily(log: library.log, profileIDs: [entry.id], days: 7, now: now)
        XCTAssertEqual(week.reduce(0) { $0 + $1.seconds }, 4200, accuracy: 0.01)
    }

    func testOlderSettingsFileStillLoads() throws {
        let renamed = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"trackOutsideNexus":false}"#.utf8))
        XCTAssertFalse(renamed.trackOutsideOrbit, "A setting saved under the old name is kept")
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"layout":"grid"}"#.utf8))
        XCTAssertEqual(settings.layout, .grid)
        XCTAssertEqual(settings.minimumSessionSeconds, 10)
    }
}
