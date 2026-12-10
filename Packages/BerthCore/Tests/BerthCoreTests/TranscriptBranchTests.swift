@testable import BerthCore
import Foundation
import Testing

struct TranscriptBranchTests {
    private func entry(_ id: String, _ kind: RemoteEntry.Kind, parent: String?, record: String? = nil, text: String = "text", toolID: String? = nil) -> RemoteEntry {
        var entry = RemoteEntry(id: id, kind: kind, text: text, toolID: toolID, name: kind == .toolUse ? "Bash" : nil)
        entry.recordID = record ?? id
        entry.parentID = parent
        return entry
    }

    private func line(_ uuid: String, parent: String?, type: String, body: String, after: String = "") -> String {
        let parentJSON = parent.map { #""\#($0)""# } ?? "null"
        return #"{"parentUuid":\#(parentJSON),"isSidechain":false,\#(body),"type":"\#(type)","uuid":"\#(uuid)","timestamp":"2026-01-01T10:00:00.000Z"\#(after)}"#
    }

    private func toolResult(_ uuid: String, parent: String, toolID: String) -> String {
        line(uuid, parent: parent, type: "user", body: #""message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"\#(toolID)","content":"ok"}]}"#, after: #","toolUseResult":{"uuid":"nested-\#(uuid)","stdout":"\#(String(repeating: "x", count: 5000))"}"#)
    }

    private func toolUse(_ uuid: String, parent: String, toolID: String) -> String {
        line(uuid, parent: parent, type: "assistant", body: #""message":{"content":[{"type":"tool_use","id":"\#(toolID)","name":"Bash","input":{"command":"ls"}}]}"#)
    }

    private func user(_ uuid: String, parent: String?, text: String) -> String {
        line(uuid, parent: parent, type: "user", body: #""message":{"role":"user","content":"\#(text)"}"#)
    }

    private func assistant(_ uuid: String, parent: String?, text: String) -> String {
        line(uuid, parent: parent, type: "assistant", body: #""message":{"content":[{"type":"text","text":"\#(text)"}]}"#)
    }

    private func parse(_ lines: [String], includeSidechain: Bool = false) -> [RemoteEntry] {
        TranscriptTail.entries(in: Data((lines.joined(separator: "\n") + "\n").utf8), dropFirst: false, queue: [], includeSidechain: includeSidechain, includesCompaction: true).entries
    }

    private func turnIDs(_ entries: [RemoteEntry]) -> [String] {
        Turn.turns(from: entries).map(\.id)
    }

    @Test func recordsEachRecordIDAndTheNearestAncestorThatShowsUp() {
        let attachment = line("att", parent: "a1", type: "attachment", body: #""attachment":{"type":"hook_success"}"#)
        let entries = parse([
            user("u1", parent: nil, text: "First"),
            assistant("a1", parent: "u1", text: "Reply"),
            attachment,
            user("u2", parent: "att", text: "Second"),
            user("u3", parent: "missing", text: "Third"),
        ])

        #expect(entries.map(\.recordID) == ["u1", "a1", "u2", "u3"])
        #expect(entries.map(\.parentID) == [nil, "u1", "a1", "missing"])
        #expect(entries[1].id == "a1-0")
    }

    @Test func findsTheTopLevelUUIDAfterALargeToolResultWithUUIDsOfItsOwn() {
        let entries = parse([
            user("u1", parent: nil, text: "Run it"),
            toolUse("a1", parent: "u1", toolID: "t1"),
            toolResult("r1", parent: "a1", toolID: "t1"),
            assistant("a2", parent: "r1", text: "Done"),
        ])

        #expect(entries.map(\.recordID) == ["u1", "a1", "r1", "a2"])
        #expect(entries.map(\.parentID) == [nil, "u1", "a1", "r1"])
    }

    @Test func neverHidesMoreThanTheAbandonedBranchWhenTheChainIsSplitAcrossChunks() {
        let attachment = line("att", parent: "a2", type: "attachment", body: #""attachment":{"type":"hook_success"}"#)
        let lines = [
            user("u1", parent: nil, text: "First"),
            toolUse("a1", parent: "u1", toolID: "t1"),
            toolResult("r1", parent: "a1", toolID: "t1"),
            assistant("a2", parent: "r1", text: "Reply"),
            attachment,
            user("old", parent: "att", text: "Old wording"),
            toolUse("a3", parent: "old", toolID: "t2"),
            toolResult("r2", parent: "a3", toolID: "t2"),
            assistant("a4", parent: "r2", text: "Old reply"),
            user("new", parent: "att", text: "New wording"),
            assistant("a5", parent: "new", text: "New reply"),
        ]
        let whole = Turn.removingAbandonedBranches(from: parse(lines))
        let abandoned: Set = ["old", "a3-0", "r2-0", "a4-0"]

        #expect(Set(parse(lines).map(\.id)).subtracting(whole.map(\.id)) == abandoned)
        for split in 1..<lines.count {
            let combined = parse(Array(lines[..<split])) + parse(Array(lines[split...]))
            let hidden = Set(combined.map(\.id)).subtracting(Turn.removingAbandonedBranches(from: combined).map(\.id))

            #expect(hidden.isSubset(of: abandoned), "split at \(split) hid \(hidden.subtracting(abandoned))")
        }
    }

    @Test func hidesTheBranchARewindLeftBehind() {
        let entries = [
            entry("p1", .prompt, parent: nil),
            entry("r1", .reply, parent: "p1"),
            entry("p2", .prompt, parent: "r1", text: "old wording"),
            entry("r2", .reply, parent: "p2"),
            entry("use", .toolUse, parent: "r2", toolID: "t1"),
            entry("res", .toolResult, parent: "use", toolID: "t1"),
            entry("p3", .prompt, parent: "r1", text: "new wording"),
            entry("r3", .reply, parent: "p3"),
        ]

        #expect(turnIDs(entries) == ["p1", "p3"])
        #expect(Turn.turns(from: entries).last?.prompt?.text == "new wording")
    }

    @Test func keepsOnlyTheLastOfThreeAndOfSevenPrompts() {
        let fork = { (count: Int) in
            [entry("r0", .reply, parent: nil)] + (1...count).flatMap { number in
                [entry("p\(number)", .prompt, parent: "r0"), entry("r\(number)", .reply, parent: "p\(number)")]
            }
        }

        #expect(turnIDs(fork(3)) == ["r0", "p3"])
        #expect(turnIDs(fork(7)) == ["r0", "p7"])
    }

    @Test func keepsParallelToolCallsThatForkTheChain() {
        let entries = [
            entry("p1", .prompt, parent: nil),
            entry("use1", .toolUse, parent: "p1", toolID: "t1"),
            entry("use2", .toolUse, parent: "use1", toolID: "t2"),
            entry("res1", .toolResult, parent: "use1", toolID: "t1"),
            entry("res2", .toolResult, parent: "use2", toolID: "t2"),
            entry("r1", .reply, parent: "res2"),
        ]

        #expect(Turn.removingAbandonedBranches(from: entries) == entries)
    }

    @Test func keepsBothPromptsWhenTheLaterWorkContinuesTheEarlierOne() {
        let entries = [
            entry("r0", .reply, parent: nil),
            entry("p1", .prompt, parent: "r0"),
            entry("p2", .prompt, parent: "r0"),
            entry("r1", .reply, parent: "p1"),
        ]

        #expect(Turn.removingAbandonedBranches(from: entries) == entries)
    }

    @Test func keepsAnInterruptionMarkerBesideTheNextPrompt() {
        let entries = [
            entry("r0", .reply, parent: nil),
            entry("stop", .prompt, parent: "r0", text: "[Request interrupted by user]"),
            entry("p1", .prompt, parent: "r0"),
        ]

        #expect(Turn.removingAbandonedBranches(from: entries) == entries)
    }

    @Test func keepsEverythingWhenAParentIsOutsideTheWindow() {
        let tail = [entry("p3", .prompt, parent: "outside"), entry("r3", .reply, parent: "p3")]
        let earlier = [entry("p2", .prompt, parent: "outside"), entry("r2", .reply, parent: "p2")]

        #expect(Turn.removingAbandonedBranches(from: tail) == tail)
        #expect(Turn.removingAbandonedBranches(from: earlier) == earlier)
        #expect(turnIDs(earlier + tail) == ["p3"])
    }

    @Test func keepsHistoryBeforeACompactionThatRestartsTheChain() {
        let entries = parse([
            user("u1", parent: nil, text: "Before"),
            assistant("a1", parent: "u1", text: "Before reply"),
            line("boundary", parent: nil, type: "system", body: #""subtype":"compact_boundary","logicalParentUuid":"a1""#),
            user("u2", parent: "boundary", text: "After"),
        ])

        #expect(turnIDs(entries) == ["u1", "boundary", "u2"])
    }

    @Test func keepsSidechainsAndTheirOwnChain() {
        let sidechain = { (uuid: String, parent: String?, text: String) in
            assistant(uuid, parent: parent, text: text).replacing(#""isSidechain":false"#, with: #""isSidechain":true"#)
        }
        let entries = parse([
            user("u1", parent: nil, text: "Main"),
            sidechain("s1", nil, "Side one"),
            assistant("a1", parent: "u1", text: "Main reply"),
            sidechain("s2", "s1", "Side two"),
        ], includeSidechain: true)

        #expect(entries.count == 4)
        #expect(Turn.removingAbandonedBranches(from: entries) == entries)
        #expect(parse([sidechain("s1", nil, "Hidden")]).isEmpty)
    }

    @Test func neverPrunesEntriesWithoutRecordIDs() {
        let entries = [
            RemoteEntry(id: "step-1", kind: .prompt, text: "one"),
            RemoteEntry(id: "step-2", kind: .prompt, text: "two"),
        ]

        #expect(Turn.removingAbandonedBranches(from: entries) == entries)
    }

    @Test func rebuildsInsteadOfAppendingARewoundPrompt() {
        let first = [entry("r0", .reply, parent: nil), entry("p1", .prompt, parent: "r0"), entry("r1", .reply, parent: "p1")]
        let turns = Turn.turns(from: first)

        #expect(Turn.continuing(turns, with: [entry("p2", .prompt, parent: "r1")]) != nil)
        #expect(Turn.continuing(turns, with: [entry("p2", .prompt, parent: "r0")]) == nil)
    }

    @Test func oldClientsStillDecodeTheNewShapes() throws {
        struct LegacyEntry: Decodable {
            let id: String
            let kind: RemoteEntry.Kind
            let text: String
        }
        var stamped = RemoteEntry(id: "a1-0", kind: .reply, text: "Hi")
        stamped.recordID = "a1"
        stamped.parentID = "u1"
        let data = try JSONEncoder().encode(RemoteServerMessage.transcript(sessionID: "s", entries: [stamped], isContinuation: false, queued: nil, dequeued: nil, activity: nil, earlierStart: 4096))
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: [String: Any]])
        let payload = try #require(json["transcript"])
        let legacy = try JSONDecoder().decode([LegacyEntry].self, from: JSONSerialization.data(withJSONObject: #require(payload["entries"])))

        #expect(legacy.map(\.id) == ["a1-0"])
        #expect(payload["earlierStart"] as? Int == 4096)
        #expect(RemoteEntry.Kind(rawValue: "branch") == nil)
        #expect(RemoteKey.allCases.count == 13)
    }

    @Test func aNewPhoneReadsATranscriptFromAnOlderMac() throws {
        let old = Data(#"{"transcript":{"sessionID":"s","entries":[{"id":"x","kind":"reply","text":"Hi","isError":false}],"isContinuation":false}}"#.utf8)
        guard case let .transcript(_, entries, _, _, _, _, earlierStart) = try JSONDecoder().decode(RemoteServerMessage.self, from: old) else { throw CancellationError() }

        #expect(entries.first?.recordID == nil)
        #expect(earlierStart == nil)
        #expect(Turn.turns(from: entries).count == 1)
    }

    @Test func earlierMessagesRoundTrip() throws {
        let request = try JSONEncoder().encode(RemoteClientMessage.earlier(sessionID: "s", before: 900))
        let reply = try JSONEncoder().encode(RemoteServerMessage.earlier(sessionID: "s", before: 900, entries: [], start: nil))

        guard case let .earlier(_, before) = try JSONDecoder().decode(RemoteClientMessage.self, from: request),
              case let .earlier(_, echoed, entries, start) = try JSONDecoder().decode(RemoteServerMessage.self, from: reply)
        else { throw CancellationError() }

        #expect(before == 900)
        #expect(echoed == 900)
        #expect(entries.isEmpty)
        #expect(start == nil)
        #expect(RemoteHistoryFeature.name == "history")
    }
}
