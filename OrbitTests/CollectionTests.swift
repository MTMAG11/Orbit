import XCTest
@testable import Orbit

/// Collections, their storage and upgrades, and library ordering.
@MainActor
final class CollectionTests: XCTestCase {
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

    private func write(_ name: String, _ text: String) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: root.appending(path: name))
    }

    @discardableResult
    private func add(_ library: GameLibraryManager, _ title: String, titleID: String? = nil, added: Date? = nil,
                     favorite: Bool = false) -> (Game, LaunchProfile) {
        var game = Game(title: title)
        game.titleID = titleID
        var profile = LaunchProfile(name: "Stock", platformLabel: "nxnative", target: .appBundle(path: "/Games/\(title).app"))
        profile.addedAt = added
        profile.isFavorite = favorite
        library.upsert(profile, in: game)
        return (game, profile)
    }

    func testCreateRenameAndMembershipSurviveReopening() {
        let library = open()
        let (first, _) = add(library, "One")
        let (second, _) = add(library, "Two")
        let id = library.createCollection(named: "  Backlog  ", symbol: "bookmark", gameIDs: [first.id, first.id])
        XCTAssertEqual(library.collection(id)?.name, "Backlog")
        XCTAssertEqual(library.collection(id)?.gameIDs, [first.id])

        library.updateCollection(id, name: "Later", symbol: "flag", gameIDs: [first.id, second.id, second.id])
        let other = library.createCollection(named: "   ")
        library.toggleMembership(first.id, of: other)
        library.persistence.flush()

        let again = open()
        XCTAssertEqual(again.collections.map(\.name), ["Later", "New Collection"])
        XCTAssertEqual(again.collection(id)?.symbol, "flag")
        XCTAssertEqual(again.collection(id)?.gameIDs, [first.id, second.id])
        // One game in two collections.
        XCTAssertTrue(again.isMember(first.id, of: id) && again.isMember(first.id, of: other))
        again.toggleMembership(first.id, of: other)
        XCTAssertFalse(again.isMember(first.id, of: other))
    }

    func testOrderingPersists() {
        let library = open()
        let ids = ["A", "B", "C"].map { library.createCollection(named: $0) }
        library.moveCollection(ids[2], by: -1)
        library.moveCollection(ids[0], by: -1)   // already first
        library.moveCollection(ids[1], by: 1)    // already last
        library.persistence.flush()
        XCTAssertEqual(open().collections.map(\.name), ["A", "C", "B"])
    }

    func testDeletingKeepsGamesAndHistory() {
        let library = open()
        let (game, profile) = add(library, "One")
        library.addImportedTime(profileID: profile.id, seconds: 50)
        let id = library.createCollection(named: "Temp", gameIDs: [game.id])
        library.updateSettings { $0.section = .collection(id) }
        let gamesBefore = library.games

        library.deleteCollection(id)
        XCTAssertTrue(library.collections.isEmpty)
        XCTAssertEqual(library.games, gamesBefore)
        XCTAssertEqual(library.summary(profileID: profile.id).totalSeconds, 50)
        XCTAssertEqual(library.settings.section, .all)
        XCTAssertTrue(library.persistence.backups().contains { $0.reason == "collection" })
    }

    func testRemovedAndRediscoveredGamesKeepTheirPlace() {
        let library = open()
        let titleID = "01006BB00C6F0000"
        let (game, profile) = add(library, "One", titleID: titleID)
        let id = library.createCollection(named: "Kept", gameIDs: [game.id])

        library.remove(profileID: profile.id)
        XCTAssertTrue(library.games(in: library.collection(id)!).isEmpty)
        XCTAssertTrue(library.isMember(game.id, of: id))

        // Found again at another path: the same record, so still a member.
        let candidate = Candidate(platform: .nxnative, gameTitle: "One", profileName: "Stock", titleID: titleID,
                                  target: .appBundle(path: "/Elsewhere/One.app"))
        library.importCandidates([candidate])
        XCTAssertEqual(library.games.filter { $0.title == "One" }.count, 1)
        XCTAssertEqual(library.games(in: library.collection(id)!).map(\.id), [game.id])
    }

    func testADamagedCollectionsFileIsSetAsideAndTheRestLoads() throws {
        let library = open()
        add(library, "One")
        library.createCollection(named: "A")
        library.persistence.flush()
        try write("collections.json", "{ broken")
        let again = open()
        XCTAssertTrue(again.games.contains { $0.title == "One" })
        XCTAssertFalse(again.notices.isEmpty)
        let names = try FileManager.default.contentsOfDirectory(atPath: root.path)
        XCTAssertTrue(names.contains { $0.hasPrefix("collections.json.corrupt-") })
    }

    func testDataFromOnePointOneUpgradesQuietly() throws {
        try write("games.json", #"{"schemaVersion":2,"data":[]}"#)
        try write("settings.json", #"{"schemaVersion":2,"data":{"collection":"mostPlayed","layout":"grid"}}"#)
        let library = open()
        XCTAssertEqual(library.settings.sort, .mostPlayed)
        XCTAssertEqual(library.settings.section, .all)
        XCTAssertEqual(library.settings.layout, .grid)
        XCTAssertTrue(library.collections.isEmpty)
        XCTAssertTrue(library.notices.isEmpty)

        try write("settings.json", #"{"schemaVersion":2,"data":{"collection":"favorites"}}"#)
        XCTAssertEqual(open().settings.section, .favorites)
    }

    func testSortingWithFiltersAndSections() {
        let library = open()
        let now = Date.now
        let (b, bee) = add(library, "Bee", added: now - 30)
        let (_, ant) = add(library, "Ant", added: now - 20, favorite: true)
        let (c, cat) = add(library, "Cat", added: now - 10)
        library.addImportedTime(profileID: cat.id, seconds: 500)
        library.addImportedTime(profileID: bee.id, seconds: 100)
        library.updateLog {
            $0.sessions.append(PlaySession(gameID: b.id, profileID: bee.id, titleSnapshot: "", profileSnapshot: "",
                                           start: now - 100, end: now - 50, lastHeartbeat: now - 50))
        }
        let collection = library.createCollection(named: "Two", gameIDs: [b.id, c.id])
        let entries = library.entries.filter { $0.game.title != "Breath of the Wild" }
        let mine = entries.filter { [bee.id, ant.id, cat.id].contains($0.id) }

        func titles(_ sort: LibrarySort, _ section: LibrarySection = .all, _ platform: Platform? = nil) -> [String] {
            LibraryFilter.apply(mine, platform: platform, section: section, sort: sort,
                                collections: library.collections, log: library.log).map(\.game.title)
        }
        XCTAssertEqual(titles(.custom), ["Bee", "Ant", "Cat"])
        XCTAssertEqual(titles(.alphabetical), ["Ant", "Bee", "Cat"])
        XCTAssertEqual(titles(.mostPlayed), ["Cat", "Bee", "Ant"])
        XCTAssertEqual(titles(.recentlyPlayed), ["Bee", "Ant", "Cat"])
        XCTAssertEqual(titles(.recentlyAdded), ["Cat", "Ant", "Bee"])
        XCTAssertEqual(titles(.favoritesFirst), ["Ant", "Bee", "Cat"])
        XCTAssertEqual(titles(.alphabetical, .collection(collection)), ["Bee", "Cat"])
        XCTAssertEqual(titles(.alphabetical, .favorites), ["Ant"])
        XCTAssertEqual(titles(.alphabetical, .collection(collection), .steam), [])
        XCTAssertEqual(titles(.custom, .collection(UUID())), ["Bee", "Ant", "Cat"])
    }
}
