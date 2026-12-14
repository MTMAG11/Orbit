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
    /// The command line, used to tell Windows programs apart. Empty if it cannot be read.
    static func arguments(pid: Int32) -> [String] {
        var name = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [] }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&name, 3, &buffer, &size, nil, 0) == 0 else { return [] }

        // Layout: argument count, executable path, padding zeros, then the arguments.
        let count = buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        var index = MemoryLayout<Int32>.size
        while index < size && buffer[index] != 0 { index += 1 }
        while index < size && buffer[index] == 0 { index += 1 }
        var result: [String] = []
        while index < size && result.count < count {
            let end = buffer[index..<size].firstIndex(of: 0) ?? size
            result.append(String(decoding: buffer[index..<end], as: UTF8.self))
            index = end + 1
        }
        return result
    }

    /// The variables a process was started with. Empty if they cannot be read.
    static func environment(pid: Int32) -> [String: String] {
        var name = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [:] }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&name, 3, &buffer, &size, nil, 0) == 0 else { return [:] }

        // They follow the arguments.
        var skip = Int(buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        var index = MemoryLayout<Int32>.size
        while index < size && buffer[index] != 0 { index += 1 }
        while index < size && buffer[index] == 0 { index += 1 }
        var result: [String: String] = [:]
        while index < size {
            let end = buffer[index..<size].firstIndex(of: 0) ?? size
            if skip > 0 {
                skip -= 1
            } else {
                let pair = String(decoding: buffer[index..<end], as: UTF8.self).split(separator: "=", maxSplits: 1)
                if pair.count == 2 { result[String(pair[0])] = String(pair[1]) }
            }
            index = end + 1
        }
        return result
    }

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
    /// Set for Windows programs, which all run the same executable.
    let matchArgument: String?
    /// The game is started by another app, so it may already have been running.
    let startedElsewhere: Bool
    private let arguments: @Sendable (Int32) -> [String]
    private(set) var known: [ProcessIdentity]

    struct Status {
        var anyAlive: Bool
        /// The processes that count as "playing".
        var game: [ProcessSnapshot]
    }

    init(bundlePath: String, engineName: String?, launchDate: Date, known: [ProcessIdentity],
         matchArgument: String? = nil, startedElsewhere: Bool = false,
         arguments: @escaping @Sendable (Int32) -> [String] = { ProcessTable.arguments(pid: $0) }) {
        self.matchArgument = matchArgument?.lowercased()
        self.startedElsewhere = startedElsewhere
        self.arguments = arguments
        self.bundlePath = URL(filePath: bundlePath).resolvingSymlinksInPath().path
        self.engineName = engineName
        self.launchDate = launchDate
        self.known = known
    }

    /// Matched narrowly: plenty of games have "crash" in their names.
    static func isCrashReporter(_ name: String) -> Bool {
        let plain = name.lowercased().filter { $0.isLetter || $0.isNumber }
        return ["crashhandler", "crashpad", "crashreport", "crashsender"].contains(where: plain.contains)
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

        if let matchArgument {
            for process in processes where alive[process.pid] == nil && process.start >= launchDate.addingTimeInterval(-2) {
                let script = ["perl", "sh", "bash"].contains(URL(filePath: process.path).lastPathComponent)
                if !script && CrossOverService.runs(matchArgument, arguments: arguments(process.pid)) {
                    alive[process.pid] = process
                }
            }
            known = alive.values.map(\.identity).sorted { $0.pid < $1.pid }
            return Status(anyAlive: !alive.isEmpty, game: Array(alive.values))
        }

        let prefix = bundlePath + "/"
        var added = true
        while added {
            added = false
            for process in processes where alive[process.pid] == nil
                && (startedElsewhere || process.start >= launchDate.addingTimeInterval(-2)) {
                if alive[process.parent] != nil || process.path.hasPrefix(prefix) {
                    alive[process.pid] = process
                    added = true
                }
            }
        }

        known = alive.values.map(\.identity).sorted { $0.pid < $1.pid }
        let game = alive.values.filter { process in
            let name = URL(filePath: process.path).lastPathComponent
            // Crash reporters outlive the games they watch.
            if startedElsewhere && Self.isCrashReporter(name) { return false }
            return engineName.map { name == $0 } ?? true
        }
        return Status(anyAlive: !alive.isEmpty, game: Array(game))
    }
}
