import BerthCore
import BerthUI
import SwiftUI

@MainActor
final class HoverCardPanel {
    static let shared = HoverCardPanel()

    private let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    private var monitor: Any?
    private var owner: String?
    private var pendingHide: Task<Void, Never>?

    var isShowing: Bool { panel.parent != nil }

    init() {
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
    }

    func keepsShowing(owner candidate: String) -> Bool {
        guard isShowing, owner == candidate else { return false }

        pendingHide?.cancel()
        return true
    }

    func show(_ card: some View, owner: String, colorScheme: ColorScheme, anchoredTo anchor: NSView, in window: NSWindow, position: SidebarPosition, besideColumn: NSView? = nil) {
        let row = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        let column = if let besideColumn {
            window.convertToScreen(besideColumn.convert(besideColumn.bounds, to: nil))
        } else if let document = anchor.enclosingScrollView?.documentView, !document.visibleRect.isEmpty {
            window.convertToScreen(document.convert(document.visibleRect, to: nil))
        } else {
            row
        }
        pendingHide?.cancel()
        self.owner = owner
        let host = NSHostingView(rootView: card.glassEffect(.regular, in: .rect(cornerRadius: 12)).environment(\.colorScheme, colorScheme))
        let size = host.fittingSize
        host.sizingOptions = []
        let content = NSView(frame: NSRect(origin: .zero, size: size))
        host.frame = content.bounds
        host.autoresizingMask = [.width, .height]
        content.addSubview(host)

        let frame = Self.frame(size: size, row: row, column: column, position: position, screen: window.screen?.visibleFrame ?? window.frame)
        panel.appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
        panel.contentView = content
        panel.setFrame(frame, display: true)
        if panel.parent == nil { window.addChildWindow(panel, ordered: .above) }
        monitor = monitor ?? NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            if event.window !== self?.panel { self?.hide() }
            return event
        }
    }

    static func frame(size: NSSize, row: NSRect, column: NSRect, position: SidebarPosition, screen: NSRect) -> NSRect {
        let gap = 4.0
        let x = position == .left ? column.maxX + gap : column.minX - gap - size.width
        let y = row.maxY + SessionHoverCard.contentPadding - size.height
        let origin = NSPoint(
            x: min(max(x, screen.minX), max(screen.minX, screen.maxX - size.width)),
            y: min(max(y, screen.minY), max(screen.minY, screen.maxY - size.height))
        )
        return NSRect(origin: origin, size: size)
    }

    func hideSoon(owner leaving: String) {
        guard owner == leaving else { return }

        pendingHide = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }

            hide()
        }
    }

    func hide() {
        pendingHide?.cancel()
        owner = nil
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        monitor.map(NSEvent.removeMonitor)
        monitor = nil
    }
}

struct SessionHoverTrigger: ViewModifier {
    let session: SessionSummary
    let pullRequests: [SessionPullRequest]
    let context: SessionContext?
    let isNoticeShown: Bool
    let store: Store
    var position: SidebarPosition?
    @State private var anchor: NSView?
    @State private var pending: Task<Void, Never>?
    @State private var isDismissed = false
    @AppStorage("sidebarPosition") private var sidebarPosition = SidebarPosition.left
    @Environment(\.ghosttyTheme) private var theme

    func body(content: Content) -> some View {
        content
            .background(ViewAnchor { anchor = $0 })
            .onChange(of: isNoticeShown) { _, isShown in
                guard isShown else { return }

                isDismissed = true
                pending?.cancel()
                HoverCardPanel.shared.hide()
            }
            .onHover { isHovering in
                pending?.cancel()
                guard isHovering else {
                    isDismissed = false
                    HoverCardPanel.shared.hideSoon(owner: session.id)
                    return
                }
                guard !isDismissed, Snapshot.output == nil else { return }

                pending = Task {
                    if !HoverCardPanel.shared.isShowing { try? await Task.sleep(for: .milliseconds(600)) }
                    guard !Task.isCancelled, !HoverCardPanel.shared.keepsShowing(owner: session.id) else { return }

                    let excerpt = await HoverExcerpt.load(sessionID: session.id, agent: session.agent, index: store.sessionIndex(for: session.agent))
                    guard !Task.isCancelled, let anchor, let window = anchor.window, !ItemPreviewPanel.shared.claimsHover else { return }

                    HoverCardPanel.shared.show(
                        SessionHoverCard(session: session, pullRequests: pullRequests, context: context, watch: store.pullRequestWatch(for: session.id), excerpt: excerpt, projectStatuses: store.projects.statusLabels(for: pullRequests))
                            .environment(\.ghosttyTheme, theme),
                        owner: session.id,
                        colorScheme: theme.isDark ? .dark : .light,
                        anchoredTo: anchor,
                        in: window,
                        position: position ?? sidebarPosition,
                        besideColumn: position == nil ? nil : anchor
                    )
                }
            }
    }
}

struct ViewAnchor: NSViewRepresentable {
    let resolve: (NSView) -> Void

    func makeNSView(context _: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { resolve(view) }
        return view
    }

    func updateNSView(_: NSView, context _: Context) {}
}

struct HoverExcerpt: Sendable {
    let prompt: String
    let reply: String?

    static func load(sessionID: String, agent: Agent, index: any SessionIndex) async -> Self? {
        guard let url = index.url(ofSession: sessionID), let read = agent.harness.readTranscript else { return nil }

        return await Task.detached {
            let entries = read(url, nil, [])?.entries ?? []
            guard let prompt = entries.last(where: { $0.kind == .prompt }) else { return nil }

            let reply = entries.last { $0.kind == .reply }
            return Self(prompt: String(prompt.text.prefix(400)), reply: reply.map { String($0.text.prefix(400)) })
        }.value
    }
}

struct SessionHoverCard: View {
    static let contentPadding = 12.0
    static let visiblePullRequests = 5

    let session: SessionSummary
    let pullRequests: [SessionPullRequest]
    let context: SessionContext?
    let watch: PullRequestWatch?
    let excerpt: HoverExcerpt?
    var projectStatuses: [String: String] = [:]
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(session.title)
                    .font(.headline)
                    .lineLimit(2)
                branchRow
            }
            if !pullRequests.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(pullRequests.prefix(Self.visiblePullRequests), id: \.self) { pullRequestRow(for: $0) }
                    let hidden = pullRequests.count - Self.visiblePullRequests
                    if hidden > 0 {
                        Text("\(hidden) more")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if let watch {
                Label(watch.title, systemImage: "eye")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            folderRow
            if let excerpt { excerptRow(excerpt) }
            footer
        }
        .frame(width: 276, alignment: .leading)
        .padding(Self.contentPadding)
    }

    private var branchRow: some View {
        let project = URL(filePath: session.checkout).lastPathComponent
        return HStack(spacing: 6) {
            if session.agent.harness.isOptIn { HarnessGlyph(harness: session.agent.harness) }
            Text(verbatim: project)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(theme.merged.opacity(0.85))
            if let branch = session.branch {
                Text(verbatim: branch)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(theme.branch.opacity(0.85))
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
    }

    private func pullRequestRow(for item: SessionPullRequest) -> some View {
        let isLive = [.open, .draft].contains(item.state)
        let status = [isLive ? item.pullRequest.checks.map { "Checks \($0.rawValue)" } : nil, isLive ? item.pullRequest.reviewDecision.flatMap(Self.reviewText) : nil].compactMap(\.self)
        return HStack(alignment: .top, spacing: 6) {
            Image(systemName: "circle.fill")
                .accessibilityHidden(true)
                .font(.system(size: 7))
                .foregroundStyle(item.state.color(in: theme))
                .padding(.top, 5)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "#\(item.number) \(item.pullRequest.title)")
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(verbatim: (item.repository as NSString).lastPathComponent)
                    Text(verbatim: item.state.rawValue)
                        .foregroundStyle(item.state.color(in: theme))
                    if !status.isEmpty {
                        Text(verbatim: status.joined(separator: ", "))
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                if let project = projectStatuses["\(item.repository.lowercased())#\(item.number)"] {
                    Label(project, systemImage: "checklist")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }

    private static func reviewText(_ decision: InboxPullRequest.ReviewDecision) -> String? {
        if decision == .approved { return "Approved" }
        if decision == .changesRequested { return "Changes requested" }
        return nil
    }

    private var folderRow: some View {
        Text((session.cwd as NSString).abbreviatingWithTildeInPath)
            .font(.caption.monospaced())
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.head)
    }

    private func excerptRow(_ excerpt: HoverExcerpt) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(MarkdownBlock.compact(excerpt.prompt))
                .font(.callout)
                .foregroundStyle(.primary)
                .lineLimit(3)
            if let reply = excerpt.reply {
                Text(MarkdownBlock.compact(reply))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Text("Last prompt \(session.lastPrompt.formatted(.relative(presentation: .named)))")
            if let context, let window = context.window {
                ContextRing(context: context, window: window)
                Text(Double(context.tokens) / Double(window), format: .wholePercent)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}
