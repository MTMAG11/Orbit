import Foundation

struct SteamAppInfo: Equatable, Sendable {
    var name: String
    var type: String
    var systems: String

    var isGame: Bool { ["game", "beta", "demo"].contains(type.lowercased()) }
    var runsOnMac: Bool { systems.contains("macos") }
}

/// Reads `appcache/appinfo.vdf`, Steam's binary cache of details for the apps an account knows.
/// It gives names for games that are not installed.
enum SteamAppInfoReader {
    private struct Malformed: Error {}

    private struct Reader {
        let data: [UInt8]
        var position = 0
        var keys: [String] = []

        mutating func byte() throws -> UInt8 {
            guard position < data.count else { throw Malformed() }
            defer { position += 1 }
            return data[position]
        }

        mutating func number(_ size: Int) throws -> UInt64 {
            var value: UInt64 = 0
            for shift in 0..<size { value |= UInt64(try byte()) << (shift * 8) }
            return value
        }

        mutating func string() throws -> String {
            guard position < data.count, let end = data[position...].firstIndex(of: 0) else { throw Malformed() }
            defer { position = end + 1 }
            return String(decoding: data[position..<end], as: UTF8.self)
        }

        /// Collects the strings under `common`, the only section Nexus needs.
        mutating func object(depth: Int, inCommon: Bool, into found: inout [String: String]) throws {
            guard depth < 16 else { throw Malformed() }
            while true {
                let kind = try byte()
                if kind == 8 { return }
                let key: String
                if keys.isEmpty {
                    key = try string()
                } else {
                    let index = Int(try number(4))
                    guard index < keys.count else { throw Malformed() }
                    key = keys[index]
                }
                switch kind {
                case 0: try object(depth: depth + 1, inCommon: inCommon || (depth == 1 && key == "common"), into: &found)
                case 1:
                    let value = try string()
                    if inCommon && depth == 2 { found[key] = value }
                case 2, 3, 4, 6: _ = try number(4)
                case 7, 10: _ = try number(8)
                default: throw Malformed()
                }
            }
        }
    }

    static func read(_ data: Data) -> [Int: SteamAppInfo] {
        var reader = Reader(data: [UInt8](data))
        var result: [Int: SteamAppInfo] = [:]
        do {
            let magic = try reader.number(4)
            _ = try reader.number(4)
            switch magic {
            case 0x0756_4429:
                // Key names are stored once, in a table at the end.
                let table = Int(truncatingIfNeeded: try reader.number(8))
                let start = reader.position
                guard table > 0, table < reader.data.count else { return [:] }
                reader.position = table
                let count = try reader.number(4)
                var keys: [String] = []
                for _ in 0..<count { keys.append(try reader.string()) }
                reader.keys = keys
                reader.position = start
            case 0x0756_4428:
                break
            default:
                return [:]
            }

            while true {
                let id = Int(try reader.number(4))
                if id == 0 { break }
                let size = Int(try reader.number(4))
                let next = reader.position + size
                reader.position += 60   // state, update time, token, two hashes, change number
                var found: [String: String] = [:]
                try reader.object(depth: 0, inCommon: false, into: &found)
                if let name = found["name"] {
                    result[id] = SteamAppInfo(name: name, type: found["type"] ?? "", systems: found["oslist"] ?? "")
                }
                reader.position = next
            }
        } catch {
            // A damaged or newer file gives whatever was readable.
        }
        return result
    }
}
