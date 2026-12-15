import Foundation

/// Narrows the library by platform and sidebar section, then orders it.
enum LibraryFilter {
    static func apply(_ entries: [LibraryEntry], platform: Platform?, section: LibrarySection = .all,
                      sort: LibrarySort = .custom, collections: [GameCollection] = [], log: SessionLog) -> [LibraryEntry] {
        var result = platform.map { wanted in entries.filter { $0.profile.platform == wanted } } ?? entries
        switch section {
        case .all:
            break
        case .favorites:
            result = result.filter { $0.profile.isFavorite == true }
        case .collection(let id):
            // A collection that no longer exists shows everything.
            if let members = collections.first(where: { $0.id == id }).map({ Set($0.gameIDs) }) {
                result = result.filter { members.contains($0.game.id) }
            }
        }

        switch sort {
        case .custom:
            return result
        case .alphabetical:
            return ordered(result) { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .favoritesFirst:
            return ordered(result) { ($0.profile.isFavorite == true) && ($1.profile.isFavorite != true) }
        case .recentlyAdded:
            return ordered(result) { ($0.profile.addedAt ?? .distantPast) > ($1.profile.addedAt ?? .distantPast) }
        case .mostPlayed, .recentlyPlayed:
            let summaries = Dictionary(result.map { ($0.id, PlaytimeSummary(log: log, profileIDs: [$0.id])) },
                                       uniquingKeysWith: { first, _ in first })
            return ordered(result) { a, b in
                sort == .mostPlayed
                    ? (summaries[a.id]?.totalSeconds ?? 0) > (summaries[b.id]?.totalSeconds ?? 0)
                    : (summaries[a.id]?.lastPlayed ?? .distantPast) > (summaries[b.id]?.lastPlayed ?? .distantPast)
            }
        }
    }

    /// Ties keep the library's own order.
    private static func ordered(_ entries: [LibraryEntry], _ before: (LibraryEntry, LibraryEntry) -> Bool) -> [LibraryEntry] {
        entries.enumerated()
            .sorted { a, b in
                if before(a.element, b.element) { return true }
                if before(b.element, a.element) { return false }
                return a.offset < b.offset
            }
            .map(\.element)
    }
}
