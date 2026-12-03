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

struct LanguageServerTextEditTests {
    private func edit(_ startLine: Int, _ startCharacter: Int, _ endLine: Int, _ endCharacter: Int, _ text: String) -> LanguageServerTextEdit {
        LanguageServerTextEdit(range: LanguageServerRange(start: LanguageServerPosition(line: startLine, character: startCharacter), end: LanguageServerPosition(line: endLine, character: endCharacter)), newText: text)
    }

    @Test func editsApplyAgainstTheOriginalPositionsInAnyOrder() {
        let text = "let count = 1\ncount = 2\n"

        #expect(LanguageServerTextEdit.apply([edit(1, 0, 1, 5, "total"), edit(0, 0, 0, 3, "var")], to: text) == "var count = 1\ntotal = 2\n")
    }

    @Test func insertionsAtOnePositionKeepTheirOrderAndMultilineRangesReplace() {
        let text = "a\nb\nc"

        #expect(LanguageServerTextEdit.apply([edit(0, 1, 0, 1, "1"), edit(0, 1, 0, 1, "2")], to: text) == "a12\nb\nc")
        #expect(LanguageServerTextEdit.apply([edit(0, 1, 2, 0, "-")], to: text) == "a-c")
    }

    @Test func offsetsCountUTF16UnitsAndAreClamped() {
        let text = "😀 x\ny"

        #expect(LanguageServerTextEdit.apply([edit(0, 3, 0, 4, "y")], to: text) == "😀 y\ny")
        #expect(LanguageServerTextEdit.apply([edit(1, 1, 9, 9, "!")], to: text) == "😀 x\ny!")
    }
}

struct LanguageServerCodeActionTests {
    @Test func documentChangesAndChangesBothFlatten() throws {
        let range: [String: Any] = ["start": ["line": 0, "character": 0], "end": ["line": 0, "character": 3]]
        let json: [String: Any] = [
            "title": "Change 'let' to 'var'", "kind": "quickfix", "isPreferred": true,
            "edit": [
                "documentChanges": [["textDocument": ["uri": "file:///a.swift", "version": 1], "edits": [["range": range, "newText": "var"]]], ["kind": "rename", "oldUri": "file:///b", "newUri": "file:///c"]],
                "changes": ["file:///b.swift": [["range": range, "newText": "x"]]],
            ],
        ]
        let action = try #require(LanguageServerCodeAction(json: json))

        #expect(action.isPreferred && action.kind == "quickfix")
        #expect(action.edit?.documents.map(\.url.path) == ["/a.swift", "/b.swift"])
        #expect(action.edit?.documents.first?.edits.first?.newText == "var")
        #expect(action.command == nil)
    }

    @Test func aBareCommandBecomesACommandActionAndDisabledActionsAreDropped() throws {
        let command = try #require(LanguageServerCodeAction(json: ["title": "Organize", "command": "organize", "arguments": ["a", 1]]))
        let nested = try #require(LanguageServerCodeAction(json: ["title": "Fix", "command": ["title": "Fix", "command": "fix", "arguments": [Any]()]]))

        #expect(command.command?.name == "organize" && command.edit == nil)
        #expect(nested.command?.name == "fix")
        #expect(LanguageServerCodeAction(json: ["title": "Nope", "disabled": ["reason": "x"]]) == nil)
    }
}
