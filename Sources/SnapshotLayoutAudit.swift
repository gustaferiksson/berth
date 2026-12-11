#if DEBUG
import AppKit

extension Snapshot {
    private static let audits = UserDefaults.standard.bool(forKey: "snapshotAudit")
    private static var expectedResponder = UserDefaults.standard.string(forKey: "snapshotExpectResponder")

    static func audit(_ window: NSWindow, image: CGImage?) {
        guard audits else { return }

        let start = ContinuousClock.now
        let found = LayoutAudit.violations(in: window, image: image)
        let elapsed = start.duration(to: .now).components.attoseconds / 1_000_000_000_000_000
        for violation in found { print("audit FAIL \(violation.line)") }
        if let image { print("capture scale \(String(format: "%.3f", Double(image.width) / window.frame.width))") }
        let rows = image.map { image in (window.contentView.map(tableViews) ?? []).map { "\(LayoutAudit.highlightedRows(in: $0, root: window.contentView ?? NSView(), image: image).count)" } } ?? []
        print("audit \(found.isEmpty ? "PASS" : "FAIL") \(window.title.debugDescription) responder \(LayoutAudit.responderName(in: window)) highlighted rows per list [\(rows.joined(separator: " "))] in \(elapsed) ms")
        guard let expected = expectedResponder else { return }

        expectedResponder = nil
        let name = LayoutAudit.responderName(in: window)
        print("audit responder \(name) \(name.contains(expected) ? "PASS" : "FAIL, expected \(expected)")")
    }

    static func settle(until condition: () -> Bool) async {
        let deadline = Date.now + 3
        var heldSince: Date?
        while Date.now < deadline {
            heldSince = condition() ? heldSince ?? .now : nil
            if let heldSince, Date.now.timeIntervalSince(heldSince) >= 0.5 { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    static func settleExpectedResponder(in window: NSWindow) async {
        guard let expected = expectedResponder else { return }

        await settle { LayoutAudit.responderName(in: window).contains(expected) }
    }

    private static func tableViews(in view: NSView) -> [NSTableView] {
        (view as? NSTableView).map { [$0] } ?? view.subviews.flatMap(tableViews)
    }
}
#endif
