@testable import BerthCore
import Foundation
import Testing

struct HarnessTests {
    @Test func capabilitiesMatchTheAdapters() {
        #expect(Capability.allCases.allSatisfy { Harness.claude.supports($0) })
        #expect(Harness.codex.capabilities == [.conversation, .contextSize, .pullRequestLinks, .needsYou, .approvals, .backgroundTasks, .idleUnload, .worktrees, .remote, .sendsWhileWorking, .permissionModes, .attachments, .bashMode])
        #expect(Harness.antigravity.capabilities == [.conversation, .needsYou, .approvals, .idleUnload, .remote, .sendsWhileWorking, .permissionModes, .attachments, .bashMode])
    }

    @Test func launchModelsComeFromEachHarness() async {
        let claude = await Harness.claude.launchModels()
        #expect(claude.map(\.slug) == ClaudeLaunch.models)
        #expect(claude.allSatisfy { $0.efforts == ClaudeLaunch.efforts })
        #expect(AntigravityModels.parseCatalog("Fetching available models...\nfixture-neon-high\tFixture Neon (High)").map(\.slug) == ["fixture-neon-high"])
    }

    @Test func approvalKeysMatchEachHarness() {
        #expect(Harness.claude.approvalKeys == RemoteApprovalKeys(approve: .digit1, always: nil, deny: .escape))
        #expect(Harness.codex.approvalKeys == RemoteApprovalKeys(approve: .digit1, always: .digit2, deny: .digit3))
        #expect(Harness.antigravity.approvalKeys == RemoteApprovalKeys(approve: .digit1, always: .digit2, deny: .escape))
        #expect(Harness.claude.readApproval == nil)
        #expect(Harness.codex.readApproval != nil)
        #expect(Harness.antigravity.readApproval != nil)
        #expect(Harness.claude.usesTranscriptActivity)
        #expect(!Harness.codex.usesTranscriptActivity)
    }

    @Test func everyAgentHasItsHarness() {
        #expect(Agent.allCases == [.claude, .codex, .antigravity])
        #expect(Harness.all.map(\.agent) == Agent.allCases)
        #expect(Harness.all.allSatisfy { $0.agent.harness.agent == $0.agent })
        #expect(Agent.allCases.map(\.name) == ["Claude", "Codex", "Antigravity"])
        #expect(Harness.all.map(\.asset) == ["HarnessClaude", "HarnessCodex", "HarnessAntigravity"])
        #expect(Harness.all.map(\.isOptIn) == [false, true, true])
        #expect(Harness.all.map(\.liveSource) == [.sessionFiles, .tabSignals, .tabSignals])
        #expect(Harness.all.map(\.launchPromptVariable) == [nil, nil, "BERTH_PROMPT"])
    }

    @Test func launchCommandsComeFromTheDescriptor() {
        let options = LaunchOptions(model: "fixture-model", effort: "high")
        #expect(Harness.claude.command(.resume, options) == ClaudeLaunch.command(.resume, options))
        #expect(Harness.claude.command(.resume, options).contains(" --model fixture-model --effort high "))
        #expect(!Harness.claude.command(.attach, options).contains("--model"))
        #expect(Harness.claude.command(.newInWorktree, LaunchOptions()).contains(" -w "))
        #expect(Harness.codex.command(.resume, options) == CodexLaunch.command(.resume, options))
        #expect(Harness.codex.command(.attach, options) == Harness.codex.command(.resume, options))
    }

    @Test func harnessesClaimTheirOwnSessionsAfterOpening() {
        let opened = Date(timeIntervalSince1970: 100)
        let session = SessionSummary(id: "rollout", cwd: "/a", title: "t", lastActivity: opened, agent: .codex, startedAt: opened.addingTimeInterval(1))
        #expect(Harness.claude.claimsNewSession == false)
        #expect(Harness.codex.claim?(opened, "/a", [session], []).map(\.id) == "rollout")
        #expect(Harness.codex.claim?(opened, "/a", [session], ["rollout"]) == nil)
        let antigravity = SessionSummary(id: "conversation", cwd: "/a", title: "t", lastActivity: opened, agent: .antigravity, startedAt: opened)
        #expect(Harness.antigravity.claim?(opened, "/a", [session, antigravity], []).map(\.id) == "conversation")
        #expect(Harness.antigravity.claim?(opened, "/a", [session, antigravity], ["conversation"]) == nil)
    }

    @Test func adaptersReadTheirTranscriptEntries() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "harness-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let lines = [
            #"{"type":"user","uuid":"u1","message":{"role":"user","content":"hello there"}}"#,
            #"{"type":"assistant","uuid":"a1","message":{"content":[{"type":"text","text":"hi"}]}}"#,
        ]
        try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)

        let chunk = try #require(Harness.claude.readTranscript?(url, nil, []))
        #expect(chunk.entries.map(\.kind) == [.prompt, .reply])
        let codex = #"{"timestamp":"2026-01-02T10:00:00.000Z","type":"event_msg","payload":{"type":"user_message","message":"hello"}}"#
        try (codex + "\n").write(to: url, atomically: true, encoding: .utf8)
        #expect(Harness.codex.readTranscript?(url, nil, [])?.entries.map(\.text) == ["hello"])
        let antigravity = #"{"step_index":1,"type":"USER_INPUT","content":"<USER_REQUEST>hello</USER_REQUEST>"}"#
        try (antigravity + "\n").write(to: url, atomically: true, encoding: .utf8)
        #expect(Harness.antigravity.readTranscript?(url, nil, [])?.entries.map(\.text) == ["hello"])
    }

    @Test func antigravityOmitsUnsupportedAdapters() {
        let url = URL(filePath: "/tmp/fixture.jsonl")
        #expect(!Harness.antigravity.isStatusTitle("Working"))
        #expect(Harness.antigravity.readTasks == nil)
        #expect(Harness.antigravity.locateSubagent(url, url, nil, nil) == nil)
        #expect(Harness.antigravity.readSubagentTranscript(url, nil, []) == nil)
        #expect(Harness.antigravity.summaryContext != nil)
        #expect(Harness.antigravity.readyTerminalProcess == nil)
    }
}
