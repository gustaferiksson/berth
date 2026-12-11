import AppKit
import BerthUI

final class ReviewPopupList: NSView {
    struct Row {
        let symbol: String
        let title: String
        var detail: String?
        var labelDetail: String?
        var tint: NSColor?
    }

    static let rowHeight: CGFloat = 22
    static let visibleRows = 8
    private static let inset: CGFloat = 4

    private(set) var rows: [Row]
    private let style: ReviewStyle
    private let titleAttributes: [NSAttributedString.Key: Any]
    private let detailAttributes: [NSAttributedString.Key: Any]
    private var first = 0
    var onChoose: (Int) -> Void = { _ in }
    var onSelect: (Int) -> Void = { _ in }
    private(set) var selected: Int

    init(rows: [Row], style: ReviewStyle, label: String, maxWidth: CGFloat, selected: Int = 0) {
        self.rows = rows
        self.selected = selected
        first = max(selected - Self.visibleRows + 1, 0)
        self.style = style
        let title: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: NSFont.systemFontSize), .foregroundColor: style.foreground]
        let detail: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize), .foregroundColor: style.secondary]
        titleAttributes = title
        detailAttributes = detail
        let titleWidth = rows.map { ($0.title as NSString).size(withAttributes: title).width + ($0.labelDetail.map { ($0 as NSString).size(withAttributes: detail).width } ?? 0) }.max() ?? 0
        let detailWidth = rows.map { $0.detail.map { ($0 as NSString).size(withAttributes: detail).width } ?? 0 }.max() ?? 0
        let width = min(max(titleWidth + min(detailWidth, 220) + 70, 200), 640, maxWidth)
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: CGFloat(min(rows.count, Self.visibleRows)) * Self.rowHeight + 2 * Self.inset))
        wantsLayer = true
        layer?.backgroundColor = (style.background.blended(withFraction: 0.08, of: style.foreground) ?? style.background).cgColor
        layer?.borderColor = style.commentBorder.cgColor
        layer?.borderWidth = 1
        layer?.cornerRadius = 6
        setAccessibilityElement(true)
        setAccessibilityRole(.list)
        setAccessibilityLabel(label)
        updateAccessibilityValue()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is unavailable")
    }

    override var isFlipped: Bool { true }

    func move(by step: Int) {
        selected = min(max(selected + step, 0), rows.count - 1)
        first = min(max(first, selected - Self.visibleRows + 1), selected)
        updateAccessibilityValue()
        needsDisplay = true
        onSelect(selected)
    }

    func setDetail(_ detail: String?, at index: Int) {
        guard rows.indices.contains(index) else { return }

        rows[index].detail = detail
        needsDisplay = true
    }

    override func scrollWheel(with event: NSEvent) {
        let step = Int(-event.scrollingDeltaY.rounded(.toNearestOrAwayFromZero) / (event.hasPreciseScrollingDeltas ? 8 : 1))
        first = min(max(first + step, 0), max(rows.count - Self.visibleRows, 0))
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        let row = first + Int((convert(event.locationInWindow, from: nil).y - Self.inset) / Self.rowHeight)
        if rows.indices.contains(row) { onChoose(row) }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        for (slot, index) in (first..<min(first + Self.visibleRows, rows.count)).enumerated() {
            let row = rows[index]
            let frame = NSRect(x: Self.inset, y: Self.inset + CGFloat(slot) * Self.rowHeight, width: bounds.width - 2 * Self.inset, height: Self.rowHeight)
            if index == selected {
                style.selection.setFill()
                NSBezierPath(roundedRect: frame, xRadius: 4, yRadius: 4).fill()
            }
            if let image = NSImage(systemSymbolName: row.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 12, weight: .regular)) {
                let tinted = image.tinted(row.tint ?? style.secondary)
                tinted.draw(in: NSRect(x: frame.minX + 6, y: frame.midY - 8, width: 16, height: 16))
            }
            let detailWidth = row.detail.map { min(($0 as NSString).size(withAttributes: detailAttributes).width, frame.width / 3) } ?? 0
            let available = frame.width - 28 - detailWidth - 14
            let titleWidth = min((row.title as NSString).size(withAttributes: titleAttributes).width, available)
            (row.title as NSString).draw(in: NSRect(x: frame.minX + 28, y: frame.midY - 8, width: available, height: 16), withAttributes: titleAttributes.merging([.paragraphStyle: Self.truncating]) { _, new in new })
            if let labelDetail = row.labelDetail, available - titleWidth > 20 {
                (labelDetail as NSString).draw(in: NSRect(x: frame.minX + 28 + titleWidth, y: frame.midY - 7, width: available - titleWidth, height: 14), withAttributes: detailAttributes.merging([.paragraphStyle: Self.truncating]) { _, new in new })
            }
            if let detail = row.detail {
                (detail as NSString).draw(in: NSRect(x: frame.maxX - detailWidth - 6, y: frame.midY - 7, width: detailWidth, height: 14), withAttributes: detailAttributes.merging([.paragraphStyle: Self.truncating]) { _, new in new })
            }
        }
    }

    private static let truncating: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        return style
    }()

    private func updateAccessibilityValue() {
        setAccessibilityValue(rows.indices.contains(selected) ? rows[selected].title : nil)
    }
}

private extension NSImage {
    func tinted(_ color: NSColor) -> NSImage {
        let image = copy() as? NSImage ?? self
        image.lockFocus()
        color.set()
        NSRect(origin: .zero, size: image.size).fill(using: .sourceAtop)
        image.unlockFocus()
        return image
    }
}
