import AppKit
import SwiftUI

enum LauncherQueryKey {
    case up, down, tab, space, escape
    case submit(NSEvent.ModifierFlags)
}

struct LauncherQueryField: NSViewRepresentable {
    @Binding var text: String
    let prompt: String
    let onKey: (LauncherQueryKey) -> Bool

    func makeNSView(context: Context) -> LauncherQueryTextField {
        let field = LauncherQueryTextField()
        field.cell = LauncherQueryCell(textCell: text)
        field.isEditable = true
        field.isSelectable = true
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 22)
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: LauncherQueryTextField, context: Context) {
        context.coordinator.parent = self
        field.placeholderString = prompt
        if field.stringValue != text { field.stringValue = text }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView field: LauncherQueryTextField, context: Context) -> CGSize? {
        let height = context.coordinator.height ?? field.intrinsicContentSize.height
        context.coordinator.height = height
        return CGSize(width: proposal.replacingUnspecifiedDimensions().width, height: height)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: LauncherQueryField
        var height: CGFloat?

        init(parent: LauncherQueryField) {
            self.parent = parent
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }

            if parent.text.isEmpty, field.stringValue == " ", parent.onKey(.space) {
                field.stringValue = ""
                return
            }
            parent.text = field.stringValue
        }

        func control(_: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            let key: LauncherQueryKey? = switch selector {
            case #selector(NSResponder.moveUp(_:)): .up
            case #selector(NSResponder.moveDown(_:)): .down
            case #selector(NSResponder.insertTab(_:)): .tab
            case #selector(NSResponder.cancelOperation(_:)): .escape
            case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)): .submit((textView as? LauncherQueryEditor)?.modifiers ?? [])
            default: nil
            }
            return key.map(parent.onKey) ?? false
        }
    }
}

final class LauncherQueryTextField: NSTextField {
    private var responderObservation: NSKeyValueObservation?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        responderObservation = window?.observe(\.firstResponder) { [weak self] _, _ in
            MainActor.assumeIsolated {
                DispatchQueue.main.async { self?.holdFocus() }
            }
        }
        if window != nil {
            Store.shared.launcherField = self
        } else if Store.shared.launcherField === self {
            Store.shared.launcherField = nil
        }
        holdFocus()
    }

    func holdFocus() {
        guard let window, Store.shared.launcherField === self, Store.shared.launcherMode != nil, currentEditor() == nil else { return }

        window.makeFirstResponder(self)
        currentEditor()?.selectedRange = NSRange(location: stringValue.utf16.count, length: 0)
    }
}

private final class LauncherQueryCell: NSTextFieldCell {
    private let editor = LauncherQueryEditor()

    override func fieldEditor(for _: NSView) -> NSTextView? {
        editor.isFieldEditor = true
        return editor
    }
}

// The window can deliver keys without going through NSApp, so NSApp.currentEvent can't tell which modifiers held Return.
private final class LauncherQueryEditor: NSTextView {
    private(set) var modifiers: NSEvent.ModifierFlags = []

    override func keyDown(with event: NSEvent) {
        modifiers = event.modifierFlags.intersection([.command, .shift, .control, .option])
        super.keyDown(with: event)
    }
}
