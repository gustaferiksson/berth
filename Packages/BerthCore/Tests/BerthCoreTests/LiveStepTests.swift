import BerthCore
import Foundation
import Testing

struct LiveStepTests {
    @Test func followsOpenCallsFromTheSavedClaudeTranscriptOffset() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).jsonl")
        let use = #"{"type":"assistant","uuid":"a1","message":{"content":[{"type":"tool_use","id":"t1","name":"Bash","input":{"command":"swift test"}}]}}"#
        let result = #"{"type":"user","uuid":"u1","message":{"content":[{"type":"tool_result","tool_use_id":"t1","content":"Passed"}]}}"#
        let next = #"{"type":"assistant","uuid":"a2","message":{"content":[{"type":"tool_use","id":"t2","name":"Read","input":{"file_path":"/atlas/Ledger.swift"}}]}}"#
        let read = try #require(Harness.claude.readTranscript)
        let firstLine = Data((use + "\n").utf8)

        try firstLine.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()

        var step = LiveStep()
        step.read(url, using: read)
        #expect(step.phrase == "Running swift")

        let secondLine = Data((result + "\n").utf8)
        try handle.write(contentsOf: secondLine)
        step.read(url) { url, offset, queue in
            #expect(offset == firstLine.count)
            return read(url, offset, queue)
        }
        #expect(step.phrase == nil)

        try handle.write(contentsOf: Data((next + "\n").utf8))
        step.read(url) { url, offset, queue in
            #expect(offset == firstLine.count + secondLine.count)
            return read(url, offset, queue)
        }
        #expect(step.phrase == "Reading Ledger.swift")
    }

    @Test func aCommandNeverLeaksItsArgumentsOrEnvironmentIntoThePushedState() throws {
        let read = try #require(Harness.claude.readTranscript)
        let commands = ["swift test --token abc123", "FOO=secret pnpm run deploy --password hunter2"]
        for (index, command) in commands.enumerated() {
            let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).jsonl")
            defer { try? FileManager.default.removeItem(at: url) }
            let line = #"{"type":"assistant","uuid":"a\#(index)","message":{"content":[{"type":"tool_use","id":"t\#(index)","name":"Bash","input":{"command":"\#(command)"}}]}}"#
            try Data((line + "\n").utf8).write(to: url)
            var step = LiveStep()
            step.read(url, using: read)
            let sources = [LiveActivityState.Source(id: "a", title: "A", folder: "/atlas", status: "busy", waitingFor: nil, step: step.phrase)]
            var tracker = LiveActivityTracker()
            let pushed = try String(decoding: JSONEncoder().encode(tracker.state(from: sources, now: .now)), as: UTF8.self)

            #expect(step.phrase == (index == 0 ? "Running swift" : "Running pnpm"))
            #expect(!pushed.contains("abc123") && !pushed.contains("secret") && !pushed.contains("hunter2"))
        }
    }

    @Test func aToolDescriptionIsUsedWhenPresentAndCappedAtFortyCharacters() throws {
        let read = try #require(Harness.claude.readTranscript)
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let line = #"{"type":"assistant","uuid":"d1","message":{"content":[{"type":"tool_use","id":"d1","name":"Bash","input":{"command":"swift test","description":"Run the whole BerthCore test suite and report every failure"}}]}}"#
        try Data((line + "\n").utf8).write(to: url)
        var step = LiveStep()
        step.read(url, using: read)

        #expect(step.phrase == "Run the whole BerthCore test suite and r")
    }

    @Test func aCodeModeWaitKeepsShowingTheScriptItWaitsOn() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).jsonl")
        let script = #"{"type":"assistant","uuid":"a1","message":{"content":[{"type":"tool_use","id":"s1","name":"REPL","input":{"code":"await $`swift test`","description":"Count the rows in each export"}}]}}"#
        let dispatched = #"{"type":"user","uuid":"u1","message":{"content":[{"type":"tool_result","tool_use_id":"s1","content":"(dispatched #1)"}]}}"#
        let poll = #"{"type":"assistant","uuid":"a2","message":{"content":[{"type":"tool_use","id":"p1","name":"Poll","input":{}}]}}"#
        let read = try #require(Harness.claude.readTranscript)

        try Data((script + "\n" + dispatched + "\n").utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        var step = LiveStep()
        step.read(url, using: read)
        #expect(step.phrase == nil)

        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((poll + "\n").utf8))
        step.read(url, using: read)
        #expect(step.phrase == "Count the rows in each export")
        try #expect(LiveStep(entries: #require(TranscriptTail.read(url, after: nil)).entries).phrase == "Count the rows in each export")
    }
}
