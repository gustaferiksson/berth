import Foundation

public extension LanguageServerTextEdit {
    static func apply(_ edits: [Self], to text: String) -> String {
        let source = text as NSString
        var lineStarts = [0]
        for index in 0..<source.length where source.character(at: index) == 10 { lineStarts.append(index + 1) }

        let offset = { (position: LanguageServerPosition) -> Int in
            guard lineStarts.indices.contains(position.line) else { return source.length }

            let end = position.line + 1 < lineStarts.count ? lineStarts[position.line + 1] - 1 : source.length
            return min(lineStarts[position.line] + max(position.character, 0), end, source.length)
        }
        let ordered = edits.enumerated().sorted { first, second in
            let firstStart = offset(first.element.range.start)
            let secondStart = offset(second.element.range.start)
            return firstStart == secondStart ? first.offset > second.offset : firstStart > secondStart
        }
        let result = NSMutableString(string: text)
        for (_, edit) in ordered {
            let start = offset(edit.range.start)
            result.replaceCharacters(in: NSRange(location: start, length: max(offset(edit.range.end) - start, 0)), with: edit.newText)
        }
        return result as String
    }
}

public struct LanguageServerWorkspaceEdit: Sendable, Hashable {
    public struct Document: Sendable, Hashable {
        public let url: URL
        public let edits: [LanguageServerTextEdit]
    }

    public let documents: [Document]

    init?(json: Any?) {
        guard let edit = json as? [String: Any] else { return nil }

        var documents: [Document] = []
        for entry in edit["documentChanges"] as? [[String: Any]] ?? [] {
            guard let uri = (entry["textDocument"] as? [String: Any])?["uri"] as? String, let url = URL(string: uri) else { continue }

            documents.append(Document(url: url, edits: (entry["edits"] as? [Any] ?? []).compactMap(LanguageServerTextEdit.init(json:))))
        }
        for (uri, edits) in (edit["changes"] as? [String: Any] ?? [:]).sorted(by: { $0.key < $1.key }) {
            guard let url = URL(string: uri) else { continue }

            documents.append(Document(url: url, edits: (edits as? [Any] ?? []).compactMap(LanguageServerTextEdit.init(json:))))
        }
        self.documents = documents
    }
}

public struct LanguageServerCodeAction: Sendable, Hashable {
    public struct Command: Sendable, Hashable {
        public let name: String
        let argumentsJSON: Data
    }

    public let title: String
    public let kind: String?
    public let isPreferred: Bool
    public let edit: LanguageServerWorkspaceEdit?
    public let command: Command?
    let raw: Data

    init?(json: [String: Any]) {
        guard let title = json["title"] as? String, json["disabled"] == nil, let raw = try? JSONSerialization.data(withJSONObject: json) else { return nil }

        let command = (json["command"] as? [String: Any]) ?? (json["command"] is String ? json : nil)
        self.title = title
        kind = json["kind"] as? String
        isPreferred = json["isPreferred"] as? Bool ?? false
        edit = LanguageServerWorkspaceEdit(json: json["edit"])
        self.command = command.flatMap { object in
            (object["command"] as? String).map { Command(name: $0, argumentsJSON: (try? JSONSerialization.data(withJSONObject: object["arguments"] as? [Any] ?? [])) ?? Data("[]".utf8)) }
        }
        self.raw = raw
    }
}
