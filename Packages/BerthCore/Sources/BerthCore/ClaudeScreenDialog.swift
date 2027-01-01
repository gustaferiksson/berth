import Foundation

public enum ClaudeScreenDialog {
    private struct Row {
        let number: Int
        let label: String
        var detail: [String]
    }

    public static func asksToLoadDevelopmentChannels(_ lines: [String]) -> Bool {
        let text = unwrapped(lines)
        return text.contains("WARNING: Loading development channels") && text.contains("❯ 1. I am using this for local development")
    }

    public static func selectsFolderTrust(_ lines: [String]) -> Bool? {
        let text = unwrapped(lines)
        guard text.contains(/Trust this (folder|repository)\?/), text.contains(/Yes, I trust this (folder|repository)/) else { return nil }

        return text.contains(/❯ Yes, I trust this/)
    }

    public static func declinedFolderTrust(_ lines: [String]) -> Bool {
        let text = lines.joined().filter { !$0.isWhitespace }
        return text.contains("didn'tstartbecausethisfolderisn'ttrusted") || text.contains("Processexited.Pressanykeytoclosetheterminal.")
    }

    public static func showsCodexCommandCenter(_ lines: [String]) -> Bool {
        lines.first { !$0.allSatisfy(\.isWhitespace) }?.contains(/^\s*(Agent c|C)ommand [cC]enter\s/) == true
    }

    public static func folderTrustQuestion(_ lines: [String]) -> PendingApproval? {
        folderTrust(in: lines).map { .question($0.text, $0.options.map { PendingApproval.Option(label: $0.label, detail: nil) }, takesText: false) }
    }

    private static var trustOption: Regex<(Substring, Substring)> { /^\s*(?:[❯›>]\s+)?(?:\d\.\s+)?((?:Yes|No), .+?|Trust and continue|Back to .+?)\s*$/ }

    // Claude's dialog starts below a rule, Codex's and Antigravity's with a heading
    private static func folderTrust(in lines: [String]) -> (text: String, options: [(label: String, isSelected: Bool)])? {
        let heading = lines.lastIndex { ["Folder access", "Accessing workspace:"].contains($0.trimmingCharacters(in: .whitespaces)) }
        let dialog = Array(lines[(heading ?? lines.lastIndex { isRule($0, "─") }.map { $0 + 1 } ?? 0)...])
        let optionRows = dialog.indices.filter { dialog[$0].firstMatch(of: trustOption) != nil }
        guard let first = optionRows.first, let last = optionRows.last else { return nil }

        let text = unwrapped(dialog)
        // Another Mac can size the terminal wider than this screen, which garbles the footer, so its words are not checked
        guard heading == nil ? text.hasPrefix("Trust ") && text.hasSuffix("esc to cancel") : first < last && dialog[(last + 1)...].count(where: { !$0.allSatisfy(\.isWhitespace) }) <= 3 else { return nil }

        var options: [(label: String, isSelected: Bool)] = []
        for line in dialog[first...] {
            let row = line.trimmingCharacters(in: .whitespaces)
            guard !row.hasPrefix("enter to confirm") else { break }

            if let match = line.firstMatch(of: trustOption) {
                options.append((match.1.hasPrefix("Back to ") ? "No, exit" : String(match.1), row.contains(/^[❯›>]/)))
            } else if heading == nil, !row.isEmpty {
                options[options.count - 1].label += " \(row)"
            }
        }
        let paragraphs = dialog[..<first].map { $0.trimmingCharacters(in: .whitespaces) }.split(whereSeparator: \.isEmpty).map { rows in
            guard rows.first?.hasPrefix("│") != true else { return rows.map { String($0.dropFirst(2)) }.joined().replacing("Opened from", with: "\nOpened from") }

            return rows.joined(separator: rows.first?.hasPrefix("/") == true || rows.first == "Folder access" ? "\n" : " ").replacing(/\s*Learn more$/, with: "")
        }
        return (paragraphs.joined(separator: "\n"), options)
    }

    // A narrow terminal breaks a dialog's sentences over several rows
    private static func unwrapped(_ lines: [String]) -> String {
        lines.joined(separator: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static var option: Regex<(Substring, Substring, Substring)> { /^\s*(?:❯\s*)?(\d+)\.\s+(.+?)\s*$/ }

    public static func approval(lines: [String]) -> PendingApproval {
        if let trust = folderTrustQuestion(lines) { return trust }
        guard let rule = lines.lastIndex(where: { isRule($0, "─") || isRule($0, "▔") }) else { return .unrepresentable(reason: "screen without a dialog") }

        let dialog = Array(lines[(rule + 1)...])
        let afterBox = (dialog.lastIndex { isRule($0, "╌") } ?? -1) + 1
        let text = unwrapped(dialog)
        guard text.contains("esc to cancel"),
              let firstOption = dialog[afterBox...].firstIndex(where: { $0.firstMatch(of: option) != nil }),
              let titleIndex = dialog.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }),
              titleIndex < firstOption
        else { return .unrepresentable(reason: "screen dialog not recognised") }

        let rows = rows(in: dialog[firstOption...])
        guard rows.map(\.number) == Array(1...max(rows.count, 1)) else { return .unrepresentable(reason: "screen dialog options not numbered 1 to \(rows.count)") }

        let title = dialog[titleIndex].trimmingCharacters(in: .whitespaces)
        let body = Array(dialog[(titleIndex + 1)..<firstOption])
        let boxRules = body.indices.filter { isRule(body[$0], "╌") }
        if let top = boxRules.first, let bottom = boxRules.last, top < bottom { return permission(title: title, body: body, box: top...bottom, rows: rows) }

        return question(title: title, body: body.map { $0.trimmingCharacters(in: .whitespaces) }, rows: rows, confirmsWithEnter: text.contains("enter to confirm"))
    }

    public static func selectedOption(lines: [String]) -> Int? {
        if let trust = folderTrust(in: lines) { return trust.options.firstIndex(where: \.isSelected).map { $0 + 1 } }

        return lines.last { $0.contains("❯") }.flatMap { $0.firstMatch(of: option) }.flatMap { Int($0.1) }
    }

    // Claude draws dialog and box rules from column 0 and indents everything inside, so an indented rule is content
    private static func isRule(_ line: String, _ character: Character) -> Bool {
        let rule = line.trimmingCharacters(in: .whitespaces)
        return line.first == character && rule.count >= 8 && rule.allSatisfy { $0 == character }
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

    private static func question(title: String, body: [String], rows: [Row], confirmsWithEnter: Bool) -> PendingApproval {
        guard !title.contains("☐"), !title.contains("✔"), !title.contains("←") else { return .unrepresentable(reason: "screen question with tabs") }
        guard !rows.contains(where: { $0.label.hasPrefix("[") || $0.label.hasPrefix("☐") || $0.label.hasPrefix("☒") }) else { return .unrepresentable(reason: "screen question with multi-select") }

        let options = rows.map { PendingApproval.Option(label: $0.label, detail: $0.detail.isEmpty ? nil : $0.detail.joined(separator: " ")) }
        let takesText = rows.last?.label.hasPrefix("Type something") == true
        if confirmsWithEnter, !takesText {
            let paragraphs = ([title] + body).split(whereSeparator: \.isEmpty).map { $0.joined(separator: " ") }
            return .question(paragraphs.joined(separator: "\n"), options, takesText: false)
        }
        guard takesText, rows.count > 1 else { return .unrepresentable(reason: "screen question without a Type something row") }

        let lines = body.filter { !$0.isEmpty }
        let isLayout = lines.allSatisfy { $0.hasPrefix("│") }
        let text = isLayout ? lines.map { String($0.dropFirst($0.hasPrefix("│ ") ? 2 : 1)) }.joined(separator: "\n").trimmingCharacters(in: .newlines) : lines.joined(separator: " ")
        guard !text.isEmpty else { return .unrepresentable(reason: "screen question without text") }

        return .question(text, options.dropLast())
    }

    private static func permission(title: String, body: [String], box: ClosedRange<Int>, rows: [Row]) -> PendingApproval {
        guard rows.first?.label.hasPrefix("Yes") == true, rows.last?.label.hasPrefix("No") == true else { return .unrepresentable(reason: "screen permission without Yes and No") }

        let target = body[(box.lowerBound + 1)..<box.upperBound]
            .map { String($0.hasPrefix(" ") ? $0.dropFirst() : Substring($0)).replacing(/\s+$/, with: "") }
            .joined(separator: "\n")
            .trimmingCharacters(in: .newlines)
        let detail = body[..<box.lowerBound].map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
        let tool = title.hasSuffix(" command") ? String(title.dropLast(" command".count)) : title
        return .permission(tool: tool, target: target, detail: detail.isEmpty ? nil : detail, edit: nil)
    }
}
