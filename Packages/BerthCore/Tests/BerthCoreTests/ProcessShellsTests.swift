import BerthCore
import Foundation
import Testing

@Suite(.serialized)
struct ProcessShellsTests {
    private func spawn(_ arguments: [String], writingTo output: URL) throws -> Process {
        FileManager.default.createFile(atPath: output.path, contents: nil)
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = arguments
        process.standardOutput = try FileHandle(forWritingTo: output)
        try process.run()
        return process
    }

    private func eventually(_ condition: () -> Bool) async throws -> Bool {
        let deadline = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < deadline {
            if condition() { return true }

            try await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }

    @Test func listsChildrenWritingToTheSessionTasksFolderUntilTheyExit() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "process-shells-\(UUID())")
        let tasks = root.appending(path: "-example-project/session-1/tasks")
        try FileManager.default.createDirectory(at: tasks, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let watcher = try spawn(["-c", "sleep 30; true"], writingTo: tasks.appending(path: "bwatch1.output"))
        let elsewhere = try spawn(["-c", "sleep 30; true"], writingTo: root.appending(path: "other.output"))
        let (exits, exited) = AsyncStream<Void>.makeStream()
        watcher.terminationHandler = { _ in exited.finish() }
        defer {
            watcher.terminate()
            elsewhere.terminate()
        }
        #expect(try await eventually { ProcessShells.running(under: getpid(), session: "session-1").map(\.id) == ["bwatch1"] })
        #expect(try await eventually { ProcessShells.running(under: getpid(), session: "session-1").map(\.title) == ["sleep 30"] })
        #expect(try await eventually { ProcessShells.running(under: getpid(), session: "session-1").first?.kind == RemoteTask.shell })
        #expect(ProcessShells.running(under: getpid(), session: "session-2").isEmpty)

        watcher.terminate()
        for await _ in exits {}
        #expect(try await eventually { ProcessShells.running(under: getpid(), session: "session-1").isEmpty })
    }

    @Test func stopTerminatesTheShellAndItsChildren() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "process-shells-\(UUID())")
        let tasks = root.appending(path: "-example-project/session-stop/tasks")
        try FileManager.default.createDirectory(at: tasks, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let watcher = try spawn(["-c", "sleep 30; true"], writingTo: tasks.appending(path: "bwatch1.output"))
        let (exits, exited) = AsyncStream<Void>.makeStream()
        watcher.terminationHandler = { _ in exited.finish() }
        defer { watcher.terminate() }
        #expect(try await eventually { ProcessShells.running(under: getpid(), session: "session-stop").map(\.id) == ["bwatch1"] })
        #expect(await !ProcessShells.stop(id: "missing", under: getpid(), session: "session-stop"))

        var stopped = false
        for _ in 0..<50 where !stopped {
            stopped = await ProcessShells.stop(id: "bwatch1", under: getpid(), session: "session-stop")
        }
        #expect(stopped)
        for await _ in exits {}
        #expect(watcher.terminationReason == .uncaughtSignal)
        #expect(try await eventually { ProcessShells.running(under: getpid(), session: "session-stop").isEmpty })
    }

    @Test func skipsShellsWhoseIdNoTranscriptRecorded() async throws {
        let project = FileManager.default.temporaryDirectory.appending(path: "process-shells-\(UUID())/-example-project")
        let tasks = project.appending(path: "session-sub/tasks")
        let subagents = project.appending(path: "session-sub/subagents")
        try FileManager.default.createDirectory(at: tasks, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: subagents, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: project.deletingLastPathComponent()) }

        let foreground = try spawn(["-c", "sleep 30; true"], writingTo: tasks.appending(path: "bforeground1.output"))
        let background = try spawn(["-c", "sleep 31; true"], writingTo: tasks.appending(path: "bbackground1.output"))
        defer {
            foreground.terminate()
            background.terminate()
        }
        let transcript = project.appending(path: "session-sub.jsonl")
        try "{}\n".write(to: transcript, atomically: true, encoding: .utf8)
        let moved = #"{"type":"queue-operation","content":"<event kind=\"repl-eval\" eval=\"3\">It went on as task bbackground1, writing to \#(tasks.path)/bbackground1.output.</event>"}"#
        let agentLog = subagents.appending(path: "agent-a1.jsonl")
        try (moved + "\n").write(to: agentLog, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(1)], ofItemAtPath: agentLog.path)

        #expect(try await eventually { ProcessShells.running(under: getpid(), session: "session-sub").map(\.id) == ["bforeground1", "bbackground1"] })
        #expect(try await eventually { ProcessShells.running(under: getpid(), session: "session-sub", transcript: transcript).map(\.id) == ["bbackground1"] })
    }

    @Test func titlesAnUnrecordedScriptShellFromItsCommandLine() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "process-shells-\(UUID())")
        let tasks = root.appending(path: "-example-project/session-repl/tasks")
        try FileManager.default.createDirectory(at: tasks, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let script = root.appending(path: "relC.sh")
        try "sleep 30\n".write(to: script, atomically: true, encoding: .utf8)
        let shell = try spawn(["-c", "bash \(script.path); true"], writingTo: tasks.appending(path: "bgnli8pjp.output"))
        defer { shell.terminate() }
        #expect(try await eventually { ProcessShells.running(under: getpid(), session: "session-repl").map { [$0.id, $0.title] } == [["bgnli8pjp", "bash relC.sh"]] })
    }
}
