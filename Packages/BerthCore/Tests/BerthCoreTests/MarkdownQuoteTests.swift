import BerthCore
import Testing

struct MarkdownQuoteTests {
    private func kinds(_ text: String) -> [MarkdownBlock.Kind] { MarkdownBlock.blocks(in: text).map(\.kind) }

    @Test func aQuotedDraftWithBareSeparatorsIsOneQuote() {
        let text = "Here is a draft:\n\n> Hi Sam,\n>\n> The export now runs nightly.\n>\n> Does Tuesday work?\n>\n> Best,\n> Alex"
        let blocks = MarkdownBlock.blocks(in: text)

        #expect(blocks.map(\.kind) == [.paragraph, .quote])
        #expect(blocks[1].lines == ["Hi Sam,", "", "The export now runs nightly.", "", "Does Tuesday work?", "", "Best,", "Alex"])
    }

    @Test func aQuoteRightAfterAParagraphNeedsNoBlankLine() {
        #expect(kinds("Draft:\n> Hi Sam,\n> Thanks") == [.paragraph, .quote])
    }

    @Test func aQuoteAfterABulletIsItsOwnBlock() {
        #expect(kinds("- first\n  > Hi Sam,\n  > Thanks\n- second") == [.item("•", depth: 0), .quote, .item("•", depth: 0)])
    }

    @Test func aBlankLineSplitsTwoQuotesAndTextFollowsTheQuote() {
        #expect(kinds("> one\n\n> two\n\nafter") == [.quote, .quote, .paragraph])
    }

    @Test func aQuoteWithoutASpaceAfterTheMarkerLosesOnlyTheMarker() {
        #expect(MarkdownBlock.blocks(in: ">tight\n>  two")[0].lines == ["tight", "two"])
    }

    @Test func quotedCodeFenceMarkersStayInsideTheFenceUntouched() {
        #expect(kinds("```\n> not a quote\n```") == [.code("")])
    }

    @Test func aLongerFenceKeepsTheShorterFencesInsideIt() {
        let blocks = MarkdownBlock.blocks(in: "````\nRun this:\n```sh\nswift test\n```\nDone\n````\nafter")

        #expect(blocks.map(\.kind) == [.code(""), .paragraph])
        #expect(blocks[0].lines == ["Run this:", "```sh", "swift test", "```", "Done"])
    }

    @Test func aFenceWithWindowsLineEndingsCloses() {
        #expect(kinds("```sh\r\nls\r\n```\r\nafter") == [.code("sh"), .paragraph])
    }
}
