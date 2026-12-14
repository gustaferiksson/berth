@testable import BerthCore
import Foundation
import Testing

struct DelegateCallTests {
    private let delegate = #"{"delegateId":"a1b2c3d4","harness":"codex","note":"Running in the background.","status":"starting","title":"Check the totals"}"#

    private func card(in entries: [RemoteEntry]) throws -> ToolCall {
        let parts = Turn.turns(from: [RemoteEntry(id: "prompt", kind: .prompt, text: "Delegate the totals check")] + entries).flatMap(\.parts)
        let cards = parts.flatMap { part -> [ToolCall] in
            guard case let .cards(calls) = part else { return [] }

            return calls
        }
        return try #require(cards.first)
    }

    private func write(_ lines: [String]) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "delegate-call-\(UUID().uuidString).jsonl")
        try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    @Test func aCodeModeCallCarriesItsDelegateAsResultText() throws {
        let prompt = String(repeating: "Recount every invoice line. ", count: 200)
        let lines = [
            #"{"type":"assistant","uuid":"use","timestamp":"2026-11-01T10:00:00.000Z","isVirtual":true,"message":{"role":"assistant","content":[{"type":"tool_use","id":"repl_1","name":"mcp__berth__delegate_task","input":{"harness":"codex","model":"gpt-test","prompt":"\#(prompt)","title":"Check the totals"}}]}}"#,
            #"{"type":"user","uuid":"result","timestamp":"2026-11-01T10:00:01.000Z","isVirtual":true,"message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"repl_1","content":""}]},"toolUseResult":\#(delegate)}"#,
        ]
        let entries = TranscriptTail.entries(in: Data((lines.joined(separator: "\n") + "\n").utf8), dropFirst: false, queue: []).entries
        let call = try card(in: entries)

        #expect(call.kind == .delegate)
        #expect(call.cardTitle == "Check the totals")
        #expect(call.result?.text == delegate)
        #expect(call.delegate?.delegateId == "a1b2c3d4")
    }

    @Test func aCodexMcpToolCallItemIsADelegateCard() throws {
        let item = try #"{"type":"McpToolCall","id":"call_7","server":"berth","tool":"delegate_task","arguments":{"harness":"codex","prompt":"Recount the invoices","title":"Check the totals"},"status":"completed","result":{"content":[{"type":"text","text":\#(String(decoding: JSONEncoder().encode(delegate), as: UTF8.self))}],"isError":false}}"#
        let url = try write([#"{"timestamp":"2026-01-02T10:00:00.100Z","type":"event_msg","payload":{"type":"item_completed","item":\#(item)}}"#])
        defer { try? FileManager.default.removeItem(at: url) }
        let call = try card(in: #require(CodexTranscript.read(url, after: nil, queue: [])).entries)

        #expect(call.use.name == "mcp__berth__delegate_task")
        #expect(call.kind == .delegate)
        #expect(call.use.text == #"{"harness":"codex","prompt":"Recount the invoices","title":"Check the totals"}"#)
        #expect(call.cardTitle == "Check the totals")
        #expect(call.result?.text == delegate)
    }

    @Test func aCodexMcpToolCallOnAnotherServerIsAnMcpRow() throws {
        let item = #"{"type":"McpToolCall","id":"call_8","server":"tracker","tool":"list_issues","arguments":{"query":"export"},"status":"completed","result":{"content":[{"type":"text","text":"2 issues"}],"isError":false}}"#
        let url = try write([#"{"timestamp":"2026-01-02T10:00:00.100Z","type":"event_msg","payload":{"type":"item_completed","item":\#(item)}}"#])
        defer { try? FileManager.default.removeItem(at: url) }
        let entries = try #require(CodexTranscript.read(url, after: nil, queue: [])).entries
        let call = ToolCall(use: entries[0], result: entries[1])

        #expect(call.kind == .mcp)
        #expect(call.subject == "list_issues on tracker")
        #expect(call.result?.text == "2 issues")
    }

    @Test func anAntigravityCallMcpToolIsADelegateCard() throws {
        let arguments = try String(decoding: JSONEncoder().encode(#"{"harness":"claude","prompt":"Recount the invoices","title":"Check the totals"}"#), as: UTF8.self)
        let content = try String(decoding: JSONEncoder().encode(delegate), as: UTF8.self)
        let url = try write([
            #"{"step_index":2,"type":"PLANNER_RESPONSE","tool_calls":[{"name":"call_mcp_tool","args":{"Arguments":\#(arguments),"ServerName":"\"berth\"","ToolName":"\"delegate_task\""}}]}"#,
            #"{"step_index":3,"type":"GENERIC","status":"DONE","content":\#(content)}"#,
        ])
        defer { try? FileManager.default.removeItem(at: url) }
        let call = try card(in: #require(AntigravityTranscript.read(url, after: nil, queue: [])).entries)

        #expect(call.use.name == "mcp__berth__delegate_task")
        #expect(call.use.text == #"{"harness":"claude","prompt":"Recount the invoices","title":"Check the totals"}"#)
        #expect(call.kind == .delegate)
        #expect(call.cardTitle == "Check the totals")
        #expect(call.result?.text == delegate)
        #expect(call.delegate?.title == "Check the totals")
    }
}
