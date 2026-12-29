import AppKit
import GhosttyTerminal

// AppKit picks a drag destination by registered types and ignores opacity, so a hidden tab stacked above the visible one would take the drop.
final class VisibleDropTerminalView: AppTerminalView {
    private lazy var dropTypes = registeredDraggedTypes
    private var isShownSurface = true

    override var canBecomeKeyView: Bool {
        isShownSurface && super.canBecomeKeyView
    }

    override func becomeFirstResponder() -> Bool {
        guard window is SeparateTabWindow || Store.shared.launcherMode == nil && Store.shared.sidebarSegment.itemKind == nil else { return false }
        guard !Store.shared.tabs.contains(where: { $0.terminal.attachedPlatformView === self && Store.shared.conversationModels[$0.id] != nil }) else {
            DispatchQueue.main.async { Store.shared.focusSelected() }
            return false
        }

        return super.becomeFirstResponder()
    }

    private var remote: RemoteSurface? {
        Store.shared.tabs.first { $0.terminal.attachedPlatformView === self }?.remote
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        remote?.pasteFiles(from: sender.draggingPasteboard, prefersImage: true) == true || super.performDragOperation(sender)
    }

    override func paste(_ sender: Any?) {
        if remote?.pasteFiles(from: .general) != true { super.paste(sender) }
    }

    override func keyDown(with event: NSEvent) {
        // Agents read an image from the clipboard on ⌃V, but theirs is the other Mac's clipboard.
        let isControlV = event.charactersIgnoringModifiers == "v" && event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .control
        if !isControlV || remote?.pasteFiles(from: .general) != true { super.keyDown(with: event) }
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .iBeam)
    }

    override func setSurfaceVisible(_ visible: Bool) {
        super.setSurfaceVisible(visible)
        isShownSurface = visible
        let types = dropTypes
        unregisterDraggedTypes()
        if visible { registerForDraggedTypes(types) }
    }
}
