import Foundation

enum SessionRecap {
    static let maxLength = 200
    private static var codeBlock: some RegexComponent<Substring> { /(?s)```.*?(?:```|$)/ }
    static let recapSuffix = " (turn off recaps in /config)"

    static func line(in records: [Record]) -> String? {
        for record in records.reversed() where record.isSidechain != true {
            if record.subtype == "away_summary", let recap = record.content?.replacing(recapSuffix, with: "").trimmingCharacters(in: .whitespacesAndNewlines), !recap.isEmpty {
                return String(recap.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(maxLength))
            }
            guard record.type == "assistant", record.message?.model != "<synthetic>",
                  let text = record.message?.content.last(where: { $0.type == "text" && $0.text?.contains(/\S/) == true })?.text,
                  let sentence = sentence(from: text)
            else { continue }

            return sentence
        }
        return nil
    }

    /// A question in the last paragraph, where an agent puts what it asks. One followed by a closing quote is only mentioned.
    static func question(in markdown: String) -> String? {
        let paragraphs = markdown.replacing(codeBlock, with: " ").split(separator: /\n\s*\n/)
        guard let last = paragraphs.last(where: { $0.contains(/\S/) }) else { return nil }

        let sentences = lines(in: String(last)).flatMap { $0.matches(of: /\S.*?[.!?](?=\s|$)/).map(\.output) }
        return sentences.first { $0.hasSuffix("?") }.map { String($0.prefix(maxLength)) }
    }

    static func sentence(from markdown: String) -> String? {
        let lines = lines(in: markdown)
        guard let first = lines.first, let last = lines.last else { return nil }

        let picked = last.hasSuffix("?") ? last.split(separator: /[.!?]\s+/).last.map(String.init) ?? last : first.firstMatch(of: /^.*?[.!?](?=\s|$)/).map { String($0.0) } ?? first
        return String(picked.prefix(maxLength))
    }

    private static func lines(in markdown: String) -> [String] {
        markdown
            .replacing(codeBlock, with: " ")
            .replacing(/\[([^\]]*)\]\([^)]*\)/) { String($0.1) }
            .replacing(/(?m)^\s*#{1,6}\s.*$/, with: "")
            .replacing(/(?m)^\s*(?:[-*>]|\d+[.)])\s+/, with: "")
            .replacing(/\*+|`|~~/, with: "")
            .split(whereSeparator: \.isNewline)
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            .filter { !$0.isEmpty }
    }
}
