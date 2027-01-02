@testable import BerthCore
import Foundation
import Testing

struct MCPServerTests {
    private final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        private var requests: [ControlRequest] = []

        var all: [ControlRequest] { lock.withLock { requests } }

        func add(_ request: ControlRequest) {
            lock.withLock { requests.append(request) }
        }
    }

    private func text(of reply: String?) throws -> (text: String, isError: Bool) {
        let reply = try #require(reply)
        let root = try #require(JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any])
        let result = try #require(root["result"] as? [String: Any])
        let content = try #require((result["content"] as? [[String: Any]])?.first)
        return try (#require(content["text"] as? String), result["isError"] as? Bool ?? false)
    }

    private func call(_ name: String, _ arguments: String) -> String {
        #"{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"\#(name)","arguments":\#(arguments)}}"#
    }

    @Test func delegateCallsReachTheControlSocketAsDelegateRequests() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "mcp-\(UUID().uuidString.prefix(8))").path
        defer { try? FileManager.default.removeItem(atPath: directory) }

        let seen = Seen()
        let path = ControlEnvironment.socketPath(directory: directory)
        let server = ControlServer(path: path, token: "secret") { request in
            seen.add(request)
            return ControlResponse(delegate: ControlDelegate(delegateId: "abcd1234", status: .working, harness: "codex", title: request.delegate?.title))
        }
        try server.start()
        defer { server.stop() }

        let mcp = MCPServer(environment: [ControlEnvironment.socket: path, ControlEnvironment.token: "secret", ControlEnvironment.tab: "parent-tab"])
        let request = call("delegate_task", #"{"prompt":"Fix it","harness":"codex","title":"Fix","isolation":"worktree","mode":"wait","timeoutSec":300}"#)
        let reply = try await text(of: onBlockingThread { mcp.respond(to: request) })

        #expect(!reply.isError)
        #expect(reply.text == #"{"delegateId":"abcd1234","harness":"codex","status":"working","title":"Fix"}"#)
        #expect(seen.all == [ControlRequest(token: "secret", caller: "parent-tab", operation: .delegateTask, text: "Fix it", timeout: 300, agent: .codex, delegate: ControlDelegateOptions(title: "Fix", isolation: "worktree", waits: true))])
    }

    @Test func waitingAndCancellingNameTheDelegate() {
        let seen = Seen()
        let mcp = MCPServer(environment: [ControlEnvironment.socket: "/x", ControlEnvironment.token: "t", ControlEnvironment.tab: "tab"]) { request in
            seen.add(request)
            return ControlResponse(delegate: ControlDelegate(delegateId: "abcd1234", status: .idle, harness: "claude", summary: "done"))
        }

        _ = mcp.respond(to: call("delegate_wait", #"{"delegateId":"abcd1234","timeoutSec":10}"#))
        _ = mcp.respond(to: call("delegate_cancel", #"{"delegateId":"abcd1234"}"#))
        _ = mcp.respond(to: call("delegate_send", #"{"delegateId":"abcd1234","text":"more"}"#))

        #expect(seen.all.map(\.operation) == [.delegateWait, .delegateCancel, .delegateSend])
        #expect(seen.all.map(\.tab) == ["abcd1234", "abcd1234", "abcd1234"])
        #expect(seen.all[0].timeout == 10)
        #expect(seen.all[2].text == "more")
    }

    @Test func outsideBerthOnlyCapabilitiesAnswers() throws {
        let mcp = MCPServer(environment: [:])
        let initialize = mcp.respond(to: #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26"}}"#)
        let list = mcp.respond(to: #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#)
        let capabilities = try text(of: mcp.respond(to: call("berth_capabilities", "{}")))
        let delegate = try text(of: mcp.respond(to: call("delegate_task", #"{"prompt":"hi"}"#)))

        #expect(try #require(initialize).contains("2025-03-26"))
        #expect(try #require(list).contains("delegate_cancel"))
        #expect(!capabilities.isError)
        #expect(delegate.isError)
        #expect(delegate.text.contains("BERTH_TAB_ID"))
        #expect(mcp.respond(to: #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil)
    }

    @Test func claudeLearnsThatDelegateResultsArriveAsBerthChannelEvents() throws {
        let mcp = MCPServer(environment: [ControlEnvironment.channels: "1"])
        let claude = try #require(mcp.respond(to: #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","clientInfo":{"name":"claude-code"}}}"#))
        let codex = try #require(mcp.respond(to: #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","clientInfo":{"name":"codex-mcp-client"}}}"#))

        #expect(claude.contains(#""experimental":{"claude/channel":{}}"#))
        #expect(claude.contains(#""instructions":"Berth sends the result of each delegate_task call"#))
        #expect(!codex.contains("instructions"))
        let typed = try #require(MCPServer(environment: [:]).respond(to: #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","clientInfo":{"name":"claude-code"}}}"#))
        #expect(!typed.contains("instructions"))
        let untracked = try #require(MCPServer(environment: [ControlEnvironment.channels: "1", "DO_NOT_TRACK": "1"]).respond(to: #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","clientInfo":{"name":"claude-code"}}}"#))
        #expect(!untracked.contains("instructions"))
    }

    @Test func aProjectsInstructionsReachCodexAndNotAClaudeItStarts() throws {
        let mcp = MCPServer(environment: [CodexLaunch.instructionsVariable: "You are the orchestrator"])
        let codex = try #require(mcp.respond(to: #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","clientInfo":{"name":"codex-mcp-client"}}}"#))
        let claude = try #require(mcp.respond(to: #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","clientInfo":{"name":"claude-code"}}}"#))

        #expect(codex.contains(#""instructions":"You are the orchestrator""#))
        #expect(!claude.contains("instructions"))
    }

    @Test func settledResultsBecomeOneChannelEventEachUntilBerthRefuses() async throws {
        let finished = DelegatePolicy.wakeMessage(for: ControlDelegate(delegateId: "abcd1234", status: .idle, harness: "codex", title: "Fix", summary: "All green"))
        let failed = DelegatePolicy.wakeMessage(for: ControlDelegate(delegateId: "ef567890", status: .failed, harness: "antigravity"))
        let seen = Seen()
        let mcp = MCPServer(environment: [ControlEnvironment.socket: "/x", ControlEnvironment.token: "t", ControlEnvironment.tab: "parent-tab"]) { request in
            seen.add(request)
            return seen.all.count == 1 ? ControlResponse(messages: [finished, failed]) : .failure("Only Claude takes channel events")
        }
        var lines: [String] = []
        await mcp.forwardResults { lines.append($0) }

        #expect(seen.all.map(\.operation) == [.delegateInbox, .delegateInbox])
        #expect(seen.all.first?.caller == "parent-tab")
        let events = try lines.map { try #require(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]) }
        #expect(events.map { $0["method"] as? String } == ["notifications/claude/channel", "notifications/claude/channel"])
        let params = events.compactMap { $0["params"] as? [String: Any] }
        #expect(params.map { $0["content"] as? String } == [finished, failed])
        #expect(params.map { $0["meta"] as? [String: String] } == [["delegate_id": "abcd1234", "status": "idle"], ["delegate_id": "ef567890", "status": "failed"]])
    }

    @Test func badArgumentsAreToolErrorsNotRequests() throws {
        let seen = Seen()
        let mcp = MCPServer(environment: [ControlEnvironment.socket: "/x", ControlEnvironment.token: "t", ControlEnvironment.tab: "tab"]) { request in
            seen.add(request)
            return ControlResponse()
        }

        #expect(try text(of: mcp.respond(to: call("delegate_task", #"{"prompt":"  "}"#))).isError)
        #expect(try text(of: mcp.respond(to: call("delegate_task", #"{"prompt":"x","harness":"gemini"}"#))).isError)
        #expect(try text(of: mcp.respond(to: call("delegate_status", "{}"))).isError)
        #expect(seen.all.isEmpty)
    }

    private func projectServer(_ seen: Seen = Seen(), reply: @escaping @Sendable (ControlRequest) throws -> ControlResponse) -> MCPServer {
        MCPServer(environment: [ControlEnvironment.socket: "/x", ControlEnvironment.token: "t", ControlEnvironment.tab: "tab"]) { request in
            seen.add(request)
            return try reply(request)
        }
    }

    @Test func projectToolsAreListedOnlyForACallerInAProject() throws {
        let list = #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#
        let seen = Seen()
        let member = try #require(projectServer(seen) { _ in ControlResponse() }.respond(to: list))
        let ordinary = try #require(projectServer { _ in .failure("This session does not belong to a Berth project") }.respond(to: list))
        let unreachable = try #require(projectServer { _ in throw ControlError.noReply }.respond(to: list))
        let outside = try #require(MCPServer(environment: [:]).respond(to: list))

        #expect(seen.all == [ControlRequest(token: "t", caller: "tab", operation: .project)])
        #expect(member.contains("project_update_task") && member.contains("project_set_questions"))
        for other in [ordinary, unreachable, outside] {
            #expect(!other.contains("project_"))
            #expect(other.contains("delegate_task"))
        }
    }

    @Test func projectSchemasDeclareArraysOfStrings() throws {
        let reply = try #require(projectServer { _ in ControlResponse() }.respond(to: #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#))
        let root = try #require(JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any])
        let tools = try #require((root["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        for (tool, property, required) in [("project_update_task", "pullRequests", ["key"]), ("project_set_questions", "questions", ["questions"])] {
            let schema = try #require(tools.first { $0["name"] as? String == tool }?["inputSchema"] as? [String: Any])
            let array = try #require((schema["properties"] as? [String: Any])?[property] as? [String: Any])

            #expect(array["type"] as? String == "array")
            #expect(array["items"] as? [String: String] == ["type": "string"])
            #expect(schema["required"] as? [String] == required)
        }
    }

    @Test func projectCallsReachBerthAndReturnTheWholeTaskList() throws {
        let seen = Seen()
        let mcp = projectServer(seen) { request in
            request.operation == .projectUpdateTask ? ControlResponse(projectTasks: [ControlProjectTask(key: "api", status: "done", title: "Update API", pullRequests: ["https://github.com/acme/api/pull/1"]), ControlProjectTask(key: "web", status: "todo", title: "Verify web")]) : ControlResponse()
        }
        let update = try text(of: mcp.respond(to: call("project_update_task", #"{"key":"api","status":"done","pullRequests":["https://github.com/acme/api/pull/1"]}"#)))
        let questions = try text(of: mcp.respond(to: call("project_set_questions", #"{"questions":["Deploy today?"]}"#)))
        let cleared = try text(of: mcp.respond(to: call("project_set_questions", #"{"questions":[]}"#)))

        #expect(update.text == #"[{"key":"api","pullRequests":["https://github.com/acme/api/pull/1"],"status":"done","title":"Update API"},{"key":"web","status":"todo","title":"Verify web"}]"#)
        #expect(!update.isError && !questions.isError && !cleared.isError)
        #expect(seen.all == [
            ControlRequest(token: "t", caller: "tab", operation: .projectUpdateTask, projectTask: ControlProjectTask(key: "api", status: "done", pullRequests: ["https://github.com/acme/api/pull/1"])),
            ControlRequest(token: "t", caller: "tab", operation: .projectSetQuestions, questions: ["Deploy today?"]),
            ControlRequest(token: "t", caller: "tab", operation: .projectSetQuestions, questions: []),
        ])
    }

    private static let malformedCalls = [
        ("project_update_task", #"{"status":"done"}"#, "key"),
        ("project_update_task", #"{"key":"api","pullRequests":"https://github.com/acme/api/pull/1"}"#, "pullRequests"),
        ("project_update_task", #"{"key":7,"status":"done"}"#, "key"),
        ("project_set_questions", "{}", "questions"),
        ("project_set_questions", #"{"questions":"Deploy today?"}"#, "questions"),
        ("project_set_questions", #"{"questions":["Deploy today?",null]}"#, "questions"),
    ]

    @Test(arguments: malformedCalls) func malformedProjectCallsNameTheFieldToFix(tool: String, arguments: String, field: String) throws {
        let seen = Seen()
        let reply = try #require(projectServer(seen) { _ in ControlResponse() }.respond(to: call(tool, arguments)))
        let result = try text(of: reply)

        #expect(reply.contains(#""id":7"#))
        #expect(result.isError)
        #expect(result.text.contains(field))
        #expect(seen.all.isEmpty)
    }

    @Test func aRefusalFromBerthReachesTheAgentAsAToolError() throws {
        let mcp = projectServer { _ in .failure("status must be todo, doing, blocked or done") }
        let result = try text(of: mcp.respond(to: call("project_update_task", #"{"key":"api","status":"started"}"#)))

        #expect(result.isError)
        #expect(result.text == "status must be todo, doing, blocked or done")
    }
}

struct DelegatePolicyTests {
    @Test func takeoverKeepsTheQueuedResultAndEndsDelegation() throws {
        let finished = ControlDelegate(delegateId: "abcd1234", status: .idle, harness: "codex", title: "Check totals", summary: "Totals match")
        let takeover = ControlDelegate(delegateId: finished.delegateId, status: .takenOver, harness: finished.harness, title: finished.title)
        let prompt = [finished, takeover].map(DelegatePolicy.wakeMessage(for:)).joined(separator: "\n\n")
        let results = DelegatePolicy.results(in: prompt)
        #expect(results.map(\.status) == [.idle, .takenOver])
        #expect(results.first?.summary == finished.summary)
        let result = try #require(results.last)
        #expect(result.status.isSettled)
        #expect(!result.status.isRunning)
        #expect(result.status.label == "Taken Over")
        #expect(result.note?.contains("will not report back") == true)
        #expect(result.note?.contains("Do not wait") == true)
        #expect(result.note?.contains("without asking") == true)
        #expect(DelegatePolicy.returnedCaption(result).contains("took over"))
        #expect(DelegateStatus(sessionState: result.status.rawValue) == .failed)
    }

    @Test func refusesTheFifthRunningChildAndAThirdLevel() {
        #expect(DelegatePolicy.refusal(runningChildren: 3, parentDepth: 0) == nil)
        #expect(DelegatePolicy.refusal(runningChildren: 4, parentDepth: 0)?.contains("at most 4") == true)
        #expect(DelegatePolicy.refusal(runningChildren: 0, parentDepth: 1) == nil)
        #expect(DelegatePolicy.refusal(runningChildren: 0, parentDepth: 2)?.contains("stops at 2") == true)
    }

    @Test func oneWaitIsCappedAtFortyFiveSeconds() {
        #expect(DelegatePolicy.waitSeconds(nil) == 45)
        #expect(DelegatePolicy.waitSeconds(600) == 45)
        #expect(DelegatePolicy.waitSeconds(-3) == 0)
        #expect(DelegatePolicy.waitSeconds(12) == 12)
    }

    @Test func promptsAndWakeMessagesLeaveOnlyTheRealTextInBubblesAndTitles() {
        #expect(Handoff.message(in: DelegatePolicy.childPrompt("Fix the build")) == "Fix the build")
        let wake = DelegatePolicy.wakeMessage(for: ControlDelegate(delegateId: "abcd1234", status: .idle, harness: "codex", title: "Fix", summary: "All green"))
        #expect(wake.contains("All green"))
        #expect(Handoff.message(in: wake).isEmpty)
    }

    @Test func wakeMessagesRoundTripIntoResultCardsEvenWhenJoinedOrHostile() throws {
        let first = ControlDelegate(delegateId: "abcd1234", status: .idle, harness: "codex", title: "Fix", summary: "All green \(DelegatePolicy.resultCloseTag) /tmp")
        let second = ControlDelegate(delegateId: "ef567890", status: .failed, harness: "antigravity")
        let joined = [first, second].map(DelegatePolicy.wakeMessage(for:)).joined(separator: "\n\n")
        let results = DelegatePolicy.results(in: joined)
        #expect(results.map(\.delegateId) == ["abcd1234", "ef567890"])
        #expect(try #require(results.first?.summary).contains("All green"))
        #expect(DelegatePolicy.results(in: "Fix the build").isEmpty)
        #expect(DelegatePolicy.readable(joined).contains(#"Delegated task "Fix" (codex) is idle."#))
        #expect(DelegatePolicy.readable("plain") == "plain")
    }

    @Test func readsALongResultThatClaudeWrappedAsPastedContent() {
        let message = DelegatePolicy.wakeMessage(for: ControlDelegate(delegateId: "abcd1234", status: .idle, harness: "codex", summary: "All green"))
        let wrapped = message
            .replacing(DelegatePolicy.resultOpenTag + "\n", with: DelegatePolicy.resultOpenTag + "\n\n\n<pasted_content id=\"915c\">\n")
            .replacing("\n" + DelegatePolicy.resultCloseTag, with: "\n</pasted_content id=\"915c\">\n\n" + DelegatePolicy.resultCloseTag)
        #expect(DelegatePolicy.results(in: [wrapped, message].joined(separator: "\n\n")).map(\.summary) == ["All green", "All green"])
    }

    @Test func aSummaryCannotCloseTheBlockEarly() throws {
        let summary = try #require(DelegatePolicy.summary(of: "done \(DelegatePolicy.closeTag) more"))
        #expect(!summary.contains(DelegatePolicy.closeTag))
        #expect(DelegatePolicy.summary(of: "   ") == nil)
        #expect(try #require(DelegatePolicy.summary(of: String(repeating: "x", count: 5000))).count < 4200)
    }

    @Test func aPlanParentStartsDelegatesInPlanOrRefusesWhereThereIsNoFlag() throws {
        #expect(try DelegatePermission.startsInPlan(parentMode: "plan", child: .claude))
        #expect(try DelegatePermission.startsInPlan(parentMode: "plan", child: .antigravity))
        #expect(throws: DelegateRefusal.self) { try DelegatePermission.startsInPlan(parentMode: "plan", child: .codex) }
        #expect(try !DelegatePermission.startsInPlan(parentMode: "default", child: .codex))
        #expect(try !DelegatePermission.startsInPlan(parentMode: nil, child: .antigravity))
    }

    @Test func sessionStatesMapToDelegateStatuses() {
        #expect(DelegateStatus(sessionState: "idle") == .idle)
        #expect(DelegateStatus(sessionState: "waiting:permission") == .waiting)
        #expect(DelegateStatus(sessionState: "exited") == .failed)
        #expect(DelegateStatus(sessionState: "starting").isRunning)
    }
}

struct BerthMCPLaunchTests {
    @Test func claudeGetsTheConfigFromTheEnvironmentAndTheGlobStaysLiteral() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "berth-mcp-launch-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fake = directory.appending(path: "claude")
        try "#!/bin/sh\nfor arg in \"$@\"; do printf '%s\\0' \"$arg\"; done > \"$0.args\"\n".write(to: fake, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
        let config = ControlInstall.claudeMCPConfig(command: "/Applications/It's \"Berth\".app/berth-cli")
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", ClaudeLaunch.command(.new, LaunchOptions(berthMCP: true)).replacing("/bin/zsh -ilc", with: "/bin/zsh -fc")]
        process.currentDirectoryURL = directory
        process.environment = ["PATH": directory.path + ":/usr/bin:/bin", ClaudeLaunch.sessionVariable: "session", ClaudeLaunch.mcpConfigVariable: config]
        let (exits, exited) = AsyncStream<Void>.makeStream()
        process.terminationHandler = { _ in exited.finish() }
        try process.run()
        for await _ in exits {}
        let args = try String(contentsOf: directory.appending(path: "claude.args"), encoding: .utf8).split(separator: "\0", omittingEmptySubsequences: false).dropLast()

        #expect(args == ["--session-id", "session", "--mcp-config", config[...], "--allowedTools", "mcp__berth__*"])
    }

    @Test func planStartsReachClaudeAndAntigravityAsTheirOwnFlags() {
        #expect(ClaudeLaunch.command(.new, LaunchOptions(startsInPlan: true)).contains(" --permission-mode plan ||"))
        #expect(ClaudeLaunch.command(.attach, LaunchOptions(startsInPlan: true)) == ClaudeLaunch.command(.attach))
        #expect(Harness.antigravity.command(.new, LaunchOptions(startsInPlan: true)).contains(" --mode plan "))
        #expect(!CodexLaunch.command(.new, LaunchOptions(startsInPlan: true)).contains("plan"))
    }

    @Test func onlyAChannelLaunchLoadsBerthAsADevelopmentChannel() {
        #expect(ClaudeLaunch.command(.new, LaunchOptions(berthMCP: true, berthChannels: true)).contains(#""mcp__berth__*" --dangerously-load-development-channels server:berth ||"#))
        #expect(!ClaudeLaunch.command(.new, LaunchOptions(berthMCP: true)).contains("channels"))
        #expect(!ClaudeLaunch.command(.attach, LaunchOptions(berthMCP: true, berthChannels: true)).contains("channels"))
    }

    @Test func instructionsReachClaudeVerbatimOnNewAndResumedSessions() async throws {
        let instructions = "it's \"quoted\"\n$(touch /tmp/berth-pwned) `id`"
        for (start, flag) in [(LaunchStart.new, "--session-id"), (.resume, "--resume")] {
            let directory = FileManager.default.temporaryDirectory.appending(path: "berth-launch-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: directory) }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let fake = directory.appending(path: "claude")
            try "#!/bin/sh\nfor arg in \"$@\"; do printf '%s\\0' \"$arg\"; done > \"$0.args\"\n".write(to: fake, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
            let process = Process()
            process.executableURL = URL(filePath: "/bin/sh")
            process.arguments = ["-c", ClaudeLaunch.command(start, LaunchOptions(hasInstructions: true)).replacing("/bin/zsh -ilc", with: "/bin/zsh -fc")]
            process.environment = ["PATH": directory.path + ":/usr/bin:/bin", ClaudeLaunch.sessionVariable: "session", ClaudeLaunch.instructionsVariable: instructions]
            let (exits, exited) = AsyncStream<Void>.makeStream()
            process.terminationHandler = { _ in exited.finish() }
            try process.run()
            for await _ in exits {}
            let args = try String(contentsOf: directory.appending(path: "claude.args"), encoding: .utf8).split(separator: "\0", omittingEmptySubsequences: false).dropLast()

            #expect(args == [flag[...], "session", "--append-system-prompt", instructions[...]])
        }
    }

    @Test func instructionsAreOnlyForAnOrchestratorsOwnProcess() {
        let options = LaunchOptions(berthMCP: true, hasInstructions: true)

        #expect(!ClaudeLaunch.command(.attach, options).contains("append-system-prompt"))
        #expect(!ClaudeLaunch.command(.new, LaunchOptions(berthMCP: true)).contains("append-system-prompt"))
        #expect(CodexLaunch.command(.resume, options).contains(#"env_vars=[\"BERTH_TAB_ID\",\"BERTH_SOCKET\",\"BERTH_TOKEN\",\"BERTH_CODEX_INSTRUCTIONS\"]"#))
        #expect(!CodexLaunch.command(.resume, LaunchOptions(berthMCP: true)).contains("INSTRUCTIONS"))
    }

    @Test func attachingAndPlainLaunchesAddNothing() {
        #expect(ClaudeLaunch.command(.new, LaunchOptions()) == ClaudeLaunch.command(.new))
        #expect(!ClaudeLaunch.command(.attach, LaunchOptions(berthMCP: true)).contains("mcp"))
        #expect(!CodexLaunch.command(.attach, LaunchOptions(berthMCP: true)).contains("mcp_servers"))
        #expect(!CodexLaunch.command(.new, LaunchOptions()).contains("mcp_servers"))
    }

    @Test func codexForwardsTheControlVariablesAndSkipsApprovalForBerthsTools() {
        let command = CodexLaunch.command(.new, LaunchOptions(model: "m", berthMCP: true))

        #expect(command.contains(#"-c "mcp_servers.berth.command=\"$BERTH_MCP_COMMAND\"""#))
        #expect(command.contains(#"mcp_servers.berth.env_vars=[\"BERTH_TAB_ID\",\"BERTH_SOCKET\",\"BERTH_TOKEN\"]"#))
        #expect(command.contains(#"mcp_servers.berth.default_tools_approval_mode=\"approve\""#))
        #expect(command.hasSuffix(#"-m m ${BERTH_CODEX_TRUST:+-c} ${BERTH_CODEX_TRUST:+"$BERTH_CODEX_TRUST"} || exec /bin/zsh -il'"#))
    }
}

struct AntigravityMCPInstallTests {
    @Test func theEntryJoinsTheOthersAndAnEmptyFileIsFine() throws {
        let existing = Data(#"{"mcpServers":{"fs":{"command":"npx","args":["x"],"disabled":false}}}"#.utf8)
        let merged = try ControlInstall.mcpConfig(adding: existing, command: "/b/berth-cli")

        #expect(ControlInstall.mcpCommand(in: merged) == "/b/berth-cli")
        #expect(String(decoding: merged, as: UTF8.self).contains(#""fs""#))
        #expect(try ControlInstall.mcpConfig(adding: Data(), command: "/b/berth-cli") == ControlInstall.mcpConfig(adding: nil, command: "/b/berth-cli"))
        #expect(throws: ControlInstall.SettingsError.self) { try ControlInstall.mcpConfig(adding: Data("[1]".utf8), command: "/b") }
    }
}
