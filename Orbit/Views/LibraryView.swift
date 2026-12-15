import SwiftUI

struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @Environment(GameLibraryManager.self) private var library

    private let gridCardWidth: CGFloat = 200
    private let spacing: CGFloat = 26

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            CollectionSidebar()
                .padding(.leading, 24)
                .padding(.vertical, 8)
            VStack(spacing: 0) {
                filters
                content
            }
        }
        .onAppear { model.syncFocus() }
    }

    private var content: some View {
        Group {
            if model.visibleEntries.isEmpty {
                emptyState
            } else if library.settings.layout == .carousel {
                carousel
            } else {
                grid
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// One line: platforms in a shared bar, and a menu for the order.
    private var filters: some View {
        HStack(spacing: 12) {
            HStack(spacing: 2) {
                segment("All", "platform-all", selected: model.platform == nil) { model.showPlatform(nil) }
                ForEach(model.availablePlatforms, id: \.self) { platform in
                    segment(platform.label, "platform-\(platform.rawValue)", selected: model.platform == platform) {
                        model.showPlatform(platform)
                    }
                }
            }
            .padding(3)
            .background(.ultraThinMaterial, in: Capsule())

            Spacer()
            sortMenu
        }
        .controlSize(.small)
        .padding(.horizontal, 28)
        .padding(.top, 8)
    }

    private func segment(_ title: String, _ id: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(PillButtonStyle(prominent: selected, quiet: true))
            .controllerFocus(id, confirm: action)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// The mouse picks from the list; a controller steps through it.
    private var sortMenu: some View {
        let current = library.settings.sort
        let all = LibrarySort.allCases
        return Menu {
            ForEach(all, id: \.self) { sort in
                Toggle(sort.label, isOn: Binding(get: { current == sort }, set: { _ in model.showSort(sort) }))
            }
        } label: {
            Label(current.label, systemImage: "arrow.up.arrow.down")
        }
        .menuStyle(.button)
        .buttonStyle(PillButtonStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .controllerFocus("sort") {
            model.showSort(all[((all.firstIndex(of: current) ?? 0) + 1) % all.count])
        }
    }

    private var emptyState: some View {
        let collection: GameCollection? = if case .collection(let id) = model.section { library.collection(id) } else { nil }
        let filtered = model.platform != nil || model.section != .all
        let title = !model.searchText.isEmpty ? "No matches" : filtered ? "Nothing here yet" : "Your library is empty"
        let detail = !model.searchText.isEmpty ? "Nothing matches “\(model.searchText)”."
            : collection != nil && model.platform == nil ? "No games are in this collection."
            : filtered ? "No games in this view." : "Find the games on this Mac, or add one yourself."
        return ContentUnavailableView {
            Label(title, systemImage: collection?.symbol ?? "gamecontroller")
        } description: {
            Text(detail)
        } actions: {
            if model.searchText.isEmpty {
                if let collection {
                    FocusButton("Choose Games…", id: "empty-choose", prominent: true) { model.editCollection(collection.id) }
                } else if !filtered {
                    FocusButton("Find Games", id: "empty-find", prominent: true) { model.show(.discover) }
                    FocusButton("Add Game", id: "empty-add") { model.editor = .newGame }
                }
            }
        }
    }

    private var carousel: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 0)
            if let selected = model.selected {
                SelectedInfo(entry: selected, large: true)
                    .padding(.horizontal, 28)
            }
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 24) {
                        ForEach(model.visibleEntries) { card($0, width: 165) }
                    }
                    .padding(.horizontal, 28)
                    .padding(.vertical, 20)
                }
                .frame(height: 344)
                .onChange(of: model.selected?.id, initial: true) { _, id in
                    guard let id else { return }
                    withAnimation(Theme.spring) { proxy.scrollTo("card-\(id)", anchor: .center) }
                }
            }
        }
    }

    private var grid: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let selected = model.selected {
                SelectedInfo(entry: selected, large: false)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 10)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: gridCardWidth, maximum: gridCardWidth), spacing: spacing)],
                              alignment: .leading, spacing: spacing) {
                        ForEach(model.visibleEntries) { card($0, width: gridCardWidth) }
                    }
                    .padding(.horizontal, 28)
                    .padding(.vertical, 16)
                }
                .onChange(of: model.selected?.id) { _, id in
                    guard let id else { return }
                    withAnimation(Theme.spring) { proxy.scrollTo("card-\(id)") }
                }
            }
        }
    }

    /// Controller: confirm plays. Mouse: one click selects, a second plays.
    private func card(_ entry: LibraryEntry, width: CGFloat) -> some View {
        let isSelected = model.selected?.id == entry.id
        return GameCardView(entry: entry, isSelected: isSelected, width: width) {
            if isSelected {
                model.play(entry)
            } else {
                withAnimation(Theme.spring) { model.select(entry.id) }
                model.focus.focus("card-\(entry.id)")
            }
        }
        .controllerFocus("card-\(entry.id)", isDefault: isSelected, radius: Theme.cardRadius,
                         details: { model.openDetail(entry.id) },
                         onFocus: { model.select(entry.id) }) {
            model.play(entry)
        }
    }
}

private struct SelectedInfo: View {
    let entry: LibraryEntry
    let large: Bool

    @Environment(AppModel.self) private var model
    @Environment(GameLibraryManager.self) private var library

    var body: some View {
        let summary = library.summary(profileID: entry.id)
        let running = model.sessions.activeProfileID == entry.id
        VStack(alignment: .leading, spacing: large ? 12 : 8) {
            Badges(profile: entry.profile)
            Text(entry.title)
                .font(.system(size: large ? 40 : 28, weight: .bold))
                .lineLimit(2)
                .shadow(radius: 12)
                .contentTransition(.opacity)
            HStack(spacing: 36) {
                Stat(label: "Profile", value: entry.profile.name)
                Stat(label: "Total playtime", value: Format.playtime(summary.totalSeconds))
                Stat(label: "Last played", value: Format.lastPlayed(summary.lastPlayed))
            }
            HStack {
                FocusButton(running ? "Now Playing" : "Play", id: "play", symbol: "play.fill", prominent: true) {
                    model.play(entry)
                }
                FocusButton("Details", id: "details", symbol: "info.circle") { model.openDetail(entry.id) }
                FocusButton(entry.profile.isFavorite == true ? "Favorited" : "Favorite", id: "favorite",
                            symbol: entry.profile.isFavorite == true ? "star.fill" : "star") {
                    library.toggleFavorite(entry.id)
                }
            }
            .padding(.top, 4)
        }
    }
}
