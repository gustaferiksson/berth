@testable import BerthCore
import Foundation
import Testing

struct ControlTasksTests {
    @Test func taskCommandsSendNamesTargetsAndSessions() throws {
        let cases: [([String], ControlOp, String?, String?, [String]?)] = [
            (["ls", "--json"], .taskList, nil, nil, nil),
            (["new", " Ship export ", "session-a", "1a2b"], .taskNew, nil, "Ship export", ["session-a", "1a2b"]),
            (["new", "Ship export"], .taskNew, nil, "Ship export", nil),
            (["add", "Ship export"], .taskAdd, "Ship export", nil, nil),
            (["add", "task:export", "1a2b"], .taskAdd, "task:export", nil, ["1a2b"]),
            (["remove"], .taskRemove, nil, nil, nil),
            (["remove", "session-a", "1a2b"], .taskRemove, nil, nil, ["session-a", "1a2b"]),
            (["rename", "task:export", " Ship usage "], .taskRename, "task:export", "Ship usage", nil),
        ]
        for (arguments, operation, target, name, sessions) in cases {
            let invocation = try Self.parse(["task"] + arguments)
            let expected = ControlRequest(token: "tok", caller: "me", operation: operation, text: name, target: target, sessions: sessions)
            #expect(invocation.request == expected)
            #expect(invocation.request.operation.rawValue == "task-" + arguments[0])
            #expect(invocation.request.operation.isTask)
            #expect(invocation.json == arguments.contains("--json"))
            #expect(try JSONDecoder().decode(ControlRequest.self, from: JSONEncoder().encode(expected)) == expected)
            #expect(ControlCommand.usage.contains("berth task " + arguments[0]))
            #expect(ControlInstall.skill.contains("berth task " + arguments[0]))
        }
        let plainList = try Self.parse(["task", "ls"])
        #expect(!plainList.json)
    }

    @Test func taskCommandsRejectInvalidArguments() {
        for arguments in [
            [], ["unknown"], ["ls", "anything"], ["ls", "--agent", "codex"], ["ls", "--json", "--json"],
            ["new"], ["new", " \t"], ["new", "Ship export", "--json"],
            ["add"], ["add", ""], ["remove", "--background"],
            ["rename", "task:export"], ["rename", "task:export", " "], ["rename", "task:export", "Ship usage", "extra"],
        ] {
            #expect(throws: ControlCommand.UsageError.self) { try Self.parse(["task"] + arguments) }
        }
    }

    @Test(arguments: Agent.allCases) func sessionOpeningAcceptsAgent(_ agent: Agent) throws {
        let invocation = try Self.parse(["open-session", "--agent", agent.rawValue, "--", "first prompt"])
        let request = ControlRequest(token: "tok", caller: "me", operation: .openSession, text: "first prompt", agent: agent)
        #expect(invocation.request == request)
        #expect(try JSONDecoder().decode(ControlRequest.self, from: JSONEncoder().encode(request)) == request)
    }

    @Test(arguments: [["--agent"], ["--agent", "other"], ["--agent", "claude", "--agent", "codex"]]) func invalidAgentOptionsNameTheAllowedValues(_ arguments: [String]) {
        #expect(throws: ControlCommand.UsageError(message: "--agent needs one of claude, codex or antigravity, passed once")) {
            try Self.parse(["open-session"] + arguments)
        }
    }

    @Test func taskListRendersMemberIDsAndUngroupedSessions() throws {
        let parent = ControlTaskSession(id: "parent", tab: "abcd1234", title: "Plan the export")
        let closedMember = ControlTaskSession(id: "closed", title: "Read the spec")
        let loose = ControlTaskSession(id: "loose", tab: "1234abcd", title: "Fix an issue")
        let response = ControlResponse(tasks: [ControlTask(id: "task:export", name: "Usage export", sessions: [parent, closedMember])], ungrouped: [loose])
        let json = ControlCommand.render(response, json: true)
        #expect(json == #"{"succeeded":true,"tasks":[{"id":"task:export","name":"Usage export","sessions":[{"id":"parent","tab":"abcd1234","title":"Plan the export"},{"id":"closed","title":"Read the spec"}]}],"ungrouped":[{"id":"loose","tab":"1234abcd","title":"Fix an issue"}]}"#)
        #expect(try JSONDecoder().decode(ControlResponse.self, from: Data(json.utf8)) == response)
        #expect(ControlCommand.render(response, json: false) == """
        task:export  Usage export
          parent  abcd1234  Plan the export
          closed  -  Read the spec
        ungrouped
          loose  1234abcd  Fix an issue
        """)
        #expect(ControlCommand.render(ControlResponse(tasks: [], ungrouped: []), json: true) == #"{"succeeded":true,"tasks":[],"ungrouped":[]}"#)
    }

    @Test func agentOriginRetainsEmptyAndSingleMemberTasksWithoutDismissingSignals() {
        let issue = IssueRef(repository: "sample/export", number: 42)
        let empty = StoredTask(id: "empty", origin: .agent)
        let single = StoredTask(id: "single", issue: issue, origin: .agent, sessionIDs: ["session"])
        let session = TaskSession(id: "session", lastPrompt: .distantPast, repository: nil, repositories: [])
        let formed = TaskFormation.form(TaskState(tasks: [empty, single]), sessions: [session])
        #expect(formed.shown == [empty, single])

        var state = formed.state
        state.delete(single.id, dismissing: ["pr:sample/export#23"])
        #expect(state.tasks == [empty])
        #expect(state.dismissed.isEmpty)
    }

    @Test func existingTaskRecordsDecodeWithoutAgentEdited() throws {
        let json = #"{"id":"task:export","origin":"local","sessionIDs":["session"],"excluded":[]}"#
        let decoded = try JSONDecoder().decode(StoredTask.self, from: Data(json.utf8))
        #expect(decoded.agentEdited == nil)
        let state = TaskState(tasks: [decoded])
        #expect(!state.storage(keeping: []).contains("agentEdited"))

        var edited = state
        edited.agentRename(decoded.id, to: "Ship export")
        let restored = TaskState.stored(edited.storage(keeping: []))
        #expect(restored.unreadable.isEmpty)
        #expect(restored.state == edited)
        #expect(restored.state.tasks.first?.agentEdited == true)
        #expect(restored.state.tasks.first?.origin == .local)
    }

    @Test func agentCreatesATrimmedTaskAndMovesMembers() {
        var state = TaskState(tasks: [StoredTask(id: "previous", origin: .local, sessionIDs: ["a", "b"])])
        let id = state.makeAgentTask(name: "  Ship export\n", sessionIDs: ["a", "a"])
        #expect(state.tasks.first?.sessionIDs == ["b"])
        #expect(state.tasks.first?.agentEdited == true)
        #expect(state.tasks.last == StoredTask(id: id, name: "Ship export", origin: .agent, sessionIDs: ["a"]))
    }

    @Test func explicitJoinMovesAndClearsExclusionWhileRemovalWritesIt() {
        let source = StoredTask(id: "source", origin: .local, sessionIDs: ["a"])
        let target = StoredTask(id: "target", origin: .auto, sessionIDs: ["b"], excluded: ["a"])
        var state = TaskState(tasks: [source, target])
        state.agentJoin(["a"], to: target.id)
        #expect(state.tasks[0].sessionIDs.isEmpty)
        #expect(state.tasks[0].agentEdited == true)
        #expect(state.tasks[1].sessionIDs == ["b", "a"])
        #expect(state.tasks[1].excluded.isEmpty)
        #expect(state.tasks[1].origin == .auto)
        #expect(state.tasks[1].agentEdited == true)

        let removed = state.agentRemove("a")
        #expect(removed)
        #expect(state.tasks[1].sessionIDs == ["b"])
        #expect(state.tasks[1].excluded == ["a"])
        let removedAgain = state.agentRemove("a")
        #expect(!removedAgain)
        #expect(state.tasks[1].excluded == ["a"])
    }

    @Test func removingFromAnExistingAgentTaskMarksItEdited() {
        var state = TaskState(tasks: [StoredTask(origin: .agent, sessionIDs: ["a"])])
        state.agentRemove("a")
        #expect(state.tasks.first?.agentEdited == true)
        #expect(state.tasks.first?.excluded == ["a"])
    }

    @Test func agentRenameChangesTitleWithoutChangingOrigin() {
        var state = TaskState(tasks: [StoredTask(id: "target", name: "Export", origin: .auto)])
        state.agentRename("target", to: " Export ")
        #expect(state.tasks.first?.agentEdited == nil)
        state.agentRename("target", to: "  Ship export ")
        #expect(state.tasks.first?.name == "Ship export")
        #expect(state.tasks.first?.origin == .auto)
        #expect(state.tasks.first?.agentEdited == true)
    }

    @Test func childJoinsParentsExistingTaskAndStaysOutAfterRemoval() {
        let issue = IssueRef(repository: "sample/export", number: 42)
        let task = StoredTask(id: "export", issue: issue, origin: .local, sessionIDs: ["parent"])
        var state = TaskState(tasks: [task])
        state.joinParent(child: "parent", parent: "parent", parentTitle: "Export")
        #expect(state.tasks == [task])

        state.joinParent(child: "child", parent: "parent", parentTitle: "Export")
        #expect(state.tasks.count == 1)
        #expect(state.tasks.first?.sessionIDs == ["parent", "child"])
        #expect(state.tasks.first?.origin == .local)
        #expect(state.tasks.first?.agentEdited == true)

        state.agentRemove("child")
        let sessions = ["parent", "child"].map { TaskSession(id: $0, lastPrompt: .distantPast, repository: nil, repositories: [], typedIssues: [issue]) }
        let formed = TaskFormation.form(state, sessions: sessions)
        #expect(formed.state.tasks.first?.sessionIDs == ["parent"])
        #expect(formed.state.tasks.first?.excluded == ["child"])
    }

    @Test(arguments: [("  Plan export\n", "Plan export"), (" \t", "Task")]) func childAndUngroupedParentGetANewTask(parentTitle: String, expectedName: String) {
        var state = TaskState()
        state.joinParent(child: "child", parent: "parent", parentTitle: parentTitle)
        let joined = state
        state.joinParent(child: "child", parent: "parent", parentTitle: parentTitle)
        #expect(state == joined)
        #expect(state.tasks.count == 1)
        #expect(state.tasks.first?.name == expectedName)
        #expect(state.tasks.first?.sessionIDs == ["parent", "child"])
        #expect(state.tasks.first?.origin == .agent)
        #expect(state.tasks.first?.agentEdited == nil)
    }

    @Test func sessionReferencesPreferExactSessionIDThenUniqueTabPrefix() {
        let sessions: [(String, String?)] = [("a1", nil), ("second", "A123"), ("third", "ab34"), ("fourth", "ab45")]
        #expect(ControlReference.resolveSession("a1", in: sessions) == .found("a1"))
        #expect(ControlReference.resolveSession("A1", in: sessions) == .found("second"))
        #expect(ControlReference.resolveSession("Ab3", in: sessions) == .found("third"))
        #expect(ControlReference.resolveSession("ab", in: sessions) == .ambiguous)
        #expect(ControlReference.resolveSession("sec", in: sessions) == .unknown)
        #expect(ControlReference.resolveSession("", in: sessions) == .unknown)
    }

    @Test func taskReferencesPreferExactIDThenUniqueDisplayName() {
        let tasks = [
            StoredTask(id: "export", name: "Usage export", origin: .local),
            StoredTask(id: "review-a", name: "Review", origin: .agent),
            StoredTask(id: "review-b", name: "review", origin: .local),
            StoredTask(id: "issue", origin: .auto),
            StoredTask(id: "other", name: "export", origin: .local),
        ]
        let title = { (task: StoredTask) in task.name ?? "Prepare release" }
        #expect(ControlReference.resolveTask("export", in: tasks, title: title) == .found("export"))
        #expect(ControlReference.resolveTask("USAGE EXPORT", in: tasks, title: title) == .found("export"))
        #expect(ControlReference.resolveTask("prepare release", in: tasks, title: title) == .found("issue"))
        #expect(ControlReference.resolveTask("Review", in: tasks, title: title) == .ambiguous)
        #expect(ControlReference.resolveTask("rev", in: tasks, title: title) == .unknown)
    }

    @Test func latestDriveRefreshesWindowAndExpiryTracksEarliestActiveDeadline() {
        let start = Date(timeIntervalSince1970: 100)
        var drives = ControlDrives()
        #expect(ControlDrives.window == 60)
        #expect(!drives.isControlled("a", now: start))
        drives.record("a", now: start)
        drives.record("b", now: start.addingTimeInterval(10))
        drives.record("a", now: start.addingTimeInterval(30))

        let first = start.addingTimeInterval(70)
        let last = start.addingTimeInterval(90)
        #expect(drives.nextExpiry(now: start.addingTimeInterval(30)) == first)
        #expect(drives.isControlled("b", now: first.addingTimeInterval(-0.1)))
        #expect(!drives.isControlled("b", now: first))
        #expect(drives.isControlled("a", now: first))
        #expect(drives.nextExpiry(now: first) == last)
        #expect(!drives.isControlled("a", now: last))
        #expect(drives.nextExpiry(now: last) == nil)
    }

    @Test func overlappingWaitsHoldUntilTheLastEndAndCloseClearsTheDrive() {
        let start = Date(timeIntervalSince1970: 100)
        let end = start.addingTimeInterval(300)
        let expiry = end.addingTimeInterval(60)
        var drives = ControlDrives()
        drives.record("child", now: start)
        drives.beginWait("child")
        drives.beginWait("child")
        #expect(drives.nextExpiry(now: start) == nil)
        drives.endWait("child", now: start.addingTimeInterval(100))
        #expect(drives.isControlled("child", now: end))
        #expect(drives.nextExpiry(now: end) == nil)

        drives.endWait("child", now: end)
        #expect(drives.nextExpiry(now: end) == expiry)
        #expect(drives.isControlled("child", now: expiry.addingTimeInterval(-0.1)))
        #expect(!drives.isControlled("child", now: expiry))

        drives.beginWait("child")
        drives.release("child")
        drives.endWait("child", now: end)
        #expect(!drives.isControlled("child", now: end))
        #expect(drives.nextExpiry(now: end) == nil)
    }

    private static func parse(_ arguments: [String]) throws -> ControlCommand.Invocation {
        try ControlCommand.parse(arguments, environment: ControlEnvironment.variables(socketPath: "/tmp/control.sock", token: "tok", tab: "me"), currentDirectory: "/work/app")
    }
}
