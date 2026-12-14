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
    @State private var loadedURL: URL?

    var body: some View {
        Group {
            if let image, loadedURL == url {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding(16)
                    .accessibilityLabel(url.lastPathComponent)
            } else if loadedURL != url {
                Color.clear
            } else {
                ContentUnavailableView("Can’t Show Image", systemImage: "photo", description: Text(url.lastPathComponent))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: url) {
            let maxPixelSize = NSScreen.screens.map { max($0.frame.width, $0.frame.height) * $0.backingScaleFactor }.max() ?? 4096
            image = await Task.detached { [url] in Self.downsampled(url, maxPixelSize: maxPixelSize) }.value
            loadedURL = url
        }
    }

    private nonisolated static func downsampled(_ url: URL, maxPixelSize: CGFloat) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) == 1,
              let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
              ] as CFDictionary)
        else {
            // swiftlint:disable:next blocking_io - icons, animations and SVGs keep NSImage's decoding, read inside the detached task
            return (try? Data(contentsOf: url)).flatMap(NSImage.init(data:))
        }

        return NSImage(cgImage: cgImage, size: .zero)
    }
}
