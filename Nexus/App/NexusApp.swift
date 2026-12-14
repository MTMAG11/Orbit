import SwiftUI

@main
struct NexusApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel()

    var body: some Scene {
        Window("Nexus", id: "main") {
            RootView()
                .environment(model)
                .environment(model.library)
                .environment(model.focus)
                .frame(minWidth: 1040, minHeight: 700)
                .preferredColorScheme(.dark)
                .onAppear {
                    delegate.model = model
                    model.startInput()
                    model.recoverInterruptedRestore()
                    model.sessions.watchForGames()
                    model.refreshImportedPlaytime()
                    model.fetchMissingArtwork()
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    model.refreshImportedPlaytime()
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 800)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Add Game…") { model.editor = .newGame }
                    .keyboardShortcut("n")
                Button("Find Games…") { model.show(.discover) }
                    .keyboardShortcut("f", modifiers: [.command, .shift])
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { model.show(.settings) }
                    .keyboardShortcut(",")
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var model: AppModel?

    /// Closing the window must not stop tracking, whether a game is running or may start.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        model.map { $0.sessions.phase == .idle && !$0.library.settings.trackOutsideNexus } ?? true
    }

    func applicationWillTerminate(_ notification: Notification) {
        model?.library.persistence.flush()
    }
}
