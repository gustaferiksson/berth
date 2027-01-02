@testable import BerthCore
import Foundation
import Testing

struct TranscriptTailTests {
    private let lines = [
        #"{"type":"user","uuid":"u1","message":{"role":"user","content":"Rename the widget"}}"#,
        #"{"type":"assistant","uuid":"a1","message":{"content":[{"type":"thinking","thinking":"","signature":"eHh4eG5hcnJhdGlvbnh4eHg="},{"type":"text","text":"On it."},{"type":"tool_use","id":"t1","name":"Edit","input":{"file_path":"/w.swift","old_string":"old","new_string":"new"}}]}}"#,
        #"{"type":"user","uuid":"u2","message":{"content":[{"type":"tool_result","tool_use_id":"t1","content":[{"type":"text","text":"\#(String(repeating: "x", count: 5000))"}]}]}}"#,
        #"{"type":"assistant","uuid":"a2","message":{"content":[{"type":"tool_use","id":"t2","name":"Bash","input":{"command":"swift test"}}]}}"#,
        #"{"type":"api-request-blob","message":{"content":[{"type":"tool_use","id":"t9","name":"Bash","input":{"command":"rm"}}]}}"#,
        #"{"type":"assistant","uuid":"s1","isSidechain":true,"message":{"content":[{"type":"text","text":"subagent"}]}}"#,
        #"{"type":"user","uuid":"m1","isMeta":true,"message":{"content":"meta"}}"#,
    ]

    @Test func tellsADequeuedPromptFromARemovedOne() {
        let queueLines = [
            #"{"type":"queue-operation","operation":"enqueue","timestamp":"2026-01-01T00:00:00Z","content":"first"}"#,
            #"{"type":"queue-operation","operation":"enqueue","timestamp":"2026-01-01T00:00:01Z","content":"second"}"#,
            #"{"type":"queue-operation","operation":"remove","timestamp":"2026-01-01T00:00:02Z","content":"second"}"#,
            #"{"type":"queue-operation","operation":"dequeue","timestamp":"2026-01-01T00:00:03Z"}"#,
        ]
        let parsed = TranscriptTail.entries(in: Data((queueLines.joined(separator: "\n") + "\n").utf8), dropFirst: false, queue: [])

        #expect(parsed.dequeued == ["first"])
        #expect(parsed.queue.isEmpty)
    }

    @Test func rendersATailMadeOfScriptRecordsAndAHugeLine() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "session.jsonl")
        let huge = String(repeating: "x", count: 3 * 1024 * 1024)
        let records = [
            #"{"type":"user","uuid":"u1","timestamp":"2026-12-01T10:00:00.000Z","message":{"content":"Check the lantern"}}"#,
            #"{"type":"assistant","uuid":"a1","timestamp":"2026-12-01T10:00:01.000Z","message":{"content":[{"type":"tool_use","id":"toolu_1","name":"REPL","input":{"code":"await poll()"}}]}}"#,
            #"{"type":"assistant","uuid":"a2","timestamp":"2026-12-01T10:00:02.000Z","message":{"content":[{"type":"tool_use","id":"repl_1","name":"Bash","input":{"command":"ls"}}]}}"#,
            #"{"type":"user","uuid":"u2","timestamp":"2026-12-01T10:00:03.000Z","message":{"content":[{"type":"tool_result","tool_use_id":"repl_1","content":""}]},"toolUseResult":{"stdout":"\#(huge)","evalId":3,"asyncDispatched":true}}"#,
            #"{"type":"assistant","uuid":"a3","timestamp":"2026-12-01T10:00:04.000Z","message":{"content":[{"type":"tool_use","id":"toolu_2","name":"Poll","input":{}}]}}"#,
            #"{"type":"user","uuid":"u3","timestamp":"2026-12-01T10:00:05.000Z","isVirtual":true,"message":{"content":[{"type":"tool_result","tool_use_id":"toolu_2","content":"<event kind=\"repl-eval\">done</event>"}]}}"#,
            #"{"type":"assistant","uuid":"a4","timestamp":"2026-12-01T10:00:06.000Z","message":{"content":[{"type":"text","text":"Lantern is fine."}]}}"#,
        ]
        try Data((records.joined(separator: "\n") + "\n").utf8).write(to: url)

        let chunk = try #require(TranscriptTail.read(url, after: nil, includesCompaction: true))
        let turns = Turn.turns(from: chunk.entries)

        #expect(turns.count == 1)
        #expect(turns[0].prompt?.text == "Check the lantern")
        #expect(turns[0].parts.contains { if case .reply = $0 { true } else { false } })
    }

    @Test func findsASessionOnlyOnceTheIndexHasScannedItsFile() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let project = root.appending(path: "-work")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var index = TranscriptIndex(root: root)
        _ = index.refresh()
        try Data((lines[0] + "\n").utf8).write(to: project.appending(path: "sess-1.jsonl"))

        #expect(index.url(ofSession: "sess-1") == nil)

        _ = index.refresh()

        #expect(index.url(ofSession: "sess-1")?.lastPathComponent == "sess-1.jsonl")
    }

    @Test func readsConversationAndToolCalls() {
        let parsed = TranscriptTail.entries(in: Data((lines.joined(separator: "\n") + "\n").utf8), dropFirst: false, queue: [])
        #expect(parsed.entries.map(\.kind) == [.prompt, .reply, .toolUse, .toolResult, .toolUse])
        #expect(parsed.entries[0].text == "Rename the widget")
        #expect(parsed.entries[2].filePath == "/w.swift" && parsed.entries[2].oldText == "old" && parsed.entries[2].newText == "new")
        #expect(parsed.entries[3].toolID == "t1" && parsed.entries[3].text.count == TranscriptTail.maxText)
        #expect(parsed.entries[4].command == "swift test" && parsed.entries[4].toolID == "t2")
    }

    @Test func keepsADelegateResultBlockWholeSoConversationCanDrawACard() throws {
        let wake = DelegatePolicy.wakeMessage(for: ControlDelegate(delegateId: "abcd1234", status: .idle, harness: "codex", title: "Fix", summary: "All green"))
        let content = try String(decoding: JSONSerialization.data(withJSONObject: wake, options: .fragmentsAllowed), as: UTF8.self)
        let record = #"{"type":"user","uuid":"u1","timestamp":"2026-12-01T10:00:00.000Z","message":{"role":"user","content":"# + content + #"}}"#
        let parsed = TranscriptTail.entries(in: Data((record + "\n").utf8), dropFirst: false, queue: [])
        #expect(parsed.entries.count == 1)
        #expect(DelegatePolicy.results(in: parsed.entries[0].text).map(\.delegateId) == ["abcd1234"])
    }

    @Test func readsABerthChannelEventAsADelegateResultAndNoOtherChannelText() throws {
        let wake = DelegatePolicy.wakeMessage(for: ControlDelegate(delegateId: "abcd1234", status: .idle, harness: "codex", title: "Fix", summary: "All green"))
        let event = try String(decoding: JSONSerialization.data(withJSONObject: "<channel source=\"berth\" delegate_id=\"abcd1234\" status=\"idle\">\n\(wake)\n</channel>", options: .fragmentsAllowed), as: UTF8.self)
        let chat = try String(decoding: JSONSerialization.data(withJSONObject: "<channel source=\"telegram\">\nhello\n</channel>", options: .fragmentsAllowed), as: UTF8.self)
        let records = [
            #"{"type":"user","uuid":"u1","timestamp":"2026-12-01T10:00:00.000Z","isMeta":true,"origin":{"kind":"channel","server":"berth"},"message":{"role":"user","content":"# + event + #"}}"#,
            #"{"type":"attachment","uuid":"u2","timestamp":"2026-12-01T10:01:00.000Z","attachment":{"type":"queued_command","commandMode":"prompt","isMeta":true,"origin":{"kind":"channel","server":"berth"},"prompt":"# + event + #"}}"#,
            #"{"type":"user","uuid":"u3","timestamp":"2026-12-01T10:02:00.000Z","isMeta":true,"origin":{"kind":"channel","server":"telegram"},"message":{"role":"user","content":"# + chat + #"}}"#,
        ]
        let parsed = TranscriptTail.entries(in: Data((records.joined(separator: "\n") + "\n").utf8), dropFirst: false, queue: [])

        #expect(parsed.entries.map(\.kind) == [.prompt, .prompt])
        #expect(parsed.entries.map { DelegatePolicy.results(in: $0.text).map(\.delegateId) } == [["abcd1234"], ["abcd1234"]])
    }

    @Test func pullRequestNewsIsAnEventRowAndNeverAPrompt() throws {
        let news = ["checks failed", "merged"].enumerated().map { PullRequestNews(url: "https://github.com/acme/shop/pull/\($0.offset + 1)", event: $0.element, head: "abc123", task: "api") }
        let event = try String(decoding: JSONSerialization.data(withJSONObject: "<channel source=\"berth\">\n\(PullRequestNews.message(news))\n</channel>", options: .fragmentsAllowed), as: UTF8.self)
        let records = [
            #"{"type":"user","uuid":"u1","timestamp":"2026-12-01T10:00:00.000Z","isMeta":true,"origin":{"kind":"channel","server":"berth"},"message":{"role":"user","content":"# + event + #"}}"#,
            #"{"type":"attachment","uuid":"u2","timestamp":"2026-12-01T10:01:00.000Z","attachment":{"type":"queued_command","commandMode":"prompt","isMeta":true,"origin":{"kind":"channel","server":"berth"},"prompt":"# + event + #"}}"#,
        ]
        let entries = TranscriptTail.entries(in: Data((records.joined(separator: "\n") + "\n").utf8), dropFirst: false, queue: []).entries

        #expect(entries.map(\.kind) == [.toolResult, .toolResult])
        #expect(entries.map(\.name) == ["notice", "notice"])
        #expect(entries.map(\.text) == ["acme/shop#1 checks failed, acme/shop#2 merged", "acme/shop#1 checks failed, acme/shop#2 merged"])
        #expect(news.allSatisfy { $0.hasArrived(in: entries, since: .distantPast) })
    }

    @Test func groupsAnAdvisorCallWithTheToolsAroundIt() {
        let data = Data("""
        {"type":"user","uuid":"u1","timestamp":"2026-01-01T10:00:00.000Z","message":{"content":"Plan the lantern"}}
        {"type":"assistant","uuid":"a1","timestamp":"2026-01-01T10:00:01.000Z","message":{"id":"m1","content":[{"type":"tool_use","id":"t1","name":"Read","input":{"file_path":"/a.md"}}]}}
        {"type":"assistant","uuid":"a2","timestamp":"2026-01-01T10:00:02.000Z","message":{"id":"m2","content":[{"type":"server_tool_use","id":"srvtoolu_1","name":"advisor","input":{}}]}}
        {"type":"assistant","uuid":"a3","timestamp":"2026-01-01T10:00:14.000Z","message":{"id":"m2","content":[{"type":"advisor_tool_result","tool_use_id":"srvtoolu_1","content":{"type":"advisor_redacted_result","encrypted_content":"c2VjcmV0"}}]}}
        {"type":"assistant","uuid":"a4","timestamp":"2026-01-01T10:00:15.000Z","message":{"id":"m3","content":[{"type":"tool_use","id":"t2","name":"Bash","input":{"command":"ls"}}]}}

        """.utf8)
        let entries = TranscriptTail.entries(in: data, dropFirst: false, queue: []).entries
        let turns = Turn.turns(from: entries)

        #expect(entries.map(\.kind) == [.prompt, .toolUse, .toolUse, .toolResult, .toolUse])
        #expect(!entries.contains { $0.text.contains("c2VjcmV0") })
        #expect(turns[0].parts.count == 1)
        guard case let .work(calls) = turns[0].parts[0] else {
            Issue.record("Expected one work part")
            return
        }

        #expect(calls.map(\.kind) == [.read, .advisor, .command])
        #expect(calls[1].result?.date?.timeIntervalSince(calls[1].use.date ?? .distantFuture) == 12)
        #expect(ToolCall.summary(of: calls) == "Read 1 file, consulted the advisor, and ran 1 shell command")
    }

    @Test func resolvesTheAdvisorModelFromSettingsAndTheCatalog() {
        let catalog = Data(#"{"catalog":{"config":{"models":[{"id":"claude-fable-5-1"},{"id":"claude-fable-5-2"},{"id":"claude-opus-5-5"}]}}}"#.utf8)
        let name = { (setting: String) in AdvisorModel.name(settings: [Data(#"{"advisorModel":"\#(setting)"}"#.utf8)], catalogs: [catalog]) }

        #expect(name("fable") == "Fable 5.2")
        #expect(name("claude-opus-5-5") == "Opus 5.5")
        #expect(name("sonnet") == "Sonnet")
        #expect(AdvisorModel.name(settings: [Data("{}".utf8)], catalogs: [catalog]) == nil)
    }

    @Test func readsEarlierChunksBackToTheStartWithoutGapsOrDuplicates() throws {
        let padding = String(repeating: "x", count: 200)
        let records = (0..<40).map { number in
            number % 10 == 5
                ? #"{"type":"system","subtype":"compact_boundary","uuid":"b\#(number)","timestamp":"2026-01-01T10:00:00.000Z"}"#
                : #"{"type":"user","uuid":"p\#(number)","message":{"content":"Question \#(number) \#(padding)"}}"#
        }
        let data = Data((records.joined(separator: "\n") + "\n").utf8)
        let url = FileManager.default.temporaryDirectory.appending(path: "earlier-\(UUID().uuidString).jsonl")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let whole = TranscriptTail.entries(in: data, dropFirst: false, queue: [], includesCompaction: true).entries.map(\.id)
        let cut = data.count - 2500
        let tail = TranscriptTail.entries(in: Data(data[cut...]), dropFirst: true, queue: [], baseOffset: cut, includesCompaction: true)
        var ids = tail.entries.map(\.id)
        var before = tail.start
        var chunkStarts: [Int] = []
        while before > 0 {
            let chunk = try #require(TranscriptTail.readEarlier(url, before: before, maxBytes: 3000))
            #expect(chunk.start < before)
            ids = chunk.entries.map(\.id) + ids
            chunkStarts.append(chunk.start)
            before = chunk.start
        }

        #expect(ids == whole)
        #expect(chunkStarts.count >= 4)
        #expect(TranscriptTail.readEarlier(url, before: 0) == nil)
    }

    @Test func marksAnApiErrorReply() {
        let data = Data("""
        {"type":"assistant","uuid":"a1","isApiErrorMessage":true,"error":"unknown","message":{"content":[{"type":"text","text":"API Error: The lantern server is unreachable (ENOTFOUND)"}]}}
        {"type":"assistant","uuid":"a2","message":{"content":[{"type":"text","text":"All lit."}]}}

        """.utf8)
        let entries = TranscriptTail.entries(in: data, dropFirst: false, queue: []).entries

        #expect(entries.map(\.isError) == [true, false])
    }

    @Test func aUsageLimitEndsTheTurnWithAnErrorReply() {
        let data = Data("""
        {"type":"user","uuid":"u1","message":{"content":"Light the lantern"}}
        {"type":"assistant","uuid":"a1","isApiErrorMessage":true,"error":"rate_limit","apiErrorStatus":429,"message":{"model":"<synthetic>","content":[{"type":"text","text":"You've hit your session limit · resets 3pm"}]}}

        """.utf8)
        let entries = TranscriptTail.entries(in: data, dropFirst: false, queue: []).entries
        guard case let .reply(last)? = Turn.turns(from: entries).last?.parts.last else { Issue.record("no reply part"); return }

        #expect(last.isError && last.text == "You've hit your session limit · resets 3pm")
        #expect(LiveSession(pid: 1, sessionId: "s", cwd: "/fixture", status: "idle").activity == .idle)
    }

    @Test func skipsAStandaloneSystemReminderBeforeThePrompt() {
        let line = #"{"type":"user","uuid":"u1","message":{"content":[{"type":"text","text":" <system-reminder>\nA lantern is lit.\n</system-reminder>\n"},{"type":"text","text":"Sketch the island"}]}}"#
        let entries = TranscriptTail.entries(in: Data((line + "\n").utf8), dropFirst: false, queue: []).entries

        #expect(entries.map(\.text) == ["Sketch the island"])
    }

    @Test(arguments: [#"</pasted_content id="p1">"#, "</pasted_content>"]) func unwrapsAPromptRecordedAsOnePastedBlock(closing: String) {
        let text = "\\n\\n<pasted_content id=\\\"p1\\\">\\nrename the lantern\\nand light it" + closing.replacing("\"", with: "\\\"")
        let line = #"{"type":"user","uuid":"u1","message":{"content":[{"type":"text","text":"\#(text)"}]}}"#
        let entries = TranscriptTail.entries(in: Data((line + "\n").utf8), dropFirst: false, queue: []).entries

        #expect(entries.map(\.text) == ["rename the lantern\nand light it"])
    }

    @Test func splitsAPastedBlockInsideTypedText() {
        let parts = PromptTextPart.split("regarding this\n<pasted_content id=\"p2\">\nlamps: string[]\n</pasted_content id=\"p2\">\n\nis it fine?")

        guard parts.count == 3, case let .text(before) = parts[0], case let .pasted(block) = parts[1], case let .text(after) = parts[2] else {
            Issue.record("unexpected parts \(parts)")
            return
        }

        #expect(before == "regarding this\n" && block == "lamps: string[]" && after == "\n\nis it fine?")
        #expect(PromptTextPart.removingImageTags([228, 230], from: "[Image #228]\n\n this is a\n\n\nthis is b\n\n[Image #230]") == "this is a\n\nthis is b")
        #expect(PromptTextPart.removingImageTags([1], from: "see [Image #2] here") == "see [Image #2] here")
        #expect(PromptTextPart.plain("a <pasted_content>b</pasted_content> c") == "a b c")
    }

    @Test func joinsAllPromptTextBlocksInOrder() {
        let lines = [
            #"{"type":"user","uuid":"u1","message":{"content":[{"type":"text","text":"Sketch the island"},{"type":"text","text":"<system-reminder>Omit this banner</system-reminder>"},{"type":"text","text":"Add four trees"}]}}"#,
            #"{"type":"user","uuid":"u2","message":{"content":[{"type":"text","text":"<system-reminder>Omit this too</system-reminder>"}]}}"#,
        ]
        let entries = TranscriptTail.entries(in: Data((lines.joined(separator: "\n") + "\n").utf8), dropFirst: false, queue: []).entries

        #expect(entries.map(\.text) == ["Sketch the island\nAdd four trees"])
    }

    @Test func keepsParagraphBreaksBetweenPromptBlocksAsTyped() {
        let blocks = ["[Image #19] this has issues\n\nthe menubar\n\n", "[Image #21] switching moves the UI\n\n", "[Image #23]", " when empty", "last"]

        #expect(PromptTextPart.join(blocks) == "[Image #19] this has issues\n\nthe menubar\n\n[Image #21] switching moves the UI\n\n[Image #23] when empty\nlast")
    }

    @Test func putsPillsInlineAndTrimsPastedWrappersInOnePromptBlock() {
        let text = "[Image #19]\n\n<pasted_content id=\"6a3f\">\n first point\n\nsecond point \n\n</pasted_content id=\"6a3f\">\n\n[Image #21]\n\n<pasted_content id=\"6a3f\">\n third point\n\n\n \n</pasted_content id=\"6a3f\">\n\n[Image #23] last point"
        let line = #"{"type":"user","uuid":"u1","message":{"content":[{"type":"text","text":"\#(text.replacing("\n", with: "\\n").replacing("\"", with: "\\\""))"}]}}"#
        let entries = TranscriptTail.entries(in: Data((line + "\n").utf8), dropFirst: false, queue: []).entries

        #expect(entries.map(\.text) == ["[Image #19] first point\n\nsecond point\n\n[Image #21] third point\n\n[Image #23] last point"])
    }

    @Test func foldsBashOutputIntoItsPrompt() throws {
        let records = [
            #"{"type":"user","uuid":"shell","message":{"role":"user","content":"<bash-input>git status</bash-input>"}}"#,
            #"{"type":"user","uuid":"output","message":{"role":"user","content":"<bash-stdout>\nOn branch main\nWorking tree clean\n</bash-stdout><bash-stderr>\nwarning: sample warning\n</bash-stderr>"}}"#,
            lines[0],
        ]
        let entries = TranscriptTail.entries(in: Data((records.joined(separator: "\n") + "\n").utf8), dropFirst: false, queue: []).entries
        #expect(entries.map(\.kind) == [.prompt, .toolResult, .prompt])
        let output = try #require(entries.dropFirst().first)
        #expect(output.id == "output" && output.name == "bash-output" && output.toolID == nil)

        let turns = Turn.turns(from: entries)
        #expect(turns.map(\.id) == ["shell", "u1"])
        let prompt = try #require(turns.first?.prompt)
        #expect(prompt.name == "bash" && prompt.text == "git status" && prompt.command == "git status")
        #expect(prompt.shellOutput == "On branch main\nWorking tree clean")
        #expect(prompt.shellError == "warning: sample warning")
        #expect(turns.first?.parts.isEmpty == true)
        #expect(turns.last?.prompt == RemoteEntry(id: "u1", kind: .prompt, text: "Rename the widget"))
        #expect(Turn.turns(from: [output]).isEmpty)
    }

    @Test func showsSlashCommandsRecordedAsSystemLocalCommands() throws {
        let lines = [
            #"{"type":"system","subtype":"local_command","uuid":"call","isMeta":false,"content":"<command-name>/rename</command-name>\n            <command-message>rename</command-message>\n            <command-args>Ledger step C</command-args>"}"#,
            #"{"type":"system","subtype":"local_command","uuid":"out","isMeta":false,"content":"<local-command-stdout>Session renamed to: Ledger step C</local-command-stdout>","commandRun":{"command":"rename","args":"Ledger step C"}}"#,
        ]
        let url = FileManager.default.temporaryDirectory.appending(path: "tail-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)

        let entries = try #require(TranscriptTail.read(url, after: nil)).entries
        #expect(entries.map(\.text) == ["/rename Ledger step C", "Session renamed to: Ledger step C"])
        #expect(Turn.turns(from: entries).first?.prompt?.shellOutput == "Session renamed to: Ledger step C")

        let pending = PendingPrompt(text: "/rename Ledger step C", sentAt: .distantPast)
        #expect(PendingPrompts.reconcile([pending], entries: entries, queued: [], now: .distantPast).isEmpty)
    }

    @Test func showsABareSkillCommandWhoseMessageTagComesFirstAndSurfacesAFailedSkillCall() throws {
        let lines = [
            #"{"type":"user","uuid":"p1","message":{"role":"user","content":"run the lantern skill"}}"#,
            #"{"type":"assistant","uuid":"a1","message":{"content":[{"type":"tool_use","id":"t1","name":"Bash","input":{"command":"ls"}}]}}"#,
            #"{"type":"user","uuid":"r1","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t1","content":"a.txt"}]}}"#,
            #"{"type":"assistant","uuid":"a2","message":{"content":[{"type":"tool_use","id":"t2","name":"Skill","input":{"skill":"island:lantern"}}]}}"#,
            #"{"type":"user","uuid":"r2","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t2","content":"Skill island:lantern cannot be used with Skill tool due to disable-model-invocation.","is_error":true}]}}"#,
            #"{"type":"assistant","uuid":"a3","message":{"content":[{"type":"tool_use","id":"t3","name":"Bash","input":{"command":"pwd"}}]}}"#,
            #"{"type":"user","uuid":"r3","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t3","content":"/tmp"}]}}"#,
            #"{"type":"user","uuid":"bare","origin":{"kind":"human"},"message":{"role":"user","content":"<command-message>island:lantern</command-message>\n<command-name>/island:lantern</command-name>"}}"#,
            #"{"type":"user","uuid":"body","isMeta":true,"message":{"role":"user","content":[{"type":"text","text":"Base directory for this skill: /invented"}]}}"#,
        ]
        let url = FileManager.default.temporaryDirectory.appending(path: "tail-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)

        let entries = try #require(TranscriptTail.read(url, after: nil)).entries
        let turns = Turn.turns(from: entries)
        #expect(turns.map(\.id) == ["p1", "bare"])
        #expect(turns.last?.prompt?.name == "slash" && turns.last?.prompt?.text == "/island:lantern")

        let parts = try #require(turns.first?.parts)
        #expect(parts.count == 3)
        #expect(parts.map(\.isWork) == [true, true, true])
        guard case let .work(failed) = parts[1] else { return }

        #expect(failed.count == 1 && failed[0].result?.isError == true && failed[0].kind == .skill)
        #expect(ToolCall.summary(of: parts.flatMap { part -> [ToolCall] in
            guard case let .work(calls) = part, calls[0].result?.isError != true else { return [] }

            return calls
        }) == "Ran 2 shell commands")
    }

    @Test func showsSlashCommandsAndFoldsLateLocalOutput() throws {
        let reload = #"{"type":"user","uuid":"reload","rowSource":"local","message":{"role":"user","content":"<command-name>/reload-skills</command-name>\n            <command-message>reload-skills</command-message>\n            <command-args></command-args>"}}"#
        let config = #"{"type":"user","uuid":"config","rowSource":"local","message":{"role":"user","content":[{"type":"text","text":"<command-name>/update-config</command-name>"},{"type":"text","text":"<command-message>update-config</command-message>\n<command-args>enable lantern previews</command-args>"}]}}"#
        let later = [
            #"{"type":"user","uuid":"caveat","message":{"role":"user","content":"<local-command-caveat>Local output follows.</local-command-caveat>"}}"#,
            #"{"type":"user","uuid":"expansion","isMeta":true,"message":{"role":"user","content":"Enable previews for the island lantern."}}"#,
            #"{"type":"system","subtype":"local_command","uuid":"out","content":"<local-command-stdout>Loaded 12 skills.\nAdded lantern-preview.</local-command-stdout>","commandRun":{"command":"reload-skills","args":""}}"#,
            #"{"type":"assistant","uuid":"reply","message":{"content":[{"type":"text","text":"Lantern previews are enabled."}]}}"#,
            #"{"type":"user","uuid":"quiet","message":{"role":"user","content":"<command-name>/reload-skills</command-name>\n<command-args>--quiet</command-args>"}}"#,
            #"{"type":"system","subtype":"local_command","uuid":"empty","content":"<local-command-stdout></local-command-stdout>","commandRun":{"command":"reload-skills","args":"--quiet"}}"#,
        ]
        let url = FileManager.default.temporaryDirectory.appending(path: "tail-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        try ([reload, config].joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
        let first = try #require(TranscriptTail.read(url, after: nil))
        #expect(first.entries.map(\.text) == ["/reload-skills", "/update-config enable lantern previews"])
        #expect(first.entries.map(\.command) == ["/reload-skills", "/update-config"])
        #expect(try [reload, config].allSatisfy { try JSONDecoder().decode(Record.self, from: Data($0.utf8)).typedPrompt == nil })
        #expect(Turn.turns(from: first.entries).first?.prompt?.shellOutput == nil)

        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((later.joined(separator: "\n") + "\n").utf8))
        try handle.close()
        let next = try #require(TranscriptTail.read(url, after: first.end))
        #expect(next.isContinuation)
        #expect(next.entries.map(\.id) == ["out", "reply-0", "quiet", "empty"])
        #expect(Turn.continuing(Turn.turns(from: first.entries), with: next.entries) == nil)

        let full = try #require(TranscriptTail.read(url, after: nil))
        #expect(full.entries == first.entries + next.entries)
        let turns = Turn.turns(from: full.entries)
        #expect(turns.map(\.id) == ["reload", "config", "quiet"])
        #expect(turns.first?.prompt?.shellOutput == "Loaded 12 skills.\nAdded lantern-preview.")
        let configTurn = try #require(turns.dropFirst().first)
        #expect(configTurn.prompt?.shellOutput == nil)
        #expect(configTurn.parts.map(\.id) == ["reply-0"])
        #expect(turns.last?.prompt?.shellOutput?.isEmpty == true)
    }

    @Test func showsMidTurnUpdatesAsReplies() {
        let updates = [
            #"{"type":"assistant","uuid":"n1","message":{"content":[{"type":"thinking","thinking":"Checking the widget now.","signature":"eHh4eG5hcnJhdGlvbnh4eHg="},{"type":"thinking","thinking":"Private reasoning.","signature":"eHh4eHRoaW5raW5neHh4eA=="},{"type":"tool_use","id":"t1","name":"Bash","input":{"command":"ls"}},{"type":"thinking","thinking":"","signature":"eHh4eG5hcnJhdGlvbnh4eHg="}]}}"#,
        ]
        let entries = TranscriptTail.entries(in: Data((updates.joined(separator: "\n") + "\n").utf8), dropFirst: false, queue: []).entries
        #expect(entries.map(\.kind) == [.reply, .toolUse])
        #expect(entries[0].text == "Checking the widget now.")
    }

    @Test func capsToolFieldsAndKeepsLongProse() {
        let long = String(repeating: "y", count: 5000)
        let capped = [
            #"{"type":"user","uuid":"u1","message":{"role":"user","content":"\#(long)"}}"#,
            #"{"type":"assistant","uuid":"a1","message":{"content":[{"type":"text","text":"\#(long)"},{"type":"tool_use","id":"\#(long)","name":"\#(long)","input":{"file_path":"\#(long)"}}]}}"#,
        ]
        let entries = TranscriptTail.entries(in: Data((capped.joined(separator: "\n") + "\n").utf8), dropFirst: false, queue: []).entries
        let fields = entries.filter { $0.kind == .toolUse }.flatMap { [$0.text, $0.toolID, $0.name, $0.filePath].compactMap(\.self) }
        #expect(entries.map(\.kind) == [.prompt, .reply, .toolUse])
        #expect(entries.prefix(2).map(\.text) == [long, long])
        #expect(fields.count == 4 && fields.allSatisfy { $0.count == TranscriptTail.maxText })
    }

    @Test func keepsImageTagsInlineWhenTheTranscriptSplitsTheText() {
        let line = #"{"type":"user","uuid":"u1","message":{"content":[{"type":"text","text":"get these in "},{"type":"text","text":"[Image #3]"},{"type":"text","text":" tables"},{"type":"text","text":"and last "},{"type":"text","text":"[Image #4]"}]}}"#
        let entries = TranscriptTail.entries(in: Data((line + "\n").utf8), dropFirst: false, queue: []).entries
        #expect(entries.map(\.text) == ["get these in [Image #3] tables\nand last [Image #4]"])
    }

    @Test func capsProseAndMarksTheDroppedCharacters() {
        let limit = String(repeating: "é", count: 100_000)
        let long = limit + "🧑‍💻abc"
        let records = [
            #"{"type":"user","uuid":"u1","message":{"role":"user","content":"\#(long)"}}"#,
            #"{"type":"attachment","uuid":"u2","attachment":{"type":"queued_command","commandMode":"prompt","humanTurn":true,"prompt":"\#(long)"}}"#,
            #"{"type":"assistant","uuid":"a1","message":{"content":[{"type":"text","text":"\#(long)"}]}}"#,
            #"{"type":"assistant","uuid":"a2","message":{"content":[{"type":"text","text":"\#(limit)"}]}}"#,
        ]
        let entries = TranscriptTail.entries(in: Data((records.joined(separator: "\n") + "\n").utf8), dropFirst: false, queue: []).entries
        let marked = limit + "\n\n[Message truncated, 4 more characters not shown]"
        #expect(entries.map(\.text) == [marked, marked, marked, limit])
    }

    @Test func keepsOlderTurnsBehindHugeImageLines() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "tail-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let small = (0..<30).flatMap { turn in
            [
                #"{"type":"user","uuid":"p\#(turn)","message":{"role":"user","content":"turn \#(turn)"}}"#,
                #"{"type":"assistant","uuid":"r\#(turn)","message":{"content":[{"type":"text","text":"reply \#(turn)"}]}}"#,
            ]
        }
        let base64 = String(repeating: "QUJD", count: 1_300_000)
        let huge = (0..<3).map { shot in
            #"{"type":"user","uuid":"i\#(shot)","message":{"content":[{"type":"tool_result","tool_use_id":"t\#(shot)","content":[{"type":"image","source":{"type":"base64","media_type":"image/png","data":"\#(base64)"}}]}]}}"#
        }
        try Data(((small + huge).joined(separator: "\n") + "\n").utf8).write(to: url)

        let chunk = try #require(TranscriptTail.read(url, after: nil))
        #expect(chunk.entries.count >= TranscriptTail.minEntries)
        #expect(chunk.entries.contains { $0.text == "turn 20" })
        #expect(chunk.entries.suffix(3).allSatisfy { $0.imageRefs?.first?.bytes == base64.utf8.count * 3 / 4 })
        #expect(chunk.imageLines["i2-0-0"] != nil)
    }

    @Test func readsVirtualResultsFromToolUseResult() {
        let lines = [
            #"{"type":"user","uuid":"u1","isVirtual":true,"toolUseResult":{"stdout":"one\ntwo","stderr":"","interrupted":false},"message":{"content":[{"type":"tool_result","tool_use_id":"repl_1","content":""}]}}"#,
            #"{"type":"user","uuid":"u2","isVirtual":true,"toolUseResult":{"type":"text","file":{"filePath":"/x/a.md","content":"hello","numLines":1}},"message":{"content":[{"type":"tool_result","tool_use_id":"repl_2","content":""}]}}"#,
            #"{"type":"user","uuid":"u3","isVirtual":true,"toolUseResult":{"isAsync":true,"status":"async_launched","agentId":"agent-9"},"message":{"content":[{"type":"tool_result","tool_use_id":"repl_3","content":""}]}}"#,
            #"{"type":"user","uuid":"u4","isVirtual":true,"toolUseResult":{"stdout":"started","backgroundTaskId":"bg-1"},"message":{"content":[{"type":"tool_result","tool_use_id":"repl_4","content":""}]}}"#,
            #"{"type":"user","uuid":"u5","isVirtual":true,"toolUseResult":{"error":"boom"},"message":{"content":[{"type":"tool_result","tool_use_id":"repl-error-5","content":"ReferenceError: boom","is_error":true}]}}"#,
        ]
        let entries = TranscriptTail.entries(in: Data((lines.joined(separator: "\n") + "\n").utf8), dropFirst: false, queue: []).entries
        let calls = entries.map { ToolCall(use: RemoteEntry(id: "x", kind: .toolUse, text: "{}", name: "Agent"), result: $0) }

        #expect(entries.map(\.text) == ["one\ntwo", "hello", "Async agent launched successfully.\nagentId: agent-9", "Command running in background with ID: bg-1", "ReferenceError: boom"])
        #expect(calls[2].isAsyncLaunch)
    }

    @Test func keepsPromptsBehindOneLongToolTurn() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "tail-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let prompts = (0..<6).map { #"{"type":"user","uuid":"p\#($0)","message":{"role":"user","content":"prompt \#($0)"}}"# }
        let output = String(repeating: "x", count: 3000)
        let calls = (0..<200).flatMap { call in
            [
                #"{"type":"assistant","uuid":"a\#(call)","isVirtual":true,"message":{"content":[{"type":"tool_use","id":"t\#(call)","name":"REPL","input":{"code":"poll"}}]}}"#,
                #"{"type":"user","uuid":"r\#(call)","turnCompanion":true,"message":{"content":[{"type":"tool_result","tool_use_id":"t\#(call)","content":"\#(output)"}]}}"#,
            ]
        }
        try Data(((prompts + calls).joined(separator: "\n") + "\n").utf8).write(to: url)

        let chunk = try #require(TranscriptTail.read(url, after: nil))
        #expect(chunk.entries.count(where: { $0.kind == .prompt }) == 6)
    }

    @Test func stopsAtTheLatestPromptsOnceTheTailIsLong() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "tail-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let output = String(repeating: "x", count: 30_000)
        let turns = (0..<6).flatMap { turn in
            [#"{"type":"user","uuid":"p\#(turn)","message":{"role":"user","content":"prompt \#(turn)"}}"#]
                + (0..<60).map { #"{"type":"user","uuid":"r\#(turn)-\#($0)","message":{"content":[{"type":"tool_result","tool_use_id":"t\#(turn)-\#($0)","content":"\#(output)"}]}}"# }
        }
        try Data((turns.joined(separator: "\n") + "\n").utf8).write(to: url)

        let chunk = try #require(TranscriptTail.read(url, after: nil))
        #expect(chunk.entries.filter { $0.kind == .prompt }.map(\.text) == ["prompt 4", "prompt 5"])
        #expect(chunk.start > 0)
    }

    @Test func continuesFromTheLastCompleteLine() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "tail-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data((lines[0] + "\n" + lines[3].prefix(20)).utf8).write(to: url)

        let first = try #require(TranscriptTail.read(url, after: nil))
        #expect(first.entries.map(\.id) == ["u1"] && !first.isContinuation)

        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((lines[3].dropFirst(20) + "\n").utf8))
        try handle.close()

        let next = try #require(TranscriptTail.read(url, after: first.end))
        #expect(next.isContinuation && next.entries.map(\.id) == ["a2-0"])
        #expect(TranscriptTail.read(url, after: next.end)?.entries.isEmpty == true)
    }

    @Test func followsClaudesPromptQueue() {
        let operations = [
            #"{"type":"queue-operation","operation":"dequeue"}"#,
            #"{"type":"queue-operation","operation":"enqueue","content":"first"}"#,
            #"{"type":"queue-operation","operation":"enqueue","content":"<task-notification>done</task-notification>"}"#,
            #"{"type":"queue-operation","operation":"enqueue","content":"second"}"#,
            #"{"type":"queue-operation","operation":"enqueue","content":"third"}"#,
            #"{"type":"queue-operation","operation":"dequeue"}"#,
            #"{"type":"queue-operation","operation":"remove","content":"third","reason":"absorbed_mid_turn"}"#,
        ]
        let parsed = TranscriptTail.entries(in: Data((operations.joined(separator: "\n") + "\n").utf8), dropFirst: false, queue: [])
        #expect(parsed.entries.isEmpty && parsed.queue == ["<task-notification>done</task-notification>", "second"])
        #expect(TranscriptTail.Chunk(entries: [], end: 0, isContinuation: true, queue: parsed.queue, imageLines: [:]).queuedPrompts == ["second"])

        let popped = TranscriptTail.entries(in: Data((#"{"type":"queue-operation","operation":"popAll","content":"second"}"# + "\n").utf8), dropFirst: false, queue: parsed.queue)
        #expect(popped.queue.isEmpty)
    }

    @Test func deliveredPromptClearsItsQueueItemEvenWhenTheQueueDrifted() {
        let stale = #"{"type":"queue-operation","operation":"enqueue","content":"<event kind=\"task\">never dequeued</event>"}"#
        let sent = [
            #"{"type":"queue-operation","operation":"enqueue","content":"add a border"}"#,
            #"{"type":"queue-operation","operation":"dequeue"}"#,
        ]
        let delivered = #"{"type":"user","uuid":"u1","promptSource":"queued","timestamp":"2026-01-01T00:00:01.000Z","message":{"role":"user","content":[{"type":"text","text":"add a border"}]}}"#
        let first = TranscriptTail.entries(in: Data(([stale] + sent).joined(separator: "\n").utf8 + Data("\n".utf8)), dropFirst: false, queue: [])
        #expect(first.queue.contains("add a border"))

        let next = TranscriptTail.entries(in: Data((delivered + "\n").utf8), dropFirst: false, queue: first.queue)
        #expect(next.entries.map(\.text) == ["add a border"])
        #expect(!next.queue.contains("add a border"))

        let together = TranscriptTail.entries(in: Data(([stale] + sent + [delivered]).joined(separator: "\n").utf8 + Data("\n".utf8)), dropFirst: false, queue: [])
        #expect(!together.queue.contains { !$0.hasPrefix("<") })
    }
}

struct RemoteProtocolTests {
    @Test func decodesMessagesFromTheReleasedApps() throws {
        guard case let .prompt(sessionID, text, attachments) = try JSONDecoder().decode(RemoteClientMessage.self, from: Data(#"{"prompt":{"sessionID":"s","text":"hi"}}"#.utf8)) else { throw CancellationError() }

        #expect(sessionID == "s" && text == "hi" && attachments == nil)

        guard case let .sessions(groups, folders, features, _) = try JSONDecoder().decode(RemoteServerMessage.self, from: Data(#"{"sessions":{"groups":[],"folders":["/f"]}}"#.utf8)) else { throw CancellationError() }

        #expect(groups.isEmpty && folders == ["/f"] && features == nil)

        guard case let .transcript(_, entries, _, queued, _, _, _) = try JSONDecoder().decode(RemoteServerMessage.self, from: Data(#"{"transcript":{"sessionID":"s","entries":[],"isContinuation":true}}"#.utf8)) else { throw CancellationError() }

        #expect(entries.isEmpty && queued == nil)

        let session = try JSONDecoder().decode(RemoteSession.self, from: Data(#"{"id":"s","title":"t","folder":"/f","lastActivity":0,"isOpen":true,"isLocked":false,"pullRequest":{"number":7,"state":"Open","url":"https://github.com/a/b/pull/7"}}"#.utf8))

        #expect(session.pullRequest?.checks == nil)
    }

    @Test func pullRequestMessagesRoundTrip() throws {
        let request = RemoteClientMessage.pullRequest(sessionID: "s", number: nil)
        guard case let .pullRequest(sessionID, _) = try JSONDecoder().decode(RemoteClientMessage.self, from: JSONEncoder().encode(request)) else { throw CancellationError() }

        #expect(sessionID == "s")

        let reply = RemoteServerMessage.pullRequest(sessionID: "s", number: nil, detail: nil)
        guard case let .pullRequest(_, _, detail) = try JSONDecoder().decode(RemoteServerMessage.self, from: JSONEncoder().encode(reply)) else { throw CancellationError() }

        #expect(detail == nil)
    }

    @Test func searchMessagesRoundTrip() throws {
        let request = RemoteClientMessage.search(query: "walrus")
        guard case let .search(query) = try JSONDecoder().decode(RemoteClientMessage.self, from: JSONEncoder().encode(request)) else { throw CancellationError() }

        #expect(query == "walrus")

        let hit = RemoteSearchHit(id: "s", title: "t", folder: "/f", lastActivity: Date(timeIntervalSince1970: 0), snippets: [RemoteSnippet(text: "a walrus", highlights: [2..<8])])
        let reply = RemoteServerMessage.searchResults(query: "walrus", hits: [hit], isIndexing: true)
        guard case let .searchResults(replyQuery, hits, isIndexing) = try JSONDecoder().decode(RemoteServerMessage.self, from: JSONEncoder().encode(reply)) else { throw CancellationError() }

        #expect(replyQuery == "walrus" && hits == [hit] && isIndexing)
    }
}
