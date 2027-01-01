@testable import BerthCore
import Foundation
import Testing

struct ConversationApprovalTests {
    private func call(_ name: String, input: String, command: String? = nil, filePath: String? = nil, oldText: String? = nil, newText: String? = nil) -> ToolCall {
        ToolCall(use: RemoteEntry(id: "u", kind: .toolUse, text: input, name: name, command: command, filePath: filePath, oldText: oldText, newText: newText), result: nil)
    }

    private func live(_ json: String) throws -> LiveSession {
        try JSONDecoder().decode(LiveSession.self, from: Data(json.utf8))
    }

    @Test func unknownWaitingForNeedsTheTerminal() {
        #expect(PendingApproval.resolve(waitingFor: "dialog", call: call("Bash", input: "{}", command: "ls")) == .unrepresentable(reason: "waitingFor dialog"))
        #expect(PendingApproval.resolve(waitingFor: nil, call: nil) == .unrepresentable(reason: "waitingFor none"))
    }

    @Test func permissionWithoutACallYetIsLoading() {
        #expect(PendingApproval.resolve(waitingFor: "permission prompt", call: nil) == .loading)
    }

    @Test func questionsAndPlansResolveForEveryInputReason() {
        let question = call("AskUserQuestion", input: #"{"questions":[{"question":"Which?","options":[{"label":"A"},{"label":"B"}]}]}"#)
        let plan = call("ExitPlanMode", input: #"{"plan":"Ship it"}"#)
        for reason in ["permission prompt", "input needed"] {
            #expect(PendingApproval.resolve(waitingFor: reason, call: question) == .question("Which?", [.init(label: "A", detail: nil), .init(label: "B", detail: nil)]))
            #expect(PendingApproval.resolve(waitingFor: reason, call: plan) == .plan("Ship it"))
        }
    }

    @Test func aStartQuestionIsNeverTheOldOpenCall() {
        for call in [call("ExitPlanMode", input: #"{"plan":"Ship it"}"#), call("Bash", input: "{}", command: "ls")] {
            #expect(PendingApproval.resolve(waitingFor: WaitingReason.startQuestion, call: call) == .loading)
        }
    }

    @Test func otherToolsStillNeedAPermissionPrompt() {
        #expect(PendingApproval.resolve(waitingFor: "input needed", call: call("Bash", input: "{}", command: "ls")) == .unrepresentable(reason: "waitingFor input needed for Bash"))
        #expect(PendingApproval.resolve(waitingFor: "input needed", call: nil) == .loading)
        #expect(PendingApproval.resolve(waitingFor: "dialog open", call: call("AskUserQuestion", input: "{}")) == .unrepresentable(reason: "waitingFor dialog open"))
    }

    @Test func commandAndEditTargets() {
        #expect(PendingApproval.resolve(waitingFor: "permission prompt", call: call("Bash", input: "{}", command: "rm -rf build")) == .permission(tool: "Bash", target: "rm -rf build", detail: nil, edit: nil))
        let edit = PendingApproval.resolve(waitingFor: "permission prompt", call: call("Edit", input: "{}", filePath: "/a.swift", oldText: "x", newText: "y"))
        #expect(edit == .permission(tool: "Edit", target: "/a.swift", detail: nil, edit: .init(old: "x", new: "y")))
    }

    @Test func singleChoiceQuestionMapsToOptions() {
        let input = #"{"questions":[{"question":"Which?","options":[{"label":"A","description":"first"},{"label":"B"}]}]}"#
        #expect(PendingApproval.resolve(waitingFor: "permission prompt", call: call("AskUserQuestion", input: input)) == .question("Which?", [.init(label: "A", detail: "first"), .init(label: "B", detail: nil)]))
    }

    @Test func multiSelectAndManyQuestionsBecomeAQuestionSet() throws {
        let multi = #"{"questions":[{"question":"Which?","multiSelect":true,"options":[{"label":"A"}]}]}"#
        let two = #"{"questions":[{"question":"1","options":[{"label":"A"}]},{"question":"2","multiSelect":true,"options":[{"label":"B"},{"label":"C"}]}]}"#
        guard case let .questions(single) = PendingApproval.resolve(waitingFor: "permission prompt", call: call("AskUserQuestion", input: multi)),
              case let .questions(pair) = PendingApproval.resolve(waitingFor: "permission prompt", call: call("AskUserQuestion", input: two))
        else { throw CancellationError() }

        #expect(single.map(\.isMultiSelect) == [true])
        #expect(pair.map(\.text) == ["1", "2"])
        #expect(RemoteQuestion.keys(answering: pair, with: [[0], [0, 1]]) == [.digit1, .digit1, .digit2, .arrowDown, .arrowDown, .arrowDown, .enter, .enter])
    }

    @Test func unanswerableQuestionsSayWhy() {
        let none = #"{"questions":[{"question":"Which?","options":[]},{"question":"Again?","options":[{"label":"A"},{"label":"B"}]}]}"#
        #expect(PendingApproval.resolve(waitingFor: "permission prompt", call: call("AskUserQuestion", input: none)) == .unrepresentable(reason: "AskUserQuestion questions 2 options [0, 2]"))
        #expect(PendingApproval.resolve(waitingFor: "permission prompt", call: call("ExitPlanMode", input: "{}")) == .unrepresentable(reason: "ExitPlanMode without a plan"))
        #expect(PendingApproval.resolve(waitingFor: "permission prompt", call: call("Mystery", input: "")) == .unrepresentable(reason: "Mystery without a target"))
    }

    @Test func planIsTheExitPlanModeInput() {
        #expect(PendingApproval.resolve(waitingFor: "permission prompt", call: call("ExitPlanMode", input: ###"{"plan":"## Steps"}"###)) == .plan("## Steps"))
    }

    @Test func readsLongApprovalsFromTheTranscript() throws {
        let plan = String(repeating: "Review the draft.\n", count: 333) + "Review"
        let description = String(repeating: "Compare the approaches. ", count: 200)
        let oversizedPlan = String(repeating: "📋", count: 17_000)
        let fixtures: [(name: String, input: String, approval: PendingApproval)] = [
            ("ExitPlanMode", #"{"plan":"\#(plan.replacing("\n", with: #"\n"#))"}"#, .plan(plan)),
            (
                "AskUserQuestion",
                #"{"questions":[{"question":"Which draft?","options":[{"label":"A","description":"\#(description)"},{"label":"B","description":"\#(description)"}]}]}"#,
                .question("Which draft?", [.init(label: "A", detail: description), .init(label: "B", detail: description)])
            ),
            ("ExitPlanMode", #"{"plan":"\#(oversizedPlan)"}"#, .unrepresentable(reason: "ExitPlanMode without a plan")),
        ]
        let url = FileManager.default.temporaryDirectory.appending(path: "claude-approval-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }

        for fixture in fixtures {
            let line = #"{"type":"assistant","uuid":"assistant-draft","message":{"content":[{"type":"tool_use","id":"tool-draft","name":"\#(fixture.name)","input":\#(fixture.input)}]}}"#
            try (line + "\n").write(to: url, atomically: true, encoding: .utf8)

            let chunk = try #require(TranscriptTail.read(url, after: nil))
            let openCall = try #require(Turn.turns(from: chunk.entries).last?.openCall)
            #expect(openCall.use.text.utf8.count <= 64 * 1024)
            #expect(PendingApproval.resolve(waitingFor: "permission prompt", call: openCall) == fixture.approval)
        }
    }

    @Test func fallbackRules() throws {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let waiting = { (waitingFor: String, ago: Double) in try live("{\"pid\":1,\"sessionId\":\"s\",\"cwd\":\"/\",\"status\":\"waiting\",\"waitingFor\":\"\(waitingFor)\",\"statusUpdatedAt\":\(Int((now.timeIntervalSince1970 - ago) * 1000))}") }
        #expect(ConversationFallback.terminalReason(live: nil, approval: nil, tabAge: 3, detailObservedAt: nil, now: now) == nil)
        #expect(ConversationFallback.terminalReason(live: nil, approval: nil, tabAge: 11, detailObservedAt: nil, now: now) == "no live session after 10 s")
        #expect(try ConversationFallback.terminalReason(live: waiting("something else", 0), approval: .unrepresentable(reason: "why"), tabAge: 99, detailObservedAt: nil, now: now) == "why")

        let waitingSession = try waiting("permission prompt", 60)
        #expect(ConversationFallback.terminalReason(live: waitingSession, approval: .loading, tabAge: 99, detailObservedAt: nil, now: now) == nil)
        #expect(ConversationFallback.terminalReason(live: waitingSession, approval: .loading, tabAge: 99, detailObservedAt: now, now: now) == nil)
        #expect(ConversationFallback.terminalReason(live: waitingSession, approval: .loading, tabAge: 99, detailObservedAt: now.addingTimeInterval(-3.9), now: now) == nil)
        #expect(ConversationFallback.terminalReason(live: waitingSession, approval: .loading, tabAge: 99, detailObservedAt: now.addingTimeInterval(-4), now: now) == "tool call still loading after 4 s")
        #expect(ConversationFallback.terminalReason(live: waitingSession, approval: .permission(tool: "Bash", target: "ls", detail: nil, edit: nil), tabAge: 99, detailObservedAt: now.addingTimeInterval(-6), now: now) == nil)

        #expect(try ConversationFallback.canLeaveTerminal(live: waiting("x", 0)) == false)
        #expect(try ConversationFallback.canLeaveTerminal(live: live(#"{"pid":1,"sessionId":"s","cwd":"/","status":"idle"}"#)))
        #expect(ConversationFallback.canLeaveTerminal(live: nil) == false)
    }
}
