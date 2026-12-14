import SwiftUI

/// Shows a library image, decoded off the main thread, or a placeholder.
struct ArtworkView: View {
    let file: String?
    let kind: ArtworkKind
    let entry: LibraryEntry
    var showsPlaceholderIcon = true

    @Environment(GameLibraryManager.self) private var library
    @State private var image: CGImage?

    var body: some View {
        Color.clear
            .overlay {
                if let image {
                    // Square Switch art on an upright card is shown whole, not cut at the sides.
                    if kind == .cover && image.width * 10 > image.height * 9 {
                        ZStack {
                            Image(decorative: image, scale: 1).resizable().scaledToFill().blur(radius: 24, opaque: true)
                            Color.black.opacity(0.25)
                            Image(decorative: image, scale: 1).resizable().scaledToFit()
                        }
                    } else {
                        Image(decorative: image, scale: 1)
                            .resizable()
                            .scaledToFill()
                    }
                } else {
                    placeholder
                }
            }
            .clipped()
            .task(id: file) {
                guard let file else {
                    image = nil
                    return
                }
                let url = library.artwork.url(for: file, kind: kind)
                let maxPixel = kind == .cover ? 900 : 2400
                image = await Task.detached { ArtworkStore.thumbnail(at: url, maxPixel: maxPixel) }.value
            }
    }

    private var placeholder: some View {
        ZStack {
            Theme.gradient(for: entry.game.id)
            if showsPlaceholderIcon {
                VStack(spacing: 14) {
                    if let icon = appIcon {
                        Image(nsImage: icon)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: 96, maxHeight: 96)
                    } else {
                        Image(systemName: "gamecontroller.fill")
                            .font(.system(size: 44))
                            .foregroundStyle(.white.opacity(0.7))
                    }
                    Text(entry.profile.name)
                        .font(.headline)
                        .foregroundStyle(.white.opacity(0.85))
                        .multilineTextAlignment(.center)
                }
                .padding()
            }
        }
    }

    private var appIcon: NSImage? {
        guard case .appBundle(let path) = entry.profile.target, FileManager.default.fileExists(atPath: path) else { return nil }
        return NSWorkspace.shared.icon(forFile: path)
    }
}

/// Full-bleed hero art behind every screen, cross-fading as the selection changes.
struct BackdropView: View {
    let entry: LibraryEntry?
    var blur: CGFloat

    var body: some View {
        ZStack {
            Color(red: 0.04, green: 0.05, blue: 0.08)
            if let entry {
                ArtworkView(file: entry.heroFile ?? entry.coverFile, kind: entry.heroFile != nil ? .hero : .cover,
                            entry: entry, showsPlaceholderIcon: false)
                    .blur(radius: entry.heroFile == nil ? max(blur, 40) : blur, opaque: true)
                    .id(entry.id)
                    .transition(.opacity)
            }
            LinearGradient(colors: [.black.opacity(0.55), .black.opacity(0.2), .black.opacity(0.85)],
                           startPoint: .top, endPoint: .bottom)
            LinearGradient(colors: [.black.opacity(0.65), .clear], startPoint: .leading, endPoint: .trailing)
        }
        .animation(.easeInOut(duration: 0.55), value: entry?.id)
        .ignoresSafeArea()
    }
}
