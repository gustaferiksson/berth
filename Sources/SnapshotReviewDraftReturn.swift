#if DEBUG
import AppKit
import BerthCore

extension Snapshot {
    static func captureDraftReturn(window: NSWindow, model: ReviewModel, save: (String) -> Void) async {
        guard UserDefaults.standard.bool(forKey: "snapshotReviewDraftReturn"), let file = model.selectedDocument, let other = model.changes?.uncommitted.first(where: { $0.path != file.path })?.path else { return }

        func descendantViews(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendantViews) }
        let drafts = { descendantViews(window.contentView ?? NSView()).compactMap { $0 as? ReviewInlineComment }.filter(\.field.isEditable) }
        let right = descendantViews(window.contentView ?? NSView()).compactMap { $0 as? ReviewTextView }.last
        right?.gutter?.onSelect(right ?? ReviewTextView(), 1...1)
        try? await Task.sleep(for: .seconds(1))
        drafts().first?.field.insertText("half a thou", replacementRange: NSRange(location: 0, length: 0))
        try? await Task.sleep(for: .milliseconds(500))
        let before = drafts().first.map { "\($0.field.string) at \($0.field.selectedRange().location)" }
        save(".draft-typed.png")
        var results: [Bool] = []
        for round in 1...2 {
            model.open(model.workingDocument(other))
            try? await Task.sleep(for: .seconds(1))
            model.open(file)
            try? await Task.sleep(for: .seconds(1))
            let after = drafts().map { "\($0.field.string) at \($0.field.selectedRange().location)" }
            print("draft return \(round): before \(before ?? "none"), after \(after)")
            results.append(after == [before ?? ""])
            save(".draft-returned-\(round).png")
        }
        drafts().first?.field.onCancel()
        try? await Task.sleep(for: .milliseconds(500))
        model.open(model.workingDocument(other))
        try? await Task.sleep(for: .seconds(1))
        model.open(file)
        try? await Task.sleep(for: .seconds(1))
        print("draft return after cancel: \(drafts().count) open drafts, \(model.commentDrafts.count) stored")
        print("draft return \(results.allSatisfy(\.self) && drafts().isEmpty && model.commentDrafts.isEmpty ? "PASS" : "FAIL")")
    }
}
#endif
