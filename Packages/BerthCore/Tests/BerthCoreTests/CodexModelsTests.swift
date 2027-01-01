import BerthCore
import Foundation
import Testing

struct CodexModelsTests {
    @Test func loadsListedModelsInPriorityOrder() throws {
        let fixtures = try #require(Bundle.module.url(forResource: "Fixtures", withExtension: nil))
        let models = CodexModels.load(from: fixtures.appending(path: "codex-models"))

        #expect(models.map(\.slug) == ["fixture-first", "fixture-second", "fixture-sparse"])
        #expect(models.map(\.displayName) == ["Fixture First", "Fixture Second", "fixture-sparse"])
        #expect(models.map(\.defaultEffort) == ["medium", "low", nil])
        #expect(models.map(\.efforts) == [["medium", "high"], ["low"], []])
    }

    @Test func switchesModelsThroughTheNumberedPicker() {
        let catalog = ["fixture-first", "fixture-second"].map { HarnessModel(slug: $0, title: $0) }

        #expect(CodexModels.switchAction(slug: "fixture-second", catalog: catalog) == .picker(command: "/model", keys: [.digit(2), .sessionOnly]))
        #expect(CodexModels.switchAction(slug: "missing", catalog: catalog) == nil)
    }

    @Test func readsTheCollaborationModeOfTheLatestTurn() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "rollout-mode-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }

        let lines = [
            #"{"type":"turn_context","payload":{"cwd":"/atlas","model":"fixture-first","collaboration_mode":{"mode":"plan","settings":{"model":"fixture-first"}}}}"#,
            #"{"type":"turn_context","payload":{"cwd":"/atlas","model":"fixture-first"}}"#,
        ]
        try Data(lines.joined(separator: "\n").utf8).write(to: url)
        #expect(CodexRollout.mode(of: url)?.start == "plan")
        #expect(Harness.codex.modeTracking?.cycle.next(after: "default") == "plan")
        #expect(Harness.codex.modeTracking?.cycle.next(after: "plan") == "default")
    }

    @Test func namesTheModeByWhoApproves() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "rollout-approval-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }

        let modes = [
            #""approval_policy":"on-request","approvals_reviewer":"auto_review""#: "auto",
            #""approval_policy":"on-request","approvals_reviewer":"user""#: "default",
            #""approval_policy":"never""#: "dontAsk",
        ]
        for (fields, mode) in modes {
            try Data(#"{"type":"turn_context","payload":{"cwd":"/atlas","model":"fixture-first",\#(fields),"collaboration_mode":{"mode":"default"}}}"#.utf8).write(to: url)
            let tracking = try #require(CodexRollout.mode(of: url))

            #expect(tracking.start == mode)
            #expect(tracking.cycle.next(after: mode) == "plan")
            #expect(tracking.cycle.next(after: "plan") == mode)
        }
    }
}
