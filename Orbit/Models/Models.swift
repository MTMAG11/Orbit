import Foundation

// MARK: - Library

enum Platform: String, Codable, CaseIterable, Sendable {
    case steam, epic, gog, battlenet, gaijin, nxnative, ryujinx, mac, crossover

    var label: String {
        switch self {
        case .nxnative: "nxnative"
        case .ryujinx: "Ryujinx"
        case .steam: "Steam"
        case .epic: "Epic"
        case .gog: "GOG"
        case .battlenet: "Battle.net"
        case .gaijin: "Gaijin"
        case .mac: "Mac"
        case .crossover: "CrossOver"
        }
    }
}

struct GameMetadata: Codable, Hashable, Sendable {
    var developer = ""
    var publisher = ""
    var releaseYear = ""
    var genre = ""
    var summary = ""

    var isEmpty: Bool { [developer, publisher, releaseYear, genre, summary].allSatisfy(\.isEmpty) }
}

struct Game: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var title: String
    var sortIndex = 0
    var coverFile: String?
    var heroFile: String?
    var profiles: [LaunchProfile] = []
    /// Set when removed from the library. Sessions are kept.
    var archivedAt: Date?
    var titleID: String?
    var metadata: GameMetadata?
    /// Save folders the user picked, by platform.
    var saveFolders: [String: String]?

    var activeProfiles: [LaunchProfile] {
        profiles.filter { $0.archivedAt == nil }.sorted { $0.sortIndex < $1.sortIndex }
    }
}

struct LaunchProfile: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var name: String
    /// Card title. When empty it is derived from the game and profile names.
    var customTitle: String?
    var platformLabel: String
    var isModded = false
    var sortIndex = 0
    var coverFile: String?
    var heroFile: String?
    var target: LaunchTarget
    var environment: [EnvVar] = []
    var archivedAt: Date?
    var addedAt: Date?
    var isFavorite: Bool?
    /// For CrossOver: the program to time, when it is not the one launched.
    var processName: String?

    var platform: Platform {
        switch target {
        case .ryujinx: .ryujinx
        case .steam: .steam
        case .crossover: .crossover
        case .epic: .epic
        // Which store a Mac app came from is told by its label.
        case .appBundle:
            [Platform.nxnative, .gog, .battlenet, .gaijin].first { platformLabel.caseInsensitiveCompare($0.label) == .orderedSame } ?? .mac
        }
    }
}

enum LaunchTarget: Codable, Hashable, Sendable {
    case appBundle(path: String)
    case ryujinx(emulatorPath: String, romPath: String)
    case steam(appID: Int, installPath: String)
    case crossover(bottlePath: String, executable: String)
    /// Opened through the Epic Games Launcher, which signs the player in.
    case epic(appID: String, installPath: String)

    static let defaultRyujinxPath = "/Applications/Ryujinx.app"

    /// Files that must exist for this target to launch.
    var requiredPaths: [String] {
        switch self {
        case .appBundle(let path): [path]
        case .ryujinx(let emulator, let rom): [emulator, rom]
        case .steam(_, let install): [install]
        case .crossover(let bottle, let executable): [bottle, executable]
        case .epic(_, let install): [install]
        }
    }
}

struct EnvVar: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var key: String
    var value: String
    var isEnabled = true
    /// The value is a `:`-separated list of paths that must all exist.
    var isPathList = false

    static func isValidKey(_ key: String) -> Bool {
        key.wholeMatch(of: /[A-Za-z_][A-Za-z0-9_]*/) != nil
    }
}

/// One card in the library: a profile together with its game.
struct LibraryEntry: Identifiable, Hashable, Sendable {
    var game: Game
    var profile: LaunchProfile

    var id: UUID { profile.id }

    var title: String {
        if let custom = profile.customTitle, !custom.isEmpty { return custom }
        return game.activeProfiles.count > 1 ? "\(game.title) (\(profile.name))" : game.title
    }

    var coverFile: String? { profile.coverFile ?? game.coverFile }
    var heroFile: String? { profile.heroFile ?? game.heroFile }
}

// MARK: - Playtime

struct ProcessIdentity: Codable, Hashable, Sendable {
    var pid: Int32
    var startTime: Date
    var executablePath: String
}

enum SessionEndReason: String, Codable, Sendable {
    case exited, recovered, launcherQuit
}

struct PlaySession: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var gameID: UUID
    var profileID: UUID
    var titleSnapshot: String
    var profileSnapshot: String
    var start: Date
    var end: Date?
    var lastHeartbeat: Date
    var excludedSeconds: TimeInterval = 0
    var processes: [ProcessIdentity] = []
    var endReason: SessionEndReason?
    /// The platform's game, so that a changed or removed profile still counts once.
    var identity: String?
    /// The Steam account signed in at the time.
    var account: String?
    /// Time away from the game. Steam and Ryujinx still count it.
    var idleSeconds: TimeInterval?

    var duration: TimeInterval {
        max(0, (end ?? lastHeartbeat).timeIntervalSince(start) - excludedSeconds - (idleSeconds ?? 0))
    }
}

/// Where an imported total came from, so importing again replaces it instead of adding.
struct ImportSource: Codable, Hashable, Sendable {
    var platform: Platform
    var externalID: String
    var account = ""
    /// The platform's own total at the time of import.
    var totalSeconds: TimeInterval
    var lastPlayed: Date?
}

struct TimeAdjustment: Codable, Identifiable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable { case imported, correction }

    var id = UUID()
    var profileID: UUID
    /// May be negative for corrections.
    var seconds: TimeInterval
    var date: Date
    var note = ""
    var kind: Kind
    var sessionID: UUID?
    var source: ImportSource?
}

/// A game Orbit started and is still watching, kept so tracking survives a restart.
struct PendingLaunch: Codable, Equatable, Sendable {
    var gameID: UUID
    var profileID: UUID
    var title: String
    var profileName: String
    var launchDate: Date
    var bundlePath: String
    /// The process that is the game itself, when the bundle starts a settings window first.
    var engineName: String?
    var processes: [ProcessIdentity]
    /// Identifies a game by its command line, for Windows programs.
    var matchArgument: String?
    /// Set when another app starts the game, which may take a while.
    var appearBy: Date?
    var identity: String?
    var account: String?
}

struct SessionLog: Codable, Equatable, Sendable {
    var sessions: [PlaySession] = []
    var adjustments: [TimeAdjustment] = []
    var pending: PendingLaunch?

    /// Tracked time including any correction made to this session.
    func effectiveDuration(of session: PlaySession) -> TimeInterval {
        let correction = adjustments.filter { $0.sessionID == session.id }.reduce(0) { $0 + $1.seconds }
        return max(0, session.duration + correction)
    }
}

struct PlaytimeSummary: Equatable, Sendable {
    var trackedSeconds: TimeInterval = 0
    var manualSeconds: TimeInterval = 0
    var sessionCount = 0
    var longestSeconds: TimeInterval = 0
    var lastPlayed: Date?

    var totalSeconds: TimeInterval { max(0, trackedSeconds + manualSeconds) }
    var averageSeconds: TimeInterval { sessionCount == 0 ? 0 : trackedSeconds / Double(sessionCount) }

    init() {}

    init(log: SessionLog, profileIDs: Set<UUID>) {
        for session in log.sessions where profileIDs.contains(session.profileID) {
            let duration = log.effectiveDuration(of: session)
            trackedSeconds += duration
            sessionCount += 1
            longestSeconds = max(longestSeconds, duration)
            let played = session.end ?? session.lastHeartbeat
            lastPlayed = max(lastPlayed ?? played, played)
        }
        for adjustment in log.adjustments where profileIDs.contains(adjustment.profileID) && adjustment.sessionID == nil {
            manualSeconds += adjustment.seconds
            if let played = adjustment.source?.lastPlayed {
                lastPlayed = max(lastPlayed ?? played, played)
            }
        }
    }
}

// MARK: - Settings

enum LibraryLayout: String, Codable, CaseIterable, Sendable {
    case grid, carousel

    var label: String { self == .grid ? "Grid" : "Carousel" }
    var symbol: String { self == .grid ? "square.grid.2x2" : "rectangle.split.3x1" }
}

enum LaunchBehavior: String, Codable, CaseIterable, Sendable {
    case preLaunch, immediate

    var label: String { self == .preLaunch ? "Show pre-launch screen" : "Start immediately" }
}

/// What a controller does, independent of which button is pressed.
enum InputAction: String, Codable, CaseIterable, Sendable {
    case up, down, left, right, confirm, back, details, favorite, settings, previousTab, nextTab

    static let remappable: [InputAction] = [.confirm, .back, .details, .favorite, .settings]

    var label: String {
        switch self {
        case .confirm: "Select / Play"
        case .back: "Back"
        case .details: "Game details"
        case .favorite: "Favorite"
        case .settings: "Open settings"
        default: rawValue
        }
    }
}

enum PadButton: String, Codable, CaseIterable, Sendable {
    case automatic, bottom, right, left, top, menu, options

    var label: String {
        switch self {
        case .automatic: "Automatic"
        case .bottom: "Bottom button"
        case .right: "Right button"
        case .left: "Left button"
        case .top: "Top button"
        case .menu: "Options / +"
        case .options: "Create / −"
        }
    }
}

/// A list of games the user keeps. Membership is by game, so it covers all its profiles.
struct GameCollection: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var name: String
    var symbol = GameCollection.symbols[0]
    var gameIDs: [UUID] = []

    static let symbols = ["square.stack", "bookmark", "play.circle", "checkmark.seal", "flag", "person.2",
                          "heart", "trophy", "moon.stars", "flame", "sparkles", "gamecontroller"]
    static let suggestions = [("Backlog", "bookmark"), ("Currently Playing", "play.circle"), ("Finished", "checkmark.seal"),
                              ("Multiplayer", "person.2"), ("Nintendo Exclusives", "gamecontroller")]
}

/// What the sidebar has selected.
enum LibrarySection: Codable, Hashable, Sendable {
    case all, favorites
    case collection(UUID)
}

enum LibrarySort: String, Codable, CaseIterable, Sendable {
    /// The order set with Move Earlier and Move Later.
    case custom, alphabetical, mostPlayed, recentlyPlayed, recentlyAdded, favoritesFirst

    var label: String {
        switch self {
        case .custom: "My Order"
        case .alphabetical: "Alphabetical"
        case .mostPlayed: "Most Played"
        case .recentlyPlayed: "Recently Played"
        case .recentlyAdded: "Recently Added"
        case .favoritesFirst: "Favorites First"
        }
    }
}

struct AppSettings: Codable, Equatable, Sendable {
    var layout = LibraryLayout.carousel
    var launchBehavior = LaunchBehavior.preLaunch
    var openInFullScreen = false
    var rememberSelection = true
    var lastSelectedProfileID: UUID?
    var excludeSleep = true
    var excludeBackground = true
    /// Minutes without input after which time stops counting. Zero counts everything.
    var idleMinutes = 5
    var trackOutsideOrbit = true
    /// Platform totals the user deleted, which are not brought back.
    var ignoredImports: [String] = []
    var minimumSessionSeconds = 10
    var stickThreshold = 0.55
    var repeatInterval = 0.14
    var buttonMapping: [String: PadButton] = [:]
    var section = LibrarySection.all
    var sort = LibrarySort.custom
    var ryujinxDataPath: String?
    var ryujinxAppPath = LaunchTarget.defaultRyujinxPath
    var appFolders: [String] = []
    var includeAllApps = false
    var nxnativeFolders: [String] = []
    /// Sources switched off on the Sources screen.
    var hiddenSources: [String] = [Platform.crossover.rawValue]
    var didSetUp = false
    var steamAccount: String?
    var autoFetchArtwork = true

    init() {}

    private enum LegacyKeys: String, CodingKey { case collection }

    private enum FormerKeys: String, CodingKey { case trackOutsideNexus }

    /// Missing keys take their defaults, so later versions can add settings.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            (try? values.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        layout = read(.layout, layout)
        launchBehavior = read(.launchBehavior, launchBehavior)
        openInFullScreen = read(.openInFullScreen, openInFullScreen)
        rememberSelection = read(.rememberSelection, rememberSelection)
        lastSelectedProfileID = try? values.decodeIfPresent(UUID.self, forKey: .lastSelectedProfileID)
        excludeSleep = read(.excludeSleep, excludeSleep)
        excludeBackground = read(.excludeBackground, excludeBackground)
        idleMinutes = read(.idleMinutes, idleMinutes)
        // The setting was saved as "trackOutsideNexus" before the rename.
        let former = try? decoder.container(keyedBy: FormerKeys.self)
        trackOutsideOrbit = read(.trackOutsideOrbit, (try? former?.decodeIfPresent(Bool.self, forKey: .trackOutsideNexus)) ?? trackOutsideOrbit)
        ignoredImports = read(.ignoredImports, ignoredImports)
        minimumSessionSeconds = read(.minimumSessionSeconds, minimumSessionSeconds)
        stickThreshold = read(.stickThreshold, stickThreshold)
        repeatInterval = read(.repeatInterval, repeatInterval)
        buttonMapping = read(.buttonMapping, buttonMapping)
        section = read(.section, section)
        sort = read(.sort, sort)
        // 1.1 kept one "show" choice that was partly a filter and partly an order.
        let legacy = try decoder.container(keyedBy: LegacyKeys.self)
        if !values.contains(.sort), let old = try? legacy.decodeIfPresent(String.self, forKey: .collection) {
            if old == "favorites" { section = .favorites } else { sort = LibrarySort(rawValue: old) ?? .custom }
        }
        ryujinxDataPath = try? values.decodeIfPresent(String.self, forKey: .ryujinxDataPath)
        ryujinxAppPath = read(.ryujinxAppPath, ryujinxAppPath)
        appFolders = read(.appFolders, appFolders)
        includeAllApps = read(.includeAllApps, includeAllApps)
        nxnativeFolders = read(.nxnativeFolders, nxnativeFolders)
        hiddenSources = read(.hiddenSources, hiddenSources)
        didSetUp = read(.didSetUp, didSetUp)
        steamAccount = try? values.decodeIfPresent(String.self, forKey: .steamAccount)
        autoFetchArtwork = read(.autoFetchArtwork, autoFetchArtwork)
    }
}
