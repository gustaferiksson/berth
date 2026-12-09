@testable import BerthCore
import Foundation
import Testing

struct FileCompletionTests {
    private let files = ["Sources/App/Main.swift", "Sources/Store.swift", "README.md", "docs/main-notes.md", "Tests/StoreTests.swift"]

    @Test func nameMatchesOutrankPathMatchesAndShorterPathsWin() {
        #expect(FileCompletion.matching("main", in: files, limit: 10) == ["docs/main-notes.md", "Sources/App/Main.swift"])
        #expect(FileCompletion.matching("store", in: files, limit: 10) == ["Sources/Store.swift", "Tests/StoreTests.swift"])
        #expect(FileCompletion.matching("zzz", in: files, limit: 10).isEmpty)
        #expect(FileCompletion.matching("sourcesstore", in: files, limit: 10) == ["Sources/Store.swift"])
    }

    @Test func anEmptyQueryListsTheShortestPathsUpToTheLimit() {
        #expect(FileCompletion.matching("", in: files, limit: 2) == ["README.md", "docs/main-notes.md"])
    }

    @Test func insertionEscapesSpacesAndLeavesATrailingSpace() {
        #expect(FileCompletion.insertion(for: "Sources/Main.swift") == "@Sources/Main.swift ")
        #expect(FileCompletion.insertion(for: "My Docs/a b.md") == "@My\\ Docs/a\\ b.md ")
    }

    @Test func theAtTokenFindsTheWordUnderTheCaret() {
        let text = "look at @Sources/Ma now"
        let caret = text.index(text.startIndex, offsetBy: 19)

        #expect(SlashToken.find(in: text, caret: caret, trigger: "@")?.query == "@Sources/Ma")
        #expect(SlashToken.find(in: "mail@host", caret: text.endIndex, trigger: "@") == nil)
        #expect(SlashToken.find(in: text, caret: caret) == nil)
    }
}
