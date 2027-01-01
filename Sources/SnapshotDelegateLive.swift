#if DEBUG
import AppKit
import BerthCore
import Foundation
import GhosttyTerminal
import Observation
import os

extension Snapshot {
    private nonisolated struct McpReply: Decodable {
        struct Result: Decodable {
            struct Content: Decodable { let text: String }

            let content: [Content]?
            let isError: Bool?
        }

        let id: Int?
        let result: Result?
    }

    private struct Parent {
        let id: Tab.ID
        let session: String
    }

    private static func eventually(_ seconds: Double, _ condition: () async -> Bool) async -> Double? {
        let started = Date.now
        while Date.now.timeIntervalSince(started) < seconds {
            if await condition() { return Date.now.timeIntervalSince(started) }

            try? await Task.sleep(for: .milliseconds(500))
        }
        return await condition() ? Date.now.timeIntervalSince(started) : nil
    }

    private static func report(_ name: String, _ passed: Bool, _ detail: String = "") {
        print("delegate-live \(passed ? "PASS" : "FAIL") \(name) \(detail)")
        fflush(stdout)
    }

    private static func options(for agent: Agent) -> LaunchOptions {
        switch agent {
        case .claude: LaunchOptions(model: "haiku")
        case .codex: LaunchOptions(model: "gpt-6-luna", effort: "low", trustsFolder: true)
        case .antigravity: LaunchOptions(model: "claude-sonnet-5-5-low", trustsFolder: true)
        }
    }

    private static func childModel(for agent: Agent) -> String {
        options(for: agent).model ?? ""
    }

    private static func mcpCall(_ name: String, _ arguments: String, environment: [String: String]) async -> (text: String, isError: Bool) {
        guard let tool = ControlService.cliTool else { return ("no berth-cli", true) }

        let lines = [
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}"#,
            #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
            #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"\#(name)","arguments":\#(arguments)}}"#,
        ].joined(separator: "\n") + "\n"
        return await Task.detached {
            let process = Process()
            let input = Pipe()
            let output = Pipe()
            process.executableURL = tool
            process.arguments = ["mcp"]
            process.environment = environment
            process.standardInput = input
            process.standardOutput = output
            do { try process.run() } catch { return (error.localizedDescription, true) }

            input.fileHandleForWriting.write(Data(lines.utf8))
            try? input.fileHandleForWriting.close()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let replies = String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { try? JSONDecoder().decode(McpReply.self, from: Data($0.utf8)) }
            guard let result = replies.first(where: { $0.id == 2 })?.result else { return ("no reply", true) }

            return (result.content?.first?.text ?? "", result.isError ?? false)
        }.value
    }

    private nonisolated struct Delegated: Decodable {
        let delegateId: String?
        let status: String?
    }

    private static func delegated(_ json: String) -> Delegated? {
        try? JSONDecoder().decode(Delegated.self, from: Data(json.utf8))
    }

    private static func turns(of tab: Tab, store: Store) async -> [ControlTurn] {
        guard let session = tab.sessionID, let url = store.sessionIndex(for: tab.agent).url(ofSession: session), let read = tab.agent.harness.readTranscript else { return [] }

        let entries = await Task.detached { read(url, nil, [])?.entries }.value
        return entries.map { ControlSessionRead.turns(from: $0, last: 50) } ?? []
    }

    private static func wakeRecords(of tab: Tab, store: Store) async -> (channel: Int, typed: Int) {
        guard let session = tab.sessionID, let url = store.sessionIndex(for: tab.agent).url(ofSession: session) else { return (0, 0) }

        return await Task.detached {
            let lines = ((try? String(contentsOf: url, encoding: .utf8)) ?? "").split(separator: "\n").filter { $0.contains(DelegatePolicy.resultOpenTag) }
            return (lines.count { $0.contains(#""kind":"channel""#) }, lines.count { $0.contains(#""kind":"human""#) })
        }.value
    }

    private static func reportChannel(_ name: String, parent: Tab.ID, expected: Int, store: Store) async {
        guard let tab = store.tabs.first(where: { $0.id == parent }), tab.agent.harness.supports(.channelEvents) else { return }

        let records = await wakeRecords(of: tab, store: store)
        guard channelsOn, featureFlagsOn else { return print("delegate-live INFO \(name) without channels or Claude's feature flags: \(records.channel) channel records, \(records.typed) typed") }

        report("\(name) reached the parent as channel events, never as a user turn", records.channel == expected && records.typed == 0, "\(records.channel) channel records, \(records.typed) typed")
    }

    private static func receivedWake(_ tab: Tab, store: Store) async -> Bool {
        await turns(of: tab, store: store).contains { $0.prompt?.contains("\"delegateId\"") == true }
    }

    private static func send(_ text: String, to tab: Tab, store: Store) async -> String? {
        if tab.agent == .claude {
            guard await eventually(90, { store.liveBySession[tab.sessionID ?? ""] != nil }) != nil, let session = tab.sessionID else { return nil }

            _ = await store.submit(text, files: [], to: session)
            return session
        }

        tab.terminal.paste(text: text)
        try? await Task.sleep(for: .milliseconds(500))
        tab.terminal.sendKey(.enter)
        return await eventually(120) { store.tabs.first { $0.id == tab.id }?.sessionID != nil } == nil ? nil : store.tabs.first { $0.id == tab.id }?.sessionID
    }

    private static func startParent(_ agent: Agent, folder: String, store: Store, first prompt: String, options launch: LaunchOptions? = nil) async -> Parent? {
        guard let id = store.openSession(agent, cwd: folder, checkout: .main, options: launch ?? options(for: agent)) else { return nil }

        try? await Task.sleep(for: .seconds(8))
        if let tab = store.tabs.first(where: { $0.id == id }) {
            if agent == .claude { tab.terminal.sendKey(TerminalKeyPress(.arrowDown)) }
            tab.terminal.sendKey(.enter)
        }
        try? await Task.sleep(for: .seconds(6))
        guard let tab = store.tabs.first(where: { $0.id == id }), let session = await send(prompt, to: tab, store: store) else { return nil }

        store.selectedTabID = id
        return Parent(id: id, session: session)
    }

    private static var lastApprovalPress = Date.distantPast

    private static func approvePending(_ tab: Tab, store: Store) async -> Bool {
        guard tab.agent == .antigravity, let session = tab.sessionID, let url = store.sessionIndex(for: tab.agent).url(ofSession: session), let read = tab.agent.harness.readApproval,
              await Task.detached(operation: { read(url) }).value != nil, lastApprovalPress.timeIntervalSinceNow < -5
        else { return false }

        lastApprovalPress = .now
        tab.terminal.sendKey(TerminalKeyPress(.digit1))
        return true
    }

    private static func delegatePrompt(to child: Agent) -> String {
        let isolation = UserDefaults.standard.string(forKey: "snapshotDelegateLiveIsolation").map { #", isolation "\#($0)""# } ?? ""
        return #"Call the delegate_task tool from the berth MCP server now with harness "\#(child.rawValue)", model "\#(childModel(for: child))"\#(isolation), title "pong" and prompt "Reply with only the word PONG". Do not call any other tool and do not wait for the delegate: end your turn right after delegate_task returns. When a message about the delegated task arrives, reply with only the word RECEIVED."#
    }

    private static func idle(_ session: String, store: Store) -> Bool {
        store.refreshLive()
        return store.liveBySession[session]?.controlState == "idle"
    }

    private static func environment(for tab: Tab.ID, store: Store) -> [String: String] {
        store.control.environment(for: tab).merging(["PATH": "/usr/bin:/bin"]) { current, _ in current }
    }

    private static func leftovers(of child: Tab.ID, session: String?, store: Store) -> String {
        var found: [String] = []
        if store.tabs.contains(where: { $0.id == child }) { found.append("tab") }
        if store.parentClaims[child] != nil { found.append("parentClaim") }
        if let session, store.parentLinks[session] != nil { found.append("parentLink") }
        if let session, store.pendingChildJoins.contains(session) { found.append("pendingJoin") }
        return found.isEmpty ? "none" : found.joined(separator: ",")
    }

    private static func teardown(_ store: Store) -> Never {
        for tab in store.tabs { store.close(tab.id) }
        ProcessAncestry.hangUpDescendants()
        exit(0)
    }

    static func captureDelegateLive(route: String, store: Store, window: NSWindow, output: URL) async -> Never {
        let folder = UserDefaults.standard.string(forKey: "snapshotDelegateLiveFolder") ?? ""
        guard !folder.isEmpty, FileManager.default.fileExists(atPath: folder), UserDefaults.standard.bool(forKey: ControlService.enabledKey), ControlService.isIsolated, Store.isEnabled(.codex), Store.isEnabled(.antigravity) else {
            fail("-snapshotDelegateLive pair:<agent>><agent>|resume|user-stop|wake|timeout|cancel|takeover|limit|depth needs -snapshotDelegateLiveFolder, -controlEnabled YES, -snapshotControlDirectory, -codexEnabled YES and -antigravityEnabled YES")
        }

        store.control.update()
        if route == "question" { await runQuestion(folder: folder, store: store, window: window, output: output) }
        let parts = route.split(separator: ":").map(String.init)
        if parts.first == "pair", parts.count == 2 {
            let agents = parts[1].split(separator: ">").compactMap { Agent(rawValue: String($0)) }
            guard agents.count == 2 else { fail("pair needs <parent>><child>") }

            await runPair(parent: agents[0], child: agents[1], folder: folder, store: store)
        }
        await runScenario(route, folder: folder, store: store)
    }

    private static func runPair(parent agent: Agent, child agentChild: Agent, folder: String, store: Store) async -> Never {
        let label = "\(agent.rawValue)>\(agentChild.rawValue)"
        guard let parent = await startParent(agent, folder: folder, store: store, first: delegatePrompt(to: agentChild)) else { fail("the \(agent.name) parent never started") }

        var approvals = 0
        let called = await eventually(240) {
            if let tab = store.tabs.first(where: { $0.id == parent.id }), await approvePending(tab, store: store) { approvals += 1 }
            return store.control.delegates.contains { $0.value.parent == parent.id }
        }
        print("delegate-live INFO parent tool approvals pressed \(approvals)")
        report("\(label) parent called delegate_task", called != nil, called.map { "after \(Int($0)) s" } ?? "never, parent state \(store.liveBySession[parent.session]?.controlState ?? "unknown")")
        guard let childID = store.control.delegates.first(where: { $0.value.parent == parent.id })?.key, let child = store.tabs.first(where: { $0.id == childID }) else { teardown(store) }

        report("\(label) child opened in the background", child.agent == agentChild && store.selectedTabID == parent.id, "agent \(child.agent.rawValue), selected parent \(store.selectedTabID == parent.id)")
        if agentChild == .codex || agentChild == .antigravity {
            let started = await eventually(90) { store.tabs.first { $0.id == childID }?.sessionID != nil }
            report("\(label) child started without a key press", started != nil, started.map { "after \(Int($0)) s" } ?? "still unclaimed after 90 s")
            let settings = FileManager.default.homeDirectoryForCurrentUser.appending(path: agentChild == .codex ? ".codex/config.toml" : ".gemini/antigravity-cli/settings.json")
            let saved = (try? String(contentsOf: settings, encoding: .utf8)) ?? ""
            report("\(label) child left \(agentChild.name)'s saved trust list alone", !saved.contains(URL(filePath: folder).lastPathComponent))
        }
        let woke = await eventually(300) { await receivedWake(store.tabs.first { $0.id == parent.id } ?? child, store: store) }
        let record = store.control.delegates[childID]
        print("delegate-live INFO child terminal title \(store.tabs.first { $0.id == childID }?.terminal.title ?? "closed"), session \(store.tabs.first { $0.id == childID }?.sessionID ?? "none")")
        report("\(label) child settled with a summary", record?.lastStatus == .idle && record?.lastSummary?.contains("PONG") == true, "status \(record?.lastStatus.rawValue ?? "none"), summary length \(record?.lastSummary?.count ?? 0)")
        report("\(label) wake started a parent turn", woke != nil, woke.map { "after \(Int($0)) s" } ?? "never, parent state \(store.liveBySession[parent.session]?.controlState ?? "unknown")")
        let answered = await eventually(120) {
            guard idle(parent.session, store: store) else { return false }

            return await turns(of: store.tabs.first { $0.id == parent.id } ?? child, store: store).last?.reply.isEmpty == false
        }
        report("\(label) parent answered the wake", answered != nil)
        await reportChannel("\(label) result", parent: parent.id, expected: 1, store: store)
        let childSession = await eventually(60) { store.tabs.first { $0.id == childID }?.sessionID != nil } != nil ? store.tabs.first { $0.id == childID }?.sessionID : nil
        let nested = await eventually(60) { childSession.map { store.parentLinks[$0] == parent.session && store.task(containing: $0)?.id == store.task(containing: parent.session)?.id && store.task(containing: $0) != nil } == true }
        report("\(label) nested under the parent and in its task", nested != nil, "parentLink \(childSession.flatMap { store.parentLinks[$0] } == parent.session)")
        store.close(childID)
        try? await Task.sleep(for: .seconds(2))
        report("\(label) child's link survives closing the child", childSession.map { store.parentLinks[$0] == parent.session } == true)
        store.close(parent.id)
        try? await Task.sleep(for: .seconds(2))
        report("\(label) no leftover tabs", !store.tabs.contains { $0.id == childID || $0.id == parent.id } && store.parentClaims[childID] == nil)
        teardown(store)
    }

    private static func runQuestion(folder: String, store: Store, window: NSWindow, output: URL) async -> Never {
        window.setContentSize(NSSize(width: 1100, height: 900))
        let cases = [
            ("question", options(for: .claude), "Call the AskUserQuestion tool now (from a REPL script if you have the REPL tool) with one question, Pick a fruit, and exactly two options, Apple and Pear. Call no other tool. When the answer arrives, reply with only the picked option."),
            ("plan", LaunchOptions(model: "haiku", startsInPlan: true), "Call the ExitPlanMode tool now with the plan Create probe.txt. Call no other tool."),
            ("permission", options(for: .claude), "Run the Bash command touch probe.txt now. Call no other tool."),
        ]
        for (name, launch, prompt) in cases {
            let settings = UserDefaults.standard.string(forKey: "snapshotDelegateLiveSettings")
            let started = if let settings { startWithSettings(settings, folder: folder, prompt: prompt, options: launch, store: store) } else { await startParent(.claude, folder: folder, store: store, first: prompt, options: launch) }
            guard let parent = started else {
                report("\(name) session started", false)
                continue
            }

            var live = await waitingRecord(parent.session, after: nil, store: store)
            await describeWait(name, live: live, store: store)
            let url = store.sessionIndex(for: .claude).url(ofSession: parent.session)
            let entries = await Task.detached { url.flatMap { Agent.claude.harness.readTranscript?($0, nil, [])?.entries } ?? [] }.value
            if name == "plan", Turn.turns(from: entries).last?.openCall?.use.name == "REPL" {
                store.conversationModels[parent.id]?.answer(.digit1, waitingFor: live?.waitingFor, since: live?.statusUpdatedAt)
                live = await waitingRecord(parent.session, after: live?.statusUpdatedAt, store: store)
                await describeWait("plan after allowing the script", live: live, store: store)
            }
            try? await Task.sleep(for: .seconds(ConversationFallback.detailGrace + 2))
            let current = store.liveBySession[parent.session]
            let approval = store.conversationModels[parent.id]?.approval(for: current, harness: .claude)
            let kind = switch approval {
            case .question, .questions: "question"
            case .plan: "plan"
            case let .permission(tool, _, _, _)? where tool == "Bash": "permission"
            default: "other"
            }
            let shown = store.selectedShowsConversation && !store.conversationSuspended.contains(parent.id) && kind == name
            report("\(name) card in the Conversation", shown, "approval \(approval.map { "\($0)".prefix(50) } ?? "none"), suspended \(store.conversationSuspended.contains(parent.id))")
            if let image = image(of: window) { try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: output.path + ".\(name).png")) }
            let probeFile = URL(filePath: folder).appending(path: "probe.txt")
            if name == "permission", shown {
                try? FileManager.default.removeItem(at: probeFile)
                store.conversationModels[parent.id]?.answer(.digit1, waitingFor: current?.waitingFor, since: current?.statusUpdatedAt)
                let created = await eventually(60) { FileManager.default.fileExists(atPath: probeFile.path) }
                report("permission allow ran the command", created != nil, created.map { "after \(Int($0)) s" } ?? "no probe.txt")
            }
            if name == "question", shown {
                store.conversationModels[parent.id]?.answer(.digit1, waitingFor: current?.waitingFor, since: current?.statusUpdatedAt)
                let answered = await eventually(120) {
                    let entries = await Task.detached { url.flatMap { Agent.claude.harness.readTranscript?($0, nil, [])?.entries } ?? [] }.value
                    guard let ask = entries.lastIndex(where: { $0.kind == .toolUse && $0.name == "AskUserQuestion" }) else { return false }

                    return entries[ask...].contains { $0.kind != .toolUse && $0.text.contains("Apple") }
                }
                report("question answer reached Claude", answered != nil, answered.map { "after \(Int($0)) s" } ?? "state \(store.liveBySession[parent.session]?.controlState ?? "unknown")")
            }
            store.close(parent.id)
            try? await Task.sleep(for: .seconds(2))
        }
        teardown(store)
    }

    private static func startWithSettings(_ settings: String, folder: String, prompt: String, options launch: LaunchOptions, store: Store) -> Parent? {
        let session = UUID().uuidString.lowercased()
        store.openShell(cwd: folder, command: "/bin/zsh -ilc 'claude --session-id \(session) --model haiku --settings \(settings)\(launch.startsInPlan ? " --permission-mode plan" : "") \"\(prompt)\"'")
        guard let id = store.selectedTabID else { return nil }

        store.tabs.replaceAll(store.tabs.map { $0.id == id ? Tab(id: id, kind: .claude, cwd: folder, sessionID: session, agent: .claude, terminal: $0.terminal) : $0 })
        AppAction.showConversation.perform(on: store)
        return Parent(id: id, session: session)
    }

    private static func waitingRecord(_ session: String, after since: Double?, store: Store) async -> LiveSession? {
        _ = await eventually(180) {
            store.refreshLive()
            return store.liveBySession[session].map { $0.status == "waiting" && $0.statusUpdatedAt != since } == true
        }
        return store.liveBySession[session]
    }

    private static func describeWait(_ name: String, live: LiveSession?, store: Store) async {
        let url = live.flatMap { store.sessionIndex(for: .claude).url(ofSession: $0.sessionId) }
        let entries = await Task.detached { url.flatMap { Agent.claude.harness.readTranscript?($0, nil, [])?.entries } ?? [] }.value
        let lastUse = entries.last { $0.kind == .toolUse }
        let answered = entries.contains { $0.kind == .toolResult && $0.toolID == lastUse?.toolID }
        let record = live.flatMap { try? Data(contentsOf: FileManager.default.homeDirectoryForCurrentUser.appending(path: ".claude/sessions/\($0.pid).json")) }
        let keys = record.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }?.keys.sorted() ?? []
        print("delegate-live INFO \(name) status \(live?.status ?? "none") waitingFor \(live?.waitingFor.map { "\"\($0)\"" } ?? "none"), open call \(Turn.turns(from: entries).last?.openCall?.use.name ?? "none"), last call \(lastUse?.name ?? "none") answered \(answered), session keys \(keys)")
    }

    private static let featureFlagsOn = UserDefaults.standard.bool(forKey: "snapshotDelegateLiveFeatureFlags")
    private static let channelsOn = UserDefaults.standard.bool(forKey: ControlService.channelsKey)

    private static func runScenario(_ name: String, folder: String, store: Store) async -> Never {
        if name == "resume" || name == "user-stop" {
            let commands = name == "resume" ? #""Bash(sleep 30)""# : #""Bash(sleep 45)" "Bash(touch delegate-stop-probe)""#
            launchCommandOverride = ClaudeLaunch.command(.new, LaunchOptions(model: "haiku", berthMCP: true, berthChannels: channelsOn))
                .replacing("claude --session-id", with: "CLAUDE_CODE_EXPERIMENTAL_CODE_MODE=0 claude --session-id")
                .replacing(#""mcp__berth__*""#, with: #""mcp__berth__*" \#(commands)"#)
        }
        let parentAgent = UserDefaults.standard.string(forKey: "snapshotDelegateLiveParent").flatMap(Agent.init(rawValue:)) ?? .claude
        let codeMode = UserDefaults.standard.bool(forKey: "snapshotDelegateLiveCodeMode")
        if name == "wake", parentAgent == .claude, !codeMode {
            launchCommandOverride = ClaudeLaunch.command(.new, LaunchOptions(model: "haiku", berthMCP: true, berthChannels: channelsOn))
                .replacing("claude --session-id", with: "CLAUDE_CODE_EXPERIMENTAL_CODE_MODE=0 claude --session-id")
                .replacing(#""mcp__berth__*""#, with: #""mcp__berth__*" "Bash(sleep 25)""#)
        }
        if featureFlagsOn { launchCommandOverride = launchCommandOverride?.replacing("claude --session-id", with: "env -u DO_NOT_TRACK -u DISABLE_TELEMETRY -u CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC claude --session-id") }
        let prompt = if name == "wake", codeMode {
            "Call the REPL tool once with the code await new Promise(done => setTimeout(done, 100000)) and timeout 150000, then call Poll until that script has finished. Call no other tool. Then reply with only DONE. Do not reply to anything else until the script has finished."
        } else if name == "wake" {
            "Run the shell command sleep 25 four times, one call after another, each in the foreground. Run nothing else. Then reply with only DONE. Do not reply to anything else until all four have finished."
        } else if name == "resume" || name == "user-stop" {
            "Reply OK now. For any later Berth delegate result, reply with only RECEIVED. Do not call any tools."
        } else {
            "Reply with only the word ok"
        }
        guard let parent = await startParent(parentAgent, folder: folder, store: store, first: prompt) else { fail("the \(parentAgent.name) parent never started") }

        let env = environment(for: parent.id, store: store)
        let model = childModel(for: .claude)
        let pong = #""prompt":"Reply with only the word PONG","harness":"claude","model":"\#(model)""#
        switch name {
        case "resume":
            await runResume(parent: parent, store: store, environment: env)

        case "user-stop":
            await runUserStop(parent: parent, store: store, environment: env)

        case "takeover":
            store.submittingSessions.insert(parent.session)
            let quick = await mcpCall("delegate_task", "{\(pong)}", environment: env)
            guard let quickID = delegated(quick.text)?.delegateId, let done = store.tabs.first(where: { ControlService.shortID($0.id) == quickID }), let doneSession = done.sessionID else { fail("queued delegate never started") }

            let queued = await eventually(120) { store.control.wakeQueues[parent.id]?.first?.child == done.id }
            report("finished delegate stays read-only", queued != nil && store.delegateParent(of: done.id)?.id == parent.id, "status \(store.control.delegates[done.id]?.lastStatus.rawValue ?? "missing")")
            store.control.takeOver(done.id)

            let started = await mcpCall("delegate_task", #"{"prompt":"Output the integers 1 to 200, one per line, nothing else.","harness":"claude","model":"\#(model)"}"#, environment: env)
            guard let id = delegated(started.text)?.delegateId, let child = store.tabs.first(where: { ControlService.shortID($0.id) == id }), let session = child.sessionID else { fail("takeover delegate never started") }

            let working = await eventually(120) { store.refreshLive(); return store.liveBySession[session]?.status == "busy" }
            report("working delegate is read-only", working != nil && store.delegateParent(of: child.id)?.id == parent.id)
            store.control.takeOver(child.id)
            report("takeover leaves the turn running", store.liveBySession[session]?.status == "busy" && store.delegateParent(of: child.id) == nil && store.parentLinks[session] == parent.session && store.takenOverSessionIDs.contains(session) && store.control.openedBy[child.id] == nil && store.control.delegateWatchers[child.id] == nil)
            let args = #"{"delegateId":"\#(id)"}"#
            for tool in ["delegate_send", "delegate_wait", "delegate_cancel"] {
                let reply = await mcpCall(tool, tool == "delegate_send" ? #"{"delegateId":"\#(id)","text":"Reply with PONG"}"# : args, environment: env)
                report("\(tool) refused", reply.isError && reply.text.contains(DelegatePolicy.takeoverNote))
            }
            let status = await mcpCall("delegate_status", args, environment: env)
            report("delegate_status reports takeover", delegated(status.text)?.status == DelegateStatus.takenOver.rawValue)
            store.submittingSessions.remove(parent.session)
            let woke = await eventually(120) {
                guard let tab = store.tabs.first(where: { $0.id == parent.id }) else { return false }

                let results = await turns(of: tab, store: store).flatMap { DelegatePolicy.results(in: $0.prompt ?? "") }
                return results.map(\.delegateId) == [quickID, quickID, id] && results.first?.summary?.contains("PONG") == true && results.suffix(2).allSatisfy { $0.note == DelegatePolicy.takeoverNote }
            }
            report("parent received the queued result and both takeovers", woke != nil)
            let finished = await eventually(120) { idle(session, store: store) }
            store.unload([parent.id])
            report("both children stayed open and unarchived", finished != nil && store.tab(forSession: parent.session) == nil && store.tab(forSession: session)?.id == child.id && store.tab(forSession: doneSession)?.id == done.id && !store.archivedSessions.contains { $0.id == session || $0.id == doneSession })

        case "wake":
            await report("wake parent busy", eventually(60) { store.refreshLive(); return store.liveBySession[parent.session]?.status == "busy" } != nil)
            let started = await mcpCall("delegate_task", "{\(pong)}", environment: env)
            report("wake delegate started", !started.isError, "id \(delegated(started.text)?.delegateId ?? "none")")
            let parentTab = store.tabs.first { $0.id == parent.id }!
            let childID = store.control.delegates.first { $0.value.parent == parent.id }?.key
            await report("wake child finished during the parent's turn", eventually(120) { childID.map { store.control.delegates[$0]?.reportedStatus == .idle } == true } != nil, "parent status \(store.liveBySession[parent.session]?.status ?? "none")")
            let reached = await eventually(300) { await receivedWake(parentTab, store: store) }
            report("wake reached the busy parent within 40 s", reached.map { $0 < 40 } == true, reached.map { "after \(Int($0)) s" } ?? "never")
            _ = await eventually(240) { idle(parent.session, store: store) }
            try? await Task.sleep(for: .seconds(5))
            let results = await turns(of: parentTab, store: store).flatMap { DelegatePolicy.results(in: $0.prompt ?? "") }
            report("wake delivered once", results.count == 1 && store.control.wakeQueues[parent.id] == nil, "\(results.count) results")
            await reportChannel("wake result", parent: parent.id, expected: 1, store: store)

        case "timeout", "slowstart":
            let waited = await mcpCall("delegate_task", #"{\#(pong),"mode":"wait","timeoutSec":\#(name == "timeout" ? 3 : 30)}"#, environment: env)
            let status = delegated(waited.text)?.status ?? "none"
            let id = delegated(waited.text)?.delegateId
            let child = store.control.delegates.first { $0.value.parent == parent.id }
            report("timeout wait returned still running", !waited.isError && (status == "starting" || status == "working"), "status \(status)")
            report("timeout did not cancel the child", child != nil && child?.value.isCancelled == false && store.tabs.contains { $0.id == child?.key }, "id \(id ?? "none")")
            let woke = await eventually(300) { await receivedWake(store.tabs.first { $0.id == parent.id }!, store: store) }
            report("timeout child finished and woke the parent", woke != nil && child.map { store.control.delegates[$0.key]?.lastStatus == .idle } == true, woke.map { "after \(Int($0)) s" } ?? "never")

        case "cancel":
            let tasksBefore = store.tasks
            let linksBefore = store.parentLinks
            let started = await mcpCall("delegate_task", "{\(pong)}", environment: env)
            guard let id = delegated(started.text)?.delegateId, let childID = store.control.delegates.first(where: { $0.value.parent == parent.id })?.key else { report("cancel delegate started", false, started.text); teardown(store) }

            let childSession = store.tabs.first { $0.id == childID }?.sessionID
            let immediate = await mcpCall("delegate_cancel", #"{"delegateId":"\#(id)"}"#, environment: env)
            report("immediate cancel", delegated(immediate.text)?.status == "cancelled", "status \(delegated(immediate.text)?.status ?? "none")")
            report("immediate cancel leaves nothing behind", leftovers(of: childID, session: childSession, store: store) == "none" && store.tasks == tasksBefore && store.parentLinks == linksBefore, "leftovers \(leftovers(of: childID, session: childSession, store: store)), tasks unchanged \(store.tasks == tasksBefore), parent links unchanged \(store.parentLinks == linksBefore)")
            let working = await mcpCall("delegate_task", #"{"prompt":"Output the integers 1 to 3000, one per line, nothing else.","harness":"claude","model":"\#(model)"}"#, environment: env)
            guard let second = delegated(working.text)?.delegateId, let secondID = store.control.delegates.first(where: { $0.value.parent == parent.id && !$0.value.isCancelled })?.key else { report("cancel second delegate started", false, working.text); teardown(store) }

            await report("second delegate working", eventually(120) { store.refreshLive(); return store.tabs.first { $0.id == secondID }?.sessionID.flatMap { store.liveBySession[$0]?.status } == "busy" } != nil)
            let turnsBefore = await turns(of: store.tabs.first { $0.id == parent.id }!, store: store).count
            let cancelled = await mcpCall("delegate_cancel", #"{"delegateId":"\#(second)"}"#, environment: env)
            report("mid-work cancel", delegated(cancelled.text)?.status == "cancelled" && !store.tabs.contains { $0.id == secondID }, "status \(delegated(cancelled.text)?.status ?? "none"), tab closed \(!store.tabs.contains { $0.id == secondID })")
            try? await Task.sleep(for: .seconds(20))
            let turnsAfter = await turns(of: store.tabs.first { $0.id == parent.id }!, store: store).count
            report("cancelled delegates send no wake", turnsAfter == turnsBefore && store.control.wakeQueues[parent.id] == nil, "parent turns \(turnsBefore) then \(turnsAfter)")
            report("cancelled delegates leave no pending links", store.parentClaims.isEmpty && store.pendingChildJoins.isEmpty, "claims \(store.parentClaims.count), joins \(store.pendingChildJoins.count)")

        case "depth":
            let quick = #""prompt":"Reply with only the word ok","harness":"claude","model":"\#(model)""#
            var caller = parent.id
            var started: [String] = []
            for level in 1...3 {
                let reply = await mcpCall("delegate_task", "{\(quick)}", environment: environment(for: caller, store: store))
                guard level < 3 else {
                    report("depth third level refused", reply.isError && reply.text.contains("levels deep"), "isError \(reply.isError), refused text \(reply.text.contains("levels deep"))")
                    break
                }
                guard let id = delegated(reply.text)?.delegateId, let next = store.control.delegates.first(where: { $0.value.parent == caller })?.key else {
                    report("depth level \(level) started", false, reply.text)
                    break
                }

                started.append(id)
                report("depth level \(level) started", true, "depth \(store.tabs.first { $0.id == next }.map { store.delegationChain(of: $0).count - 1 } ?? -1)")
                caller = next
                try? await Task.sleep(for: .seconds(15))
            }
            report("depth two levels nested", started.count == 2, "\(started.count) started")
            for tab in store.tabs where tab.id != parent.id { store.close(tab.id) }

        case "limit":
            var ids: [String] = []
            for index in 1...4 {
                let started = await mcpCall("delegate_task", #"{"prompt":"Output the integers 1 to 3000, one per line, nothing else.","harness":"claude","model":"\#(model)","title":"busy\#(index)"}"#, environment: env)
                if let id = delegated(started.text)?.delegateId { ids.append(id) } else { report("limit child \(index) started", false, started.text) }
            }
            report("limit four children running", ids.count == 4, "\(ids.count) started")
            let fifth = await mcpCall("delegate_task", #"{"prompt":"Reply with only the word PONG","harness":"claude","model":"\#(model)"}"#, environment: env)
            report("limit fifth child refused", fifth.isError && fifth.text.contains("at most 4"), "isError \(fifth.isError), refused text \(fifth.text.contains("at most 4"))")
            let listed = await mcpCall("delegate_list", "{}", environment: env)
            report("limit list shows four", listed.text.components(separatedBy: "delegateId").count == 5, "\(listed.text.components(separatedBy: "delegateId").count - 1) listed")
            for id in ids { _ = await mcpCall("delegate_cancel", #"{"delegateId":"\#(id)"}"#, environment: env) }
            try? await Task.sleep(for: .seconds(3))
            report("limit all cancelled and closed", store.tabs.allSatisfy { $0.id == parent.id }, "\(store.tabs.count - 1) child tabs left")

        default:
            fail("unknown -snapshotDelegateLive route \(name)")
        }
        teardown(store)
    }

    private static func runResume(parent: Parent, store: Store, environment: [String: String]) async {
        let started = await mcpCall("delegate_task", #"{"title":"Background sleep","prompt":"Run Bash with command sleep 30 and run_in_background true. Once it starts, immediately end your turn with exactly WAITING. Do not poll or call any other tool. When Claude Code automatically notifies you that the background Bash task has completed, reply with exactly PONG.","harness":"claude","model":"haiku"}"#, environment: environment)
        guard let id = delegated(started.text)?.delegateId, let child = store.tabs.first(where: { ControlService.shortID($0.id) == id }), let parentTab = store.tabs.first(where: { $0.id == parent.id }) else { fail("resume delegate never started") }

        let background = await eventually(75) {
            guard let session = store.tabs.first(where: { $0.id == child.id })?.sessionID, idle(session, store: store) else { return false }

            return await turns(of: child, store: store).last?.reply.contains("WAITING") == true
        }
        let status = await mcpCall("delegate_status", #"{"delegateId":"\#(id)"}"#, environment: environment)
        let early = await turns(of: parentTab, store: store).flatMap { DelegatePolicy.results(in: $0.prompt ?? "") }.filter { $0.delegateId == id }
        report("idle child with a running background shell still reads as working", background != nil && delegated(status.text)?.status == DelegateStatus.working.rawValue, "status \(delegated(status.text)?.status ?? "none")")
        report("parent got no result while the background shell ran", early.isEmpty, "\(early.count) results")
        let resumed = await eventually(75) {
            guard let tab = store.tabs.first(where: { $0.id == child.id }), let session = tab.sessionID, idle(session, store: store) else { return false }

            return await turns(of: tab, store: store).last?.reply.hasSuffix("PONG") == true
        }
        report("child resumed on its own and answered PONG", resumed != nil)
        _ = await eventually(30) {
            await turns(of: parentTab, store: store).flatMap { DelegatePolicy.results(in: $0.prompt ?? "") }.contains { $0.delegateId == id && $0.summary?.hasSuffix("PONG") == true }
        }
        try? await Task.sleep(for: .seconds(5))
        let results = await turns(of: parentTab, store: store).flatMap { DelegatePolicy.results(in: $0.prompt ?? "") }.filter { $0.delegateId == id }
        report("parent received one settled result", results.count == 1 && results.first?.summary?.hasSuffix("PONG") == true && results.first?.note?.contains("background work") != true, "\(results.count) results")
        await reportChannel("resume result", parent: parent.id, expected: 1, store: store)

        let changed = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking {
            _ = store.delegateStates[child.id]
        } onChange: {
            changed.withLock { $0 = true }
        }
        try? await Task.sleep(for: .seconds(4))
        report("idle watcher left observed delegate state untouched for 4 s", !changed.withLock { $0 })
    }

    private static func runUserStop(parent: Parent, store: Store, environment: [String: String]) async {
        guard let parentTab = store.tabs.first(where: { $0.id == parent.id }) else { fail("stop parent closed") }

        let longPrompt = "Say PARTIAL in a short text message, then use Bash to run sleep 45 in the foreground. Do not run it in the background."
        let stoppedPrompt = "Use Bash to run touch delegate-stop-probe first. " + longPrompt
        let stoppedFile = URL(filePath: parentTab.folder).appending(path: "delegate-stop-probe")
        var notices: [String: String] = [:]
        var silent: [String: String] = [:]
        store.submittingSessions.insert(parent.session)
        for action in ["stop", "close", "interrupt", "delegate_cancel", "stopChildren"] {
            let first = action == "stop" ? "Reply with only READY" : longPrompt
            let request = #"{"title":"\#(action) probe","prompt":"\#(first)","harness":"claude","model":"haiku"}"#
            let response = await mcpCall("delegate_task", request, environment: environment)
            guard let id = delegated(response.text)?.delegateId, let tab = store.tabs.first(where: { ControlService.shortID($0.id) == id }), let session = tab.sessionID else { fail("\(action) delegate never started") }

            let reference = #"{"delegateId":"\#(id)"}"#
            if action == "stop" {
                let queued = await eventually(60) { store.control.wakeQueues[parent.id]?.first?.child == tab.id }
                report("earlier READY result queued before Stop", queued != nil)
                let followUp = await mcpCall("delegate_send", #"{"delegateId":"\#(id)","text":"\#(stoppedPrompt)"}"#, environment: environment)
                report("delegate_send started the next turn", !followUp.isError)
            }
            let working = await eventually(65) {
                guard store.liveBySession[session]?.activity == .working else { return false }

                return await turns(of: tab, store: store).last?.reply.contains("PARTIAL") == true
            }
            guard working != nil else { fail("\(action) delegate did not start its foreground work") }

            if action == "stop" {
                store.stopDelegate(tab.id)
            } else if action == "close" {
                store.close(tab.id)
            } else if action == "interrupt" {
                if case .refused = store.interrupt(session) { fail("delegate interrupt was refused") }
            } else if action == "stopChildren" {
                store.stopChildren(of: parent.session)
                silent[id] = action
            } else {
                let cancelled = await mcpCall("delegate_cancel", reference, environment: environment)
                report("delegate_cancel returns Cancelled", delegated(cancelled.text)?.status == DelegateStatus.cancelled.rawValue)
                silent[id] = action
            }
            let keepsTab = action == "interrupt" || action == "stopChildren"
            let settled = await eventually(20) {
                if action == "interrupt" {
                    return store.liveBySession[session]?.controlState == "idle" && store.control.wakeQueues[parent.id]?.contains { $0.child == tab.id } == true
                }
                if action == "stopChildren" {
                    return store.liveBySession[session]?.controlState == "idle" && store.control.delegateWatchers[tab.id] == nil
                }

                return store.tab(forSession: session) == nil && store.archivedSessions.contains { $0.id == session }
            }
            let open = store.tab(forSession: session) != nil
            let archived = store.archivedSessions.contains { $0.id == session }
            report("\(action) leaves the right tab and Done state", settled != nil && open == keepsTab && archived != keepsTab, "open \(open), Done \(archived)")
            if action == "stop" {
                let transcript = await turns(of: tab, store: store)
                report("Stop keeps the changed file and transcript", FileManager.default.fileExists(atPath: stoppedFile.path) && !transcript.isEmpty)
            }
            if action == "interrupt" { report("interrupt leaves the watcher running", store.control.delegateWatchers[tab.id] != nil) }
            if silent[id] == nil { notices[id] = action }
        }
        store.submittingSessions.remove(parent.session)
        _ = await eventually(60) {
            await turns(of: parentTab, store: store).flatMap { DelegatePolicy.results(in: $0.prompt ?? "") }.count >= 4
        }
        try? await Task.sleep(for: .seconds(5))
        let results = await turns(of: parentTab, store: store).flatMap { DelegatePolicy.results(in: $0.prompt ?? "") }
        let stopID = notices.first { $0.value == "stop" }?.key
        report("parent received earlier READY before Stop", results.filter { $0.delegateId == stopID }.map(\.status) == [.idle, .cancelled] && results.first?.summary == "READY")
        for (id, action) in notices.sorted(by: { $0.value < $1.value }) {
            let received = results.filter { $0.delegateId == id && $0.status == .cancelled }
            let note = action == "interrupt" ? DelegatePolicy.userInterruptedNote : DelegatePolicy.userStoppedNote
            report("\(action) sent one Cancelled notice with the last reply", received.count == 1 && received.first?.note == note && received.first?.summary?.contains("PARTIAL") == true, "\(received.count) notices")
        }
        for (id, action) in silent.sorted(by: { $0.value < $1.value }) {
            report("\(action) sent no notice", !results.contains { $0.delegateId == id })
        }
    }
}
#endif
