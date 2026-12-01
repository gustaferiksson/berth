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
        try await Task.sleep(for: .milliseconds(300))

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
        try await Task.sleep(for: .milliseconds(300))
        #expect(ProcessShells.running(under: getpid(), session: "session-stop").map(\.id) == ["bwatch1"])
        #expect(await !ProcessShells.stop(id: "missing", under: getpid(), session: "session-stop"))

        #expect(await ProcessShells.stop(id: "bwatch1", under: getpid(), session: "session-stop"))
        watcher.waitUntilExit()
        #expect(watcher.terminationReason == .uncaughtSignal)
        #expect(ProcessShells.running(under: getpid(), session: "session-stop").isEmpty)
    }
}
