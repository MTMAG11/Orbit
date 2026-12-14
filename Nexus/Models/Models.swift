import Foundation

// MARK: - Library

struct Game: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var title: String
    var sortIndex = 0
    var coverFile: String?
    var heroFile: String?
    var profiles: [LaunchProfile] = []
    /// Set when removed from the library. Sessions are kept.
    var archivedAt: Date?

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
}

enum LaunchTarget: Codable, Hashable, Sendable {
    case appBundle(path: String)
    case ryujinx(emulatorPath: String, romPath: String)

    static let defaultRyujinxPath = "/Applications/Ryujinx.app"

    /// Files that must exist for this target to launch.
    var requiredPaths: [String] {
        switch self {
        case .appBundle(let path): [path]
        case .ryujinx(let emulator, let rom): [emulator, rom]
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

    var duration: TimeInterval {
        max(0, (end ?? lastHeartbeat).timeIntervalSince(start) - excludedSeconds)
    }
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
}

/// A game Nexus started and is still watching, kept so tracking survives a restart.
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
    case up, down, left, right, confirm, back, details, settings, previousTab, nextTab

    static let remappable: [InputAction] = [.confirm, .back, .details, .settings]

    var label: String {
        switch self {
        case .confirm: "Select / Play"
        case .back: "Back"
        case .details: "Game details"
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

struct AppSettings: Codable, Equatable, Sendable {
    var layout = LibraryLayout.carousel
    var launchBehavior = LaunchBehavior.preLaunch
    var openInFullScreen = false
    var rememberSelection = true
    var lastSelectedProfileID: UUID?
    var excludeSleep = true
    var minimumSessionSeconds = 10
    var stickThreshold = 0.55
    var repeatInterval = 0.14
    var buttonMapping: [String: PadButton] = [:]

    init() {}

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
        minimumSessionSeconds = read(.minimumSessionSeconds, minimumSessionSeconds)
        stickThreshold = read(.stickThreshold, stickThreshold)
        repeatInterval = read(.repeatInterval, repeatInterval)
        buttonMapping = read(.buttonMapping, buttonMapping)
    }
}
