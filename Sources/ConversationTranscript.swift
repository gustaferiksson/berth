import AppKit
import BerthCore
import BerthUI
import SwiftUI

enum ConversationTranscriptSection: Equatable {
    case turn(ConversationTurnView)
    case row(ConversationTranscriptRow)
}

struct ConversationTranscriptRow: Equatable {
    enum Content: Equatable {
        case earlier(isLoading: Bool)
        case handoff(HandoffLink, target: Agent)
        case shell(RemoteEntry, isQueued: Bool)
        case piece(ConversationTurnPiece)
        case pending(PendingPrompt)
        case queued(String)
    }

    let id: String
    var turn: String?
    var gap: CGFloat = 28
    let content: Content

    var selectionID: String? {
        if case let .piece(piece) = content { piece.selectionID } else { nil }
    }

    var isEarlier: Bool {
        if case .earlier = content { true } else { false }
    }

    func estimatedHeight(width: CGFloat) -> CGFloat {
        guard case let .piece(.part(view)) = content, case let .reply(entry) = view.part else { return 32 }

        return entry.text.utf8.split(separator: 0x0A).reduce(0) { $0 + 22 * (CGFloat($1.count) * 8 / width).rounded(.up) }
    }
}

// Copying the parent's whole EnvironmentValues into a hosting view leaves its rows without accessibility elements.
struct ConversationTranscriptEnvironment: Equatable, ViewModifier {
    private let values: EnvironmentValues

    // A representable's EnvironmentValues share one read cache, so a stored one answers with the current values and never compares as changed.
    init(_ live: EnvironmentValues) {
        var copy = EnvironmentValues()
        copy[Store.self] = live[Store.self]
        copy.conversationSelection = live.conversationSelection
        copy.conversationExpansion = live.conversationExpansion
        copy.ghosttyTheme = live.ghosttyTheme
        copy.isEnabled = live.isEnabled
        copy.conversationIsShown = live.conversationIsShown
        copy.conversationFolder = live.conversationFolder
        copy.conversationDelegates = live.conversationDelegates
        copy.conversationWorkingLabel = live.conversationWorkingLabel
        copy.conversationIsCompacting = live.conversationIsCompacting
        copy.conversationBackgroundWait = live.conversationBackgroundWait
        copy.conversationAdvisorModel = live.conversationAdvisorModel
        copy.conversationForeground = live.conversationForeground
        copy.conversationBackgroundTasks = live.conversationBackgroundTasks
        copy.conversationToolOutput = live.conversationToolOutput
        copy.promptImageLoader = live.promptImageLoader
        copy.toolImageLoader = live.toolImageLoader
        copy.openAgentConversation = live.openAgentConversation
        copy.openURL = live.openURL
        values = copy
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        let left = lhs.values
        let right = rhs.values
        return left.conversationSelection === right.conversationSelection && left.conversationExpansion === right.conversationExpansion && left[Store.self] === right[Store.self]
            && left.ghosttyTheme == right.ghosttyTheme && left.isEnabled == right.isEnabled && left.conversationIsShown == right.conversationIsShown
            && left.conversationFolder == right.conversationFolder && left.conversationDelegates == right.conversationDelegates
            && left.conversationWorkingLabel == right.conversationWorkingLabel && left.conversationIsCompacting == right.conversationIsCompacting
            && left.conversationBackgroundWait == right.conversationBackgroundWait && left.conversationAdvisorModel == right.conversationAdvisorModel
            && left.conversationForeground == right.conversationForeground && left.conversationBackgroundTasks == right.conversationBackgroundTasks
    }

    func body(content: Content) -> some View {
        content
            .environment(values[Store.self])
            .environment(\.conversationSelection, values.conversationSelection)
            .environment(\.conversationExpansion, values.conversationExpansion)
            .environment(\.ghosttyTheme, values.ghosttyTheme)
            .environment(\.isEnabled, values.isEnabled)
            .environment(\.conversationIsShown, values.conversationIsShown)
            .environment(\.conversationFolder, values.conversationFolder)
            .environment(\.conversationDelegates, values.conversationDelegates)
            .environment(\.conversationWorkingLabel, values.conversationWorkingLabel)
            .environment(\.conversationIsCompacting, values.conversationIsCompacting)
            .environment(\.conversationBackgroundWait, values.conversationBackgroundWait)
            .environment(\.conversationAdvisorModel, values.conversationAdvisorModel)
            .environment(\.conversationForeground, values.conversationForeground)
            .environment(\.conversationBackgroundTasks, values.conversationBackgroundTasks)
            .environment(\.conversationToolOutput, values.conversationToolOutput)
            .environment(\.promptImageLoader, values.promptImageLoader)
            .environment(\.toolImageLoader, values.toolImageLoader)
            .environment(\.openAgentConversation, values.openAgentConversation)
            .environment(\.openURL, values.openURL)
    }
}

@Observable
final class ConversationTranscriptContext {
    var environment = ConversationTranscriptEnvironment(EnvironmentValues())
    @ObservationIgnored var isShown = false
    @ObservationIgnored var animatesHeights = false
    @ObservationIgnored var heightChanged: (_ id: String, _ height: CGFloat) -> Void = { _, _ in }
    @ObservationIgnored var showEarlier: () -> Void = {}
    @ObservationIgnored var openSource: (HandoffLink) -> Void = { _ in }
    @ObservationIgnored var reviewChanges: (([String]) -> Void)?
}

struct ConversationTranscriptRowView: View {
    let row: ConversationTranscriptRow
    let width: CGFloat
    let context: ConversationTranscriptContext

    var body: some View {
        content
            .frame(width: width, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { context.heightChanged(row.id, $0) }
            .frame(maxHeight: .infinity, alignment: .top)
            .modifier(context.environment)
    }

    @ViewBuilder private var content: some View {
        switch row.content {
        case let .earlier(isLoading):
            ConversationEarlierRow(isLoading: isLoading, load: context.showEarlier)
                .frame(height: ConversationTranscriptScrollView.topMargin, alignment: .bottom)

        case let .handoff(link, target):
            HandoffDivider(link: link, target: target.harness) { context.openSource(link) }

        case let .shell(entry, isQueued):
            ConversationPrompt(entry: entry, isShellRunning: true, isShellQueued: isQueued)

        case let .piece(piece):
            ConversationTurnPieceView(piece: piece, reviewChanges: context.reviewChanges)

        case let .pending(prompt):
            PendingPromptBubble(prompt: prompt)

        case let .queued(text):
            QueuedPrompt(text: text)
        }
    }
}

final class ConversationTranscriptScroller {
    weak var view: ConversationTranscriptScrollView?
}

struct ConversationTranscript: View {
    let sections: [ConversationTranscriptSection]
    let scroller: ConversationTranscriptScroller
    let pin: ConversationScrollPin
    let bar: ConversationBarHeight
    let bottomMargin: CGFloat
    let openSource: (HandoffLink) -> Void
    let reviewChanges: (([String]) -> Void)?
    let loadEarlier: (_ isAutomatic: Bool) -> Void

    // swiftlint:disable:next geometry_state - changes only when the find bar opens or closes
    @State private var topInset: CGFloat = 0

    var body: some View {
        Representable(transcript: self, topInset: topInset, bottomInset: bar.height + bottomMargin)
            .ignoresSafeArea(.container, edges: .top)
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { topInset = $0 }
    }

    private struct Representable: NSViewRepresentable {
        let transcript: ConversationTranscript
        let topInset: CGFloat
        let bottomInset: CGFloat

        func makeNSView(context _: Context) -> ConversationTranscriptScrollView {
            ConversationTranscriptScrollView(pin: transcript.pin)
        }

        func updateNSView(_ view: ConversationTranscriptScrollView, context: Context) {
            transcript.scroller.view = view
            let environment = ConversationTranscriptEnvironment(context.environment)
            if view.context.environment != environment { view.context.environment = environment }
            view.context.isShown = context.environment.conversationIsShown
            view.context.animatesHeights = !context.environment.accessibilityReduceMotion
            view.context.showEarlier = { transcript.loadEarlier(false) }
            view.context.openSource = transcript.openSource
            view.context.reviewChanges = transcript.reviewChanges
            view.reachedTop = { transcript.loadEarlier(true) }
            view.show(transcript.sections, theme: context.environment.ghosttyTheme, insets: NSEdgeInsets(top: topInset, left: 0, bottom: bottomInset, right: 0))
        }
    }
}

final class ConversationTranscriptScrollView: NSScrollView {
    enum Target {
        case top
        case bottom
        case turnBottom(String)
        case item(String)
    }

    private enum Anchor {
        case top
        case bottom
        case rowTop(String, offset: CGFloat)
        case rowBottom(String)
    }

    private struct Height {
        var width: CGFloat?
        var value: CGFloat
    }

    private final class Document: NSView {
        var orderedCells: () -> [NSView] = { [] }

        override var isFlipped: Bool { true }

        override func accessibilityChildren() -> [Any]? {
            NSAccessibility.unignoredChildren(from: orderedCells())
        }
    }

    static let topMargin: CGFloat = 24
    private static let sideMargin: CGFloat = 18
    private static let overscan: CGFloat = 100

    let context = ConversationTranscriptContext()
    var reachedTop: () -> Void = {}

    private let pin: ConversationScrollPin
    private let document = Document()
    private var sections: [ConversationTranscriptSection] = []
    private var rows: [ConversationTranscriptRow] = []
    private var rowsByTurn: [String: (view: ConversationTurnView, rows: [ConversationTranscriptRow])] = [:]
    private var indexes: [String: Int] = [:]
    private var tops: [CGFloat] = []
    private var heights: [Height] = []
    private var gaps: [CGFloat] = []
    private var firstTurnRow = 0
    private var hasEarlier = false
    private var mounted = 0..<0
    private var cells: [String: NSHostingView<ConversationTranscriptRowView>] = [:]
    private var contentHeight: CGFloat = 0
    private var theme = GhosttyTheme(values: [:])
    private var anchor = Anchor.bottom
    private var arrangedSize = CGSize.zero
    private var needsArrange = false
    private var isArranging = false
    private var isJumping = false
    private var isMountingAhead = false
    private var isAtTop = false
    private var isResizingRow = false
    private var isScrollingSideways = false
    private var scrollMonitor: Any?

    private var columnWidth: CGFloat { min(theme.messageWidth, contentView.bounds.width - Self.sideMargin * 2) }
    private var visibleHeight: CGFloat { contentView.bounds.height - contentInsets.top - contentInsets.bottom }

    init(pin: ConversationScrollPin) {
        self.pin = pin
        super.init(frame: .zero)
        drawsBackground = false
        borderType = .noBorder
        hasVerticalScroller = true
        autohidesScrollers = true
        automaticallyAdjustsContentInsets = false
        contentView.postsBoundsChangedNotifications = true
        documentView = document
        document.orderedCells = { [weak self] in self?.orderedCells ?? [] }
        context.heightChanged = { [weak self] id, height in
            guard let self, let index = indexes[id], abs(heights[index].value - height) > 0.5 else { return }

            heights[index].width = nil
            isResizingRow = true
            setNeedsArrange()
        }
        NotificationCenter.default.addObserver(self, selector: #selector(boundsChanged), name: NSView.boundsDidChangeNotification, object: contentView)
        NotificationCenter.default.addObserver(self, selector: #selector(stopJump), name: NSScrollView.willStartLiveScrollNotification, object: self)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private var orderedCells: [NSView] { rows.compactMap { cells[$0.id] } }

    func show(_ sections: [ConversationTranscriptSection], theme: GhosttyTheme, insets: NSEdgeInsets) {
        if insets.top != contentInsets.top || insets.bottom != contentInsets.bottom {
            isArranging = true
            contentInsets = insets
            scrollerInsets = NSEdgeInsets(top: 0, left: 0, bottom: -insets.bottom, right: 0)
            isArranging = false
            setNeedsArrange()
        }
        if theme != self.theme {
            self.theme = theme
            for index in heights.indices { heights[index].width = nil }
            setNeedsArrange()
        }
        guard sections != self.sections else { return }

        self.sections = sections
        var rowsByTurn: [String: (view: ConversationTurnView, rows: [ConversationTranscriptRow])] = [:]
        let updated = sections.flatMap { section -> [ConversationTranscriptRow] in
            switch section {
            case let .row(row):
                return [row]

            case let .turn(view):
                let id = view.turn.id
                let known = self.rowsByTurn[id].flatMap { $0.view == view ? $0.rows : nil }
                let rows = known ?? view.pieces.enumerated().map { index, piece in
                    ConversationTranscriptRow(id: "\(id)#\(piece.id)", turn: id, gap: index == 0 ? 28 : 14, content: .piece(piece))
                }
                rowsByTurn[id] = (view, rows)
                return rows
            }
        }
        heights = updated.map { row in
            guard let index = indexes[row.id] else { return Height(value: row.estimatedHeight(width: columnWidth > 0 ? columnWidth : min(theme.messageWidth, 860))) }

            return Height(width: rows[index] == row ? heights[index].width : nil, value: heights[index].value)
        }
        rows = updated
        indexes = Dictionary(updated.enumerated().map { ($1.id, $0) }) { first, _ in first }
        let stillMounted = cells.keys.compactMap { indexes[$0] }
        mounted = (stillMounted.min() ?? 0)..<(stillMounted.max().map { $0 + 1 } ?? 0)
        gaps = updated.map(\.gap)
        firstTurnRow = updated.firstIndex { $0.turn != nil } ?? 0
        hasEarlier = updated.first?.isEarlier == true
        self.rowsByTurn = rowsByTurn
        setNeedsArrange()
    }

    func scroll(to target: Target) {
        stopJump()
        switch target {
        case .top: anchor = .top
        case .bottom: anchor = .bottom
        case let .turnBottom(turn): anchor = rows.last { $0.turn == turn }.map { .rowBottom($0.id) } ?? anchor
        case let .item(id): anchor = rows.first { $0.selectionID == id }.map { .rowTop($0.id, offset: 0) } ?? anchor
        }
        arrange(to: anchor)
        settle()
    }

    func scrollPage(by direction: CGFloat) {
        stopJump()
        let origin = contentView.bounds.minY + direction * (visibleHeight - verticalPageScroll)
        contentView.scroll(to: NSPoint(x: 0, y: min(max(origin, scrollRange.lowerBound), scrollRange.upperBound)))
        reflectScrolledClipView(contentView)
    }

    func jumpToBottom(animated: Bool) {
        stopJump()
        pin.isAtBottom = true
        let start = contentView.bounds.minY
        arrange(to: .bottom, overscan: contentView.bounds.height)
        let end = contentView.bounds.minY
        guard animated, end - start > 1 else { return settle() }

        isJumping = true
        contentView.setBoundsOrigin(NSPoint(x: 0, y: max(start, end - contentView.bounds.height)))
        NSAnimationContext.runAnimationGroup { animation in
            animation.duration = 0.15
            animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
            contentView.animator().setBoundsOrigin(NSPoint(x: 0, y: end))
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard self?.isJumping == true else { return }

                self?.isJumping = false
                self?.scroll(to: .bottom)
            }
        }
    }

    @objc private func stopJump() {
        guard isJumping else { return }

        isJumping = false
        NSAnimationContext.runAnimationGroup { animation in
            animation.duration = 0
            contentView.animator().setBoundsOrigin(contentView.bounds.origin)
        }
        captureAnchor()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        scrollMonitor.map(NSEvent.removeMonitor)
        scrollMonitor = window == nil ? nil : NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, event.window === window else { return event }

            if event.phase == .began || (event.phase.isEmpty && event.momentumPhase.isEmpty) {
                isScrollingSideways = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
            }
            guard !isScrollingSideways, isOverShortScrollView(event) else { return event }

            scrollWheel(with: event)
            return nil
        }
    }

    // SwiftUI scroll views in a row pass vertical scrolling on only to SwiftUI ancestors.
    private func isOverShortScrollView(_ event: NSEvent) -> Bool {
        guard let nested = window?.contentView?.superview?.hitTest(event.locationInWindow)?.enclosingScrollView,
              nested.isDescendant(of: document), let content = nested.documentView
        else { return false }

        return content.frame.height <= nested.contentView.bounds.height + 1
    }

    override func setFrameSize(_ newSize: NSSize) {
        // AppKit sets the same size again whenever a row is mounted.
        if newSize != frame.size { setNeedsArrange() }
        super.setFrameSize(newSize)
    }

    override func layout() {
        super.layout()
        guard needsArrange else { return }

        let positions = isResizingRow && context.animatesHeights ? cells.mapValues { $0.frame.minY - contentView.bounds.minY } : [:]
        isResizingRow = false
        arrange(to: pin.isAtBottom ? .bottom : anchor)
        settle()
        slideRows(from: positions)
    }

    private func slideRows(from positions: [String: CGFloat]) {
        for (id, previous) in positions {
            guard let cell = cells[id], let layer = cell.layer else { continue }

            let distance = previous - (cell.frame.minY - contentView.bounds.minY)
            guard abs(distance) > 0.5 else { continue }

            let slide = CABasicAnimation(keyPath: "position.y")
            slide.isAdditive = true
            slide.fromValue = distance
            slide.toValue = 0
            slide.duration = 0.2
            slide.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(slide, forKey: "slide")
        }
    }

    private func setNeedsArrange() {
        needsArrange = true
        needsLayout = true
    }

    @objc private func boundsChanged() {
        guard !isArranging, !isJumping else { return }
        guard !needsArrange, contentView.bounds.size == arrangedSize else { return setNeedsArrange() }
        guard scrollRange.contains(contentView.bounds.minY) else { return }

        captureAnchor()
        arrange(to: anchor)
        settle()
    }

    private func arrange(to target: Anchor, overscan: CGFloat = ConversationTranscriptScrollView.overscan) {
        let width = columnWidth
        guard !isArranging, width > 0, contentView.bounds.height > 0 else { return }

        isArranging = true
        defer { isArranging = false }

        #if DEBUG
        ConversationProbe.arrangements += 1
        #endif
        needsArrange = false
        arrangedSize = contentView.bounds.size
        let height = arrangedSize.height
        var passes = 12
        var origin: CGFloat
        repeat {
            placeRows()
            origin = self.origin(for: target)
            let needed = rowRange(from: origin - overscan, to: origin + height + overscan)
            let kept = mounted.clamped(to: rowRange(from: origin - height, to: origin + height * 2))
            mounted = kept.overlaps(needed) ? min(kept.lowerBound, needed.lowerBound)..<max(kept.upperBound, needed.upperBound) : needed
            passes -= 1
        } while measure(mounted, width: width) && passes > 0
        if passes == 0 { setNeedsArrange() }

        document.setFrameSize(NSSize(width: arrangedSize.width, height: contentHeight))
        let left = ((arrangedSize.width - width) / 2).rounded(.down)
        for index in mounted {
            let frame = NSRect(x: left, y: tops[index], width: width, height: heights[index].value)
            if let cell = cells[rows[index].id], cell.frame != frame { cell.frame = frame }
        }
        for (id, cell) in cells where indexes[id].map(mounted.contains) != true {
            cell.removeFromSuperview()
            cells[id] = nil
        }
        if contentView.bounds.minY != origin { contentView.setBoundsOrigin(NSPoint(x: 0, y: origin)) }
        reflectScrolledClipView(contentView)
        mountAhead()
    }

    private func mountAhead() {
        guard !isMountingAhead, rowToMountAhead != nil else { return }

        isMountingAhead = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }

            isMountingAhead = false
            guard !needsArrange, !isJumping, let index = rowToMountAhead else { return }

            mounted = min(index, mounted.lowerBound)..<max(index + 1, mounted.upperBound)
            arrange(to: pin.isAtBottom && isAtEnd ? .bottom : anchor)
            captureAnchor()
        }
    }

    private var isAtEnd: Bool { contentView.bounds.maxY >= contentHeight + contentInsets.bottom - 1 }

    private var rowToMountAhead: Int? {
        guard !mounted.isEmpty else { return nil }

        let bounds = contentView.bounds
        if mounted.upperBound < rows.endIndex, tops[mounted.upperBound] < bounds.maxY + bounds.height { return mounted.upperBound }

        let above = mounted.lowerBound - 1
        return above >= 0 && tops[above] + heights[above].value >= bounds.minY - bounds.height ? above : nil
    }

    private func placeRows() {
        var next = Self.topMargin
        var isFirst = true
        tops = rows.indices.map { index in
            guard index > 0 || !hasEarlier else { return 0 }

            let top = isFirst ? next : next + gaps[index]
            isFirst = false
            next = top + heights[index].value
            return top
        }
        contentHeight = max(next, visibleHeight)
        let shift = contentHeight - next
        if shift > 0 { tops = tops.map { $0 + shift } }
    }

    private var scrollRange: ClosedRange<CGFloat> {
        let minimum = -contentInsets.top
        return minimum...max(minimum, contentHeight + contentInsets.bottom - contentView.bounds.height)
    }

    private func origin(for target: Anchor) -> CGFloat {
        let minimum = scrollRange.lowerBound
        let maximum = scrollRange.upperBound
        switch target {
        case .top:
            return minimum

        case .bottom:
            return maximum

        case let .rowTop(id, offset):
            guard let index = indexes[id] else { return min(max(contentView.bounds.minY, minimum), maximum) }

            return min(max(tops[index] - offset - contentInsets.top, minimum), maximum)

        case let .rowBottom(id):
            guard let index = indexes[id] else { return maximum }

            return min(max(tops[index] + heights[index].value + contentInsets.bottom - contentView.bounds.height, minimum), maximum)
        }
    }

    private func rowRange(from lower: CGFloat, to upper: CGFloat) -> Range<Int> {
        let first = tops.indices.first { tops[$0] + heights[$0].value >= lower } ?? tops.endIndex
        let last = tops[first...].firstIndex { $0 > upper } ?? tops.endIndex
        return first..<last
    }

    private func measure(_ range: Range<Int>, width: CGFloat) -> Bool {
        var changed = false
        for index in range where heights[index].width != width || cells[rows[index].id] == nil {
            let row = rows[index]
            let cell = cells[row.id] ?? makeCell(row, width: width)
            if cell.rootView.row != row || cell.rootView.width != width {
                cell.rootView = ConversationTranscriptRowView(row: row, width: width, context: context)
            }
            guard heights[index].width != width else { continue }

            let height = cell.intrinsicContentSize.height
            changed = changed || heights[index].value != height
            heights[index] = Height(width: width, value: height)
        }
        return changed
    }

    private func makeCell(_ row: ConversationTranscriptRow, width: CGFloat) -> NSHostingView<ConversationTranscriptRowView> {
        let cell = NSHostingView(rootView: ConversationTranscriptRowView(row: row, width: width, context: context))
        cell.sizingOptions = .intrinsicContentSize
        cell.safeAreaRegions = []
        cells[row.id] = cell
        document.addSubview(cell)
        return cell
    }

    private func captureAnchor() {
        let top = contentView.bounds.minY + contentInsets.top
        let index = tops[firstTurnRow...].indices.first { tops[$0] + heights[$0].value > top }
        anchor = index.map { .rowTop(rows[$0].id, offset: tops[$0] - top) } ?? .bottom
    }

    private func settle() {
        guard !needsArrange else { return }

        let bounds = contentView.bounds
        let isAtBottom = bounds.maxY >= contentHeight + contentInsets.bottom - 40
        if pin.isAtBottom != isAtBottom { pin.isAtBottom = isAtBottom }
        captureAnchor()

        let wasAtTop = isAtTop
        isAtTop = bounds.minY <= 40 - contentInsets.top
        if isAtTop, !wasAtTop, !isAtBottom { reachedTop() }
        #if DEBUG
        guard context.isShown else { return }

        ConversationProbe.scrollMetrics = ConversationScrollState.Viewport(offset: bounds.minY, content: contentHeight, container: bounds.height, bottomInset: contentInsets.bottom, isAtBottom: isAtBottom)
        ConversationProbe.visibleRows = cells.count
        let status = rows.last.flatMap { row in row.id == "status" ? cells[row.id] : nil }
        ConversationProbe.statusRowTop = status.flatMap { cell in window.map { $0.frame.height - cell.convert(cell.bounds, to: nil).maxY } }
        #endif
    }
}
