import AppKit

enum LayoutAudit {
    struct Violation: Hashable {
        let rule: String
        let path: String
        let detail: String

        var line: String { "\(rule) \(path) \(detail)" }
    }

    private static var isScheduled = false
    private static var observer: (any NSObjectProtocol)?
    private static var updated: [ObjectIdentifier: NSWindow] = [:]
    private static var logged: [ObjectIdentifier: Set<String>] = [:]
    static let tracksCards = UserDefaults.standard.bool(forKey: "snapshotAudit") || UserDefaults.standard.bool(forKey: "berth.layoutAudit")
    static var cardFrames: [SidebarItem: CGRect] = [:]

    static func violations(in window: NSWindow, image: CGImage?) -> [Violation] {
        guard let root = window.contentView else { return [] }

        let views = descendants(of: root).filter { !$0.isHiddenOrHasHiddenAncestor }
        let highlights = image.map { extraHighlights(views, root: root, image: $0) } ?? []
        return offsetTextViews(views) + clippedTextFields(views) + coveredContent(views, root: root) + hiddenResponder(window) + highlights + ambiguousLayouts(views)
    }

    // cacheDisplay skips Liquid Glass and Metal; CGWindowListCreateImage is SDK-obsoleted but still exported and captures own windows without Screen Recording.
    static func image(of window: NSWindow) -> CGImage? {
        typealias CreateImage = @convention(c) (CGRect, CGWindowListOption, CGWindowID, CGWindowImageOption) -> Unmanaged<CGImage>?
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }

        let create = unsafeBitCast(symbol, to: CreateImage.self)
        return create(.null, .optionIncludingWindow, CGWindowID(window.windowNumber), [.boundsIgnoreFraming, .bestResolution])?.takeRetainedValue()
    }

    static func responderName(in window: NSWindow) -> String {
        let responder = window.firstResponder
        let owner = (responder as? NSTextView).flatMap { $0.isFieldEditor ? $0.delegate as? NSView : nil } ?? responder
        return owner.map { String(describing: type(of: $0)) } ?? "none"
    }

    static func highlightedRows(in table: NSTableView, root: NSView, image: CGImage) -> [(row: Int, color: [Int])] {
        guard let window = root.window else { return [] }

        let scale = CGFloat(image.width) / window.frame.width
        let visible = table.rows(in: table.visibleRect)
        let samples = (visible.lowerBound..<visible.upperBound).compactMap { row -> (row: Int, color: [Int])? in
            let rect = table.convert(table.rect(ofRow: row), to: nil)
            let point = CGPoint(x: rect.minX + 10, y: rect.midY)
            guard root.hitTest(root.superview?.convert(point, from: nil) ?? point)?.isDescendant(of: table) == true else { return nil }

            return (row: row, color: pixel(of: image, at: CGPoint(x: point.x * scale, y: (window.frame.height - point.y) * scale)))
        }
        let cards = samples.filter { sample in
            let point = table.convert(table.rect(ofRow: sample.row), to: nil)
            return cardFrames.values.contains { $0.contains(CGPoint(x: point.midX, y: window.frame.height - point.midY)) }
        }
        let others = samples.filter { sample in !cards.contains { $0.row == sample.row } }
        return highlighted(cards) + highlighted(others)
    }

    private static func highlighted(_ samples: [(row: Int, color: [Int])]) -> [(row: Int, color: [Int])] {
        let counts = Dictionary(grouping: samples.map { $0.color.map { $0 / 4 } }, by: \.self).mapValues(\.count)
        guard samples.count >= 3, let baseline = counts.max(by: { $0.value < $1.value })?.key else { return [] }

        return samples.filter { sample in zip(sample.color, baseline).reduce(0) { $0 + abs($1.0 - $1.1 * 4) } > 16 }
    }

    private static func pixel(of image: CGImage, at point: CGPoint) -> [Int] {
        guard let crop = image.cropping(to: CGRect(x: point.x.rounded(.down), y: point.y.rounded(.down), width: 1, height: 1)) else { return [] }

        var pixel = [UInt8](repeating: 0, count: 4)
        pixel.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return pixel.prefix(3).map(Int.init)
    }

    static func startIfEnabled(state: @escaping @MainActor () -> String) {
        guard UserDefaults.standard.bool(forKey: "berth.layoutAudit") else { return }

        observer = NotificationCenter.default.addObserver(forName: NSWindow.didUpdateNotification, object: nil, queue: .main) { note in
            let window = note.object as? NSWindow
            MainActor.assumeIsolated { schedule(window, state: state) }
        }
    }

    private static func schedule(_ window: NSWindow?, state: @escaping @MainActor () -> String) {
        guard let window else { return }

        updated[ObjectIdentifier(window)] = window
        guard !isScheduled else { return }

        isScheduled = true
        Task {
            try? await Task.sleep(for: .seconds(1))
            isScheduled = false
            let windows = updated.values.filter(\.isVisible)
            updated = [:]
            record(windows, state: state())
        }
    }

    private static func record(_ windows: [NSWindow], state: String) {
        let stamp = Date.now.ISO8601Format()
        let lines = windows.flatMap { window in
            let found = Set(violations(in: window, image: image(of: window)).map(\.line))
            let fresh = found.subtracting(logged[ObjectIdentifier(window)] ?? [])
            logged[ObjectIdentifier(window)] = found
            return fresh.sorted().map { "\(stamp) \(window.title) [\(state)] \($0)\n" }
        }
        guard !lines.isEmpty else { return }

        let folder = URL.libraryDirectory.appending(path: "Logs/Berth")
        let file = folder.appending(path: "layout-audit.log")
        let data = Data(lines.joined().utf8)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let handle = try? FileHandle(forWritingTo: file) else {
            try? data.write(to: file)
            return
        }

        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data)
        try? handle.close()
    }

    private static func descendants(of view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }

    private static func opacity(of view: NSView) -> Float {
        let views = sequence(first: view, next: \.superview).reduce(Float(1)) { $0 * Float($1.alphaValue) }
        let layers = sequence(first: view.layer, next: { $0?.superlayer }).reduce(Float(1)) { $0 * ($1?.opacity ?? 1) }
        return min(views, layers)
    }

    private static func path(of view: NSView) -> String {
        let names = sequence(first: view, next: \.superview).prefix(4).map { view in
            String(String(describing: type(of: view)).prefix { $0 != "<" }) + (view.identifier.map { "#\($0.rawValue)" } ?? "")
        }
        let frame = view.convert(view.bounds, to: nil)
        return names.reversed().joined(separator: ">") + " @\(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))"
    }

    private static func offsetTextViews(_ views: [NSView]) -> [Violation] {
        views.compactMap { textView -> Violation? in
            guard let textView = textView as? NSTextView, !textView.isFieldEditor, let clip = textView.superview as? NSClipView else { return nil }

            let origin = textView.frame.origin
            let scrolled = clip.bounds.origin
            guard (abs(origin.x) > 0.5 && abs(origin.x - scrolled.x) > 0.5) || (abs(origin.y) > 0.5 && abs(origin.y - scrolled.y) > 0.5) else { return nil }

            return Violation(rule: "text-offset", path: path(of: textView), detail: "document origin \(origin.x),\(origin.y), clip origin \(scrolled.x),\(scrolled.y)")
        }
    }

    private static func clippedTextFields(_ views: [NSView]) -> [Violation] {
        views.compactMap { $0 as? NSTextField }.compactMap { field in
            guard let cell = field.cell, !field.stringValue.isEmpty, field.bounds.height > 0 else { return nil }

            let needed = cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: field.bounds.width, height: .greatestFiniteMagnitude)).height
            guard needed > field.bounds.height + 1 else { return nil }

            return Violation(rule: "text-clipped", path: path(of: field), detail: "needs \(Int(needed)) pt, has \(Int(field.bounds.height)) pt")
        }
    }

    private static func shownFrame(of view: NSView) -> CGRect {
        view.convert(view.bounds, to: nil).intersection(view.convert(view.visibleRect, to: nil))
    }

    private static func coveredContent(_ views: [NSView], root: NSView) -> [Violation] {
        let areas = views.filter { view in
            let frame = shownFrame(of: view)
            return (view is NSScrollView || String(describing: type(of: view)).contains("Surface")) && frame.width >= 200 && frame.height >= 200
        }
        return areas.compactMap { area in
            let frame = shownFrame(of: area)
            let fractions = (1...5).map { CGFloat($0) / 6 }
            let points = fractions.flatMap { x in fractions.map { y in CGPoint(x: frame.minX + frame.width * x, y: frame.minY + frame.height * y) } }
            let hits = points.compactMap { root.hitTest(root.superview?.convert($0, from: nil) ?? $0) }
            let isHidden = opacity(of: area) < 0.01
            if isHidden {
                let leaks = hits.count { $0.isDescendant(of: area) }
                return leaks > 0 ? Violation(rule: "hidden-hit", path: path(of: area), detail: "opacity 0 but wins \(leaks) of 25 hit tests") : nil
            }
            let covers = hits.filter { !$0.isDescendant(of: area) && !area.isDescendant(of: $0) }
            guard covers.count >= 23, let cover = covers.first else { return nil }

            return Violation(rule: "overlap", path: path(of: area), detail: "visible but under \(path(of: cover)) at \(covers.count) of 25 points")
        }
    }

    private static func hiddenResponder(_ window: NSWindow) -> [Violation] {
        guard let responder = window.firstResponder as? NSView else { return [] }

        let owner = (responder as? NSTextView).flatMap { $0.isFieldEditor ? $0.delegate as? NSView : nil } ?? responder
        guard owner.isHiddenOrHasHiddenAncestor || opacity(of: owner) < 0.01 || owner.visibleRect.isEmpty else { return [] }

        return [Violation(rule: "hidden-responder", path: path(of: owner), detail: "first responder is not visible")]
    }

    private static func extraHighlights(_ views: [NSView], root: NSView, image: CGImage) -> [Violation] {
        views.compactMap { $0 as? NSTableView }.filter { opacity(of: $0) >= 0.01 }.compactMap { table in
            let fills = Dictionary(grouping: highlightedRows(in: table, root: root, image: image)) { $0.color.map { $0 / 8 } }
            guard table.selectedRowIndexes.count <= 1, let rows = fills.values.first(where: { $0.count > 1 }) else { return nil }

            return Violation(rule: "highlight", path: path(of: table), detail: "rows \(rows.map { String($0.row) }.joined(separator: ",")) share one highlight fill")
        }
    }

    private static func ambiguousLayouts(_ views: [NSView]) -> [Violation] {
        views.filter { Bundle(for: type(of: $0)) == .main && !$0.translatesAutoresizingMaskIntoConstraints && $0.hasAmbiguousLayout }.map { view in
            Violation(rule: "ambiguous-layout", path: path(of: view), detail: "")
        }
    }
}
