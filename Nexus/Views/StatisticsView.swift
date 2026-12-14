import SwiftUI

struct StatisticsView: View {
    @Environment(AppModel.self) private var model
    @Environment(GameLibraryManager.self) private var library
    @Environment(FocusCoordinator.self) private var focus

    var body: some View {
        let entries = library.entries
        let ids = Set(library.games.flatMap(\.profiles).map(\.id))
        let total = PlaytimeSummary(log: library.log, profileIDs: ids)

        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Panel(title: "Overall") {
                        HStack(spacing: 40) {
                            Stat(label: "Total playtime", value: Format.playtime(total.totalSeconds))
                            Stat(label: "Tracked", value: Format.playtime(total.trackedSeconds))
                            Stat(label: "Added by hand", value: total.manualSeconds == 0 ? "—" : Format.playtime(total.manualSeconds))
                            Stat(label: "Sessions", value: "\(total.sessionCount)")
                            Stat(label: "Day streak", value: "\(Statistics.streak(log: library.log, profileIDs: ids))")
                        }
                    }
                    Panel(title: "Last 7 Days") { WeeklyChart(entries: entries) }
                    Panel(title: "By Game") {
                        ForEach(entries.sorted { library.summary(profileID: $0.id).totalSeconds > library.summary(profileID: $1.id).totalSeconds }) { entry in
                            row(entry)
                        }
                    }
                }
                .padding(36)
                .frame(maxWidth: 1000)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: focus.focusedID) { _, id in
                if focus.showsRing, let id { withAnimation { proxy.scrollTo(id) } }
            }
        }
        .onAppear { model.syncFocus() }
    }

    private func row(_ entry: LibraryEntry) -> some View {
        let summary = library.summary(profileID: entry.id)
        let detail = "\(summary.sessionCount) \(summary.sessionCount == 1 ? "session" : "sessions") · average \(Format.playtime(summary.averageSeconds)) · longest \(Format.playtime(summary.longestSeconds)) · streak \(Statistics.streak(log: library.log, profileIDs: [entry.id])) · last \(Format.lastPlayed(summary.lastPlayed))"
        return SettingRow(id: "stat-\(entry.id)", title: entry.title, value: Format.playtime(summary.totalSeconds)) {
            model.openDetail(entry.id)
        }
        .help(detail)
        .padding(.bottom, 18)
        .overlay(alignment: .bottomLeading) {
            Text(summary.sessionCount == 0 ? "Not played yet" : detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.leading, 14)
        }
    }
}
