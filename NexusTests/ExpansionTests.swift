import XCTest
@testable import Nexus

/// Discovery, imports, Steam tracking, artwork and saves, against files written to a temporary folder.
@MainActor
final class ExpansionTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = URL.temporaryDirectory.appending(path: "NexusTests-\(UUID())", directoryHint: .isDirectory).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    @discardableResult
    private func write(_ path: String, _ data: Data) throws -> URL {
        let url = root.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        return url
    }

    @discardableResult
    private func write(_ path: String, _ text: String) throws -> URL { try write(path, Data(text.utf8)) }

    private func plist(_ path: String, _ values: [String: String]) throws {
        try write(path, PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0))
    }

    private func library() -> GameLibraryManager {
        GameLibraryManager(persistence: PersistenceManager(root: root.appending(path: "data")), initialGames: SeedData.games())
    }

    // MARK: - Steam

    private func makeSteam() throws -> SteamService {
        try write("Steam/steamapps/libraryfolders.vdf", """
        "libraryfolders" { "0" { "path" "\(root.path)/Steam" } "1" { "path" "\(root.path)/Second" } }
        """)
        for (library, id, name, state) in [("Steam", 220200, "Space Game", 4), ("Second", 111, "Half Done", 2), ("Steam", 228980, "Steamworks Common", 4)] {
            try write("\(library)/steamapps/appmanifest_\(id).acf", """
            "AppState"
            {
                "appid"  "\(id)"
                "name"   "\(name)"
                "StateFlags"  "\(state)"
                "installdir"  "\(name)"
                "LastPlayed"  "1700000000"
            }
            """)
            try FileManager.default.createDirectory(at: root.appending(path: "\(library)/steamapps/common/\(name)/\(name).app"),
                                                    withIntermediateDirectories: true)
        }
        try write("Steam/config/loginusers.vdf", "\"users\" { \"76561197960265729\" { \"PersonaName\" \"Tester\" } }")
        try write("Steam/userdata/1/config/localconfig.vdf", """
        "UserLocalConfigStore" { "Software" { "Valve" { "steam" { "apps" {
            "220200" { "LastPlayed" "1700000500" "Playtime" "120" }
            "999" { "cloud" { "quota" "1" } }
        } } } } }
        """)
        return SteamService(root: root.appending(path: "Steam"))
    }

    func testSteamManifestsAcrossLibraries() throws {
        let games = try makeSteam().games()
        XCTAssertEqual(games.map(\.name), ["Half Done", "Space Game"])
        XCTAssertEqual(games.map(\.isInstalled), [false, true])
        XCTAssertTrue(games[1].isMacCompatible)
    }

    func testSteamPlaytimeIsReadPerAccount() throws {
        let steam = try makeSteam()
        XCTAssertEqual(steam.accounts(), [SteamAccount(id: "1", name: "Tester")])
        let totals = steam.playtime(account: "1")
        XCTAssertEqual(totals.count, 1)
        XCTAssertEqual(totals[220200]?.seconds, 120 * 60)
        XCTAssertEqual(totals[220200]?.lastPlayed, Date(timeIntervalSince1970: 1_700_000_500))
    }

    func testVDFEscapesAndNesting() {
        let parsed = VDF(text: #""A" { "Name" "say \"hi\" {not a block}" "B" { "c" "1" } }"#)
        XCTAssertEqual(parsed["a"].string("name"), "say \"hi\" {not a block}")
        XCTAssertEqual(parsed["A", "b"].string("C"), "1")
    }

    // MARK: - Ryujinx

    private func makeRyujinx() throws -> RyujinxService {
        try write("Ryu/Config.json", "{\"game_dirs\":[\"\(root.path)/roms\"]}")
        try write("Ryu/games/01006bb00c6f0000/gui/metadata.json",
                  #"{"title":"Link's Awakening","timespan_played":"1.02:03:04.5000000","last_played_utc":"2026-12-01T10:20:30.1234567Z"}"#)
        try write("roms/Links Awakening [01006BB00C6F0000][v0].nsp", "x")
        try write("roms/Links Awakening Update [01006BB00C6F0800][v1].nsp", "x")
        try write("roms/copy/Links Awakening [01006BB00C6F0000][v0].nsp", "x")
        try write("roms/Hollow Knight 1.5.0 [0100633007D48000].xci", "x")
        return RyujinxService(dataFolder: root.appending(path: "Ryu"))
    }

    func testRyujinxMetadataFormats() throws {
        XCTAssertEqual(RyujinxService.seconds(timeSpan: "00:34:22"), 2062)
        XCTAssertEqual(RyujinxService.seconds(timeSpan: "1.02:03:04.5000000"), 93784.5)
        XCTAssertNil(RyujinxService.seconds(timeSpan: "soon"))
        let old = RyujinxService.record(titleID: "0100633007d48000", metadata: Data(#"{"title":"Old","time_played":90}"#.utf8))
        XCTAssertEqual(old?.seconds, 90)
        XCTAssertEqual(old?.titleID, "0100633007D48000")
        let records = try makeRyujinx().records()
        XCTAssertNotNil(records["01006BB00C6F0000"]?.lastPlayed)
    }

    func testRyujinxDiscoverySkipsUpdatesAndListsDuplicatesOnce() throws {
        let service = try makeRyujinx()
        let found = GameDiscovery.merged(GameDiscovery.ryujinx(service, appPath: "/Applications/Ryujinx.app"))
        XCTAssertEqual(found.map(\.gameTitle).sorted(), ["Hollow Knight", "Link's Awakening"])
        let zelda = try XCTUnwrap(found.first { $0.titleID == "01006BB00C6F0000" })
        XCTAssertEqual(zelda.playtime?.totalSeconds, 93784.5)
        XCTAssertTrue(zelda.note?.hasPrefix("Also at ") == true)
    }

    func testSaveFoldersAreFoundByTitleID() throws {
        let id = UInt64(0x01006BB00C6F0000)
        let header = Data((0..<8).map { UInt8((id >> ($0 * 8)) & 0xFF) })
        try write("Ryu/bis/user/save/0000000000000003/ExtraData0", header + Data(count: 8))
        try write("Ryu/bis/user/save/0000000000000004/ExtraData0", Data(count: 16))
        XCTAssertEqual(RyujinxService(dataFolder: root.appending(path: "Ryu")).saveFolderNames(titleID: "01006BB00C6F0000"),
                       ["0000000000000003"])
    }

    // MARK: - nxnative and duplicates

    private func makeNxnative() throws -> NxnativeService {
        try plist("sj/BOTW/BOTW.app/Contents/Info.plist", ["DMTitleID": "01007EF00011E000", "CFBundleDisplayName": "Breath of the Wild"])
        try write("sj/mods/Zelda/Ballad/contents/01007EF00011E000/romfs/a", "x")
        try write("sj/mods/Zelda/Ballad/contents/01007EF00011F001/romfs/b", "x")
        try FileManager.default.createDirectory(at: root.appending(path: "sj/mods/Zelda/Empty/contents/01007EF00011E000/romfs"),
                                                withIntermediateDirectories: true)
        try write("sj/mods/Mario/Other/contents/0100000000010000/romfs/c", "x")
        try plist("sj/Tools/tool.app/Contents/Info.plist", ["CFBundleName": "tool"])
        return NxnativeService(root: root.appending(path: "sj"))
    }

    func testModsAreMatchedByTitleID() throws {
        let found = GameDiscovery.nxnative(try makeNxnative())
        XCTAssertEqual(found.map(\.profileName), ["Stock", "Ballad"])
        let overlay = try XCTUnwrap(found[1].environment.first?.value)
        XCTAssertEqual(overlay, "\(root.path)/sj/mods/Zelda/Ballad/contents/01007EF00011E000/romfs:\(root.path)/sj/mods/Zelda/Ballad/contents/01007EF00011F001/romfs")
        XCTAssertFalse(NxnativeService.sameTitle("01007EF00011E000", "0100000000010000"))
    }

    func testImportingTwiceAddsNothing() throws {
        let library = library()
        let found = GameDiscovery.nxnative(try makeNxnative()) + GameDiscovery.ryujinx(try makeRyujinx(), appPath: "/A.app")
        let before = library.entries.count
        XCTAssertEqual(library.importCandidates(found).count, 4)
        let games = library.games
        let log = library.log
        XCTAssertTrue(library.importCandidates(found).isEmpty)
        XCTAssertEqual(library.games, games)
        XCTAssertEqual(library.log, log)
        XCTAssertEqual(library.entries.count, before + 4)
    }

    func testAModAndARomOfOneGameJoinTheSameGame() throws {
        let library = library()
        var found = GameDiscovery.nxnative(try makeNxnative())
        library.importCandidates([found.removeFirst()])
        guard case .newProfile = GameDiscovery.status(of: found[0], in: library.games) else { return XCTFail("expected a new profile") }
        let rom = Candidate(platform: .ryujinx, gameTitle: "Zelda BOTW", profileName: "Ryujinx", titleID: "01007EF00011E000",
                            target: .ryujinx(emulatorPath: "/A.app", romPath: "/r/BOTW [01007EF00011E000].xci"))
        guard case .newProfile = GameDiscovery.status(of: rom, in: library.games) else { return XCTFail("expected the same game") }
    }

    // MARK: - Imported playtime

    func testImportedTotalsReplaceAndExcludeTrackedTime() throws {
        let library = library()
        let entry = library.entries[0]
        let start = Date(timeIntervalSince1970: 1_000_000)
        library.updateLog { log in
            log.sessions = [PlaySession(gameID: entry.game.id, profileID: entry.id, titleSnapshot: "t", profileSnapshot: "p",
                                        start: start, end: start + 600, lastHeartbeat: start + 600)]
        }
        var source = ImportSource(platform: .steam, externalID: "1", account: "a", totalSeconds: 3600)
        library.importPlaytime(source, profileID: entry.id)
        library.importPlaytime(source, profileID: entry.id)
        XCTAssertEqual(library.log.adjustments.count, 1)
        XCTAssertEqual(library.summary(profileID: entry.id).totalSeconds, 3600)
        XCTAssertEqual(library.log.sessions.count, 1)

        source.totalSeconds = 7200
        library.refreshImportedPlaytime([source])
        XCTAssertEqual(library.summary(profileID: entry.id).totalSeconds, 7200)
    }

    // MARK: - Steam sessions

    private func process(_ pid: Int32, _ path: String, at start: Date) -> ProcessSnapshot {
        ProcessSnapshot(pid: pid, parent: 1, start: start, path: path)
    }

    func testSteamSessionStartsOnlyWithTheGameProcess() throws {
        let library = library()
        library.updateSettings { $0.minimumSessionSeconds = 0 }
        let sessions = SessionManager(library: library, processes: { [] })
        let entry = library.entries[0]
        let start = Date.now
        sessions.begin(LaunchedGame(pid: 0, bundlePath: "/steam/common/Game", appearBy: start + 300), entry: entry, launchDate: start)
        XCTAssertEqual(sessions.phase, .waiting)

        let client = process(10, "/Steam/Steam.AppBundle/steam_osx", at: start)
        sessions.apply([client], now: start + 20)
        XCTAssertEqual(sessions.phase, .waiting)
        XCTAssertTrue(library.log.sessions.isEmpty)

        let launcher = process(11, "/steam/common/Game/Launcher.app/x", at: start + 30)
        sessions.apply([client, launcher], now: start + 31)
        XCTAssertEqual(sessions.phase, .playing)
        // The launcher exits and the game follows a few seconds later.
        sessions.apply([client], now: start + 40)
        XCTAssertNotEqual(sessions.phase, .idle)
        sessions.apply([client, process(12, "/steam/common/Game/Game.app/x", at: start + 43)], now: start + 44)
        XCTAssertEqual(sessions.phase, .playing)
        sessions.apply([client], now: start + 100)
        sessions.apply([client], now: start + 120)
        XCTAssertEqual(sessions.phase, .idle)
        XCTAssertNil(library.log.pending)
    }

    func testWaitingForSteamEndsAfterTheDeadline() {
        let library = library()
        let sessions = SessionManager(library: library, processes: { [] })
        let start = Date.now
        sessions.begin(LaunchedGame(pid: 0, bundlePath: "/g", appearBy: start + 300), entry: library.entries[0], launchDate: start)
        sessions.apply([], now: start + 301)
        XCTAssertEqual(sessions.phase, .idle)
        XCTAssertEqual(library.notices.count, 1)
    }

    func testWindowsProgramsAreToldApartByCommandLine() {
        let start = Date.now
        var tracker = GameTracker(bundlePath: "/bottle", engineName: nil, launchDate: start, known: [],
                                  matchArgument: "Game.exe", startedElsewhere: true,
                                  arguments: { $0 == 2 ? ["wine", #"C:\Games\game.exe"#] : ["wine", "other.exe"] })
        let status = tracker.update([process(2, "/cx/wine64", at: start + 1), process(3, "/cx/wine64", at: start + 1)])
        XCTAssertEqual(status.game.map(\.pid), [2])
    }

    // MARK: - Artwork

    func testLocalSteamArtworkAndSearchRequest() async throws {
        try write("Steam/appcache/librarycache/5/abc/library_capsule.jpg", "x")
        try write("Steam/appcache/librarycache/5/library_hero.jpg", "x")
        var service = ArtworkFetchService(steamRoot: root.appending(path: "Steam"), apiKey: "k")
        XCTAssertEqual(service.localSteamArtwork(appID: 5, kind: .cover)?.lastPathComponent, "library_capsule.jpg")
        XCTAssertNotNil(service.localSteamArtwork(appID: 5, kind: .hero))
        XCTAssertNil(service.localSteamArtwork(appID: 6, kind: .cover))

        service.load = { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer k")
            let body = #"{"success":true,"data":[{"id":7,"name":"Game","release_date":0}]}"#
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let matches = try await service.search("Game")
        XCTAssertEqual(matches.map(\.id), [7])
        XCTAssertEqual(matches[0].releaseYear, "1970")
    }

    func testSteamStoreDetails() {
        let body = #"{"5":{"success":true,"data":{"developers":["A"],"publishers":["B"],"genres":[{"description":"Puzzle"}],"release_date":{"date":"3 Mar, 2021"},"short_description":"Fun &amp; <br>games"}}}"#
        let info = ArtworkFetchService.metadata(storeResponse: Data(body.utf8), appID: 5)
        XCTAssertEqual(info, GameMetadata(developer: "A", publisher: "B", releaseYear: "2021", genre: "Puzzle", summary: "Fun & games"))
    }

    func testFetchingNeverReplacesChosenArtwork() async throws {
        let library = library()
        let game = library.games[0]
        library.updateGame(game.id) { $0.coverFile = "mine.png"; $0.heroFile = "mine.png" }
        await library.fetchMissingDetails(ArtworkFetchService(steamRoot: root), online: false)
        XCTAssertEqual(library.games[0].coverFile, "mine.png")
    }

    // MARK: - Saves

    private func makeSave() throws -> (SaveBackupManager, SaveSet) {
        try write("nx/TITLE/save/0/game.sav", "first")
        try write("nx/TITLE/save_user2/option.sav", "second")
        try write("nx/TITLE/save.users", "names")
        try write("nx/TITLE/save-backups/old", "not part")
        let folder = root.appending(path: "nx/TITLE")
        let items = SaveLocator.contents(of: folder).filter(SaveLocator.isNxnativeSaveItem)
        XCTAssertEqual(items, ["save", "save.users", "save_user2"])
        return (SaveBackupManager(root: root.appending(path: "SaveBackups")), SaveSet(platform: .nxnative, root: folder, items: items))
    }

    private func text(_ path: String) -> String? { try? String(contentsOf: root.appending(path: path), encoding: .utf8) }

    func testBackupAndRestoreRoundTrip() throws {
        let (manager, set) = try makeSave()
        let backup = try manager.backUp(set, gameKey: "TITLE", title: "Game")
        XCTAssertEqual(backup.manifest.files.count, 3)
        XCTAssertEqual(manager.backups(gameKey: "TITLE").count, 1)

        try write("nx/TITLE/save/0/game.sav", "changed")
        try write("nx/TITLE/save.work/0/game.sav", "unsaved")
        var current = set
        current.items.append("save.work")
        current.items.sort()
        let safety = try manager.restore(backup, into: current)

        XCTAssertEqual(text("nx/TITLE/save/0/game.sav"), "first")
        XCTAssertNil(text("nx/TITLE/save.work/0/game.sav"))
        XCTAssertEqual(text("nx/TITLE/save-backups/old"), "not part")
        XCTAssertEqual(safety?.manifest.reason, "before-restore")
        XCTAssertEqual(manager.backups(gameKey: "TITLE").count, 2)
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: set.root.path).contains { $0.hasPrefix(".nexus") })
    }

    func testDamagedBackupChangesNothing() throws {
        let (manager, set) = try makeSave()
        var backup = try manager.backUp(set, gameKey: "TITLE", title: "Game")
        backup.manifest.files["save/0/game.sav"] = "wrong"
        try write("nx/TITLE/save/0/game.sav", "current")
        XCTAssertThrowsError(try manager.restore(backup, into: set)) { XCTAssertEqual($0 as? SaveError, .verification) }
        XCTAssertEqual(text("nx/TITLE/save/0/game.sav"), "current")
    }

    func testBroadFoldersAreRefusedAsSaves() {
        XCTAssertNotNil(SaveLocator.refusal(forChosenFolder: URL.homeDirectory))
        XCTAssertNotNil(SaveLocator.refusal(forChosenFolder: URL.homeDirectory.appending(path: "Documents")))
        XCTAssertNotNil(SaveLocator.refusal(forChosenFolder: URL(filePath: "/")))
        XCTAssertNil(SaveLocator.refusal(forChosenFolder: URL.homeDirectory.appending(path: "Library/Application Support/Game/saves")))
    }

    // MARK: - Upgrade and library views

    func testVersionOneDataUpgradesWithoutLoss() throws {
        let data = root.appending(path: "data")
        let id = "88B40000-0000-0000-0000-000000000001"
        let profile = "88B40000-0000-0000-0000-000000000002"
        try write("data/games.json", """
        {"schemaVersion":1,"data":[{"id":"\(id)","title":"Old","sortIndex":0,"profiles":[{"id":"\(profile)","name":"Stock",
        "platformLabel":"nxnative","isModded":false,"sortIndex":0,"environment":[],"target":{"appBundle":{"path":"/x.app"}}}]}]}
        """)
        try write("data/sessions.json", """
        {"schemaVersion":1,"data":{"sessions":[],"adjustments":[{"id":"\(id)","profileID":"\(profile)","seconds":60,
        "date":"2026-01-01T00:00:00Z","note":"","kind":"imported"}]}}
        """)
        let library = GameLibraryManager(persistence: PersistenceManager(root: data), initialGames: SeedData.games())
        XCTAssertEqual(library.entries.map(\.game.title), ["Old"])
        XCTAssertEqual(library.entries[0].profile.platform, .nxnative)
        XCTAssertEqual(library.summary(profileID: library.entries[0].id).totalSeconds, 60)
        XCTAssertTrue(library.notices.isEmpty)
        XCTAssertTrue(library.persistence.backups().contains { $0.reason == "upgrade" })
        library.persistence.flush()
        for file in ["games", "sessions"] {
            XCTAssertTrue(try XCTUnwrap(text("data/\(file).json")).contains("\"schemaVersion\" : 3"), file)
        }
        let again = GameLibraryManager(persistence: PersistenceManager(root: data), initialGames: SeedData.games())
        XCTAssertEqual(again.persistence.backups().filter { $0.reason == "upgrade" }.count, 1)
    }

    func testPlatformFiltersAndCollections() {
        let library = library()
        var entries = library.entries
        entries[1].profile.isFavorite = true
        func ids(_ platform: Platform?, _ section: LibrarySection) -> [UUID] {
            LibraryFilter.apply(entries, platform: platform, section: section, log: library.log).map(\.id)
        }
        XCTAssertEqual(ids(.nxnative, .all).count, 2)
        XCTAssertTrue(ids(.steam, .all).isEmpty)
        XCTAssertEqual(ids(nil, .favorites), [entries[1].id])
    }
}

@MainActor
final class UpdateTests: XCTestCase {
    func testNintendoSearchResults() {
        let body = #"{"response":{"docs":[{"title":"A","image_url":"https://n/x/05_packshots/a.jpg","image_url_sq_s":"https://n/sq.jpg","image_url_h2x1_s":"//n/wide.jpg","publisher":"P","dates_released_dts":["2022-01-01T00:00:00Z","2017-04-28T00:00:00Z"],"game_categories_txt":["racing"]},{"title":"B","image_url":"https://n/sq_main.jpg","image_url_sq_s":"https://n/b.jpg"}]}}"#
        let games = ArtworkFetchService.nintendoGames(searchResponse: Data(body.utf8))
        XCTAssertEqual(games.map(\.cover?.lastPathComponent), ["a.jpg", "b.jpg"])
        XCTAssertEqual(games[0].hero?.scheme, "https")
        XCTAssertEqual(games[0].metadata.releaseYear, "2017")
        XCTAssertEqual(games[0].metadata.genre, "Racing")
    }

    /// Builds a small cache file in Steam's binary layout, with key names in a table at the end.
    private func appInfo(_ apps: [(id: UInt32, name: String, type: String)]) -> Data {
        let keys = ["appinfo", "common", "name", "type", "oslist"]
        func number(_ value: UInt64, _ size: Int) -> [UInt8] { (0..<size).map { UInt8((value >> ($0 * 8)) & 0xFF) } }
        func text(_ value: String) -> [UInt8] { Array(value.utf8) + [0] }
        var body: [UInt8] = []
        for app in apps {
            var values: [UInt8] = [0] + number(0, 4) + [0] + number(1, 4)
            values += [1] + number(2, 4) + text(app.name) + [1] + number(3, 4) + text(app.type)
            values += [1] + number(4, 4) + text("windows") + [8, 8, 8]
            body += number(UInt64(app.id), 4) + number(UInt64(60 + values.count), 4) + [UInt8](repeating: 0, count: 60) + values
        }
        body += number(0, 4)
        let table = number(UInt64(keys.count), 4) + keys.flatMap(text)
        return Data(number(0x0756_4429, 4) + number(1, 4) + number(UInt64(16 + body.count), 8) + body + table)
    }

    func testPlayedSteamGamesThatAreNotInstalledAreListed() throws {
        let root = URL.temporaryDirectory.appending(path: "NexusTests-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let config = root.appending(path: "userdata/7/config")
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appending(path: "appcache"), withIntermediateDirectories: true)
        try appInfo([(5, "Old Favourite", "Game"), (6, "Overlay Tool", "Application"), (7, "Never Opened", "Game")])
            .write(to: root.appending(path: "appcache/appinfo.vdf"))
        try Data(#""UserLocalConfigStore" { "Software" { "Valve" { "Steam" { "apps" { "5" { "Playtime" "90" } "6" { "Playtime" "30" } "7" { "LastPlayed" "1700000000" } } } } } }"#.utf8)
            .write(to: config.appending(path: "localconfig.vdf"))

        let steam = SteamService(root: root)
        XCTAssertEqual(steam.playedGames(account: "7", excluding: []).map(\.name), ["Old Favourite"])
        XCTAssertTrue(steam.playedGames(account: "7", excluding: [5]).isEmpty)
        let found = GameDiscovery.steam(steam, account: "7")
        XCTAssertNil(found.first?.problem)
        XCTAssertEqual(found.first?.playtime?.totalSeconds, 5400)
        XCTAssertEqual(found.first?.target, .steam(appID: 5, installPath: ""))
        XCTAssertTrue(SteamAppInfoReader.read(Data("junk".utf8)).isEmpty)
    }
}
