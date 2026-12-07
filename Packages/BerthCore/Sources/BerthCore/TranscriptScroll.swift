import CoreGraphics

public enum TranscriptScroll {
    public static func isBlank(offset: CGFloat, content: CGFloat, container: CGFloat, bottomInset: CGFloat) -> Bool {
        content > 0 && offset > content + bottomInset - container + container / 2
    }
}
