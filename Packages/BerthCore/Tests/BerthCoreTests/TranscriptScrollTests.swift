import BerthCore
import CoreGraphics
import Testing

struct TranscriptScrollTests {
    @Test func detectsTheBlankViewportAfterReconnect() {
        #expect(TranscriptScroll.isBlank(offset: 10_870, content: 10_366, container: 678, bottomInset: 150))
    }

    @Test func keepsTheNormalBottomOffset() {
        #expect(!TranscriptScroll.isBlank(offset: 10_366 + 150 - 678, content: 10_366, container: 678, bottomInset: 150))
    }

    @Test func toleratesSmallOverscroll() {
        #expect(!TranscriptScroll.isBlank(offset: 10_366 + 150 - 678 + 40, content: 10_366, container: 678, bottomInset: 150))
    }

    @Test func keepsTheViewportWhenScrolledUp() {
        #expect(!TranscriptScroll.isBlank(offset: 5000, content: 10_366, container: 678, bottomInset: 150))
    }

    @Test func ignoresEmptyContent() {
        #expect(!TranscriptScroll.isBlank(offset: 10_870, content: 0, container: 678, bottomInset: 150))
    }
}
