import Foundation

/// Box art, banners and details from the search on Nintendo's own website. No key is needed;
/// only the game's title is sent.
struct NintendoGame: Hashable, Sendable {
    var title: String
    var cover: URL?
    var hero: URL?
    var metadata: GameMetadata
}

extension ArtworkFetchService {
    static func nintendoGames(searchResponse data: Data) -> [NintendoGame] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = (json["response"] as? [String: Any])?["docs"] as? [[String: Any]] else { return [] }
        return results.compactMap { item in
            guard let title = item["title"] as? String else { return nil }
            func url(_ key: String) -> URL? {
                guard let text = item[key] as? String, !text.isEmpty else { return nil }
                return URL(string: text.hasPrefix("//") ? "https:\(text)" : text)
            }
            // A box shot is upright like other covers; otherwise the square icon.
            let main = url("image_url")
            let boxShot = main.flatMap { $0.path.contains("packshots") ? $0 : nil }
            var info = GameMetadata()
            info.developer = item["developer"] as? String ?? ""
            info.publisher = item["publisher"] as? String ?? ""
            info.releaseYear = (item["dates_released_dts"] as? [String])?.min().map { String($0.prefix(4)) } ?? ""
            info.genre = (item["game_categories_txt"] as? [String] ?? []).map(\.capitalized).joined(separator: ", ")
            info.summary = item["excerpt"] as? String ?? ""
            return NintendoGame(title: title, cover: boxShot ?? url("image_url_sq_s") ?? main,
                                hero: url("image_url_h2x1_s"), metadata: info)
        }
    }

    func nintendoSearch(_ title: String) async throws -> [NintendoGame] {
        // Punctuation means something to the search engine.
        let words = title.map { $0.isLetter || $0.isNumber || $0 == "'" ? $0 : " " }
        var url = URL(string: "https://searching.nintendo-europe.com/en/select")!
        url.append(queryItems: [
            URLQueryItem(name: "q", value: String(words).split(separator: " ").joined(separator: " ")),
            URLQueryItem(name: "fq", value: "type:GAME AND system_type:nintendoswitch*"),
            URLQueryItem(name: "rows", value: "12"),
            URLQueryItem(name: "wt", value: "json"),
        ])
        return Self.nintendoGames(searchResponse: try await download(url))
    }

    /// Steam's public image server, for games whose art is not cached on this Mac.
    static func steamServerArtwork(appID: Int, kind: ArtworkKind) -> URL {
        let name = kind == .cover ? "library_600x900_2x.jpg" : "library_hero.jpg"
        return URL(string: "https://cdn.cloudflare.steamstatic.com/steam/apps/\(appID)/\(name)")!
    }
}
