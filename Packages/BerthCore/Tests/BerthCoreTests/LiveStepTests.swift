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
        #expect(step.phrase == "Running swift test")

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
}
