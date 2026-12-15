import AppKit
import SwiftUI

/// Where games come from: shown on first run, and from Settings and Find Games.
struct SourcesView: View {
    @Environment(AppModel.self) private var model
    @Environment(GameLibraryManager.self) private var library
    @Environment(FocusCoordinator.self) private var focus

    @State private var found: [Candidate]?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(library.entries.isEmpty ? "Set up your library" : "Game sources")
                        .font(.largeTitle.weight(.bold))
                    Text("Orbit reads what each launcher already keeps on this Mac. There is nothing to sign in to.")
                        .foregroundStyle(.secondary)
                    if found == nil {
                        ProgressView("Looking for games…").frame(maxWidth: .infinity)
                    } else {
                        sources
                        ports
                        elsewhere
                        buttons
                    }
                }
                .padding(36)
                .frame(maxWidth: 820, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: focus.focusedID) { _, id in
                if focus.showsRing, let id { withAnimation { proxy.scrollTo(id) } }
            }
        }
        .task { await scan() }
        .onAppear { model.syncFocus() }
    }

    private var sources: some View {
        Panel(title: "Look for games in") {
            ForEach(Platform.allCases, id: \.self) { platform in
                let games = (found ?? []).filter { $0.platform == platform && $0.isOrdinary }.count
                SettingRow(id: "source-\(platform.rawValue)",
                           title: "\(name(platform))  ·  \(games == 0 ? "nothing found" : games == 1 ? "1 game" : "\(games) games")",
                           value: isOn(platform) ? "On" : "Off") {
                    library.updateSettings { settings in
                        if settings.hiddenSources.contains(platform.rawValue) {
                            settings.hiddenSources.removeAll { $0 == platform.rawValue }
                        } else {
                            settings.hiddenSources.append(platform.rawValue)
                        }
                    }
                }
            }
        }
    }

    private var ports: some View {
        Panel(title: "nxnative ports") {
            Text("Ports in Applications or a Games folder are found. If yours are somewhere else, add that folder.")
                .font(.callout)
                .foregroundStyle(.secondary)
            ForEach(library.settings.nxnativeFolders, id: \.self) { folder in
                HStack {
                    Text(folder).font(.callout.monospaced())
                    Spacer()
                    FocusButton("Remove", id: "port-\(folder)") {
                        library.updateSettings { $0.nxnativeFolders.removeAll { $0 == folder } }
                        Task { await scan() }
                    }
                }
            }
            FocusButton("Add Ports Folder…", id: "add-ports", symbol: "folder.badge.plus") { addFolder() }
        }
    }

    private var elsewhere: some View {
        Panel(title: "No Mac version") {
            Text("Ubisoft Connect and the Xbox app do not exist for Mac. Their Windows versions can be run in CrossOver, "
                 + "which is listed above. Games streamed through GeForce NOW or a browser are not on this Mac, "
                 + "so only the GeForce NOW app can be added, from Find Games.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private var buttons: some View {
        let new = newGames
        return HStack {
            FocusButton(new.isEmpty ? "Done" : "Add \(new.count) to Library", id: "finish-setup",
                        symbol: "checkmark", prominent: true, isDefault: true) { finish(new) }
            if !new.isEmpty {
                FocusButton("Skip", id: "skip-setup") { finish([]) }
            }
            FocusButton("Choose One by One", id: "one-by-one") {
                library.updateSettings { $0.didSetUp = true }
                model.show(.discover)
            }
        }
    }

    /// Mods, unplayed Steam games and launchers are left to Find Games.
    private var newGames: [Candidate] {
        (found ?? []).filter {
            $0.isOrdinary && isOn($0.platform) && GameDiscovery.status(of: $0, in: library.games) == .new
        }
    }

    private func isOn(_ platform: Platform) -> Bool { !library.settings.hiddenSources.contains(platform.rawValue) }

    private func name(_ platform: Platform) -> String {
        switch platform {
        case .epic: "Epic Games"
        case .gog: "GOG"
        case .gaijin: "Gaijin.net"
        case .mac: "Other Mac games"
        case .crossover: "Windows games in CrossOver"
        default: platform.label
        }
    }

    private func finish(_ games: [Candidate]) {
        _ = library.importCandidates(games)
        library.updateSettings { $0.didSetUp = true }
        model.show(.library)
        model.fetchMissingArtwork()
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        library.updateSettings { if !$0.nxnativeFolders.contains(url.path) { $0.nxnativeFolders.append(url.path) } }
        Task { await scan() }
    }

    private func scan() async {
        found = nil
        var paths = model.discoveryPaths
        paths.includeAllApps = false
        let account = model.steamAccount
        let wanted = paths
        found = await Task.detached { GameDiscovery.scan(wanted, steamAccount: account) }.value
        model.focus.ensureFocus()
    }
}
