import BerthCore
import BerthUI
import SwiftUI

extension ReviewDocument {
    var isSVG: Bool { (path as NSString).pathExtension.lowercased() == "svg" }
    var hasVisualDiff: Bool { compare != nil && pullRequestTab != .details && (isImage || (path as NSString).pathExtension.lowercased() == "pdf") }
}

extension ReviewModel {
    func imageSides(for document: ReviewDocument) async throws -> ReviewImageSides {
        guard let file = listedFile(for: document), let compare = document.compare else { throw ReviewGitError.notARepository }

        if document.pullRequestLink != nil {
            guard let root = document.root, case let .range(base, head) = compare else { throw ReviewGitError.notARepository }

            return try await ReviewGit.imageSides(of: file, base: base, head: head, in: root)
        }
        guard let changes else { throw ReviewGitError.notARepository }

        return try await ReviewGit.imageSides(of: file, compare: compare, in: changes)
    }
}

private struct ReviewImageSide: Identifiable {
    let id: String
    let image: NSImage?
    let bytes: Int
    let pixels: CGSize

    init(id: String, data: Data) {
        let image = NSImage(data: data)
        let pixelSizes = (image?.representations ?? []).map { CGSize(width: $0.pixelsWide, height: $0.pixelsHigh) }.filter { $0.width > 0 }
        self.id = id
        self.image = image
        bytes = data.count
        pixels = pixelSizes.max { $0.width * $0.height < $1.width * $1.height } ?? image?.size ?? .zero
    }

    var detail: String {
        "\(Int(pixels.width)) × \(Int(pixels.height)) px · \(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))"
    }
}

struct ReviewImageDiff: View {
    let path: String
    let style: ReviewStyle
    let reloadToken: Date?
    let load: () async throws -> ReviewImageSides
    @State private var sides: [ReviewImageSide]?
    @State private var failure: String?

    var body: some View {
        Group {
            if let sides {
                HStack(spacing: 1) {
                    ForEach(sides) { side in
                        ReviewImagePane(side: side, style: style)
                    }
                }
            } else if let failure {
                ContentUnavailableView("Can’t Show Image", systemImage: "photo", description: Text(failure))
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: style.background))
        .task(id: [path, reloadToken?.description ?? ""]) {
            do {
                let loaded = try await load()
                guard !Task.isCancelled else { return }

                let both = loaded.original != nil && loaded.modified != nil
                sides = [loaded.original.map { ReviewImageSide(id: both ? "Old" : "Deleted", data: $0) }, loaded.modified.map { ReviewImageSide(id: both ? "New" : "Added", data: $0) }].compactMap(\.self)
                failure = nil
            } catch {
                failure = ReviewModel.describe(error)
            }
        }
    }
}

private struct ReviewImagePane: View {
    let side: ReviewImageSide
    let style: ReviewStyle

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(side.id)
                    .fontWeight(.semibold)
                Text(side.detail)
                    .foregroundStyle(Color(nsColor: style.secondary))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .font(.caption)
            .padding(.horizontal, 12)
            .frame(height: 28)
            ZStack {
                ReviewCheckerboard(style: style)
                if let image = side.image {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(max(side.pixels.width, side.pixels.height) <= 256 ? .none : .high)
                        .scaledToFit()
                        .padding(16)
                        .accessibilityLabel("\(side.id) image")
                } else {
                    Text("Can’t read this image")
                        .foregroundStyle(Color(nsColor: style.secondary))
                }
            }
            .clipped()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct ReviewCheckerboard: View {
    let style: ReviewStyle
    private static let cell = 10.0

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(nsColor: style.background)))
            let tint = Color(nsColor: style.foreground).opacity(0.08)
            for row in 0..<Int(size.height / Self.cell) + 1 {
                for column in 0..<Int(size.width / Self.cell) + 1 where (row + column).isMultiple(of: 2) {
                    context.fill(Path(CGRect(x: Double(column) * Self.cell, y: Double(row) * Self.cell, width: Self.cell, height: Self.cell)), with: .color(tint))
                }
            }
        }
        .accessibilityHidden(true)
    }
}
