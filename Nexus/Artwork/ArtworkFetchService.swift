import Foundation

struct ArtworkOption: Identifiable, Hashable, Sendable {
    var url: URL
    var preview: URL
    var source: String
    var id: URL { url }
}

enum FetchError: LocalizedError {
    case badKey
    case server(Int)

    var errorDescription: String? {
        switch self {
        case .badKey: "SteamGridDB rejected the API key."
        case .server(let code): "The server answered with error \(code)."
        }
    }
}

struct ArtworkFetchService: Sendable {
    var steamRoot: URL = SteamService().root
    var apiKey: String?
    var load: @Sendable (URLRequest) async throws -> (Data, URLResponse) = { try await URLSession.shared.data(for: $0) }

    // MARK: - Steam's own cache

    func localSteamArtwork(appID: Int, kind: ArtworkKind) -> URL? {
        let cache = steamRoot.appending(path: "appcache/librarycache")
        let names = kind == .cover ? ["library_600x900.jpg", "library_capsule.jpg"] : ["library_hero.jpg"]
        // Older layout: one flat folder.
        for name in names {
            let flat = cache.appending(path: "\(appID)_\(name)")
            if FileManager.default.fileExists(atPath: flat.path) { return flat }
        }
        guard let items = FileManager.default.enumerator(at: cache.appending(path: "\(appID)"), includingPropertiesForKeys: nil) else { return nil }
        var found: [String: URL] = [:]
        for case let url as URL in items { found[url.lastPathComponent] = url }
        return names.compactMap { found[$0] }.first
    }

    // MARK: - SteamGridDB

    private struct Response<Value: Decodable>: Decodable { var data: Value }
    struct Match: Decodable, Hashable, Sendable {
        var id: Int
        var name: String
        var release_date: Double?

        var releaseYear: String {
            release_date.map { String(Calendar(identifier: .gregorian).component(.year, from: Date(timeIntervalSince1970: $0))) } ?? ""
        }
    }
    private struct Image: Decodable { var url: URL; var thumb: URL }

    private func get<Value: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> Value? {
        guard let apiKey, !apiKey.isEmpty else { return nil }
        var url = URL(string: "https://www.steamgriddb.com/api/v2/")!.appending(path: path)
        if !query.isEmpty { url.append(queryItems: query) }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await load(request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        if status == 401 || status == 403 { throw FetchError.badKey }
        if status == 404 { return nil }
        guard status == 200 else { throw FetchError.server(status) }
        return try JSONDecoder().decode(Response<Value>.self, from: data).data
    }

    func search(_ title: String) async throws -> [Match] {
        try await get("search/autocomplete/\(title.replacingOccurrences(of: "/", with: " "))") ?? []
    }

    func images(matchID: Int, kind: ArtworkKind) async throws -> [ArtworkOption] {
        let path = kind == .cover ? "grids/game/\(matchID)" : "heroes/game/\(matchID)"
        let query = kind == .cover ? [URLQueryItem(name: "dimensions", value: "600x900,660x930")] : []
        let images: [Image] = try await get(path, query: query) ?? []
        return images.prefix(12).map { ArtworkOption(url: $0.url, preview: $0.thumb, source: "SteamGridDB") }
    }

    func download(_ url: URL) async throws -> Data {
        if url.isFileURL { return try Data(contentsOf: url) }
        let (data, response) = try await load(URLRequest(url: url))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        guard status == 200 else { throw FetchError.server(status) }
        return data
    }

    // MARK: - Steam store details

    static func metadata(storeResponse data: Data, appID: Int) -> GameMetadata? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let app = json[String(appID)] as? [String: Any], app["success"] as? Bool == true,
              let info = app["data"] as? [String: Any] else { return nil }
        var result = GameMetadata()
        result.developer = (info["developers"] as? [String] ?? []).joined(separator: ", ")
        result.publisher = (info["publishers"] as? [String] ?? []).joined(separator: ", ")
        result.genre = (info["genres"] as? [[String: Any]] ?? []).compactMap { $0["description"] as? String }.joined(separator: ", ")
        let date = (info["release_date"] as? [String: Any])?["date"] as? String ?? ""
        result.releaseYear = date.firstMatch(of: /\d{4}/).map { String($0.0) } ?? ""
        result.summary = (info["short_description"] as? String ?? "")
            .replacing(/<[^>]+>/, with: "")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&amp;", with: "&")
        return result.isEmpty ? nil : result
    }

    func steamMetadata(appID: Int) async throws -> GameMetadata? {
        let url = URL(string: "https://store.steampowered.com/api/appdetails?l=english&appids=\(appID)")!
        return Self.metadata(storeResponse: try await download(url), appID: appID)
    }
}

extension GameLibraryManager {
    /// Fills in missing artwork and details. Anything already set is left alone.
    func fetchMissingDetails(_ service: ArtworkFetchService, online: Bool) async {
        for game in games where game.archivedAt == nil {
            let appID = game.activeProfiles.lazy.compactMap { profile -> Int? in
                if case .steam(let id, _) = profile.target { id } else { nil }
            }.first
            let needsCover = game.coverFile == nil && game.activeProfiles.allSatisfy { $0.coverFile == nil }
            let needsHero = game.heroFile == nil && game.activeProfiles.allSatisfy { $0.heroFile == nil }
            var match: ArtworkFetchService.Match?
            var nintendo: NintendoGame?
            if online && (needsCover || needsHero || game.metadata == nil) {
                let wanted = GameDiscovery.normalized(game.title)
                match = try? await service.search(game.title).first { GameDiscovery.normalized($0.name) == wanted }
                if game.activeProfiles.contains(where: { $0.platform == .nxnative || $0.platform == .ryujinx }) {
                    nintendo = try? await service.nintendoSearch(game.title).first { GameDiscovery.normalized($0.title) == wanted }
                }
            }

            for kind in [ArtworkKind.cover, .hero] where kind == .cover ? needsCover : needsHero {
                var sources = [appID.flatMap { service.localSteamArtwork(appID: $0, kind: kind) }]
                if online, let appID { sources.append(ArtworkFetchService.steamServerArtwork(appID: appID, kind: kind)) }
                if sources[0] == nil, let match { sources.append(try? await service.images(matchID: match.id, kind: kind).first?.url) }
                sources.append(kind == .cover ? nintendo?.cover : nintendo?.hero)

                var file: String?
                for source in sources.compactMap({ $0 }) where file == nil {
                    guard let data = try? await service.download(source) else { continue }
                    file = try? artwork.save(data, kind: kind)
                }
                guard let file else { continue }
                updateGame(game.id) { current in
                    if kind == .cover, current.coverFile == nil { current.coverFile = file }
                    if kind == .hero, current.heroFile == nil { current.heroFile = file }
                }
            }

            guard online, game.metadata == nil else { continue }
            var found = nintendo.map(\.metadata).flatMap { $0.isEmpty ? nil : $0 }
            if let appID { found = try? await service.steamMetadata(appID: appID) }
            if found == nil, let year = match?.releaseYear, !year.isEmpty { found = GameMetadata(releaseYear: year) }
            if let found { updateGame(game.id) { if $0.metadata == nil { $0.metadata = found } } }
        }
    }
}
