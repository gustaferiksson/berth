@testable import BerthCore
import Foundation
import Testing

struct DelegateUnstartedTests {
    private func unstarted(age: TimeInterval, blocked: Bool) -> (status: DelegateStatus, pendingQuestion: String?) {
        DelegatePolicy.unstarted(harnessName: "Codex", folder: "/Users/dev/acme/ledger", age: age, blockedOnTrust: blocked)
    }

    @Test func aFreshChildIsStarting() {
        #expect(unstarted(age: 1, blocked: true).status == .starting)
        #expect(unstarted(age: 10, blocked: false).status == .starting)
        #expect(unstarted(age: 10, blocked: false).pendingQuestion == nil)
    }

    @Test func aTrustPromptWaitsAfterThreeSeconds() {
        let result = unstarted(age: 3, blocked: true)
        #expect(result.status == .waiting)
        #expect(result.pendingQuestion == "Codex asks whether to trust ledger. Answer it in the delegate's tab and it starts.")
    }

    @Test func aSilentChildWaitsAfterThirtySeconds() {
        #expect(unstarted(age: 29, blocked: false).status == .starting)
        let result = unstarted(age: 30, blocked: false)
        #expect(result.status == .waiting)
        #expect(result.pendingQuestion == "Codex hasn't started after 30 s. It may be asking something in its terminal, so open it to answer.")
    }

    @Test func theGivenTitleWins() {
        #expect(DelegatePolicy.childTitle(title: "Totals", prompt: "Review the export") == "Totals")
    }

    @Test func theFirstRealLineOfThePromptIsTheTitle() {
        let prompt = DelegatePolicy.childPrompt("\n  Review   the export\ttotals\nthen fix them")
        #expect(DelegatePolicy.childTitle(title: "", prompt: prompt) == "Review the export totals")
    }

    @Test func aLongTitleIsCapped() {
        #expect(DelegatePolicy.childTitle(title: nil, prompt: String(repeating: "a", count: 300)).count == 120)
    }

    @Test func aCodexRolloutTitlesADelegateByItsTask() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "delegate-rollout-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let id = "01900000-0000-7000-8000-000000000002"
        let message = try String(decoding: JSONEncoder().encode(DelegatePolicy.childPrompt("Review the export totals")), as: UTF8.self)
        let lines = [
            #"{"timestamp":"2026-01-02T10:00:00.100Z","type":"session_meta","payload":{"id":"\#(id)","timestamp":"2026-01-02T10:00:00.000Z","cwd":"/Users/dev/acme/ledger","originator":"codex-tui","thread_source":"user","source":"cli"}}"#,
            #"{"timestamp":"2026-01-02T10:00:02.000Z","type":"event_msg","payload":{"type":"user_message","message":\#(message),"images":[]}}"#,
        ]
        let url = directory.appending(path: "rollout-2026-01-02T10-00-00-\(id).jsonl")
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)

        #expect(try #require(CodexRollout.summary(of: url)).title == "Review the export totals")
    }
}
