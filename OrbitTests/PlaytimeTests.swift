import XCTest
@testable import Orbit

/// Ryujinx metadata across versions, and imports that count each game once.
@MainActor
final class PlaytimeTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = URL.temporaryDirectory.appending(path: "OrbitTests-\(UUID())", directoryHint: .isDirectory)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func record(_ json: String) -> RyujinxRecord? {
        RyujinxService.record(titleID: "01007ef00011e000", metadata: Data(json.utf8))
    }

    // MARK: - Ryujinx metadata

    func testEveryKnownPlaytimeField() {
        XCTAssertEqual(record(#"{"timespan_played":"00:10:00"}"#)?.seconds, 600)
        XCTAssertEqual(record(#"{"time_played":90}"#)?.seconds, 90)
        XCTAssertEqual(record(#"{"TimePlayed":120.5}"#)?.seconds, 120.5)
        XCTAssertEqual(record(#"{"TimePlayed":"2.00:00:00"}"#)?.seconds, 172_800)
        XCTAssertEqual(record(#"{"time_played":"45"}"#)?.seconds, 45)
        // A migrated file with an empty new field keeps the old total.
        XCTAssertEqual(record(#"{"timespan_played":"00:00:00","time_played":500}"#)?.seconds, 500)
    }

    func testUnusableValuesCountAsNothing() {
        for json in [#"{}"#, #"{"time_played":null}"#, #"{"time_played":-5}"#, #"{"time_played":true}"#,
                     #"{"time_played":1e30}"#, #"{"timespan_played":"a while"}"#, #"{"TimePlayed":[1]}"#,
                     #"{"title":7,"last_played_utc":12}"#] {
            let result = record(json)
            XCTAssertEqual(result?.seconds, 0, json)
            XCTAssertNil(result?.lastPlayed, json)
        }
        XCTAssertNil(record("[1,2]"))
        XCTAssertNil(record("{ truncated"))
        XCTAssertNil(record(""))
    }

    func testLastPlayedStyles() {
        let expected = Date(timeIntervalSince1970: 1_629_039_845)   // 2021-08-15 15:04:05 UTC
        for json in [#"{"last_played_utc":"2021-08-15T15:04:05.1234567Z"}"#, #"{"LastPlayedUtc":"2021-08-15T15:04:05"}"#,
                     #"{"last_played":"8/15/2021 3:04:05 PM"}"#, #"{"LastPlayed":"2021-08-15 15:04:05"}"#,
                     #"{"last_played_utc":null,"last_played":"2021-08-15T20:34:05+05:30"}"#] {
            XCTAssertEqual(record(json)?.lastPlayed, expected, json)
        }
        XCTAssertNil(record(#"{"last_played":"Never"}"#)?.lastPlayed)
    }

    func testADamagedMetadataFileDoesNotHideTheOthers() throws {
        for (id, text) in [("0100000000010000", "{ broken"), ("01006bb00c6f0000", #"{"title":"Good","time_played":60}"#)] {
            let folder = root.appending(path: "games/\(id)/gui")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(text.utf8).write(to: folder.appending(path: "metadata.json"))
        }
        XCTAssertEqual(Array(RyujinxService(dataFolder: root).records().keys), ["01006BB00C6F0000"])
        XCTAssertTrue(RyujinxService(dataFolder: root.appending(path: "missing")).records().isEmpty)
    }

    // MARK: - Counting once

    private let titleID = "01006BB00C6F0000"

    private func makeLibrary() -> (GameLibraryManager, LaunchProfile, LaunchProfile, Game) {
        let library = GameLibraryManager(persistence: PersistenceManager(root: root))
        var game = Game(title: "Awakening")
        game.titleID = titleID
        let first = LaunchProfile(name: "A", platformLabel: "Ryujinx",
                                  target: .ryujinx(emulatorPath: "/e", romPath: "/one/x [\(titleID)].nsp"))
        let second = LaunchProfile(name: "B", platformLabel: "Ryujinx",
                                   target: .ryujinx(emulatorPath: "/e", romPath: "/two/renamed.xci"))
        library.upsert(first, in: game)
        library.upsert(second, in: game)
        return (library, first, second, game)
    }

    private func addSession(_ library: GameLibraryManager, _ profile: LaunchProfile, _ game: Game,
                            seconds: TimeInterval, identity: String? = nil, account: String? = nil) {
        let start = Date(timeIntervalSince1970: 1_000_000)
        library.updateLog {
            var session = PlaySession(gameID: game.id, profileID: profile.id, titleSnapshot: "t", profileSnapshot: "p",
                                      start: start, end: start + seconds, lastHeartbeat: start + seconds)
            session.identity = identity
            session.account = account
            $0.sessions.append(session)
        }
    }

    private func total(_ library: GameLibraryManager, _ game: Game) -> TimeInterval {
        library.summary(game: library.games.first { $0.id == game.id }!).totalSeconds
    }

    func testTwoRomPathsAndProfilesCountOnce() {
        let (library, first, second, game) = makeLibrary()
        addSession(library, first, game, seconds: 100)
        addSession(library, second, game, seconds: 200)
        let source = ImportSource(platform: .ryujinx, externalID: titleID, totalSeconds: 1000)
        library.importPlaytime(source, profileID: second.id)
        library.importPlaytime(source, profileID: first.id)
        XCTAssertEqual(library.log.adjustments.count, 1)
        XCTAssertEqual(total(library, game), 1000)
        XCTAssertEqual(library.log.sessions.count, 2)
    }

    func testARemovedProfilesSessionsAreStillSubtracted() {
        let (library, first, second, game) = makeLibrary()
        addSession(library, first, game, seconds: 300)
        library.remove(profileID: first.id)
        library.importPlaytime(ImportSource(platform: .ryujinx, externalID: titleID, totalSeconds: 1000), profileID: second.id)
        XCTAssertEqual(total(library, game), 1000)
    }

    func testRefreshingKeepsCorrections() {
        let (library, first, _, game) = makeLibrary()
        addSession(library, first, game, seconds: 600)
        var source = ImportSource(platform: .ryujinx, externalID: titleID, totalSeconds: 1000)
        library.importPlaytime(source, profileID: first.id)
        library.correct(sessionID: library.log.sessions[0].id, to: 100)
        XCTAssertEqual(total(library, game), 500)

        source.totalSeconds = 1200
        library.refreshImportedPlaytime([source])
        XCTAssertEqual(total(library, game), 700)
    }

    func testAnotherAccountsSessionsAreNotSubtractedAndOneAccountIsKept() {
        let library = GameLibraryManager(persistence: PersistenceManager(root: root))
        let game = Game(title: "Steam Game")
        let profile = LaunchProfile(name: "Steam", platformLabel: "Steam", target: .steam(appID: 9, installPath: ""))
        library.upsert(profile, in: game)
        addSession(library, profile, game, seconds: 100, identity: "steam:9", account: "111")
        addSession(library, profile, game, seconds: 40, identity: "steam:9", account: "222")

        library.importPlaytime(ImportSource(platform: .steam, externalID: "9", account: "222", totalSeconds: 500), profileID: profile.id)
        XCTAssertEqual(total(library, game), 600)   // 500 from this account plus 100 tracked under the other
        library.importPlaytime(ImportSource(platform: .steam, externalID: "9", account: "111", totalSeconds: 300), profileID: profile.id)
        XCTAssertEqual(library.log.adjustments.count, 1)
        XCTAssertEqual(total(library, game), 340)
    }

    func testSessionsAreStampedWithTheirPlatformGame() {
        let (library, first, _, game) = makeLibrary()
        let sessions = SessionManager(library: library, processes: { [] }, steamAccount: { "7" })
        let entry = library.entry(first.id)!
        let start = Date.now
        sessions.begin(LaunchedGame(pid: 0, bundlePath: "/g", appearBy: start + 60), entry: entry, launchDate: start)
        sessions.apply([ProcessSnapshot(pid: 5, parent: 1, start: start, path: "/g/x")], now: start + 1)
        XCTAssertEqual(library.log.sessions.first?.identity, "ryujinx:\(titleID)")
        XCTAssertNil(library.log.sessions.first?.account)
        XCTAssertEqual(game.titleID, titleID)
    }

    func testCrashReportersAreMatchedNarrowly() {
        XCTAssertTrue(GameTracker.isCrashReporter("UnityCrashHandler64"))
        XCTAssertTrue(GameTracker.isCrashReporter("chrome_crashpad_handler"))
        XCTAssertFalse(GameTracker.isCrashReporter("CrashBandicoot"))
        XCTAssertFalse(GameTracker.isCrashReporter("Castle Crashers"))
    }
}
