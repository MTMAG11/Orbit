import SwiftUI

/// Scans the Mac and lets the user pick what to import. Nothing is added on its own.
struct DiscoverView: View {
    @Environment(AppModel.self) private var model
    @Environment(GameLibraryManager.self) private var library
    @Environment(FocusCoordinator.self) private var focus

    private struct Row: Identifiable {
        var candidate: Candidate
        var status: CandidateStatus
        var hasSteamArt: Bool
        var newPlaytime: Bool
        var id: String { candidate.id }

        var canImport: Bool {
            guard candidate.problem == nil else { return false }
            if case .inLibrary = status { return newPlaytime }
            return true
        }
    }

    @State private var found: [(Candidate, Bool)]?
    @State private var chosen: Set<String> = []
    @State private var message = ""

    var body: some View {
        let rows = self.rows
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    controls(rows)
                    if found == nil {
                        ProgressView("Looking for games…").frame(maxWidth: .infinity)
                    } else {
                        let games = rows.filter { !$0.candidate.isLauncher && $0.candidate.problem == nil }
                        section("New", games.filter { $0.status == .new })
                        section("More versions and mods", games.filter { isExtra($0.status) })
                        section("Already in your library", games.filter { isPresent($0.status) })
                        section("Launchers and emulators", rows.filter { $0.candidate.isLauncher })
                        section("Cannot be imported", rows.filter { $0.candidate.problem != nil })
                        if rows.isEmpty { Text("No games were found.").foregroundStyle(.secondary) }
                    }
                }
                .padding(36)
                .frame(maxWidth: 900, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: focus.focusedID) { _, id in
                if focus.showsRing, let id { withAnimation { proxy.scrollTo(id) } }
            }
        }
        .task { await scan() }
        .onAppear { model.syncFocus() }
    }

    private func controls(_ rows: [Row]) -> some View {
        let selected = rows.filter { chosen.contains($0.id) && $0.canImport }
        let accounts = model.discoveryPaths.steam.accounts()
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                FocusButton("Import \(selected.count) Selected", id: "import", symbol: "square.and.arrow.down", prominent: true, isDefault: true) {
                    importSelected(selected.map(\.candidate))
                }
                .disabled(selected.isEmpty)
                FocusButton("Sources", id: "sources", symbol: "slider.horizontal.3") { model.show(.sources) }
                FocusButton("Scan Again", id: "rescan", symbol: "arrow.clockwise") { Task { await scan() } }
                FocusButton("Add Folder…", id: "add-folder", symbol: "folder.badge.plus") { addFolder() }
                FocusButton(library.settings.includeAllApps ? "Hide Other Apps" : "Show Other Apps", id: "all-apps",
                            symbol: "square.grid.3x3") {
                    library.updateSettings { $0.includeAllApps.toggle() }
                    Task { await scan() }
                }
            }
            if library.settings.includeAllApps {
                Text("Apps with no sign of being games are listed too, unticked.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if accounts.count > 1 {
                SettingRow(id: "steam-account", title: "Steam account for playtime",
                           value: accounts.first { $0.id == model.steamAccount }?.name ?? "") {
                    let index = accounts.firstIndex { $0.id == model.steamAccount } ?? 0
                    library.updateSettings { $0.steamAccount = accounts[(index + 1) % accounts.count].id }
                    Task { await scan() }
                }
            }
            ForEach(library.settings.appFolders, id: \.self) { folder in
                HStack {
                    Text("Also scanning \(folder)").font(.callout).foregroundStyle(.secondary)
                    FocusButton("Stop", id: "folder-\(folder)") {
                        library.updateSettings { $0.appFolders.removeAll { $0 == folder } }
                        Task { await scan() }
                    }
                }
            }
            if !message.isEmpty { Text(message).foregroundStyle(.green) }
        }
    }

    @ViewBuilder private func section(_ title: String, _ rows: [Row]) -> some View {
        if !rows.isEmpty {
            Panel(title: "\(title) (\(rows.count))") {
                ForEach(rows) { row($0) }
            }
        }
    }

    private func row(_ row: Row) -> some View {
        let candidate = row.candidate
        let selected = chosen.contains(row.id) && row.canImport
        let toggle = {
            guard row.canImport else { return }
            if chosen.remove(row.id) == nil { chosen.insert(row.id) }
        }
        var facts: [String] = []
        if case .newProfile(_, let title) = row.status { facts.append("Adds to “\(title)”") }
        if case .removed = row.status { facts.append("Previously removed") }
        if let playtime = candidate.playtime {
            if playtime.totalSeconds > 0 { facts.append("\(Format.playtime(playtime.totalSeconds)) played") }
            if let date = playtime.lastPlayed { facts.append("last \(Format.lastPlayed(date).lowercased())") }
        }
        if row.hasSteamArt { facts.append("artwork available") }
        if let note = candidate.note { facts.append(note) }

        return Button(action: toggle) {
            HStack(spacing: 14) {
                Image(systemName: selected ? "checkmark.circle.fill" : row.canImport ? "circle" : "minus.circle")
                    .font(.title3)
                    .foregroundStyle(selected ? Theme.accent : .secondary)
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(candidate.gameTitle).font(.headline)
                        Badge(text: candidate.platform.label)
                        if candidate.isModded { Badge(text: candidate.profileName, tint: .orange) }
                    }
                    if !facts.isEmpty {
                        Text(facts.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                    }
                    if let problem = candidate.problem {
                        Text(problem).font(.caption).foregroundStyle(.orange)
                    }
                }
                Spacer()
            }
            .padding(10)
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .controllerFocus("found-\(row.id)", radius: 14, confirm: toggle)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var rows: [Row] {
        (found ?? []).filter { !library.settings.hiddenSources.contains($0.0.platform.rawValue) }.map { candidate, hasArt in
            let existing = library.log.adjustments.first {
                $0.source?.platform == candidate.playtime?.platform && $0.source?.externalID == candidate.playtime?.externalID
            }?.source
            let newPlaytime = candidate.playtime.map { fresh in
                existing.map { fresh.account != $0.account || fresh.totalSeconds > $0.totalSeconds } ?? true
            } ?? false
            return Row(candidate: candidate, status: GameDiscovery.status(of: candidate, in: library.games),
                       hasSteamArt: hasArt, newPlaytime: newPlaytime)
        }
    }

    private func isExtra(_ status: CandidateStatus) -> Bool {
        switch status {
        case .newProfile, .removed: true
        default: false
        }
    }

    private func isPresent(_ status: CandidateStatus) -> Bool {
        if case .inLibrary = status { true } else { false }
    }

    private func scan() async {
        found = nil
        let paths = model.discoveryPaths
        let account = model.steamAccount
        let result = await Task.detached { () -> [(Candidate, Bool)] in
            let art = ArtworkFetchService(steamRoot: paths.steam.root)
            return GameDiscovery.scan(paths, steamAccount: account).map { candidate in
                var hasArt = false
                if case .steam(let id, _) = candidate.target { hasArt = art.localSteamArtwork(appID: id, kind: .cover) != nil }
                return (candidate, hasArt)
            }
        }.value
        found = result
        // Ordinary finds start ticked. Mods, Mac apps, Windows programs and unplayed games are left to the user.
        chosen = Set(rows.filter { row in
            guard row.canImport else { return false }
            if case .removed = row.status { return false }
            if case .inLibrary = row.status { return true }
            return row.candidate.isOrdinary && row.candidate.platform != .mac && row.candidate.platform != .crossover
        }.map(\.id))
        model.focus.ensureFocus()
    }

    private func importSelected(_ candidates: [Candidate]) {
        guard !candidates.isEmpty else { return }
        let added = library.importCandidates(candidates)
        message = added.isEmpty ? "Playtime updated." : "Added \(added.count) to your library."
        chosen = []
        model.fetchMissingArtwork()
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        library.updateSettings { if !$0.appFolders.contains(url.path) { $0.appFolders.append(url.path) } }
        Task { await scan() }
    }
}
