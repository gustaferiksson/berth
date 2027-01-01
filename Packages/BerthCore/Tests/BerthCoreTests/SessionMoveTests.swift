@testable import BerthCore
import Foundation
import SQLite3
import Testing

final class SessionMoveTests {
    private let base = FileManager.default.temporaryDirectory.appending(path: "berth-move-tests-\(UUID().uuidString)").resolvingSymlinksInPath()
    private let old = "0c5a4f0e-8d0f-4a39-9a3e-0f6c3f0a1111"
    private let new = UUID().uuidString.lowercased()
    private var here: URL { base.appending(path: "here/tides") }
    private var there: URL { base.appending(path: "there/tides") }
    private var oldHome: URL { base.appending(path: "here/home") }
    private var newHome: URL { base.appending(path: "there/home") }

    init() throws {
        ReviewGitTests.isolatedGitConfig
        for folder in [here, there.deletingLastPathComponent(), oldHome, newHome] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    }

    deinit {
        try? FileManager.default.removeItem(at: base)
    }

    @discardableResult
    private func git(_ repo: URL, _ arguments: String...) async throws -> String {
        try await String(decoding: ReviewGit.git(arguments, in: repo.path), as: UTF8.self).trimmingCharacters(in: .newlines)
    }

    private func write(_ text: String, to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    private func read(_ file: URL) throws -> String {
        try String(contentsOf: file, encoding: .utf8)
    }

    private func makeClones() async throws {
        try await git(here, "init", "--quiet", "-b", "main")
        try write("one\n", to: here.appending(path: "docs/a.txt"))
        try write("gone\n", to: here.appending(path: "b.txt"))
        try write(".env\n", to: here.appending(path: ".gitignore"))
        try await git(here, "add", ".")
        try await git(here, "commit", "--quiet", "-m", "first")
        try await git(base, "clone", "--quiet", here.path, there.path)
    }

    private func move(from source: URL, subfolder: String = "", to target: URL) async throws -> (folder: URL, work: SessionMove.Work, keepsBranch: Bool) {
        let id = UUID().uuidString.lowercased()
        let bundle = base.appending(path: "\(id).bundle")
        let found = try #require(await MovedWork.checkout(of: source.path, among: [base.path, target.path]))
        #expect(found.path == target.path)
        let work = try await MovedWork.pack(in: source.appending(path: subfolder).path, without: found.commits, as: id, into: bundle)
        let landing = try await MovedWork.place(work, from: bundle, in: target.path, as: id)
        return (URL(filePath: landing.folder), work, landing.keepsBranch)
    }

    @Test func workGoesToTheOtherMacAndComesBackIntoTheSameBranch() async throws {
        try await makeClones()
        try await git(here, "checkout", "--quiet", "-b", "feature/tides")
        try write("two\n", to: here.appending(path: "c.txt"))
        try await git(here, "add", ".")
        try await git(here, "commit", "--quiet", "-m", "second")
        try write("changed\n", to: here.appending(path: "docs/a.txt"))
        try FileManager.default.removeItem(at: here.appending(path: "b.txt"))
        try write("new\n", to: here.appending(path: "un tracked.txt"))
        try write("secret\n", to: here.appending(path: ".env"))
        let status = try await git(here, "status", "--short")

        let (folder, work, keepsBranch) = try await move(from: here, subfolder: "docs", to: there)
        let worktree = folder.deletingLastPathComponent()
        #expect(folder.path == base.appending(path: "there/tides.worktrees/feature-tides/docs").path)
        #expect(keepsBranch)
        #expect(try await git(worktree, "status", "--short") == status)
        #expect(try await git(worktree, "log", "--format=%s") == "second\nfirst")
        #expect(try await git(worktree, "branch", "--show-current") == "feature/tides")
        #expect(try read(folder.appending(path: "a.txt")) == "changed\n")
        #expect(!FileManager.default.fileExists(atPath: worktree.appending(path: ".env").path))
        #expect(try await git(here, "status", "--short") == status)
        #expect(try await git(there, "status", "--short").isEmpty)
        try await MovedWork.markMoved(work, in: here.path)

        try await git(worktree, "commit", "--quiet", "--all", "-m", "third")
        try FileManager.default.removeItem(at: worktree.appending(path: "un tracked.txt"))
        try write("later\n", to: worktree.appending(path: "d.txt"))

        let back = try await move(from: worktree, to: here).folder
        #expect(back.standardizedFileURL.path == here.path)
        #expect(try await git(here, "log", "--format=%s") == "third\nsecond\nfirst")
        #expect(try await git(here, "status", "--short") == "?? d.txt")
        #expect(try read(here.appending(path: ".env")) == "secret\n")
        #expect(try await git(here, "for-each-ref", "refs/berth").isEmpty)
    }

    @Test func changesMadeInTheMeantimeStayAndTheWorkGetsItsOwnBranch() async throws {
        try await makeClones()
        try write("mine\n", to: here.appending(path: "docs/a.txt"))
        try write("theirs\n", to: there.appending(path: "docs/a.txt"))

        let (folder, _, keepsBranch) = try await move(from: here, to: there)
        let branch = try await git(folder, "branch", "--show-current")
        #expect(!keepsBranch)
        #expect(branch.wholeMatch(of: /main-[0-9a-f]{8}/) != nil)
        #expect(try read(folder.appending(path: "docs/a.txt")) == "mine\n")
        #expect(try read(there.appending(path: "docs/a.txt")) == "theirs\n")
        #expect(try await git(there, "branch", "--show-current") == "main")
    }

    @Test func aBranchWithOtherCommitsIsNotReplaced() async throws {
        try await makeClones()
        try await git(here, "checkout", "--quiet", "-b", "feature/tides")
        try await git(there, "branch", "feature/tides")
        try await git(there, "checkout", "--quiet", "feature/tides")
        try write("theirs\n", to: there.appending(path: "e.txt"))
        try await git(there, "add", ".")
        try await git(there, "commit", "--quiet", "-m", "theirs")
        try await git(there, "checkout", "--quiet", "main")

        let folder = try await move(from: here, to: there).folder
        #expect(try await git(folder, "branch", "--show-current").hasPrefix("feature/tides-"))
        #expect(try await git(there, "log", "-1", "--format=%s", "feature/tides") == "theirs")
    }

    /// The branch is checked out in `there` and hasn't changed since it was moved out to `here`.
    private func moveOut() async throws {
        try await makeClones()
        try await git(there, "checkout", "--quiet", "-b", "feature/tides")
        try write("there\n", to: there.appending(path: "docs/a.txt"))
        let (folder, work, _) = try await move(from: there, to: here)
        try await MovedWork.markMoved(work, in: there.path)
        try await git(folder, "commit", "--quiet", "--all", "-m", "second")
    }

    private var movedOut: URL { base.appending(path: "here/tides.worktrees/feature-tides") }

    @Test func anIgnoredFileIsNeverOverwritten() async throws {
        try await moveOut()
        try write("theirs\n", to: there.appending(path: ".env"))
        try write("mine\n", to: movedOut.appending(path: ".env"))
        try await git(movedOut, "add", "--force", ".env")

        let (folder, _, keepsBranch) = try await move(from: movedOut, to: there)
        #expect(!keepsBranch)
        #expect(try read(there.appending(path: ".env")) == "theirs\n")
        #expect(try read(there.appending(path: "docs/a.txt")) == "there\n")
        #expect(try read(folder.appending(path: ".env")) == "mine\n")
    }

    @Test func whatIsOnlyStagedIsNeverDropped() async throws {
        try await moveOut()
        try write("staged\n", to: there.appending(path: "docs/a.txt"))
        try await git(there, "add", ".")
        try write("there\n", to: there.appending(path: "docs/a.txt"))

        #expect(try await !move(from: movedOut, to: there).keepsBranch)
        #expect(try await git(there, "show", ":docs/a.txt") == "staged")
    }

    @Test func aMergeInProgressStaysWhereItIs() async throws {
        try await makeClones()
        try await git(here, "checkout", "--quiet", "-b", "other")
        try write("other\n", to: here.appending(path: "docs/a.txt"))
        try await git(here, "commit", "--quiet", "--all", "-m", "other")
        try await git(here, "checkout", "--quiet", "main")
        try write("main\n", to: here.appending(path: "docs/a.txt"))
        try await git(here, "commit", "--quiet", "--all", "-m", "main")
        _ = try? await git(here, "merge", "other")
        let status = try await git(here, "status", "--short")

        await #expect(throws: ReviewGitError.elsewhere(message: "A merge or rebase is in progress. Finish it, then move the session.")) { _ = try await self.move(from: self.here, to: self.there) }
        #expect(try await git(here, "status", "--short") == status)
        #expect(try await git(here, "for-each-ref", "refs/berth").isEmpty)
    }

    @Test func aCheckoutIsRestoredWhenItsFilesCannotBeWritten() async throws {
        try await moveOut()
        try write("kept\n", to: there.appending(path: "notes.txt"))
        let (_, work, _) = try await move(from: there, to: here)
        try await MovedWork.markMoved(work, in: there.path)
        try await git(there, "config", "filter.broken.smudge", "false")
        try await git(there, "config", "filter.broken.required", "true")
        try write("*.bin filter=broken\n", to: movedOut.appending(path: ".gitattributes"))
        try write("data\n", to: movedOut.appending(path: "a.bin"))
        let status = try await git(there, "status", "--short")

        await #expect(throws: (any Error).self) { _ = try await self.move(from: self.movedOut, to: self.there) }
        let after = try await git(there, "status", "--short")
        #expect(after == status)
        #expect(try read(there.appending(path: "notes.txt")) == "kept\n")
        #expect(try read(there.appending(path: "docs/a.txt")) == "there\n")
    }

    private func moveConversation(_ agent: Agent, transcript: URL) async throws -> String {
        let package = try await SessionMove.pack(SessionMove.Departure(agent: agent, sessionID: old, newID: new, transcript: transcript.path, folder: here.path, knownCommits: nil), home: oldHome)
        let file = base.appending(path: "arrived.tgz")
        var received = Data()
        while received.count < package.size { try received.append(SessionMove.chunk(of: package.id, from: received.count)) }
        try received.write(to: file)
        #expect(throws: (any Error).self) { try SessionMove.chunk(of: package.id, from: 0) }

        try FileManager.default.createDirectory(at: there, withIntermediateDirectories: true)
        let folder = try await SessionMove.unpack(SessionMove.Arrival(agent: agent, id: new, file: file.path, previousFolder: here.path, folder: there.path, work: nil), home: newHome)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        return folder.folder
    }

    @Test func claudeConversationIsFoundInItsNewFolder() async throws {
        let project = oldHome.appending(path: ".claude/projects/-here-tides")
        let transcript = project.appending(path: "\(old).jsonl")
        try write(#"{"type":"user","sessionId":"\#(old)","cwd":"\#(here.path)","timestamp":"2027-01-01T10:00:00.000Z","uuid":"a","message":{"role":"user","content":"Chart the tides"}}"#, to: transcript)
        try write(#"{"sessionId":"\#(old)"}"#, to: project.appending(path: "\(old)/subagents/agent-1.jsonl"))

        let folder = try await moveConversation(.claude, transcript: transcript)
        let slug = folder.replacing(/[^A-Za-z0-9]/, with: "-")
        let moved = newHome.appending(path: ".claude/projects/\(slug)/\(new).jsonl")
        let summary = try #require(Transcript.summary(of: moved))
        #expect(summary.id == new)
        #expect(summary.cwd == folder)
        #expect(summary.title == "Chart the tides")
        #expect(try read(newHome.appending(path: ".claude/projects/\(slug)/\(new)/subagents/agent-1.jsonl")) == #"{"sessionId":"\#(new)"}"#)
        #expect(try read(transcript).contains(old))
    }

    @Test func codexConversationIsFoundInItsNewFolder() async throws {
        let codex = oldHome.appending(path: ".codex")
        let transcript = codex.appending(path: "sessions/2026/12/31/rollout-2026-12-31T23-10-00-\(old).jsonl")
        let lines = [
            #"{"timestamp":"2026-12-31T23:10:00.000Z","type":"session_meta","payload":{"id":"\#(old)","timestamp":"2026-12-31T23:10:00.000Z","cwd":"\#(here.path)","originator":"codex-tui","source":"cli"}}"#,
            #"{"timestamp":"2026-12-31T23:10:01.000Z","type":"event_msg","payload":{"type":"user_message","message":"Look in \#(here.path)"}}"#,
            #"{"timestamp":"2026-12-31T23:10:02.000Z","type":"turn_context","payload":{"cwd":"\#(here.path)","model":"fixture"}}"#,
        ]
        try write(lines.joined(separator: "\n") + "\n", to: transcript)
        try write(#"{"id":"other","thread_name":"Other"}"# + "\n" + #"{"id":"\#(old)","thread_name":"Tide charts"}"# + "\n", to: codex.appending(path: "session_index.jsonl"))
        try write(#"{"id":"theirs","thread_name":"Theirs"}"#, to: newHome.appending(path: ".codex/session_index.jsonl"))

        let folder = try await moveConversation(.codex, transcript: transcript)
        var index = CodexIndex(root: newHome.appending(path: ".codex"))
        let summary = try #require(index.refresh().first)
        #expect(summary.id == new)
        #expect(summary.cwd == folder)
        #expect(summary.title == "Tide charts")
        #expect(try read(newHome.appending(path: ".codex/session_index.jsonl")).split(separator: "\n").count == 2)
        #expect(try read(newHome.appending(path: ".codex/sessions/2026/12/31/rollout-2026-12-31T23-10-00-\(new).jsonl")).contains("Look in \(here.path)"))
    }

    @Test func antigravityConversationKeepsStepsThatAreOnlyInTheLog() async throws {
        let agy = oldHome.appending(path: ".gemini/antigravity-cli")
        let transcript = agy.appending(path: "brain/\(old)/.system_generated/logs/transcript_full.jsonl")
        try write(#"{"type":"USER_INPUT","content":"Chart the tides"}"# + "\n", to: transcript)
        try write(#"{"display":"Chart the tides","timestamp":1798726534317,"workspace":"\#(here.path)","conversationId":"\#(old)"}"# + "\n", to: agy.appending(path: "history.jsonl"))
        try FileManager.default.createDirectory(at: agy.appending(path: "conversations"), withIntermediateDirectories: true)
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        try #require(sqlite3_open(agy.appending(path: "conversations/\(old).db").path, &database) == SQLITE_OK)
        try #require(sqlite3_exec(database, "PRAGMA journal_mode=WAL; CREATE TABLE meta (id TEXT); INSERT INTO meta VALUES ('\(old)')", nil, nil, nil) == SQLITE_OK)

        let folder = try await moveConversation(.antigravity, transcript: transcript)
        let root = newHome.appending(path: ".gemini/antigravity-cli")
        var index = AntigravityIndex(root: root)
        let summary = try #require(index.refresh().first)
        #expect(summary.id == new)
        #expect(summary.cwd == folder)

        var moved: OpaquePointer?
        var statement: OpaquePointer?
        defer {
            sqlite3_finalize(statement)
            sqlite3_close(moved)
        }
        try #require(sqlite3_open(root.appending(path: "conversations/\(new).db").path, &moved) == SQLITE_OK)
        try #require(sqlite3_prepare_v2(moved, "SELECT id FROM meta", -1, &statement, nil) == SQLITE_OK)
        try #require(sqlite3_step(statement) == SQLITE_ROW)
        #expect(sqlite3_column_text(statement, 0).map { String(cString: $0) } == new)
    }
}
