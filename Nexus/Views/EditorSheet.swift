import SwiftUI
import UniformTypeIdentifiers

/// The editable copy of a game and one of its profiles.
struct ProfileDraft {
    enum TargetKind: String, CaseIterable {
        case app = "Mac App"
        case ryujinx = "Ryujinx ROM"
        case steam = "Steam"
        case epic = "Epic"
        case crossover = "CrossOver"

        var platformLabel: String {
            switch self {
            case .app: "Mac"
            case .ryujinx: "Ryujinx"
            case .steam: "Steam"
            case .epic: "Epic"
            case .crossover: "CrossOver"
            }
        }
    }

    var game: Game
    var profile: LaunchProfile
    var kind: TargetKind
    var appPath = ""
    var emulatorPath = LaunchTarget.defaultRyujinxPath
    var romPath = ""
    var steamID = ""
    var epicID = ""
    var installPath = ""
    var bottlePath = ""
    var programPath = ""
    var info = GameMetadata()

    @MainActor
    init(request: EditorRequest, library: GameLibraryManager) {
        var game = Game(title: "")
        var profile = LaunchProfile(name: "Default", platformLabel: "Mac", target: .appBundle(path: ""))
        switch request {
        case .newGame:
            break
        case .newProfile(let gameID):
            if let existing = library.games.first(where: { $0.id == gameID }) {
                game = existing
                profile.name = ""
                if let first = existing.activeProfiles.first {
                    profile.target = first.target
                    profile.platformLabel = first.platformLabel
                }
            }
        case .edit(let profileID):
            if let entry = library.entry(profileID) {
                game = entry.game
                profile = entry.profile
            }
        }
        self.game = game
        self.profile = profile
        info = game.metadata ?? GameMetadata()
        switch profile.target {
        case .appBundle(let path):
            kind = .app
            appPath = path
        case .ryujinx(let emulator, let rom):
            kind = .ryujinx
            emulatorPath = emulator
            romPath = rom
        case .steam(let id, let install):
            kind = .steam
            steamID = String(id)
            installPath = install
        case .epic(let id, let install):
            kind = .epic
            epicID = id
            installPath = install
        case .crossover(let bottle, let program):
            kind = .crossover
            bottlePath = bottle
            programPath = program
        }
    }

    var target: LaunchTarget {
        switch kind {
        case .app: .appBundle(path: appPath)
        case .ryujinx: .ryujinx(emulatorPath: emulatorPath, romPath: romPath)
        case .steam: .steam(appID: Int(steamID) ?? 0, installPath: installPath)
        case .epic: .epic(appID: epicID, installPath: installPath)
        case .crossover: .crossover(bottlePath: bottlePath, executable: programPath)
        }
    }

    /// What stops the draft from being saved, if anything.
    var problem: String? {
        if game.title.trimmingCharacters(in: .whitespaces).isEmpty { return "Enter a game title." }
        if profile.name.trimmingCharacters(in: .whitespaces).isEmpty { return "Enter a profile name." }
        if profile.platformLabel.trimmingCharacters(in: .whitespaces).isEmpty { return "Enter a platform label." }
        if kind == .app && appPath.isEmpty { return "Choose a Mac app." }
        if kind == .ryujinx && romPath.isEmpty { return "Choose a ROM." }
        if kind == .ryujinx && emulatorPath.isEmpty { return "Choose the Ryujinx app." }
        if kind == .steam && (Int(steamID) ?? 0) <= 0 { return "Enter the Steam app ID." }
        if kind == .epic && (epicID.isEmpty || installPath.isEmpty) { return "Epic games are added with Find Games." }
        if kind == .crossover && bottlePath.isEmpty { return "Choose a bottle." }
        if kind == .crossover && programPath.isEmpty { return "Choose the Windows program." }
        if let bad = profile.environment.first(where: { !EnvVar.isValidKey($0.key) }) {
            return bad.key.isEmpty ? "Every variable needs a name." : "“\(bad.key)” is not a valid variable name."
        }
        let enabled = profile.environment.filter(\.isEnabled).map(\.key)
        if Set(enabled).count != enabled.count { return "Two enabled variables have the same name." }
        return nil
    }

    var missingPaths: [String] {
        target.requiredPaths.filter { !$0.isEmpty && !FileManager.default.fileExists(atPath: $0) }
    }
}

struct EditorSheet: View {
    private let request: EditorRequest
    private let library: GameLibraryManager

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var draft: ProfileDraft
    @State private var artworkForAllProfiles: Bool
    @State private var errorMessage: String?

    init(request: EditorRequest, library: GameLibraryManager) {
        self.request = request
        self.library = library
        _draft = State(initialValue: ProfileDraft(request: request, library: library))
        if case .newGame = request {
            _artworkForAllProfiles = State(initialValue: true)
        } else {
            _artworkForAllProfiles = State(initialValue: false)
        }
    }

    private var title: String {
        switch request {
        case .newGame: "Add Game"
        case .newProfile: "Add Profile"
        case .edit: "Edit"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Text(title)
                .font(.title2.weight(.bold))
                .padding(.top, 20)

            Form {
                if case .newGame = request, !library.entries.isEmpty {
                    Picker("Add to", selection: existingGame) {
                        Text("A new game").tag(UUID?.none)
                        ForEach(library.games.filter { $0.archivedAt == nil }) { game in
                            Text(game.title).tag(UUID?.some(game.id))
                        }
                    }
                }
                Section("Game") {
                    TextField("Game title", text: $draft.game.title)
                    TextField("Profile name", text: $draft.profile.name, prompt: Text("Stock, a mod name…"))
                    TextField("Card title (optional)", text: customTitle)
                    TextField("Platform label", text: $draft.profile.platformLabel)
                    Toggle("Modded", isOn: $draft.profile.isModded)
                }
                Section("Launch") {
                    Picker("Type", selection: $draft.kind) {
                        ForEach(ProfileDraft.TargetKind.allCases, id: \.self) { Text($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: draft.kind) { old, new in
                        // Follows the type unless the label was typed by hand.
                        if ["Mac", old.platformLabel].contains(draft.profile.platformLabel) {
                            draft.profile.platformLabel = new.platformLabel
                        }
                    }
                    switch draft.kind {
                    case .app:
                        PathField(label: "Application", path: $draft.appPath, types: [.applicationBundle])
                    case .ryujinx:
                        PathField(label: "ROM", path: $draft.romPath,
                                  types: ["nsp", "xci", "nca", "nro", "nso"].compactMap { UTType(filenameExtension: $0) })
                        PathField(label: "Ryujinx", path: $draft.emulatorPath, types: [.applicationBundle])
                    case .steam:
                        TextField("Steam app ID", text: $draft.steamID)
                        PathField(label: "Install folder", path: $draft.installPath, types: [.folder], folders: true)
                    case .epic:
                        PathField(label: "Install folder", path: $draft.installPath, types: [.folder], folders: true)
                        Text("Epic games are added with Find Games.").font(.caption).foregroundStyle(.secondary)
                    case .crossover:
                        let bottles = CrossOverService().bottles()
                        if !bottles.isEmpty {
                            Menu("Pick a bottle") {
                                ForEach(bottles, id: \.self) { bottle in
                                    Button(bottle.lastPathComponent) { draft.bottlePath = bottle.path }
                                }
                            }
                        }
                        PathField(label: "Bottle folder", path: $draft.bottlePath, types: [.folder], folders: true)
                        PathField(label: "Program (.exe)", path: $draft.programPath,
                                  types: [UTType(filenameExtension: "exe")].compactMap { $0 })
                        TextField("Game process, if different", text: processName, prompt: Text("Game.exe"))
                        Text("Only this program is timed. If the one above is a launcher, enter the game's .exe name. "
                             + "CrossOver support has not been tested against a real installation.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(draft.missingPaths, id: \.self) { path in
                        Label("Not found: \(path)", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }
                // Steam starts its own games, so variables cannot be passed to them.
                if draft.kind != .steam {
                    EnvironmentEditor(variables: $draft.profile.environment)
                }
                Section("Details") {
                    TextField("Developer", text: $draft.info.developer)
                    TextField("Publisher", text: $draft.info.publisher)
                    TextField("Release year", text: $draft.info.releaseYear)
                    TextField("Genre", text: $draft.info.genre)
                    TextField("Description", text: $draft.info.summary, axis: .vertical)
                        .lineLimit(3, reservesSpace: true)
                }
                Section("Artwork") {
                    if hasSiblings {
                        Picker("Applies to", selection: $artworkForAllProfiles) {
                            Text("This profile").tag(false)
                            Text("Every profile").tag(true)
                        }
                        .pickerStyle(.segmented)
                    }
                    HStack(spacing: 16) {
                        ArtworkDropZone(label: "Cover", kind: .cover, file: artworkFile(.cover),
                                        library: library, errorMessage: $errorMessage)
                        ArtworkDropZone(label: "Hero background", kind: .hero, file: artworkFile(.hero),
                                        library: library, errorMessage: $errorMessage)
                    }
                }
            }
            .formStyle(.grouped)

            HStack {
                if let message = errorMessage ?? draft.problem {
                    Text(message).foregroundStyle(.orange).font(.callout)
                }
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft.problem != nil)
            }
            .padding(20)
        }
        .frame(width: 640, height: 660)
    }

    private var hasSiblings: Bool {
        draft.game.activeProfiles.contains { $0.id != draft.profile.id }
    }

    /// New entries can join an existing game as another profile.
    private var existingGame: Binding<UUID?> {
        Binding {
            library.games.contains { $0.id == draft.game.id } ? draft.game.id : nil
        } set: { id in
            draft.game = library.games.first { $0.id == id } ?? Game(title: "")
            artworkForAllProfiles = id == nil
        }
    }

    private var processName: Binding<String> {
        Binding {
            draft.profile.processName ?? ""
        } set: {
            let value = $0.trimmingCharacters(in: .whitespaces)
            draft.profile.processName = value.isEmpty ? nil : value
        }
    }

    private var customTitle: Binding<String> {
        Binding {
            draft.profile.customTitle ?? ""
        } set: {
            draft.profile.customTitle = $0.isEmpty ? nil : $0
        }
    }

    private func artworkFile(_ kind: ArtworkKind) -> Binding<String?> {
        let forAll = artworkForAllProfiles || !hasSiblings
        return Binding {
            switch kind {
            case .cover: forAll ? draft.game.coverFile : draft.profile.coverFile
            case .hero: forAll ? draft.game.heroFile : draft.profile.heroFile
            }
        } set: { file in
            // A profile's own image wins over the game's, so clear it when setting one for all.
            switch (kind, forAll) {
            case (.cover, true): (draft.game.coverFile, draft.profile.coverFile) = (file, nil)
            case (.cover, false): draft.profile.coverFile = file
            case (.hero, true): (draft.game.heroFile, draft.profile.heroFile) = (file, nil)
            case (.hero, false): draft.profile.heroFile = file
            }
        }
    }

    private func save() {
        var profile = draft.profile
        profile.target = draft.target
        profile.name = profile.name.trimmingCharacters(in: .whitespaces)
        profile.platformLabel = profile.platformLabel.trimmingCharacters(in: .whitespaces)
        var game = draft.game
        game.title = game.title.trimmingCharacters(in: .whitespaces)
        game.metadata = draft.info.isEmpty ? nil : draft.info
        library.upsert(profile, in: game)
        model.select(profile.id)
        dismiss()
    }
}

private struct PathField: View {
    let label: String
    @Binding var path: String
    let types: [UTType]
    var folders = false

    var body: some View {
        HStack {
            TextField(label, text: $path)
            Button("Choose…") {
                let panel = NSOpenPanel()
                panel.allowedContentTypes = types
                panel.canChooseDirectories = folders
                panel.canChooseFiles = !folders
                panel.allowsMultipleSelection = false
                if panel.runModal() == .OK, let url = panel.url {
                    path = url.path(percentEncoded: false).trimmingSuffix("/")
                }
            }
        }
    }
}

private extension String {
    func trimmingSuffix(_ suffix: String) -> String {
        hasSuffix(suffix) ? String(dropLast(suffix.count)) : self
    }
}

private struct EnvironmentEditor: View {
    @Binding var variables: [EnvVar]

    var body: some View {
        Section("Environment Variables") {
            ForEach($variables) { $variable in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Toggle("Enabled", isOn: $variable.isEnabled)
                            .labelsHidden()
                        TextField("Name", text: $variable.key, prompt: Text("DM_FPS_TARGET"))
                            .labelsHidden()
                            .font(.body.monospaced())
                        Button {
                            var copy = variable
                            copy.id = UUID()
                            copy.isEnabled = false
                            variables.append(copy)
                        } label: {
                            Image(systemName: "plus.square.on.square")
                        }
                        .help("Duplicate (added switched off)")
                        .accessibilityLabel("Duplicate variable")
                        Button {
                            let id = variable.id
                            variables.removeAll { $0.id == id }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .help("Delete")
                        .accessibilityLabel("Delete variable")
                    }
                    TextField("Value", text: $variable.value, prompt: Text("Value"), axis: .vertical)
                        .labelsHidden()
                        .lineLimit(4, reservesSpace: true)
                        .font(.callout.monospaced())
                    Toggle("Value is a list of paths separated by “:”", isOn: $variable.isPathList)
                        .font(.caption)
                }
            }
            Button {
                variables.append(EnvVar(key: "", value: ""))
            } label: {
                Label("Add Variable", systemImage: "plus")
            }
        }
    }
}

/// Accepts an image by drag and drop or from the file picker.
private struct ArtworkDropZone: View {
    let label: String
    let kind: ArtworkKind
    @Binding var file: String?
    let library: GameLibraryManager
    @Binding var errorMessage: String?

    @State private var targeted = false
    @State private var preview: CGImage?

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 12).fill(.quaternary)
                if let preview {
                    Image(decorative: preview, scale: 1)
                        .resizable()
                        .scaledToFit()
                        .padding(6)
                } else {
                    Label("Drop \(label.lowercased()) image", systemImage: "photo.badge.plus")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(8)
                }
            }
            .frame(height: 130)
            .overlay {
                RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.accent, lineWidth: targeted ? 3 : 0)
            }
            .dropDestination(for: URL.self) { urls, _ in
                guard let url = urls.first else { return false }
                return importImage(from: url)
            } isTargeted: {
                targeted = $0
            }

            HStack {
                Button("Choose…") {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.image]
                    if panel.runModal() == .OK, let url = panel.url { _ = importImage(from: url) }
                }
                if file != nil {
                    Button("Clear") { file = nil }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .task(id: file) {
            preview = file.flatMap { ArtworkStore.thumbnail(at: library.artwork.url(for: $0, kind: kind), maxPixel: 500) }
        }
    }

    private func importImage(from url: URL) -> Bool {
        do {
            file = try library.artwork.save(Data(contentsOf: url), kind: kind)
            errorMessage = nil
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }
}
