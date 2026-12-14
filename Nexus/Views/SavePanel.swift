import SwiftUI

/// Back up and restore one game's save data.
struct SavePanel: View {
    let game: Game

    @Environment(AppModel.self) private var model
    @Environment(GameLibraryManager.self) private var library

    @State private var sets: [SaveSet] = []
    @State private var backups: [SaveBackup] = []
    @State private var message = ""
    @State private var busy = false

    private var manager: SaveBackupManager {
        SaveBackupManager(root: library.persistence.root.appending(path: "SaveBackups"))
    }

    var body: some View {
        Panel(title: "Saves") {
            if sets.isEmpty {
                Text("No save folder was found for this game. Choose it below if you know where it is.")
                    .foregroundStyle(.secondary)
            }
            ForEach(sets) { set in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Badge(text: set.platform.label)
                        Text(set.isUserChosen ? "Folder you chose" : "Found automatically").font(.callout)
                        Spacer()
                        FocusButton("Back Up Save", id: "backup-\(set.id)", symbol: "archivebox") { backUp(set) }
                            .disabled(busy)
                    }
                    Text("\(set.root.path)\n\(set.items.joined(separator: ", "))")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
            HStack {
                ForEach(platforms, id: \.self) { platform in
                    FocusButton("Choose \(platform.label) Folder…", id: "folder-\(platform.rawValue)") { choose(platform) }
                    if game.saveFolders?[platform.rawValue] != nil {
                        FocusButton("Use Automatic", id: "auto-\(platform.rawValue)") {
                            library.updateGame(game.id) { $0.saveFolders?[platform.rawValue] = nil }
                        }
                    }
                }
            }
            if busy { ProgressView() }
            if !message.isEmpty { Text(message).font(.callout).fixedSize(horizontal: false, vertical: true) }
            if !backups.isEmpty {
                Text("Backups").font(.headline).padding(.top, 6)
            }
            ForEach(backups.prefix(20)) { backup in
                HStack {
                    Text(backup.manifest.date.formatted(date: .abbreviated, time: .shortened))
                    Badge(text: backup.manifest.platform.label)
                    if backup.manifest.reason == "before-restore" { Badge(text: "Before a restore", tint: .orange) }
                    Spacer()
                    Text(backup.manifest.totalBytes.formatted(.byteCount(style: .file))).foregroundStyle(.secondary)
                    FocusButton("Restore…", id: "restore-\(backup.archive.lastPathComponent)") { confirmRestore(backup) }
                        .disabled(busy || !sets.contains { $0.platform == backup.manifest.platform })
                }
            }
            if !backups.isEmpty {
                FocusButton("Show Backups in Finder", id: "show-backups") {
                    NSWorkspace.shared.activateFileViewerSelecting([backups[0].archive])
                }
            }
        }
        .task(id: game) { refresh() }
    }

    private var platforms: [Platform] {
        Platform.allCases.filter { platform in game.activeProfiles.contains { $0.platform == platform } }
    }

    private func refresh() {
        let locator = SaveLocator(ryujinx: RyujinxService(dataFolder: model.discoveryPaths.ryujinxData))
        sets = locator.saveSets(for: game)
        backups = manager.backups(gameKey: SaveBackupManager.key(for: game))
    }

    /// Copying a save while the game writes it would give a broken backup.
    private func isBlocked(_ platform: Platform) -> Bool {
        let active = model.sessions.phase != .idle && library.log.pending?.gameID == game.id
        if active || SaveLocator.isRunning(game, platform: platform, processes: ProcessTable.snapshot()) {
            message = "Close the game first, then try again."
            return true
        }
        return false
    }

    private func backUp(_ set: SaveSet) {
        guard !isBlocked(set.platform) else { return }
        let manager = manager
        let key = SaveBackupManager.key(for: game)
        let title = game.title
        busy = true
        message = "Backing up…"
        Task {
            defer { busy = false; refresh() }
            do {
                let backup = try await Task.detached { try manager.backUp(set, gameKey: key, title: title) }.value
                message = "Backed up and checked: \(backup.manifest.files.count) files."
            } catch {
                message = error.localizedDescription
            }
        }
    }

    private func confirmRestore(_ backup: SaveBackup) {
        guard let set = sets.first(where: { $0.platform == backup.manifest.platform }) else { return }
        model.confirmation = Confirmation(
            title: "Restore this save?",
            message: "The save for \(game.title) returns to how it was on \(backup.manifest.date.formatted()), for every profile and user slot. "
                + "The current save is backed up first.\n\nFolder: \(set.root.path)",
            actionLabel: "Restore Save"
        ) {
            restore(backup, set)
        }
    }

    private func restore(_ backup: SaveBackup, _ set: SaveSet) {
        guard !isBlocked(set.platform) else { return }
        let manager = manager
        busy = true
        message = "Restoring…"
        Task {
            defer { busy = false; refresh() }
            do {
                _ = try await Task.detached { try manager.restore(backup, into: set) }.value
                message = "Restored. The previous save was backed up first."
            } catch {
                message = "Nothing was changed. \(error.localizedDescription)"
            }
        }
    }

    private func choose(_ platform: Platform) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.message = "Choose the folder that holds this game's save."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if let refusal = SaveLocator.refusal(forChosenFolder: url) {
            message = refusal
            return
        }
        library.updateGame(game.id) { current in
            var folders = current.saveFolders ?? [:]
            folders[platform.rawValue] = url.path
            current.saveFolders = folders
        }
        message = "Using \(url.path). Check it is right before restoring anything."
    }
}
