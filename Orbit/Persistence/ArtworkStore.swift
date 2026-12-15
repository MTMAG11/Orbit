import AppKit
import ImageIO
import UniformTypeIdentifiers

enum ArtworkKind: String, Sendable {
    case cover = "Covers"
    case hero = "Heroes"
}

enum ArtworkError: LocalizedError {
    case notAnImage

    var errorDescription: String? { "That file is not an image Orbit can read." }
}

/// Keeps local copies of artwork. Replaced files stay on disk so that backups still resolve.
struct ArtworkStore: Sendable {
    let root: URL

    func url(for file: String, kind: ArtworkKind) -> URL {
        root.appending(path: "Artwork/\(kind.rawValue)/\(file)")
    }

    /// Copies image data into the library and returns the new file name.
    func save(_ data: Data, kind: ArtworkKind) throws -> String {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              let type = CGImageSourceGetType(source)
        else { throw ArtworkError.notAnImage }

        let fileExtension = UTType(type as String)?.preferredFilenameExtension ?? "img"
        let name = "\(UUID().uuidString).\(fileExtension)"
        let destination = url(for: name, kind: kind)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: destination, options: .atomic)
        return name
    }

    /// Decodes a copy no larger than `maxPixel` on its long side.
    static func thumbnail(at url: URL, maxPixel: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
