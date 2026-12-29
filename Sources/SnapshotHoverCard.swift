#if DEBUG
import AppKit
import BerthCore
import BerthUI
import SwiftUI

extension Snapshot {
    static func captureSessionHovers(to output: URL, store: Store) {
        let hoverPullRequestCount = UserDefaults.standard.integer(forKey: "snapshotHoverPullRequests")
        let hoverPullRequests = (0..<max(0, hoverPullRequestCount)).map { index in
            let number = 100 + index
            let repository = "acme/billing"
            let branch = "feature/step-\(index)"
            let pullRequest = PullRequest(
                number: number, url: URL(string: "https://github.com/\(repository)/pull/\(number)")!,
                title: "Round ledger totals step \(index)", state: index < 2 ? .open : .merged,
                headRefName: branch, checks: .passed
            )
            return SessionPullRequest(repository: repository, pullRequest: pullRequest, head: branch)
        }
        for session in store.sessionsByID.values.filter({ forcedHover.contains($0.title) }) {
            let isOpen = store.tab(forSession: session.id) != nil || store.liveBySession[session.id] != nil
            let sessionPullRequests = store.pullRequests(of: session)
            let pullRequests = hoverPullRequests.isEmpty ? sessionPullRequests : hoverPullRequests
            let card = framed(SessionHoverCard(session: session, pullRequests: pullRequests, context: isOpen ? session.context : nil, watch: store.pullRequestWatch(for: session.id), excerpt: SessionExcerpt([RemoteEntry(id: "prompt", kind: .prompt, text: "Reconcile the **ledger entries** against the `settlement` exports and flag every mismatch over one cent."), RemoteEntry(id: "reply", kind: .reply, text: "## Result\nFound **14 mismatches** across 3 exports:\n- rounding half-cents differently\n- *stale* rows")]), projectStatuses: store.projects.statusLabels(for: sessionPullRequests)), store: store)
            // swiftlint:disable:next hosting_without_sizing_options - throwaway view measured for fittingSize, never shown
            let size = NSHostingView(rootView: card).fittingSize
            print("hover card height \(size.height) pt, pull requests \(pullRequests.count)")
            let screen = NSRect(x: 0, y: 0, width: 1800, height: 1100)
            for position in [SidebarPosition.left, .right] {
                let column = NSRect(x: position == .left ? 0 : 1500, y: 0, width: 300, height: 1000)
                let row = NSRect(x: column.minX + 8, y: 700, width: 292, height: 28)
                let edge = position == .left ? column.maxX : column.minX
                let frame = HoverCardPanel.frame(size: size, row: row, column: column, position: position, screen: screen)
                print("hover frame \(position.rawValue) sidebar: row \(row) column edge \(edge) panel \(frame)")
            }
            writeHoverImage(card, to: "\(output.path).hover-\(session.id).png")
        }
        for task in store.sessionTasks.filter({ forcedHover.contains($0.title) }) {
            let members = store.hoverMembers(of: task)
            let card = framed(TaskHoverCard(task: task, members: members, issueState: task.issue.flatMap { store.state(of: $0) }), store: store)
            // swiftlint:disable:next hosting_without_sizing_options - throwaway view measured for fittingSize, never shown
            let size = NSHostingView(rootView: card).fittingSize
            print("task hover card height \(size.height) pt, members \(members.count): \(members.map(\.session.title))")
            writeHoverImage(card, to: "\(output.path).hover-task-\(task.id).png")
        }
    }

    private static func framed(_ card: some View, store: Store) -> some View {
        card
            .environment(\.ghosttyTheme, store.theme)
            .environment(\.colorScheme, store.theme.isDark ? .dark : .light)
            .background(store.theme.background ?? .black, in: .rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(store.theme.foreground.opacity(0.15)))
    }

    private static func writeHoverImage(_ card: some View, to path: String) {
        let renderer = ImageRenderer(content: card.padding(8))
        renderer.scale = 2
        if let image = renderer.cgImage { try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path)) }
    }
}
#endif
