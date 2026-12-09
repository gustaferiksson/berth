import CoreGraphics

public enum TranscriptScroll {
    public static let blankDelay: Duration = .milliseconds(300)
    public static let maxRebuilds = 3

    public static func isBlank(turns: Int, offset: CGFloat, content: CGFloat, container: CGFloat, bottomInset: CGFloat) -> Bool {
        turns > 0 && content > 0 && offset > content + bottomInset - container + container / 2
    }

    public static func hasNoVisibleRows(turns: Int, visibleRows: Int) -> Bool {
        turns > 0 && visibleRows == 0
    }
}
