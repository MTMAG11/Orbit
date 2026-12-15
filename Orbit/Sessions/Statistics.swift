import Foundation

struct DayPlay: Identifiable, Equatable {
    var day: Date
    var profileID: UUID
    var seconds: TimeInterval
    var id: String { "\(day.timeIntervalSince1970)-\(profileID)" }
}

enum Statistics {
    /// Tracked time per day and profile for the last `days` days, split at midnight.
    static func daily(log: SessionLog, profileIDs: Set<UUID>, days: Int, now: Date = .now, calendar: Calendar = .current) -> [DayPlay] {
        let today = calendar.startOfDay(for: now)
        guard let first = calendar.date(byAdding: .day, value: -(days - 1), to: today) else { return [] }
        var totals: [UUID: [Date: TimeInterval]] = [:]

        for session in log.sessions where profileIDs.contains(session.profileID) {
            for (day, seconds) in split(session, total: log.effectiveDuration(of: session), calendar: calendar) where day >= first && day <= today {
                totals[session.profileID, default: [:]][day, default: 0] += seconds
            }
        }
        return totals.flatMap { profile, values in
            values.map { DayPlay(day: $0.key, profileID: profile, seconds: $0.value) }
        }
        .sorted { $0.day < $1.day }
    }

    /// Consecutive days with play, ending today or yesterday.
    static func streak(log: SessionLog, profileIDs: Set<UUID>, now: Date = .now, calendar: Calendar = .current) -> Int {
        let played = Set(log.sessions
            .filter { profileIDs.contains($0.profileID) }
            .flatMap { split($0, total: log.effectiveDuration(of: $0), calendar: calendar).map(\.0) })
        var day = calendar.startOfDay(for: now)
        if !played.contains(day) {
            day = calendar.date(byAdding: .day, value: -1, to: day) ?? day
        }
        var count = 0
        while played.contains(day) {
            count += 1
            day = calendar.date(byAdding: .day, value: -1, to: day) ?? .distantPast
        }
        return count
    }

    private static func split(_ session: PlaySession, total: TimeInterval, calendar: Calendar) -> [(Date, TimeInterval)] {
        let end = session.end ?? session.lastHeartbeat
        let wall = end.timeIntervalSince(session.start)
        guard wall > 0 else { return [(calendar.startOfDay(for: session.start), total)] }

        var result: [(Date, TimeInterval)] = []
        var cursor = session.start
        while cursor < end {
            let day = calendar.startOfDay(for: cursor)
            let next = calendar.date(byAdding: .day, value: 1, to: day) ?? end
            let stop = min(next, end)
            result.append((day, total * stop.timeIntervalSince(cursor) / wall))
            cursor = stop
        }
        return result
    }
}
