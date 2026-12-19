import BerthCore
import BerthUI
import os
import SwiftUI

struct ReviewDiffPane: View {
    let path: String
    let compare: ReviewCompare?
    let contents: ReviewContents
    let editor: ReviewTextView?
    @Binding var draft: String?
    @Binding var comments: [ReviewComment]
    let threads: [ReviewThread]
    @Binding var replyDrafts: [String: String]
    @Binding var collapse: ReviewCommentCollapse
    let isWritingPullRequest: Bool
    let style: ReviewStyle
    let blameHead: String?
    let marks: [ControlReviewMark]
    let dismissMark: (ControlReviewMark) -> Void
    let clearMarks: () -> Void
    let loadBlame: () async -> ReviewBlameSnapshot?
    let language: ReviewLanguage?
    let reveal: LanguageServerRange?
    let revealLine: (line: Int, side: ReviewComment.Side)?
    let isUnified: Bool
    let takesFocus: Bool
    let changeStep: Int?
    let onRevealed: () -> Void
    let onLineRevealed: () -> Void
    let onChangeStepped: () -> Void
    let editsComment: String?
    let onEditing: () -> Void
    let onDefinition: (LanguageServerLocation, LanguageServerRange) -> Void
    let onCaret: (LanguageServerPosition, Bool) -> Void
    let onReply: (String, String) async -> Bool
    let onSendThread: (ReviewThread) -> Void
    let onSendComment: ((ReviewComment) -> Void)?
    let onSendAll: () -> Void
    let workingText: () -> String?
    let markdown: ReviewMarkdownContext?
    @AppStorage(ReviewStyle.showsMinimapKey) private var showsMinimap = true
    @AppStorage(ReviewStyle.showsBlameKey) private var showsBlame = true
    @AppStorage(ReviewStyle.wrapsLinesKey) private var wrapsLines = false
    @AppStorage(LanguageServerEntry.storageKey) private var configuredServers = ""
    @AppStorage("reviewSplitRatio") private var splitRatio = 0.5
    @State private var analysis: ReviewDiffAnalysis?
    @State private var blame: (path: String, source: String, snapshot: ReviewBlameSnapshot?)?

    var body: some View {
        if let unavailable = [contents.original, contents.modified].compactMap(\.self).first(where: { if case .text = $0 { false } else { true } }) {
            ContentUnavailableView {
                Label(unavailable == .binary ? "Binary File" : "Too Large to Show", systemImage: "doc")
            } description: {
                if case let .tooLarge(bytes) = unavailable { Text(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let markdown, case let .text(loaded)? = contents.modified {
            ReviewMarkdownView(text: draft ?? loaded, path: path, context: markdown, style: style)
        } else {
            let original = if case let .text(text)? = contents.original { text } else { "" }
            let loaded = if case let .text(text)? = contents.modified { text } else { "" }
            let modified = draft ?? loaded
            let isCommit = if case .commit? = compare { true } else { false }
            let language = isCommit || contents.modified == nil ? nil : language
            ReviewDiffViews(
                path: path,
                compare: compare,
                editor: editor,
                original: original,
                modified: modified,
                isOriginalAbsent: contents.original == nil,
                isModifiedAbsent: contents.modified == nil,
                analysis: analysis,
                style: style,
                blame: showsBlame && blame?.path == path && blame?.source == loaded ? blame?.snapshot : nil,
                marks: marks,
                dismissMark: dismissMark,
                clearMarks: clearMarks,
                showsMinimap: showsMinimap,
                wrapsLines: wrapsLines,
                comments: $comments,
                threads: threads,
                replyDrafts: $replyDrafts,
                collapse: $collapse,
                isWritingPullRequest: isWritingPullRequest,
                language: language,
                diagnostics: editor == nil && compare == .committed ? [] : language?.diagnostics(for: path) ?? [],
                reveal: reveal,
                revealLine: revealLine,
                isUnified: isUnified,
                splitRatio: splitRatio,
                takesFocus: takesFocus,
                changeStep: changeStep,
                onRevealed: onRevealed,
                onLineRevealed: onLineRevealed,
                onChangeStepped: onChangeStepped,
                editsComment: editsComment,
                onEditing: onEditing,
                onDefinition: onDefinition,
                onCaret: onCaret,
                onReply: onReply,
                onSendThread: onSendThread,
                onSendComment: onSendComment,
                onSendAll: onSendAll,
                workingText: workingText,
                onEdit: { draft = $0 == loaded ? nil : $0 },
                onSplit: { splitRatio = $0 }
            )
            .task(id: showsBlame ? [path, blameHead ?? "", loaded] : nil) {
                guard showsBlame else { return }

                let snapshot = await loadBlame()
                guard !Task.isCancelled else { return }

                blame = (path, loaded, snapshot)
            }
            .task(id: [original, modified, configuredServers]) {
                if analysis != nil { try? await Task.sleep(for: .milliseconds(300)) }
                guard !Task.isCancelled else { return }

                let base = compare == nil ? modified : original
                let computed = await Task.detached { ReviewDiffAnalysis(original: original, modified: modified, base: base, path: path) }.value
                guard !Task.isCancelled else { return }

                analysis = computed
                if let language, let text = editor == nil && compare == .committed ? workingText() : modified { await language.sync(path, text: text) }
            }
            .onChange(of: language == nil) {
                Task { if let language, let text = editor == nil && compare == .committed ? workingText() : modified { await language.sync(path, text: text) } }
            }
        }
    }
}

nonisolated struct ReviewDiffAnalysis: Sendable {
    let id = UUID()
    let original: String
    let modified: String
    let diff: ReviewDiff
    let originalRuns: [CodeHighlighter.Span]
    let modifiedRuns: [CodeHighlighter.Span]

    init(original: String, modified: String, base: String, path: String) {
        self.original = original
        self.modified = modified
        diff = ReviewDiff(original: base, modified: modified)
        originalRuns = Self.runs(CodeHighlighter.spans(in: original, language: path), length: original.utf16.count)
        modifiedRuns = Self.runs(CodeHighlighter.spans(in: modified, language: path), length: modified.utf16.count)
    }

    static func runs(_ spans: [CodeHighlighter.Span], length: Int) -> [CodeHighlighter.Span] {
        var owners = [Int32](repeating: -1, count: length)
        for (index, span) in spans.enumerated() where span.range.location < length {
            for offset in span.range.location..<min(NSMaxRange(span.range), length) { owners[offset] = Int32(index) }
        }

        var runs: [CodeHighlighter.Span] = []
        var start = 0
        for offset in 0...length where offset == length || owners[offset] != owners[start] {
            if start < length, owners[start] >= 0 { runs.append(CodeHighlighter.Span(range: NSRange(location: start, length: offset - start), capture: spans[Int(owners[start])].capture)) }
            start = offset
        }
        return runs
    }
}

private let reviewCardLog = Logger(subsystem: "dev.gustaf.berth", category: "review-cards")
private let reviewLog = Logger(subsystem: "dev.gustaf.berth", category: "review")

private struct ReviewDiffViews: NSViewRepresentable {
    let path: String
    let compare: ReviewCompare?
    let editor: ReviewTextView?
    let original: String
    let modified: String
    let isOriginalAbsent: Bool
    let isModifiedAbsent: Bool
    let analysis: ReviewDiffAnalysis?
    let style: ReviewStyle
    let blame: ReviewBlameSnapshot?
    let marks: [ControlReviewMark]
    let dismissMark: (ControlReviewMark) -> Void
    let clearMarks: () -> Void
    let showsMinimap: Bool
    let wrapsLines: Bool
    @Binding var comments: [ReviewComment]
    let threads: [ReviewThread]
    @Binding var replyDrafts: [String: String]
    @Binding var collapse: ReviewCommentCollapse
    let isWritingPullRequest: Bool
    let language: ReviewLanguage?
    let diagnostics: [LanguageServerDiagnostic]
    let reveal: LanguageServerRange?
    let revealLine: (line: Int, side: ReviewComment.Side)?
    let isUnified: Bool
    let splitRatio: Double
    let takesFocus: Bool
    let changeStep: Int?
    let onRevealed: () -> Void
    let onLineRevealed: () -> Void
    let onChangeStepped: () -> Void
    let editsComment: String?
    let onEditing: () -> Void
    let onDefinition: (LanguageServerLocation, LanguageServerRange) -> Void
    let onCaret: (LanguageServerPosition, Bool) -> Void
    let onReply: (String, String) async -> Bool
    let onSendThread: (ReviewThread) -> Void
    let onSendComment: ((ReviewComment) -> Void)?
    let onSendAll: () -> Void
    let workingText: () -> String?
    let onEdit: (String) -> Void
    let onSplit: (Double) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(right: editor ?? ReviewTextView(usingTextLayoutManager: true))
    }

    func makeNSView(context: Context) -> NSStackView {
        let coordinator = context.coordinator
        let rightPane = NSStackView(views: coordinator.makeSide(coordinator.right))
        coordinator.makeSide(coordinator.left).forEach(coordinator.leftPane.addArrangedSubview)
        for pane in [coordinator.leftPane, rightPane] {
            pane.spacing = 0
            coordinator.split.addSubview(pane)
        }
        let stack = NSStackView(views: [coordinator.split, coordinator.minimap, coordinator.ruler])
        stack.spacing = 0
        coordinator.minimap.original = coordinator.left
        coordinator.minimap.modified = coordinator.right
        coordinator.ruler.original = coordinator.left
        coordinator.ruler.modified = coordinator.right
        for view in [coordinator.minimap, coordinator.ruler] {
            view.clipsToBounds = true
            view.setContentHuggingPriority(.required, for: .horizontal)
            view.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        return stack
    }

    func updateNSView(_ stack: NSStackView, context: Context) {
        stack.appearance = NSAppearance(named: style.isDark ? .darkAqua : .aqua)
        context.coordinator.update(self)
    }

    static func dismantleNSView(_: NSStackView, coordinator: Coordinator) {
        coordinator.cards.values.forEach { $0.removeFromSuperview() }
        for (id, card) in coordinator.threadCards {
            reviewCardLog.info("remove on dismantle thread \(id) card \(card.hash) x \(card.frame.minX) width \(card.frame.width)")
            card.removeFromSuperview()
        }
        [coordinator.draft?.view, coordinator.peek?.view].compactMap(\.self).forEach { $0.removeFromSuperview() }
        coordinator.isDismantled = true
        coordinator.wrapTask?.cancel()
        coordinator.cards = [:]
        coordinator.threadCards = [:]
        guard coordinator.right.delegate === coordinator else { return }

        coordinator.right.selectedLines = nil
        coordinator.right.unifiedOriginal = nil
        coordinator.right.minimumWidth = 0
        coordinator.right.reserved = [:]
        coordinator.right.wrapsLines = false
        coordinator.right.resetWrap()
        coordinator.right.fitWrapWidth()
        coordinator.right.blame = nil
        coordinator.right.marks = []
        coordinator.right.dismissHover()
        coordinator.right.onHover = nil
        coordinator.right.onDefinition = nil
        coordinator.right.onReferences = nil
        coordinator.right.onComplete = nil
        coordinator.right.onResolveCompletion = nil
        coordinator.right.onCodeActions = nil
        coordinator.right.onPerformCodeAction = nil
        coordinator.right.dismissCompletion()
        coordinator.right.focusesInWindow = false
    }

    final class Coordinator: NSObject, NSTextViewDelegate, NSSplitViewDelegate {
        let left = ReviewTextView(usingTextLayoutManager: true)
        let right: ReviewTextView
        let split = ReviewSplitView()
        let leftPane = NSStackView()
        let minimap = ReviewMinimap()
        let ruler = ReviewOverviewRuler()
        private var parent: ReviewDiffViews?
        private var loadedOriginal: String?
        private var loadedModified: String?
        private var applied: ReviewDiffAnalysis?
        private var lastLength = 0
        private var reportsCaret = true
        private var hasCurrentLines: Bool { right.side.map { $0.lineCount == right.lineStarts.count } ?? true }
        var isDismantled = false
        var wrapTask: Task<Void, Never>?
        var cards: [String: ReviewInlineComment] = [:]
        var threadCards: [String: ReviewThreadCard] = [:]
        var draft: (view: ReviewInlineComment, numbered: ReviewTextView, line: Int, editing: String?, replyingTo: String?)?
        var peek: (view: ReviewReferencesPeek, numbered: ReviewTextView, line: Int)?

        init(right: ReviewTextView) {
            self.right = right
            loadedModified = right.string
            lastLength = right.textStorage?.length ?? 0
            super.init()
            split.isVertical = true
            split.dividerStyle = .thin
            split.delegate = self
            split.onDrag = { [weak self] ratio in self?.parent?.onSplit(ratio) }
        }

        func makeSide(_ textView: ReviewTextView) -> [NSView] {
            let scrollView = OverlayScrollView()
            let gutter = ReviewGutter()
            textView.kind = textView === left ? .original : .modified
            textView.delegate = self
            textView.textContentStorage?.delegate = textView
            if let manager = textView.textLayoutManager, !(manager is ReviewTextLayoutManager) { object_setClass(manager, ReviewTextLayoutManager.self) }
            textView.onLayoutComplete = { [weak self] in
                self?.fitWidths()
                self?.documentsDidResize()
            }
            textView.isEditable = false
            textView.isRichText = false
            textView.usesRuler = false
            textView.allowsUndo = true
            textView.usesFindBar = true
            textView.isIncrementalSearchingEnabled = true
            textView.isAutomaticQuoteSubstitutionEnabled = false
            textView.isAutomaticDashSubstitutionEnabled = false
            textView.isAutomaticTextReplacementEnabled = false
            textView.isAutomaticSpellingCorrectionEnabled = false
            if textView.isContinuousSpellCheckingEnabled { textView.isContinuousSpellCheckingEnabled = false }
            textView.isAutomaticTextCompletionEnabled = false
            textView.writingToolsBehavior = .none
            textView.isHorizontallyResizable = true
            textView.isVerticallyResizable = true
            textView.autoresizingMask = [.width]
            textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
            textView.textContainer?.widthTracksTextView = false
            textView.textContainer?.containerSize = textView.maxSize
            // TextKit 2 puts the container origin at -lineFragmentPadding, and NSTextView's end-of-live-resize re-anchor then scrolls x by the padding.
            textView.textContainer?.lineFragmentPadding = 0

            scrollView.documentView = textView
            scrollView.scrollerStyle = .overlay
            scrollView.hasHorizontalScroller = true
            scrollView.autohidesScrollers = true
            scrollView.findBarPosition = .belowContent
            scrollView.contentView.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(clipViewDidScroll), name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
            NotificationCenter.default.addObserver(self, selector: #selector(clipViewDidResize), name: NSView.frameDidChangeNotification, object: scrollView.contentView)

            gutter.textView = textView
            gutter.clipsToBounds = true
            gutter.setContentHuggingPriority(.required, for: .horizontal)
            gutter.setContentCompressionResistancePriority(.required, for: .horizontal)
            textView.gutter = gutter
            gutter.onSelect = { [weak self] textView, lines in self?.comment(on: textView, lines: lines) }
            return [gutter, scrollView]
        }

        func update(_ view: ReviewDiffViews) {
            let isSplitChanged = view.isUnified != parent?.isUnified || view.splitRatio != parent?.splitRatio
            parent = view
            if isSplitChanged {
                if view.isUnified { leftPane.removeFromSuperview() } else if leftPane.superview == nil { split.addSubview(leftPane, positioned: .below, relativeTo: nil) }
                split.resizeSubviews(withOldSize: split.frame.size)
            }
            minimap.isHidden = !view.showsMinimap
            right.isEditable = !view.isModifiedAbsent && view.editor != nil
            left.isAbsent = view.isOriginalAbsent
            right.isAbsent = view.isModifiedAbsent

            let isStyleChanged = view.style != left.style
            let isOriginalChanged = view.original != loadedOriginal
            let isModifiedChanged = view.modified != loadedModified
            let isModeChanged = view.isUnified != (right.unifiedOriginal != nil)
            let isWrapChanged = view.wrapsLines != right.wrapsLines
            if isOriginalChanged {
                loadedOriginal = view.original
                left.string = view.original
                left.side = nil
                left.syntaxRuns = []
                applied = nil
            }
            if isOriginalChanged || isModifiedChanged { closePeek() }
            if isModifiedChanged {
                loadedModified = view.modified
                right.replaceContents(with: view.modified)
                right.side = nil
                right.syntaxRuns = []
                right.history.removeAllActions()
                applied = nil
            }

            let clip = right.enclosingScrollView?.contentView.bounds.minY ?? 0
            let anchor = isModeChanged || isWrapChanged ? right.line(atY: clip).flatMap { line in right.side.flatMap { $0.rows.indices.contains(line) ? (line: line, offset: clip - right.top(ofRow: $0.rows[line])) : nil } } : nil
            right.unifiedOriginal = view.isUnified ? left : nil
            left.wrapsLines = view.wrapsLines
            right.wrapsLines = view.wrapsLines
            let analysis = view.analysis.flatMap { $0.id != applied?.id && $0.original == loadedOriginal && $0.modified == loadedModified ? $0 : nil }
            if let analysis {
                applied = analysis
                left.syntaxRuns = analysis.originalRuns
                right.syntaxRuns = analysis.modifiedRuns
            }
            if let applied, analysis != nil || isModeChanged {
                left.side = view.isUnified ? applied.diff.unifiedOriginal : applied.diff.original
                right.side = view.isUnified ? applied.diff.unifiedModified : applied.diff.modified
            }
            if isStyleChanged {
                left.style = view.style
                right.style = view.style
                for inline in Array(cards.values) + [draft?.view].compactMap(\.self) { inline.apply(view.style) }
                for card in threadCards.values { card.apply(view.style) }
            }
            if isStyleChanged || isOriginalChanged || isModifiedChanged || isModeChanged || isWrapChanged || analysis != nil {
                reload()
            }
            if isWrapChanged, view.wrapsLines {
                for clip in [left, right].compactMap({ $0.enclosingScrollView?.contentView }) { clip.scroll(to: NSPoint(x: 0, y: clip.bounds.minY)) }
            }
            layoutInline()
            if let anchor, let rows = right.side?.rows, rows.indices.contains(anchor.line) {
                right.scrollVertically(to: right.top(ofRow: rows[anchor.line]) + anchor.offset)
            }

            right.diagnostics = view.diagnostics
            right.blame = view.blame
            right.marks = view.marks
            right.onDismissMark = view.dismissMark
            right.onClearMarks = view.clearMarks
            ruler.needsDisplay = true
            if view.takesFocus { right.focusesInWindow = true }
            for textView in [left, right] {
                textView.onHover = view.language == nil ? nil : { [weak self, weak textView] offset in
                    guard let textView else { return nil }

                    return await self?.hover(in: textView, at: offset)
                }
                textView.onDefinition = view.language == nil ? nil : { [weak self, weak textView] offset in
                    if let textView { self?.definition(in: textView, at: offset) }
                }
                textView.onReferences = view.language == nil ? nil : { [weak self, weak textView] offset in
                    if let textView { self?.references(in: textView, at: offset) }
                }
            }
            right.onComplete = view.language == nil ? nil : { [weak self] offset, typed in await self?.complete(at: offset, typed: typed) }
            right.onResolveCompletion = view.language == nil ? nil : { [weak self] item in await self?.resolveCompletion(item) }
            right.onCodeActions = view.language == nil ? nil : { [weak self] range, diagnostics in await self?.codeActions(in: range, diagnostics: diagnostics) ?? [] }
            right.onPerformCodeAction = view.language == nil ? nil : { [weak self] action in
                guard let language = self?.parent?.language else { return }

                Task { await language.perform(action) }
            }
            if let reveal = view.reveal, applied?.modified == loadedModified {
                reportsCaret = false
                right.reveal(NSRange(location: right.offset(of: reveal.start), length: max(right.offset(of: reveal.end) - right.offset(of: reveal.start), 0)))
                Task { view.onRevealed() }
            }
            if reportsCaret, applied != nil, hasCurrentLines {
                reportsCaret = false
                view.onCaret(right.position(ofOffset: right.selectedRange().location), true)
            }
            if let reveal = view.revealLine, applied != nil {
                let numbered = reveal.side == .original ? left : right
                let owner = view.isUnified ? right : numbered
                if reveal.line > 0, !numbered.isAbsent, let rows = numbered.side?.rows, rows.indices.contains(reveal.line - 1) {
                    owner.scrollVertically(to: owner.top(ofRow: rows[reveal.line - 1]) - owner.rowHeight)
                }
                Task { view.onLineRevealed() }
            }
            if let step = view.changeStep, applied != nil {
                right.goToChange(by: step)
                Task { view.onChangeStepped() }
            }
            if let id = view.editsComment, applied != nil, let card = cards[id] {
                if !card.isHidden { edit(id) }
                Task { view.onEditing() }
            }
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? ReviewTextView, textView === right else { return }

            loadedModified = textView.string
            wrapTask?.cancel()
            if textView.wrapsLines, textView.side?.lineCount == textView.lineStarts.count { realign() }
            closePeek()
            parent?.onEdit(textView.string)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            if let textView = notification.object as? ReviewTextView, textView === right, hasCurrentLines {
                let length = textView.textStorage?.length ?? 0
                parent?.onCaret(textView.position(ofOffset: textView.selectedRange().location), length != lastLength)
                lastLength = length
            }
            (notification.object as? ReviewTextView)?.selectionDidChange { [weak self] in
                self?.ruler.needsDisplay = true
                self?.minimap.needsDisplay = true
            }
        }

        func undoManager(for _: NSTextView) -> UndoManager? {
            right.history
        }

        @objc private func clipViewDidScroll(_ notification: Notification) {
            left.layOutVisible()
            right.layOutVisible()
            left.dismissHover()
            right.dismissHover()
            left.gutter?.needsDisplay = true
            right.gutter?.needsDisplay = true
            minimap.needsDisplay = true
            ruler.needsDisplay = true
            layoutInline()
            guard let source = notification.object as? NSClipView, let target = [left, right].compactMap(\.enclosingScrollView).first(where: { $0.contentView !== source }), target.contentView.bounds.minY != source.bounds.minY else { return }

            target.contentView.scroll(to: NSPoint(x: target.contentView.bounds.minX, y: source.bounds.minY))
            target.reflectScrolledClipView(target.contentView)
        }

        func splitView(_ splitView: NSSplitView, resizeSubviewsWithOldSize _: NSSize) {
            let available = splitView.bounds.width - splitView.dividerThickness
            guard splitView.subviews.count == 2, available > 0 else { return splitView.adjustSubviews() }

            let minimum = min(200, available / 2)
            let position = min(max((parent?.splitRatio ?? 0.5) * available, minimum), available - minimum).rounded()
            let height = splitView.bounds.height
            splitView.subviews[0].frame = NSRect(x: 0, y: 0, width: position, height: height)
            splitView.subviews[1].frame = NSRect(x: position + splitView.dividerThickness, y: 0, width: available - position, height: height)
        }

        func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt _: Int) -> CGFloat {
            max(proposedMinimumPosition, min(200, (splitView.bounds.width - splitView.dividerThickness) / 2))
        }

        func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt _: Int) -> CGFloat {
            let available = splitView.bounds.width - splitView.dividerThickness
            return min(proposedMaximumPosition, available - min(200, available / 2))
        }

        @objc private func clipViewDidResize(_ notification: Notification) {
            guard let clip = notification.object as? NSClipView, let view = clip.documentView as? ReviewTextView else { return }

            if view.wrapsLines {
                wrapTask?.cancel()
                wrapTask = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(100))
                    guard let self, !Task.isCancelled else { return }

                    let sides = right.unifiedOriginal == nil ? [left, right] : [right]
                    for side in sides { side.fitWrapWidth() }
                    guard sides.contains(where: \.needsWrapAlignment) else { return }

                    for side in sides {
                        await side.prepareWrapLayout()
                    }
                    guard !Task.isCancelled else { return }

                    realign()
                    layoutInline()
                }
            }
            view.layOutVisible()
            minimap.needsDisplay = true
            ruler.needsDisplay = true
            layoutInline()
        }

        private func realign() {
            guard right.wrapsLines else { return }

            let isUnified = right.unifiedOriginal != nil
            let original = isUnified ? [:] : left.measureWraps()
            let modified = right.measureWraps()
            let aligned = original.merging(modified, uniquingKeysWith: max)
            if !isUnified { left.align(to: aligned, wraps: original) }
            right.align(to: aligned, wraps: modified)
            documentsDidResize()
        }

        private func reload() {
            wrapTask?.cancel()
            left.resetWrap()
            right.resetWrap()
            left.refresh()
            right.refresh()
            fitWidths()
            right.needsDisplay = true
            right.gutter?.needsDisplay = true
            realign()
            documentsDidResize()
        }

        private func fitWidths() {
            right.minimumWidth = right.unifiedOriginal == nil || right.wrapsLines ? 0 : left.documentSize.width
            right.setFrameSize(NSSize(width: right.documentSize.width, height: right.frame.height))
        }

        private func documentsDidResize() {
            for (textView, partner) in [(left, right), (right, left)] where textView.isAbsent {
                textView.minimumHeight = partner.documentSize.height
                textView.setFrameSize(NSSize(width: textView.frame.width, height: textView.minSize.height))
            }
            minimap.invalidate()
            ruler.needsDisplay = true
        }

        private func setCollapsed(_ isCollapsed: Bool, for id: String) {
            reviewLog.info("comment \(id, privacy: .public) \(isCollapsed ? "collapsed" : "expanded", privacy: .public) on coordinator \(self.hash)")
            parent?.collapse.overrides[id] = isCollapsed
            layoutInline()
        }

        private func layoutInline() {
            guard let parent else { return }
            guard !isDismantled, right.delegate === self else { return reviewLog.info("layoutInline skipped on coordinator \(self.hash), its text view now belongs to another") }

            let known = Set(cards.values.map(ObjectIdentifier.init) + [draft?.view].compactMap { $0.map(ObjectIdentifier.init) })
            for owner in [left, right] {
                for orphan in owner.subviews.compactMap({ $0 as? ReviewInlineComment }) where !known.contains(ObjectIdentifier(orphan)) {
                    reviewLog.info("orphan comment card \(orphan.hash) removed on coordinator \(self.hash)")
                    orphan.removeFromSuperview()
                }
            }

            let comments = parent.comments.filter { $0.path == parent.path && $0.compare == parent.compare }
            for (id, card) in cards where !comments.contains(where: { $0.id == id }) {
                reviewLog.info("comment card \(id, privacy: .public) removed on coordinator \(self.hash)")
                card.removeFromSuperview()
                cards[id] = nil
                if draft?.editing == id {
                    draft?.view.removeFromSuperview()
                    draft = nil
                }
            }
            let isUnified = right.unifiedOriginal != nil
            var placed: [(view: NSView, owner: ReviewTextView, row: Int)] = []
            for comment in comments {
                let numbered = comment.side == .original ? left : right
                let owner = isUnified ? right : numbered
                let numbers = comment.endLine > comment.line ? "Lines \(comment.line)–\(comment.endLine)" : "Line \(comment.line)"
                let card = cards[comment.id] ?? ReviewInlineComment(title: comment.side == .original ? "Removed \(numbers)" : numbers, text: comment.text, kind: .card(
                    onEdit: { [weak self] in self?.edit(comment.id) },
                    onDelete: { [weak self] in self?.parent?.comments.removeAll { $0.id == comment.id } },
                    onToggle: { [weak self] isCollapsed in self?.setCollapsed(isCollapsed, for: comment.id) }
                ), style: owner.style)
                cards[comment.id] = card
                card.isCollapsed = parent.collapse.isCollapsed(comment.id, default: false)
                if card.field.string != comment.text { card.field.string = comment.text }
                card.onSendToPullRequest = parent.isWritingPullRequest ? nil : parent.onSendComment.map { send in { send(comment) } }
                let view = draft.flatMap { $0.editing == comment.id ? $0.view : nil } ?? card
                card.isHidden = view !== card
                if view.superview !== owner {
                    reviewLog.info("comment card \(comment.id, privacy: .public) added on coordinator \(self.hash), collapsed \(card.isCollapsed)")
                    owner.addSubview(view)
                }
                let rows = numbered.side?.rows ?? []
                view.isHidden = !rows.indices.contains(comment.endLine - 1)
                if !view.isHidden { placed.append((view, owner, rows[comment.endLine - 1])) }
            }
            let threadIDs = Set(parent.threads.map(\.id))
            for (id, card) in threadCards where !threadIDs.contains(id) {
                reviewCardLog.info("remove gone thread \(id) card \(card.hash) x \(card.frame.minX) width \(card.frame.width)")
                card.removeFromSuperview()
                threadCards[id] = nil
            }
            for thread in parent.threads {
                let numbered = thread.side == .original ? left : right
                let owner = isUnified ? right : numbered
                let previous = threadCards[thread.id]
                guard let line = thread.line, line > 0, !numbered.isAbsent, let rows = numbered.side?.rows, rows.indices.contains(line - 1) else {
                    if let previous { reviewCardLog.info("remove unplaceable thread \(thread.id) card \(previous.hash) x \(previous.frame.minX) width \(previous.frame.width)") }
                    previous?.removeFromSuperview()
                    continue
                }

                let isExpanded = !parent.collapse.isCollapsed(thread.id, default: thread.isResolved)
                let card: ReviewThreadCard
                if let previous, previous.thread == thread {
                    card = previous
                    card.isExpanded = isExpanded
                } else {
                    if let previous { reviewCardLog.info("remove replaced thread \(thread.id) card \(previous.hash) x \(previous.frame.minX) width \(previous.frame.width)") }
                    previous?.removeFromSuperview()
                    card = ReviewThreadCard(thread: thread, style: owner.style, isExpanded: isExpanded, onReply: { [weak self] in
                        self?.reply(to: thread)
                    }, onSend: { [weak self] in self?.parent?.onSendThread(thread) }, onToggle: { [weak self] isExpanded in self?.setCollapsed(!isExpanded, for: thread.id) })
                    threadCards[thread.id] = card
                    reviewCardLog.info("create thread \(thread.id) card \(card.hash)")
                }
                card.replyButton.isEnabled = !parent.isWritingPullRequest
                if card.superview !== owner { owner.addSubview(card) }
                placed.append((card, owner, rows[line - 1]))
                if card.isExpanded, let draft, draft.replyingTo == thread.id {
                    if draft.view.superview !== owner { owner.addSubview(draft.view) }
                    draft.view.isHidden = false
                    placed.append((draft.view, owner, rows[line - 1]))
                }
            }
            if let draft, draft.replyingTo != nil, !placed.contains(where: { $0.view === draft.view }) { draft.view.isHidden = true }
            if let draft, draft.editing == nil, draft.replyingTo == nil, let rows = draft.numbered.side?.rows, rows.indices.contains(draft.line) {
                let owner = isUnified ? right : draft.numbered
                if draft.view.superview !== owner { owner.addSubview(draft.view) }
                placed.append((draft.view, owner, rows[draft.line]))
            }
            if let peek, let rows = peek.numbered.side?.rows, rows.indices.contains(peek.line) {
                let owner = isUnified ? right : peek.numbered
                if peek.view.superview !== owner { owner.addSubview(peek.view) }
                placed.append((peek.view, owner, rows[peek.line]))
            }

            let inset: CGFloat = 6
            let indent = right.textContainerInset.width
            let widths = placed.map { max(($0.owner.enclosingScrollView?.contentView.bounds.width ?? 0) - indent - 2 * inset, 120) }
            let heights = zip(placed, widths).map { item, width in
                if let card = item.view as? ReviewInlineComment { return card.fittingHeight(forWidth: width) }
                if let card = item.view as? ReviewThreadCard { return card.fittingHeight(forWidth: width) }
                return width < ReviewReferencesPeek.stackedBelowWidth ? ReviewReferencesPeek.stackedHeight : ReviewReferencesPeek.height
            }
            var reserved: [Int: CGFloat] = [:]
            for (item, height) in zip(placed, heights) { reserved[item.row, default: 0] += height + inset * 2 }
            reserved = reserved.mapValues { $0.rounded(.up) }
            reviewLog.info("layoutInline coordinator \(self.hash), cards in text view \(self.right.subviews.count { $0 is ReviewInlineComment }), placed \(placed.count), reserved \(reserved.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" }, privacy: .public), unified \(isUnified)")
            if reserved != right.reserved {
                left.reserved = reserved
                right.reserved = reserved
                documentsDidResize()
            }

            var stacked: [Int: CGFloat] = [:]
            for ((item, height), width) in zip(zip(placed, heights), widths) {
                let top = item.owner.top(ofRow: item.row + 1) - reserved[item.row, default: 0] + stacked[item.row, default: 0] + inset
                stacked[item.row, default: 0] += height + inset * 2
                let frame = NSRect(x: item.owner.visibleRect.minX + indent, y: top, width: width, height: height)
                if let card = item.view as? ReviewThreadCard, card.frame != frame {
                    reviewCardLog.info("move thread \(card.thread.id) card \(card.hash) x \(card.frame.minX) -> \(frame.minX) width \(card.frame.width) -> \(frame.width)")
                }
                item.view.frame = frame
            }
        }

        private func comment(on textView: ReviewTextView, lines: ClosedRange<Int>) {
            guard let parent, parent.compare?.isHistorical != true, parent.editor != nil || parent.compare != nil, let rows = textView.side?.rows, rows.indices.contains(lines.upperBound) else { return }

            let isRemoval = textView === left && lines.contains { left.side?.changedLines.contains($0) == true }
            let numbered = textView === left && !isRemoval ? right : textView
            let owner = right.unifiedOriginal != nil ? right : numbered
            let numberedRows = numbered.side?.rows ?? []
            let first = numbered === textView ? lines.lowerBound : numberedRows.partitioningIndex { $0 >= rows[lines.lowerBound] }
            let last = numbered === textView ? lines.upperBound : numberedRows.partitioningIndex { $0 >= rows[lines.upperBound] }
            let source = (isRemoval ? loadedOriginal : loadedModified) ?? ""
            let texts = source.split(separator: "\n", omittingEmptySubsequences: false).dropFirst(first).prefix(last - first + 1)
            let snippet = texts.map { isRemoval ? "-\($0)" : String($0) }.joined(separator: "\n")
            let numbers = last > first ? "Lines \(first + 1)–\(last + 1)" : "Line \(first + 1)"

            let selected = (left.selectedLines, right.selectedLines)
            closeDraft()
            (left.selectedLines, right.selectedLines) = selected
            let other = textView === left ? right : left
            other.selectedLines = nil
            other.needsDisplay = true
            let pending = ReviewComment(id: UUID().uuidString, path: parent.path, line: first + 1, endLine: last + 1, text: "", snippet: snippet, side: isRemoval ? .original : .modified, compare: parent.compare)
            openNote(on: numbered, owner: owner, title: isRemoval ? "Removed \(numbers)" : numbers, comment: pending, isStored: false)
        }

        private func edit(_ id: String) {
            guard let comment = parent?.comments.first(where: { $0.id == id }), let card = cards[id] else { return }

            closeDraft()
            let numbered = comment.side == .original ? left : right
            openNote(on: numbered, owner: right.unifiedOriginal != nil ? right : numbered, title: card.header.stringValue, comment: comment, isStored: true)
        }

        private func openNote(on numbered: ReviewTextView, owner: ReviewTextView, title: String, comment: ReviewComment, isStored: Bool) {
            let view = ReviewInlineComment(title: title, text: comment.text, kind: .note(
                onChange: { [weak self] text in self?.store(note: text, for: comment) },
                onDone: { [weak self] in self?.closeDraft() },
                onSend: { [weak self] in
                    self?.closeDraft()
                    self?.parent?.onSendAll()
                },
                onDelete: { [weak self] in
                    self?.closeDraft()
                    self?.parent?.comments.removeAll { $0.id == comment.id }
                }
            ), style: owner.style)
            draft = (view, numbered, comment.endLine - 1, isStored ? comment.id : nil, nil)
            layoutInline()
            owner.window?.makeFirstResponder(view.field)
            owner.scrollToVisible(NSRect(x: owner.visibleRect.minX, y: view.frame.minY, width: 1, height: view.frame.height))
        }

        private func store(note text: String, for comment: ReviewComment) {
            guard let parent else { return }

            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let index = parent.comments.firstIndex { $0.id == comment.id }
            if let index, !trimmed.isEmpty {
                parent.comments[index].text = trimmed
            } else if let index {
                draft?.editing = nil
                parent.comments.remove(at: index)
            } else if !trimmed.isEmpty {
                var stored = comment
                stored.text = trimmed
                draft?.editing = comment.id
                parent.comments.append(stored)
            }
            layoutInline()
        }

        private func reply(to thread: ReviewThread) {
            guard let parent, let line = thread.line, let owner = threadCards[thread.id]?.superview as? ReviewTextView else { return }

            if draft?.replyingTo == thread.id, let view = draft?.view {
                owner.window?.makeFirstResponder(view.field)
                return
            }

            closeDraft()
            let view = ReviewInlineComment(title: "Reply to Review Thread", text: parent.replyDrafts[thread.id] ?? "", kind: .draft(
                onAdd: { [weak self] text in
                    guard !text.isEmpty, let parent = self?.parent, !parent.isWritingPullRequest, let composer = self?.draft?.view else { return }

                    composer.isSubmitting = true
                    Task { [weak self] in
                        let sent = await parent.onReply(thread.id, text)
                        composer.isSubmitting = false
                        if sent, self?.draft?.view === composer { self?.closeDraft() }
                    }
                },
                onCancel: { [weak self] in
                    self?.parent?.replyDrafts[thread.id] = nil
                    self?.closeDraft()
                },
                onResize: { [weak self] in
                    guard let self, let draft, draft.replyingTo == thread.id else { return }

                    self.parent?.replyDrafts[thread.id] = draft.view.field.string
                    layoutInline()
                }
            ), style: owner.style)
            draft = (view, thread.side == .original ? left : right, line - 1, nil, thread.id)
            layoutInline()
            owner.window?.makeFirstResponder(view.field)
            owner.scrollToVisible(NSRect(x: owner.visibleRect.minX, y: view.frame.minY, width: 1, height: view.frame.height))
        }

        private func closeDraft() {
            guard let draft else { return }

            self.draft = nil
            if let window = draft.view.window, window.firstResponder === draft.view.field { window.makeFirstResponder(draft.view.superview) }
            draft.view.removeFromSuperview()
            for textView in [left, right] {
                textView.selectedLines = nil
                textView.needsDisplay = true
                textView.gutter?.needsDisplay = true
            }
            layoutInline()
        }
    }
}

final class ReviewSplitView: NSSplitView {
    var onDrag: (Double) -> Void = { _ in }
    var resetRatio = 0.5

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2, hitTest(superview?.convert(event.locationInWindow, from: nil) ?? .zero) === self {
            onDrag(resetRatio)
            return
        }

        let frame = subviews[0].frame
        super.mouseDown(with: event)
        guard subviews[0].frame != frame else { return }

        onDrag(isVertical ? subviews[0].frame.width / (bounds.width - dividerThickness) : subviews[0].frame.height / (bounds.height - dividerThickness))
    }
}

extension ReviewDiffViews.Coordinator {
    private struct Question {
        let language: ReviewLanguage
        let path: String
        let working: String
        let base: ReviewLanguageBase?
        let position: LanguageServerPosition
        let diff: ReviewDiff?
    }

    private func question(_ textView: ReviewTextView, at offset: Int) async -> Question? {
        guard let parent, let language = parent.language, let working = parent.editor == nil && parent.compare == .committed ? parent.workingText() : right.string else { return nil }

        let source = textView.string
        let position = textView.position(ofOffset: offset)
        guard source != working else { return Question(language: language, path: parent.path, working: working, base: nil, position: position, diff: nil) }

        let diff = await Task.detached { ReviewDiff(original: source, modified: working) }.value
        let line = workingLine(of: position.line, in: diff)
        return Question(language: language, path: parent.path, working: working, base: line == nil ? language.base(of: parent.path, text: source) : nil, position: LanguageServerPosition(line: line ?? position.line, character: position.character), diff: diff)
    }

    private func workingLine(of line: Int, in diff: ReviewDiff) -> Int? {
        guard diff.original.rows.indices.contains(line), !diff.original.changedLines.contains(line) else { return nil }

        let row = diff.original.rows[line]
        let mapped = diff.modified.rows.partitioningIndex { $0 >= row }
        return diff.modified.rows.indices.contains(mapped) && diff.modified.rows[mapped] == row ? mapped : nil
    }

    private func landing(of location: LanguageServerLocation, for question: Question) -> (location: LanguageServerLocation, isBase: Bool) {
        guard let base = question.base, location.url.lastPathComponent == base.url.lastPathComponent else { return (location, false) }
        guard let diff = question.diff, let line = workingLine(of: location.range.start.line, in: diff) else { return (location, true) }

        let range = LanguageServerRange(start: LanguageServerPosition(line: line, character: location.range.start.character), end: LanguageServerPosition(line: location.range.end.line - location.range.start.line + line, character: location.range.end.character))
        return (LanguageServerLocation(url: URL(filePath: question.language.root).appending(path: question.path), range: range), false)
    }

    func hover(in textView: ReviewTextView, at offset: Int) async -> String? {
        guard let question = await question(textView, at: offset) else { return nil }

        return await question.language.hover(question.path, text: question.working, base: question.base, at: question.position)
    }

    func complete(at offset: Int, typed: String?) async -> LanguageServerCompletionList? {
        guard let parent, let language = parent.language, right.isEditable else { return nil }

        return await language.completions(parent.path, text: right.string, at: right.position(ofOffset: offset), typed: typed)
    }

    func resolveCompletion(_ item: LanguageServerCompletionItem) async -> LanguageServerCompletionItem? {
        guard let parent, let language = parent.language, right.isEditable else { return nil }

        return await language.resolveCompletion(parent.path, text: right.string, item: item)
    }

    func codeActions(in range: LanguageServerRange, diagnostics: [LanguageServerDiagnostic]) async -> [ReviewLanguage.CodeAction] {
        guard let parent, let language = parent.language, right.isEditable else { return [] }

        return await language.codeActions(parent.path, text: right.string, range: range, diagnostics: diagnostics)
    }

    func definition(in textView: ReviewTextView, at offset: Int) {
        Task {
            guard let question = await question(textView, at: offset), let location = await question.language.definition(question.path, text: question.working, base: question.base, at: question.position) else { return }

            let asked = question.base?.url ?? URL(filePath: question.language.root).appending(path: question.path)
            let range = location.range
            if location.url.resolvingSymlinksInPath().path == asked.resolvingSymlinksInPath().path, range.start.line == question.position.line, (range.start.character...max(range.end.character, range.start.character)).contains(question.position.character) {
                return await showReferences(question, in: textView, at: offset)
            }
            let landing = landing(of: location, for: question)
            if landing.isBase { return revealBase(landing.location.range, in: textView) }
            let selection = textView === right ? NSRange(location: offset, length: 0) : right.selectedRange()
            let origin = LanguageServerRange(start: right.position(ofOffset: selection.location), end: right.position(ofOffset: NSMaxRange(selection)))
            parent?.onDefinition(landing.location, origin)
        }
    }

    func references(in textView: ReviewTextView, at offset: Int) {
        Task {
            guard let question = await question(textView, at: offset) else { return }

            await showReferences(question, in: textView, at: offset)
        }
    }

    private func showReferences(_ question: Question, in textView: ReviewTextView, at offset: Int) async {
        guard let locations = await question.language.references(question.path, text: question.working, base: question.base, at: question.position) else { return }

        let selection = textView === right ? NSRange(location: offset, length: 0) : right.selectedRange()
        let origin = LanguageServerRange(start: right.position(ofOffset: selection.location), end: right.position(ofOffset: NSMaxRange(selection)))
        let root = URL(filePath: question.language.root).resolvingSymlinksInPath().path + "/"
        var texts = [question.path: question.working]
        var references: [ReviewReference] = []
        for location in locations {
            let landing = landing(of: location, for: question)
            if landing.isBase {
                references.append(ReviewReference(path: question.path, location: landing.location, text: question.base?.text ?? "", isBase: true))
                continue
            }
            guard !location.url.lastPathComponent.hasPrefix(".berth-") else { continue }

            let file = landing.location.url.resolvingSymlinksInPath().path
            let path = file.hasPrefix(root) ? String(file.dropFirst(root.count)) : file
            if texts[path] == nil { texts[path] = await Task.detached { try? String(contentsOfFile: file, encoding: .utf8) }.value }
            references.append(ReviewReference(path: path, location: landing.location, text: texts[path] ?? "", isBase: false))
        }

        closePeek()
        let view = ReviewReferencesPeek(references: references, current: question.path, style: right.style, onOpen: { [weak self, weak textView] reference in
            self?.closePeek()
            if reference.isBase {
                textView.map { self?.revealBase(reference.location.range, in: $0) }
            } else {
                self?.parent?.onDefinition(reference.location, origin)
            }
        }, onClose: { [weak self] in self?.closePeek() })
        peek = (view, textView, textView.position(ofOffset: offset).line)
        layoutInline()
        let owner = right.unifiedOriginal != nil ? right : textView
        owner.scrollToVisible(NSRect(x: owner.visibleRect.minX, y: view.frame.minY - owner.rowHeight, width: 1, height: view.frame.height + owner.rowHeight * 2))
        owner.window?.makeFirstResponder(view.list)
    }

    private func revealBase(_ range: LanguageServerRange, in textView: ReviewTextView) {
        guard right.unifiedOriginal === textView, let rows = textView.side?.rows, rows.indices.contains(range.start.line) else {
            return textView.reveal(NSRange(location: textView.offset(of: range.start), length: max(textView.offset(of: range.end) - textView.offset(of: range.start), 0)))
        }

        right.scrollVertically(to: right.top(ofRow: rows[range.start.line]) - right.visibleRect.height / 3)
    }

    func closePeek() {
        guard let peek else { return }

        if let window = peek.view.window, let responder = window.firstResponder as? NSView, responder.isDescendant(of: peek.view) { window.makeFirstResponder(peek.view.superview) }
        peek.view.removeFromSuperview()
        self.peek = nil
        layoutInline()
    }
}

private final class OverlayScrollView: NSScrollView {
    override var scrollerStyle: NSScroller.Style {
        get { super.scrollerStyle }
        set { super.scrollerStyle = .overlay }
    }
}
