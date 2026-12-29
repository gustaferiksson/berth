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
            image = await Task.detached { [url] in
                guard MachinePath.isElsewhere(url.path) else { return downsampledImage(contentsOf: url, maxPixelSize: maxPixelSize) }

                let data = try? await ReviewGit.imageFile(url.lastPathComponent, in: url.deletingLastPathComponent().path)
                return data.flatMap { downsampledImage(data: $0, maxPixelSize: maxPixelSize) }
            }.value
            loadedURL = url
        }
    }
}

nonisolated func downsampledImage(contentsOf url: URL, maxPixelSize: CGFloat) -> NSImage? {
    let source = CGImageSourceCreateWithURL(url as CFURL, nil)
    return source.flatMap { downsampledImage($0, maxPixelSize: maxPixelSize) } ?? assertingOffMain { (try? Data(contentsOf: url)).flatMap(NSImage.init(data:)) }
}

private nonisolated func downsampledImage(data: Data, maxPixelSize: CGFloat) -> NSImage? {
    CGImageSourceCreateWithData(data as CFData, nil).flatMap { downsampledImage($0, maxPixelSize: maxPixelSize) } ?? NSImage(data: data)
}

private nonisolated func downsampledImage(_ source: CGImageSource, maxPixelSize: CGFloat) -> NSImage? {
    guard CGImageSourceGetCount(source) == 1,
          let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, [
              kCGImageSourceCreateThumbnailFromImageAlways: true,
              kCGImageSourceCreateThumbnailWithTransform: true,
              kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
          ] as CFDictionary)
    else { return nil }

    return NSImage(cgImage: cgImage, size: .zero)
}
