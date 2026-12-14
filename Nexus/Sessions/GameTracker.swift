import Darwin
import Foundation

struct ProcessSnapshot: Hashable, Sendable {
    var pid: Int32
    var parent: Int32
    var start: Date
    var path: String

    var identity: ProcessIdentity { ProcessIdentity(pid: pid, startTime: start, executablePath: path) }
}

enum ProcessTable {
    /// Every process whose details this user may read.
    static func snapshot() -> [ProcessSnapshot] {
        let estimate = proc_listallpids(nil, 0)
        guard estimate > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(estimate) + 64)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        var path = [CChar](repeating: 0, count: 4096)

        return pids.prefix(max(0, Int(count))).compactMap { pid in
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
            let length = proc_pidpath(pid, &path, UInt32(path.count))
            guard length > 0 else { return nil }
            return ProcessSnapshot(
                pid: pid,
                parent: Int32(bitPattern: info.pbi_ppid),
                start: Date(timeIntervalSince1970: Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000),
                path: String(decoding: path.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
            )
        }
    }
}

/// Decides, from a process list, which processes belong to a launched game.
struct GameTracker: Sendable {
    let bundlePath: String
    let engineName: String?
    let launchDate: Date
    private(set) var known: [ProcessIdentity]

    struct Status {
        var anyAlive: Bool
        /// The processes that count as "playing".
        var game: [ProcessSnapshot]
    }

    init(bundlePath: String, engineName: String?, launchDate: Date, known: [ProcessIdentity]) {
        self.bundlePath = URL(filePath: bundlePath).resolvingSymlinksInPath().path
        self.engineName = engineName
        self.launchDate = launchDate
        self.known = known
    }

    mutating func update(_ processes: [ProcessSnapshot]) -> Status {
        // PID and start time together, so a reused PID is not mistaken for the game.
        let identities = Dictionary(known.map { ($0.pid, $0.startTime) }, uniquingKeysWith: { first, _ in first })
        var alive: [Int32: ProcessSnapshot] = [:]
        for process in processes {
            if let start = identities[process.pid], abs(start.timeIntervalSince(process.start)) < 1.5 {
                alive[process.pid] = process
            }
        }

        let prefix = bundlePath + "/"
        var added = true
        while added {
            added = false
            for process in processes where alive[process.pid] == nil && process.start >= launchDate.addingTimeInterval(-2) {
                if alive[process.parent] != nil || process.path.hasPrefix(prefix) {
                    alive[process.pid] = process
                    added = true
                }
            }
        }

        known = alive.values.map(\.identity).sorted { $0.pid < $1.pid }
        let game = alive.values.filter { process in
            engineName.map { URL(filePath: process.path).lastPathComponent == $0 } ?? true
        }
        return Status(anyAlive: !alive.isEmpty, game: Array(game))
    }
}
