import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct Attachment: Identifiable, Equatable {
    let id = UUID().uuidString
    let name: String
    let thumbnail: Data?
    var number: Int?

    nonisolated static func prepared(_ data: Data, name: String, isImage: Bool) -> (attachment: Self, data: Data)? {
        guard isImage else {
            guard data.count <= RemoteUpload.maxBytes else { return nil }

            return (Self(name: name, thumbnail: nil), data)
        }
        guard let image = UIImage(data: data), image.size.width > 0, image.size.height > 0 else { return nil }

        let fit = { (side: CGFloat) in
            let scale = min(1, side / max(image.size.width, image.size.height))
            return CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        }
        guard let jpeg = image.preparingThumbnail(of: fit(2048))?.jpegData(compressionQuality: 0.8), jpeg.count <= RemoteUpload.maxBytes else { return nil }

        let base = URL(filePath: name).deletingPathExtension().lastPathComponent
        return (Self(name: "\(base.isEmpty ? "Photo" : base).jpg", thumbnail: image.preparingThumbnail(of: fit(240))?.jpegData(compressionQuality: 0.7)), jpeg)
    }
}

struct AttachmentTile: View {
    let attachment: Attachment
    let state: RemoteClient.UploadState?
    let open: () -> Void
    let remove: () -> Void

    var body: some View {
        let status = switch state {
        case .done: ""
        case let .failed(message): message
        case .uploading, nil: String(localized: "Uploading")
        }
        let isUploading = state == nil || state == .uploading

        Group {
            if let image = attachment.thumbnail.flatMap(UIImage.init(data:)) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "photo.fill")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.fill.quaternary)
            }
        }
        .frame(width: 60, height: 60)
        .clipShape(.rect(cornerRadius: ComposerLayout.tileRadius))
        .overlay(alignment: .bottomLeading) {
            if let number = attachment.number {
                PromptImageTag(number: number)
                    .padding(4)
            }
        }
        .opacity(isUploading ? 0.45 : 1)
        .overlay {
            if isUploading {
                ProgressView()
            } else if case .failed = state {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.red)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(attachment.name)
        .accessibilityValue(status)
        .overlay {
            Button(action: open) { Color.clear.contentShape(.rect) }
                .buttonStyle(.plain)
                .accessibilityLabel("Open \(attachment.name)")
        }
        .overlay(alignment: .topTrailing) {
            Button(action: remove) {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.primary)
                    .frame(width: 22, height: 22)
                    .background(Color(.systemBackground).opacity(0.7), in: .circle)
                    .overlay(Circle().strokeBorder(.primary.opacity(0.6), lineWidth: 1))
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .environment(\.colorScheme, .dark)
            .accessibilityLabel("Remove \(attachment.name)")
            .offset(x: 16, y: -16)
        }
    }
}

struct AttachmentChip: View {
    let attachment: Attachment
    let state: RemoteClient.UploadState?
    let remove: () -> Void

    var body: some View {
        let status = switch state {
        case .done: ""
        case let .failed(message): message
        case .uploading, nil: String(localized: "Uploading")
        }

        HStack(spacing: 6) {
            switch state {
            case .done:
                Image(systemName: "doc.fill")
                    .foregroundStyle(.secondary)

            case .failed:
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundStyle(.red)

            case .uploading, nil:
                ProgressView()
                    .controlSize(.mini)
            }
            Text(attachment.name)
                .lineLimit(1)
                .truncationMode(.middle)
            Button(action: remove) {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .padding(-6)
            .accessibilityLabel("Remove \(attachment.name)")
        }
        .font(.caption)
        .padding(.leading, 10)
        .background(.fill.quaternary, in: .capsule)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(attachment.name)
        .accessibilityValue(status)
    }
}
