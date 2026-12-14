import SwiftUI

/// Search for cover and hero art and pick one of each. The choice applies to the whole game.
struct ArtworkPickerView: View {
    let entry: LibraryEntry

    @Environment(AppModel.self) private var model
    @Environment(GameLibraryManager.self) private var library
    @Environment(FocusCoordinator.self) private var focus

    @State private var query = ""
    @State private var matches: [ArtworkFetchService.Match] = []
    @State private var covers: [ArtworkOption] = []
    @State private var heroes: [ArtworkOption] = []
    /// What was found without SteamGridDB, kept while switching between its matches.
    @State private var nintendoCovers: [ArtworkOption] = []
    @State private var nintendoHeroes: [ArtworkOption] = []
    @State private var message = ""
    @State private var busy = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                FocusButton("Back", id: "back", symbol: "chevron.left", isDefault: true) { model.show(.detail(entry.id)) }
                Text("Artwork for \(entry.game.title)").font(.title2.weight(.bold)).padding(.leading, 12)
                Spacer()
            }
            .padding(.horizontal, 36)
            .padding(.top, 36)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        Panel(title: "Search") {
                            HStack {
                                TextField("Game title", text: $query)
                                    .textFieldStyle(.roundedBorder)
                                    .onSubmit { Task { await search() } }
                                FocusButton("Search", id: "search", symbol: "magnifyingglass") { Task { await search() } }
                                FocusButton("Choose File…", id: "cover-file") { chooseFile(.cover) }
                                FocusButton("Hero File…", id: "hero-file") { chooseFile(.hero) }
                            }
                            if busy { ProgressView() }
                            if !message.isEmpty { Text(message).foregroundStyle(.secondary) }
                            if matches.count > 1 {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack {
                                        ForEach(matches.prefix(8), id: \.id) { match in
                                            FocusButton("\(match.name) \(match.releaseYear)", id: "match-\(match.id)") {
                                                Task { await show(match) }
                                            }
                                        }
                                    }
                                    .padding(4)
                                }
                            }
                        }
                        gallery("Covers", covers, .cover, width: 150, height: 200)
                        gallery("Hero backgrounds", heroes, .hero, width: 320, height: 104)
                    }
                    .padding(36)
                }
                .onChange(of: focus.focusedID) { _, id in
                    if focus.showsRing, let id { withAnimation { proxy.scrollTo(id) } }
                }
            }
        }
        .task {
            query = entry.game.title
            await search()
        }
        .onAppear { model.syncFocus() }
    }

    @ViewBuilder
    private func gallery(_ title: String, _ options: [ArtworkOption], _ kind: ArtworkKind, width: CGFloat, height: CGFloat) -> some View {
        if !options.isEmpty {
            Panel(title: title) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: width, maximum: width), spacing: 14)], alignment: .leading, spacing: 14) {
                    ForEach(options) { option in
                        let choose = { _ = Task { await use(option, kind) } }
                        Button(action: choose) {
                            VStack(spacing: 4) {
                                preview(option.preview)
                                    .frame(width: width, height: height)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                Text(option.source).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                        .controllerFocus("art-\(option.url.absoluteString)", radius: 10, confirm: choose)
                        .accessibilityLabel("Use this \(kind == .cover ? "cover" : "hero image")")
                    }
                }
            }
        }
    }

    @ViewBuilder private func preview(_ url: URL) -> some View {
        if url.isFileURL, let image = ArtworkStore.thumbnail(at: url, maxPixel: 400) {
            Image(decorative: image, scale: 1).resizable().scaledToFill()
        } else {
            AsyncImage(url: url) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Color.white.opacity(0.08)
            }
        }
    }

    private var steamAppID: Int? {
        entry.game.activeProfiles.lazy.compactMap { profile -> Int? in
            if case .steam(let id, _) = profile.target { id } else { nil }
        }.first
    }

    private func local(_ kind: ArtworkKind) -> [ArtworkOption] {
        guard let id = steamAppID, let url = model.artworkService.localSteamArtwork(appID: id, kind: kind) else { return [] }
        return [ArtworkOption(url: url, preview: url, source: "Steam on this Mac")]
    }

    private func search() async {
        matches = []
        covers = local(.cover)
        heroes = local(.hero)
        message = ""
        let service = model.artworkService
        busy = true
        defer { busy = false }
        do {
            if isSwitchGame {
                let results = try await service.nintendoSearch(query).prefix(6)
                covers += results.compactMap { game in game.cover.map { ArtworkOption(url: $0, preview: $0, source: game.title) } }
                heroes += results.compactMap { game in game.hero.map { ArtworkOption(url: $0, preview: $0, source: game.title) } }
            }
            nintendoCovers = covers
            nintendoHeroes = heroes
            if service.apiKey != nil {
                matches = try await service.search(query)
                if let first = matches.first { await show(first) }
            }
            if covers.isEmpty && heroes.isEmpty {
                message = service.apiKey == nil && !isSwitchGame
                    ? "Add a SteamGridDB API key in Settings to search online, or choose a file."
                    : "No artwork matched."
            }
        } catch {
            message = error.localizedDescription
        }
    }

    private var isSwitchGame: Bool {
        entry.game.activeProfiles.contains { $0.platform == .nxnative || $0.platform == .ryujinx }
    }

    private func show(_ match: ArtworkFetchService.Match) async {
        let service = model.artworkService
        busy = true
        defer { busy = false }
        do {
            covers = nintendoCovers + (try await service.images(matchID: match.id, kind: .cover))
            heroes = nintendoHeroes + (try await service.images(matchID: match.id, kind: .hero))
        } catch {
            message = error.localizedDescription
        }
    }

    private func use(_ option: ArtworkOption, _ kind: ArtworkKind) async {
        do {
            apply(try await model.artworkService.download(option.url), kind)
        } catch {
            message = error.localizedDescription
        }
    }

    private func chooseFile(_ kind: ArtworkKind) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) else { return }
        apply(data, kind)
    }

    private func apply(_ data: Data, _ kind: ArtworkKind) {
        do {
            let file = try library.artwork.save(data, kind: kind)
            library.updateGame(entry.game.id) { game in
                for index in game.profiles.indices {
                    if kind == .cover { game.profiles[index].coverFile = nil } else { game.profiles[index].heroFile = nil }
                }
                if kind == .cover { game.coverFile = file } else { game.heroFile = file }
            }
            message = kind == .cover ? "Cover replaced." : "Hero background replaced."
        } catch {
            message = error.localizedDescription
        }
    }
}
