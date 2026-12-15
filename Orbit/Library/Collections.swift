import Foundation

/// The user's collections. Nothing here touches games or their history.
extension GameLibraryManager {
    func collection(_ id: UUID) -> GameCollection? {
        collections.first { $0.id == id }
    }

    /// Games in the collection that are in the library now. Removed games keep their place.
    func games(in collection: GameCollection) -> [Game] {
        let members = Set(collection.gameIDs)
        return games.filter { $0.archivedAt == nil && members.contains($0.id) }
    }

    @discardableResult
    func createCollection(named name: String, symbol: String = GameCollection.symbols[0], gameIDs: [UUID] = []) -> UUID {
        var collection = GameCollection(name: Self.clean(name), symbol: symbol)
        collection.gameIDs = Self.unique(gameIDs)
        updateCollections { $0.append(collection) }
        return collection.id
    }

    func updateCollection(_ id: UUID, name: String, symbol: String, gameIDs: [UUID]) {
        updateCollections { all in
            guard let index = all.firstIndex(where: { $0.id == id }) else { return }
            all[index].name = Self.clean(name)
            all[index].symbol = symbol
            all[index].gameIDs = Self.unique(gameIDs)
        }
    }

    func deleteCollection(_ id: UUID) {
        guard collection(id) != nil else { return }
        backUp(reason: "collection")
        updateCollections { $0.removeAll { $0.id == id } }
        if settings.section == .collection(id) {
            updateSettings { $0.section = .all }
        }
    }

    func isMember(_ gameID: UUID, of collectionID: UUID) -> Bool {
        collection(collectionID)?.gameIDs.contains(gameID) == true
    }

    func toggleMembership(_ gameID: UUID, of collectionID: UUID) {
        updateCollections { all in
            guard let index = all.firstIndex(where: { $0.id == collectionID }) else { return }
            if all[index].gameIDs.contains(gameID) {
                all[index].gameIDs.removeAll { $0 == gameID }
            } else {
                all[index].gameIDs.append(gameID)
            }
        }
    }

    /// Moves a collection one place up (-1) or down (+1).
    func moveCollection(_ id: UUID, by offset: Int) {
        updateCollections { all in
            guard let index = all.firstIndex(where: { $0.id == id }), all.indices.contains(index + offset) else { return }
            all.swapAt(index, index + offset)
        }
    }

    private static func clean(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "New Collection" : String(trimmed.prefix(60))
    }

    private static func unique(_ ids: [UUID]) -> [UUID] {
        var seen = Set<UUID>()
        return ids.filter { seen.insert($0).inserted }
    }
}
