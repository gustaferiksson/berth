#if DEBUG
import AppKit
import BerthCore

extension Snapshot {
    static func probeLanguageActions(window: NSWindow, model _: ReviewModel, sides: [ReviewTextView], save: (String) -> Void) async {
        guard let right = sides.last else { return }

        try? await Task.sleep(for: .seconds(3))
        window.makeFirstResponder(right)
        let key = { (characters: String, code: UInt16, flags: NSEvent.ModifierFlags) in
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) else { return }

            window.sendEvent(event)
        }
        let type = { (text: String) in
            for character in text { key(character == "\n" ? "\r" : String(character), character == "\n" ? 36 : 0, []) }
        }
        let waitForPopup = { (isShown: Bool) in
            let start = ContinuousClock.now
            while ContinuousClock.now - start < .seconds(30), (right.completion.popup != nil) != isShown { try? await Task.sleep(for: .milliseconds(100)) }
        }
        let text = right.string as NSString
        let marker = text.range(of: "// here")
        right.setSelectedRange(NSRange(location: NSMaxRange(marker), length: 0))
        type("\ngreeter.")
        await waitForPopup(true)
        try? await Task.sleep(for: .milliseconds(300))
        let titles = right.completion.items.map(\.label)
        print("completion: popup \(right.completion.popup != nil) with \(titles.count) items \(titles.prefix(8))")
        save(".completion.png")
        key("", 125, [])
        let chosen = right.completion.popup.map(\.selected) ?? -1
        key("\r", 36, [])
        try? await Task.sleep(for: .milliseconds(500))
        let line = right.string.components(separatedBy: "\n").first { $0.contains("greeter.") } ?? ""
        print("completion: chose row \(chosen) \(titles.indices.contains(chosen) ? titles[chosen] : "-"), line now \(line.debugDescription), popup closed \(right.completion.popup == nil)")
        type("\ngre")
        key(" ", 49, .control)
        await waitForPopup(true)
        print("completion: explicit popup \(right.completion.popup != nil) with \(right.completion.items.count) items")
        key("\u{1B}", 53, [])
        print("completion: escape closed it \(right.completion.popup == nil), text kept \(right.string.contains("\ngre"))")
        let accepted = line.contains("greeter.greet") || line.contains("greeter.name") || line.contains("greeter.shout")
        print("completion: \(!titles.isEmpty && accepted ? "PASS" : "FAIL")")
    }
}
#endif
