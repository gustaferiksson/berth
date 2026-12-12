import AppKit
import BerthCore
import BerthUI
import os
import SwiftUI

let composerLog = Logger(subsystem: "dev.gustaf.berth", category: "composer")

struct ConversationComposerField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let font: NSFont
    let color: NSColor
    let hidesBang: Bool
    let rendersImageTags: Bool
    let focusRequest: Int
    let layoutWidth: CGFloat
    let measurement: Measurement
    let externalWrites: Int
    let slashPicker: ConversationSlashPicker?
    let filePicker: ConversationFilePicker?
    let shellCompleter: ConversationShellCompleter?
    let submit: () -> Void
    let attach: ([URL]) -> String
    let recall: () -> Bool
    let stop: () -> Void
    let leaveShell: () -> Void

    private static let maxLines = 8.0
    private static let fontMetrics = NSLayoutManager()

    final class Measurement {
        private struct Key: Equatable {
            let text: String
            let font: NSFont
            let width: CGFloat
            let rendersImageTags: Bool
        }

        weak var editor: ComposerTextView?
        var editorText: String?
        private var cached: (key: Key, height: CGFloat)?
        private let storage = NSTextStorage()
        private let container = NSTextContainer()
        private lazy var layout: NSLayoutManager = {
            let layout = NSLayoutManager()
            container.lineFragmentPadding = 0
            layout.addTextContainer(container)
            storage.addLayoutManager(layout)
            return layout
        }()

        func height(of text: String, font: NSFont, width: CGFloat, rendersImageTags: Bool) -> CGFloat {
            if let editor, editorText == text, editor.font == font, editor.rendersImageTags == rendersImageTags,
               editor.textContainer?.size.width == width, !editor.hasMarkedText() {
                return editor.measure(font: font).height
            }

            let key = Key(text: text, font: font, width: width, rendersImageTags: rendersImageTags)
            if let cached, cached.key == key { return cached.height }

            let size = NSSize(width: width, height: .greatestFiniteMagnitude)
            if container.size != size { container.size = size }
            storage.setAttributedString(ComposerTextView.attributed(text, font: font, color: .textColor, rendersImageTags: rendersImageTags, displayScale: editor?.window?.backingScaleFactor))
            let height = ConversationComposerField.measure(in: layout, text: text as NSString, font: font).height
            cached = (key, height)
            return height
        }
    }

    fileprivate static func measure(in layout: NSLayoutManager, text: NSString, font: NSFont) -> (used: CGFloat, height: CGFloat) {
        let lineHeight = ceil(fontMetrics.defaultLineHeight(for: font))
        guard text.length > 0, let container = layout.textContainers.first else { return (lineHeight, lineHeight) }

        layout.ensureLayout(for: container)
        let used = layout.usedRect(for: container).height
        return (used, min(max(ceil(used), lineHeight), lineHeight * maxLines))
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        // TextKit 2 swaps viewport fragment views per keystroke, which relayouts the whole SwiftUI window.
        let textView = ComposerTextView(usingTextLayoutManager: false)
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = []
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = false
        textView.writingToolsBehavior = .none
        textView.setAccessibilityLabel("Message")
        textView.registerForDraggedTypes([.fileURL])
        if let storage = textView.textStorage {
            NotificationCenter.default.addObserver(textView, selector: #selector(ComposerTextView.storageDidEdit), name: NSTextStorage.didProcessEditingNotification, object: storage)
        }

        let scrollView = ComposerScrollView()
        scrollView.documentView = textView
        // TextKit 1 sizes the view to one line before the clip view is flipped, leaving its origin at -lineHeight.
        textView.frame.origin = .zero
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.scrollerStyle = .overlay
        scrollView.autohidesScrollers = true
        scrollView.observeScrolling()
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? ComposerTextView else { return }

        context.coordinator.parent = self
        textView.isInShownConversation = context.environment.conversationIsShown
        let hasMarkedText = textView.hasMarkedText()
        if textView.placeholder != placeholder {
            textView.placeholder = placeholder
            textView.needsDisplay = true
        }
        if !hasMarkedText, textView.font != font {
            textView.font = font
            textView.needsDisplay = true
        }
        if !hasMarkedText, textView.textColor != color { textView.textColor = color }
        textView.insertionPointColor = color
        textView.onSubmit = submit
        textView.onAttach = attach
        textView.onRecall = recall
        textView.onStop = stop
        textView.onLeaveShell = leaveShell
        textView.hiddenPrefix = hidesBang ? "!" : ""
        let pickerChanged = textView.slashPicker !== slashPicker || textView.filePicker !== filePicker || textView.shellCompleter !== shellCompleter
        textView.slashPicker = slashPicker
        slashPicker?.field = textView
        textView.filePicker = filePicker
        filePicker?.field = textView
        textView.shellCompleter = shellCompleter
        shellCompleter?.field = textView
        let imageTagsChanged = textView.rendersImageTags != rendersImageTags
        let current = textView.draftText
        if externalWrites != context.coordinator.externalWrites {
            context.coordinator.externalWrites = externalWrites
            context.coordinator.emitted.removeAll()
        }
        if text == current { context.coordinator.emitted.removeAll() }
        let target = context.coordinator.emitted.contains(text) ? current : text
        let textChanged = !hasMarkedText && current != target
        let draftChanged = !hasMarkedText && (imageTagsChanged || textChanged)
        if draftChanged {
            let oldSelection = textView.selectedRange()
            let oldLength = textView.string.utf16.count
            context.coordinator.isUpdatingText = true
            defer { context.coordinator.isUpdatingText = false }
            textView.rendersImageTags = rendersImageTags
            context.coordinator.emitted.removeAll()
            let attributed = textView.attributed(target)
            let suffix = (textView.string as NSString).substring(from: NSMaxRange(oldSelection))
            let keepsCaret = oldSelection.length == 0 && !suffix.isEmpty && attributed.string.hasSuffix(suffix)
            textView.textStorage?.setAttributedString(attributed)
            if target.isEmpty { scrollView.contentView.scroll(to: .zero) }
            textView.setSelectedRange(NSRange(location: keepsCaret ? attributed.length - suffix.utf16.count : attributed.length, length: 0))
            composerLog.info("reset caret \(oldSelection.location, privacy: .public) to \(textView.selectedRange().location, privacy: .public), text length \(oldLength, privacy: .public) to \(attributed.length, privacy: .public), rendersImageTags changed \(imageTagsChanged, privacy: .public), text changed \(textChanged, privacy: .public)")
            textView.needsDisplay = true
        }
        measurement.editor = textView
        measurement.editorText = draftChanged ? target : current
        if pickerChanged || draftChanged {
            DispatchQueue.main.async { [weak textView] in
                guard let textView else { return }

                textView.refreshCompletions()
            }
        }
        guard focusRequest != context.coordinator.focusRequest else { return }

        context.coordinator.focusRequest = focusRequest
        DispatchQueue.main.async {
            guard Store.shared.launcherMode == nil, Store.shared.sidebarSegment.itemKind == nil else { return }

            textView.wantsFocus = true
            textView.takeFocusIfWanted()
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        guard let textView = nsView.documentView as? ComposerTextView else { return nil }

        let width = layoutWidth > 0 ? layoutWidth : proposal.width ?? 400
        if textView.frame.width != width { textView.frame.size.width = width }
        let containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        if textView.textContainer?.size != containerSize { textView.textContainer?.size = containerSize }
        let (used, height) = textView.measure(font: font)
        let heightChanged = context.coordinator.height != height
        context.coordinator.height = height
        if heightChanged, textView.selectedRange().location == textView.textStorage?.length {
            nsView.contentView.scroll(to: NSPoint(x: 0, y: max(0, used - height)))
        }
        return CGSize(width: proposal.width ?? width, height: min(height, proposal.height ?? height))
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ConversationComposerField
        var focusRequest = 0
        var externalWrites = 0
        var height: CGFloat = 0
        var isUpdatingText = false
        var emitted: [String] = []

        init(_ parent: ConversationComposerField) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard !isUpdatingText, let textView = notification.object as? ComposerTextView, !textView.hasMarkedText() else { return }

            let draft = textView.draftText
            emitted.append(draft)
            parent.measurement.editorText = draft
            parent.text = draft
            textView.refreshCompletions()
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !isUpdatingText, let textView = notification.object as? ComposerTextView else { return }

            textView.refreshCompletions()
        }
    }
}

final class ComposerScrollView: NSScrollView {
    private static let fadeLength: CGFloat = 14

    private let fade = CAGradientLayer()

    func observeScrolling() {
        wantsLayer = true
        fade.startPoint = CGPoint(x: 0.5, y: 0)
        fade.endPoint = CGPoint(x: 0.5, y: 1)
        layer?.mask = fade
        contentView.postsBoundsChangedNotifications = true
        documentView?.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(updateFade), name: NSView.boundsDidChangeNotification, object: contentView)
        NotificationCenter.default.addObserver(self, selector: #selector(updateFade), name: NSView.frameDidChangeNotification, object: documentView)
    }

    override func layout() {
        super.layout()
        updateFade()
    }

    @objc private func updateFade() {
        guard let documentView, bounds.height > 0 else { return }

        let clip = contentView.bounds
        let hiddenAbove = max(0, clip.minY)
        let hiddenBelow = max(0, documentView.frame.height - clip.maxY)
        let length = min(Self.fadeLength, bounds.height / 2)
        let top = 1 - min(1, hiddenAbove / length)
        let bottom = 1 - min(1, hiddenBelow / length)
        let share = length / bounds.height
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = bounds
        fade.colors = [top, 1, 1, bottom].map { NSColor.black.withAlphaComponent($0).cgColor }
        fade.locations = [0, share, 1 - share, 1].map { NSNumber(value: $0) }
        CATransaction.commit()
    }
}

private final nonisolated class ComposerImageAttachment: NSTextAttachment {
    let token: String

    @MainActor
    init?(token: String, number: Int, scale: CGFloat, displayScale: CGFloat) {
        let tag = ConversationImageTag(number: number, scale: scale)
        guard let image = tag.image(displayScale: displayScale) else { return nil }

        self.token = token
        super.init(data: nil, ofType: nil)
        self.image = image
        bounds = NSRect(origin: NSPoint(x: 0, y: tag.baselineOffset), size: image.size)
    }

    required init?(coder _: NSCoder) {
        nil
    }
}

final class ComposerTextView: NSTextView {
    private static let attachmentCharacter = "\u{FFFC}"

    var placeholder = ""
    var onSubmit: () -> Void = {}
    var onAttach: ([URL]) -> String = { _ in "" }
    var onRecall: () -> Bool = { false }
    var onStop: () -> Void = {}
    var onLeaveShell: () -> Void = {}
    var hiddenPrefix = ""
    var rendersImageTags = true
    weak var slashPicker: ConversationSlashPicker?
    weak var filePicker: ConversationFilePicker?
    weak var shellCompleter: ConversationShellCompleter?

    private var measured: (size: CGSize?, font: NSFont, used: CGFloat, height: CGFloat)?
    private var cachedCompletions: [Character: (location: Int, completion: (query: String, replacementRange: NSRange)?)] = [:]
    private var isHandlingKey = false
    // A focus request can land before a remounted composer joins its window.
    var wantsFocus = false
    private lazy var dropTypes = registeredDraggedTypes
    // AppKit picks a drag destination by registered types and ignores opacity, so a hidden conversation stacked above would take the drop.
    var isInShownConversation = true {
        didSet {
            guard isInShownConversation != oldValue else { return }

            let types = dropTypes
            unregisterDraggedTypes()
            if isInShownConversation { registerForDraggedTypes(types) } else { DispatchQueue.main.async { [weak self] in self?.resignIfHidden() } }
        }
    }

    private func resignIfHidden() {
        guard !isInShownConversation, let window, window.firstResponder === self else { return }

        window.makeFirstResponder(nil)
    }

    override var canBecomeKeyView: Bool {
        isInShownConversation && super.canBecomeKeyView
    }

    override func becomeFirstResponder() -> Bool {
        guard isInShownConversation else { return false }
        guard Store.shared.launcherMode == nil, Store.shared.sidebarSegment.itemKind == nil else {
            Store.shared.launcherFocusRequests += 1
            return false
        }

        return super.becomeFirstResponder()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        takeFocusIfWanted()
    }

    func takeFocusIfWanted() {
        guard wantsFocus, let window else { return }

        wantsFocus = false
        window.makeFirstResponder(self)
    }

    @objc func storageDidEdit(_ notification: Notification) {
        measured = nil
        if let storage = notification.object as? NSTextStorage, storage.editedMask.contains(.editedCharacters) {
            cachedCompletions = [:]
        }
    }

    func measure(font: NSFont) -> (used: CGFloat, height: CGFloat) {
        let size = textContainer?.size
        if let measured, measured.size == size, measured.font == font {
            return (measured.used, measured.height)
        }
        guard let layoutManager else { return (0, 0) }

        let (used, height) = ConversationComposerField.measure(in: layoutManager, text: textStorage?.mutableString ?? string as NSString, font: font)
        measured = (size, font, used, height)
        return (used, height)
    }

    var draftText: String {
        guard let textStorage else { return string }

        return plainText(in: textStorage, range: NSRange(location: 0, length: textStorage.length))
    }

    private func plainText(in attributed: NSAttributedString, range: NSRange) -> String {
        let text = attributed.string as NSString
        var result = ""
        attributed.enumerateAttribute(.attachment, in: range) { attachment, run, _ in
            let value = text.substring(with: run)
            result += (attachment as? ComposerImageAttachment).map { value.replacing(Self.attachmentCharacter, with: $0.token) } ?? value
        }
        return result
    }

    func attributed(_ text: String) -> NSAttributedString {
        let font = font ?? .systemFont(ofSize: NSFont.systemFontSize)
        return Self.attributed(text, font: font, color: textColor ?? .textColor, rendersImageTags: rendersImageTags, displayScale: window?.backingScaleFactor)
    }

    static func attributed(_ text: String, font: NSFont, color: NSColor, rendersImageTags: Bool, displayScale: CGFloat? = nil) -> NSAttributedString {
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        guard rendersImageTags else { return NSAttributedString(string: text, attributes: attributes) }

        let scale = font.pointSize / NSFont.systemFontSize
        let displayScale = displayScale ?? NSScreen.main?.backingScaleFactor ?? 2
        let result = NSMutableAttributedString()
        var start = text.startIndex
        for match in text.matches(of: PromptTextPart.imageToken) {
            guard let number = Int(match.output.1),
                  let attachment = ComposerImageAttachment(token: String(match.output.0), number: number, scale: scale, displayScale: displayScale) else { continue }

            result.append(NSAttributedString(string: String(text[start..<match.range.lowerBound]), attributes: attributes))
            result.append(NSAttributedString(attachment: attachment, attributes: attributes))
            start = match.range.upperBound
        }
        result.append(NSAttributedString(string: String(text[start...]), attributes: attributes))
        return result
    }

    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }

    override func writeSelection(to pasteboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard type == .string, let textStorage else { return false }

        let ranges = selectedRanges.map(\.rangeValue).filter { $0.length > 0 }
        guard !ranges.isEmpty else { return false }

        return pasteboard.setString(ranges.map { plainText(in: textStorage, range: $0) }.joined(separator: "\n"), forType: .string)
    }

    override func readSelection(from pasteboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard type == .string, rendersImageTags, !hasMarkedText(), selectedRanges.count == 1, let text = pasteboard.string(forType: type), text.contains("[Image #") else { return super.readSelection(from: pasteboard, type: type) }

        let replacement = attributed(text)
        guard replacement.containsAttachments(in: NSRange(location: 0, length: replacement.length)) else { return super.readSelection(from: pasteboard, type: type) }

        insertText(replacement, replacementRange: selectedRange())
        return true
    }

    var slashCompletion: (query: String, replacementRange: NSRange)? { completion(trigger: "/") }

    var fileCompletion: (query: String, replacementRange: NSRange)? { completion(trigger: "@") }

    private func completion(trigger: Character) -> (query: String, replacementRange: NSRange)? {
        let selection = selectedRange()
        guard !hasMarkedText(), selection.length == 0 else { return nil }

        if let cached = cachedCompletions[trigger], cached.location == selection.location { return cached.completion }

        guard let text = textStorage?.mutableString, selection.location <= text.length else { return nil }

        let lineRange = text.lineRange(for: selection)
        let relativeSelection = NSRange(location: selection.location - lineRange.location, length: 0)
        cachedCompletions[trigger] = (selection.location, nil)
        guard relativeSelection.location > 0 else { return nil }

        let line = text.substring(with: lineRange).replacing(Self.attachmentCharacter, with: "\t")
        guard let caret = Range(relativeSelection, in: line)?.lowerBound,
              let token = SlashToken.find(in: line, caret: caret, trigger: trigger) else { return nil }

        let range = NSRange(token.replacing, in: line)
        let completion = (query: token.query, replacementRange: NSRange(location: lineRange.location + range.location, length: range.length))
        cachedCompletions[trigger] = (selection.location, completion)
        return completion
    }

    private func updatePickers() {
        slashPicker?.update(query: slashCompletion?.query)
        filePicker?.update(query: fileCompletion?.query)
    }

    func refreshCompletions() {
        if !isHandlingKey { updatePickers() }
        guard let shellCompleter, !hasMarkedText(), selectedRange().length == 0 else { return }

        shellCompleter.update(draft: hiddenPrefix + string, caret: selectedRange().location + hiddenPrefix.utf16.count)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !hasMarkedText(), let font else { return }

        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.placeholderTextColor]
        placeholder.draw(at: NSPoint(x: textContainerOrigin.x + (textContainer?.lineFragmentPadding ?? 0), y: textContainerOrigin.y), withAttributes: attributes)
    }

    override func scrollRangeToVisible(_ range: NSRange) {
        guard let scrollView = enclosingScrollView, let font, NSMaxRange(range) == textStorage?.length else { return super.scrollRangeToVisible(range) }

        let used = measure(font: font).used
        let clip = scrollView.contentView
        clip.scroll(to: NSPoint(x: 0, y: max(0, used - clip.bounds.height)))
        scrollView.reflectScrolledClipView(clip)
    }

    override func deleteBackward(_ sender: Any?) {
        guard !hasMarkedText(), !hiddenPrefix.isEmpty, selectedRange() == NSRange(location: 0, length: 0) else { return super.deleteBackward(sender) }

        onLeaveShell()
    }

    override func didChangeText() {
        super.didChangeText()
        needsDisplay = true
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        refreshCompletions()
        needsDisplay = true
    }

    override func unmarkText() {
        super.unmarkText()
        refreshCompletions()
        needsDisplay = true
    }

    override func keyDown(with event: NSEvent) {
        guard !hasMarkedText() else { return super.keyDown(with: event) }

        if event.keyCode == 8, event.modifierFlags.intersection([.shift, .option, .command, .control]) == .control { return onStop() }

        let isUnmodified = event.modifierFlags.isDisjoint(with: [.shift, .option, .command, .control])
        let isReturn = event.keyCode == 36 || event.keyCode == 76
        let submits = isReturn && event.modifierFlags.isDisjoint(with: [.shift, .option])
        let navigatesPicker = isUnmodified && [125, 126, 53].contains(event.keyCode)
        let acceptsPicker = submits || isUnmodified && event.keyCode == 48
        isHandlingKey = true
        defer {
            isHandlingKey = false
            updatePickers()
        }
        if navigatesPicker || acceptsPicker {
            updatePickers()
            for picker in [slashPicker, filePicker] as [(any ConversationCompletionPicker)?] {
                guard let picker else { continue }

                if navigatesPicker {
                    if event.keyCode == 126, picker.move(by: -1) { return }
                    if event.keyCode == 125, picker.move(by: 1) { return }
                    if event.keyCode == 53, picker.dismiss() { return }
                }
                if acceptsPicker, picker.accept() { return }
            }
        }
        if let shellCompleter, shellCompleter.isShowing, isUnmodified {
            if event.keyCode == 126, shellCompleter.move(by: -1) { return }
            if event.keyCode == 125, shellCompleter.move(by: 1) { return }
            if event.keyCode == 53, shellCompleter.dismiss() { return }
            if submits, shellCompleter.accept() { return }
            if event.keyCode == 48 {
                _ = shellCompleter.accept()
                return
            }
        }
        if event.keyCode == 126, isUnmodified, string.isEmpty, onRecall() { return }
        guard isReturn else { return super.keyDown(with: event) }

        if submits {
            onSubmit()
        } else {
            insertNewlineIgnoringFieldEditor(nil)
        }
    }

    override func paste(_ sender: Any?) {
        let pasteboard = NSPasteboard.general
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            return insertTokens(for: urls)
        }
        guard pasteboard.string(forType: .string) == nil, let image = NSImage(pasteboard: pasteboard), let png = NSBitmapImageRep(data: image.tiffRepresentation ?? Data())?.representation(using: .png, properties: [:]) else { return pasteAsPlainText(sender) }

        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appending(path: Bundle.main.bundleIdentifier ?? "Berth")
            .appending(path: "ConversationAttachments/\(UUID().uuidString)")
        let file = folder.appending(path: "Pasted Image.png")
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil, (try? png.write(to: file)) != nil else { return }

        insertTokens(for: [file])
    }

    func insertTokens(for urls: [URL]) {
        let tokens = onAttach(urls)
        guard !tokens.isEmpty else { return }

        let caret = selectedRange().location
        let needsSpace = caret > 0 && !(string as NSString).substring(with: NSRange(location: caret - 1, length: 1)).allSatisfy(\.isWhitespace)
        insertText(attributed((needsSpace ? " " : "") + tokens + " "), replacementRange: selectedRange())
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        fileURLs(in: sender).isEmpty ? super.draggingEntered(sender) : .copy
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let urls = fileURLs(in: sender)
        guard !urls.isEmpty else { return super.performDragOperation(sender) }

        insertTokens(for: urls)
        return true
    }

    private func fileURLs(in sender: any NSDraggingInfo) -> [URL] {
        sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }
}

struct ConversationDropTarget: NSViewRepresentable {
    @Binding var isTargeted: Bool
    let drop: ([URL]) -> Void

    func makeNSView(context _: Context) -> DropView {
        DropView()
    }

    func updateNSView(_ view: DropView, context: Context) {
        view.onTarget = { isTargeted = $0 }
        view.onDrop = drop
        let isShown = context.environment.conversationIsShown
        guard view.registeredDraggedTypes.isEmpty == isShown else { return }

        if isShown { view.registerForDraggedTypes([.fileURL]) } else { view.unregisterDraggedTypes() }
    }

    final class DropView: NSView {
        var onTarget: (Bool) -> Void = { _ in }
        var onDrop: ([URL]) -> Void = { _ in }

        override func hitTest(_: NSPoint) -> NSView? { nil }

        override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
            guard !files(in: sender).isEmpty else { return [] }

            onTarget(true)
            return .copy
        }

        override func draggingExited(_: (any NSDraggingInfo)?) {
            onTarget(false)
        }

        override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
            onTarget(false)
            let urls = files(in: sender)
            guard !urls.isEmpty else { return false }

            onDrop(urls)
            return true
        }

        private func files(in sender: any NSDraggingInfo) -> [URL] {
            sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        }
    }
}
