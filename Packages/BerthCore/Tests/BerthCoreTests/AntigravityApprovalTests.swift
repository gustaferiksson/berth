@testable import BerthCore
import Foundation
import SQLite3
import Testing

struct AntigravityApprovalTests {
    private let command = #"{"name":"run_command","args":{"CommandLine":"printf fixture","WaitMsBeforeAsync":5000,"toolSummary":"Print the fixture"}}"#
    private let commandApproval = PendingApproval.permission(tool: "Bash", target: "printf fixture", detail: "Print the fixture", edit: nil)
    private let result = #"{"type":"GENERIC","status":"DONE","content":"Command exited with code 0."}"#

    @Test func findsTheUnansweredCommandInCompleteTailLines() throws {
        let planner = #"{"type":"PLANNER_RESPONSE","tool_calls":[\#(command)]}"#
        #expect(try read([planner]) == commandApproval)
        #expect(try read([planner, result]) == nil)
        #expect(try read([planner], suffix: #"{"type":"GENERIC","status":"DONE""#) == commandApproval)
        #expect(try read([planner, #"{"type":"USER_INPUT"}"#]) == nil)
        #expect(try read([planner, #"{"type":"PLANNER_RESPONSE","content":"Done"}"#]) == nil)
        #expect(try read([planner, #"{"type":"PLANNER_RESPONSE","tool_calls":[]}"#]) == nil)

        let oversized = String(repeating: "x", count: Transcript.tailBytes)
        #expect(try read([oversized, planner]) == commandApproval)
        let cutPrefix = String(repeating: "x", count: 10)
        let tornTail = String(repeating: "{", count: Transcript.tailBytes - planner.utf8.count - 1)
        #expect(try read([cutPrefix + planner], suffix: tornTail) == nil)
        #expect(try read([cutPrefix, planner], suffix: tornTail) == commandApproval)
    }

    @Test func pairsResultsByOrderAndUsesTheFirstNonemptyStringArgumentByKey() throws {
        let unknown = #"{"name":"fixture_tool","args":{"count":3,"object":{"zLabel":"skip"},"array":["skip"],"empty":" ","zLabel":"First \"string\"","aLabel":"Second"}}"#
        let planner = #"{"type":"PLANNER_RESPONSE","tool_calls":[\#(command),\#(unknown)]}"#
        #expect(try read([planner]) == commandApproval)
        #expect(try read([planner, result]) == .permission(tool: "fixture_tool", target: "Second", detail: nil, edit: nil))
        #expect(try read([planner, result, result]) == nil)

        let noTarget = #"{"type":"PLANNER_RESPONSE","tool_calls":[{"name":"fixture_tool","args":{"count":3,"enabled":true,"empty":""}}]}"#
        #expect(try read([noTarget]) == .unrepresentable(reason: "fixture_tool without a target"))
    }

    @Test(arguments: ["Path", "TargetFile", "FilePath", "file_path", "AbsolutePath"]) func representsFileEditsAndCapsText(pathKey: String) throws {
        let edit = #"{"type":"PLANNER_RESPONSE","tool_calls":[{"name":"replace_file_content","args":{"Target":"old","\#(pathKey)":"/fixture/note.txt","Replacement":""}}]}"#
        #expect(try read([edit]) == .permission(tool: "replace_file_content", target: "/fixture/note.txt", detail: nil, edit: .init(old: "old", new: "")))

        let target = String(repeating: "x", count: TranscriptTail.maxText + 1)
        let detail = String(repeating: "y", count: TranscriptTail.maxDetail + 1)
        let planner = #"{"type":"PLANNER_RESPONSE","tool_calls":[{"name":"run_command","args":{"CommandLine":"\#(target)","toolSummary":"\#(detail)"}}]}"#
        #expect(try read([planner]) == .permission(tool: "Bash", target: String(target.dropLast()), detail: String(detail.dropLast()), edit: nil))
    }

    @Test func representsNamedFileTools() throws {
        let write = #"{"type":"PLANNER_RESPONSE","tool_calls":[{"name":"write_file","args":{"Path":"/fixture/new.txt","Content":"new file","Overwrite":false}}]}"#
        let edit = #"{"type":"PLANNER_RESPONSE","tool_calls":[{"name":"edit_file","args":{"Path":"/fixture/old.txt","Target":"old","Replacement":"new"}}]}"#
        let readFile = #"{"type":"PLANNER_RESPONSE","tool_calls":[{"name":"read_file","args":{"Path":"/fixture/read.txt","StartLine":2}}]}"#
        let missingPath = #"{"type":"PLANNER_RESPONSE","tool_calls":[{"name":"write_file","args":{"Content":"new file"}}]}"#
        #expect(try read([write]) == .permission(tool: "Write", target: "/fixture/new.txt", detail: nil, edit: .init(old: "", new: "new file")))
        #expect(try read([edit]) == .permission(tool: "Edit", target: "/fixture/old.txt", detail: nil, edit: .init(old: "old", new: "new")))
        #expect(try read([readFile]) == .permission(tool: "Read", target: "/fixture/read.txt", detail: nil, edit: nil))
        #expect(try read([missingPath]) == .unrepresentable(reason: "Write without a target"))
    }

    @Test func selectsTheParallelCallAtTheWaitingDatabaseIndex() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "agy-approval-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID().uuidString
        let logs = root.appending(path: "brain/\(id)/.system_generated/logs")
        let conversations = root.appending(path: "conversations")
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: conversations, withIntermediateDirectories: true)

        let transcript = logs.appending(path: "transcript_full.jsonl")
        let content = String(repeating: "x", count: 200 * 1024)
        let planner = #"{"step_index":14,"type":"PLANNER_RESPONSE","tool_calls":[\#(command),{"name":"write_file","args":{"Path":"/fixture/second.txt","Content":"\#(content)"}}]}"#
        try (planner + "\n").write(to: transcript, atomically: true, encoding: .utf8)
        #expect(AntigravityApproval.pending(transcript) == commandApproval)

        let url = conversations.appending(path: "\(id).db")
        var database: OpaquePointer?
        defer { #expect(sqlite3_close(database) == SQLITE_OK) }
        try #require(sqlite3_open(url.path, &database) == SQLITE_OK)
        try #require(sqlite3_exec(database, """
        PRAGMA journal_mode=WAL;
        CREATE TABLE steps(idx integer PRIMARY KEY, status integer NOT NULL);
        INSERT INTO steps VALUES (14, 3), (15, 2), (16, 9);
        """, nil, nil, nil) == SQLITE_OK)

        #expect(AntigravityApproval.stepStatus(in: url)?.index == 16)
        #expect(AntigravityApproval.pending(transcript) == .permission(tool: "Write", target: "/fixture/second.txt", detail: nil, edit: .init(old: "", new: String(content.prefix(TranscriptTail.maxText)))))

        try #require(sqlite3_exec(database, "UPDATE steps SET status = 9 WHERE idx = 15", nil, nil, nil) == SQLITE_OK)
        #expect(AntigravityApproval.stepStatus(in: url)?.index == 15)
        #expect(AntigravityApproval.pending(transcript) == commandApproval)
        let nextPrompt = #"{"step_index":17,"type":"USER_INPUT","content":"<USER_REQUEST>Next task</USER_REQUEST>"}"#
        try (planner + "\n" + nextPrompt + "\n").write(to: transcript, atomically: true, encoding: .utf8)
        #expect(AntigravityApproval.pending(transcript) == nil)
        try (planner + "\n").write(to: transcript, atomically: true, encoding: .utf8)
        try #require(sqlite3_exec(database, "UPDATE steps SET status = 3 WHERE status = 9", nil, nil, nil) == SQLITE_OK)
        #expect(AntigravityApproval.pending(transcript) == commandApproval)
    }

    private func read(_ lines: [String], suffix: String = "") throws -> PendingApproval? {
        let url = FileManager.default.temporaryDirectory.appending(path: "agy-approval-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        try (lines.joined(separator: "\n") + "\n" + suffix).write(to: url, atomically: true, encoding: .utf8)

        return Harness.antigravity.readApproval?(url)
    }
}
