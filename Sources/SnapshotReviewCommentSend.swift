#if DEBUG
import AppKit
import BerthCore

extension Snapshot {
    static func probeCommentSend(store _: Store, window: NSWindow, model: ReviewModel, sides: [ReviewTextView], save: (String) -> Void) async {
        model.comments.append(ReviewComment(id: "second", path: "README.md", line: 1, endLine: 1, text: "Second pending comment.", snippet: ""))
        let inline = { sides.flatMap(\.subviews).compactMap { $0 as? ReviewInlineComment } }
        let box = { inline().first(where: \.field.isEditable) }
        let card = { inline().first { !$0.field.isEditable && !$0.isHidden } }
        let type = { (text: String, flags: NSEvent.ModifierFlags) in
            for character in text {
                let typed = character == "\r" ? "\r" : String(character)
                guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: character == "\r" ? flags : [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: typed, charactersIgnoringModifiers: typed, isARepeat: false, keyCode: character == "\r" ? 36 : 0) else { continue }

                window.sendEvent(event)
            }
        }
        print("comment send cards \(inline().map { "\($0.field.isEditable) \($0.isHidden) \($0.field.string.prefix(12))" }), document \(model.selectedDocument?.path ?? "-")")
        if let field = card()?.field {
            let location = field.convert(NSPoint(x: field.bounds.midX, y: field.bounds.midY), to: nil)
            for kind in [NSEvent.EventType.leftMouseUp, .leftMouseDown] {
                guard let event = NSEvent.mouseEvent(with: kind, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: kind == .leftMouseDown ? 1 : 0) else { continue }

                if kind == .leftMouseDown { window.sendEvent(event) } else { NSApp.postEvent(event, atStart: false) }
            }
        }
        try? await Task.sleep(for: .milliseconds(500))
        type(" sent now", [])
        print("comment send before: pending \(model.comments.map(\.text)), editing \(box() != nil)")
        save(".comment-send-before.png")
        type("\r", .command)
        try? await Task.sleep(for: .seconds(3))
        let received = UserDefaults.standard.string(forKey: "snapshotRemoteLog").flatMap { try? String(contentsOfFile: $0, encoding: .utf8) } ?? ""
        let sent = model.comments.isEmpty && box() == nil && received.contains("tighten this paragraph. sent now") && received.contains("README.md:1\n")
        print("comment send after: pending \(model.comments.map(\.text)), editing \(box() != nil), session received \(received.debugDescription): \(sent ? "PASS" : "FAIL")")
        save(".comment-send-after.png")
    }
}
#endif
