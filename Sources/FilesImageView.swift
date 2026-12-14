import BerthCore
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

extension ReviewDocument {
    var isImage: Bool { UTType(filenameExtension: (path as NSString).pathExtension)?.conforms(to: .image) == true }
}

struct FilesImageView: View {
    let url: URL
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding(16)
                    .accessibilityLabel(url.lastPathComponent)
            } else {
                ContentUnavailableView("Can’t Show Image", systemImage: "photo", description: Text(url.lastPathComponent))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: url) {
            let maxPixelSize = NSScreen.screens.map { max($0.frame.width, $0.frame.height) * $0.backingScaleFactor }.max() ?? 4096
            image = await Task.detached { [url] in Self.downsampled(url, maxPixelSize: maxPixelSize) }.value
        }
    }

    private nonisolated static func downsampled(_ url: URL, maxPixelSize: CGFloat) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
              ] as CFDictionary)
        else {
            // swiftlint:disable:next blocking_io - vector images ImageIO can't rasterize (SVG), read inside the detached task
            return (try? Data(contentsOf: url)).flatMap(NSImage.init(data:))
        }

        return NSImage(cgImage: cgImage, size: .zero)
    }
}
