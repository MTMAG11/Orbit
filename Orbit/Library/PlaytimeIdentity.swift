import Foundation

/// What a platform counts as one game, however many paths or profiles lead to it.
enum PlaytimeIdentity {
    /// Update and add-on IDs share their base game's identity.
    static func ryujinx(titleID: String) -> String {
        guard let value = UInt64(titleID, radix: 16) else { return "ryujinx:\(titleID.uppercased())" }
        return "ryujinx:" + String(format: "%016llX", value & ~0x1FFF)
    }

    static func imported(_ source: ImportSource) -> String {
        switch source.platform {
        case .ryujinx: ryujinx(titleID: source.externalID)
        default: "\(source.platform.rawValue):\(source.externalID)"
        }
    }

    /// Nil where the platform keeps no total of its own to double-count against.
    static func of(_ profile: LaunchProfile, in game: Game) -> String? {
        switch profile.target {
        case .steam(let id, _):
            return "steam:\(id)"
        case .ryujinx(_, let rom):
            guard let id = RyujinxService.titleID(inFileName: (rom as NSString).lastPathComponent) ?? game.titleID else {
                return "ryujinx-path:\(URL(filePath: rom).resolvingSymlinksInPath().path)"
            }
            return ryujinx(titleID: id)
        case .appBundle, .crossover, .epic:
            return nil
        }
    }

    /// Time Orbit tracked for a platform's game, which the platform's total also holds.
    /// Lengths are as tracked, so that corrections made in Orbit survive a refresh.
    static func tracked(_ source: ImportSource, profileID: UUID, games: [Game], log: SessionLog) -> TimeInterval {
        let wanted = imported(source)
        var profiles: [UUID: String] = [:]
        var target: LaunchTarget?
        for game in games {
            for profile in game.profiles {
                if let identity = of(profile, in: game) { profiles[profile.id] = identity }
                if profile.id == profileID { target = profile.target }
            }
        }
        // The same launch target covers ROMs whose names carry no title ID.
        let sameTarget = Set(games.flatMap(\.profiles).filter { $0.target == target }.map(\.id))

        return log.sessions.reduce(0) { total, session in
            let matches = (session.identity ?? profiles[session.profileID]) == wanted
                || (session.identity == nil && (session.profileID == profileID || sameTarget.contains(session.profileID)))
            // Another Steam account's sessions are not in this account's total.
            let otherAccount = session.account.map { !source.account.isEmpty && $0 != source.account } ?? false
            return matches && !otherAccount ? total + session.duration + (session.idleSeconds ?? 0) : total
        }
    }
}
