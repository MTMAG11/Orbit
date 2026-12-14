import Foundation
@testable import Nexus

/// An example library: one nxnative game with a mod.
enum SeedData {
    static let folder = URL.homeDirectory.appending(path: "Games").path(percentEncoded: false)
    static let botwApp = "\(folder)/BOTW/BOTW Stock.app"
    static let zeldasBalladOverlay = "\(folder)/mods/Breath of the Wild/Zeldas Ballad/contents/01007EF00011E000/romfs:\(folder)/mods/Breath of the Wild/Zeldas Ballad/contents/01007EF00011F001/romfs"

    static func games() -> [Game] {
        let stock = LaunchProfile(
            name: "Stock",
            customTitle: "The Legend of Zelda: Breath of the Wild (Stock)",
            platformLabel: "nxnative",
            sortIndex: 0,
            target: .appBundle(path: botwApp)
        )
        let mod = LaunchProfile(
            name: "Zelda's Ballad",
            customTitle: "Zelda's Ballad (BotW Mod)",
            platformLabel: "nxnative",
            isModded: true,
            sortIndex: 1,
            target: .appBundle(path: botwApp),
            environment: [EnvVar(key: "DM_ROMFS_OVERLAY", value: zeldasBalladOverlay, isPathList: true)]
        )
        return [Game(title: "The Legend of Zelda: Breath of the Wild", profiles: [stock, mod])]
    }
}
