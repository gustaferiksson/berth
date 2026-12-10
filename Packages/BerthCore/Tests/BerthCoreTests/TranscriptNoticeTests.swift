@testable import BerthCore
import Foundation
import Testing

struct TranscriptNoticeTests {
    private let lines = [
        #"{"type":"user","uuid":"u1","message":{"content":"Run the build"}}"#,
        #"{"type":"assistant","uuid":"a1","message":{"content":[{"type":"text","text":"Started."}]}}"#,
        #"{"type":"user","uuid":"n1","origin":{"kind":"task-notification"},"message":{"content":"<task-notification><status>completed</status><summary>Build finished</summary></task-notification>"}}"#,
        #"{"type":"assistant","uuid":"a2","message":{"content":[{"type":"text","text":"Build is green."}]}}"#,
        #"{"type":"user","uuid":"n2","isMeta":true,"origin":{"kind":"peer","name":"reviewer","body":"Looks   good\nto me"},"message":{"content":"Another session says hi"}}"#,
        #"{"type":"system","uuid":"s1","subtype":"away_summary","isMeta":false,"content":"Fixed the build. (turn off recaps in /config)"}"#,
        #"{"type":"system","uuid":"s2","subtype":"informational","level":"warning","content":"Context is nearly full"}"#,
        #"{"type":"system","uuid":"s3","subtype":"scheduled_task_fire","prompt":"check CI","cron":"*/5 * * * *"}"#,
        #"{"type":"system","uuid":"s4","subtype":"agents_killed"}"#,
    ]

    private var entries: [RemoteEntry] { TranscriptTail.entries(in: Data((lines.joined(separator: "\n") + "\n").utf8), dropFirst: false, queue: []).entries }

    @Test func turnsNonHumanOpenersAndSystemRecordsIntoNotices() {
        let notices = entries.filter { $0.name == "notice" }

        #expect(notices.map(\.command) == ["task", "peer", "recap", "warning", "scheduled", "killed"])
        #expect(notices.map(\.text) == ["Build finished", "Looks good to me", "Fixed the build.", "Context is nearly full", "check CI", "Background agents stopped"])
        #expect(notices.map(\.detail) == ["completed", "reviewer", nil, nil, "*/5 * * * *", nil])
        #expect(notices.allSatisfy { $0.kind == .toolResult && $0.toolID == nil })
    }

    @Test func aLongRecapKeepsItsFullText() {
        let recap = Array(repeating: "Ledger export verified.", count: 40).joined(separator: " ")
        let line = #"{"type":"system","uuid":"s1","subtype":"away_summary","content":"\#(recap) (turn off recaps in /config)"}"#
        let notice = TranscriptTail.entries(in: Data((line + "\n").utf8), dropFirst: false, queue: []).entries.first { $0.name == "notice" }

        #expect(notice?.text == recap)
    }

    @Test func aNoticeOpensItsOwnTurnSoTheReplyDoesNotMergeIntoThePreviousOne() {
        let turns = Turn.turns(from: entries)

        #expect(turns.count == 7)
        #expect(turns[0].prompt?.text == "Run the build" && turns[0].parts.count == 1)
        #expect(turns[1].notice?.command == "task" && turns[1].parts.count == 1)
        #expect(turns[1].noticeSymbol == "checkmark.circle")
    }

    @Test func anOlderClientDecodesAndIgnoresTheNewShape() throws {
        let data = try JSONEncoder().encode(entries.filter { $0.name == "notice" })
        let decoded = try JSONDecoder().decode([RemoteEntry].self, from: data)

        #expect(decoded.count == 6 && decoded.allSatisfy { $0.kind == .toolResult && $0.name == "notice" })
    }
}
