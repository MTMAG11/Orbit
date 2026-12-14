import Foundation

/// Narrows and orders the library for the platform tabs and collections.
enum LibraryFilter {
    static func apply(_ entries: [LibraryEntry], platform: Platform?, collection: LibraryCollection, log: SessionLog) -> [LibraryEntry] {
        let onPlatform = platform.map { wanted in entries.filter { $0.profile.platform == wanted } } ?? entries
        switch collection {
        case .all:
            return onPlatform
        case .favorites:
            return onPlatform.filter { $0.profile.isFavorite == true }
        case .recentlyPlayed:
            return onPlatform
                .compactMap { entry in PlaytimeSummary(log: log, profileIDs: [entry.id]).lastPlayed.map { (entry, $0) } }
                .sorted { $0.1 > $1.1 }
                .map(\.0)
        case .mostPlayed:
            return onPlatform
                .map { ($0, PlaytimeSummary(log: log, profileIDs: [$0.id]).totalSeconds) }
                .filter { $0.1 > 0 }
                .sorted { $0.1 > $1.1 }
                .map(\.0)
        case .recentlyAdded:
            return onPlatform.enumerated()
                .sorted { a, b in
                    let (x, y) = (a.element.profile.addedAt ?? .distantPast, b.element.profile.addedAt ?? .distantPast)
                    return x == y ? a.offset < b.offset : x > y
                }
                .map(\.element)
        }
    }
}
