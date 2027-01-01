@testable import BerthCore
import Foundation
import SQLite3
import Testing

struct AntigravityTests {
    private let first = "a1920000-0000-4000-8000-000000000001"
    private let second = "a1920000-0000-4000-8000-000000000002"
    private let third = "a1920000-0000-4000-8000-000000000003"

    @Test func indexesInteractiveHistoryAndUsesTheNewestWorkspace() throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        try fixture.appendHistory("""
        {"display":"Fixture prompt","timestamp":1000,"workspace":"/fixture/idless"}
        {"display":"Fixture prompt","timestamp":3000,"workspace":"/fixture/first","conversationId":"\(first)"}
        {"display":"A later prompt","timestamp":5000,"workspace":"/fixture/next","conversationId":"\(first)"}
        {"display":"/help","timestamp":7000,"workspace":"/fixture/newest","conversationId":"\(first)","type":"slash_command"}
        {"display":"An older prompt","timestamp":2000,"workspace":"/fixture/old","conversationId":"\(first)"}
        {"display":"Path traversal","timestamp":4000,"workspace":"/fixture/bad","conversationId":"../unexpected"}
        """ + "\n")
        let modified = Date(timeIntervalSince1970: 12)
        let transcript = try fixture.writeTranscript(id: first, lines: [prompt("Name from prompt")], modified: modified)
        _ = try fixture.writeTranscript(id: second, lines: [prompt("Print mode")], modified: modified)
        try fixture.annotate(first, with: #"title: "General \"Greeting\"\\fixture\nToday""#)
        var index = AntigravityIndex(root: fixture.root)
        let sessions = index.refresh()
        #expect(sessions.map(\.id) == [first])
        let session = try #require(sessions.first)
        #expect(session.agent == .antigravity)
        #expect(session.cwd == "/fixture/newest")
        #expect(session.startedAt == Date(timeIntervalSince1970: 2))
        #expect(session.lastPrompt == Date(timeIntervalSince1970: 5))
        #expect(session.lastActivity == modified)
        #expect(session.title == #"General "Greeting"\fixture Today"#)
        #expect(index.url(ofSession: first)?.path == transcript.path)
        #expect(index.url(ofSession: "../unexpected") == nil)
    }

    @Test func idleContextTrimKeepsTheLastOutputAtTheTurnsEnd() throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        try fixture.appendHistory(#"{"display":"Chart the harbour","timestamp":1000,"workspace":"/fixture/a","conversationId":"\#(first)"}"# + "\n")
        let turn = [
            #"{"step_index":0,"type":"USER_INPUT","created_at":"2026-01-02T10:00:00Z","content":"<USER_REQUEST>chart the harbour</USER_REQUEST>"}"#,
            #"{"step_index":1,"type":"PLANNER_RESPONSE","created_at":"2026-01-02T10:00:05Z","model":"m","content":"Charted."}"#,
        ]
        let trim = #"{"step_index":2,"type":"SYSTEM_MESSAGE","created_at":"2026-01-02T11:00:00Z","content":"<SYSTEM_MESSAGE>Context was trimmed</SYSTEM_MESSAGE>"}"#
        let later = try Date("2026-01-02T12:00:00Z", strategy: .iso8601)
        _ = try fixture.writeTranscript(id: first, lines: turn + [trim], modified: later)
        var index = AntigravityIndex(root: fixture.root)
        #expect(try index.refresh().first?.lastOutput == Date("2026-01-02T10:00:05Z", strategy: .iso8601))

        let reply = #"{"step_index":3,"type":"PLANNER_RESPONSE","created_at":"2026-01-02T11:30:00Z","model":"m","content":"Added the legend too."}"#
        _ = try fixture.writeTranscript(id: first, lines: turn + [trim, reply], modified: later.addingTimeInterval(60))
        #expect(try index.refresh().first?.lastOutput == Date("2026-01-02T11:30:00Z", strategy: .iso8601))
    }

    @Test func listsOnlyConversationsWhoseDatabaseExists() throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        try fixture.appendHistory("""
        {"display":"Kept","timestamp":1000,"workspace":"/fixture/a","conversationId":"\(first)"}
        {"display":"Cleaned","timestamp":2000,"workspace":"/fixture/b","conversationId":"\(second)"}
        """ + "\n")
        _ = try fixture.writeTranscript(id: first, lines: [prompt("Kept")])
        _ = try fixture.writeTranscript(id: second, lines: [prompt("Cleaned")], hasConversation: false)
        var index = AntigravityIndex(root: fixture.root)
        #expect(index.refresh().map(\.id) == [first])
    }

    @Test func titlesFallBackToTheFirstPromptThenHistoryDisplay() throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        try fixture.appendHistory("""
        {"display":"History first","timestamp":1234,"workspace":"/fixture/a","conversationId":"\(first)"}
        {"display":"History second","timestamp":2345,"workspace":"/fixture/b","conversationId":"\(second)"}
        {"display":"Never read past the head","timestamp":3456,"workspace":"/fixture/c","conversationId":"\(third)"}
        """ + "\n")
        try fixture.addConversation(second)
        let long = String(repeating: "a", count: 125)
        _ = try fixture.writeTranscript(id: first, lines: [prompt("  Hello   \\t world   \(long)"), prompt("Ignore later prompt")])
        try fixture.annotate(first, with: "unrelated: true")
        _ = try fixture.writeTranscript(id: third, lines: [String(repeating: "x", count: 32 * 1024), prompt("Outside the head")])
        var index = AntigravityIndex(root: fixture.root)
        let sessions = index.refresh()
        #expect(sessions.first(where: { $0.id == first })?.title == "Hello world " + String(long.prefix(108)))
        #expect(sessions.first(where: { $0.id == third })?.title == "Never read past the head")
        let historyOnly = try #require(sessions.first(where: { $0.id == second }))
        #expect(historyOnly.title == "History second")
        #expect(historyOnly.lastActivity == Date(timeIntervalSince1970: 2.345))
        #expect(index.url(ofSession: second) == nil)

        try fixture.annotate(first, with: #"title: "A new annotation""#)
        #expect(index.refresh().first(where: { $0.id == first })?.title == "A new annotation")
        let added = try fixture.writeTranscript(id: second, lines: [prompt("Transcript appeared")])
        #expect(index.refresh().first(where: { $0.id == second })?.title == "Transcript appeared")
        #expect(index.url(ofSession: second)?.path == added.path)
    }

    @Test func listsAndClaimsAFreshSessionThatTypedNoHistory() throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let opened = Date.now.addingTimeInterval(-1)
        var index = AntigravityIndex(root: fixture.root)
        #expect(index.refresh().isEmpty)

        let handoff = "<berth_handoff>\\nEarlier turns\\n</berth_handoff>\\n\\nContinue the work"
        _ = try fixture.writeTranscript(id: first, lines: [prompt(handoff)])
        try fixture.setLatestConversation(first, in: "/fixture/folder")
        let sessions = index.refresh()
        let session = try #require(sessions.first)
        #expect(session.id == first)
        #expect(session.cwd == "/fixture/folder")
        #expect(session.title == "Continue the work")
        #expect(session.titleIsDerived)
        #expect(session.startedAt.map { $0 >= opened } == true)
        #expect(AntigravityLaunch.claim(for: opened, cwd: "/fixture/folder", in: sessions, excluding: [])?.id == first)

        try fixture.setLatestConversation(second, in: "/fixture/folder")
        #expect(index.refresh().map(\.id).contains(first))
        try fixture.annotate(first, with: #"title: "Agent title""#)
        let titled = try #require(index.refresh().first { $0.id == first })
        #expect(titled.title == "Agent title")
        #expect(!titled.titleIsDerived)
    }

    @Test func keepsTwoLaunchesInOneFolderEvenWhenTheCacheFileMovesOn() throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        _ = try fixture.writeTranscript(id: first, lines: [prompt("One")])
        _ = try fixture.writeTranscript(id: second, lines: [prompt("Two")])
        var index = AntigravityIndex(root: fixture.root)
        try fixture.setLatestConversation(first, in: "/fixture/folder")
        #expect(index.refresh().map(\.id) == [first])
        try fixture.setLatestConversation(second, in: "/fixture/folder")
        #expect(Set(index.refresh().map(\.id)) == [first, second])
        #expect(Set(index.searchSources.map(\.sessionID)) == [first, second])
    }

    @Test func refreshReadsAppendsAndResetsAfterHistoryShrinks() throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        try fixture.appendHistory(#"{"display":"First","timestamp":1000,"workspace":"/fixture/a","conversationId":"\#(first)"}"# + "\n")
        try fixture.addConversation(first)
        try fixture.addConversation(second)
        var index = AntigravityIndex(root: fixture.root)
        #expect(index.refresh().map(\.id) == [first])

        try fixture.appendHistory(#"{"display":"Continued","timestamp":2000,"workspace":"/fixture/b","conversationId":"\#(first)"}"# + "\n")
        try fixture.appendHistory(#"{"display":"Second","timestamp":3000,"workspace":"/fixture/c","#)
        let updated = index.refresh()
        #expect(updated.map(\.id) == [first])
        #expect(updated.first?.cwd == "/fixture/b")
        #expect(updated.first?.lastPrompt == Date(timeIntervalSince1970: 2))

        try fixture.appendHistory(#""conversationId":"\#(second)"}"#)
        #expect(Set(index.refresh().map(\.id)) == [first, second])
        let reset = #"{"display":"Reset","timestamp":4000,"workspace":"/fixture/reset","conversationId":"\#(second)"}"# + "\n"
        try Data(reset.utf8).write(to: fixture.history)
        #expect(index.refresh().map(\.title) == ["Reset"])
    }

    @Test func refreshResetsAfterHistoryIsReplacedByALargerFile() throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        try fixture.appendHistory(#"{"display":"First","timestamp":1000,"workspace":"/fixture/a","conversationId":"\#(first)"}"# + "\n")
        try fixture.addConversation(first)
        try fixture.addConversation(second)
        var index = AntigravityIndex(root: fixture.root)
        #expect(index.refresh().map(\.id) == [first])

        let replacement = #"{"display":"A longer replacement prompt","timestamp":2000,"workspace":"/fixture/replacement","conversationId":"\#(second)"}"# + "\n"
        try replacement.write(to: fixture.history, atomically: true, encoding: .utf8)
        let sessions = index.refresh()
        #expect(sessions.map(\.id) == [second])
        #expect(sessions.map(\.title) == ["A longer replacement prompt"])
    }

    @Test func homeUsesTheGeminiDirectory() {
        #expect(AntigravityIndex.home(user: URL(filePath: "/Users/fixture")).path == "/Users/fixture/.gemini/antigravity-cli")
    }

    @Test func newLaunchesPassTheModelAndEffortAndResumesIgnoreThem() {
        let options = LaunchOptions(model: "fixture-model-high", effort: "high")
        let plain = #"/bin/zsh -ilc 'agy ${BERTH_AGY_SETTINGS:+--settings} ${BERTH_AGY_SETTINGS:+"$BERTH_AGY_SETTINGS"} ${BERTH_PROMPT:+-i} ${BERTH_PROMPT:+"$BERTH_PROMPT"} || exec /bin/zsh -il'"#
        #expect(Harness.antigravity.command(.newInWorktree, options) == #"/bin/zsh -ilc 'wt switch --create "agy-$(date +%m%d-%H%M%S)-$$" --no-cd -x agy -- --model fixture-model-high --effort high ${BERTH_AGY_SETTINGS:+--settings} ${BERTH_AGY_SETTINGS:+"$BERTH_AGY_SETTINGS"} ${BERTH_PROMPT:+-i} ${BERTH_PROMPT:+"$BERTH_PROMPT"} || exec /bin/zsh -il'"#)
        for start in [LaunchStart.new] {
            #expect(Harness.antigravity.command(start, LaunchOptions()) == plain)
            #expect(Harness.antigravity.command(start, options) == #"/bin/zsh -ilc 'agy --model fixture-model-high --effort high ${BERTH_AGY_SETTINGS:+--settings} ${BERTH_AGY_SETTINGS:+"$BERTH_AGY_SETTINGS"} ${BERTH_PROMPT:+-i} ${BERTH_PROMPT:+"$BERTH_PROMPT"} || exec /bin/zsh -il'"#)
            #expect(Harness.antigravity.command(start, LaunchOptions(model: "two words; echo fixture")) == plain)
        }
        #expect(Harness.antigravity.command(.attach, options) == #"/bin/zsh -ilc 'agy --conversation "$BERTH_SESSION_ID" ${BERTH_AGY_SETTINGS:+--settings} ${BERTH_AGY_SETTINGS:+"$BERTH_AGY_SETTINGS"} || exec /bin/zsh -il'"#)
        #expect(Harness.antigravity.command(.resume, options) == #"/bin/zsh -ilc 'agy --conversation "$BERTH_SESSION_ID" ${BERTH_AGY_SETTINGS:+--settings} ${BERTH_AGY_SETTINGS:+"$BERTH_AGY_SETTINGS"} ${BERTH_PROMPT:+-i} ${BERTH_PROMPT:+"$BERTH_PROMPT"} || exec /bin/zsh -il'"#)
    }

    @Test func passesTheOpeningPromptAsOneArgumentOnlyWhenPresent() async throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let agy = fixture.root.appending(path: "agy")
        try """
        #!/bin/sh
        printf '%s\\0' "$#"
        for arg do printf '%s\\0' "$arg"; done

        """.write(to: agy, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: agy.path)
        try #"export PATH="$ZDOTDIR:$PATH""#.write(to: fixture.root.appending(path: ".zshrc"), atomically: true, encoding: .utf8)

        let prompt = "  Review \"quoted\" and 'single-quoted' text with $HOME\nThen check the next line.  "
        for openingPrompt in [nil, prompt] {
            var environment = ["HOME": fixture.root.path, "ZDOTDIR": fixture.root.path, "PATH": "/usr/bin:/bin"]
            environment[AntigravityLaunch.promptVariable] = openingPrompt
            let process = Process()
            let output = Pipe()
            process.executableURL = URL(filePath: "/bin/sh")
            process.arguments = ["-c", Harness.antigravity.command(.new, LaunchOptions())]
            process.environment = environment
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = output
            let (exits, exited) = AsyncStream<Void>.makeStream()
            process.terminationHandler = { _ in exited.finish() }
            try process.run()
            let args = await onBlockingThread { output.fileHandleForReading.readDataToEndOfFile() }
            for await _ in exits {}
            #expect(process.terminationStatus == 0)
            let expected = openingPrompt.map { "2\0-i\0\($0)\0" } ?? "0\0"
            #expect(args == Data(expected.utf8))
        }
    }

    @Test func claimsTheEarliestUnclaimedSessionWithTheSameResolvedWorkspace() {
        let opened = Date(timeIntervalSince1970: 100)
        func session(_ id: String, _ delay: TimeInterval?, cwd: String = "/private/tmp", agent: Agent = .antigravity) -> SessionSummary {
            SessionSummary(id: id, cwd: cwd, title: id, lastActivity: opened, agent: agent, startedAt: delay.map { opened + $0 })
        }
        let sessions = [
            session("older", -1),
            session("other-agent", 0, agent: .codex),
            session("unknown-start", nil),
            session("different-workspace", 0, cwd: "/tmp/subfolder"),
            session("later", 3, cwd: "/tmp"),
            session("first", 0),
        ]
        #expect(AntigravityLaunch.claim(for: opened, cwd: "/tmp", in: sessions, excluding: [])?.id == "first")
        #expect(AntigravityLaunch.claim(for: opened, cwd: "/private/tmp", in: sessions, excluding: ["first"])?.id == "later")
        #expect(AntigravityLaunch.claim(for: opened, cwd: "/tmp", in: sessions, excluding: ["first", "later"]) == nil)
    }

    @Test func claimsFromALinkedWorktreeOfTheSameRepository() throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let main = fixture.root.appending(path: "repository")
        let worktree = fixture.root.appending(path: "repository.worktrees/fixture")
        let gitDirectory = main.appending(path: ".git/worktrees/fixture")
        try FileManager.default.createDirectory(at: gitDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: worktree, withIntermediateDirectories: true)
        try "gitdir: \(gitDirectory.path)\n".write(to: worktree.appending(path: ".git"), atomically: true, encoding: .utf8)
        try "../..\n".write(to: gitDirectory.appending(path: "commondir"), atomically: true, encoding: .utf8)
        let opened = Date(timeIntervalSince1970: 100)
        let session = SessionSummary(id: first, cwd: worktree.path, title: "Worktree", lastActivity: opened, agent: .antigravity, startedAt: opened)
        #expect(AntigravityLaunch.claim(for: opened, cwd: main.path, in: [session], excluding: [])?.id == first)
        #expect(AntigravityLaunch.claim(for: opened, cwd: fixture.root.appending(path: "other").path, in: [session], excluding: []) == nil)
    }

    @Test func reportsLiveStatusFromCompleteTranscriptSteps() throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let recent = Date(timeIntervalSince1970: Date.now.timeIntervalSince1970.rounded(.down))
        let stale = recent - 600
        let opened = recent - 900
        let start = prompt("Find the fixture")
        let end = #"{"step_index":2,"type":"PLANNER_RESPONSE","content":"Done.","tool_calls":[]}"#
        let tool = #"{"step_index":2,"type":"PLANNER_RESPONSE","content":"Looking.","tool_calls":[{"id":"fixture-tool"}]}"#
        let noContent = #"{"step_index":2,"type":"PLANNER_RESPONSE","tool_calls":[]}"#
        let canceled = #"{"step_index":3,"type":"GENERIC","status":"CANCELED","content":"Step was canceled"}"#
        let canceledPlanner = #"{"step_index":2,"type":"PLANNER_RESPONSE","status":"CANCELED"}"#
        let denied = #"{"step_index":3,"type":"GENERIC","status":"ERROR","error":"permission check failed: user denied permission to run command"}"#
        let failed = #"{"step_index":3,"type":"GENERIC","status":"ERROR","error":"Command exited with code 1"}"#
        let oversized = #"{"step_index":1,"type":"GENERIC","content":""# + String(repeating: "x", count: 65_536) + #""}"#
        let cases: [(id: String, lines: [String], suffix: String, modified: Date, status: String)] = [
            ("open", [start], "", recent, "busy"),
            ("ended", [start, end], "", recent, "idle"),
            ("tool", [start, tool], "", recent, "busy"),
            ("canceled", [start, tool, canceled], "", recent, "idle"),
            ("canceled-planner", [start, canceledPlanner], "", recent, "idle"),
            ("denied", [start, tool, denied], "", recent, "idle"),
            ("failed", [start, tool, failed], "", recent, "busy"),
            ("no-content", [start, noContent], "", recent, "busy"),
            ("stale", [start], "", stale, "idle"),
            ("torn", [end], #"{"type":"USER_INPUT""#, recent, "idle"),
            ("no-newline", [start], end, recent, "busy"),
            ("malformed", [end, #"{"type":"USER_INPUT""#], "", recent, "idle"),
            ("long-step", [end, oversized], "", recent, "busy"),
            ("cut-line", [oversized, end], "", recent, "idle"),
            ("at-window-start", [start, end], String(repeating: "{", count: 65_536 - end.utf8.count - 1), recent, "idle"),
        ]
        let tabs = try cases.map { row in
            let url = try fixture.writeTranscript(id: row.id, lines: row.lines, suffix: row.suffix, modified: row.modified)
            return LiveProbe.Tab(sessionID: row.id, cwd: "/fixture", terminalTitle: "Action Required", opened: opened, transcript: url)
        }
        let probe = LiveProbe(directory: fixture.root, tabs: tabs + [
            LiveProbe.Tab(sessionID: "fresh", cwd: "/fixture", terminalTitle: "Working", opened: opened, transcript: nil),
            LiveProbe.Tab(sessionID: "missing", cwd: "/fixture", terminalTitle: "", opened: opened, transcript: fixture.root.appending(path: "missing")),
            LiveProbe.Tab(sessionID: "", cwd: "/fixture", terminalTitle: "Working", opened: opened, transcript: nil),
        ])
        let records = Harness.antigravity.readLive(probe)
        #expect(records.map(\.sessionId) == cases.map(\.id) + ["fresh", "missing"])
        #expect(records.map(\.status) == cases.map(\.status) + ["idle", "idle"])
        #expect(records.map(\.statusUpdatedAt) == (cases.map(\.modified) + [opened, opened]).map { $0.timeIntervalSince1970 * 1000 })
        for record in records {
            #expect(record.pid == 0)
            #expect(record.kind == "tab")
            #expect(record.cwd == "/fixture")
            #expect(record.waitingFor == nil)
            #expect(record.observesWaiting == false)
            #expect(record.startedAt == opened.timeIntervalSince1970 * 1000)
        }
    }

    @Test func ignoresAnOpenTurnUntilTheTranscriptChangesAfterInterruption() throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let recent = Date(timeIntervalSince1970: Date.now.timeIntervalSince1970.rounded(.down))
        let lines = [prompt("Check the fixture")]
        let url = try fixture.writeTranscript(id: "interrupted", lines: lines, modified: recent - 5)
        let tab = LiveProbe.Tab(sessionID: "interrupted", cwd: "/fixture", terminalTitle: "", opened: recent - 30, transcript: url, interruptedAt: recent - 5)
        let probe = LiveProbe(directory: fixture.root, tabs: [tab])
        #expect(Harness.antigravity.readLive(probe).first?.status == "idle")

        _ = try fixture.writeTranscript(id: "interrupted", lines: lines + [prompt("Try again")], modified: recent)
        #expect(Harness.antigravity.readLive(probe).first?.status == "busy")
    }

    @Test(arguments: ["a1920000-0000-4000-8000-000000000001", "not-a-uuid"]) func readsWALStatusOnlyForValidSessionIDs(id: String) throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let validID = UUID(uuidString: id) != nil
        let directory = fixture.root.appending(path: "conversations")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: "\(id).db")
        let modified = Date(timeIntervalSince1970: Date.now.timeIntervalSince1970.rounded(.down) - 600)
        let transcript = try fixture.writeTranscript(id: id, lines: [prompt("Read a file")], modified: modified, hasConversation: false)
        let tab = LiveProbe.Tab(sessionID: id, cwd: "/fixture", terminalTitle: "", opened: modified - 30, transcript: transcript)
        let probe = LiveProbe(directory: fixture.root, tabs: [tab])
        #expect(AntigravityApproval.stepStatus(in: url) == nil)
        let missing = try #require(Harness.antigravity.readLive(probe).first)
        #expect(missing.status == "idle")
        #expect(missing.observesWaiting == false)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)

        do {
            var database: OpaquePointer?
            defer { #expect(sqlite3_close(database) == SQLITE_OK) }
            try #require(sqlite3_open(url.path, &database) == SQLITE_OK)
            var persistWAL: Int32 = 0
            try #require(sqlite3_file_control(database, "main", SQLITE_FCNTL_PERSIST_WAL, &persistWAL) == SQLITE_OK)
            try #require(sqlite3_exec(database, """
            PRAGMA journal_mode=WAL;
            CREATE TABLE steps(idx integer, step_type integer NOT NULL DEFAULT 0, status integer NOT NULL DEFAULT 0, step_payload blob);
            """, nil, nil, nil) == SQLITE_OK)
            #expect(FileManager.default.fileExists(atPath: url.path + "-wal"))
            #expect(FileManager.default.fileExists(atPath: url.path + "-shm"))
            #expect(AntigravityApproval.stepStatus(in: url) == nil)

            try #require(sqlite3_exec(database, "INSERT INTO steps (idx, step_type, status) VALUES (15, 132, 9), (16, 132, 9), (17, 132, 1), (1, 132, 3)", nil, nil, nil) == SQLITE_OK)
            #expect(AntigravityApproval.stepStatus(in: url)?.status == 9)
            let pending = try #require(Harness.antigravity.readLive(probe).first)
            #expect(pending.status == (validID ? "waiting" : "idle"))
            #expect(pending.waitingFor == (validID ? "permission prompt" : nil))
            #expect(pending.observesWaiting == validID)
            #expect(pending.statusUpdatedAt == modified.timeIntervalSince1970 * 1000 + (validID ? 15 : 0))

            try #require(sqlite3_exec(database, "UPDATE steps SET status = 3 WHERE idx = 15", nil, nil, nil) == SQLITE_OK)
            let next = try #require(Harness.antigravity.readLive(probe).first)
            #expect(next.status == (validID ? "waiting" : "idle"))
            #expect(next.statusUpdatedAt == modified.timeIntervalSince1970 * 1000 + (validID ? 16 : 0))

            try #require(sqlite3_exec(database, "UPDATE steps SET status = 3 WHERE idx = 16", nil, nil, nil) == SQLITE_OK)
            #expect(AntigravityApproval.stepStatus(in: url)?.status == 1)
            let confirmed = try #require(Harness.antigravity.readLive(probe).first)
            #expect(confirmed.status == (validID ? "busy" : "idle"))
            #expect(confirmed.waitingFor == nil)
            #expect(confirmed.observesWaiting == validID)
            #expect(confirmed.statusUpdatedAt == modified.timeIntervalSince1970 * 1000)

            try #require(sqlite3_exec(database, "UPDATE steps SET status = 8 WHERE idx = 17", nil, nil, nil) == SQLITE_OK)
            #expect(Harness.antigravity.readLive(probe).first?.status == (validID ? "busy" : "idle"))

            let interrupted = LiveProbe(directory: fixture.root, tabs: [LiveProbe.Tab(sessionID: id, cwd: "/fixture", terminalTitle: "", opened: modified - 30, transcript: transcript, interruptedAt: modified + 1)])
            #expect(Harness.antigravity.readLive(interrupted).first?.status == "idle")

            let now = Date(timeIntervalSince1970: Date.now.timeIntervalSince1970.rounded(.down))
            _ = try fixture.writeTranscript(id: id, lines: [prompt("Read a file")], modified: now, hasConversation: false)
            try #require(sqlite3_exec(database, "UPDATE steps SET status = 6 WHERE idx = 17", nil, nil, nil) == SQLITE_OK)
            #expect(Harness.antigravity.readLive(probe).first?.status == (validID ? "idle" : "busy"))

            _ = try fixture.writeTranscript(id: id, lines: [prompt("Read a file")], modified: modified, hasConversation: false)
            try #require(sqlite3_exec(database, "UPDATE steps SET status = 3 WHERE idx = 17", nil, nil, nil) == SQLITE_OK)
            #expect(Harness.antigravity.readLive(probe).first?.status == "idle")
        }

        let before = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(before == [url.lastPathComponent])
        #expect(AntigravityApproval.stepStatus(in: url) == nil)
        let offline = try #require(Harness.antigravity.readLive(probe).first)
        #expect(offline.status == "idle")
        #expect(offline.waitingFor == nil)
        #expect(offline.observesWaiting == false)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == before)
    }

    @Test func contextComesFromTheLastPlannerResponse() throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        try fixture.appendHistory(#"{"display":"Hi","timestamp":1000,"workspace":"/fixture/a","conversationId":"\#(first)"}"# + "\n")
        _ = try fixture.writeTranscript(id: first, lines: [
            prompt("Hi"),
            #"{"step_index":2,"type":"PLANNER_RESPONSE","model":"gemini-4-neon-low","input_tokens":1000,"cache_read_tokens":0,"content":"Older"}"#,
            #"{"step_index":3,"type":"GENERIC","status":"DONE","content":"ok"}"#,
            #"{"step_index":4,"type":"PLANNER_RESPONSE","model":"gemini-4-neon-high","input_tokens":84000,"cache_read_tokens":16000,"output_tokens":9,"content":"Newest"}"#,
            #"{"step_index":5,"type":"GENERIC","status":"DONE","content":"ok"}"#,
        ])
        var index = AntigravityIndex(root: fixture.root)
        let context = try #require(index.refresh().first?.context)
        #expect(context.model == "gemini-4-neon-high")
        #expect(context.tokens == 100_000)
        #expect(context.window == 1_000_000)
        #expect(try Harness.antigravity.summaryContext?(#require(index.refresh().first))?.model == "gemini-4-neon-high")
    }

    @Test func unknownModelFamiliesHaveNoWindowAndCatalogParsesTabs() {
        #expect(AntigravityModels.window(for: "claude-sonnet-5-5-high") == 200_000)
        #expect(AntigravityModels.window(for: "mystery-1") == nil)
        let catalog = AntigravityModels.parseCatalog("Fetching available models...\ngemini-4-neon-high\tGemini 4 Neon (High)\nbad slug\tNope\n")
        #expect(catalog == [HarnessModel(slug: "gemini-4-neon-high", title: "Gemini 4 Neon (High)")])
    }

    @Test func trackedModesCycleInTheOrderShiftTabVisits() {
        let tracking = Harness.antigravity.modeTracking
        #expect(tracking?.start == "auto")
        #expect(tracking?.cycle.reachable(from: "auto") == ["auto", "plan", "default", "acceptEdits"])
        #expect(tracking?.cycle.next(after: "acceptEdits") == "auto")
    }

    @Test func indexesPullRequestsAndIssuesFromTheTranscriptIncrementally() throws {
        let fixture = try Fixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        try fixture.appendHistory(#"{"display":"Fix it","timestamp":3000,"workspace":"/fixture/first","conversationId":"\#(first)"}"# + "\n")
        let created = #"{"step_index":3,"type":"GENERIC","status":"DONE","content":"Command exited with code 0.\n\nCommand output:\nhttps://github.com/example/widgets/pull/42\n"}"#
        let mentioned = #"{"step_index":5,"type":"GENERIC","status":"DONE","content":"Command exited with code 0.\n\nCommand output:\nSee https://github.com/example/other/pull/7 for context"}"#
        let url = try fixture.writeTranscript(id: first, lines: [prompt("Fix https://github.com/example/widgets/issues/12"), created, mentioned])
        var index = AntigravityIndex(root: fixture.root)
        let session = try #require(index.refresh().first)
        #expect(session.pullRequests == [PullRequestLink(repository: "example/widgets", number: 42)])
        #expect(session.issueRefs == [IssueRef(repository: "example/widgets", number: 12)])

        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((created.replacing("/pull/42", with: "/pull/43") + "\n").utf8))
        try handle.close()
        let later = try #require(index.refresh().first)
        #expect(later.pullRequests.map(\.number) == [42, 43])
        #expect(later.issueRefs == session.issueRefs)
    }

    private func prompt(_ text: String) -> String {
        #"{"step_index":1,"type":"USER_INPUT","content":"<USER_REQUEST>\n\#(text)\n</USER_REQUEST>\n<ADDITIONAL_METADATA>Ignore this</ADDITIONAL_METADATA>"}"#
    }

    private struct Fixture {
        let root = FileManager.default.temporaryDirectory.appending(path: "antigravity-\(UUID().uuidString)")
        var history: URL { root.appending(path: "history.jsonl") }

        init() throws {
            try FileManager.default.createDirectory(at: root.appending(path: "annotations"), withIntermediateDirectories: true)
        }

        func appendHistory(_ text: String) throws {
            if !FileManager.default.fileExists(atPath: history.path) {
                try Data().write(to: history)
            }
            let handle = try FileHandle(forWritingTo: history)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(text.utf8))
        }

        func addConversation(_ id: String) throws {
            let conversations = root.appending(path: "conversations")
            try FileManager.default.createDirectory(at: conversations, withIntermediateDirectories: true)
            try Data().write(to: conversations.appending(path: "\(id).db"))
        }

        func setLatestConversation(_ id: String, in workspace: String) throws {
            let cache = root.appending(path: "cache")
            try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
            try JSONEncoder().encode([workspace: id]).write(to: cache.appending(path: "last_conversations.json"))
        }

        func annotate(_ id: String, with text: String) throws {
            try text.write(to: root.appending(path: "annotations/\(id).pbtxt"), atomically: true, encoding: .utf8)
        }

        func writeTranscript(id: String, lines: [String], suffix: String = "", modified: Date = .now, hasConversation: Bool = true) throws -> URL {
            if hasConversation { try addConversation(id) }
            let logs = root.appending(path: "brain/\(id)/.system_generated/logs")
            try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
            let file = logs.appending(path: "transcript_full.jsonl")
            try (lines.joined(separator: "\n") + "\n" + suffix).write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: file.path)
            return file
        }
    }
}
