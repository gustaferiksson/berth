#if DEBUG
import AppKit
import BerthCore

extension Snapshot {
    static func captureCommentReturn(store: Store, window: NSWindow, model: ReviewModel, save: (String) -> Void, report: (String) -> Void) async {
        guard let mode = UserDefaults.standard.string(forKey: "snapshotReviewCommentReturn"), let file = model.selectedDocument, let other = model.changes?.uncommitted.first(where: { $0.path != file.path })?.path else { return }

        func descendantViews(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendantViews) }
        let cards = { descendantViews(window.contentView ?? NSView()).compactMap { $0 as? ReviewInlineComment }.filter { !$0.field.isEditable && !$0.isHidden } }
        var counts: [Int] = []
        let state = { (label: String) in
            counts.append(descendantViews(window.contentView ?? NSView()).compactMap { $0 as? ReviewTextView }.flatMap(\.subviews).count { $0 is ReviewInlineComment })
            print("comment return \(label): cards in text views \(counts[counts.count - 1])")
            let reserved = descendantViews(window.contentView ?? NSView()).compactMap { $0 as? ReviewTextView }.map(\.reserved)
            print("comment return \(label): all \(descendantViews(window.contentView ?? NSView()).compactMap { $0 as? ReviewInlineComment }.map { "\($0.isHidden ? "hidden " : "")\($0.frame) card \($0.hash % 1000) in \($0.superview.map { $0.hash % 1000 } ?? 0)" }), cards \(cards().map { "\($0.frame) collapsed \($0.isCollapsed) field hidden \($0.field.isHidden)" }), reserved \(reserved)")
        }
        let steps: [(label: String, leaves: Bool, toggles: Bool)] = [("start", false, false), ("collapse-without-leaving", false, true), ("expand-without-leaving", false, true), ("returned", true, false), ("returned-2", true, false), ("returned-3", true, false), ("returned-4", true, false), ("collapse-after-return", false, true), ("expand-after-return", false, true), ("collapse-again", false, true)]
        for (label, leaves, toggles) in steps {
            if leaves, mode == "close" {
                store.closeDiff()
                try? await Task.sleep(for: .seconds(1))
                model.open(file)
                try? await Task.sleep(for: .seconds(1))
            } else if leaves, mode == "hide" {
                AppAction.hideChanges.perform(on: store)
                try? await Task.sleep(for: .seconds(1))
                AppAction.showChanges.perform(on: store)
                try? await Task.sleep(for: .seconds(1))
            } else if leaves, mode == "tab", let tab = store.selectedTabID {
                store.openShell(cwd: NSTemporaryDirectory())
                try? await Task.sleep(for: .seconds(1))
                store.selectedTabID = tab
                try? await Task.sleep(for: .seconds(1))
            } else if leaves {
                model.open(model.workingDocument(other))
                try? await Task.sleep(for: .seconds(1))
                if mode == "orphan", let editor = model.editors[file.path] {
                    editor.addSubview(ReviewInlineComment(title: "Line 3", text: "stray", kind: .card(onEdit: {}, onDelete: {}, onToggle: { _ in }), style: editor.style))
                }
                model.open(file)
                try? await Task.sleep(for: .seconds(1))
            }
            if label == "collapse-after-return" {
                window.setContentSize(NSSize(width: (window.contentView?.frame.width ?? 1600) + 40, height: 900))
                descendantViews(window.contentView ?? NSView()).compactMap { $0 as? ReviewTextView }.forEach { $0.scroll(NSPoint(x: 0, y: 20)) }
                try? await Task.sleep(for: .seconds(1))
            }
            if toggles { cards().flatMap(\.subviews).compactMap { $0 as? NSButton }.first { $0.toolTip?.hasSuffix(" comment") == true }?.performClick(nil) }
            try? await Task.sleep(for: .milliseconds(800))
            state(label)
            report(label)
            save(".comment-\(label).png")
        }
        print("comment return cards in text views per step \(counts): \(counts.allSatisfy { $0 == 1 } ? "PASS" : "FAIL")")
    }
}
#endif
