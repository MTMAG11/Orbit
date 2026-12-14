import XCTest
@testable import Nexus

/// Finding Mac games, and telling CrossOver's processes apart.
final class DiscoveryTests: XCTestCase {
    private var root: URL!

    override func setUp() {
        root = URL.temporaryDirectory.appending(path: "NexusTests-\(UUID())", directoryHint: .isDirectory).resolvingSymlinksInPath()
    }

    override func tearDown() {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.appending(path: "Apps/Locked").path)
        try? FileManager.default.removeItem(at: root)
    }

    private func write(_ path: String, _ data: Data = Data("x".utf8)) throws {
        let url = root.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    private func app(_ path: String, id: String, category: String? = nil, contents: [String] = []) throws {
        var info = ["CFBundleIdentifier": id]
        info["LSApplicationCategoryType"] = category
        try write("\(path)/Contents/Info.plist", PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0))
        for file in contents { try write("\(path)/Contents/\(file)") }
    }

    private func makeApps() throws {
        try app("Apps/Marked.app", id: "a.marked", category: "public.app-category.action-games")
        try app("Apps/Engine.app", id: "a.engine", contents: ["Frameworks/UnityPlayer.dylib"])
        try app("Apps/Sub/Godot.app", id: "a.godot", contents: ["Resources/game.pck"])
        try app("Apps/Editor.app", id: "a.editor", category: "public.app-category.developer-tools")
        try app("Apps/Pages.app", id: "com.apple.pages")
        try app("Apps/Steam.app", id: "com.valvesoftware.steam")
        try write("Apps/Shortcut.app/Contents/MacOS/run.sh", Data("open steam://run/1".utf8))
        try app("Apps/Locked/Hidden.app", id: "a.hidden", category: "public.app-category.games")
        try write("Apps/Broken.app/Contents/Info.plist", Data("not a plist".utf8))
    }

    private func names(_ scanner: MacAppScanner) -> [String] { scanner.scan().map(\.name) }

    func testGamesAreRecognisedWithoutACategory() throws {
        try makeApps()
        let found = MacAppScanner(folders: [root.appending(path: "Apps")]).scan()
        XCTAssertEqual(found.map(\.name), ["Engine", "Godot", "Hidden", "Marked"])
        XCTAssertEqual(found.map(\.reason), ["Unity game", "Godot game", "Listed as a game", "Listed as a game"])
    }

    func testBroadModeAddsOtherAppsButNotAppleOrLaunchers() throws {
        try makeApps()
        let found = names(MacAppScanner(folders: [root.appending(path: "Apps")], includeEverything: true))
        XCTAssertEqual(found, ["Broken", "Editor", "Engine", "Godot", "Hidden", "Marked"])
    }

    func testUnreadableAndMissingFoldersArePassedOver() throws {
        try makeApps()
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: root.appending(path: "Apps/Locked").path)
        let found = names(MacAppScanner(folders: [root.appending(path: "Nowhere"), root.appending(path: "Apps")]))
        XCTAssertEqual(found, ["Engine", "Godot", "Marked"])
    }

    func testTheSameAppThroughALinkIsListedOnce() throws {
        try makeApps()
        try FileManager.default.createSymbolicLink(at: root.appending(path: "Link"), withDestinationURL: root.appending(path: "Apps/Sub"))
        let found = names(MacAppScanner(folders: [root.appending(path: "Apps/Sub"), root.appending(path: "Link/")]))
        XCTAssertEqual(found, ["Godot"])
    }

    func testCrossOverListsGamesNotTools() throws {
        for name in ["Game.exe", "GameLauncher.exe", "unins000.exe", "vc_redist.x64.exe", "UnityCrashHandler64.exe", "CrashBandicoot.exe"] {
            try write("Bottle/drive_c/Program Files/Title/\(name)")
        }
        let programs = CrossOverService().programs(bottle: root.appending(path: "Bottle"))
        XCTAssertEqual(programs.map(\.url.lastPathComponent), ["CrashBandicoot.exe", "Game.exe", "GameLauncher.exe"])
        XCTAssertEqual(programs.map(\.isLauncher), [false, false, true])
    }

    func testOnlyTheGameProcessMatches() {
        func runs(_ arguments: [String]) -> Bool { CrossOverService.runs("Game.exe", arguments: arguments) }
        XCTAssertTrue(runs([#"C:\Program Files\Title\game.exe"#, "-windowed"]))
        XCTAssertTrue(runs(["wine64-preloader", #"Z:\games\GAME.EXE"#]))
        XCTAssertFalse(runs([#"C:\Title\mygame.exe"#]))
        // A wrapper or launcher that names the game is not the game.
        XCTAssertFalse(runs([#"C:\windows\system32\winewrapper.exe"#, "--run", "--", #"C:\Title\Game.exe"#]))
        XCTAssertFalse(runs([#"C:\Title\GameLauncher.exe"#, #"C:\Title\Game.exe"#]))
        XCTAssertFalse(runs(["/Applications/CrossOver.app/Contents/MacOS/CrossOver"]))
        XCTAssertFalse(runs(["wineserver"]))
        XCTAssertFalse(runs([]))
    }

    func testAConfiguredProcessIsTheOneTimed() {
        let start = Date.now
        var tracker = GameTracker(bundlePath: "/bottle", engineName: nil, launchDate: start, known: [],
                                  matchArgument: "Real.exe", startedElsewhere: true,
                                  arguments: { $0 == 1 ? [#"C:\Launcher.exe"#] : [#"C:\Real.exe"#] })
        let status = tracker.update([1, 2].map { ProcessSnapshot(pid: $0, parent: 1, start: start + 1, path: "/cx/wine64") })
        XCTAssertEqual(status.game.map(\.pid), [2])
    }
}
