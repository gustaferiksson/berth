import Foundation
import SQLite3

enum AntigravityApproval {
    private struct Step: Decodable {
        struct Call: Decodable {
            let name: String?
            let args: CodexTranscript.Arguments?
        }

        let type: String
        let toolCalls: [Call]?

        enum CodingKeys: String, CodingKey {
            case type
            case toolCalls = "tool_calls"
        }
    }

    static func newestStatus(in url: URL) -> Int64? {
        let files = FileManager.default
        guard files.fileExists(atPath: url.path + "-wal"), files.fileExists(atPath: url.path + "-shm") else { return nil }

        var database: OpaquePointer?
        let opened = sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READONLY, nil)
        defer { sqlite3_close(database) }
        guard opened == SQLITE_OK, let database else { return nil }

        sqlite3_busy_timeout(database, 25)
        var statement: OpaquePointer?
        let prepared = sqlite3_prepare_v2(database, "SELECT status FROM steps ORDER BY idx DESC LIMIT 1", -1, &statement, nil)
        defer { sqlite3_finalize(statement) }
        guard prepared == SQLITE_OK, sqlite3_step(statement) == SQLITE_ROW, sqlite3_column_type(statement, 0) == SQLITE_INTEGER else { return nil }

        return sqlite3_column_int64(statement, 0)
    }

    static func pending(_ url: URL) -> PendingApproval? {
        guard let transcript = AntigravityTranscript(url) else { return nil }

        let decoder = JSONDecoder()
        var answered = 0
        for line in transcript.completeTail().reversed() {
            guard let step = try? decoder.decode(Step.self, from: line) else { continue }

            if step.type == "USER_INPUT" { return nil }

            if step.type == "GENERIC" {
                answered += 1
            }
            guard step.type == "PLANNER_RESPONSE" else { continue }
            guard let calls = step.toolCalls, answered < calls.count else { return nil }

            return approval(tool: calls[answered].name ?? "Tool call", values: calls[answered].args?.strings ?? [:])
        }
        return nil
    }

    private static func approval(tool: String, values: [String: String]) -> PendingApproval {
        let name = String(tool.prefix(TranscriptTail.maxDetail))
        let missingTarget = PendingApproval.unrepresentable(reason: "\(name) without a target")
        if tool == "run_command" {
            guard let command = values["CommandLine"], !command.allSatisfy(\.isWhitespace) else { return missingTarget }

            return .permission(
                tool: "Bash",
                target: String(command.prefix(TranscriptTail.maxText)),
                detail: values["toolSummary"].map { String($0.prefix(TranscriptTail.maxDetail)) },
                edit: nil
            )
        }

        let paths = ["Path", "TargetFile", "FilePath", "file_path", "AbsolutePath"].compactMap { values[$0] }
        if !paths.isEmpty || values["Target"] != nil && values["Replacement"] != nil {
            guard let path = paths.first(where: { !$0.allSatisfy(\.isWhitespace) }) else { return missingTarget }

            let edit: PendingApproval.Edit? = if let old = values["Target"], let new = values["Replacement"] {
                PendingApproval.Edit(old: String(old.prefix(TranscriptTail.maxText)), new: String(new.prefix(TranscriptTail.maxText)))
            } else {
                nil
            }
            return .permission(tool: name, target: String(path.prefix(TranscriptTail.maxText)), detail: nil, edit: edit)
        }

        guard let target = values.sorted(by: { $0.key < $1.key }).first(where: { !$0.value.allSatisfy(\.isWhitespace) })?.value else { return missingTarget }

        return .permission(tool: name, target: String(target.prefix(TranscriptTail.maxText)), detail: nil, edit: nil)
    }
}
