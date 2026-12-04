#if DEBUG
import AppKit
import BerthCore
import ObjectiveC

extension Snapshot {
    static func probeNavigation(window: NSWindow, model: ReviewModel) async {
        let keyWindow: @convention(block) (NSApplication) -> NSWindow? = { _ in window }
        method_setImplementation(class_getInstanceMethod(NSApplication.self, #selector(getter: NSApplication.keyWindow))!, imp_implementationWithBlock(keyWindow))
        window.identifier = NSUserInterfaceItemIdentifier("main-snapshot")

        func editor() -> ReviewTextView? {
            func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
            return descendants(window.contentView ?? NSView()).compactMap { $0 as? ReviewTextView }.last
        }

        func caret() -> String {
            guard let editor = editor(), let path = model.selectedDocument?.path else { return "none" }

            return "\(path) line \(editor.position(ofOffset: editor.selectedRange().location).line)"
        }

        func click(line: Int) async {
            guard let editor = editor() else { return print("navigation: no editor") }

            window.makeFirstResponder(editor)
            editor.setSelectedRange(NSRange(location: editor.offset(of: LanguageServerPosition(line: line, character: 0)), length: 0))
            try? await Task.sleep(for: .milliseconds(400))
            print("navigation: click line \(line) -> \(caret())")
        }

        func back(forward: Bool = false) async {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: forward ? [.command, .shift] : .command, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: forward ? "_" : "-", charactersIgnoringModifiers: "-", isARepeat: false, keyCode: 27) else { return }

            NSApp.sendEvent(event)
            try? await Task.sleep(for: .milliseconds(900))
            print("navigation: ⌘\(forward ? "⇧" : "")- -> \(caret())")
        }

        try? await Task.sleep(for: .seconds(2))
        guard let root = model.changes?.root, let first = model.selectedDocument?.path else { return print("navigation: FAIL no review") }

        let other = ["big.txt", "other.txt"].first { $0 != first } ?? "other.txt"
        let start = caret()
        print("navigation: start \(start)")
        await click(line: 10)
        await click(line: 200)
        let origin = LanguageServerPosition(line: 200, character: 0)
        model.goToDefinition(LanguageServerLocation(url: URL(filePath: root).appending(path: other), range: LanguageServerRange(start: LanguageServerPosition(line: 5, character: 0), end: LanguageServerPosition(line: 5, character: 3))), from: LanguageServerRange(start: origin, end: origin))
        try? await Task.sleep(for: .seconds(2))
        print("navigation: definition -> \(caret())")
        var results: [Bool] = []
        for expected in ["\(first) line 200", "\(first) line 10", start] {
            await back()
            results.append(caret() == expected)
            print("navigation: expected \(expected), \(results.last == true ? "ok" : "MISMATCH")")
        }
        await back(forward: true)
        results.append(caret() == "\(first) line 10")
        print("navigation: forward expected \(first) line 10, \(results.last == true ? "ok" : "MISMATCH")")
        await click(line: 100)
        await back(forward: true)
        results.append(caret() == "\(first) line 100")
        print("navigation: a jump after going back drops forward entries, \(results.last == true ? "ok" : "MISMATCH")")
        print("navigation: \(results.allSatisfy(\.self) ? "PASS" : "FAIL")")
    }
}
#endif
