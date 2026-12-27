import ImageIO
import SwiftUI

/// CGImage isn't marked Sendable; the loader only ever hands the image to the view that asked for it.
private struct LoadedImage: @unchecked Sendable {
    let image: CGImage
}

/// Downsampled image from a file on disk, reloaded when the file's modification date changes.
struct FileImage: View {
    let url: URL?
    var maxPixel: Int = 1800

    @State private var image: CGImage?

    private struct Key: Hashable { let path: String?; let mtime: Date? }
    private var key: Key {
        Key(path: url?.path, mtime: url.flatMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate })
    }

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit)
            } else {
                Rectangle().fill(Color.primary.opacity(0.06))
            }
        }
        .task(id: key) {
            guard let url else { image = nil; return }
            let max = maxPixel
            let loaded = await Task.detached(priority: .utility) { () -> LoadedImage? in
                guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
                let opts: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: max,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true,
                ]
                return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary).map { LoadedImage(image: $0) }
            }.value
            image = loaded?.image
        }
    }
}

/// What a picture's file says of itself, without decoding it.
enum ImageInfo {
    nonisolated static func pixelSize(_ url: URL) -> CGSize? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return CGSize(width: w, height: h)
    }
}
