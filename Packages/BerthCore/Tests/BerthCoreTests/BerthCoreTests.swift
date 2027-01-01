@testable import BerthCore
import Foundation
import Testing

struct TranscriptTests {
    private let fixtures = Bundle.module.url(forResource: "Fixtures", withExtension: nil)!

    private func summary(_ name: String) -> SessionSummary? {
        Transcript.summary(of: fixtures.appending(path: "\(name).jsonl"))
    }

    @Test func customTitleWinsOverAITitle() {
        #expect(summary("custom-title")?.title == "widget work")
        #expect(summary("custom-title")?.cwd == "/Users/example/Repos/alpha")
        #expect(summary("custom-title")?.id == "custom-title")
    }

    @Test func lastAITitleWins() {
        #expect(summary("ai-title")?.title == "Login bug fix")
        #expect(summary("ai-title")?.cwd == "/Users/example/Repos/beta")
    }

    @Test func firstRealPromptIsCleanedUp() {
        #expect(summary("first-prompt")?.title == "Refactor the parser so it streams")
        #expect(summary("first-prompt")?.cwd == "/Users/example/Repos/gamma")
    }

    @Test func headlessSessionsStayOutOfGroupsAndTasksUnlessShown() throws {
        let headless = try #require(summary("entrypoint-sdk-cli"))
        let interactive = try #require(summary("entrypoint-cli"))
        #expect(headless.isHeadless)
        #expect(!interactive.isHeadless)

        let hiding = SessionGrouping(mode: .flat, customGroups: [], repositoryRoots: [:])
        let sessions = hiding.visible([headless, interactive])
        #expect(hiding.groups(sessions).flatMap(\.sessions).map(\.id) == ["entrypoint-cli"])
        let taskSessions = sessions.map { TaskSession(id: $0.id, lastPrompt: $0.lastPrompt, repository: "acme/alpha", repositories: ["acme/alpha"]) }
        #expect(TaskFormation.form(TaskState(), sessions: taskSessions).shown.flatMap(\.sessionIDs).allSatisfy { $0 == "entrypoint-cli" })

        let showing = SessionGrouping(mode: .flat, customGroups: [], repositoryRoots: [:], showsHeadless: true)
        #expect(showing.visible([headless, interactive]).count == 2)
    }

    @Test func movedSessionLivesInItsRelocatedFolder() {
        #expect(summary("-Users-example-Repos-delta/moved")?.cwd == "/Users/example/Repos/delta")
    }

    @Test func folderIsTheCwdMatchingTheProjectSlugNotABashCd() {
        let records = Transcript.records(in: Data("""
        {"type":"user","cwd":"/Users/example/Repos/alpha","message":{"content":"hi"}}
        {"type":"assistant","cwd":"/Users/example/Repos/delta"}
        {"type":"assistant","cwd":"/Users/example/Repos/delta/docs"}
        """.utf8), dropFirst: false, dropLast: false)
        let movedOutOfTail = Transcript.summary(id: "a", folder: "-Users-example-Repos-delta", modified: .now, head: Array(records.prefix(1)), tail: Array(records.dropFirst()))
        let bashCdOnly = Transcript.summary(id: "b", folder: "-Users-example-Repos-alpha", modified: .now, head: Array(records.prefix(1)), tail: Array(records.suffix(1)))
        let unknownSlug = Transcript.summary(id: "c", folder: "ssh-1234", modified: .now, head: Array(records.prefix(1)), tail: Array(records.dropFirst()))
        #expect(movedOutOfTail?.cwd == "/Users/example/Repos/delta")
        #expect(bashCdOnly?.cwd == "/Users/example/Repos/alpha")
        #expect(unknownSlug?.cwd == "/Users/example/Repos/alpha")
    }

    @Test func worktreeSessionLivesInItsWorktreeUntilItIsRemoved() throws {
        let head = records(#"{"type":"user","cwd":"/r/acme.worktrees/brave-otter","message":{"content":"hi"}}"#)
        let started = records("""
        {"type":"worktree-state","worktreeSession":{"originalCwd":"/r/acme","preEnterOriginalCwd":"/r/acme","worktreePath":"/r/acme.worktrees/brave-otter","worktreeName":"brave-otter","sessionId":"a","hookBased":true},"sessionId":"a"}
        {"type":"assistant","cwd":"/r/acme.worktrees/brave-otter/docs"}
        """)
        let removed = started + records("""
        {"type":"worktree-state","worktreeSession":null,"sessionId":"a"}
        {"type":"user","cwd":"/r/acme","message":{"content":"carry on"}}
        {"type":"assistant","cwd":"/r/acme/docs"}
        """)
        let justRemoved = started + records(#"{"type":"worktree-state","worktreeSession":null,"sessionId":"a"}"#)
        let inWorktree = try #require(Transcript.summary(id: "a", folder: "-r-acme-worktrees-brave-otter", modified: .now, head: head, tail: started))
        let resumed = try #require(Transcript.summary(id: "a", folder: "-r-acme-worktrees-brave-otter", modified: .now, head: head, tail: removed))
        let unresumed = try #require(Transcript.summary(id: "a", folder: "-r-acme-worktrees-brave-otter", modified: .now, head: head, tail: justRemoved))
        #expect(inWorktree.cwd == "/r/acme.worktrees/brave-otter")
        #expect(inWorktree.originalCwd == "/r/acme")
        #expect(resumed.cwd == "/r/acme")
        #expect(resumed.originalCwd == "/r/acme")
        #expect(unresumed.cwd == "/r/acme")
        #expect(unresumed.originalCwd == "/r/acme")
    }

    @Test func sessionThatEnteredAWorktreeLivesThereThoughItsTranscriptStaysInTheCheckout() throws {
        let head = records(#"{"type":"user","cwd":"/r/acme","message":{"content":"hi"}}"#)
        let tail = records("""
        {"type":"assistant","cwd":"/r/acme"}
        {"type":"worktree-state","worktreeSession":{"originalCwd":"/r/acme","worktreePath":"/r/acme/.claude/worktrees/fix","worktreeName":"fix","sessionId":"a"},"sessionId":"a"}
        {"type":"assistant","cwd":"/r/acme/.claude/worktrees/fix"}
        """)
        let summary = try #require(Transcript.summary(id: "a", folder: "-r-acme", modified: .now, head: head, tail: tail))
        #expect(summary.cwd == "/r/acme/.claude/worktrees/fix")
        #expect(summary.originalCwd == "/r/acme")
        #expect(summary.checkout == summary.cwd)
    }

    @Test func sessionFollowsItsLatestLinkedWorktree() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "worktree-follow-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = root.appending(path: "acme")
        let feature = root.appending(path: "acme.worktrees/feat-b")
        let gitDirectory = repo.appending(path: ".git/worktrees/feat-b")
        try FileManager.default.createDirectory(at: gitDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: feature, withIntermediateDirectories: true)
        try "../..\n".write(to: gitDirectory.appending(path: "commondir"), atomically: true, encoding: .utf8)
        try "gitdir: \(gitDirectory.path)\n".write(to: feature.appending(path: ".git"), atomically: true, encoding: .utf8)
        let slug = repo.path.map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined()
        let head = records(#"{"type":"user","cwd":"\#(repo.path)","gitBranch":"main","message":{"content":"hi"}}"#)
        let tail = records("""
        {"type":"assistant","cwd":"\(repo.path)","gitBranch":"main"}
        {"type":"assistant","cwd":"\(root.path)/acme.worktrees/fix-a","gitBranch":"fix/a"}
        {"type":"assistant","cwd":"\(repo.path)","gitBranch":"main"}
        {"type":"assistant","cwd":"\(feature.path)","gitBranch":"feat/b"}
        """)
        let summary = try #require(Transcript.summary(id: "a", folder: slug, modified: .now, head: head, tail: tail))
        #expect(summary.cwd == feature.path)
        #expect(summary.branch == "feat/b")
    }

    @Test func aRecordedTitleCutFromADelegatePromptFallsBackToTheTypedPrompt() throws {
        let prompt = try #require(String(data: JSONEncoder().encode(DelegatePolicy.childPrompt("Review the column docs")), encoding: .utf8))
        let head = Transcript.records(in: Data(#"{"type":"user","cwd":"/x","message":{"content":\#(prompt)}}"#.utf8), dropFirst: false, dropLast: false)
        let tail = Transcript.records(in: Data(#"{"type":"summary","summary":"<berth_delegate> You were started by another agent"}"#.utf8), dropFirst: false, dropLast: false)
        let summary = Transcript.summary(id: "a", folder: "-x", modified: .now, head: head, tail: tail)
        #expect(summary?.title == "Review the column docs")
        #expect(summary?.titleIsDerived == true)
    }

    @Test func transcriptWithoutCwdIsSkipped() {
        #expect(summary("no-cwd") == nil)
    }

    @Test func transcriptWithoutConversationIsSkipped() {
        #expect(summary("no-prompt") == nil)
    }

    @Test func tailWindowDropsPartialFirstLine() {
        let line = #"{"type":"ai-title","aiTitle":"Tail title","cwd":"/x"}"#
        let data = Data(("garbage partial line\n" + line + "\n").utf8)
        let records = Transcript.records(in: data, dropFirst: true, dropLast: false)
        #expect(records.count == 1)
        #expect(records.first?.aiTitle == "Tail title")
    }

    @Test func branchIsTheLastRecordedOneAndDetachedHeadIsDropped() {
        let head = Transcript.records(in: Data(#"{"type":"user","cwd":"/x","gitBranch":"main","message":{"content":"hi"}}"#.utf8), dropFirst: false, dropLast: false)
        let tail = Transcript.records(in: Data("""
        {"type":"assistant","gitBranch":"main"}
        {"type":"assistant","gitBranch":"feat/cards"}
        {"type":"ai-title","aiTitle":"Cards"}
        """.utf8), dropFirst: false, dropLast: false)
        let detached = Transcript.records(in: Data(#"{"type":"assistant","gitBranch":"HEAD"}"#.utf8), dropFirst: false, dropLast: false)
        #expect(Transcript.summary(id: "a", folder: "-x", modified: .now, head: head, tail: tail)?.branch == "feat/cards")
        #expect(Transcript.summary(id: "b", folder: "-x", modified: .now, head: head, tail: detached)?.branch == nil)
    }

    @Test func branchesAreOrderedByLastAppearanceWithRememberedOnesBeforeTheHead() {
        let head = Transcript.records(in: Data("""
        {"type":"user","cwd":"/x","gitBranch":"main","message":{"content":"hi"}}
        {"type":"assistant","gitBranch":"feat/start"}
        """.utf8), dropFirst: false, dropLast: false)
        let tail = Transcript.records(in: Data("""
        {"type":"assistant","gitBranch":"feat/cards"}
        {"type":"assistant","gitBranch":"HEAD"}
        {"type":"assistant","gitBranch":"main"}
        """.utf8), dropFirst: false, dropLast: false)
        let summary = Transcript.summary(id: "a", folder: "-x", modified: .now, head: head, tail: tail, earlierBranches: ["feat/middle", "feat/cards"])
        #expect(summary?.branch == "main")
        #expect(summary?.branches == ["main", "feat/cards", "feat/middle", "feat/start"])
    }

    @Test func linkedPullRequestsAreNewestFirstWithRememberedOnesAfterTheTail() {
        let head = Transcript.records(in: Data(#"{"type":"user","cwd":"/x","message":{"content":"hi"}}"#.utf8), dropFirst: false, dropLast: false)
        let tail = Transcript.records(in: Data("""
        {"type":"pr-link","sessionId":"a","prNumber":12,"prUrl":"https://github.com/acme/web/pull/12","prRepository":"acme/web","timestamp":"2026-01-02T10:00:00.000Z"}
        {"type":"assistant","gitBranch":"main"}
        {"type":"pr-link","sessionId":"a","prNumber":7,"prUrl":"https://github.com/acme/api/pull/7","prRepository":"acme/api","timestamp":"2026-01-02T11:00:00.000Z"}
        {"type":"pr-link","sessionId":"a","prNumber":12,"prUrl":"https://github.com/acme/web/pull/12","prRepository":"acme/web","timestamp":"2026-01-02T12:00:00.000Z"}
        {"type":"pr-link","sessionId":"a","prRepository":"acme/web"}
        """.utf8), dropFirst: false, dropLast: false)
        let summary = Transcript.summary(id: "a", folder: "-x", modified: .now, head: head, tail: tail, earlierPullRequests: [PullRequestLink(repository: "acme/api", number: 3), PullRequestLink(repository: "acme/api", number: 7)])
        #expect(summary?.pullRequests == [PullRequestLink(repository: "acme/web", number: 12), PullRequestLink(repository: "acme/api", number: 7), PullRequestLink(repository: "acme/api", number: 3)])
    }

    @Test func resumingWithoutConversationKeepsTheOldActivity() throws {
        let head = Transcript.records(in: Data("""
        {"type":"user","cwd":"/x","timestamp":"2026-10-01T10:00:00.000Z","message":{"content":"fix the parser"}}
        {"type":"assistant","timestamp":"2026-10-01T10:05:00.000Z","message":{"content":[{"type":"text","text":"Done."}]}}
        """.utf8), dropFirst: false, dropLast: false)
        let resumed = Transcript.records(in: Data("""
        {"type":"assistant","timestamp":"2026-10-01T10:05:00.000Z","message":{"content":[{"type":"text","text":"Done."}]}}
        {"type":"ai-title","aiTitle":"Parser fix"}
        {"type":"permission-mode","permissionMode":"auto"}
        {"type":"file-history-snapshot"}
        {"type":"system","timestamp":"2026-10-28T09:00:00.000Z"}
        {"type":"user","timestamp":"2026-10-28T09:00:01.000Z","isMeta":true,"message":{"content":"Caveat: local command"}}
        """.utf8), dropFirst: false, dropLast: false)
        let replied = resumed + Transcript.records(in: Data(#"{"type":"user","timestamp":"2026-10-28T09:01:00.000Z","message":{"content":"and the tests"}}"#.utf8), dropFirst: false, dropLast: false)
        let resumedActivity = try #require(Transcript.summary(id: "a", folder: "-x", modified: .now, head: head, tail: resumed)?.lastActivity)
        let repliedActivity = try #require(Transcript.summary(id: "a", folder: "-x", modified: .now, head: head, tail: replied)?.lastActivity)
        #expect(try resumedActivity == Date("2026-10-01T10:05:00.000Z", strategy: .iso8601))
        #expect(try repliedActivity == Date("2026-10-28T09:01:00.000Z", strategy: .iso8601))
    }

    @Test func backgroundedSessionNamesItsContinuationUntilResumed() {
        let records = Transcript.records(in: Data("""
        {"type":"user","cwd":"/x","timestamp":"2026-10-01T10:00:00.000Z","message":{"content":"fix the parser"}}
        {"type":"system","subtype":"informational","content":"Backgrounding after the current tool finishes…"}
        {"type":"bridge-session","bridgeSessionId":"session_1"}
        {"type":"continued-in","timestamp":"2026-10-01T10:01:00.000Z","continuedInSessionId":"b"}
        """.utf8), dropFirst: false, dropLast: false)
        let resumed = records + Transcript.records(in: Data(#"{"type":"user","timestamp":"2026-10-02T09:00:00.000Z","message":{"content":"and the tests"}}"#.utf8), dropFirst: false, dropLast: false)
        #expect(Transcript.summary(id: "a", folder: "-x", modified: .now, head: records, tail: records)?.continuedIn == "b")
        #expect(Transcript.summary(id: "a", folder: "-x", modified: .now, head: records, tail: resumed)?.continuedIn == nil)
    }

    private func recap(_ lines: String) -> String? {
        let head = records(#"{"type":"user","cwd":"/x","timestamp":"2026-10-29T09:00:00.000Z","message":{"content":"start"}}"#)
        return Transcript.summary(id: "a", folder: "-x", modified: .now, head: head, tail: records(lines))?.recap
    }

    @Test func recapWrittenByClaudeCodeWinsOverEarlierReplies() {
        let line = recap("""
        {"type":"assistant","message":{"model":"m","content":[{"type":"text","text":"Done with the parser."}]}}
        {"type":"system","subtype":"away_summary","content":"Two agents are fixing the browser. Next, merge both. (turn off recaps in /config)"}
        """)
        #expect(line == "Two agents are fixing the browser. Next, merge both.")
    }

    @Test func recapIsTheFirstSentenceOfTheLatestReplyWithoutMarkdown() {
        let line = recap("""
        {"type":"assistant","message":{"model":"m","content":[{"type":"text","text":"Old reply."}]}}
        {"type":"assistant","message":{"model":"m","content":[{"type":"text","text":"## Result\\n\\n**Fixed** the [rounding bug](https://example.com) in `totals.ts`. Tests pass.\\n\\n```swift\\nlet x = 1\\n```"}]}}
        {"type":"assistant","message":{"model":"m","content":[{"type":"tool_use","name":"Bash"}]}}
        {"type":"user","message":{"content":"thanks"}}
        """)
        #expect(line == "Fixed the rounding bug in totals.ts.")
        #expect(recap(#"{"type":"assistant","message":{"model":"m","content":[{"type":"text","text":"**Fixed** the [rounding bug](https://example.com) in `totals.ts`. Tests pass."}]}}"#) == "Fixed the rounding bug in totals.ts.")
    }

    @Test func recapOfAReplyEndingInAQuestionIsThatQuestion() {
        let line = recap(#"{"type":"assistant","message":{"model":"m","content":[{"type":"text","text":"I found two options. Should I keep the old export format?"}]}}"#)
        #expect(line == "Should I keep the old export format?")
    }

    @Test func recapIsEmptyForASessionWithoutAReplyAndIgnoresSubagents() {
        #expect(recap(#"{"type":"user","message":{"content":"hello"}}"#) == nil)
        #expect(recap(#"{"type":"assistant","isSidechain":true,"message":{"model":"m","content":[{"type":"text","text":"Subagent chatter."}]}}"#) == nil)
        #expect(recap(#"{"type":"assistant","message":{"model":"<synthetic>","content":[{"type":"text","text":"No response requested."}]}}"#) == nil)
    }

    private func records(_ lines: String) -> [Record] {
        Transcript.records(in: Data(lines.utf8), dropFirst: false, dropLast: false)
    }

    @Test func orderFollowsTheLastTypedPromptNotStreamingWrites() throws {
        let head = records(#"{"type":"user","cwd":"/x","timestamp":"2026-10-29T09:00:00.000Z","message":{"content":"start"}}"#)
        let alpha = records(#"{"type":"user","timestamp":"2026-10-29T10:00:00.000Z","message":{"content":"fix alpha"}}"#)
        let beta = records(#"{"type":"user","timestamp":"2026-10-29T10:01:00.000Z","message":{"content":"fix beta"}}"#)
        let streaming = records("""
        {"type":"assistant","timestamp":"2026-10-29T10:05:00.000Z","message":{"content":[{"type":"text","text":"Working."}]}}
        {"type":"user","timestamp":"2026-10-29T10:05:01.000Z","message":{"content":[{"type":"tool_result","tool_use_id":"t1","content":"ok"}]}}
        {"type":"user","timestamp":"2026-10-29T10:05:02.000Z","isCompactSummary":true,"message":{"content":"This session is being continued"}}
        {"type":"user","timestamp":"2026-10-29T10:05:03.000Z","origin":{"kind":"task-notification"},"message":{"content":"<task-notification>done</task-notification>"}}
        {"type":"user","timestamp":"2026-10-29T10:05:04.000Z","isSidechain":true,"message":{"content":"subagent prompt"}}
        {"type":"user","timestamp":"2026-10-29T10:05:05.000Z","isMeta":true,"message":{"content":"meta"}}
        """)
        let prompt = records(#"{"type":"user","timestamp":"2026-10-29T10:10:00.000Z","origin":{"kind":"human"},"message":{"content":"and the docs"}}"#)
        let order = { (alphaTail: [Record], betaTail: [Record]) throws -> [String] in
            let sessions = try [("alpha", alphaTail), ("beta", betaTail)].map { id, tail in
                try #require(Transcript.summary(id: id, folder: "-x", modified: .now, head: head, tail: tail))
            }
            return SessionGrouping(mode: .repository, customGroups: [], repositoryRoots: [:]).groups(sessions).flatMap(\.sessions).map(\.id)
        }
        #expect(try order(alpha, beta) == ["beta", "alpha"])
        #expect(try order(alpha + streaming, beta) == ["beta", "alpha"])
        #expect(try order(alpha + streaming, beta + streaming) == ["beta", "alpha"])
        #expect(try order(alpha + streaming + prompt, beta + streaming) == ["alpha", "beta"])
        let alphaPrompt = try #require(Transcript.summary(id: "alpha", folder: "-x", modified: .now, head: head, tail: alpha + streaming)?.lastPrompt)
        #expect(try alphaPrompt == Date("2026-10-29T10:00:00.000Z", strategy: .iso8601))
    }

    @Test func lastPromptFallsBackToEarlierPromptThenFirstRecord() throws {
        let head = records(#"{"type":"system","cwd":"/x","timestamp":"2026-10-29T08:00:00.000Z"}"#)
        let tail = records(#"{"type":"custom-title","customTitle":"Untouched"}"#)
        let earlier = try Date("2026-10-29T09:30:00.000Z", strategy: .iso8601)
        #expect(try Transcript.summary(id: "a", folder: "-x", modified: .now, head: head, tail: tail)?.lastPrompt == Date("2026-10-29T08:00:00.000Z", strategy: .iso8601))
        #expect(Transcript.summary(id: "a", folder: "-x", modified: .now, head: head, tail: tail, earlierPrompt: earlier)?.lastPrompt == earlier)
    }

    @Test func lastPromptBeyondTheTailIsFoundOrKeptFromTheLastRead() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "berth-\(UUID().uuidString)/-x/prompt.jsonl")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent().deletingLastPathComponent()) }
        let output = String(repeating: "x", count: 4000)
        let toolResult = #"{"type":"user","timestamp":"2026-10-29T10:05:00.000Z","message":{"content":[{"type":"tool_result","tool_use_id":"t1","content":"\#(output)"}]}}"#
        let toolLoop = Array(repeating: toolResult, count: 40) + [
            #"{"type":"assistant","timestamp":"2026-10-29T10:06:00.000Z","message":{"content":[{"type":"tool_use"}]}}"#,
            #"{"type":"ai-title","aiTitle":"Long task"}"#,
        ]
        let lines = [
            #"{"type":"user","cwd":"/x","timestamp":"2026-10-29T09:00:00.000Z","message":{"content":"start"}}"#,
            #"{"type":"user","timestamp":"2026-10-29T10:00:00.000Z","message":{"content":"long task"}}"#,
        ] + toolLoop
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
        let prompt = try Date("2026-10-29T10:00:00.000Z", strategy: .iso8601)
        #expect(Transcript.summary(of: url)?.lastPrompt == prompt)

        let size = try #require(try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int)
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((toolLoop.joined(separator: "\n") + "\n").utf8))
        try handle.close()
        let known = try Date("2026-10-29T09:59:00.000Z", strategy: .iso8601)
        #expect(Transcript.summary(of: url, after: (size: size, lastPrompt: known, branches: [], pullRequests: [], issueRefs: [], context: nil))?.lastPrompt == known)
        #expect(Transcript.summary(of: url)?.lastPrompt == prompt)
    }

    @Test func contextIsKeptOnlyWhileTheTailCoversEverythingSinceTheLastRead() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "berth-\(UUID().uuidString)/-x/context.jsonl")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent().deletingLastPathComponent()) }
        let lines = [
            #"{"type":"user","cwd":"/x","timestamp":"2026-10-29T09:00:00.000Z","message":{"content":"start"}}"#,
            #"{"type":"assistant","timestamp":"2026-10-29T09:01:00.000Z","message":{"model":"claude-test-1","content":[{"type":"text","text":"Hi"}],"usage":{"input_tokens":5,"cache_read_input_tokens":900,"cache_creation_input_tokens":100}}}"#,
            #"{"type":"ai-title","aiTitle":"Compacting"}"#,
        ]
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
        let context = try #require(Transcript.summary(of: url)?.context)
        #expect(context.tokens == 1005)

        let size = try #require(try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int)
        let append = { (lines: [String]) in
            let handle = try FileHandle(forWritingTo: url)
            try handle.seekToEnd()
            try handle.write(contentsOf: Data((lines.joined(separator: "\n") + "\n").utf8))
            try handle.close()
        }
        let known = (size: size, lastPrompt: Date.distantPast, branches: [String](), pullRequests: [PullRequestLink](), issueRefs: [IssueRef](), context: Optional(context))
        try append([#"{"type":"user","timestamp":"2026-10-29T09:02:00.000Z","message":{"content":"next"}}"#, #"{"type":"ai-title","aiTitle":"Compacting"}"#])
        #expect(Transcript.summary(of: url, after: known)?.context == context)

        let reread = String(repeating: "x", count: 4000)
        try append([#"{"type":"system","subtype":"compact_boundary","timestamp":"2026-10-29T09:03:00.000Z"}"#, #"{"type":"user","timestamp":"2026-10-29T09:03:01.000Z","isCompactSummary":true,"message":{"content":"Summary"}}"#]
            + Array(repeating: #"{"type":"attachment","attachment":{"type":"file","content":"\#(reread)"}}"#, count: 40)
            + [#"{"type":"user","timestamp":"2026-10-29T09:04:00.000Z","message":{"content":"carry on"}}"#, #"{"type":"ai-title","aiTitle":"Compacting"}"#])
        #expect(Transcript.summary(of: url, after: known)?.context == nil)
    }

    @Test func idleCompactionKeepsTheLastOutputAtTheTurnsEnd() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "berth-\(UUID().uuidString)/-x/output.jsonl")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent().deletingLastPathComponent()) }
        let write = { (lines: [String]) in
            try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: Date("2026-10-29T12:00:00.000Z", strategy: .iso8601)], ofItemAtPath: url.path)
        }
        let turn = [
            #"{"type":"user","cwd":"/x","timestamp":"2026-10-29T09:00:00.000Z","message":{"content":"tidy the export"}}"#,
            #"{"type":"assistant","timestamp":"2026-10-29T09:01:00.000Z","message":{"model":"m","content":[{"type":"text","text":"Tidied."}]}}"#,
        ]
        let compaction = [
            #"{"type":"system","subtype":"compact_boundary","timestamp":"2026-10-29T11:00:00.000Z"}"#,
            #"{"type":"user","timestamp":"2026-10-29T11:00:01.000Z","isCompactSummary":true,"message":{"content":"This session is being continued"}}"#,
            #"{"type":"ai-title","aiTitle":"Tidy the export"}"#,
            #"{"type":"file-history-snapshot","messageId":"m1","snapshot":{}}"#,
        ]
        try write(turn + compaction)
        #expect(try Transcript.summary(of: url)?.lastOutput == Date("2026-10-29T09:01:00.000Z", strategy: .iso8601))

        try write(turn + compaction + [#"{"type":"assistant","timestamp":"2026-10-29T11:30:00.000Z","message":{"model":"m","content":[{"type":"text","text":"Renamed the column too."}]}}"#])
        #expect(try Transcript.summary(of: url)?.lastOutput == Date("2026-10-29T11:30:00.000Z", strategy: .iso8601))
    }

    @Test func queuedHumanPromptCountsAsTheLastPrompt() throws {
        let head = records(#"{"type":"user","cwd":"/x","timestamp":"2026-10-29T09:00:00.000Z","message":{"content":"start"}}"#)
        let tail = records("""
        {"type":"assistant","timestamp":"2026-10-29T10:00:00.000Z","message":{"content":[{"type":"tool_use"}]}}
        {"type":"attachment","timestamp":"2026-10-29T10:01:00.000Z","attachment":{"type":"queued_command","prompt":[{"type":"text","text":"[Image #1] and this"},{"type":"image","source":{"data":"AAAA"}}],"commandMode":"prompt","origin":{"kind":"human"}}}
        {"type":"attachment","timestamp":"2026-10-29T10:02:00.000Z","attachment":{"type":"queued_command","prompt":"<task-notification>done</task-notification>","commandMode":"task-notification","origin":{"kind":"task-notification"}}}
        {"type":"attachment","timestamp":"2026-10-29T10:03:00.000Z","attachment":{"type":"queued_command","prompt":"report","commandMode":"prompt","origin":{"kind":"peer"}}}
        {"type":"attachment","timestamp":"2026-10-29T10:04:00.000Z","isSidechain":true,"attachment":{"type":"queued_command","prompt":"subagent","commandMode":"prompt","origin":{"kind":"human"},"humanTurn":true}}
        {"type":"attachment","timestamp":"2026-10-29T10:05:00.000Z","attachment":{"type":"hook_success","content":"ok"}}
        """)
        let summary = try #require(Transcript.summary(id: "a", folder: "-x", modified: .now, head: head, tail: tail))
        #expect(try summary.lastPrompt == Date("2026-10-29T10:01:00.000Z", strategy: .iso8601))
        #expect(try summary.lastActivity == Date("2026-10-29T10:01:00.000Z", strategy: .iso8601))
        #expect(summary.lastTypedPrompt == nil)
    }

    @Test func promptImagesKeepClaudeCodesNumbers() {
        let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="
        let image = #"{"type":"image","source":{"data":"\#(png)"}}"#
        let line = #"{"type":"user","uuid":"u1","timestamp":"2026-10-29T10:00:00.000Z","message":{"content":[{"type":"text","text":"[Image #12] and [Image #13] compare"},\#(image),\#(image)]}}"#
        let plain = #"{"type":"user","uuid":"u2","timestamp":"2026-10-29T10:01:00.000Z","message":{"content":[{"type":"text","text":"look"},\#(image)]}}"#
        let entries = TranscriptTail.entries(in: Data((line + "\n" + plain + "\n").utf8), dropFirst: false, queue: []).entries
        #expect(entries.map(\.imageNumbers) == [[12, 13], [1]])
        #expect(entries.map(\.text) == ["[Image #12] and [Image #13] compare", "look"])
        #expect(PendingPrompts.recordedCount(text: "and compare", attachmentCount: 2, entries: entries) == 1)
    }

    private func transcript(withPrompt prompt: String, followedByToolResults count: Int) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "berth-\(UUID().uuidString)/-x/far.jsonl")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let toolResult = #"{"type":"user","timestamp":"2026-10-29T10:05:00.000Z","message":{"content":[{"type":"tool_result","tool_use_id":"t1","content":"\#(String(repeating: "x", count: 4000))"}]}}"#
        let lines = [#"{"type":"user","cwd":"/x","timestamp":"2026-10-29T09:00:00.000Z","message":{"content":"start"}}"#]
            + Array(repeating: toolResult, count: 20) + [prompt] + Array(repeating: toolResult, count: count) + [
                #"{"type":"assistant","timestamp":"2026-10-29T10:06:00.000Z","message":{"content":[{"type":"tool_use"}]}}"#,
                #"{"type":"ai-title","aiTitle":"Long task"}"#,
            ]
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
        return url
    }

    @Test func queuedPromptBeyondTheTailIsFound() throws {
        let url = try transcript(withPrompt: #"{"type":"attachment","timestamp":"2026-10-29T10:00:00.000Z","attachment":{"type":"queued_command","prompt":"and the docs","commandMode":"prompt","origin":{"kind":"human"},"humanTurn":true}}"#, followedByToolResults: 40)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent().deletingLastPathComponent()) }
        #expect(try Transcript.summary(of: url)?.lastPrompt == Date("2026-10-29T10:00:00.000Z", strategy: .iso8601))
    }

    @Test func promptMoreThanAMegabyteBeforeTheEndIsFoundOnTheFirstRead() throws {
        let url = try transcript(withPrompt: #"{"type":"user","timestamp":"2026-10-29T10:00:00.000Z","message":{"content":"long task"}}"#, followedByToolResults: 300)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent().deletingLastPathComponent()) }
        #expect(try Transcript.summary(of: url)?.lastPrompt == Date("2026-10-29T10:00:00.000Z", strategy: .iso8601))
    }

    private func transcriptBehindHugeLines(junkBytes: Int) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "berth-\(UUID().uuidString)/-Users-example-Repos-delta/huge.jsonl")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let image = String(repeating: "A", count: 40_000)
        let lines = [
            #"{"type":"user","cwd":"/Users/example/Repos/delta","timestamp":"2026-10-29T09:00:00.000Z","message":{"content":[{"type":"text","text":"first"},{"type":"image","source":{"data":"\#(image)"}}]}}"#,
            #"{"type":"assistant","cwd":"/Users/example/Repos/delta","gitBranch":"feat/cards","timestamp":"2026-10-29T09:01:00.000Z","message":{"content":[{"type":"text","text":"ok"}]}}"#,
            #"{"type":"ai-title","aiTitle":"Fix the card parser"}"#,
            #"{"type":"user","cwd":"/Users/example/Repos/delta","gitBranch":"feat/cards","timestamp":"2026-10-29T10:00:00.000Z","message":{"content":"second"}}"#,
            #"{"type":"assistant","cwd":"/Users/example/Repos/delta","gitBranch":"feat/cards","timestamp":"2026-10-29T10:01:00.000Z","message":{"content":[{"type":"text","text":"done"}]}}"#,
            #"{"type":"api-request-blob","message":{"content":"\#(String(repeating: "x", count: junkBytes))"}}"#,
        ]
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
        return url
    }

    @Test func recordsBehindALineLongerThanTheTailAreStillRead() throws {
        let url = try transcriptBehindHugeLines(junkBytes: 200_000)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent().deletingLastPathComponent()) }
        let summary = try #require(Transcript.summary(of: url))
        #expect(summary.title == "Fix the card parser")
        #expect(summary.cwd == "/Users/example/Repos/delta")
        #expect(summary.branch == "feat/cards")
        #expect(try summary.lastPrompt == Date("2026-10-29T10:00:00.000Z", strategy: .iso8601))
        #expect(try summary.lastActivity == Date("2026-10-29T10:01:00.000Z", strategy: .iso8601))
    }

    @Test func indexKeepsTheLastSummaryWhenTheTailIsOutOfReach() throws {
        let url = try transcriptBehindHugeLines(junkBytes: 100)
        let root = url.deletingLastPathComponent().deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: root) }
        var index = TranscriptIndex(root: root)
        #expect(index.refresh().map(\.title) == ["Fix the card parser"])
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((#"{"type":"api-request-blob","message":{"content":"\#(String(repeating: "x", count: Transcript.maxTailBytes))"}}"# + "\n").utf8))
        try handle.close()
        #expect(Transcript.summary(of: url) == nil)
        #expect(index.refresh().map(\.title) == ["Fix the card parser"])
    }

    @Test func archiveHidesUntilNewActivityAndPrunesMissingTranscripts() {
        let now = Date()
        let sessions = [
            SessionSummary(id: "quiet", cwd: "/a", title: "quiet", lastActivity: now.addingTimeInterval(-100)),
            SessionSummary(id: "older", cwd: "/a", title: "older", lastActivity: now.addingTimeInterval(-200)),
            SessionSummary(id: "replied", cwd: "/a", title: "replied", lastActivity: now),
            SessionSummary(id: "open", cwd: "/a", title: "open", lastActivity: now),
        ]
        let split = SessionArchive.split(sessions, archivedAt: [
            "quiet": now.addingTimeInterval(-50),
            "older": now.addingTimeInterval(-50),
            "replied": now.addingTimeInterval(-10),
            "deleted": now,
        ])
        #expect(split.active.map(\.id) == ["replied", "open"])
        #expect(split.archived.map(\.id) == ["quiet", "older"])
        #expect(Set(split.kept.keys) == ["quiet", "older"])
    }

    @Test func pinsKeepPinOrderAndPruneMissingSessions() {
        let now = Date()
        let sessions = [
            SessionSummary(id: "newest", cwd: "/a", title: "newest", lastActivity: now),
            SessionSummary(id: "middle", cwd: "/b", title: "middle", lastActivity: now.addingTimeInterval(-100)),
            SessionSummary(id: "oldest", cwd: "/a", title: "oldest", lastActivity: now.addingTimeInterval(-200)),
        ]
        let split = SessionPins.split(sessions, pinned: ["oldest", "deleted", "newest"])
        #expect(split.pinned.map(\.id) == ["oldest", "newest"])
        #expect(split.rest.map(\.id) == ["middle"])
        #expect(split.kept == ["oldest", "newest"])
    }

    @Test func droppingAPinOnARowTakesThatRowsPlace() {
        let pinned = ["a", "b", "c", "d"]
        #expect(SessionPins.moving(pinned, "a", onto: 3) == ["b", "c", "d", "a"])
        #expect(SessionPins.moving(pinned, "a", onto: 2) == ["b", "c", "a", "d"])
        #expect(SessionPins.moving(pinned, "d", onto: 1) == ["a", "d", "b", "c"])
        #expect(SessionPins.moving(pinned, "b", onto: 1) == pinned)
        #expect(SessionPins.moving(pinned, "gone", onto: 0) == pinned)
    }
}

struct LiveSessionTests {
    private let directory = Bundle.module.url(forResource: "Fixtures", withExtension: nil)!.appending(path: "sessions")

    @Test func joinsAliveSessionsNewestFirst() {
        let live = LiveSession.load(from: directory) { $0 != 103 }
        let bySession = Dictionary(uniqueKeysWithValues: live.map { ($0.sessionId, $0) })
        #expect(bySession.count == 3)
        #expect(bySession["aaaa"]?.pid == 101)
        #expect(bySession["aaaa"]?.startedAt == 1500)
        #expect(bySession["aaaa"]?.activity == .working)
        #expect(bySession["aaaa"]?.observesWaiting == nil)
        #expect(bySession["aaaa"]?.reportsWaiting == true)
        #expect(bySession["bbbb"]?.activity == .needsInput("permission"))
        #expect(bySession["cccc"] == nil)
    }

    @Test func onlyBackgroundSessionsAreAttachable() {
        let live = LiveSession.load(from: directory) { _ in true }
        let attachable = Dictionary(uniqueKeysWithValues: live.map { ($0.sessionId, $0.attachID) })
        #expect(attachable["dddd1234-0000-4000-8000-000000000000"] == "dddd1234")
        #expect(attachable["aaaa"] == .some(nil))
        #expect(attachable["bbbb"] == .some(nil))
    }

    @Test func shellStatusRunsAShellCommand() {
        let live = LiveSession.load(from: directory) { $0 == 103 }
        #expect(live.first?.activity == .shell)
    }

    @Test func unknownStatusIsIdle() {
        let live = LiveSession(pid: 1, sessionId: "a", cwd: "/", kind: nil, jobId: nil, status: "paused", waitingFor: nil, statusUpdatedAt: nil, startedAt: nil)
        #expect(live.activity == .idle)
    }
}

struct GroupingTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let calendar = { var calendar = Calendar(identifier: .gregorian); calendar.timeZone = .gmt; return calendar }()

    private func session(_ id: String, _ cwd: String, ago: TimeInterval = 0) -> SessionSummary {
        SessionSummary(id: id, cwd: cwd, title: id, lastActivity: now.addingTimeInterval(-ago))
    }

    @Test func folderRulesMatchExactlyOrWithSubfolders() {
        let exact = FolderRule(path: "/r/acme", includesSubfolders: false)
        let nested = FolderRule(path: "/r/acme/", includesSubfolders: true)
        #expect(exact.matches("/r/acme"))
        #expect(!exact.matches("/r/acme/web"))
        #expect(nested.matches("/r/acme"))
        #expect(nested.matches("/r/acme/web"))
        #expect(!nested.matches("/r/acme-web"))
        #expect(FolderRule(path: "/", includesSubfolders: true).matches("/anything"))
    }

    @Test func repositoryModeGroupsByFolderMostRecentFirst() {
        let groups = SessionGrouping(mode: .repository, customGroups: [], repositoryRoots: [:]).groups([
            session("1", "/a", ago: 100), session("2", "/b", ago: 50), session("3", "/a"),
        ])
        #expect(groups.map(\.id) == ["/a", "/b"])
        #expect(groups.first?.sessions.map(\.id) == ["3", "1"])
        #expect(groups.first?.title == "a")
    }

    @Test func firstMatchingCustomGroupWinsAndPinsOnTop() {
        let acme = CustomGroup(name: "Acme", rules: [FolderRule(path: "/r/acme", includesSubfolders: true)])
        let web = CustomGroup(name: "Web", rules: [FolderRule(path: "/r/acme/web", includesSubfolders: false)])
        let empty = CustomGroup(name: "Empty", rules: [FolderRule(path: "/nowhere", includesSubfolders: false)])
        let groups = SessionGrouping(mode: .repository, customGroups: [acme, web, empty], repositoryRoots: [:]).groups([
            session("web", "/r/acme/web"), session("api", "/r/acme/api", ago: 10), session("other", "/r/other"),
        ])
        #expect(groups.map(\.title) == ["Acme", "Web", "Empty", "other"])
        #expect(groups[0].sessions.map(\.id) == ["web", "api"])
        #expect(groups[1].sessions.isEmpty)
        #expect(groups[0].folder == nil)
    }

    @Test func customGroupsKeepTheirSlotAmongAutomaticGroups() {
        let pinned = CustomGroup(name: "Pinned", rules: [FolderRule(path: "/r/pinned", includesSubfolders: false)])
        let middle = CustomGroup(name: "Middle", rules: [FolderRule(path: "/r/middle", includesSubfolders: false)], slot: 2)
        let after = CustomGroup(name: "After", rules: [FolderRule(path: "/r/after", includesSubfolders: false)])
        let last = CustomGroup(name: "Last", rules: [FolderRule(path: "/r/last", includesSubfolders: false)], slot: 50)
        let grouping = SessionGrouping(mode: .repository, customGroups: [pinned, middle, after, last], repositoryRoots: [:])
        let few = grouping.groups([session("1", "/r/acme-web"), session("2", "/r/acme-api", ago: 5)])
        #expect(few.map(\.title) == ["Pinned", "acme-web", "Middle", "After", "acme-api", "Last"])
        let many = grouping.groups([session("1", "/r/acme-web"), session("2", "/r/acme-api", ago: 5), session("3", "/r/nova", ago: 9)])
        #expect(many.map(\.title) == ["Pinned", "acme-web", "Middle", "After", "acme-api", "nova", "Last"])
        let none = grouping.groups([])
        #expect(none.map(\.title) == ["Pinned", "Middle", "After", "Last"])
    }

    @Test func customGroupsSharingASlotStayInDefinitionOrder() {
        let first = CustomGroup(name: "First", rules: [], slot: 1)
        let second = CustomGroup(name: "Second", rules: [], slot: 1)
        let groups = SessionGrouping(mode: .repository, customGroups: [first, second], repositoryRoots: [:]).groups([
            session("1", "/r/acme-web"), session("2", "/r/acme-api", ago: 5),
        ])
        #expect(groups.map(\.title) == ["acme-web", "First", "Second", "acme-api"])
    }

    @Test func flatModeShowsCustomGroupsThenEverythingElseByDay() {
        let day: TimeInterval = 86_400
        let billing = CustomGroup(name: "Billing", rules: [FolderRule(path: "/r/billing", includesSubfolders: true)], slot: 5)
        let empty = CustomGroup(name: "Empty", rules: [FolderRule(path: "/nowhere", includesSubfolders: false)])
        let sessions = [
            session("old", "/a", ago: 30 * day), session("api", "/b", ago: 3 * day), session("new", "/c"), session("web", "/d", ago: 60), session("yesterday", "/e", ago: 0.5 * day),
            session("repo-old", "/r/nova", ago: 40 * day), session("repo-new", "/r/web-filters", ago: 2 * day),
            session("billing-new", "/r/billing/api", ago: 120), session("billing-old", "/r/billing", ago: 9 * day),
        ]
        let roots = ["/r/web-filters": "/r/web", "/r/nova": "/r/nova", "/r/billing/api": "/r/billing", "/r/billing": "/r/billing"]
        let groups = SessionGrouping(mode: .flat, customGroups: [billing, empty], repositoryRoots: roots, now: now, calendar: calendar).groups(sessions)
        #expect(groups.map(\.title) == ["Billing", "Empty", "Today", "This Week", "Older"])
        #expect(groups[0].sessions.map(\.id) == ["billing-new", "billing-old"])
        #expect(groups[2].sessions.map(\.id) == ["new", "web"])
        #expect(groups[3].sessions.map(\.id) == ["yesterday", "repo-new", "api"])
        #expect(groups[4].sessions.map(\.id) == ["old", "repo-old"])
    }

    @Test func movingAGroupStoresEveryCustomSlotInDisplayOrder() {
        let acme = CustomGroup(name: "Acme", rules: [])
        let nova = CustomGroup(name: "Nova", rules: [])
        let grouping = SessionGrouping(mode: .repository, customGroups: [acme, nova], repositoryRoots: [:])
        let groups = grouping.groups([session("1", "/r/acme-web"), session("2", "/r/acme-api", ago: 5)])
        #expect(groups.map(\.title) == ["Acme", "Nova", "acme-web", "acme-api"])

        let down = SessionGrouping.moving(groups, from: 0, to: 4)
        #expect(down.map(\.name) == ["Nova", "Acme"])
        #expect(down.map(\.slot) == [0, 3])

        let up = SessionGrouping.moving(groups, from: 1, to: 0)
        #expect(up.map(\.name) == ["Nova", "Acme"])
        #expect(up.map(\.slot) == [0, 1])

        let between = SessionGrouping.moving(groups, from: 0, to: 3)
        let regrouped = SessionGrouping(mode: .repository, customGroups: between, repositoryRoots: [:])
            .groups([session("1", "/r/acme-web"), session("2", "/r/acme-api", ago: 5)])
        #expect(regrouped.map(\.title) == ["Nova", "acme-web", "Acme", "acme-api"])
    }

    @Test func customGroupsSavedWithoutASlotStillDecode() throws {
        let json = #"[{"id":"6B1A4E0C-3F1D-4C55-9D7E-0A8B9C1D2E3F","name":"Acme","rules":[{"path":"/r/acme","includesSubfolders":true}]}]"#
        let groups = try JSONDecoder().decode([CustomGroup].self, from: Data(json.utf8))
        #expect(groups.map(\.name) == ["Acme"])
        #expect(groups.first?.slot == nil)
    }

    @Test func repositoryModeMergesWorktreesUnderTheirRoot() {
        let groups = SessionGrouping(mode: .repository, customGroups: [], repositoryRoots: ["/r/web-filters": "/r/web", "/r/web": "/r/web"]).groups([
            session("1", "/r/web-filters"), session("2", "/r/web", ago: 5), session("3", "/r/nova", ago: 9),
        ])
        #expect(groups.map(\.id) == ["/r/web", "/r/nova"])
        #expect(groups[0].sessions.map(\.id) == ["1", "2"])
    }

    @Test func activeHoldsLiveSessionsByLastPromptNotStatus() {
        let live = ["idle-new": "idle", "idle-old": "idle", "busy": "busy", "wait": "waiting", "shell": "shell"].map { id, status in
            LiveSession(pid: 1, sessionId: id, cwd: "/a", kind: nil, jobId: nil, status: status, waitingFor: nil, statusUpdatedAt: nil, startedAt: nil)
        }
        let sessions = [
            session("dead", "/a"), session("idle-old", "/a", ago: 50), session("shell", "/a", ago: 40), session("busy", "/a", ago: 30),
            session("idle-new", "/a", ago: 5), session("wait", "/a", ago: 90),
        ]
        let byID = Dictionary(live.map { ($0.sessionId, $0) }) { first, _ in first }
        let recent = SessionGrouping(mode: .flat, customGroups: [], repositoryRoots: [:])
        #expect(recent.active(sessions, live: byID).map(\.id) == ["idle-new", "busy", "shell", "idle-old", "wait"])
        #expect(SessionGroup(kind: .active, sessions: []).id == "active")
        #expect(SessionGroup(kind: .active, sessions: []).title == "Active")
    }

    @Test func activeIgnoresFresherActivityAndBreaksTiesById() {
        let older = SessionSummary(id: "older", cwd: "/a", title: "older", lastActivity: now, lastPrompt: now.addingTimeInterval(-43 * 60))
        let newer = SessionSummary(id: "newer", cwd: "/a", title: "newer", lastActivity: now.addingTimeInterval(-3600), lastPrompt: now.addingTimeInterval(-60))
        let tieB = SessionSummary(id: "b", cwd: "/a", title: "b", lastActivity: now, lastPrompt: now.addingTimeInterval(-3600))
        let tieA = SessionSummary(id: "a", cwd: "/a", title: "a", lastActivity: now, lastPrompt: now.addingTimeInterval(-3600))
        let live = Dictionary(uniqueKeysWithValues: ["older", "newer", "a", "b"].map { id in
            (id, LiveSession(pid: 1, sessionId: id, cwd: "/a", status: id == "older" ? "waiting" : "busy", statusUpdatedAt: now.timeIntervalSince1970))
        })
        let grouping = SessionGrouping(mode: .flat, customGroups: [], repositoryRoots: [:])
        #expect(grouping.active([older, tieB, newer, tieA], live: live).map(\.id) == ["newer", "older", "a", "b"])
    }

    @Test func recentBucketsFollowCalendarDays() {
        let midnight = calendar.startOfDay(for: now)
        #expect(RecentBucket(date: midnight, now: now, calendar: calendar) == .today)
        #expect(RecentBucket(date: midnight.addingTimeInterval(-1), now: now, calendar: calendar) == .yesterday)
        #expect(RecentBucket(date: midnight.addingTimeInterval(-6 * 86_400), now: now, calendar: calendar) == .thisWeek)
        #expect(RecentBucket(date: midnight.addingTimeInterval(-6 * 86_400 - 1), now: now, calendar: calendar) == .older)
    }
}

struct RepositoryRootTests {
    @Test func resolvesWorktreesSubfoldersAndPlainFolders() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "berth-repo-\(UUID().uuidString)").resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = root.appending(path: "web")
        let worktree = root.appending(path: "web-filters")
        let gitDirectory = repo.appending(path: ".git/worktrees/web-filters")
        try FileManager.default.createDirectory(at: gitDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: repo.appending(path: "packages/core"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: worktree.appending(path: "src"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appending(path: "loose"), withIntermediateDirectories: true)
        try "gitdir: \(gitDirectory.path)\n".write(to: worktree.appending(path: ".git"), atomically: true, encoding: .utf8)
        try "../..\n".write(to: gitDirectory.appending(path: "commondir"), atomically: true, encoding: .utf8)
        #expect(RepositoryRoot.resolve(repo.path) == repo.path)
        #expect(RepositoryRoot.resolve(repo.appending(path: "packages/core").path) == repo.path)
        #expect(RepositoryRoot.resolve(worktree.appending(path: "src").path) == repo.path)
        #expect(RepositoryRoot.resolve(root.appending(path: "loose").path) == root.appending(path: "loose").path)
        #expect(RepositoryRoot.resolve("/nonexistent/berth/folder") == "/nonexistent/berth/folder")
    }

    @Test func parsesGitHubRemotesOnly() {
        #expect(RepositoryRoot.gitHubRepository(remoteURL: "https://github.com/example/alpha.git") == "example/alpha")
        #expect(RepositoryRoot.gitHubRepository(remoteURL: "https://token@github.com/example/alpha") == "example/alpha")
        #expect(RepositoryRoot.gitHubRepository(remoteURL: "git@github.com:example/alpha.git") == "example/alpha")
        #expect(RepositoryRoot.gitHubRepository(remoteURL: "ssh://git@github.com/example/my.repo") == "example/my.repo")
        #expect(RepositoryRoot.gitHubRepository(remoteURL: "https://gitlab.com/example/alpha.git") == nil)
        #expect(RepositoryRoot.gitHubRepository(remoteURL: "https://github.com/example/alpha/pulls") == nil)
    }

    @Test func scansOneLevelForSiblingClonesWithGitHubOrigins() async throws {
        let parent = FileManager.default.temporaryDirectory.appending(path: "berth-clones-\(UUID().uuidString)").resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: parent) }
        try FileManager.default.createDirectory(at: parent.appending(path: "nested"), withIntermediateDirectories: true)

        let repositories = [
            ("billing", "https://github.com/acme/billing.git"),
            ("checkout", "git@github.com:Acme/Web.git"),
            ("nested/api", "https://github.com/acme/api"),
            ("unrelated", "https://gitlab.com/acme/web"),
        ]
        for (path, remote) in repositories {
            let checkout = parent.appending(path: path).path
            _ = try await ReviewGit.git(["init", "--quiet", checkout], in: parent.path)
            _ = try await ReviewGit.git(["remote", "add", "origin", remote], in: checkout)
        }

        let billing = parent.appending(path: "billing")
        let worktree = parent.appending(path: "billing-worktree")
        try FileManager.default.createDirectory(at: worktree, withIntermediateDirectories: true)
        try "gitdir: ../billing/.git\n".write(to: worktree.appending(path: ".git"), atomically: true, encoding: .utf8)

        let clones = await RepositoryRoot.gitHubSiblingClones(of: [billing.path, parent.appending(path: "checkout").path])
        #expect(clones == [parent.path: [billing.path: "acme/billing", parent.appending(path: "checkout").path: "acme/web"]])
    }

    @Test func resolvesTheOriginOfARealRepository() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "berth-origin-\(UUID().uuidString)").resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appending(path: "plain"), withIntermediateDirectories: true)
        _ = try await ReviewGit.git(["init", "--quiet", root.appending(path: "repo").path], in: root.path)
        _ = try await ReviewGit.git(["remote", "add", "origin", "git@github.com:example/alpha.git"], in: root.appending(path: "repo").path)
        let repositories = await RepositoryRoot.gitHubRepositories(of: [root.appending(path: "repo").path, root.appending(path: "plain").path])
        #expect(repositories[root.appending(path: "repo").path] == .some("example/alpha"))
        #expect(repositories[root.appending(path: "plain").path] == .some(nil))
    }
}

struct FuzzyMatchTests {
    @Test func namePrefixBeatsContainsBeatsSubsequenceBeatsPath() throws {
        let prefix = try #require(FuzzyMatch.score("no", name: "nova", path: "/r/nova"))
        let contains = try #require(FuzzyMatch.score("va", name: "nova", path: "/r/nova"))
        let subsequence = try #require(FuzzyMatch.score("na", name: "nova", path: "/r/nova"))
        let path = try #require(FuzzyMatch.score("exam", name: "nova", path: "/Users/example/nova"))
        #expect(prefix > contains && contains > subsequence && subsequence > path)
        #expect(FuzzyMatch.score("xyz", name: "nova", path: "/r/nova") == nil)
        #expect(FuzzyMatch.score("NO", name: "nova", path: "/r/nova") == prefix)
    }

    @Test func pathQueriesMatchByPrefix() {
        #expect(FuzzyMatch.score("/r/no", name: "nova", path: "/r/nova") != nil)
        #expect(FuzzyMatch.score("/r/no", name: "nova", path: "/x/nova") == nil)
    }
}

struct ClaudeLaunchTests {
    @Test(arguments: ["it's \"quoted\"", "$(touch /tmp/berth-pwned) `id` $HOME", "back\\slash\nnew line", "-p print mode", "'; exit 0; '"]) func sessionIDReachesClaudeVerbatim(id: String) async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "berth-launch-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fake = directory.appending(path: "claude")
        try "#!/bin/sh\nfor arg in \"$@\"; do printf '%s\\0' \"$arg\"; done > \"$0.args\"\n".write(to: fake, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", ClaudeLaunch.command(.new).replacing("/bin/zsh -ilc", with: "/bin/zsh -fc")]
        process.environment = ["PATH": directory.path + ":/usr/bin:/bin", ClaudeLaunch.sessionVariable: id]
        let (exits, exited) = AsyncStream<Void>.makeStream()
        process.terminationHandler = { _ in exited.finish() }
        try process.run()
        for await _ in exits {}
        let args = try String(contentsOf: directory.appending(path: "claude.args"), encoding: .utf8).split(separator: "\0", omittingEmptySubsequences: false).dropLast()
        #expect(args == ["--session-id", id[...]])
        #expect(!FileManager.default.fileExists(atPath: "/tmp/berth-pwned"))
    }

    @Test func attachTakesTheJobID() {
        #expect(ClaudeLaunch.command(.attach) == #"/bin/zsh -ilc 'claude attach "$BERTH_SESSION_ID" || exec /bin/zsh -il'"#)
    }

    @Test func resumeTakesTheSessionID() {
        #expect(ClaudeLaunch.command(.resume) == #"/bin/zsh -ilc 'claude --resume "$BERTH_SESSION_ID" ${BERTH_PROMPT:+"$BERTH_PROMPT"} || exec /bin/zsh -il'"#)
    }

    @Test func worktreeStartLetsClaudeNameTheWorktree() {
        #expect(ClaudeLaunch.command(.newInWorktree) == #"/bin/zsh -ilc 'claude --session-id "$BERTH_SESSION_ID" -w || exec /bin/zsh -il'"#)
    }
}

struct NeedsYouTests {
    private func live(_ id: String, _ status: String) -> LiveSession {
        LiveSession(pid: 1, sessionId: id, cwd: "/Users/example/Repos/alpha", kind: nil, jobId: nil, status: status, waitingFor: nil, statusUpdatedAt: nil, startedAt: nil)
    }

    @Test func firstScanSeedsWithoutAlerting() {
        let result = NeedsYou.update(previous: nil, live: [live("a", "waiting"), live("b", "busy")], inBerth: ["a", "b"])
        #expect(result.waiting == ["a"])
        #expect(result.needsYou == ["a"])
        #expect(result.entered.isEmpty)
    }

    @Test func alertsOnceOnEnteringAndReArmsAfterLeaving() {
        var waiting: Set<String> = []
        var alerts: [[String]] = []
        for status in ["busy", "waiting", "waiting", "shell", "waiting", "shell", "idle", "waiting"] {
            let result = NeedsYou.update(previous: waiting, live: [live("a", status), live("b", "busy")], inBerth: ["a", "b"])
            waiting = result.waiting
            alerts.append(result.entered.map(\.sessionId))
        }
        #expect(alerts == [[], ["a"], [], [], ["a"], [], [], ["a"]])
    }

    @Test func endedSessionLeavesWaiting() {
        let result = NeedsYou.update(previous: ["a", "b"], live: [live("b", "waiting")], inBerth: ["a", "b"])
        #expect(result.waiting == ["b"])
        #expect(result.entered.isEmpty)
        #expect(NeedsYou.update(previous: result.waiting, live: [live("a", "waiting"), live("b", "waiting")], inBerth: ["a", "b"]).entered.map(\.sessionId) == ["a"])
    }

    @Test func elsewhereSessionNeitherAlertsNorCounts() {
        let result = NeedsYou.update(previous: [], live: [live("a", "waiting"), live("b", "busy")], inBerth: ["b"])
        #expect(result.waiting == ["a"])
        #expect(result.needsYou.isEmpty)
        #expect(result.entered.isEmpty)
    }

    @Test func sessionMovedIntoBerthAlertsOnlyOnNewWaiting() {
        var waiting: Set<String> = []
        var steps: [([String], Int)] = []
        for (status, inBerth) in [("waiting", Set<String>()), ("waiting", ["a"]), ("busy", ["a"]), ("waiting", ["a"])] {
            let result = NeedsYou.update(previous: waiting, live: [live("a", status)], inBerth: inBerth)
            waiting = result.waiting
            steps.append((result.entered.map(\.sessionId), result.needsYou.count))
        }
        #expect(steps.map(\.0) == [[], [], [], ["a"]])
        #expect(steps.map(\.1) == [0, 1, 0, 1])
    }
}

struct CommandPaletteTests {
    private let items = [
        PaletteItem(id: "settings", section: .general, title: "Settings…", detail: "preferences"),
        PaletteItem(id: "reset", section: .context, title: "Reset Terminal", detail: "shell"),
        PaletteItem(id: "switch", section: .context, title: "Switch Terminal", detail: "toggle jump"),
        PaletteItem(id: "setup", section: .context, title: "Set Up Terminal", detail: "configure"),
    ]

    private func ranked(_ query: String) -> [String] {
        CommandPalette.rank(query, items: items).map(\.id)
    }

    @Test func emptyQueryListsContextThenGeneralActions() {
        #expect(ranked("") == ["reset", "switch", "setup", "settings"])
        #expect(ranked("  ") == ranked(""))
    }

    @Test func typingRanksByScoreThenContext() {
        #expect(ranked("set") == ["setup", "settings", "reset"])
        #expect(ranked("tog") == ["switch"])
        #expect(ranked("swi") == ["switch"])
    }

    @Test func detailMatchesRankBelowTitleMatches() {
        #expect(ranked("shell") == ["reset"])
        #expect(ranked("prefe") == ["settings"])
        #expect(ranked("zzz").isEmpty)
    }

    @Test func resultsAreCapped() {
        let actions = (0..<80).map { PaletteItem(id: "\($0)", section: .general, title: "action \($0)", detail: "") }
        #expect(CommandPalette.rank("action", items: actions).count == 50)
        #expect(CommandPalette.rank("action", items: actions, limit: 3).map(\.id) == ["0", "1", "2"])
        #expect(CommandPalette.rank("", items: actions, limit: 12).count == 80)
    }
}

struct OrphanedSessionsTests {
    private func live(_ pid: Int32, kind: String?) -> LiveSession {
        LiveSession(pid: pid, sessionId: "s\(pid)", cwd: "/", kind: kind, jobId: nil, status: "idle", waitingFor: nil, statusUpdatedAt: nil, startedAt: nil)
    }

    @Test func aDetachedInteractiveProcessUnderLaunchdIsOrphaned() {
        let ids = OrphanedSessions.ids(live: [live(1, kind: "interactive")], processes: [1: .init(parent: 1, hasTerminal: false)])
        #expect(ids == ["s1"])
    }

    @Test func aProcessWithATerminalOrAnotherParentIsNot() {
        let ids = OrphanedSessions.ids(
            live: [live(1, kind: "interactive"), live(2, kind: "interactive")],
            processes: [1: .init(parent: 1, hasTerminal: true), 2: .init(parent: 500, hasTerminal: false)]
        )
        #expect(ids.isEmpty)
    }

    @Test func backgroundAndUnknownKindsAndUnreadableProcessesAreNot() {
        let ids = OrphanedSessions.ids(
            live: [live(1, kind: "bg"), live(2, kind: nil), live(3, kind: "interactive")],
            processes: [1: .init(parent: 1, hasTerminal: false), 2: .init(parent: 1, hasTerminal: false)]
        )
        #expect(ids.isEmpty)
    }
}

struct IdleTabsTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let hour: TimeInterval = 3600

    private func live(_ id: String, _ status: String = "idle", updated: TimeInterval = 5 * 3600, kind: String? = nil) -> LiveSession {
        LiveSession(pid: 1, sessionId: id, cwd: "/Users/example/Repos/alpha", kind: kind, jobId: kind == "bg" ? "job-1" : nil, status: status, waitingFor: nil, statusUpdatedAt: (now.timeIntervalSince1970 - updated) * 1000, startedAt: nil)
    }

    private func unloadable(_ live: LiveSession, touched: TimeInterval = 5 * 3600, lastActivity: TimeInterval = 5 * 3600, pinned: Set<String> = [], selected: Int? = nil, threshold: TimeInterval = 4 * 3600) -> Bool {
        !IdleTabs.unloadable([(id: 1, sessionID: live.sessionId, touched: now - touched)], live: [live.sessionId: live], lastActivity: [live.sessionId: now - lastActivity], pinned: pinned, selected: selected, now: now, threshold: threshold).isEmpty
    }

    @Test func unloadsAnIdleTabUntouchedPastTheThreshold() {
        #expect(unloadable(live("a")))
    }

    @Test func unloadsIdleCodexTabsAndKeepsWaitingOnes() throws {
        let opened = now - 5 * hour
        let probe = LiveProbe(directory: FileManager.default.temporaryDirectory, tabs: [
            LiveProbe.Tab(sessionID: "idle", cwd: "/work", terminalTitle: "Ready", opened: opened, transcript: nil),
            LiveProbe.Tab(sessionID: "waiting", cwd: "/work", terminalTitle: "Needs input", opened: opened, transcript: nil),
        ])
        let records = CodexLive.sessions(probe)
        let idle = try #require(records.first { $0.sessionId == "idle" })
        let waiting = try #require(records.first { $0.sessionId == "waiting" })
        #expect(unloadable(idle))
        #expect(!unloadable(waiting))
    }

    @Test func neverUnloadsWhenTheSettingIsNever() {
        #expect(!unloadable(live("a"), threshold: 0))
    }

    @Test func keepsTabsThatAreNotIdle() {
        for status in ["busy", "waiting", "shell"] { #expect(!unloadable(live("a", status))) }
    }

    @Test func keepsDeadTabsWithoutALiveSession() {
        #expect(IdleTabs.unloadable([(id: 1, sessionID: "a", touched: now - 5 * hour)], live: [:], lastActivity: [:], pinned: [], selected: nil, now: now, threshold: 4 * hour).isEmpty)
    }

    @Test func keepsAttachedBackgroundSessions() {
        #expect(!unloadable(live("a", kind: "bg")))
    }

    @Test func keepsTheSelectedTab() {
        #expect(!unloadable(live("a"), selected: 1))
    }

    @Test func keepsPinnedSessions() {
        #expect(!unloadable(live("a"), pinned: ["a"]))
    }

    @Test func keepsRecentlyTouchedTabs() {
        #expect(!unloadable(live("a"), touched: 3 * hour))
    }

    @Test func keepsSessionsWithRecentConversation() {
        #expect(!unloadable(live("a"), lastActivity: 3 * hour))
    }

    @Test func keepsSessionsRecentlyBusyOrWaiting() {
        #expect(!unloadable(live("a", updated: 3 * hour)))
    }

    @Test func ignoresAStatusWrittenWhenTheProcessResumed() {
        let started = (now.timeIntervalSince1970 - 3 * hour) * 1000
        let resumed = LiveSession(pid: 1, sessionId: "a", cwd: "/", kind: nil, jobId: nil, status: "idle", waitingFor: nil, statusUpdatedAt: started + 3000, startedAt: started)
        let changed = LiveSession(pid: 1, sessionId: "a", cwd: "/", kind: nil, jobId: nil, status: "idle", waitingFor: nil, statusUpdatedAt: started + 60_000, startedAt: started)
        #expect(unloadable(resumed))
        #expect(!unloadable(changed))
    }
}
