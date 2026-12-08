import BerthCore
import CoreGraphics
import Testing

struct TranscriptScrollTests {
    @Test func detectsTheBlankViewportAfterReconnect() {
        #expect(TranscriptScroll.isBlank(turns: 1, offset: 10_870, content: 10_366, container: 678, bottomInset: 150))
    }

    @Test func keepsTheNormalBottomOffset() {
        #expect(!TranscriptScroll.isBlank(turns: 1, offset: 10_366 + 150 - 678, content: 10_366, container: 678, bottomInset: 150))
    }

    @Test func toleratesSmallOverscroll() {
        #expect(!TranscriptScroll.isBlank(turns: 1, offset: 10_366 + 150 - 678 + 40, content: 10_366, container: 678, bottomInset: 150))
    }

    @Test func keepsTheViewportWhenScrolledUp() {
        #expect(!TranscriptScroll.isBlank(turns: 1, offset: 5000, content: 10_366, container: 678, bottomInset: 150))
    }

    @Test func ignoresEmptyContent() {
        #expect(!TranscriptScroll.isBlank(turns: 1, offset: 10_870, content: 0, container: 678, bottomInset: 150))
    }

    @Test func ignoresPaddingBeforeTurnsLoad() {
        #expect(!TranscriptScroll.isBlank(turns: 0, offset: 0, content: 32, container: 678, bottomInset: 150))
    }

    @Test func detectsMissingRowsWhenTurnsExist() {
        #expect(TranscriptScroll.hasNoVisibleRows(turns: 2, visibleRows: 0))
    }

    @Test func ignoresMissingRowsWhenThereAreNoTurns() {
        #expect(!TranscriptScroll.hasNoVisibleRows(turns: 0, visibleRows: 0))
    }

    @Test func keepsTheViewportWhenAnyTurnIsVisible() {
        #expect(!TranscriptScroll.hasNoVisibleRows(turns: 2, visibleRows: 1))
    }
}
