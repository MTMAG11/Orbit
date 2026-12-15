import AppKit
import Observation
import SwiftUI

enum Screen: Equatable {
    case library, statistics, settings, discover, sources
    case detail(UUID)
    case artwork(profileID: UUID)

    static let tabs: [Screen] = [.library, .discover, .statistics, .settings]
}

enum EditorRequest: Identifiable {
    case newGame
    case newProfile(gameID: UUID)
    case edit(profileID: UUID)

    var id: String {
        switch self {
        case .newGame: "new"
        case .newProfile(let id): "profile-\(id)"
        case .edit(let id): "edit-\(id)"
        }
    }
}

/// Layer drawn over the current screen.
enum Overlay: Equatable {
    case preLaunch(UUID)
    case nowPlaying
    case addTime(profileID: UUID)
    case correct(sessionID: UUID)
    /// Nil creates a collection, optionally holding the game it was made from.
    case collection(UUID?, adding: UUID?)
}

struct Confirmation {
    var title: String
    var message: String
    var actionLabel: String
    var action: @MainActor () -> Void
}

/// Navigation, selection and input. Data lives in the managers.
@MainActor
@Observable
final class AppModel {
    let library: GameLibraryManager
    let sessions: SessionManager
    let controllers = ControllerManager()
    let system = SystemStatusManager()
    let focus = FocusCoordinator()

    var screen = Screen.library
    var overlay: Overlay? { didSet { syncFocus() } }
    var editor: EditorRequest?
    var confirmation: Confirmation? { didSet { syncFocus() } }
    var searchText = ""
    /// nil shows every platform.
    var platform: Platform?
    private(set) var selectedID: UUID?
    private(set) var isLaunching = false
    private(set) var isFetchingArtwork = false
    private(set) var usingController = false
    @ObservationIgnored private var overlayOpened = Date.distantPast
    @ObservationIgnored private var monitors: [Any] = []

    init(library: GameLibraryManager = GameLibraryManager(persistence: PersistenceManager(root: PersistenceManager.defaultRoot))) {
        self.library = library
        sessions = SessionManager(library: library)
        sessions.attention = { [controllers] start in Attention.current(controllers: controllers, since: start) }
        if library.settings.rememberSelection { selectedID = library.settings.lastSelectedProfileID }
        if sessions.phase != .idle { overlay = .nowPlaying }
        library.relabelStoreGames()
        // A first run starts by asking where the games are.
        if !library.settings.didSetUp && library.entries.isEmpty { screen = .sources }
    }

    // MARK: - Imports and artwork

    var discoveryPaths: DiscoveryPaths { DiscoveryPaths(settings: library.settings, games: library.games) }

    private var saveRoot: URL { library.persistence.root.appending(path: "SaveBackups") }

    func saveManager(for game: Game?) -> SaveBackupManager {
        SaveBackupManager(root: saveRoot, isRunning: { platform in
            let running = ProcessTable.snapshot()
            // Without the game, only the emulators can be recognised.
            return SaveLocator.isRunning(game ?? Game(title: ""), platform: platform, processes: running)
        })
    }

    /// Undoes a save restore that a crash or quit cut short.
    func recoverInterruptedRestore() {
        guard let journal = saveManager(for: nil).pendingRestore() else { return }
        let game = library.games.first { SaveBackupManager.key(for: $0) == journal.gameKey || $0.id.uuidString == journal.gameKey }
        if let notice = saveManager(for: game).recoverInterruptedRestore() { library.notices.append(notice) }
    }

    var steamAccount: String? {
        let accounts = discoveryPaths.steam.accounts()
        return accounts.first { $0.id == library.settings.steamAccount }?.id ?? accounts.first?.id
    }

    var artworkService: ArtworkFetchService { ArtworkFetchService(apiKey: Keychain.read(Keychain.steamGridDB)) }

    /// Picks up playtime that Steam and Ryujinx recorded since it was imported.
    func refreshImportedPlaytime() {
        refreshSteamInstalls()
        guard library.entries.contains(where: { [.steam, .ryujinx].contains($0.profile.platform) })
                || library.log.adjustments.contains(where: { $0.source != nil }) else { return }
        let paths = discoveryPaths
        var accounts = Set(library.log.adjustments.compactMap { $0.source?.platform == .steam ? $0.source?.account : nil })
        if let steamAccount { accounts.insert(steamAccount) }
        let wanted = accounts
        Task {
            let current = await Task.detached { () -> [ImportSource] in
                var sources = RyujinxService(dataFolder: paths.ryujinxData).records().values.map {
                    ImportSource(platform: .ryujinx, externalID: $0.titleID, totalSeconds: $0.seconds, lastPlayed: $0.lastPlayed)
                }
                for account in wanted {
                    sources += paths.steam.playtime(account: account).map {
                        ImportSource(platform: .steam, externalID: String($0.key), account: account,
                                     totalSeconds: $0.value.seconds, lastPlayed: $0.value.lastPlayed)
                    }
                }
                return sources
            }.value
            library.refreshImportedPlaytime(current)
        }
    }

    private func refreshSteamInstalls() {
        guard library.entries.contains(where: { $0.profile.platform == .steam }) else { return }
        let steam = discoveryPaths.steam
        Task {
            let folders = await Task.detached {
                Dictionary(steam.games().filter(\.isInstalled).map { ($0.appID, $0.installPath) }, uniquingKeysWith: { first, _ in first })
            }.value
            library.updateSteamInstalls(folders)
        }
    }

    func fetchMissingArtwork() {
        guard library.settings.autoFetchArtwork, !isFetchingArtwork else { return }
        isFetchingArtwork = true
        let service = artworkService
        Task {
            defer { isFetchingArtwork = false }
            await library.fetchMissingDetails(service, online: true)
        }
    }

    /// Platforms with something in them, plus the one being shown.
    var availablePlatforms: [Platform] {
        let present = Set(library.entries.map(\.profile.platform))
        return Platform.allCases.filter { present.contains($0) || $0 == platform }
    }

    // MARK: - Selection and navigation

    var visibleEntries: [LibraryEntry] {
        LibraryFilter.apply(library.entries(matching: searchText), platform: platform, section: section,
                            sort: library.settings.sort, collections: library.collections, log: library.log)
    }

    func showPlatform(_ platform: Platform?) {
        withAnimation(Theme.spring) { self.platform = platform }
        syncFocus()
    }

    /// The sidebar choice, or everything if its collection is gone.
    var section: LibrarySection {
        if case .collection(let id) = library.settings.section, library.collection(id) == nil { return .all }
        return library.settings.section
    }

    func showSection(_ section: LibrarySection) {
        withAnimation(Theme.spring) { library.updateSettings { $0.section = section } }
    }

    func showSort(_ sort: LibrarySort) {
        withAnimation(Theme.spring) { library.updateSettings { $0.sort = sort } }
    }

    func editCollection(_ id: UUID?, adding gameID: UUID? = nil) {
        overlay = .collection(id, adding: gameID)
    }

    func confirmDeleteCollection(_ collection: GameCollection) {
        confirmation = Confirmation(
            title: "Delete “\(collection.name)”?",
            message: "The games stay in your library, with their playtime. Only the collection goes.",
            actionLabel: "Delete Collection"
        ) { [self] in
            overlay = nil
            library.deleteCollection(collection.id)
        }
    }

    var selected: LibraryEntry? {
        let entries = visibleEntries
        return entries.first { $0.id == selectedID } ?? entries.first
    }

    func select(_ id: UUID) {
        guard selectedID != id else { return }
        selectedID = id
        library.updateSettings { $0.lastSelectedProfileID = id }
    }

    func show(_ screen: Screen) {
        guard self.screen != screen else { return }
        focus.reset()
        withAnimation(.smooth(duration: 0.3)) { self.screen = screen }
        syncFocus()
    }

    func openDetail(_ id: UUID) {
        select(id)
        show(.detail(id))
    }

    /// Points input at the top layer once its views exist.
    func syncFocus() {
        focus.activeLevel = confirmation != nil || !library.notices.isEmpty ? 2 : overlay != nil ? 1 : 0
        focus.reset()
        Task {
            try? await Task.sleep(for: .milliseconds(80))
            focus.ensureFocus()
        }
    }

    // MARK: - Launching

    var canLaunch: Bool { !isLaunching && sessions.phase == .idle }

    /// The "Play" action from anywhere.
    func play(_ entry: LibraryEntry) {
        select(entry.id)
        if case .steam(let id, let folder) = entry.profile.target,
           LaunchService.steamFolder(appID: id, stored: folder) == nil {
            confirmation = Confirmation(
                title: "Install \(entry.game.title)?",
                message: "It is not installed. Steam can open its install window. A game without a Mac version cannot be installed on this Mac.",
                actionLabel: "Open Steam"
            ) {
                NSWorkspace.shared.open(LaunchService.steamInstallURL(id))
            }
        } else if sessions.phase != .idle {
            overlay = .nowPlaying
        } else if library.settings.launchBehavior == .immediate {
            launch(entry)
        } else {
            system.refresh()
            overlayOpened = .now
            overlay = .preLaunch(entry.id)
        }
    }

    func launch(_ entry: LibraryEntry) {
        // The delay stops one press from both opening and confirming the pre-launch screen.
        guard canLaunch, Date.now.timeIntervalSince(overlayOpened) > 0.35 else { return }
        isLaunching = true
        overlay = .nowPlaying
        LaunchService.scrubEnvironment(keys: library.games.flatMap(\.profiles).flatMap(\.environment).map(\.key))
        let started = Date.now
        Task {
            defer { isLaunching = false }
            do {
                let game = try await LaunchService().launch(entry.profile)
                sessions.begin(game, entry: entry, launchDate: started)
            } catch {
                overlay = nil
                library.notices.append("\(entry.title) could not be launched.\n\n\(error.localizedDescription)")
            }
        }
    }

    // MARK: - Input

    func startInput() {
        controllers.settings = { [library] in library.settings }
        controllers.onAction = { [weak self] action in self?.handle(action, fromController: true) }
        controllers.start()
        guard monitors.isEmpty else { return }
        let keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let handled = MainActor.assumeIsolated { self?.handle(event) ?? false }
            return handled ? nil : event
        }
        let clicks = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            MainActor.assumeIsolated { self?.focus.showsRing = false }
            return event
        }
        monitors = [keys, clicks].compactMap { $0 }
    }

    private func handle(_ event: NSEvent) -> Bool {
        guard editor == nil, let window = event.window, window.sheetParent == nil,
              event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        if window.firstResponder is NSText {
            // Escape or Return leaves the search box.
            guard [53, 36].contains(event.keyCode) else { return false }
            window.makeFirstResponder(nil)
            return true
        }
        let action: InputAction? = switch event.keyCode {
        case 123: .left
        case 124: .right
        case 125: .down
        case 126: .up
        case 36, 76, 49: .confirm
        case 53: .back
        case 34: .details
        case 3: .favorite
        case 33: .previousTab
        case 30: .nextTab
        default: nil
        }
        guard let action else { return false }
        handle(action, fromController: false)
        return true
    }

    func handle(_ action: InputAction, fromController: Bool) {
        usingController = fromController
        if editor != nil {
            if action == .back { editor = nil }
            return
        }
        let wasHidden = !focus.showsRing
        focus.showsRing = true
        focus.activeLevel = confirmation != nil || !library.notices.isEmpty ? 2 : overlay != nil ? 1 : 0

        switch action {
        case .up, .down, .left, .right:
            if wasHidden { focus.ensureFocus() }
            withAnimation(Theme.spring) { focus.move(action) }
        case .confirm:
            focus.confirm()
        case .details:
            focus.details()
        case .back:
            back()
        case .favorite:
            guard overlay == nil, confirmation == nil else { return }
            if case .detail(let id) = screen {
                library.toggleFavorite(id)
            } else if screen == .library, let selected {
                library.toggleFavorite(selected.id)
            }
        case .settings:
            if confirmation == nil {
                overlay = nil
                show(.settings)
            }
        case .previousTab, .nextTab:
            guard overlay == nil, confirmation == nil else { return }
            let offset = action == .nextTab ? 1 : -1
            // On the library, the shoulder buttons move between platforms.
            if screen == .library {
                let filters: [Platform?] = [nil] + availablePlatforms
                let current = filters.firstIndex(of: platform) ?? 0
                showPlatform(filters[(current + offset + filters.count) % filters.count])
                return
            }
            let index = Screen.tabs.firstIndex(of: screen) ?? 0
            show(Screen.tabs[(index + offset + Screen.tabs.count) % Screen.tabs.count])
        }
    }

    private func back() {
        if !library.notices.isEmpty {
            library.notices.removeFirst()
            syncFocus()
        } else if confirmation != nil {
            confirmation = nil
        } else if overlay != nil {
            overlay = nil
        } else if case .artwork(let id) = screen {
            show(.detail(id))
        } else if screen != .library {
            show(.library)
        } else {
            searchText = ""
        }
    }

    // MARK: - Confirmations

    func confirmRemoveProfile(_ entry: LibraryEntry) {
        confirmation = Confirmation(
            title: "Remove “\(entry.title)”?",
            message: "It leaves the library. Its play history is kept and you can restore it in Settings. No game files are touched.",
            actionLabel: "Remove"
        ) { [self] in
            library.remove(profileID: entry.id)
            show(.library)
        }
    }

    func confirmRemoveGame(_ game: Game) {
        confirmation = Confirmation(
            title: "Remove “\(game.title)” and all its profiles?",
            message: "They leave the library. Play history is kept and you can restore them in Settings. No game files are touched.",
            actionLabel: "Remove Game"
        ) { [self] in
            library.remove(gameID: game.id)
            show(.library)
        }
    }

    func confirmQuitSteam() {
        confirmation = Confirmation(
            title: "Force-quit Steam?",
            message: "Steam closes immediately. Any game download in progress stops.",
            actionLabel: "Force-Quit Steam"
        ) { [self] in
            system.forceQuitSteam()
        }
    }

    func confirmQuitGame() {
        confirmation = Confirmation(
            title: "Force-quit the game?",
            message: "Progress you have not saved in the game will be lost.",
            actionLabel: "Force-Quit"
        ) { [self] in
            sessions.forceQuit()
        }
    }
}
