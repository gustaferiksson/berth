import os
import SwiftUI
import UIKit

private let scrollLog = Logger(subsystem: "dev.gustaf.berth.remote", category: "transcript-scroll")

struct TranscriptTurn: Equatable {
    let turn: Turn
    let isFinished: Bool
    let isWorking: Bool
    let startedAt: Date?
    let liveCall: LiveCall?
    let showsChanges: Bool
}

struct TranscriptRow: Equatable {
    enum Content: Equatable {
        case earlier(isLoading: Bool)
        case turn(TranscriptTurn)
        case prompts(queued: [String], pending: [PendingPrompt])
    }

    let id: String
    let content: Content

    func estimatedHeight(width: CGFloat) -> CGFloat {
        guard case let .turn(item) = content else { return 60 }

        let shown = item.isFinished ? item.turn.parts.suffix(1) : item.turn.parts[...]
        let bytes = shown.reduce(item.turn.prompt?.text.utf8.count ?? 0) { total, part in
            if case let .reply(entry) = part { total + entry.text.utf8.count } else { total + 40 }
        }
        return 80 + CGFloat(bytes) * 8 / max(width, 100) * 22
    }
}

@Observable
final class TranscriptScroller {
    fileprivate enum Anchor {
        case bottom(distance: CGFloat = 0)
        case row(String, offset: CGFloat)
    }

    fileprivate(set) var isAtBottom = true
    var hasNewMessages = false
    @ObservationIgnored fileprivate var anchor = Anchor.bottom()
    @ObservationIgnored fileprivate weak var controller: TranscriptController?

    func scrollToBottom(animated: Bool = false) { controller?.scrollToBottom(animated: animated) }

    func scroll(toTopOf id: String) {
        isAtBottom = false
        anchor = .row(id, offset: 0)
        controller?.setNeedsArrange()
    }
}

struct TranscriptList: UIViewControllerRepresentable {
    let sessionID: String
    let rows: [TranscriptRow]
    let insets: EdgeInsets
    let scroller: TranscriptScroller
    let showEarlier: () -> Void
    let openChanges: () -> Void

    func makeUIViewController(context _: Context) -> TranscriptController {
        TranscriptController(scroller: scroller)
    }

    func updateUIViewController(_ controller: TranscriptController, context: Context) {
        let values = context.environment
        controller.context.client = values[RemoteClient.self]
        if controller.context.scenePhase != values.scenePhase { controller.context.scenePhase = values.scenePhase }
        if controller.context.agentTint != values.agentTint { controller.context.agentTint = values.agentTint }
        controller.context.sessionID = sessionID
        controller.context.showEarlier = showEarlier
        controller.context.openChanges = openChanges
        context.animate { controller.show(insets: UIEdgeInsets(top: insets.top, left: 0, bottom: insets.bottom, right: 0)) }
        controller.show(rows)
    }
}

@Observable
final class TranscriptContext {
    var scenePhase = ScenePhase.active
    var agentTint = EnvironmentValues().agentTint
    @ObservationIgnored var client: RemoteClient?
    @ObservationIgnored var sessionID = ""
    @ObservationIgnored var showEarlier: () -> Void = {}
    @ObservationIgnored var openChanges: () -> Void = {}
    @ObservationIgnored var heightChanged: (_ id: String, _ height: CGFloat) -> Void = { _, _ in }
}

private struct TranscriptRowView: View {
    let row: TranscriptRow
    let width: CGFloat
    let context: TranscriptContext

    var body: some View {
        content
            .modifier(ConversationStyle())
            .padding(.horizontal)
            .frame(maxWidth: SessionView.readableWidth, alignment: .leading)
            .frame(width: width)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { context.heightChanged(row.id, $0) }
            .frame(maxHeight: .infinity, alignment: .top)
            .environment(context.client)
            .environment(\.scenePhase, context.scenePhase)
            .environment(\.agentTint, context.agentTint)
    }

    @ViewBuilder private var content: some View {
        switch row.content {
        case let .earlier(isLoading):
            Button("Show Earlier", action: context.showEarlier)
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
                .disabled(isLoading)
                .overlay { if isLoading { ProgressView() } }
                .frame(maxWidth: .infinity)

        case let .turn(item):
            TurnView(
                sessionID: context.sessionID,
                turn: item.turn,
                isFinished: item.isFinished,
                isWorking: item.isWorking,
                turnStartedAt: item.startedAt,
                liveCall: item.liveCall,
                openChanges: item.showsChanges ? context.openChanges : nil
            )

        case let .prompts(queued, pending):
            TranscriptPrompts(sessionID: context.sessionID, queued: queued, pending: pending)
        }
    }
}

private struct TranscriptPrompts: View {
    let sessionID: String
    let queued: [String]
    let pending: [PendingPrompt]

    @Environment(RemoteClient.self) private var client

    var body: some View {
        VStack(alignment: .trailing, spacing: 12) {
            ForEach(queued.enumerated(), id: \.offset) { _, text in
                QueuedPrompt(text: text)
            }
            ForEach(pending, id: \.sentAt) { prompt in
                PendingPromptBubble(
                    prompt: prompt,
                    attachments: client.pendingAttachments[sessionID]?[prompt.sentAt] ?? [],
                    canRetry: client.state == .connected,
                    retry: { client.retryPrompt(prompt, in: sessionID) },
                    dismiss: { client.dismissPrompt(prompt, in: sessionID) }
                )
            }
        }
    }
}

final class TranscriptController: UIViewController, UIScrollViewDelegate {
    private struct Item {
        let row: TranscriptRow
        var height: CGFloat
        var measuredWidth: CGFloat?
        var top: CGFloat = 0
    }

    private static let margin: CGFloat = 16
    private static let spacing: CGFloat = 32

    let context = TranscriptContext()

    private let scroller: TranscriptScroller
    private let scrollView = UIScrollView()
    private let content = UIView()
    private var items: [Item] = []
    private var indexes: [String: Int] = [:]
    private var hosts: [String: UIHostingController<TranscriptRowView>] = [:]
    private var contentHeight: CGFloat = 0
    private var arrangedSize = CGSize.zero
    private var needsArrange = true
    private var isArranging = false
    private var isResizingRow = false
    private var distanceToEnd: CGFloat = 0
    private var growthWhileMoving: CGFloat = 0

    private var insets: UIEdgeInsets { scrollView.contentInset }
    private var visibleHeight: CGFloat { scrollView.bounds.height - insets.top - insets.bottom }
    private var isMoving: Bool { scrollView.isDragging || scrollView.isDecelerating }

    init(scroller: TranscriptScroller) {
        self.scroller = scroller
        super.init(nibName: nil, bundle: nil)
        scroller.controller = self
        context.heightChanged = { [weak self] id, height in
            guard let self, let index = indexes[id], abs(items[index].height - height) > 0.5 else { return }

            items[index].measuredWidth = nil
            isResizingRow = true
            setNeedsArrange()
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        scrollView.alwaysBounceVertical = true
        scrollView.keyboardDismissMode = .interactive
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.delegate = self
        scrollView.addSubview(content)
        view = scrollView
    }

    func show(_ rows: [TranscriptRow]) {
        guard rows != items.map(\.row) else { return }

        let ids = Set(rows.map(\.id))
        if case let .row(id, offset) = scroller.anchor, !ids.contains(id), let index = indexes[id] {
            placeItems()
            let next = items[index...].first { ids.contains($0.row.id) }
            scroller.anchor = next.map { .row($0.row.id, offset: offset + $0.top - items[index].top) } ?? .bottom(distance: origin(for: .bottom()) - origin(for: scroller.anchor))
        }
        let width = scrollView.bounds.width
        items = rows.map { row in
            guard let old = indexes[row.id].map({ items[$0] }) else { return Item(row: row, height: row.estimatedHeight(width: width)) }

            return Item(row: row, height: old.height, measuredWidth: old.row == row ? old.measuredWidth : nil)
        }
        indexes = Dictionary(rows.enumerated().map { ($1.id, $0) }) { first, _ in first }
        for (id, host) in hosts where indexes[id] == nil {
            host.willMove(toParent: nil)
            host.view.removeFromSuperview()
            host.removeFromParent()
            hosts[id] = nil
        }
        setNeedsArrange()
    }

    func show(insets: UIEdgeInsets) {
        guard insets != scrollView.contentInset else { return }

        let isArranged = !needsArrange
        scrollView.contentInset = insets
        scrollView.verticalScrollIndicatorInsets = insets
        setNeedsArrange()
        if isArranged { scrollView.layoutIfNeeded() }
    }

    func scrollToBottom(animated: Bool) {
        scrollView.setContentOffset(scrollView.contentOffset, animated: false)
        scroller.isAtBottom = true
        scroller.hasNewMessages = false
        guard animated else { return setNeedsArrange() }

        let start = scrollView.contentOffset.y
        arrange(to: .bottom())
        let end = scrollView.contentOffset
        guard end.y > start else { return }

        scrollView.contentOffset.y = max(start, end.y - scrollView.bounds.height)
        UIView.animate(withDuration: 0.25, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) { self.scrollView.contentOffset = end }
    }

    // UIKit updates its edge blur in the scroll view's own layout, so the offset has to be set before it.
    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        guard !isArranging else { return }

        let isScroll = !needsArrange && scrollView.bounds.size == arrangedSize
        if isScroll { captureAnchor() }
        let isFollowing = scroller.isAtBottom && !isScroll && !isMoving
        arrange(to: isFollowing ? .bottom() : scroller.anchor)
        guard !needsArrange else { return }

        captureAnchor()
        let distance = origin(for: .bottom()) - scrollView.contentOffset.y
        if isFollowing || !scroller.isAtBottom {
            growthWhileMoving = 0
        } else if !isScroll {
            growthWhileMoving += distance - distanceToEnd
        }
        distanceToEnd = distance
        let isAtBottom = distance <= 80 + max(growthWhileMoving, 0)
        guard isScroll || isAtBottom else { return }

        if scroller.isAtBottom != isAtBottom { scroller.isAtBottom = isAtBottom }
        if isAtBottom, scroller.hasNewMessages { scroller.hasNewMessages = false }
    }

    func scrollViewDidEndDragging(_: UIScrollView, willDecelerate: Bool) {
        if !willDecelerate { followGrowth() }
    }

    func scrollViewDidEndDecelerating(_: UIScrollView) { followGrowth() }

    private func followGrowth() {
        if scroller.isAtBottom, growthWhileMoving != 0 { setNeedsArrange() }
    }

    fileprivate func setNeedsArrange() {
        needsArrange = true
        scrollView.setNeedsLayout()
    }

    private func arrange(to target: TranscriptScroller.Anchor) {
        let bounds = scrollView.bounds
        let width = bounds.width
        guard width > 0, visibleHeight > 0 else { return }

        isArranging = true
        defer { isArranging = false }

        if bounds.width != arrangedSize.width {
            for index in items.indices where items[index].measuredWidth == nil { items[index].height = items[index].row.estimatedHeight(width: width) }
        }
        needsArrange = false
        arrangedSize = bounds.size
        var origin: CGFloat
        var mounted: Range<Int>
        repeat {
            placeItems()
            origin = self.origin(for: target)
            mounted = range(from: origin - bounds.height, to: origin + bounds.height * 2)
        } while measure(mounted, width: width)

        for (id, host) in hosts where host.view.superview != nil && indexes[id].map(mounted.contains) != true { host.view.removeFromSuperview() }
        let place = { [self] in
            scrollView.contentSize = CGSize(width: bounds.width, height: contentHeight)
            content.frame = CGRect(origin: .zero, size: scrollView.contentSize)
            for index in mounted {
                guard let row = hosts[items[index].row.id]?.view else { continue }

                let frame = CGRect(x: 0, y: items[index].top, width: width, height: items[index].height)
                if row.isHidden {
                    UIView.performWithoutAnimation {
                        row.frame = frame
                        row.isHidden = false
                    }
                } else {
                    row.frame = frame
                }
                row.layoutIfNeeded()
            }
            if abs(scrollView.contentOffset.y - origin) > 0.1 { scrollView.contentOffset.y = origin }
        }
        if isResizingRow, !isMoving, !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(withDuration: 0.25, delay: 0, options: [.curveEaseOut, .allowUserInteraction], animations: place)
        } else {
            place()
        }
        isResizingRow = false
        let offset = scrollView.contentOffset.y
        if !items.isEmpty, !isMoving, range(from: offset + insets.top, to: offset + bounds.height - insets.bottom).isEmpty {
            context.client?.reportBlocked("The transcript has no message in view")
            scrollLog.fault("no transcript row in view: offset \(Int(offset)) content \(Int(self.contentHeight)) height \(Int(bounds.height)) insets \(Int(self.insets.top)) \(Int(self.insets.bottom)) rows \(self.items.count)")
        }
    }

    private func placeItems() {
        var next = Self.margin
        for index in items.indices {
            items[index].top = next
            next += items[index].height + (index == items.indices.last ? Self.margin : Self.spacing)
        }
        contentHeight = max(next, visibleHeight)
        let shift = contentHeight - next
        if shift > 0 { for index in items.indices { items[index].top += shift } }
    }

    private func origin(for target: TranscriptScroller.Anchor) -> CGFloat {
        let bottom = max(-insets.top, contentHeight + insets.bottom - scrollView.bounds.height)
        let origin: CGFloat
        switch target {
        case let .bottom(distance):
            origin = bottom - distance

        case let .row(id, offset):
            guard let item = indexes[id].map({ items[$0] }) else { return bottom }

            let hasShrunkOutOfView = offset + item.height < -1
            origin = item.top - (hasShrunkOutOfView ? min(item.height, 44) - item.height : offset) - insets.top
        }
        return isMoving ? origin : min(max(origin, -insets.top), bottom)
    }

    private func range(from lower: CGFloat, to upper: CGFloat) -> Range<Int> {
        let first = items.firstIndex { $0.top + $0.height >= lower } ?? items.endIndex
        let last = items[first...].firstIndex { $0.top > upper } ?? items.endIndex
        return first..<last
    }

    private func measure(_ range: Range<Int>, width: CGFloat) -> Bool {
        var isChanged = false
        for index in range {
            let row = items[index].row
            let known = hosts[row.id]
            guard items[index].measuredWidth != width || known?.view.superview == nil else { continue }

            let host = known ?? UIHostingController(rootView: TranscriptRowView(row: row, width: width, context: context))
            if known == nil {
                host.sizingOptions = []
                host.safeAreaRegions = []
                host.view.backgroundColor = .clear
                addChild(host)
                hosts[row.id] = host
            } else if host.rootView.row != row || host.rootView.width != width {
                host.rootView = TranscriptRowView(row: row, width: width, context: context)
            }
            if host.view.superview == nil {
                host.view.isHidden = true
                content.addSubview(host.view)
            }
            if known == nil { host.didMove(toParent: self) }

            host.view.frame.size.width = width
            let scale = traitCollection.displayScale
            let height = (host.sizeThatFits(in: CGSize(width: width, height: 0)).height * scale).rounded(.up) / scale
            isChanged = isChanged || items[index].height != height
            items[index].height = height
            items[index].measuredWidth = width
        }
        return isChanged
    }

    private func captureAnchor() {
        let top = scrollView.contentOffset.y + insets.top
        let item = items.first { item in
            if case .earlier = item.row.content { false } else { item.top + item.height > top }
        }
        scroller.anchor = item.map { .row($0.row.id, offset: $0.top - top) } ?? .bottom()
    }
}
