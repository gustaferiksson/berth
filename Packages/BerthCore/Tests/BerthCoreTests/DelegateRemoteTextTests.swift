@testable import BerthCore
import Testing

struct DelegateRemoteTextTests {
    @Test func aWorkingDelegateReadsAsOneLineWithItsLatestReply() {
        let text = DelegatePolicy.readableCard(title: "Recount the totals", harness: "Codex", model: "gpt-test", status: .working, minutes: 3, pendingQuestion: nil, latestReply: "412 rows so far\nchecking currency codes\nthird line\nfourth line")
        #expect(text == "Recount the totals · Codex gpt-test · Working · 3 min\n\n412 rows so far\nchecking currency codes\nthird line")
    }

    @Test func aWaitingDelegateShowsItsQuestionInsteadOfTheReply() {
        let text = DelegatePolicy.readableCard(title: "Check the browser", harness: "Antigravity", model: nil, status: .waiting, minutes: 0, pendingQuestion: "Allow the staging page?", latestReply: "Opened the page")
        #expect(text == "Check the browser · Antigravity · Waiting · under a minute\n\nNeeds an answer. Allow the staging page?")
    }

    @Test func aCallFromAnEarlierChunkRewritesItsResultAndItsWake() {
        let started = DelegatePolicy.wakeMessage(for: ControlDelegate(delegateId: "a1b2c3d4", status: .starting, harness: "codex", title: "Recount the totals"))
        let json = String(started.split(separator: "\n")[1])
        let use = RemoteEntry(id: "use", kind: .toolUse, text: "{}", toolID: "call_1", name: "mcp__berth__delegate_task")
        let result = RemoteEntry(id: "result", kind: .toolResult, text: json, toolID: "call_1")
        var calls = DelegateCalls()
        calls.record([use])
        calls.record([result])
        let card = { (delegate: ControlDelegate) in "\(delegate.title ?? "") is working" }

        #expect([result].readingDelegateResults(calls: calls, card: card).map(\.text) == ["Recount the totals is working"])

        let finished = ControlDelegate(delegateId: "a1b2c3d4", status: .idle, harness: "codex", title: "Recount the totals", summary: "414 rows")
        let other = ControlDelegate(delegateId: "e5f6a7b8", status: .failed, harness: "antigravity", title: "Check the browser")
        let wake = RemoteEntry(id: "wake", kind: .prompt, text: [finished, other].map(DelegatePolicy.wakeMessage(for:)).joined(separator: "\n\n"))
        let read = [wake].readingDelegateResults(calls: calls, card: card)[0]
        #expect(read.text == "Result of \u{201C}Recount the totals\u{201D} returned to this session\n\nDelegated task \"Check the browser\" (antigravity) is failed.")
        #expect(read.name == RemoteEntry.delegateResultName)
    }

    @Test func aStatusCallResultIsLeftAlone() {
        let status = RemoteEntry(id: "status", kind: .toolResult, text: #"{"delegateId":"a1b2c3d4","harness":"codex","status":"working"}"#, toolID: "call_2")
        var calls = DelegateCalls()
        calls.record([RemoteEntry(id: "use", kind: .toolUse, text: "{}", toolID: "call_2", name: "mcp__berth__delegate_status"), status])

        #expect([status].readingDelegateResults(calls: calls) { _ in "rewritten" }[0].text == status.text)
    }
}
