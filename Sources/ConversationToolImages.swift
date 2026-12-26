import AppKit
import BerthCore
import BerthUI
import SwiftUI

struct ConversationToolImages: View {
    let refs: [RemoteImageRef]

    @Environment(\.toolImageLoader) private var load

    var body: some View {
        if let load, !refs.isEmpty {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 8) {
                    ForEach(refs.enumerated(), id: \.element.id) { index, ref in
                        ConversationToolImage(id: ref.id, load: load)
                            .accessibilityLabel(refs.count == 1 ? "Image" : "Image \(String(index + 1)) of \(refs.count)")
                    }
                }
            }
            .frame(height: 120)
        }
    }
}

private struct ConversationToolImage: View {
    let id: String
    let load: ToolImageLoader

    @State private var image: NSImage?
    @State private var hasFailed = false

    private static let cache = NSCache<NSString, NSImage>()

    var body: some View {
        Button {
            Task {
                guard let data = await load(id, .full) else { return }

                ConversationImagePreview.shared.showOriginal(data)
            }
        } label: {
            ZStack {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: hasFailed ? "photo.badge.exclamationmark" : "photo")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityHidden(true)
            .frame(width: 160, height: 120)
            .background(.quaternary)
            .clipShape(.rect(cornerRadius: 8, style: .continuous))
            .contentShape(.rect(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .accessibilityHint("Opens a preview")
        .contextMenu {
            Button("Copy Image") {
                Task {
                    guard let data = await load(id, .full), let image = NSImage(data: data) else { return }

                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.writeObjects([image])
                }
            }
            Button("Save Image…") {
                Task {
                    guard let data = await load(id, .full) else { return }

                    ConversationImagePreview.save(data)
                }
            }
        }
        .task {
            if let cached = Self.cache.object(forKey: id as NSString) { return image = cached }
            guard let loaded = await load(id, .thumbnail).flatMap(NSImage.init(data:)) else { return hasFailed = !Task.isCancelled }

            Self.cache.setObject(loaded, forKey: id as NSString)
            image = loaded
        }
    }
}
