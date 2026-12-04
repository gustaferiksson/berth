import Foundation

public struct LanguageServerTextEdit: Sendable, Hashable {
    public let range: LanguageServerRange
    public let newText: String

    public init(range: LanguageServerRange, newText: String) {
        self.range = range
        self.newText = newText
    }

    init?(json: Any?) {
        guard let edit = json as? [String: Any], let range = LanguageServerRange(json: edit["range"]), let newText = edit["newText"] as? String else { return nil }

        self.range = range
        self.newText = newText
    }
}

public struct LanguageServerCompletionList: Sendable, Hashable {
    public let items: [LanguageServerCompletionItem]
    public let isIncomplete: Bool

    public init(items: [LanguageServerCompletionItem], isIncomplete: Bool) {
        self.items = items
        self.isIncomplete = isIncomplete
    }
}

public struct LanguageServerCompletionItem: Sendable, Hashable {
    public let label: String
    public let kind: Int?
    public private(set) var detail: String?
    public private(set) var labelDetail: String?
    public private(set) var description: String?
    public let filterText: String?
    public let isPreselected: Bool
    public let sortText: String
    public let edit: LanguageServerTextEdit?
    public let insertText: String
    public let additionalEdits: [LanguageServerTextEdit]
    let json: Data?

    public var shownDetail: String? { detail ?? description }

    public init(label: String, kind: Int? = nil, detail: String? = nil, labelDetail: String? = nil, description: String? = nil, filterText: String? = nil, isPreselected: Bool = false, sortText: String? = nil) {
        self.label = label
        self.kind = kind
        self.detail = detail
        self.labelDetail = labelDetail
        self.description = description
        self.filterText = filterText
        self.isPreselected = isPreselected
        self.sortText = sortText ?? label
        edit = nil
        insertText = label
        additionalEdits = []
        json = nil
    }

    public func resolved(with other: Self) -> Self {
        var copy = self
        copy.detail = other.detail ?? detail
        copy.labelDetail = other.labelDetail ?? labelDetail
        copy.description = other.description ?? description
        return copy
    }

    init?(json: [String: Any]) {
        guard let label = json["label"] as? String else { return nil }

        let isSnippet = json["insertTextFormat"] as? Int == 2
        let plain = { (text: String) in isSnippet ? LanguageServerSnippet.plainText(text) : text }
        let textEdit = json["textEdit"] as? [String: Any]
        let replaced = textEdit.flatMap { edit in
            LanguageServerRange(json: edit["range"] ?? edit["insert"]).flatMap { range in (edit["newText"] as? String).map { LanguageServerTextEdit(range: range, newText: plain($0)) } }
        }
        let labelDetails = json["labelDetails"] as? [String: Any]
        self.label = label
        kind = json["kind"] as? Int
        detail = json["detail"] as? String
        labelDetail = labelDetails?["detail"] as? String
        description = labelDetails?["description"] as? String
        filterText = json["filterText"] as? String
        isPreselected = json["preselect"] as? Bool ?? false
        self.json = try? JSONSerialization.data(withJSONObject: json)
        sortText = (json["sortText"] as? String) ?? label
        edit = replaced
        insertText = replaced?.newText ?? plain((json["insertText"] as? String) ?? label)
        additionalEdits = (json["additionalTextEdits"] as? [Any] ?? []).compactMap(LanguageServerTextEdit.init(json:))
    }
}

public enum LanguageServerSnippet {
    public static func plainText(_ snippet: String) -> String {
        var index = snippet.startIndex
        return parse(snippet, &index, isNested: false)
    }

    private static func parse(_ snippet: String, _ index: inout String.Index, isNested: Bool) -> String {
        var result = ""
        while index < snippet.endIndex {
            let character = snippet[index]
            if character == "}", isNested { return result }

            index = snippet.index(after: index)
            if character == "\\", index < snippet.endIndex, "$}\\".contains(snippet[index]) {
                result.append(snippet[index])
                index = snippet.index(after: index)
            } else if character == "$", index < snippet.endIndex, snippet[index] == "{" {
                index = snippet.index(after: index)
                result += placeholder(snippet, &index)
            } else if character == "$", index < snippet.endIndex, snippet[index].isNumber || snippet[index].isLetter || snippet[index] == "_" {
                let isTabstop = snippet[index].isNumber
                while index < snippet.endIndex, isTabstop ? snippet[index].isNumber : snippet[index].isLetter || snippet[index].isNumber || snippet[index] == "_" { index = snippet.index(after: index) }
            } else {
                result.append(character)
            }
        }
        return result
    }

    private static func placeholder(_ snippet: String, _ index: inout String.Index) -> String {
        while index < snippet.endIndex, !":|}".contains(snippet[index]) { index = snippet.index(after: index) }
        guard index < snippet.endIndex else { return "" }

        let separator = snippet[index]
        index = snippet.index(after: index)
        guard separator != "}" else { return "" }

        var result = ""
        if separator == ":" {
            result = parse(snippet, &index, isNested: true)
        } else if separator == "|" {
            let start = index
            while index < snippet.endIndex, snippet[index] != "|" { index = snippet.index(after: index) }
            result = String(snippet[start..<index].split(separator: ",", omittingEmptySubsequences: false).first ?? "")
        }
        while index < snippet.endIndex, snippet[index] != "}" { index = snippet.index(after: index) }
        if index < snippet.endIndex { index = snippet.index(after: index) }
        return result
    }
}
