import BerthCore
import Foundation
import Testing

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

    private func waitForShells(session: String, count: Int = 1) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while ProcessShells.running(under: getpid(), session: session).count < count, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    @Test func listsChildrenWritingToTheSessionTasksFolderUntilTheyExit() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "process-shells-\(UUID())")
        let tasks = root.appending(path: "-example-project/session-1/tasks")
        try FileManager.default.createDirectory(at: tasks, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let watcher = try spawn(["-c", "sleep 5; true"], writingTo: tasks.appending(path: "bwatch1.output"))
        let elsewhere = try spawn(["-c", "sleep 5; true"], writingTo: root.appending(path: "other.output"))
        defer {
            watcher.terminate()
            elsewhere.terminate()
        }
        try await waitForShells(session: "session-1")

        let found = ProcessShells.running(under: getpid(), session: "session-1")
        #expect(found.map(\.id) == ["bwatch1"])
        #expect(found.map(\.title) == ["sleep 5"])
        #expect(found.first?.kind == RemoteTask.shell)
        #expect(ProcessShells.running(under: getpid(), session: "session-2").isEmpty)

        watcher.terminate()
        watcher.waitUntilExit()
        #expect(ProcessShells.running(under: getpid(), session: "session-1").isEmpty)
    }

    @Test func stopTerminatesTheShellAndItsChildren() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "process-shells-\(UUID())")
        let tasks = root.appending(path: "-example-project/session-stop/tasks")
        try FileManager.default.createDirectory(at: tasks, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let watcher = try spawn(["-c", "sleep 30; true"], writingTo: tasks.appending(path: "bwatch1.output"))
        defer { watcher.terminate() }
        try await waitForShells(session: "session-stop")
        #expect(ProcessShells.running(under: getpid(), session: "session-stop").map(\.id) == ["bwatch1"])
        #expect(await !ProcessShells.stop(id: "missing", under: getpid(), session: "session-stop"))

        #expect(await ProcessShells.stop(id: "bwatch1", under: getpid(), session: "session-stop"))
        watcher.waitUntilExit()
        #expect(watcher.terminationReason == .uncaughtSignal)
        #expect(ProcessShells.running(under: getpid(), session: "session-stop").isEmpty)
    }

    @Test func skipsShellsWhoseIdNoTranscriptRecorded() async throws {
        let project = FileManager.default.temporaryDirectory.appending(path: "process-shells-\(UUID())/-example-project")
        let tasks = project.appending(path: "session-sub/tasks")
        let subagents = project.appending(path: "session-sub/subagents")
        try FileManager.default.createDirectory(at: tasks, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: subagents, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: project.deletingLastPathComponent()) }

        let foreground = try spawn(["-c", "sleep 5; true"], writingTo: tasks.appending(path: "bforeground1.output"))
        let background = try spawn(["-c", "sleep 6; true"], writingTo: tasks.appending(path: "bbackground1.output"))
        defer {
            foreground.terminate()
            background.terminate()
        }
        try await waitForShells(session: "session-sub", count: 2)
        let transcript = project.appending(path: "session-sub.jsonl")
        try "{}\n".write(to: transcript, atomically: true, encoding: .utf8)
        let moved = #"{"type":"queue-operation","content":"<event kind=\"repl-eval\" eval=\"3\">It went on as task bbackground1, writing to \#(tasks.path)/bbackground1.output.</event>"}"#
        try (moved + "\n").write(to: subagents.appending(path: "agent-a1.jsonl"), atomically: true, encoding: .utf8)

        #expect(ProcessShells.running(under: getpid(), session: "session-sub").map(\.id) == ["bforeground1", "bbackground1"])
        #expect(ProcessShells.running(under: getpid(), session: "session-sub", transcript: transcript).map(\.id) == ["bbackground1"])
    }

    @Test func titlesAnUnrecordedScriptShellFromItsCommandLine() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "process-shells-\(UUID())")
        let tasks = root.appending(path: "-example-project/session-repl/tasks")
        try FileManager.default.createDirectory(at: tasks, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let script = root.appending(path: "relC.sh")
        try "sleep 5\n".write(to: script, atomically: true, encoding: .utf8)
        let shell = try spawn(["-c", "bash \(script.path); true"], writingTo: tasks.appending(path: "bgnli8pjp.output"))
        defer { shell.terminate() }
        try await waitForShells(session: "session-repl")

        let found = ProcessShells.running(under: getpid(), session: "session-repl")
        #expect(found.map(\.id) == ["bgnli8pjp"])
        #expect(found.map(\.title) == ["bash relC.sh"])
    }
}
