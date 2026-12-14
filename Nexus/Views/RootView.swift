import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(GameLibraryManager.self) private var library

    var body: some View {
        @Bindable var model = model
        let blocked = model.confirmation != nil || !library.notices.isEmpty

        ZStack {
            BackdropView(entry: backdropEntry, blur: model.screen == .library ? 6 : 36)

            VStack(spacing: 0) {
                if !isDetail { TopBar() }
                switch model.screen {
                case .library: LibraryView()
                case .statistics: StatisticsView()
                case .settings: SettingsView()
                case .detail(let id):
                    if let entry = library.entry(id) {
                        GameDetailView(entry: entry)
                    } else {
                        LibraryView()
                    }
                }
                HintBar()
            }
            .disabled(blocked || model.overlay != nil)

            overlay.disabled(blocked)
            dialog
        }
        .tint(Theme.accent)
        .onChange(of: library.notices.count) { model.syncFocus() }
        .onChange(of: model.sessions.phase) { _, phase in
            // The "now playing" card goes away with the game.
            if phase == .idle && model.overlay == .nowPlaying { model.overlay = nil }
            model.syncFocus()
        }
        .sheet(item: $model.editor) { request in
            EditorSheet(request: request, library: library)
        }
        .background(WindowAccessor { window in
            // Keeps the search box from taking the arrow keys.
            window.makeFirstResponder(nil)
            if library.settings.openInFullScreen, !window.styleMask.contains(.fullScreen) {
                window.toggleFullScreen(nil)
            }
        })
    }

    private var isDetail: Bool {
        if case .detail = model.screen { true } else { false }
    }

    private var backdropEntry: LibraryEntry? {
        if case .detail(let id) = model.screen { return library.entry(id) }
        return model.selected
    }

    @ViewBuilder private var overlay: some View {
        switch model.overlay {
        case .preLaunch(let id):
            if let entry = library.entry(id) { PreLaunchView(entry: entry) }
        case .nowPlaying:
            NowPlayingView()
        case .addTime(let id):
            TimeEditorView(profileID: id)
        case .correct(let sessionID):
            if let session = library.log.sessions.first(where: { $0.id == sessionID }) {
                TimeEditorView(profileID: session.profileID, sessionID: sessionID)
            }
        case nil:
            EmptyView()
        }
    }

    /// Dialogs are drawn in-app so a controller can answer them.
    @ViewBuilder private var dialog: some View {
        if let notice = library.notices.first {
            DialogView(title: "Nexus", message: notice) {
                FocusButton("OK", id: "ok", prominent: true, isDefault: true) { library.notices.removeFirst() }
            }
        } else if let confirmation = model.confirmation {
            DialogView(title: confirmation.title, message: confirmation.message) {
                FocusButton("Cancel", id: "cancel-confirm", isDefault: true) { model.confirmation = nil }
                FocusButton(confirmation.actionLabel, id: "accept-confirm", prominent: true) {
                    model.confirmation = nil
                    confirmation.action()
                }
            }
        }
    }
}

private struct TopBar: View {
    @Environment(AppModel.self) private var model
    @Environment(GameLibraryManager.self) private var library

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 10) {
            Text("NEXUS")
                .font(.title2.weight(.heavy))
                .tracking(4)
                .padding(.trailing, 16)

            tab("Library", .library)
            tab("Statistics", .statistics)
            tab("Settings", .settings)

            Spacer()

            if model.sessions.phase != .idle {
                FocusButton("Now Playing", id: "now-playing", symbol: "play.circle.fill") { model.overlay = .nowPlaying }
            }

            if model.screen == .library {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search", text: $model.searchText)
                        .textFieldStyle(.plain)
                        .accessibilityLabel("Search library")
                    if !model.searchText.isEmpty {
                        Button {
                            model.searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .frame(width: 190)
                .background(.ultraThinMaterial, in: Capsule())

                ForEach(LibraryLayout.allCases, id: \.self) { layout in
                    let change = { withAnimation(Theme.spring) { library.updateSettings { $0.layout = layout } } }
                    Button(action: change) {
                        Image(systemName: layout.symbol).frame(width: 18)
                    }
                    .buttonStyle(PillButtonStyle(prominent: library.settings.layout == layout))
                    .controllerFocus("layout-\(layout.rawValue)", confirm: change)
                    .help("\(layout.label) layout")
                    .accessibilityLabel("\(layout.label) layout")
                }
            }

            FocusButton("Add Game", id: "add-game", symbol: "plus") { model.editor = .newGame }
        }
        .padding(.horizontal, 36)
        .padding(.top, 36)
        .padding(.bottom, 8)
    }

    private func tab(_ title: String, _ screen: Screen) -> some View {
        FocusButton(title, id: "tab-\(title)", prominent: model.screen == screen) { model.show(screen) }
    }
}

/// Always says what the buttons do.
private struct HintBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 22) {
            Spacer()
            if model.usingController {
                hint("Ⓐ / ✕", "Select")
                hint("Ⓑ / ○", "Back")
                hint("□", "Details")
                hint("L / R", "Tabs")
                hint("Options / +", "Settings")
            } else {
                hint("← → ↑ ↓", "Move")
                hint("Return", "Select")
                hint("I", "Details")
                hint("Esc", "Back")
                hint("⌘N", "Add game")
            }
        }
        .font(.caption)
        .padding(.horizontal, 36)
        .padding(.vertical, 10)
    }

    private func hint(_ key: String, _ label: String) -> some View {
        HStack(spacing: 6) {
            Text(key)
                .fontWeight(.semibold)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(.white.opacity(0.14), in: Capsule())
            Text(label).foregroundStyle(.secondary)
        }
    }
}

/// Gives access to the hosting NSWindow once it exists.
private struct WindowAccessor: NSViewRepresentable {
    let onWindow: @MainActor (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window {
                window.collectionBehavior.insert(.fullScreenPrimary)
                onWindow(window)
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
