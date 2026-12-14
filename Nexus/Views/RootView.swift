import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(GameLibraryManager.self) private var library

    var body: some View {
        @Bindable var model = model
        let blocked = model.confirmation != nil || !library.notices.isEmpty

        ZStack {
            BackdropView(entry: backdropEntry, blur: model.screen == .library ? 6 : 36)

            // Behind the buttons, so only empty space at the top responds.
            TitleBarArea()
                .frame(height: 100)
                .frame(maxHeight: .infinity, alignment: .top)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                if !isDetail { TopBar() }
                switch model.screen {
                case .library: LibraryView()
                case .statistics: StatisticsView()
                case .settings: SettingsView()
                case .discover: DiscoverView()
                case .sources: SourcesView()
                case .artwork(let id):
                    if let entry = library.entry(id) {
                        ArtworkPickerView(entry: entry)
                    } else {
                        LibraryView()
                    }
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
            // The card is only in the way once the game has started, and means nothing after it.
            if phase != .waiting && model.overlay == .nowPlaying { model.overlay = nil }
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
        switch model.screen {
        case .detail, .artwork: true
        default: false
        }
    }

    private var backdropEntry: LibraryEntry? {
        switch model.screen {
        case .detail(let id), .artwork(let id): library.entry(id)
        default: model.selected
        }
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
        case .collection(let id, let gameID):
            CollectionEditorView(collectionID: id, adding: gameID)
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
            tab("Find Games", .discover)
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
                .frame(width: 170)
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
                hint("△", "Favorite")
                hint("L / R", model.screen == .library ? "Platform" : "Tabs")
                hint("Options / +", "Settings")
            } else {
                hint("← → ↑ ↓", "Move")
                hint("Return", "Select")
                hint("I", "Details")
                hint("F", "Favorite")
                hint("[ ]", model.screen == .library ? "Platform" : "Tabs")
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

/// The window has no visible title bar, so this stands in for it: drag to move,
/// double-click to fill the screen and again to go back.
private struct TitleBarArea: NSViewRepresentable {
    func makeNSView(context: Context) -> TitleBarView { TitleBarView() }
    func updateNSView(_ nsView: TitleBarView, context: Context) {}
}

final class TitleBarView: NSView {
    private var previousFrame: NSRect?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        if event.clickCount == 2 {
            toggleFill(window)
        } else if event.clickCount == 1 {
            window.performDrag(with: event)
        }
    }

    func toggleFill(_ window: NSWindow) {
        guard !window.styleMask.contains(.fullScreen), let screen = window.screen?.visibleFrame else { return }
        if window.frame == screen {
            let size = NSSize(width: 1280, height: 800)
            let fallback = NSRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2,
                                  width: size.width, height: size.height)
            window.setFrame(previousFrame ?? fallback, display: true, animate: true)
        } else {
            previousFrame = window.frame
            window.setFrame(screen, display: true, animate: true)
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
