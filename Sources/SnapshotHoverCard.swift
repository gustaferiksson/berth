#if DEBUG
import AppKit
import BerthCore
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
            let card = SessionHoverCard(session: session, pullRequests: pullRequests, context: isOpen ? session.context : nil, watch: store.pullRequestWatch(for: session.id), excerpt: HoverExcerpt(prompt: "Reconcile the **ledger entries** against the `settlement` exports and flag every mismatch over one cent.", reply: "## Result\nFound **14 mismatches** across 3 exports:\n- rounding half-cents differently\n- *stale* rows"), projectStatuses: store.projects.statusLabels(for: sessionPullRequests))
                .environment(\.ghosttyTheme, store.theme)
                .environment(\.colorScheme, store.theme.isDark ? .dark : .light)
                .background(store.theme.background ?? .black, in: .rect(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(store.theme.foreground.opacity(0.15)))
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
            let renderer = ImageRenderer(content: card.padding(8))
            renderer.scale = 2
            if let image = renderer.cgImage { try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(output.path).hover-\(session.id).png")) }
        }
    }
}
#endif
