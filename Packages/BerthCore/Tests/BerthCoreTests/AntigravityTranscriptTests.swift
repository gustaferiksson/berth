@testable import BerthCore
import Foundation
import Testing

struct AntigravityTranscriptTests {
    @Test func extractsOnlyNonblankUserRequests() throws {
        let url = try write([
            #"{"step_index":1,"type":"USER_INPUT","content":"<USER_REQUEST>\n  Find the fixture.\nKeep the line break. \n</USER_REQUEST><ADDITIONAL_METADATA>Ignore this</ADDITIONAL_METADATA><USER_SETTINGS_CHANGE>Also ignore this</USER_SETTINGS_CHANGE>","created_at":"2026-03-04T10:00:00Z"}"#,
            #"{"step_index":2,"type":"USER_INPUT","content":"<ADDITIONAL_METADATA>Missing a request</ADDITIONAL_METADATA>"}"#,
            #"{"step_index":3,"type":"USER_INPUT","content":"<USER_REQUEST> \n </USER_REQUEST>"}"#,
            #"{"step_index":4,"type":"PLANNER_RESPONSE","content":" \n ","thinking":"Do not show this"}"#,
            #"{"step_index":5,"type":"FUTURE_STEP","content":"Ignore this event"}"#,
        ])
        defer { try? FileManager.default.removeItem(at: url) }
        let date = Date(timeIntervalSince1970: 1_772_618_400)
        let chunk = try #require(AntigravityTranscript.read(url, after: nil, queue: ["Next prompt"]))
        #expect(chunk.entries == [RemoteEntry(id: "step-1", kind: .prompt, text: "Find the fixture.\nKeep the line break.", date: date)])
        #expect(chunk.queue == ["Next prompt"])
        #expect(chunk.imageLines.isEmpty)
        #expect(chunk.isTurnOpen == nil)
        #expect(!chunk.isContinuation)
    }

    @Test func pairsCommandResultsEvenWhenReadSeparately() throws {
        let planner = #"{"step_index":2,"type":"PLANNER_RESPONSE","tool_calls":[{"name":"run_command","args":{"CommandLine":"printf /fixture","WaitMsBeforeAsync":5000,"toolSummary":"Print the fixture"}}]}"#
        let url = try write([
            planner,
            #"{"step_index":3,"type":"GENERIC","status":"DONE","content":"Created At: 10:00:00\nCompleted At: 10:00:01\nCommand exited with code 0.\n\nCommand output:\n/fixture"}"#,
        ])
        defer { try? FileManager.default.removeItem(at: url) }
        let chunk = try #require(AntigravityTranscript.read(url, after: nil, queue: []))
        let call = try #require(chunk.entries.first)
        #expect(call == RemoteEntry(id: "step-3-use", kind: .toolUse, text: #"{"command":"printf /fixture"}"#, toolID: "step-3", name: "Bash", command: "printf /fixture", detail: "Print the fixture"))
        let result = RemoteEntry(id: "step-3", kind: .toolResult, text: "/fixture", toolID: call.toolID)
        #expect(chunk.entries == [call, result])
        let continuation = try #require(AntigravityTranscript.read(url, after: planner.utf8.count + 1, queue: []))
        #expect(continuation.isContinuation)
        #expect(continuation.entries == [result])
        #expect(continuation.end == chunk.end)
    }

    @Test func reportsNonzeroCommandExitCodesWithOrWithoutOutput() throws {
        let url = try write([
            #"{"step_index":4,"type":"GENERIC","status":"DONE","content":"Command exited with code 2.\n\nCommand output:\nMissing fixture"}"#,
            #"{"step_index":5,"type":"GENERIC","status":"DONE","content":"Command exited with code 7.\n\nNo output"}"#,
        ])
        defer { try? FileManager.default.removeItem(at: url) }
        let chunk = try #require(AntigravityTranscript.read(url, after: nil, queue: []))
        #expect(chunk.entries == [
            RemoteEntry(id: "step-4", kind: .toolResult, text: "Exit code 2\nMissing fixture", toolID: "step-4", isError: true),
            RemoteEntry(id: "step-5", kind: .toolResult, text: "Exit code 7", toolID: "step-5", isError: true),
        ])
    }

    @Test func pairsParallelFileCallsWithDeniedAndCanceledResults() throws {
        let url = try write([
            #"{"step_index":8,"type":"PLANNER_RESPONSE","content":"Checking files.","thinking":"This stays private","tool_calls":[{"name":"read_file","args":{"Path":"/fixture/input.txt","StartLine":2}},{"name":"write_file","args":{"Path":"/fixture/output.txt","Content":"sample","Overwrite":true}},{"name":"edit_file","args":{"Path":"/fixture/notes.txt","Target":"before","Replacement":"after"}}]}"#,
            #"{"step_index":9,"type":"GENERIC","status":"ERROR","content":"Other details","error":"user denied permission to read input.txt"}"#,
            #"{"step_index":10,"type":"GENERIC","status":"CANCELED","content":"Step was canceled"}"#,
            #"{"step_index":11,"type":"GENERIC","status":"CANCELED","content":"Step was canceled"}"#,
        ])
        defer { try? FileManager.default.removeItem(at: url) }
        let chunk = try #require(AntigravityTranscript.read(url, after: nil, queue: []))
        #expect(chunk.entries == [
            RemoteEntry(id: "step-8", kind: .reply, text: "Checking files."),
            RemoteEntry(id: "step-9-use", kind: .toolUse, text: "", toolID: "step-9", name: "Read", filePath: "/fixture/input.txt"),
            RemoteEntry(id: "step-10-use", kind: .toolUse, text: "", toolID: "step-10", name: "Write", filePath: "/fixture/output.txt", newText: "sample"),
            RemoteEntry(id: "step-11-use", kind: .toolUse, text: "", toolID: "step-11", name: "Edit", filePath: "/fixture/notes.txt", oldText: "before", newText: "after"),
            RemoteEntry(id: "step-9", kind: .toolResult, text: "user denied permission to read input.txt", toolID: "step-9", isError: true),
            RemoteEntry(id: "step-10", kind: .toolResult, text: "Canceled", toolID: "step-10", isError: true),
            RemoteEntry(id: "step-11", kind: .toolResult, text: "Canceled", toolID: "step-11", isError: true),
        ])
        #expect(Set(chunk.entries.map(\.id)).count == chunk.entries.count)
    }

    @Test func continuesFromTheLastCompleteLineThroughBackgroundCompletion() throws {
        let planner = #"{"step_index":20,"type":"PLANNER_RESPONSE","tool_calls":[{"name":"run_command","args":{"CommandLine":"sleep 6"}}]}"#
        let running = #"{"step_index":21,"type":"GENERIC","status":"RUNNING","content":"Created At: 10:00:00\nCompleted At: 10:00:05\nTool is running as a background task fixture-1"}"#
        let completeLines = planner + "\n" + running + "\n"
        let partial = #"{"step_index":22,"type":"SYSTEM_MESSAGE","content":"Fixture task"#
        let url = try write([planner, running], suffix: partial)
        defer { try? FileManager.default.removeItem(at: url) }
        let first = try #require(AntigravityTranscript.read(url, after: nil, queue: []))
        #expect(first.end == completeLines.utf8.count)
        #expect(first.entries.count == 2)
        #expect(first.entries.last == RemoteEntry(id: "step-21", kind: .toolResult, text: "Tool is running as a background task fixture-1", toolID: "step-21"))
        let incomplete = try #require(AntigravityTranscript.read(url, after: first.end, queue: []))
        #expect(incomplete.entries.isEmpty)
        #expect(incomplete.end == first.end)

        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        let reply = #"{"step_index":23,"type":"PLANNER_RESPONSE","status":"DONE","content":"The fixture task finished."}"#
        let appended = #" finished."}"# + "\n" + reply + "\n"
        try handle.write(contentsOf: Data(appended.utf8))
        let second = try #require(AntigravityTranscript.read(url, after: first.end, queue: ["Next"]))
        #expect(second.entries == [
            RemoteEntry(id: "step-22", kind: .toolResult, text: "Fixture task finished.", name: "notice", command: "info"),
            RemoteEntry(id: "step-23", kind: .reply, text: "The fixture task finished."),
        ])
        #expect(second.end == first.end + partial.utf8.count + appended.utf8.count)
        #expect(second.isContinuation)
        #expect(second.isTurnOpen == nil)
        #expect(second.queue == ["Next"])
    }

    @Test func mapsSearchAndUsesTheFirstNonblankStringForUnknownTools() throws {
        let url = try write([
            #"{"step_index":30,"type":"PLANNER_RESPONSE","tool_calls":[{"name":"search_web","args":{"query":"fixture manuals"}},{"name":"fixture_tool","args":{"a":2,"b":" ","file_path":"/fixture/info","filePath":"Different argument"}}]}"#,
        ])
        defer { try? FileManager.default.removeItem(at: url) }
        let chunk = try #require(AntigravityTranscript.read(url, after: nil, queue: []))
        #expect(chunk.entries == [
            RemoteEntry(id: "step-31-use", kind: .toolUse, text: "", toolID: "step-31", name: "WebSearch", detail: "fixture manuals"),
            RemoteEntry(id: "step-32-use", kind: .toolUse, text: "", toolID: "step-32", name: "fixture_tool", detail: "Different argument"),
        ])
    }

    @Test func readsBothEditShapesAndMapsPlanSteps() throws {
        let url = try write([
            #"{"step_index":1,"type":"PLANNER_RESPONSE","tool_calls":[{"name":"edit_file","args":{"Path":"/fixture/a","Target":"old","Replacement":"new"}},{"name":"edit_file","args":{"Path":"/fixture/b","Edits":[{"Target":"one","Replacement":"uno"},{"Target":"two","Replacement":"dos"}]}},{"name":"update_steps","args":{"steps":[{"title":"Write it","status":"done"}]}}]}"#,
        ])
        defer { try? FileManager.default.removeItem(at: url) }
        let entries = try #require(AntigravityTranscript.read(url, after: nil, queue: [])).entries
        #expect(entries[0].oldText == "old" && entries[0].newText == "new")
        #expect(entries[1].oldText == "one\ntwo" && entries[1].newText == "uno\ndos")
        #expect(entries[2].name == "TodoWrite")
        #expect(entries[2].text == #"{"steps":[{"status":"done","title":"Write it"}]}"#)
    }

    @Test func listsBackgroundCommandsUntilTheyFinish() throws {
        let running = { (index: Int, task: String) in
            #"{"step_index":\#(index),"type":"GENERIC","status":"RUNNING","created_at":"2026-03-04T10:00:00Z","content":"Created At: x\nTool is running as a background task with task id: s/\#(task)\nTask Description: sleep 20\nTask logs are available at: file:///x"}"#
        }
        let url = try write([
            running(2, "task-1"), running(4, "task-2"),
            #"{"step_index":6,"type":"SYSTEM_MESSAGE","status":"DONE","content":"<SYSTEM_MESSAGE> content=Task id \"s/task-1\" finished with result:\nDuration: 20s </SYSTEM_MESSAGE>"}"#,
        ])
        defer { try? FileManager.default.removeItem(at: url) }
        let tasks = AntigravityTranscript.tasks(root: url.deletingLastPathComponent(), session: url)
        #expect(tasks.map(\.id) == ["s/task-2"])
        #expect(tasks.first?.title == "sleep 20")
        #expect(tasks.first?.toolUseID == "step-4")
        #expect(Harness.antigravity.readTasks != nil && Harness.antigravity.supports(.backgroundTasks))
    }

    @Test func timersAndEndedShellsAreNotRunningTasks() throws {
        let running = { (index: Int, task: String, description: String) in
            #"{"step_index":\#(index),"type":"GENERIC","status":"RUNNING","created_at":"2026-03-04T10:00:00Z","content":"Tool is running as a background task with task id: s/\#(task)\nTask Description: \#(description)\nTask logs are available at: file:///x"}"#
        }
        let message = { (index: Int, sender: String, body: String) in
            #"{"step_index":\#(index),"type":"SYSTEM_MESSAGE","status":"DONE","content":"The following is a <SYSTEM_MESSAGE> not actually sent by the user.\n\n<SYSTEM_MESSAGE>\n[Message] timestamp=2026-03-04T10:05:00Z sender=\#(sender) priority=MESSAGE_PRIORITY_HIGH content=\#(body)\n</SYSTEM_MESSAGE>"}"#
        }
        let url = try write([
            #"{"step_index":1,"type":"PLANNER_RESPONSE","tool_calls":[{"name":"read_file","args":{"Path":"/fixture/a"}},{"name":"schedule","args":{"DurationSeconds":120,"Prompt":"Check the lantern","TimerCondition":"fixture"}}]}"#,
            #"{"step_index":2,"type":"GENERIC","status":"DONE","content":"a"}"#,
            running(3, "task-3", "Timer: 2m, Prompt: Check the lantern"),
            running(4, "task-4", "sleep 20"),
            running(5, "task-5", "sleep 30"),
            running(6, "task-6", "sleep 40"),
            message(7, "s/task-4", #"Task id \"s/task-4\" finished with result: Duration: 20s"#),
            message(8, "s/task-5", #"Task id \"s/task-5\" was canceled with result: none"#),
            message(9, "s/task-3", "Check the lantern"),
            message(10, "system", String(repeating: "Subagent report. ", count: 30)),
        ])
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(AntigravityTranscript.tasks(root: url.deletingLastPathComponent(), session: url).map(\.id) == ["s/task-6"])

        let entries = try #require(AntigravityTranscript.read(url, after: nil, queue: [])).entries
        let schedule = try #require(entries.first { $0.toolID == "step-3" && $0.kind == .toolUse })
        #expect(schedule.name == "ScheduleWakeup")
        #expect(schedule.detail == "in 120s Check the lantern")
        #expect(entries.first { $0.toolID == "step-3" && $0.kind == .toolResult }?.text.isEmpty == true)
        #expect(entries.filter { $0.name == "notice" }.map(\.text) == [
            #"Task id "s/task-4" finished with result: Duration: 20s"#,
            #"Task id "s/task-5" was canceled with result: none"#,
            "Woke up for “Check the lantern”",
        ])
        #expect(Turn.turns(from: entries).flatMap(\.parts).allSatisfy { part in
            guard case let .work(calls) = part else { return true }

            return calls.allSatisfy { $0.use.name != "ScheduleWakeup" || $0.kind == .schedule }
        })
    }

    private func write(_ lines: [String], suffix: String = "") throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "agy-transcript-\(UUID().uuidString).jsonl")
        try (lines.joined(separator: "\n") + "\n" + suffix).write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}
