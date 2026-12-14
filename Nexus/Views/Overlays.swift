import SwiftUI

struct DialogView<Actions: View>: View {
    let title: String
    let message: String
    @ViewBuilder var actions: Actions

    var body: some View {
        OverlayCard(level: 2) {
            Text(title).font(.title2.weight(.bold))
            Text(message)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                actions
            }
        }
    }
}

struct OverlayCard<Content: View>: View {
    var level = 1
    @ViewBuilder var content: Content

    var body: some View {
        ZStack {
            Color.black.opacity(0.6).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 16) { content }
                .padding(28)
                .frame(width: 500)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
                .shadow(radius: 40)
        }
        .environment(\.focusLevel, level)
    }
}

/// Controllers, audio and Steam, just before starting.
struct PreLaunchView: View {
    let entry: LibraryEntry

    @Environment(AppModel.self) private var model

    var body: some View {
        let pads = model.controllers.pads
        let audio = model.system.bluetoothAudio
        OverlayCard {
            Badges(profile: entry.profile)
            Text(entry.title).font(.title.weight(.bold))

            VStack(alignment: .leading, spacing: 8) {
                if pads.isEmpty {
                    Label("No controller connected", systemImage: "gamecontroller").foregroundStyle(.secondary)
                }
                ForEach(pads) { Label($0.summary, systemImage: "gamecontroller.fill") }
                if !audio.isEmpty && model.controllers.hasBluetoothPad {
                    Label("\(audio.joined(separator: ", ")) and a controller are both on Bluetooth. This may add some delay.",
                          systemImage: "headphones")
                        .foregroundStyle(.yellow)
                }
                Label(model.system.isSteamRunning ? "Steam is running" : "Steam is not running", systemImage: "cloud")
                    .foregroundStyle(.secondary)
            }

            HStack {
                if model.system.isSteamRunning && entry.profile.platform != .steam {
                    FocusButton("Force-Quit Steam", id: "quit-steam") { model.confirmQuitSteam() }
                }
                Spacer()
                FocusButton("Cancel", id: "cancel-launch") { model.overlay = nil }
                FocusButton("Play", id: "launch", symbol: "play.fill", prominent: true, isDefault: true) {
                    model.launch(entry)
                }
            }
        }
    }
}

struct NowPlayingView: View {
    @Environment(AppModel.self) private var model
    @Environment(GameLibraryManager.self) private var library

    var body: some View {
        let pending = library.log.pending
        OverlayCard {
            Text(pending?.title ?? "Starting…").font(.title.weight(.bold))
            switch model.sessions.phase {
            case .playing:
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let seconds = Int(model.sessions.elapsed(at: context.date))
                    Text(String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60))
                        .font(.system(size: 52, weight: .semibold))
                        .monospacedDigit()
                }
                Text(model.sessions.isAway ? "Clock stopped: the game isn't in front. It carries on when you go back."
                                           : "Playing. Time is being recorded.")
                    .foregroundStyle(.secondary)
            case .waiting:
                ProgressView()
                Text(pending?.engineName != nil
                     ? "Press Play in the game's own window. The timer starts when the game does."
                     : pending?.appearBy != nil
                     ? "Waiting for the game to start. Updates can take a while."
                     : "Waiting for the game…")
                    .foregroundStyle(.secondary)
            case .idle:
                ProgressView()
            }
            HStack {
                if model.sessions.phase == .waiting && pending?.appearBy != nil {
                    FocusButton("Stop Waiting", id: "stop-waiting") { model.sessions.stopWaiting() }
                } else if model.sessions.phase != .idle {
                    FocusButton("Force-Quit Game", id: "quit-game") { model.confirmQuitGame() }
                }
                Spacer()
                FocusButton("Close", id: "hide-playing", prominent: true, isDefault: true) { model.overlay = nil }
            }
        }
    }
}

/// Adds imported playtime, or corrects one session's length. Works with a controller.
struct TimeEditorView: View {
    let profileID: UUID
    var sessionID: UUID?

    @Environment(AppModel.self) private var model
    @Environment(GameLibraryManager.self) private var library
    @State private var hours = 0
    @State private var minutes = 0

    var body: some View {
        OverlayCard {
            Text(sessionID == nil ? "Add Past Playtime" : "Correct Session Length").font(.title2.weight(.bold))
            Text(sessionID == nil
                 ? "For time played before Nexus. It is listed separately from tracked sessions."
                 : "The tracked record is kept, and the difference is saved as a correction.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            SettingRow(id: "hours", title: "Hours", value: "\(hours)", adjust: { stepHours($0) }) { stepHours(1) }
            SettingRow(id: "minutes", title: "Minutes", value: "\(minutes)", adjust: { stepMinutes($0) }) { stepMinutes(1) }
            HStack(spacing: 8) {
                ForEach([1, 10, 100], id: \.self) { amount in
                    FocusButton("+\(amount) h", id: "add-\(amount)") { hours += amount }
                }
            }
            HStack {
                Spacer()
                FocusButton("Cancel", id: "cancel-time") { model.overlay = nil }
                FocusButton("Save", id: "save-time", prominent: true, isDefault: true, action: save)
            }
        }
        .onAppear {
            guard let session = library.log.sessions.first(where: { $0.id == sessionID }) else { return }
            let total = Int(library.log.effectiveDuration(of: session))
            (hours, minutes) = (total / 3600, total / 60 % 60)
        }
    }

    private func stepHours(_ step: Int) { hours = max(0, hours + step) }
    private func stepMinutes(_ step: Int) { minutes = (minutes + step * 5 + 60) % 60 }

    private func save() {
        let seconds = TimeInterval(hours * 3600 + minutes * 60)
        if let sessionID {
            library.correct(sessionID: sessionID, to: seconds)
        } else if seconds > 0 {
            library.addImportedTime(profileID: profileID, seconds: seconds)
        }
        model.overlay = nil
    }
}
