@testable import BerthCore
import Foundation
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

    private func read(_ lines: [String], suffix: String = "") throws -> PendingApproval? {
        let url = FileManager.default.temporaryDirectory.appending(path: "agy-approval-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        try (lines.joined(separator: "\n") + "\n" + suffix).write(to: url, atomically: true, encoding: .utf8)

        return Harness.antigravity.readApproval?(url)
    }
}
