import BerthCore
import BerthUI
import SwiftUI

extension ItemPreview {
    var issueState: IssueState? {
        switch state {
        case .open: .open
        case .closed, .completed: .completed
        case .notPlanned: .notPlanned
        case .draft, .merged: nil
        }
    }
}

struct ReviewCompactIssueCard: View {
    let issue: IssueRef
    let known: ClosingIssue?
    @State private var preview: ItemPreview?
    @State private var isHovering = false
    @Environment(Store.self) private var store
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        let state = preview?.issueState ?? known?.state ?? store.state(of: issue)
        let color = state.color(in: theme)
        let title = known?.title.isEmpty == false ? known?.title : preview?.title
        Button {
            store.reveal(.issue(issue))
        } label: {
            HStack(spacing: 8) {
                Label { Text(state.title) } icon: { OcticonImage(Octicon(state)) }
                    .labelStyle(CompactLabel())
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(color)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(color.opacity(isHovering ? 0.28 : 0.16), in: PillKind.issue.shape)
                Text(verbatim: "#\(issue.number)")
                    .font(.caption.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(Color.secondary)
                Text(title ?? issue.repository)
                    .font(.callout)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                Color.clear.frame(width: 22, height: 1)
            }
            .padding(.horizontal, ReviewInset.content - ReviewInset.fill)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .pointerStyle(.link)
        .help("Show issue \(issue.repository)#\(String(issue.number))")
        .overlay(alignment: .trailing) {
            EllipsisMenu(label: "Issue Actions") { RevealMenu(.issue(issue)) }
                .padding(.trailing, ReviewInset.content - ReviewInset.fill)
        }
        .modifier(ReviewIssueCardChrome())
        .contextMenu { RevealMenu(.issue(issue)) }
        .task(id: issue) {
            preview = nil
            guard let url = issue.url, let reference = ItemReference(url: url) else { return }

            let loaded = await ItemPreviewCache.shared.preview(for: reference)
            if !Task.isCancelled { preview = loaded }
        }
    }
}
