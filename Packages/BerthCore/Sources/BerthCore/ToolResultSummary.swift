import Foundation

public struct ToolResultSummary: Sendable, Equatable {
    public let text: String
    public let moreLines: Int
    public let isError: Bool

    public init(text: String, moreLines: Int, isError: Bool) {
        self.text = text
        self.moreLines = moreLines
        self.isError = isError
    }
}

public struct ToolCallDetails: Sendable {
    public let summary: ToolResultSummary?
    public let arguments: String
    public let diff: [ToolDiffRow]
}

public extension ToolCall {
    private static let home = FileManager.default.homeDirectoryForCurrentUser.path

    var details: ToolCallDetails {
        let rows: [ToolDiffRow] = if result?.isError == false, let hunks = result?.hunks {
            ToolDiff.rows(hunks: hunks)
        } else if result?.isError == false, use.name == "Edit", let old = use.oldText, let new = use.newText {
            ToolDiff.rows(old: old, new: new)
        } else if result?.isError == false, use.name == "Write", let content = use.newText {
            ToolDiff.rows(old: "", new: content)
        } else {
            []
        }
        return ToolCallDetails(summary: resultSummary(rows: rows), arguments: arguments, diff: rows)
    }

    var resultSummary: ToolResultSummary? { details.summary }

    var scriptCode: String? {
        if use.name == "Script" { return use.text.isEmpty ? nil : use.text }
        guard use.name == "REPL", let object = try? JSONSerialization.jsonObject(with: Data(use.text.utf8)) as? [String: Any], let code = object["code"] as? String, !code.isEmpty else { return nil }

        return code
    }

    private func resultSummary(rows: [ToolDiffRow]) -> ToolResultSummary? {
        guard let result else { return nil }

        let lines = result.text.split(separator: "\n", omittingEmptySubsequences: true).map { $0.trimmingCharacters(in: .whitespaces) }
        let first = lines.first.map { String($0.prefix(200)) } ?? ""
        if let task = movedToBackgroundTask { return ToolResultSummary(text: "Moved to background (task \(task))", moreLines: 0, isError: false) }

        let lineTotal = result.lineCount ?? lines.count
        if result.isError { return ToolResultSummary(text: first.isEmpty ? "Failed" : first, moreLines: max(0, lineTotal - 1), isError: true) }

        if use.name == "REPL" || use.name == "TaskStop" { return nil }
        if first.hasPrefix("<system>") { return ToolResultSummary(text: "Done", moreLines: 0, isError: false) }

        if use.name == "Edit", result.hunks == nil, use.fullLength != nil { return ToolResultSummary(text: "Large edit", moreLines: 0, isError: false) }

        if use.name == "Edit", result.hunks != nil || use.oldText != nil, result.hunks != nil || use.newText != nil {
            let added = rows.count { $0.kind == .added }
            let removed = rows.count { $0.kind == .removed }
            let parts = [added > 0 ? "Added \(added) \(added == 1 ? "line" : "lines")" : nil, removed > 0 ? "\(added > 0 ? "removed" : "Removed") \(removed) \(removed == 1 ? "line" : "lines")" : nil].compactMap(\.self)
            return ToolResultSummary(text: parts.isEmpty ? "No changes" : parts.joined(separator: ", "), moreLines: 0, isError: false)
        }
        if use.name == "Write", use.newText != nil {
            let count = use.totalLineCount
            return ToolResultSummary(text: "Wrote \(count) \(count == 1 ? "line" : "lines")", moreLines: 0, isError: false)
        }
        if kind == .read {
            if result.imageRefs != nil { return ToolResultSummary(text: "Read image", moreLines: 0, isError: false) }

            return ToolResultSummary(text: "Read \(lineTotal) \(lineTotal == 1 ? "line" : "lines")", moreLines: 0, isError: false)
        }
        if kind == .search, !first.hasPrefix("Found") {
            return ToolResultSummary(text: lines.isEmpty ? "No matches" : "\(lineTotal) \(lineTotal == 1 ? "result" : "results")", moreLines: 0, isError: false)
        }
        return ToolResultSummary(text: first.isEmpty ? "Done" : first, moreLines: max(0, lineTotal - 1), isError: false)
    }

    var displayName: String {
        let renamed = ["Edit": "Update", "MultiEdit": "Update", "Grep": "Search", "Glob": "Search", "Task": "Agent", "WebFetch": "Fetch", "WebSearch": "Web Search", "SendMessage": "Message", "TaskStop": "Stopped", "ListAgents": "List Agents", "EnterWorktree": "Enter Worktree", "ExitWorktree": "Exit Worktree", "SendUserFile": "Send File", "CronCreate": "Schedule", "CronDelete": "Cancel Schedule", "ScheduleWakeup": "Wake Up", "ImageGen": "Generate Image"]
        guard let name = use.name else { return "Tool" }

        if name == "advisor" { return "Advisor" }

        if name == "REPL" || name == "Script" { return use.detail.flatMap { $0.isEmpty ? nil : $0 } ?? "Script" }

        if let renamed = renamed[name] { return renamed }

        let parts = name.components(separatedBy: "__")
        return parts.count > 2 ? "\(parts[1]) \(parts[2])" : name
    }

    var arguments: String {
        if use.name == "REPL" { return "" }
        if let stoppedTaskID { return stoppedTaskID }
        if let command = use.command { return String(command.prefix { $0 != "\n" }) }
        if let path = use.filePath { return path.replacing(Self.home, with: "~") }
        return use.detail ?? ""
    }
}
