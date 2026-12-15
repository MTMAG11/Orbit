import XCTest
@testable import Orbit

/// Games started elsewhere, and time away from them.
@MainActor
final class AutomaticTests: XCTestCase {
    private var root: URL!
    private var library: GameLibraryManager!
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() async throws {
        root = URL.temporaryDirectory.appending(path: "OrbitTests-\(UUID())", directoryHint: .isDirectory)
        library = GameLibraryManager(persistence: PersistenceManager(root: root))
        library.updateSettings { $0.minimumSessionSeconds = 0 }
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func add(_ title: String, target: LaunchTarget, platform: String = "Mac", titleID: String? = nil,
                     overlay: String? = nil, game: Game? = nil) -> (Game, LaunchProfile) {
        var owner = game ?? Game(title: title)
        owner.titleID = titleID
        var profile = LaunchProfile(name: overlay == nil ? "Stock" : "Mod", platformLabel: platform, target: target)
        profile.isModded = overlay != nil
        profile.environment = overlay.map { [EnvVar(key: "DM_ROMFS_OVERLAY", value: $0, isPathList: true)] } ?? []
        library.upsert(profile, in: owner)
        return (owner, profile)
    }

    private func process(_ pid: Int32, _ path: String, parent: Int32 = 1, start: Date? = nil) -> ProcessSnapshot {
        ProcessSnapshot(pid: pid, parent: parent, start: start ?? t0, path: path)
    }

    private func match(_ processes: [ProcessSnapshot], front: Int32, arguments: [String] = [], overlay: String? = nil) -> GameDetector.Match? {
        var detector = GameDetector()
        detector.arguments = { _ in arguments }
        detector.environment = { _ in overlay.map { ["DM_ROMFS_OVERLAY": $0] } ?? [:] }
        return detector.match(entries: library.entries, frontmost: front, processes: processes)
    }

    // MARK: - Recognising

    func testAMacGameIsKnownByItsAppAndWhatItStarts() {
        let (_, profile) = add("Celeste", target: .appBundle(path: "/Games/Celeste.app"))
        XCTAssertEqual(match([process(5, "/Games/Celeste.app/Contents/MacOS/Celeste")], front: 5)?.entry.id, profile.id)
        let child = [process(5, "/Games/Celeste.app/Contents/MacOS/start"), process(6, "/usr/bin/java", parent: 5)]
        XCTAssertEqual(match(child, front: 6)?.entry.id, profile.id)
        XCTAssertNil(match([process(5, "/Games/Celeste.appx/Contents/MacOS/Celeste")], front: 5))
        // Running behind another app is not enough to start counting.
        XCTAssertNil(match([process(5, "/Games/Celeste.app/Contents/MacOS/Celeste"), process(9, "/Apps/Mail")], front: 9))
    }

    func testNxnativeCountsOnlyTheEngineAndTellsModsApart() {
        let target = LaunchTarget.appBundle(path: "/sj/BOTW.app")
        let (game, stock) = add("BOTW", target: target, platform: "nxnative")
        let (_, mod) = add("BOTW", target: target, platform: "nxnative", overlay: "/mods/ballad/romfs", game: game)
        let engine = [process(7, "/sj/BOTW.app/Contents/MacOS/dmhost")]
        XCTAssertEqual(match(engine, front: 7)?.entry.id, stock.id)
        XCTAssertEqual(match(engine, front: 7, overlay: "/mods/ballad/romfs")?.entry.id, mod.id)
        XCTAssertNil(match([process(7, "/sj/BOTW.app/Contents/MacOS/BOTW")], front: 7))
    }

    func testSteamRyujinxAndCrossOverGames() {
        let (_, steam) = add("Muck", target: .steam(appID: 1, installPath: "/steam/common/Muck"), platform: "Steam")
        let (_, ryujinx) = add("Kart", target: .ryujinx(emulatorPath: "/Apps/Ryujinx.app", romPath: "/roms/kart.nsp"), platform: "Ryujinx")
        let (_, wine) = add("Old", target: .crossover(bottlePath: "/b", executable: "/b/Old.exe"), platform: "CrossOver")

        XCTAssertEqual(match([process(3, "/steam/common/Muck/Muck.app/Contents/MacOS/Muck")], front: 3)?.entry.id, steam.id)
        let emulator = [process(4, "/Apps/Ryujinx.app/Contents/MacOS/Ryujinx")]
        XCTAssertEqual(match(emulator, front: 4, arguments: ["Ryujinx", "/roms/kart.nsp"])?.entry.id, ryujinx.id)
        XCTAssertNil(match(emulator, front: 4, arguments: ["Ryujinx"]))
        XCTAssertEqual(match([process(8, "/cx/wine64")], front: 8, arguments: [#"C:\Old.exe"#])?.entry.id, wine.id)
    }

    func testTwoGamesWithTheSameProgramAreNotGuessed() {
        _ = add("A", target: .crossover(bottlePath: "/a", executable: "/a/game.exe"), platform: "CrossOver")
        _ = add("B", target: .crossover(bottlePath: "/b", executable: "/b/game.exe"), platform: "CrossOver")
        XCTAssertNil(match([process(8, "/cx/wine64")], front: 8, arguments: [#"C:\game.exe"#]))
    }

    func testReadingARealProcessEnvironment() throws {
        // macOS hides the variables of its own programs, so this runs a re-signed copy.
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let copy = root.appending(path: "nap")
        try FileManager.default.copyItem(at: URL(filePath: "/bin/sleep"), to: copy)
        let sign = try Process.run(URL(filePath: "/usr/bin/codesign"), arguments: ["-f", "-s", "-", copy.path])
        sign.waitUntilExit()
        let child = Process()
        child.executableURL = copy
        child.arguments = ["5"]
        child.environment = ["DM_ROMFS_OVERLAY": "/a b:/c=d"]
        try child.run()
        defer { child.terminate() }
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertEqual(ProcessTable.environment(pid: child.processIdentifier)["DM_ROMFS_OVERLAY"], "/a b:/c=d")
    }

    func testARunningGameIsFoundAndRecorded() async throws {
        let program = root.appending(path: "Fake.app/Contents/MacOS/Fake")
        try FileManager.default.createDirectory(at: program.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(filePath: "/bin/sleep"), to: program)
        try Process.run(URL(filePath: "/usr/bin/codesign"), arguments: ["-f", "-s", "-", program.path]).waitUntilExit()
        let (_, profile) = add("Fake", target: .appBundle(path: root.appending(path: "Fake.app").path))
        let game = try Process.run(program, arguments: ["20"])
        defer { game.terminate() }
        try await Task.sleep(for: .milliseconds(300))

        // The real process table; only "this app is in front" is supplied.
        let sessions = SessionManager(library: library)
        let pid = game.processIdentifier
        sessions.attention = { _ in Attention(frontmost: pid) }
        await sessions.detect()
        XCTAssertEqual(sessions.phase, .playing)
        XCTAssertEqual(sessions.activeProfileID, profile.id)

        try await Task.sleep(for: .seconds(2))
        game.terminate()
        game.waitUntilExit()
        try await Task.sleep(for: .seconds(2))
        XCTAssertEqual(sessions.phase, .idle)
        XCTAssertGreaterThan(total(profile), 1.5)
    }

    // MARK: - Sessions

    private let path = "/Games/Celeste.app/Contents/MacOS/Celeste"

    private func running(front: Int32? = 5) -> (SessionManager, LaunchProfile, ProcessSnapshot, Box) {
        let (_, profile) = add("Celeste", target: .appBundle(path: "/Games/Celeste.app"))
        let process = process(5, path)
        let sessions = SessionManager(library: library, processes: { [process] })
        let box = Box(Attention(frontmost: front, idleSeconds: 0))
        sessions.attention = { _ in box.value }
        sessions.adopt(match([process], front: 5)!, snapshot: [process], now: t0 + 2)
        return (sessions, profile, process, box)
    }

    private func total(_ profile: LaunchProfile) -> TimeInterval { library.summary(profileID: profile.id).totalSeconds }

    private func run(_ sessions: SessionManager, _ processes: [ProcessSnapshot], from: Int, to: Int) {
        for second in stride(from: from, through: to, by: 1) { sessions.apply(processes, now: t0 + Double(second)) }
    }

    func testAGameStartedElsewhereIsRecorded() {
        let (sessions, profile, process, _) = running()
        XCTAssertEqual(sessions.phase, .playing)
        run(sessions, [process], from: 3, to: 100)
        sessions.apply([], now: t0 + 100)
        XCTAssertEqual(sessions.phase, .idle)
        XCTAssertEqual(total(profile), 100)
    }

    func testAGameAlreadyRunningForHoursCountsFromNow() {
        _ = add("Celeste", target: .appBundle(path: "/Games/Celeste.app"))
        let old = process(5, path, start: t0 - 7200)
        let sessions = SessionManager(library: library, processes: { [old] })
        sessions.adopt(match([old], front: 5)!, snapshot: [old], now: t0)
        XCTAssertEqual(library.log.sessions.first?.start, t0)
    }

    func testTimeInAnotherAppIsNotCounted() {
        let (sessions, profile, process, box) = running()
        run(sessions, [process], from: 3, to: 100)
        XCTAssertFalse(sessions.isAway)
        box.value.frontmost = 99
        run(sessions, [process], from: 101, to: 400)
        XCTAssertTrue(sessions.isAway)
        box.value.frontmost = 5
        run(sessions, [process], from: 401, to: 500)
        sessions.apply([], now: t0 + 500)
        XCTAssertEqual(total(profile), 200)
    }

    func testAPauseWithNobodyThereIsNotCounted() {
        let (sessions, profile, process, box) = running()
        run(sessions, [process], from: 3, to: 100)
        for second in 101...1000 {
            box.value.idleSeconds = Double(second - 100)
            sessions.apply([process], now: t0 + Double(second))
        }
        box.value.idleSeconds = 0
        run(sessions, [process], from: 1001, to: 1050)
        sessions.apply([], now: t0 + 1050)
        // The whole quiet stretch goes, including the first five minutes of it.
        XCTAssertEqual(total(profile), 150, accuracy: 1)
    }

    func testAwayTimeCanBeSwitchedOff() {
        library.updateSettings { $0.idleMinutes = 0; $0.excludeBackground = false }
        let (sessions, profile, process, box) = running(front: 99)
        box.value.idleSeconds = 10_000
        run(sessions, [process], from: 3, to: 50)
        sessions.apply([], now: t0 + 50)
        XCTAssertEqual(total(profile), 50)
    }

    // MARK: - Platform totals

    func testAwayTimeDoesNotComeBackThroughAPlatformTotal() {
        let (game, profile) = add("Muck", target: .steam(appID: 1, installPath: "/s"), platform: "Steam")
        library.updateLog {
            var session = PlaySession(gameID: game.id, profileID: profile.id, titleSnapshot: "", profileSnapshot: "",
                                      start: self.t0, end: self.t0 + 1000, lastHeartbeat: self.t0 + 1000)
            session.idleSeconds = 600
            session.identity = "steam:1"
            $0.sessions.append(session)
        }
        library.refreshImportedPlaytime([ImportSource(platform: .steam, externalID: "1", totalSeconds: 1000)])
        XCTAssertEqual(total(profile), 400)
    }

    func testTotalsArriveOnTheirOwnAndStayDeleted() {
        let (_, profile) = add("Muck", target: .steam(appID: 1, installPath: "/s"), platform: "Steam")
        let source = ImportSource(platform: .steam, externalID: "1", totalSeconds: 500)
        library.refreshImportedPlaytime([source])
        XCTAssertEqual(total(profile), 500)
        library.deleteAdjustment(library.log.adjustments[0].id)
        library.refreshImportedPlaytime([source])
        XCTAssertEqual(total(profile), 0)
        library.importPlaytime(source, profileID: profile.id)
        XCTAssertEqual(total(profile), 500)
    }
}

private final class Box {
    var value: Attention
    init(_ value: Attention) { self.value = value }
}
