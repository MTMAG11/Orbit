import Foundation
import Observation

/// Owns the library, the session log and the settings. Every change is saved at once.
@MainActor
@Observable
final class GameLibraryManager {
    private(set) var games: [Game] = []
    private(set) var log = SessionLog()
    private(set) var settings = AppSettings()
    /// Messages waiting to be shown to the user.
    var notices: [String] = []

    let persistence: PersistenceManager
    let artwork: ArtworkStore

    init(persistence: PersistenceManager) {
        self.persistence = persistence
        artwork = ArtworkStore(root: persistence.root)
        do {
            try persistence.prepareDirectories()
        } catch {
            notices.append("The data folder could not be created at \(persistence.root.path): \(error.localizedDescription)")
        }
        reload()
        do {
            try persistence.backupDailyIfNeeded()
        } catch {
            notices.append("The daily backup failed: \(error.localizedDescription)")
        }
    }

    func reload() {
        persistence.flush()
        let storedGames = persistence.load([Game].self, from: .games)
        let storedLog = persistence.load(SessionLog.self, from: .sessions)
        let storedSettings = persistence.load(AppSettings.self, from: .settings)
        notices += [storedGames.notice, storedLog.notice, storedSettings.notice].compactMap { $0 }

        log = storedLog.value ?? SessionLog()
        settings = storedSettings.value ?? AppSettings()
        if let value = storedGames.value {
            games = value
        } else {
            games = SeedData.games()
            saveGames()
        }
    }

    // MARK: - Queries

    var entries: [LibraryEntry] {
        games.filter { $0.archivedAt == nil }
            .sorted { $0.sortIndex < $1.sortIndex }
            .flatMap { game in game.activeProfiles.map { LibraryEntry(game: game, profile: $0) } }
    }

    func entries(matching query: String) -> [LibraryEntry] {
        let needle = query.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return entries }
        return entries.filter { entry in
            [entry.title, entry.game.title, entry.profile.name, entry.profile.platformLabel]
                .contains { $0.localizedStandardContains(needle) }
        }
    }

    func entry(_ profileID: UUID) -> LibraryEntry? {
        entries.first { $0.id == profileID }
    }

    func summary(profileID: UUID) -> PlaytimeSummary {
        PlaytimeSummary(log: log, profileIDs: [profileID])
    }

    /// Includes removed profiles, whose history still belongs to the game.
    func summary(game: Game) -> PlaytimeSummary {
        PlaytimeSummary(log: log, profileIDs: Set(game.profiles.map(\.id)))
    }

    var removedEntries: [LibraryEntry] {
        games.flatMap { game in
            game.profiles
                .filter { game.archivedAt != nil || $0.archivedAt != nil }
                .map { LibraryEntry(game: game, profile: $0) }
        }
    }

    // MARK: - Editing

    /// Adds or updates a profile. Pass a game that is not in the library to create it.
    func upsert(_ profile: LaunchProfile, in game: Game) {
        backup("edit")
        var profile = profile
        if let index = games.firstIndex(where: { $0.id == game.id }) {
            games[index].title = game.title
            games[index].coverFile = game.coverFile
            games[index].heroFile = game.heroFile
            games[index].archivedAt = nil
            if let existing = games[index].profiles.firstIndex(where: { $0.id == profile.id }) {
                games[index].profiles[existing] = profile
            } else {
                profile.sortIndex = (games[index].profiles.map(\.sortIndex).max() ?? -1) + 1
                games[index].profiles.append(profile)
            }
        } else {
            var newGame = game
            newGame.sortIndex = (games.map(\.sortIndex).max() ?? -1) + 1
            newGame.profiles = [profile]
            games.append(newGame)
        }
        saveGames()
    }

    @discardableResult
    func duplicate(profileID: UUID) -> UUID? {
        guard let entry = entry(profileID) else { return nil }
        var copy = entry.profile
        copy.id = UUID()
        copy.name += " Copy"
        copy.customTitle = entry.profile.customTitle.map { "\($0) Copy" }
        copy.environment = copy.environment.map { variable in
            var variable = variable
            variable.id = UUID()
            return variable
        }
        upsert(copy, in: entry.game)
        return copy.id
    }

    /// Hides a profile. Removing the last one removes the game. History is kept.
    func remove(profileID: UUID) {
        guard let (g, p) = indices(of: profileID) else { return }
        backup("remove")
        games[g].profiles[p].archivedAt = Date()
        if games[g].activeProfiles.isEmpty { games[g].archivedAt = Date() }
        saveGames()
    }

    func remove(gameID: UUID) {
        guard let index = games.firstIndex(where: { $0.id == gameID }) else { return }
        backup("remove")
        games[index].archivedAt = Date()
        saveGames()
    }

    func restore(profileID: UUID) {
        guard let (g, p) = indices(of: profileID) else { return }
        backup("restore-item")
        games[g].archivedAt = nil
        games[g].profiles[p].archivedAt = nil
        saveGames()
    }

    /// Moves a game one place earlier (-1) or later (+1) in the library.
    func moveGame(_ gameID: UUID, by offset: Int) {
        var order = games.filter { $0.archivedAt == nil }.sorted { $0.sortIndex < $1.sortIndex }.map(\.id)
        guard let index = order.firstIndex(of: gameID), order.indices.contains(index + offset) else { return }
        order.swapAt(index, index + offset)
        for (position, id) in order.enumerated() {
            if let i = games.firstIndex(where: { $0.id == id }) { games[i].sortIndex = position }
        }
        saveGames()
    }

    func moveProfile(_ profileID: UUID, by offset: Int) {
        guard let (g, _) = indices(of: profileID) else { return }
        var order = games[g].activeProfiles.map(\.id)
        guard let index = order.firstIndex(of: profileID), order.indices.contains(index + offset) else { return }
        order.swapAt(index, index + offset)
        for (position, id) in order.enumerated() {
            if let i = games[g].profiles.firstIndex(where: { $0.id == id }) { games[g].profiles[i].sortIndex = position }
        }
        saveGames()
    }

    func updateSettings(_ change: (inout AppSettings) -> Void) {
        var updated = settings
        change(&updated)
        guard updated != settings else { return }
        settings = updated
        persistence.save(settings, to: .settings, onError: report)
    }

    // MARK: - Playtime

    func updateLog(_ change: (inout SessionLog) -> Void) {
        var updated = log
        change(&updated)
        guard updated != log else { return }
        log = updated
        persistence.save(log, to: .sessions, onError: report)
    }

    func addImportedTime(profileID: UUID, seconds: TimeInterval, date: Date = .now, note: String = "") {
        backup("adjust")
        updateLog { $0.adjustments.append(TimeAdjustment(profileID: profileID, seconds: seconds, date: date, note: note, kind: .imported)) }
    }

    /// Records the difference between what was tracked and what it should have been.
    func correct(sessionID: UUID, to seconds: TimeInterval) {
        guard let session = log.sessions.first(where: { $0.id == sessionID }) else { return }
        backup("adjust")
        updateLog { log in
            log.adjustments.removeAll { $0.sessionID == sessionID }
            let delta = seconds - session.duration
            if delta != 0 {
                log.adjustments.append(TimeAdjustment(profileID: session.profileID, seconds: delta, date: .now, kind: .correction, sessionID: sessionID))
            }
        }
    }

    func deleteAdjustment(_ id: UUID) {
        backup("adjust")
        updateLog { $0.adjustments.removeAll { $0.id == id } }
    }

    // MARK: - Backups

    func backUpNow() {
        backup("manual")
    }

    func restore(_ backup: BackupInfo) {
        do {
            try persistence.restore(backup)
            reload()
        } catch {
            notices.append("The backup could not be restored: \(error.localizedDescription)")
        }
    }

    // MARK: - Private

    private func indices(of profileID: UUID) -> (Int, Int)? {
        for (g, game) in games.enumerated() {
            if let p = game.profiles.firstIndex(where: { $0.id == profileID }) { return (g, p) }
        }
        return nil
    }

    private func backup(_ reason: String) {
        do {
            try persistence.backup(reason: reason)
        } catch {
            notices.append("A backup could not be made: \(error.localizedDescription)")
        }
    }

    private func saveGames() {
        persistence.save(games, to: .games, onError: report)
    }

    private var report: @Sendable (String) -> Void {
        { [weak self] message in
            Task { @MainActor in self?.notices.append(message) }
        }
    }
}
