import BerthCore
import SwiftUI

enum FinishedMembers: String, CaseIterable {
    case count, show, dim, hide

    static let key = "sidebarFinishedMembers"

    var title: LocalizedStringKey {
        switch self {
        case .count: "Collapse into a count"
        case .show: "Show"
        case .dim: "Show dimmed"
        case .hide: "Hide"
        }
    }
}

struct TaskMemberLine: View {
    let session: SessionSummary
    let repository: String
    let live: LiveSession?
    let isOpen: Bool
    let isUnread: Bool
    let hasBackgroundShell: Bool
    let pullRequest: PullRequest?
    let isDimmed: Bool
    @Binding var showsLockedNotice: Bool
    @Environment(Store.self) private var store

    static let height = 22.0

    var body: some View {
        HStack(spacing: 6) {
            StatusSlot(state: store.rowState(of: live), isUnread: isUnread, isOpen: isOpen, hasBackgroundShell: hasBackgroundShell)
            Text(verbatim: repository)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: 62, alignment: .leading)
            Text(session.title)
                .font(.callout.weight(isUnread ? .semibold : .regular))
                .foregroundStyle(Color.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let pullRequest {
                PullRequestTag(pullRequest: pullRequest)
                    .fixedSize()
                    .modifier(ItemPreviewTrigger(reference: ItemReference(url: pullRequest.url), placement: .sidebar, store: store))
            }
        }
        .opacity(isDimmed ? 0.5 : 1)
        .frame(height: Self.height)
        .popover(isPresented: $showsLockedNotice, arrowEdge: .trailing) {
            Text("“\(session.title)” is running in another terminal. Quit it there to open it here, so the transcript isn’t written by two processes.")
                .font(.callout)
                .frame(width: 280)
                .fixedSize(horizontal: false, vertical: true)
                .padding(16)
        }
    }
}

struct TaskFinishedRow: View {
    let count: Int
    let isExpanded: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            Text(isExpanded ? "Hide finished or idle" : "+\(count) finished or idle")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: TaskMemberLine.height)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.leading, SidebarRowLayout.horizontalInset + StatusSlot.width + 6 + 10)
        .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
        .listRowSeparator(.hidden)
    }
}
