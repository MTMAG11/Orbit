import SwiftUI

struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @Environment(GameLibraryManager.self) private var library

    private let gridCardWidth: CGFloat = 200
    private let spacing: CGFloat = 26

    var body: some View {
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
        .onAppear { model.syncFocus() }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label(model.searchText.isEmpty ? "Your library is empty" : "No matches", systemImage: "gamecontroller")
        } description: {
            Text(model.searchText.isEmpty ? "Add a Mac app or a Ryujinx ROM." : "Nothing matches “\(model.searchText)”.")
        } actions: {
            if model.searchText.isEmpty {
                FocusButton("Add Game", id: "empty-add", prominent: true) { model.editor = .newGame }
            }
        }
    }

    private var carousel: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 0)
            if let selected = model.selected {
                SelectedInfo(entry: selected, large: true)
                    .padding(.horizontal, 48)
            }
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 24) {
                        ForEach(model.visibleEntries) { card($0, width: 165) }
                    }
                    .padding(.horizontal, 48)
                    .padding(.vertical, 20)
                }
                .frame(height: 360)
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
                    .padding(.horizontal, 48)
                    .padding(.vertical, 14)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: gridCardWidth, maximum: gridCardWidth), spacing: spacing)],
                              alignment: .leading, spacing: spacing) {
                        ForEach(model.visibleEntries) { card($0, width: gridCardWidth) }
                    }
                    .padding(.horizontal, 48)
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
            }
            .padding(.top, 4)
        }
    }
}
