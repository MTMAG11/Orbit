import SwiftUI

struct GameCardView: View {
    let entry: LibraryEntry
    let isSelected: Bool
    let width: CGFloat
    let action: () -> Void

    @Environment(AppModel.self) private var model
    @Environment(GameLibraryManager.self) private var library
    @State private var hovering = false

    var body: some View {
        let summary = library.summary(profileID: entry.id)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                ArtworkView(file: entry.coverFile, kind: .cover, entry: entry)
                    .frame(width: width, height: width * 4 / 3)
                    .overlay(alignment: .topLeading) {
                        VStack(alignment: .leading, spacing: 6) {
                            Badges(profile: entry.profile)
                            if model.sessions.activeProfileID == entry.id {
                                Badge(text: "Running", tint: .green)
                            }
                        }
                        .padding(10)
                    }
                    .overlay(alignment: .topTrailing) {
                        if entry.profile.isFavorite == true {
                            Image(systemName: "star.fill")
                                .foregroundStyle(.yellow)
                                .padding(10)
                                .shadow(radius: 4)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius))
                    .overlay {
                        RoundedRectangle(cornerRadius: Theme.cardRadius)
                            .strokeBorder(.white.opacity(isSelected ? 0.95 : 0), lineWidth: 3)
                    }
                    .shadow(color: .black.opacity(isSelected ? 0.6 : 0.35), radius: isSelected ? 22 : 9, y: 10)

                Text(entry.title)
                    .font(.headline)
                    .lineLimit(3, reservesSpace: true)
                    .multilineTextAlignment(.leading)
                Text("\(Format.playtime(summary.totalSeconds)) · Last: \(Format.lastPlayed(summary.lastPlayed))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(width: width, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .scaleEffect(isSelected ? 1.06 : hovering ? 1.03 : 1)
        .animation(Theme.spring, value: isSelected)
        .animation(Theme.spring, value: hovering)
        .onHover { hovering = $0 }
        .contextMenu { menu }
        .accessibilityLabel(entry.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder private var menu: some View {
        Button("Play") { model.play(entry) }
        Button("Game Details") { model.openDetail(entry.id) }
        Button(entry.profile.isFavorite == true ? "Remove from Favorites" : "Add to Favorites") { library.toggleFavorite(entry.id) }
        Menu("Add to Collection") {
            ForEach(library.collections) { collection in
                Toggle(collection.name, isOn: Binding(get: { library.isMember(entry.game.id, of: collection.id) },
                                                      set: { _ in library.toggleMembership(entry.game.id, of: collection.id) }))
            }
            if !library.collections.isEmpty { Divider() }
            Button("New Collection…") { model.editCollection(nil, adding: entry.game.id) }
        }
        Button("Choose Artwork…") { model.show(.artwork(profileID: entry.id)) }
        Button("Edit…") { model.editor = .edit(profileID: entry.id) }
        Button("Add Profile…") { model.editor = .newProfile(gameID: entry.game.id) }
        Button("Duplicate Profile") { library.duplicate(profileID: entry.id) }
        Divider()
        Button("Move Game Earlier") { library.moveGame(entry.game.id, by: -1) }
        Button("Move Game Later") { library.moveGame(entry.game.id, by: 1) }
        if entry.game.activeProfiles.count > 1 {
            Button("Move Profile Earlier") { library.moveProfile(entry.id, by: -1) }
            Button("Move Profile Later") { library.moveProfile(entry.id, by: 1) }
        }
        Divider()
        Button("Remove Profile…", role: .destructive) { model.confirmRemoveProfile(entry) }
        if entry.game.activeProfiles.count > 1 {
            Button("Remove Game…", role: .destructive) { model.confirmRemoveGame(entry.game) }
        }
    }
}
