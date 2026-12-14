import Charts
import SwiftUI

/// Hours played on each of the last seven days.
struct WeeklyChart: View {
    let entries: [LibraryEntry]

    @Environment(GameLibraryManager.self) private var library

    var body: some View {
        let data = Statistics.daily(log: library.log, profileIDs: Set(entries.map(\.id)), days: 7)
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let start = calendar.date(byAdding: .day, value: -6, to: today) ?? today
        let end = calendar.date(byAdding: .day, value: 1, to: today) ?? today

        Chart(data) { item in
            BarMark(x: .value("Day", item.day, unit: .day), y: .value("Hours", item.seconds / 3600))
                .foregroundStyle(by: .value("Profile", name(item.profileID)))
                .cornerRadius(4)
        }
        .chartXScale(domain: start...end)
        .chartXAxis {
            AxisMarks(values: .stride(by: .day)) { _ in
                AxisValueLabel(format: .dateTime.weekday(.abbreviated), centered: true)
            }
        }
        .chartYAxisLabel("Hours")
        .chartLegend(entries.count > 1 ? .visible : .hidden)
        .frame(height: 180)
        .overlay {
            if data.isEmpty {
                Text("Nothing played in the last 7 days").foregroundStyle(.secondary)
            }
        }
    }

    private func name(_ id: UUID) -> String {
        entries.first { $0.id == id }?.profile.name ?? "Removed"
    }
}
