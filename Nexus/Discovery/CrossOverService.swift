import Foundation

/// Preliminary CrossOver support, following its documented bottle layout.
struct CrossOverService: Sendable {
    var bottlesFolder: URL = URL.applicationSupportDirectory.appending(path: "CrossOver/Bottles")
    var appPath = "/Applications/CrossOver.app"

    var wine: URL { URL(filePath: appPath).appending(path: "Contents/SharedSupport/CrossOver/bin/wine") }

    func bottles() -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(at: bottlesFolder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        return items.filter { FileManager.default.fileExists(atPath: $0.appending(path: "drive_c").path) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Programs installed in a bottle, without installers and helpers.
    func executables(bottle: URL) -> [URL] {
        var result: [URL] = []
        for folder in ["drive_c/Program Files", "drive_c/Program Files (x86)", "drive_c/GOG Games"] {
            guard let items = FileManager.default.enumerator(at: bottle.appending(path: folder), includingPropertiesForKeys: nil, options: .skipsHiddenFiles) else { continue }
            for case let url as URL in items {
                if items.level >= 4 || ["Common Files", "Internet Explorer", "Windows NT"].contains(url.lastPathComponent) {
                    items.skipDescendants()
                }
                let name = url.lastPathComponent.lowercased()
                guard url.pathExtension.lowercased() == "exe",
                      !["unins", "setup", "install", "redist", "crash", "helper", "report", "iexplore", "wmplayer", "wordpad"].contains(where: name.contains)
                else { continue }
                result.append(url)
            }
        }
        return Array(result.sorted { $0.path < $1.path }.prefix(60))
    }
}
