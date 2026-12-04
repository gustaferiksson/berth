#if DEBUG
import AppKit
import BerthCore

extension Snapshot {
    static func probeCompletionRanking(window: NSWindow, sides: [ReviewTextView], save: (String) -> Void) async {
        guard let right = sides.last else { return }

        try? await Task.sleep(for: .seconds(3))
        window.makeFirstResponder(right)
        let key = { (characters: String, code: UInt16) in
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) else { return }

            window.sendEvent(event)
        }
        let type = { (text: String) in
            for character in text { key(character == "\n" ? "\r" : String(character), character == "\n" ? 36 : 0) }
        }
        let waitForPopup = {
            let start = ContinuousClock.now
            while ContinuousClock.now - start < .seconds(60), right.completion.popup == nil { try? await Task.sleep(for: .milliseconds(100)) }
            try? await Task.sleep(for: .milliseconds(1000))
        }
        let rows = {
            right.completion.popup.map { popup in popup.rows.prefix(6).map { "\($0.symbol) \($0.title) \($0.detail ?? "-")" } } ?? []
        }
        let text = right.string as NSString
        let marker = text.range(of: "// here")
        right.setSelectedRange(NSRange(location: NSMaxRange(marker), length: 0))
        var results: [Bool] = []
        var requests = 0
        let original = right.onComplete
        right.onComplete = { offset, typed in
            requests += 1
            return await original?(offset, typed)
        }

        type("\ntenantI")
        await waitForPopup()
        let tenant = right.completion.popup.map { $0.rows.first?.title } ?? nil
        print("completion: typed tenantI, first rows \(rows()), selected \(right.completion.popup?.selected ?? -1), total \(right.completion.popup?.rows.count ?? 0)")
        save(".tenant.png")
        let symbols = Set(right.completion.popup?.rows.map(\.symbol) ?? [])
        let details = right.completion.popup?.rows.count(where: { $0.detail != nil || $0.labelDetail != nil }) ?? 0
        print("completion: \(symbols.count) distinct symbols \(symbols.sorted()), \(details) rows with detail, requests \(requests)")
        results.append(tenant == "tenantId" && right.completion.popup?.selected == 0 && symbols.count > 1)
        print("completion: tenantId first and preselected, \(results.last == true ? "ok" : "MISMATCH")")
        let before = requests
        key("\u{7F}", 51)
        try? await Task.sleep(for: .milliseconds(500))
        print("completion: backspace refilters to \(right.completion.popup?.rows.count ?? 0) rows with \(requests - before) new requests")
        results.append(right.completion.popup != nil && requests == before)
        type("I")
        try? await Task.sleep(for: .milliseconds(500))
        results.append(right.completion.popup?.rows.first?.title == "tenantId" && requests == before)
        print("completion: retyping I needs no new request, \(results.last == true ? "ok" : "MISMATCH")")
        type("zzz")
        try? await Task.sleep(for: .milliseconds(500))
        results.append(right.completion.popup == nil)
        print("completion: popup dismissed when nothing matches, \(results.last == true ? "ok" : "MISMATCH")")
        key("\u{1B}", 53)
        try? await Task.sleep(for: .milliseconds(300))

        type("\nGet")
        await waitForPopup()
        let top = right.completion.popup?.rows.prefix(2).map(\.title) ?? []
        print("completion: typed Get, first rows \(rows()), selected \(right.completion.popup?.selected ?? -1)")
        save(".get.png")
        results.append(Set(top) == ["GetQueryExecutionCommand", "GetTableMetadataCommand"])
        print("completion: Get ranks the two Get commands first, \(results.last == true ? "ok" : "MISMATCH")")
        key("\u{1B}", 53)
        print("completion: \(results.allSatisfy(\.self) ? "PASS" : "FAIL")")
    }
}
#endif
