import BerthCore
import SwiftUI

struct ReviewIssueDetails: View {
    let issue: IssueRef
    @State private var preview: ItemPreview?
    @State private var isLoading = true
    @Environment(Store.self) private var store

    var body: some View {
        ScrollView {
            Group {
                if let preview {
                    ItemPreviewView(preview: preview, actions: store.previewActions(for: preview, dismiss: {}))
                } else if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("Loading Issue Details")
                        .padding(18)
                } else {
                    Text("Issue details are unavailable.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(18)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: issue) {
            guard let url = issue.url, let reference = ItemReference(url: url) else {
                isLoading = false
                return
            }

            let loaded = await ItemPreviewCache.shared.preview(for: reference)
            guard !Task.isCancelled else { return }

            preview = loaded
            isLoading = false
        }
    }
}
