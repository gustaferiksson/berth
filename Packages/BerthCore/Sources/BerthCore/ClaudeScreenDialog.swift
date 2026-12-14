import Foundation

public enum ClaudeScreenDialog {
    private struct Row {
        let number: Int
        let label: String
        var detail: [String]
    }

    private static var option: Regex<(Substring, Substring, Substring)> { /^\s*(?:❯\s*)?(\d+)\.\s+(.+?)\s*$/ }

    public static func approval(lines: [String]) -> PendingApproval {
        guard let rule = lines.lastIndex(where: { isRule($0, "─") }) else { return .unrepresentable(reason: "screen without a dialog") }

        let dialog = Array(lines[(rule + 1)...])
        guard dialog.joined(separator: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ").contains("esc to cancel"),
              let firstOption = dialog.firstIndex(where: { $0.firstMatch(of: option) != nil }),
              let titleIndex = dialog.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }),
              titleIndex < firstOption
        else { return .unrepresentable(reason: "screen dialog not recognised") }

        let rows = rows(in: dialog[firstOption...])
        guard rows.map(\.number) == Array(1...max(rows.count, 1)) else { return .unrepresentable(reason: "screen dialog options not numbered 1 to \(rows.count)") }

        let title = dialog[titleIndex].trimmingCharacters(in: .whitespaces)
        let body = dialog[(titleIndex + 1)..<firstOption].map { $0.trimmingCharacters(in: .whitespaces) }
        if body.contains(where: { $0.hasPrefix("Do you want to") }) { return permission(title: title, body: body, rows: rows) }

        return question(title: title, body: body, rows: rows)
    }

    private static func isRule(_ line: String, _ character: Character) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.count >= 8 && trimmed.allSatisfy { $0 == character }
    }

    private static func rows(in lines: ArraySlice<String>) -> [Row] {
        var rows: [Row] = []
        var labelColumn = 0
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let match = line.firstMatch(of: option), let number = Int(match.1) {
                rows.append(Row(number: number, label: String(match.2), detail: []))
                labelColumn = line.distance(from: line.startIndex, to: match.2.startIndex)
            } else if trimmed.isEmpty || line.prefix(while: { $0 == " " }).count < labelColumn {
                break
            } else if !rows.isEmpty {
                rows[rows.count - 1].detail.append(trimmed)
            }
        }
        return rows
    }

    private static func question(title: String, body: [String], rows: [Row]) -> PendingApproval {
        guard !title.contains("☐"), !title.contains("✔"), !title.contains("←") else { return .unrepresentable(reason: "screen question with tabs") }
        guard !rows.contains(where: { $0.label.hasPrefix("[") || $0.label.hasPrefix("☐") || $0.label.hasPrefix("☒") }) else { return .unrepresentable(reason: "screen question with multi-select") }
        guard let other = rows.last, other.label.hasPrefix("Type something"), rows.count > 1 else { return .unrepresentable(reason: "screen question without a Type something row") }

        let text = body.filter { !$0.isEmpty }.joined(separator: " ")
        guard !text.isEmpty else { return .unrepresentable(reason: "screen question without text") }

        return .question(text, rows.dropLast().map { PendingApproval.Option(label: $0.label, detail: $0.detail.isEmpty ? nil : $0.detail.joined(separator: " ")) })
    }

    private static func permission(title: String, body: [String], rows: [Row]) -> PendingApproval {
        guard rows.first?.label.hasPrefix("Yes") == true, rows.last?.label.hasPrefix("No") == true else { return .unrepresentable(reason: "screen permission without Yes and No") }

        let rules = body.indices.filter { isRule(body[$0], "╌") }
        guard rules.count >= 2 else { return .unrepresentable(reason: "screen permission without a boxed target") }

        let target = body[(rules[0] + 1)..<rules[1]].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let detail = body[..<rules[0]].filter { !$0.isEmpty }.joined(separator: " ")
        let tool = title.hasSuffix(" command") ? String(title.dropLast(" command".count)) : title
        return .permission(tool: tool, target: target, detail: detail.isEmpty ? nil : detail, edit: nil)
    }
}
