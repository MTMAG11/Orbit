import SwiftUI

struct GameDetailView: View {
    let entry: LibraryEntry

    @Environment(AppModel.self) private var model
    @Environment(GameLibraryManager.self) private var library
    @Environment(FocusCoordinator.self) private var focus

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                FocusButton("Library", id: "back", symbol: "chevron.left") { model.show(.library) }
                Spacer()
                FocusButton(entry.profile.isFavorite == true ? "Favorited" : "Favorite", id: "favorite",
                            symbol: entry.profile.isFavorite == true ? "star.fill" : "star") {
                    library.toggleFavorite(entry.id)
                }
                FocusButton("Artwork…", id: "artwork") { model.show(.artwork(profileID: entry.id)) }
                FocusButton("Edit…", id: "edit") { model.editor = .edit(profileID: entry.id) }
                FocusButton("Add Profile…", id: "add-profile") { model.editor = .newProfile(gameID: entry.game.id) }
                FocusButton("Duplicate", id: "duplicate") {
                    if let id = library.duplicate(profileID: entry.id) { model.openDetail(id) }
                }
                FocusButton("Remove…", id: "remove") { model.confirmRemoveProfile(entry) }
            }
            .padding(.horizontal, 36)
            .padding(.top, 36)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        header
                        profiles
                        collections
                        about
                        SavePanel(game: entry.game)
                        Panel(title: "This Week") { WeeklyChart(entries: [entry]) }
                        history
                        configuration
                    }
                    .padding(36)
                    .frame(maxWidth: 1100, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                .onChange(of: focus.focusedID) { _, id in
                    if focus.showsRing, let id { withAnimation { proxy.scrollTo(id) } }
                }
            }
        }
        .onAppear { model.syncFocus() }
    }

    private var header: some View {
        let summary = library.summary(profileID: entry.id)
        let streak = Statistics.streak(log: library.log, profileIDs: [entry.id])
        return HStack(alignment: .bottom, spacing: 32) {
            ArtworkView(file: entry.coverFile, kind: .cover, entry: entry)
                .frame(width: 210, height: 280)
                .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius))
                .shadow(radius: 24, y: 12)
            VStack(alignment: .leading, spacing: 14) {
                Badges(profile: entry.profile)
                Text(entry.title).font(.system(size: 36, weight: .bold))
                Text("\(entry.game.title) · \(entry.profile.name)").foregroundStyle(.secondary)
                Grid(alignment: .leading, horizontalSpacing: 36, verticalSpacing: 12) {
                    GridRow {
                        Stat(label: "Total playtime", value: Format.playtime(summary.totalSeconds))
                        Stat(label: "Sessions", value: "\(summary.sessionCount)")
                        Stat(label: "Average", value: summary.sessionCount == 0 ? "—" : Format.playtime(summary.averageSeconds))
                    }
                    GridRow {
                        Stat(label: "Longest", value: summary.sessionCount == 0 ? "—" : Format.playtime(summary.longestSeconds))
                        Stat(label: "Last played", value: Format.lastPlayed(summary.lastPlayed))
                        Stat(label: "Day streak", value: "\(streak)")
                    }
                }
                FocusButton("Play", id: "play", symbol: "play.fill", prominent: true, isDefault: true) { model.play(entry) }
            }
        }
    }

    @ViewBuilder private var about: some View {
        if let info = entry.game.metadata, !info.isEmpty {
            Panel(title: "About") {
                if !info.summary.isEmpty {
                    Text(info.summary).fixedSize(horizontal: false, vertical: true)
                }
                ForEach([("Developer", info.developer), ("Publisher", info.publisher),
                         ("Released", info.releaseYear), ("Genre", info.genre)].filter { !$0.1.isEmpty }, id: \.0) { row in
                    HStack(alignment: .top) {
                        Text(row.0).foregroundStyle(.secondary).frame(width: 90, alignment: .leading)
                        Text(row.1)
                    }
                    .font(.callout)
                }
            }
        }
    }

    private var profiles: some View {
        Panel(title: "Launch Profiles") {
            HStack(spacing: 10) {
                ForEach(entry.game.activeProfiles) { profile in
                    FocusButton(profile.name, id: "profile-\(profile.id)",
                                symbol: profile.isModded ? "wand.and.stars" : "shippingbox",
                                prominent: profile.id == entry.id) {
                        model.openDetail(profile.id)
                    }
                }
            }
            if entry.game.activeProfiles.count > 1 {
                Text("All profiles together: \(Format.playtime(library.summary(game: entry.game).totalSeconds))")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var collections: some View {
        Panel(title: "Collections") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(library.collections) { collection in
                        let member = library.isMember(entry.game.id, of: collection.id)
                        FocusButton(collection.name, id: "member-\(collection.id)",
                                    symbol: member ? "checkmark.circle.fill" : collection.symbol, prominent: member) {
                            library.toggleMembership(entry.game.id, of: collection.id)
                        }
                    }
                    FocusButton("New Collection…", id: "detail-new-collection", symbol: "plus") {
                        model.editCollection(nil, adding: entry.game.id)
                    }
                }
                .padding(4)
            }
        }
    }

    private var history: some View {
        let sessions = library.log.sessions.filter { $0.profileID == entry.id }.sorted { $0.start > $1.start }
        let imported = library.log.adjustments.filter { $0.profileID == entry.id && $0.sessionID == nil }
        return Panel(title: "History") {
            FocusButton("Add Past Playtime…", id: "add-time", symbol: "plus") { model.overlay = .addTime(profileID: entry.id) }
            if sessions.isEmpty && imported.isEmpty {
                Text("No sessions yet. Press Play and they appear here.").foregroundStyle(.secondary)
            }
            ForEach(imported) { item in
                HStack {
                    if let source = item.source {
                        Badge(text: "From \(source.platform.label)", tint: .blue)
                    } else {
                        Badge(text: "Added by hand", tint: .orange)
                    }
                    Text(item.date.formatted(date: .abbreviated, time: .omitted))
                    Spacer()
                    Text(Format.playtime(item.seconds)).monospacedDigit()
                    FocusButton("Delete", id: "delete-\(item.id)") {
                        model.confirmation = Confirmation(
                            title: "Delete this added time?",
                            message: "\(Format.playtime(item.seconds)) will be taken off the total.",
                            actionLabel: "Delete"
                        ) { library.deleteAdjustment(item.id) }
                    }
                }
            }
            ForEach(sessions.prefix(30)) { session in
                HStack {
                    Text(session.start.formatted(date: .abbreviated, time: .shortened))
                    if session.end == nil { Badge(text: "Playing", tint: .green) }
                    if session.endReason == .recovered { Badge(text: "Recovered") }
                    if library.log.adjustments.contains(where: { $0.sessionID == session.id }) {
                        Badge(text: "Corrected", tint: .orange)
                    }
                    Spacer()
                    Text(Format.playtime(library.log.effectiveDuration(of: session))).monospacedDigit()
                    if session.end != nil {
                        FocusButton("Correct", id: "correct-\(session.id)") { model.overlay = .correct(sessionID: session.id) }
                    }
                }
            }
        }
    }

    private var configuration: some View {
        Panel(title: "Configuration") {
            switch entry.profile.target {
            case .appBundle(let path):
                pathRow("Mac app", path)
            case .ryujinx(let emulator, let rom):
                pathRow("Emulator", emulator)
                pathRow("ROM", rom)
            case .steam(let id, let install):
                Text("Steam app \(String(id))").font(.callout)
                if install.isEmpty {
                    Text("Not installed.").font(.callout).foregroundStyle(.secondary)
                } else {
                    pathRow("Install folder", install)
                }
            case .epic(_, let install):
                pathRow("Epic install folder", install)
            case .crossover(let bottle, let executable):
                pathRow("Bottle", bottle)
                pathRow("Windows program", executable)
            }
            if entry.profile.environment.isEmpty {
                Text("No environment variables.").foregroundStyle(.secondary)
            }
            ForEach(entry.profile.environment) { variable in
                VStack(alignment: .leading, spacing: 2) {
                    Text(variable.key + (variable.isEnabled ? "" : " (off)"))
                        .font(.callout.monospaced().weight(.semibold))
                    Text(variable.value)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                .opacity(variable.isEnabled ? 1 : 0.5)
            }
        }
    }

    private func pathRow(_ label: String, _ path: String) -> some View {
        let exists = FileManager.default.fileExists(atPath: path)
        return VStack(alignment: .leading, spacing: 2) {
            Label(label + (exists ? "" : " not found"), systemImage: exists ? "checkmark.circle" : "exclamationmark.triangle.fill")
                .foregroundStyle(exists ? Color.primary : Color.orange)
            Text(path)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
    }
}
