import Foundation
import SQLite3

enum AntigravityApproval {
    static func stepStatus(in url: URL) -> (index: Int, status: Int64)? {
        let files = FileManager.default
        guard files.fileExists(atPath: url.path + "-wal"), files.fileExists(atPath: url.path + "-shm") else { return nil }

        var database: OpaquePointer?
        let opened = sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READONLY, nil)
        defer { sqlite3_close(database) }
        guard opened == SQLITE_OK, let database else { return nil }

        sqlite3_busy_timeout(database, 25)
        var statement: OpaquePointer?
        let prepared = sqlite3_prepare_v2(database, """
        SELECT idx, status FROM steps
        WHERE idx = COALESCE((SELECT MIN(idx) FROM steps WHERE status = 9), (SELECT MAX(idx) FROM steps))
        LIMIT 1
        """, -1, &statement, nil)
        defer { sqlite3_finalize(statement) }
        guard prepared == SQLITE_OK, sqlite3_step(statement) == SQLITE_ROW,
              sqlite3_column_type(statement, 0) == SQLITE_INTEGER, sqlite3_column_type(statement, 1) == SQLITE_INTEGER
        else { return nil }

        return (Int(sqlite3_column_int64(statement, 0)), sqlite3_column_int64(statement, 1))
    }

    static func pending(_ url: URL) -> PendingApproval? {
        guard let transcript = AntigravityTranscript(url) else { return nil }

        let waiting = waitingIndex(forTranscript: url)
        let decoder = JSONDecoder()
        var answered = 0
        for line in transcript.completeTail(byteCount: 4 * 1024 * 1024).reversed() {
            guard let step = try? decoder.decode(AntigravityTranscript.Step.self, from: line) else { continue }

            if step.type == "USER_INPUT" { return nil }

            if let waiting {
                guard step.type == "PLANNER_RESPONSE", let index = step.index, index >= 0, index < waiting,
                      let calls = step.toolCalls, waiting - index <= calls.count
                else { continue }

                return approval(for: calls[waiting - index - 1])
            }

            if step.type == "GENERIC" {
                answered += 1
            }
            guard step.type == "PLANNER_RESPONSE" else { continue }
            guard let calls = step.toolCalls, answered < calls.count else { return nil }

            return approval(for: calls[answered])
        }
        return nil
    }

    private static func waitingIndex(forTranscript url: URL) -> Int? {
        let logs = url.deletingLastPathComponent()
        let generated = logs.deletingLastPathComponent()
        let session = generated.deletingLastPathComponent()
        let brain = session.deletingLastPathComponent()
        guard url.lastPathComponent == "transcript_full.jsonl", logs.lastPathComponent == "logs",
              generated.lastPathComponent == ".system_generated", brain.lastPathComponent == "brain"
        else { return nil }

        let database = brain.deletingLastPathComponent().appending(path: "conversations/\(session.lastPathComponent).db")
        guard let row = stepStatus(in: database), row.status == 9 else { return nil }

        return row.index
    }

    private static func approval(for call: AntigravityTranscript.Step.ToolCall) -> PendingApproval {
        let name = String(call.displayName.prefix(TranscriptTail.maxDetail))
        let values = call.args?.strings ?? [:]
        let missingTarget = PendingApproval.unrepresentable(reason: "\(name) without a target")
        if call.name == "run_command" {
            guard let command = values["CommandLine"], !command.allSatisfy(\.isWhitespace) else { return missingTarget }

            return .permission(
                tool: name,
                target: String(command.prefix(TranscriptTail.maxText)),
                detail: values["toolSummary"].map { String($0.prefix(TranscriptTail.maxDetail)) },
                edit: nil
            )
        }

        let paths = ["Path", "TargetFile", "FilePath", "file_path", "AbsolutePath"].compactMap { values[$0] }
        if ["read_file", "edit_file", "write_file"].contains(call.name) || !paths.isEmpty || values["Target"] != nil && values["Replacement"] != nil {
            guard let path = paths.first(where: { !$0.allSatisfy(\.isWhitespace) }) else { return missingTarget }

            let edit: PendingApproval.Edit? = if call.name == "write_file", let content = values["Content"] {
                PendingApproval.Edit(old: "", new: String(content.prefix(TranscriptTail.maxText)))
            } else if let old = values["Target"], let new = values["Replacement"] {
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
