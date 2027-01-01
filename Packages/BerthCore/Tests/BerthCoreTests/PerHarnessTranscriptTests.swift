@testable import BerthCore
import Foundation
import Testing

struct PerHarnessTranscriptTests {
    private static let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=="
    private let directory = FileManager.default.temporaryDirectory.appending(path: "berth-harness-\(UUID().uuidString)")

    private func write(_ lines: [String]) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: "\(UUID().uuidString).jsonl")
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
        return url
    }

    private func source(_ id: String, _ url: URL, _ agent: Agent) throws -> TranscriptSearchIndex.Source {
        let values = try url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        return TranscriptSearchIndex.Source(sessionID: id, url: url, modified: values.contentModificationDate ?? .now, size: values.fileSize ?? 0, agent: agent)
    }

    private let codexLines = [
        #"{"timestamp":"2026-01-02T10:00:00.000Z","type":"event_msg","payload":{"type":"user_message","message":"sketch the harbour walrus"}}"#,
        #"{"timestamp":"2026-01-02T10:00:05.000Z","type":"event_msg","payload":{"type":"agent_message","message":"drawing a pelican"}}"#,
        #"{"timestamp":"2026-01-02T10:00:06.000Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":1000,"cached_input_tokens":400,"output_tokens":50,"total_tokens":1050},"total_token_usage":{"total_tokens":1050}}}}"#,
        #"{"timestamp":"2026-01-02T10:00:07.000Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":1000,"cached_input_tokens":400,"output_tokens":50,"total_tokens":1050},"total_token_usage":{"total_tokens":1050}}}}"#,
        #"{"timestamp":"2026-01-02T10:00:08.000Z","type":"event_msg","payload":{"type":"token_count","info":null}}"#,
        #"{"timestamp":"2026-01-02T10:01:00.000Z","type":"compacted","payload":{"message":""}}"#,
        #"{"timestamp":"2026-01-02T10:02:00.000Z","type":"event_msg","payload":{"type":"patch_apply_end","call_id":"c1","success":true,"changes":{"/work/atlas/a.swift":{"type":"update","unified_diff":"@@\n-a\n+b"},"/work/atlas/old.swift":{"type":"update","unified_diff":"","move_path":"/work/atlas/new.swift"}}}}"#,
        #"{"timestamp":"2026-01-02T10:02:30.000Z","type":"event_msg","payload":{"type":"patch_apply_end","call_id":"c2","success":false,"changes":{"/work/atlas/failed.swift":{"type":"add","content":"x"}}}}"#,
        #"{"timestamp":"2026-01-02T10:03:00.000Z","type":"event_msg","payload":{"type":"entered_review_mode","user_facing_hint":"Reviewing the current changes"}}"#,
        #"{"timestamp":"2026-01-02T10:03:30.000Z","type":"event_msg","payload":{"type":"exited_review_mode","review_output":{"findings":[{"title":"x"},{"title":"y"}]}}}"#,
        #"{"timestamp":"2026-01-02T10:04:00.000Z","type":"event_msg","payload":{"type":"sub_agent_activity","agent_path":"/root/worker","kind":"completed"}}"#,
        #"{"timestamp":"2026-01-02T10:05:00.000Z","type":"response_item","payload":{"type":"function_call_output","call_id":"img1","output":[{"type":"input_text","text":"viewed"},{"type":"input_image","image_url":"data:image/png;base64,\#(Self.png)"}]}}"#,
    ]

    @Test func codexRolloutFeedsSearchAndStats() throws {
        var index = TranscriptSearchIndex()
        try index.index(source("codex-1", write(codexLines), .codex))

        let hits = index.search("pelican", in: [SessionSummary(id: "codex-1", cwd: "/work/atlas", title: "t", lastActivity: .now, agent: .codex)])
        let activity = try #require(index.activities["codex-1"])

        #expect(hits.map(\.id) == ["codex-1"])
        #expect(activity.prompts.count == 1)
        #expect(activity.replies.map(\.tokens) == [TokenUsage(input: 600, output: 50, cacheRead: 400)])
    }

    @Test func codexPatchesListEditedFilesAndSkipFailedOnes() throws {
        var edits = TranscriptEdits(agent: .codex)
        try edits.read(write(codexLines))

        #expect(edits.files == ["/work/atlas/a.swift", "/work/atlas/old.swift", "/work/atlas/new.swift"])
    }

    @Test func codexEntriesCarryCompactionNoticesAndImages() throws {
        let url = try write(codexLines)
        let entries = try #require(Harness.codex.readTranscript?(url, nil, [])).entries
        let notices = entries.filter { $0.name == "notice" }

        #expect(entries.contains { $0.name == "compaction" && $0.kind == .toolResult })
        #expect(notices.map(\.text) == ["Reviewing the current changes", "Review finished", "/root/worker"])
        #expect(notices.map(\.detail) == [nil, "2 findings", "completed"])
        let ref = try #require(entries.compactMap(\.imageRefs).first?.first)
        #expect(ref.id == "img1#0")
        #expect(Harness.codex.readImage(ref.id, .thumbnail, url, nil) != nil)
        #expect(Harness.codex.readImage("missing#0", .thumbnail, url, nil) == nil)
    }

    @Test func codexImagesStoredAsFileURLsLoad() throws {
        let transcript = try write([#"{"timestamp":"2026-01-02T10:00:00.000Z","type":"event_msg","payload":{"type":"item_completed","item":{"type":"ImageView","id":"view1","path":"\#(directory.appending(path: "tide chart.png").absoluteString)"}}}"#])
        let image = directory.appending(path: "tide chart.png")
        try #require(Data(base64Encoded: Self.png)).write(to: image)

        let entries = try #require(Harness.codex.readTranscript?(transcript, nil, [])).entries

        #expect(entries.compactMap(\.filePath) == [image.path])
        #expect(Harness.codex.readImage("view1#file", .thumbnail, transcript, nil) != nil)
    }

    @Test func codexImagesLoadFromTheScriptsOutputOnceTheirFilesAreGone() throws {
        let view = { (id: String) in #"{"timestamp":"2026-01-02T10:00:00.000Z","type":"event_msg","payload":{"type":"item_completed","item":{"type":"ImageView","id":"\#(id)","path":"/gone/\#(id).png"}}}"# }
        let output = { (images: [String]) in
            let blocks = images.map { #"{"type":"input_image","image_url":"data:image/png;base64,\#($0)"}"# }.joined(separator: ",")
            return #"{"timestamp":"2026-01-02T10:00:01.000Z","type":"response_item","payload":{"type":"custom_tool_call_output","call_id":"call1","output":[\#(blocks)]}}"#
        }
        let transcript = try write([view("first"), view("second"), output([Self.png, "AAAA"]), view("third"), output(["AAAA"])])

        #expect(["first", "second", "third"].map { Harness.codex.readImage("\($0)#file", .thumbnail, transcript, nil) != nil } == [true, false, false])
    }

    private let antigravityLines = [
        #"{"step_index":0,"type":"USER_INPUT","created_at":"2026-01-02T10:00:00Z","content":"<USER_REQUEST>chart the harbour walrus</USER_REQUEST>"}"#,
        #"{"step_index":1,"type":"PLANNER_RESPONSE","created_at":"2026-01-02T10:00:05Z","model":"m","input_tokens":900,"output_tokens":40,"cache_read_tokens":300,"content":"drawing a pelican","tool_calls":[{"name":"write_file","args":{"Path":"/work/atlas/a.swift","Content":"x"}},{"name":"edit_file","args":{"Path":"/work/atlas/b.swift","Target":"a","Replacement":"b"}},{"name":"read_file","args":{"Path":"/work/atlas/c.swift"}}]}"#,
        #"{"step_index":4,"type":"SYSTEM_MESSAGE","created_at":"2026-01-02T10:00:09Z","content":"<SYSTEM_MESSAGE>Context   was trimmed</SYSTEM_MESSAGE>"}"#,
    ]

    @Test func antigravityTranscriptFeedsSearchStatsAndEdits() throws {
        let url = try write(antigravityLines)
        var index = TranscriptSearchIndex()
        try index.index(source("agy-1", url, .antigravity))
        var edits = TranscriptEdits(agent: .antigravity)
        edits.read(url)

        let hits = index.search("walrus", in: [SessionSummary(id: "agy-1", cwd: "/work/atlas", title: "t", lastActivity: .now, agent: .antigravity)])
        let activity = try #require(index.activities["agy-1"])

        #expect(hits.map(\.id) == ["agy-1"])
        #expect(activity.prompts.count == 1)
        #expect(activity.replies.map(\.tokens) == [TokenUsage(input: 900, output: 40, cacheRead: 300)])
        #expect(edits.files == ["/work/atlas/a.swift", "/work/atlas/b.swift"])
    }

    @Test func antigravitySystemMessagesBecomeNotices() throws {
        let entries = try #require(Harness.antigravity.readTranscript?(write(antigravityLines), nil, [])).entries
        let notice = try #require(entries.first { $0.name == "notice" })

        #expect(notice.text == "Context was trimmed" && notice.command == "info")
    }

    @Test func antigravityHidesLongInjectedSystemMessages() throws {
        let injected = String(repeating: "invented instruction ", count: 40)
        let lines = antigravityLines + [#"{"step_index":5,"type":"SYSTEM_MESSAGE","created_at":"2026-01-02T10:00:10Z","content":"<SYSTEM_MESSAGE>\#(injected)</SYSTEM_MESSAGE>"}"#]
        let entries = try #require(Harness.antigravity.readTranscript?(write(lines), nil, [])).entries

        #expect(entries.filter { $0.name == "notice" }.map(\.text) == ["Context was trimmed"])
    }
}
