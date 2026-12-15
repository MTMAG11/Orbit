import SwiftUI

/// Everything, favorites and the user's own collections, apart from the platform filters.
struct CollectionSidebar: View {
    @Environment(AppModel.self) private var model
    @Environment(GameLibraryManager.self) private var library

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 3) {
                    row(.all, "All Games", "square.grid.2x2", count: nil)
                    row(.favorites, "Favorites", "star", count: library.entries.filter { $0.profile.isFavorite == true }.count)

                    Text("COLLECTIONS")
                        .font(.caption2.weight(.semibold))
                        .tracking(1.1)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.top, 16)
                        .padding(.bottom, 4)

                    ForEach(library.collections) { collection in
                        row(.collection(collection.id), collection.name, collection.symbol,
                            count: cards(in: collection), details: { model.editCollection(collection.id) })
                            .contextMenu { menu(collection) }
                    }

                    let create = { model.editCollection(nil) }
                    Button(action: create) {
                        label("New Collection", "plus", count: nil, selected: false)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .controllerFocus("new-collection", radius: 12, confirm: create)
                }
                .padding(8)
            }
            .onChange(of: model.focus.focusedID) { _, id in
                if model.focus.showsRing, let id, id.hasPrefix("section-") || id == "new-collection" {
                    proxy.scrollTo(id)
                }
            }
        }
        .frame(width: 210)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(.ultraThinMaterial.opacity(0.7), in: RoundedRectangle(cornerRadius: Theme.cardRadius))
    }

    /// Counted like the cards shown, one per profile.
    private func cards(in collection: GameCollection) -> Int {
        let members = Set(collection.gameIDs)
        return library.entries.filter { members.contains($0.game.id) }.count
    }

    private func row(_ section: LibrarySection, _ name: String, _ symbol: String, count: Int?,
                     details: (() -> Void)? = nil) -> some View {
        let selected = model.section == section
        let show = { model.showSection(section) }
        let id = switch section {
        case .all: "section-all"
        case .favorites: "section-favorites"
        case .collection(let id): "section-\(id)"
        }
        return Button(action: show) { label(name, symbol, count: count, selected: selected) }
            .buttonStyle(.plain)
            .controllerFocus(id, radius: 12, details: details, confirm: show)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func label(_ name: String, _ symbol: String, count: Int?, selected: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).frame(width: 18)
            Text(name).lineLimit(1)
            Spacer(minLength: 4)
            if let count {
                Text("\(count)").font(.caption).monospacedDigit().opacity(0.6)
            }
        }
        .font(.callout.weight(.semibold))
        .foregroundStyle(selected ? Color.black : Color.primary)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(selected ? Color.white : Color.clear, in: RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
    }

    @ViewBuilder private func menu(_ collection: GameCollection) -> some View {
        Button("Edit Collection…") { model.editCollection(collection.id) }
        Button("Move Up") { library.moveCollection(collection.id, by: -1) }
        Button("Move Down") { library.moveCollection(collection.id, by: 1) }
        Divider()
        Button("Delete Collection…", role: .destructive) { model.confirmDeleteCollection(collection) }
    }
}

/// Name, icon and games of one collection. Drawn in-app so a controller can use it.
struct CollectionEditorView: View {
    let collectionID: UUID?
    let adding: UUID?

    @Environment(AppModel.self) private var model
    @Environment(GameLibraryManager.self) private var library

    @State private var name = ""
    @State private var symbol = GameCollection.symbols[0]
    @State private var members: [UUID] = []

    var body: some View {
        OverlayCard {
            Text(collectionID == nil ? "New Collection" : "Edit Collection").font(.title2.weight(.bold))
            TextField("Name", text: $name, prompt: Text("Collection name"))
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Collection name")
            if collectionID == nil { suggestions }
            icons
            games
            buttons
        }
        .onAppear {
            if let existing = collectionID.flatMap(library.collection) {
                name = existing.name
                symbol = existing.symbol
                members = existing.gameIDs
            } else if let adding {
                members = [adding]
            }
            model.syncFocus()
        }
    }

    /// Ready-made names, so a controller does not need a keyboard.
    private var suggestions: some View {
        let used = Set(library.collections.map(\.name))
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(GameCollection.suggestions.filter { !used.contains($0.0) }, id: \.0) { suggestion in
                    FocusButton(suggestion.0, id: "suggest-\(suggestion.0)") {
                        name = suggestion.0
                        symbol = suggestion.1
                    }
                }
            }
            .padding(4)
        }
        .controlSize(.small)
    }

    private var icons: some View {
        HStack(spacing: 6) {
            ForEach(GameCollection.symbols, id: \.self) { option in
                let choose = { symbol = option }
                Button(action: choose) {
                    Image(systemName: option)
                        .frame(width: 30, height: 30)
                        .background(symbol == option ? Theme.accent.opacity(0.45) : Color.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .controllerFocus("icon-\(option)", confirm: choose)
                .accessibilityLabel("Icon \(option)")
                .accessibilityAddTraits(symbol == option ? .isSelected : [])
            }
        }
    }

    private var games: some View {
        let all = library.games.filter { $0.archivedAt == nil }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        return VStack(alignment: .leading, spacing: 6) {
            Text("Games · \(all.filter { members.contains($0.id) }.count) chosen").font(.callout.weight(.semibold))
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(all) { row($0) }
                    }
                    .padding(6)
                }
                .frame(height: 220)
                .background(.black.opacity(0.2), in: RoundedRectangle(cornerRadius: 12))
                .onChange(of: model.focus.focusedID) { _, id in
                    if model.focus.showsRing, let id, id.hasPrefix("member-") { proxy.scrollTo(id) }
                }
            }
        }
    }

    private func row(_ game: Game) -> some View {
        let chosen = members.contains(game.id)
        let toggle = {
            if chosen { members.removeAll { $0 == game.id } } else { members.append(game.id) }
        }
        return Button(action: toggle) {
            HStack {
                Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(chosen ? Theme.accent : .secondary)
                Text(game.title).lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .controllerFocus("member-\(game.id)", radius: 8, confirm: toggle)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private var buttons: some View {
        HStack {
            if let existing = collectionID.flatMap(library.collection) {
                FocusButton("Delete…", id: "delete-collection") { model.confirmDeleteCollection(existing) }
                FocusButton("Move Up", id: "collection-up") { library.moveCollection(existing.id, by: -1) }
                FocusButton("Move Down", id: "collection-down") { library.moveCollection(existing.id, by: 1) }
            }
            Spacer()
            FocusButton("Cancel", id: "cancel-collection") { model.overlay = nil }
            FocusButton("Save", id: "save-collection", prominent: true, isDefault: true) { save() }
        }
        .controlSize(.small)
    }

    private func save() {
        if let collectionID {
            library.updateCollection(collectionID, name: name, symbol: symbol, gameIDs: members)
        } else {
            let id = library.createCollection(named: name, symbol: symbol, gameIDs: members)
            // Opened from a game, stay where the user was.
            if adding == nil { model.showSection(.collection(id)) }
        }
        model.overlay = nil
    }
}
