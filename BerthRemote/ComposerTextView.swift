import SwiftUI
import UIKit

final class PillAttachment: NSTextAttachment {
    let number: Int

    nonisolated init(number: Int) {
        self.number = number
        super.init(data: nil, ofType: nil)
    }

    override nonisolated init(data: Data?, ofType uti: String?) {
        number = 0
        super.init(data: data, ofType: uti)
    }

    required nonisolated init?(coder _: NSCoder) { nil }

    func refresh(font: UIFont, traits: UITraitCollection) {
        let label = "#\(number)" as NSString
        let caption = UIFont.preferredFont(forTextStyle: .caption1)
        let labelFont = UIFont(descriptor: caption.fontDescriptor.withSymbolicTraits(.traitBold) ?? caption.fontDescriptor, size: 0)
        let textSize = label.size(withAttributes: [.font: labelFont])
        let size = CGSize(width: ceil(textSize.width) + 14, height: ceil(textSize.height) + 4)
        let renderer = UIGraphicsImageRenderer(size: size, format: UIGraphicsImageRendererFormat(for: traits))
        let rendered = renderer.image { _ in
            traits.performAsCurrent {
                UIColor.label.withAlphaComponent(0.14).setFill()
                UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: size.height / 2).fill()
                label.draw(at: CGPoint(x: 7, y: 2), withAttributes: [.font: labelFont, .foregroundColor: UIColor.label])
            }
        }
        rendered.accessibilityLabel = String(localized: "Image #\(String(number))")
        image = rendered
        bounds = CGRect(x: 1, y: (font.capHeight - size.height) / 2, width: size.width + 2, height: size.height)
    }
}

extension NSAttributedString {
    var draftText: String {
        var text = ""
        enumerateAttributes(in: NSRange(location: 0, length: length)) { attributes, range, _ in
            if let pill = attributes[.attachment] as? PillAttachment {
                text += "[Image #\(pill.number)]"
            } else {
                text += string[Range(range, in: string)!].replacing("\u{FFFC}", with: "")
            }
        }
        return text
    }

    static func draft(_ text: String, font: UIFont, traits: UITraitCollection) -> NSAttributedString {
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.label]
        let result = NSMutableAttributedString()
        var rest = text[...]
        for match in text.matches(of: PromptTextPart.imageToken) {
            result.append(NSAttributedString(string: String(rest[..<match.range.lowerBound]), attributes: attributes))
            rest = rest[match.range.upperBound...]
            guard let number = Int(match.output.1) else { continue }

            let attachment = PillAttachment(number: number)
            attachment.refresh(font: font, traits: traits)
            let pill = NSMutableAttributedString(attachment: attachment)
            pill.addAttributes(attributes, range: NSRange(location: 0, length: pill.length))
            result.append(pill)
        }
        result.append(NSAttributedString(string: String(rest), attributes: attributes))
        return result
    }
}

final class ComposerUITextView: UITextView {
    var onKey: (UIKeyboardHIDUsage) -> Bool = { _ in false }
    var onDeleteAtStart: () -> Bool = { false }
    var onPasteImages: ([Data]) -> Void = { _ in }

    override init(frame: CGRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitPreferredContentSizeCategory.self]) { (view: Self, _: UITraitCollection) in
            view.refreshPills()
        }
    }

    required init?(coder _: NSCoder) { nil }

    func refreshPills() {
        guard let font else { return }

        attributedText.enumerateAttribute(.attachment, in: NSRange(location: 0, length: attributedText.length)) { value, _, _ in
            (value as? PillAttachment)?.refresh(font: font, traits: traitCollection)
        }
        let range = selectedRange
        attributedText = NSAttributedString(attributedString: attributedText)
        selectedRange = range
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let keys: [UIKeyboardHIDUsage] = [.keyboardUpArrow, .keyboardDownArrow, .keyboardTab, .keyboardReturnOrEnter, .keyboardEscape]
        let handled = presses.contains { press in
            guard let key = press.key, key.modifierFlags.isDisjoint(with: [.shift, .control, .alternate, .command]), keys.contains(key.keyCode) else { return false }

            return onKey(key.keyCode)
        }
        guard !handled else { return }

        super.pressesBegan(presses, with: event)
    }

    override func deleteBackward() {
        guard selectedRange == NSRange(location: 0, length: 0), onDeleteAtStart() else {
            super.deleteBackward()
            return
        }
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        action == #selector(paste(_:)) && UIPasteboard.general.hasImages || super.canPerformAction(action, withSender: sender)
    }

    override func paste(_: Any?) {
        let pasteboard = UIPasteboard.general
        guard let string = pasteboard.string else {
            onPasteImages((pasteboard.images ?? []).compactMap { $0.jpegData(compressionQuality: 0.9) })
            return
        }

        insertText(string)
    }

    override func copy(_: Any?) {
        UIPasteboard.general.string = attributedText.attributedSubstring(from: selectedRange).draftText
    }

    override func cut(_ sender: Any?) {
        copy(sender)
        deleteBackward()
    }
}

struct ComposerTextView: UIViewRepresentable {
    @Binding var text: String
    @Binding var selection: Range<Int>?
    @Binding var isFocused: Bool
    let isMonospaced: Bool
    let maxLines: Int
    let onKey: (UIKeyboardHIDUsage) -> Bool
    let onDeleteAtStart: () -> Bool
    let onPasteImages: ([Data]) -> Void
    let onOpenPill: (Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> ComposerUITextView {
        let view = ComposerUITextView()
        view.delegate = context.coordinator
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.adjustsFontForContentSizeCategory = true
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateUIView(_ view: ComposerUITextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        view.onKey = onKey
        view.onDeleteAtStart = onDeleteAtStart
        view.onPasteImages = onPasteImages
        let isEditable = context.environment.isEnabled
        if view.isEditable != isEditable { Task { @MainActor in view.isEditable = isEditable } }
        coordinator.isUpdating = true
        defer { coordinator.isUpdating = false }

        let body = UIFont.preferredFont(forTextStyle: .body)
        let font = isMonospaced ? UIFont.monospacedSystemFont(ofSize: body.pointSize, weight: .regular) : body
        let fontChanged = view.font != font
        if fontChanged {
            view.font = font
            view.typingAttributes = [.font: font, .foregroundColor: UIColor.label]
        }
        if fontChanged || (view.markedTextRange == nil && view.attributedText.draftText != text) {
            view.attributedText = .draft(text, font: font, traits: view.traitCollection)
        }
        if let selection, coordinator.offsets(in: view) != selection {
            view.selectedRange = coordinator.range(of: selection, in: view)
        }
        if isFocused != view.isFirstResponder {
            Task { @MainActor in
                let wantsFocus = coordinator.parent.isFocused
                guard wantsFocus != view.isFirstResponder else { return }

                _ = wantsFocus ? view.becomeFirstResponder() : view.resignFirstResponder()
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: ComposerUITextView, context _: Context) -> CGSize? {
        let width = proposal.width ?? 200
        let line = view.font?.lineHeight ?? 22
        let fitted = view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        return CGSize(width: width, height: ceil(min(max(fitted, line), line * CGFloat(maxLines))))
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: ComposerTextView
        var isUpdating = false

        init(_ parent: ComposerTextView) { self.parent = parent }

        func offsets(in view: UITextView) -> Range<Int> {
            let text: NSAttributedString = view.attributedText
            let start = text.attributedSubstring(from: NSRange(location: 0, length: view.selectedRange.location)).draftText.count
            let selected = text.attributedSubstring(from: view.selectedRange).draftText.count
            return start..<(start + selected)
        }

        func range(of offsets: Range<Int>, in view: UITextView) -> NSRange {
            let text = view.attributedText.draftText
            let font = view.font ?? .preferredFont(forTextStyle: .body)
            let start = NSAttributedString.draft(String(text.prefix(offsets.lowerBound)), font: font, traits: view.traitCollection).length
            let end = NSAttributedString.draft(String(text.prefix(offsets.upperBound)), font: font, traits: view.traitCollection).length
            return NSRange(location: start, length: end - start)
        }

        func textViewDidChange(_ view: UITextView) {
            guard !isUpdating else { return }

            parent.text = view.attributedText.draftText
            parent.selection = offsets(in: view)
        }

        func textViewDidChangeSelection(_ view: UITextView) {
            guard !isUpdating else { return }

            parent.selection = offsets(in: view)
        }

        func textViewDidBeginEditing(_: UITextView) { parent.isFocused = true }

        func textViewDidEndEditing(_: UITextView) { parent.isFocused = false }

        func textView(_: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
            guard case let .textAttachment(attachment) = textItem.content, let pill = attachment as? PillAttachment else { return defaultAction }

            return UIAction { [weak self] _ in self?.parent.onOpenPill(pill.number) }
        }
    }
}
