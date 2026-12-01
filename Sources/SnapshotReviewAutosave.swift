#if DEBUG
import AppKit
import BerthCore

extension Snapshot {
    static func captureAutosave(window: NSWindow, model: ReviewModel, save: (String) -> Void) async {
        guard UserDefaults.standard.bool(forKey: "snapshotReviewAutosave"), let file = model.selectedDocument, let other = model.changes?.uncommitted.first(where: { $0.path != file.path })?.path else { return }

        func descendantViews(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendantViews) }
        let notes = { descendantViews(window.contentView ?? NSView()).compactMap { $0 as? ReviewInlineComment }.filter(\.field.isEditable) }
        let cards = { descendantViews(window.contentView ?? NSView()).compactMap { $0 as? ReviewInlineComment }.filter { !$0.field.isEditable && !$0.isHidden } }
        let sent = { ReviewComment.prompt(for: model.comments, branch: "feature", base: "main") }
        let right = descendantViews(window.contentView ?? NSView()).compactMap { $0 as? ReviewTextView }.last
        let pause = { (milliseconds: Int) in try? await Task.sleep(for: .milliseconds(milliseconds)) }
        let select = { (line: Int) in right?.gutter?.onSelect(right ?? ReviewTextView(), line...line) }
        var results: [Bool] = []

        select(1)
        await pause(1000)
        notes().first?.field.insertText("half a thou", replacementRange: NSRange(location: 0, length: 0))
        await pause(500)
        let included = sent().contains("half a thou")
        print("autosave typed, nothing pressed: \(model.comments.count) comments, send prompt includes the text \(included)")
        results.append(included)
        save(".autosave-typed.png")

        for round in 1...2 {
            model.open(model.workingDocument(other))
            await pause(1000)
            model.open(file)
            await pause(1000)
            let kept = cards().map(\.field.string) == ["half a thou"] && sent().contains("half a thou")
            print("autosave return \(round): cards \(cards().map(\.field.string)), comments \(model.comments.count)")
            results.append(kept)
            save(".autosave-returned-\(round).png")
        }

        select(2)
        await pause(1000)
        window.makeFirstResponder(nil)
        await pause(500)
        let blankGone = model.comments.count == 1 && notes().isEmpty
        print("autosave blank blur: \(model.comments.count) comments, \(notes().count) open boxes")
        results.append(blankGone)

        select(3)
        await pause(1000)
        notes().first?.field.insertText("tmp", replacementRange: NSRange(location: 0, length: 0))
        await pause(300)
        let created = model.comments.count == 2
        notes().first?.field.insertText("", replacementRange: NSRange(location: 0, length: 3))
        await pause(300)
        window.makeFirstResponder(nil)
        await pause(500)
        print("autosave cleared text: created \(created), then \(model.comments.count) comments, \(notes().count) open boxes")
        results.append(created && model.comments.count == 1 && notes().isEmpty)

        select(4)
        await pause(1000)
        notes().first?.field.insertText("drop me", replacementRange: NSRange(location: 0, length: 0))
        await pause(300)
        notes().first?.subviews.compactMap { $0 as? NSButton }.first { $0.toolTip == "Delete Comment" }?.performClick(nil)
        await pause(500)
        print("autosave delete: \(model.comments.count) comments, \(notes().count) open boxes")
        results.append(model.comments.count == 1 && notes().isEmpty)

        print("autosave \(results.allSatisfy(\.self) ? "PASS" : "FAIL") \(results)")
    }
}
#endif
