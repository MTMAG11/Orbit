import XCTest
@testable import Orbit

@MainActor
final class SourcesTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = URL.temporaryDirectory.appending(path: "orbit-sources-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    private func write(_ path: String, _ text: String) throws {
        let url = root.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private func app(_ path: String, id: String) throws {
        try write("\(path)/Contents/Info.plist",
                  "<?xml version=\"1.0\"?><plist version=\"1.0\"><dict><key>CFBundleIdentifier</key><string>\(id)</string></dict></plist>")
    }

    func testEpicGamesAreReadFromTheLaunchersManifests() throws {
        let install = root.appending(path: "Epic Games/Rocket").path
        try write("Epic Games/Rocket/Rocket.app/Contents/MacOS/Rocket", "x")
        try write("manifests/a.item", """
        {"DisplayName":"Rocket","InstallLocation":"\(install)","CatalogNamespace":"ns","CatalogItemId":"item","AppName":"app",\
        "AppCategories":["public","games"]}
        """)
        try write("manifests/gone.item", """
        {"DisplayName":"Gone","InstallLocation":"\(root.path)/nowhere","CatalogNamespace":"n","CatalogItemId":"i","AppName":"a"}
        """)
        try write("manifests/broken.item", "not json")

        let found = GameDiscovery.epic(manifests: root.appending(path: "manifests"))
        XCTAssertEqual(found.map(\.gameTitle), ["Rocket"])
        XCTAssertEqual(found.first?.target, .epic(appID: "ns:item:app", installPath: install))
        XCTAssertEqual(LauncherLibraries.epicURL("ns:item:app")?.absoluteString,
                       "com.epicgames.launcher://apps/ns%3Aitem%3Aapp?action=launch&silent=true")
    }

    func testStoreAppsAreNamedAndLaunchersSetApart() throws {
        try app("Apps/Valley.app", id: "com.example.valley")
        try write("Apps/Valley.app/Contents/Resources/goggame-1.info", #"{"name":"Stardew Valley"}"#)
        try app("Apps/Hearth.app", id: "com.blizzard.hearthstone")
        try app("Apps/Epic.app", id: "com.epicgames.eglv2")

        let found = GameDiscovery.macApps(MacAppScanner(folders: [root.appending(path: "Apps")]))
        let byName = Dictionary(uniqueKeysWithValues: found.map { ($0.gameTitle, $0) })
        XCTAssertEqual(byName["Stardew Valley"]?.platform, .gog)
        XCTAssertEqual(byName["Hearth"]?.platform, .battlenet)
        XCTAssertEqual(byName["Epic"]?.isLauncher, true)
        XCTAssertEqual(byName["Epic"]?.isOrdinary, false)

        let library = GameLibraryManager(persistence: PersistenceManager(root: root.appending(path: "data")))
        XCTAssertTrue(library.entries.isEmpty, "A new library has nothing in it")
        _ = library.importCandidates([try XCTUnwrap(byName["Stardew Valley"])])
        XCTAssertEqual(library.entries.first?.profile.platform, .gog)
    }

    func testDataFolderCanBePointedElsewhere() throws {
        let support = root.appending(path: "support")
        XCTAssertEqual(PersistenceManager.root(support: support), support)
        try write("support/location.txt", "\(root.path)/kept\n")
        XCTAssertEqual(PersistenceManager.root(support: support), support, "A folder that is missing is ignored")
        try write("kept/a", "x")
        XCTAssertEqual(PersistenceManager.root(support: support).path, root.appending(path: "kept").path)
    }

    func testALibraryFromTheOldNameIsCopiedOnce() throws {
        try write("Nexus/games.json", "{}")
        try write("Nexus/Artwork/Covers/a.png", "x")
        let old = root.appending(path: "Nexus"), new = root.appending(path: "Orbit")
        XCTAssertTrue(PersistenceManager.carryOver(from: old, to: new))
        XCTAssertTrue(FileManager.default.fileExists(atPath: new.appending(path: "Artwork/Covers/a.png").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: old.appending(path: "games.json").path), "The old folder is left alone")
        try write("Nexus/games.json", "changed")
        XCTAssertFalse(PersistenceManager.carryOver(from: old, to: new), "An existing library is never overwritten")
        XCTAssertEqual(try String(contentsOf: new.appending(path: "games.json"), encoding: .utf8), "{}")
        XCTAssertFalse(PersistenceManager.carryOver(from: root.appending(path: "none"), to: root.appending(path: "Other")))
    }

    func testPortFoldersFollowTheLibrary() {
        let games = SeedData.games()
        let folders = NxnativeService.folders(chosen: ["/Volumes/Ports"], games: games).map { $0.standardizedFileURL.path }
        XCTAssertEqual(folders.first, "/Volumes/Ports")
        XCTAssertTrue(folders.contains(URL(filePath: SeedData.folder).standardizedFileURL.path))
    }
}
