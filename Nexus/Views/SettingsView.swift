import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(GameLibraryManager.self) private var library
    @Environment(FocusCoordinator.self) private var focus
    @State private var backups: [BackupInfo] = []
    @State private var apiKey = ""
    @State private var keyStatus = ""
    @State private var hasKey = false
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError = ""

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    general
                    controller
                    playtime
                    gameSources
                    sources
                    artwork
                    storage
                    removed
                }
                .padding(36)
                .frame(maxWidth: 820)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: focus.focusedID) { _, id in
                if focus.showsRing, let id { withAnimation { proxy.scrollTo(id) } }
            }
        }
        .onAppear {
            refresh()
            model.syncFocus()
        }
    }

    private var general: some View {
        let settings = library.settings
        return Panel(title: "General") {
            SettingRow(id: "layout", title: "Library layout", value: settings.layout.label) {
                library.updateSettings { $0.layout = $0.layout == .grid ? .carousel : .grid }
            }
            SettingRow(id: "behavior", title: "When you press Play", value: settings.launchBehavior.label) {
                library.updateSettings { $0.launchBehavior = $0.launchBehavior == .immediate ? .preLaunch : .immediate }
            }
            toggle("fullscreen", "Open in full screen", \.openInFullScreen)
            toggle("remember", "Reopen with the last selected game", \.rememberSelection)
        }
    }

    private var controller: some View {
        let settings = library.settings
        return Panel(title: "Controller") {
            if model.controllers.pads.isEmpty {
                Text("No controller connected. Plug one in or pair it in System Settings.").foregroundStyle(.secondary)
            }
            ForEach(model.controllers.pads) { Label($0.summary, systemImage: "gamecontroller.fill") }
            Text("Last input: \(model.controllers.lastInput)").font(.callout).foregroundStyle(.secondary)

            ForEach(InputAction.remappable, id: \.self) { action in
                let current = settings.buttonMapping[action.rawValue] ?? .automatic
                SettingRow(id: "map-\(action.rawValue)", title: action.label, value: current.label,
                           adjust: { map(action, from: current, by: $0) }) {
                    map(action, from: current, by: 1)
                }
            }
            SettingRow(id: "stick", title: "Stick push needed to move", value: "\(Int((settings.stickThreshold * 100).rounded()))%",
                       adjust: { step in library.updateSettings { $0.stickThreshold = min(0.9, max(0.2, $0.stickThreshold + Double(step) * 0.05)) } }) {
                library.updateSettings { $0.stickThreshold = $0.stickThreshold >= 0.85 ? 0.25 : $0.stickThreshold + 0.1 }
            }
            SettingRow(id: "repeat", title: "Repeat delay when held", value: String(format: "%.2f s", settings.repeatInterval),
                       adjust: { step in library.updateSettings { $0.repeatInterval = min(0.4, max(0.06, $0.repeatInterval + Double(step) * 0.02)) } }) {
                library.updateSettings { $0.repeatInterval = $0.repeatInterval >= 0.3 ? 0.08 : $0.repeatInterval + 0.04 }
            }
            FocusButton("Reset Buttons", id: "reset-map") { library.updateSettings { $0.buttonMapping = [:] } }
        }
    }

    private var playtime: some View {
        let settings = library.settings
        return Panel(title: "Playtime") {
            toggle("outside", "Track games started outside Nexus", \.trackOutsideNexus)
            SettingRow(id: "login", title: "Open Nexus at login", value: opensAtLogin ? "On" : "Off") { toggleLogin() }
            if !loginError.isEmpty { Text(loginError).font(.callout).foregroundStyle(.orange) }
            toggle("background", "Don't count time while another app is in front", \.excludeBackground)
            SettingRow(id: "idle", title: "Stop counting after no input for",
                       value: settings.idleMinutes == 0 ? "Never" : "\(settings.idleMinutes) min",
                       adjust: { step in library.updateSettings { $0.idleMinutes = min(30, max(0, $0.idleMinutes + step)) } }) {
                library.updateSettings { $0.idleMinutes = $0.idleMinutes >= 10 ? 0 : $0.idleMinutes + ($0.idleMinutes == 0 ? 2 : 1) }
            }
            toggle("sleep", "Don't count time while the Mac sleeps", \.excludeSleep)
            SettingRow(id: "minimum", title: "Ignore sessions shorter than", value: "\(settings.minimumSessionSeconds) s",
                       adjust: { step in library.updateSettings { $0.minimumSessionSeconds = min(300, max(0, $0.minimumSessionSeconds + step * 5)) } }) {
                library.updateSettings { $0.minimumSessionSeconds = $0.minimumSessionSeconds >= 60 ? 0 : $0.minimumSessionSeconds + 10 }
            }
            Text("To add past playtime or correct a session, open a game's details.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private var gameSources: some View {
        Panel(title: "Game Sources") {
            Text("Choose which launchers Nexus looks in, and where your nxnative ports are.")
                .font(.callout)
                .foregroundStyle(.secondary)
            FocusButton("Choose Sources…", id: "choose-sources") { model.show(.sources) }
        }
    }

    private var sources: some View {
        let paths = model.discoveryPaths
        return Panel(title: "Ryujinx") {
            Text("Data folder: \(paths.ryujinxData.path)")
                .font(.callout.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            HStack {
                FocusButton("Choose Data Folder…", id: "ryujinx-data") {
                    choose(folders: true) { path in library.updateSettings { $0.ryujinxDataPath = path } }
                }
                FocusButton("Choose Ryujinx App…", id: "ryujinx-app") {
                    choose(folders: false) { path in library.updateSettings { $0.ryujinxAppPath = path } }
                }
                if library.settings.ryujinxDataPath != nil {
                    FocusButton("Use Default", id: "ryujinx-default") { library.updateSettings { $0.ryujinxDataPath = nil } }
                }
            }
        }
    }

    private var artwork: some View {
        Panel(title: "Artwork and Details") {
            toggle("autoart", "Fill in missing artwork after importing", \.autoFetchArtwork)
            Text(hasKey ? "A SteamGridDB key is saved in your Keychain."
                        : "Add a free SteamGridDB API key (steamgriddb.com, under Preferences) to get artwork for non-Steam games.")
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack {
                SecureField("SteamGridDB API key", text: $apiKey)
                FocusButton("Save Key", id: "save-key") {
                    let value = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !value.isEmpty else { return }
                    keyStatus = Keychain.write(value, account: Keychain.steamGridDB) ? "Saved." : "The Keychain refused it."
                    apiKey = ""
                    refresh()
                }
                if hasKey {
                    FocusButton("Remove Key", id: "remove-key") {
                        Keychain.write("", account: Keychain.steamGridDB)
                        keyStatus = "Removed."
                        refresh()
                    }
                }
            }
            if !keyStatus.isEmpty { Text(keyStatus).font(.callout).foregroundStyle(.secondary) }
            FocusButton("Fill In Missing Artwork Now", id: "fetch-art") { model.fetchMissingArtwork() }
        }
    }

    private func choose(folders: Bool, _ use: (String) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = folders
        panel.canChooseFiles = !folders
        if !folders { panel.allowedContentTypes = [.applicationBundle] }
        if panel.runModal() == .OK, let url = panel.url { use(url.path) }
    }

    private var storage: some View {
        Panel(title: "Storage and Backups") {
            Text(library.persistence.root.path)
                .font(.callout.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            HStack {
                FocusButton("Show Data", id: "show-data") { reveal(library.persistence.root) }
                FocusButton("Show Artwork", id: "show-art") { reveal(library.persistence.root.appending(path: "Artwork")) }
                FocusButton("Back Up Now", id: "backup") {
                    library.backUpNow()
                    refresh()
                }
            }
            Text("Backups are made before changes and once a day.").font(.callout).foregroundStyle(.secondary)
            ForEach(backups.prefix(6)) { backup in
                HStack {
                    Text(backup.date.formatted(date: .abbreviated, time: .standard))
                    Text(backup.reason).foregroundStyle(.secondary)
                    Spacer()
                    FocusButton("Restore…", id: "restore-\(backup.url.lastPathComponent)") { confirmRestore(backup) }
                }
            }
        }
    }

    private var removed: some View {
        Panel(title: "Removed from Library") {
            if library.removedEntries.isEmpty {
                Text("Nothing has been removed.").foregroundStyle(.secondary)
            }
            ForEach(library.removedEntries) { entry in
                HStack {
                    Text(entry.profile.customTitle ?? "\(entry.game.title) (\(entry.profile.name))")
                    Spacer()
                    FocusButton("Restore", id: "unremove-\(entry.id)") { library.restore(profileID: entry.id) }
                }
            }
        }
    }

    private func toggle(_ id: String, _ title: String, _ keyPath: WritableKeyPath<AppSettings, Bool>) -> some View {
        SettingRow(id: id, title: title, value: library.settings[keyPath: keyPath] ? "On" : "Off") {
            library.updateSettings { $0[keyPath: keyPath].toggle() }
        }
    }

    private func map(_ action: InputAction, from current: PadButton, by step: Int) {
        let all = PadButton.allCases
        let index = all.firstIndex(of: current) ?? 0
        let next = all[(index + step + all.count) % all.count]
        library.updateSettings { settings in
            // One button does one thing.
            settings.buttonMapping = settings.buttonMapping.filter { $0.value != next }
            settings.buttonMapping[action.rawValue] = next == .automatic ? nil : next
        }
    }

    private func toggleLogin() {
        do {
            if opensAtLogin {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
            loginError = ""
        } catch {
            loginError = "macOS did not allow it: \(error.localizedDescription)"
        }
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }

    private func refresh() {
        backups = library.persistence.backups()
        hasKey = Keychain.read(Keychain.steamGridDB) != nil
    }

    private func reveal(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    private func confirmRestore(_ backup: BackupInfo) {
        model.confirmation = Confirmation(
            title: "Restore this backup?",
            message: "Games, settings and play history return to how they were on \(backup.date.formatted()). The current files are backed up first.",
            actionLabel: "Restore"
        ) {
            library.restore(backup)
            refresh()
        }
    }
}
