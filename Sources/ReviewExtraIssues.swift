import BerthCore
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

struct ReviewIssueMore: View {
    let count: Int
    @Binding var isExpanded: Bool
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        Button { isExpanded.toggle() } label: {
            HStack(spacing: 3) {
                Text(verbatim: "+\(count)").monospacedDigit()
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .accessibilityHidden(true)
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(Color.secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(theme.foreground.opacity(isExpanded ? 0.12 : 0.07), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .help(isExpanded ? "Hide the other issues" : "Show the other issues")
        .accessibilityLabel(isExpanded ? "Hide \(count) other issues" : "Show \(count) other issues")
    }
}

struct ReviewExtraIssueList: View {
    static let limit = 8

    let issues: [ClosingIssue]

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(issues.prefix(Self.limit), id: \.ref) { issue in
                ReviewExtraIssueRow(issue: issue)
            }
            if issues.count > Self.limit {
                Text("\(issues.count - Self.limit) more")
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
                    .padding(.leading, 22)
            }
        }
    }
}

private struct ReviewExtraIssueRow: View {
    let issue: ClosingIssue
    @State private var preview: ItemPreview?
    @State private var isHovering = false
    @Environment(Store.self) private var store
    @Environment(\.ghosttyTheme) private var theme
    @Environment(\.openURL) private var openURL

    var body: some View {
        let state = preview?.issueState ?? issue.state ?? store.state(of: issue.ref)
        let title = issue.title.isEmpty ? preview?.title : issue.title
        Button {
            if let url = issue.ref.url { openURL(url) }
        } label: {
            HStack(alignment: .top, spacing: 8) {
                OcticonImage(Octicon(state))
                    .foregroundStyle(state.color(in: theme))
                    .frame(width: 14)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title ?? "Issue #\(issue.ref.number)")
                        .font(.callout)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(verbatim: "#\(issue.ref.number) \(issue.ref.repository) \(state.title)")
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.foreground.opacity(isHovering ? 0.07 : 0), in: .rect(cornerRadius: 6))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help("Open issue \(issue.ref.repository)#\(String(issue.ref.number))")
        .contextMenu {
            if let url = issue.ref.url {
                Button("Open on GitHub") { openURL(url) }
                Button("Copy Link") { copyToPasteboard(url.absoluteString) }
            }
        }
        .task(id: issue.ref) {
            preview = nil
            guard let url = issue.ref.url, let reference = ItemReference(url: url) else { return }

            let loaded = await ItemPreviewCache.shared.preview(for: reference)
            if !Task.isCancelled { preview = loaded }
        }
    }
}
