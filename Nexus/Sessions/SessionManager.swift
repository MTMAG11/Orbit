import AppKit
import Observation

/// Turns the life of a launched game into play sessions.
@MainActor
@Observable
final class SessionManager {
    enum Phase: Equatable {
        case idle
        /// Launched, but the game itself has not started (e.g. its settings window is open).
        case waiting
        case playing
    }

    private(set) var phase = Phase.idle
    private(set) var activeSessionID: UUID?

    private let library: GameLibraryManager
    private let processes: @Sendable () -> [ProcessSnapshot]
    private let steamAccount: () -> String?
    @ObservationIgnored private var tracker: GameTracker?
    @ObservationIgnored private var watchers: [Int32: any DispatchSourceProcess] = [:]
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var activity: (any NSObjectProtocol)?
    @ObservationIgnored private var sleepStart: Date?
    @ObservationIgnored private var lastAlive: Date?
    @ObservationIgnored private var hasPlayed = false
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []

    init(library: GameLibraryManager, processes: @escaping @Sendable () -> [ProcessSnapshot] = { ProcessTable.snapshot() },
         steamAccount: @escaping () -> String? = { SteamService().signedInAccount() }) {
        self.library = library
        self.steamAccount = steamAccount
        self.processes = processes
        let center = NSWorkspace.shared.notificationCenter
        observers = [
            center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.willSleep(at: .now) }
            },
            center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.didWake(at: .now) }
            },
        ]
        recover()
    }

    var activeProfileID: UUID? { library.log.pending?.profileID }

    var activeSession: PlaySession? {
        library.log.sessions.first { $0.id == activeSessionID }
    }

    func elapsed(at now: Date = .now) -> TimeInterval {
        guard let session = activeSession else { return 0 }
        return max(0, now.timeIntervalSince(session.start) - session.excludedSeconds)
    }

    // MARK: - Lifecycle

    /// Call once the game process exists.
    func begin(_ game: LaunchedGame, entry: LibraryEntry, launchDate: Date) {
        let snapshot = processes()
        let root = snapshot.first { $0.pid == game.pid }?.identity
        let pending = PendingLaunch(
            gameID: entry.game.id, profileID: entry.id, title: entry.title, profileName: entry.profile.name,
            launchDate: launchDate, bundlePath: game.bundlePath, engineName: game.engineName,
            processes: root.map { [$0] } ?? [],
            matchArgument: game.matchArgument, appearBy: game.appearBy,
            identity: PlaytimeIdentity.of(entry.profile, in: entry.game),
            account: entry.profile.platform == .steam ? steamAccount() : nil
        )
        library.updateLog { $0.pending = pending }
        hasPlayed = false
        lastAlive = nil
        watch(pending)
        apply(snapshot, now: .now)
    }

    /// Re-attaches to a game that is still running, and closes sessions that are not.
    private func recover() {
        let pending = library.log.pending
        let snapshot = pending == nil ? [] : processes()
        var resumed: UUID?

        if let pending {
            var probe = Self.tracker(for: pending)
            let stillStarting = pending.appearBy.map { $0 > .now } ?? false
            if probe.update(snapshot).anyAlive || stillStarting {
                resumed = library.log.sessions.last { $0.end == nil && $0.profileID == pending.profileID }?.id
                activeSessionID = resumed
                hasPlayed = resumed != nil
                watch(pending)
            } else {
                library.updateLog { $0.pending = nil }
            }
        }

        library.updateLog { log in
            for index in log.sessions.indices where log.sessions[index].end == nil && log.sessions[index].id != resumed {
                log.sessions[index].end = log.sessions[index].lastHeartbeat
                log.sessions[index].endReason = .recovered
            }
        }
        if tracker != nil { apply(snapshot, now: .now) }
    }

    private static func tracker(for pending: PendingLaunch) -> GameTracker {
        GameTracker(bundlePath: pending.bundlePath, engineName: pending.engineName,
                    launchDate: pending.launchDate, known: pending.processes,
                    matchArgument: pending.matchArgument, startedElsewhere: pending.appearBy != nil)
    }

    private func watch(_ pending: PendingLaunch) {
        tracker = Self.tracker(for: pending)
        phase = activeSessionID == nil ? .waiting : .playing
        // Keeps App Nap from slowing the checks while the game is in front.
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Tracking playtime")

        // Exit and fork events arrive immediately; this pass also finds children they miss.
        scanTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                await self?.scan()
            }
        }
    }

    private func scan() async {
        guard tracker != nil else { return }
        let source = processes
        let snapshot = await Task.detached { source() }.value
        apply(snapshot, now: .now)
    }

    /// Advances the state from one process list.
    func apply(_ snapshot: [ProcessSnapshot], now: Date) {
        guard var current = tracker, let pending = library.log.pending else { return }
        let status = current.update(snapshot)
        tracker = current

        if status.anyAlive && current.known != pending.processes {
            library.updateLog { $0.pending?.processes = current.known }
        }
        updateWatchers(for: current.known)

        if !status.game.isEmpty {
            if activeSessionID == nil {
                startSession(pending, processes: status.game, now: now)
            } else if let session = activeSession, now.timeIntervalSince(session.lastHeartbeat) >= 30 {
                updateActive { $0.lastHeartbeat = now }
            }
        } else if activeSessionID != nil {
            endSession(at: now, reason: .exited)
            phase = .waiting
        }

        if status.anyAlive {
            lastAlive = now
        } else if !mayStillAppear(pending, now: now) {
            finish(pending, now: now)
        }
    }

    /// Another app starts the game: allow time for it, and for a launcher handing over to the game.
    private func mayStillAppear(_ pending: PendingLaunch, now: Date) -> Bool {
        guard let deadline = pending.appearBy else { return false }
        if let lastAlive { return now.timeIntervalSince(lastAlive) < 10 }
        return now < deadline
    }

    /// Gives up on a game that has not started.
    func stopWaiting() {
        guard phase == .waiting else { return }
        stopWatching()
    }

    private func startSession(_ pending: PendingLaunch, processes: [ProcessSnapshot], now: Date) {
        let started = processes.map(\.start).min() ?? now
        let session = PlaySession(
            gameID: pending.gameID, profileID: pending.profileID,
            titleSnapshot: pending.title, profileSnapshot: pending.profileName,
            start: min(max(started, pending.launchDate), now), lastHeartbeat: now,
            processes: processes.map(\.identity),
            identity: pending.identity, account: pending.account
        )
        library.updateLog { $0.sessions.append(session) }
        activeSessionID = session.id
        hasPlayed = true
        phase = .playing
    }

    private func endSession(at now: Date, reason: SessionEndReason) {
        guard let id = activeSessionID else { return }
        let minimum = TimeInterval(library.settings.minimumSessionSeconds)
        updateActive {
            $0.end = now
            $0.lastHeartbeat = now
            $0.endReason = reason
        }
        // Very short runs are usually a failed start or a warm-up pass, not play.
        library.updateLog { log in
            log.sessions.removeAll { $0.id == id && $0.duration < minimum }
        }
        activeSessionID = nil
    }

    private func finish(_ pending: PendingLaunch, now: Date) {
        let lifetime = now.timeIntervalSince(pending.launchDate)
        if pending.appearBy != nil {
            if !hasPlayed {
                let hint = pending.matchArgument.map { " It was looking for \($0); if the game runs as another program, set it under Edit." } ?? ""
                library.notices.append("Nexus did not see \(pending.title) start, so no playtime was recorded.\(hint)")
            }
        } else if !hasPlayed && lifetime < 4 {
            library.notices.append("\(pending.title) quit right after starting. No playtime was recorded.")
        } else if !hasPlayed && pending.engineName != nil && lifetime > 60 {
            library.notices.append("\(pending.title) closed without Nexus seeing the game itself start, so no playtime was recorded. If you did play, add the time from the game's details.")
        }
        stopWatching()
    }

    private func stopWatching() {
        scanTask?.cancel()
        scanTask = nil
        watchers.values.forEach { $0.cancel() }
        watchers = [:]
        tracker = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        library.updateLog { $0.pending = nil }
        phase = .idle
    }

    private func updateWatchers(for known: [ProcessIdentity]) {
        let live = Set(known.map(\.pid))
        for (pid, source) in watchers where !live.contains(pid) {
            source.cancel()
            watchers[pid] = nil
        }
        for pid in live where watchers[pid] == nil {
            let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: [.exit, .fork, .exec], queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated {
                    _ = Task { await self?.scan() }
                }
            }
            source.resume()
            watchers[pid] = source
        }
    }

    private func updateActive(_ change: (inout PlaySession) -> Void) {
        guard let id = activeSessionID else { return }
        library.updateLog { log in
            guard let index = log.sessions.firstIndex(where: { $0.id == id }) else { return }
            change(&log.sessions[index])
        }
    }

    // MARK: - Sleep

    func willSleep(at now: Date) {
        sleepStart = now
        updateActive { $0.lastHeartbeat = now }
    }

    func didWake(at now: Date) {
        defer { sleepStart = nil }
        guard let sleepStart else { return }
        let excluded = library.settings.excludeSleep ? now.timeIntervalSince(sleepStart) : 0
        updateActive {
            $0.excludedSeconds += excluded
            $0.lastHeartbeat = now
        }
    }

    // MARK: - Force quit

    /// Kills only processes still matching the ones this launch owns.
    func forceQuit() {
        guard var current = tracker else { return }
        _ = current.update(processes())
        for process in current.known {
            kill(process.pid, SIGKILL)
        }
    }
}
