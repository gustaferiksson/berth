@testable import BerthCore
import Foundation
import Testing

struct MachineCallTests {
    private func answer(_ call: MachineCall) async throws -> Data {
        try await JSONDecoder().decode(MachineCall.self, from: JSONEncoder().encode(call)).run { _ in SessionEdits(repositories: [:], files: []) }
    }

    @Test(arguments: ["notes", "/@Mac mini/tmp", "/tmp/../etc", "/tmp/a\0b", ""]) func refusesPathsThatAreNotOnThisMac(_ path: String) async {
        for call in [MachineCall.git(arguments: ["status"], folder: path, input: nil, timeout: nil), .text(path: "a", root: path), .text(path: path, root: nil), .save(text: "", path: "a", root: path, base: ""), .image(path: "a", root: path), .lineCounts(paths: ["a"], root: path), .isInRepository(folder: path), .kinds(paths: ["/tmp", path]), .list(folder: path), .trash(path: path), .move(from: "/tmp/a", to: path), .pack(SessionMove.Departure(agent: .claude, sessionID: "a", newID: "b", transcript: "/tmp/a", folder: path, knownCommits: nil)), .unpack(SessionMove.Arrival(agent: .claude, id: "b", file: path, previousFolder: "/tmp", folder: "/tmp", work: nil))] {
            await #expect(throws: ReviewGitError.elsewhere(message: "That path isn’t on this Mac.")) { try await answer(call) }
        }
    }

    @Test func refusesToSaveOverAChangeOrOutsideTheRoot() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "machine-call-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "a.txt")
        try Data("theirs".utf8).write(to: file)

        await #expect(throws: ReviewGitError.changedOnDisk(.text("theirs"))) { try await answer(.save(text: "mine", path: "a.txt", root: root.path, base: "old")) }
        #expect(try String(contentsOf: file, encoding: .utf8) == "theirs")

        _ = try await answer(.save(text: "mine", path: "a.txt", root: root.path, base: "theirs"))
        #expect(try String(contentsOf: file, encoding: .utf8) == "mine")

        for call in [MachineCall.save(text: "no", path: "../a.txt", root: root.path, base: ""), .text(path: "../a.txt", root: root.path), .image(path: "../a.txt", root: root.path)] {
            await #expect(throws: ReviewGitError.pathOutsideRoot("../a.txt")) { try await answer(call) }
        }
    }
}
