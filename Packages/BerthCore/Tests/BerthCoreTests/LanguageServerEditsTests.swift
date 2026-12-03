@testable import BerthCore
import Foundation
import Testing

struct LanguageServerSnippetTests {
    @Test func placeholdersBecomeTheirDefaults() {
        #expect(LanguageServerSnippet.plainText("foo(${1:bar}, ${2:baz})$0") == "foo(bar, baz)")
    }

    @Test func tabstopsVariablesAndChoices() {
        #expect(LanguageServerSnippet.plainText("a$1b${2}c$TM_FILENAME ${3|x,y|}") == "abc x")
    }

    @Test func nestedPlaceholdersAndEscapes() {
        #expect(LanguageServerSnippet.plainText("${1:a${2:b}c} \\$1 \\} \\\\") == "abc $1 } \\")
    }

    @Test func aLoneDollarStaysAndAnUnterminatedPlaceholderDoesNotHang() {
        #expect(LanguageServerSnippet.plainText("cost $ 5") == "cost $ 5")
        #expect(LanguageServerSnippet.plainText("x${1:abc") == "xabc")
    }
}

struct LanguageServerCompletionItemTests {
    @Test func aTextEditWinsOverInsertTextAndASnippetIsStripped() throws {
        let json: [String: Any] = [
            "label": "print(_:)", "kind": 3, "detail": "Void", "insertTextFormat": 2, "insertText": "ignored",
            "textEdit": ["range": ["start": ["line": 1, "character": 2], "end": ["line": 1, "character": 4]], "newText": "print(${1:items})"],
            "additionalTextEdits": [["range": ["start": ["line": 0, "character": 0], "end": ["line": 0, "character": 0]], "newText": "import Foundation\n"]],
        ]
        let item = try #require(LanguageServerCompletionItem(json: json))

        #expect(item.edit?.newText == "print(items)")
        #expect(item.edit?.range.start == LanguageServerPosition(line: 1, character: 2))
        #expect(item.insertText == "print(items)")
        #expect(item.additionalEdits.count == 1)
        #expect(item.detail == "Void")
    }

    @Test func insertTextFallsBackToTheLabelAndTheInsertRangeIsUsed() throws {
        let plain = try #require(LanguageServerCompletionItem(json: ["label": "count"]))
        let both = try #require(LanguageServerCompletionItem(json: ["label": "n", "textEdit": ["insert": ["start": ["line": 0, "character": 0], "end": ["line": 0, "character": 1]], "replace": ["start": ["line": 0, "character": 0], "end": ["line": 0, "character": 3]], "newText": "name"]]))

        #expect(plain.insertText == "count" && plain.edit == nil)
        #expect(both.edit?.range.end.character == 1)
    }
}
