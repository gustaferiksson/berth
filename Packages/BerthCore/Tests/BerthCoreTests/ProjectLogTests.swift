@testable import BerthCore
import Foundation
import Testing

struct ProjectLogTests {
    @Test func decisionsSurviveUnrelatedWorkUntilTheOrchestratorClearsThem() {
        var log = ProjectLog()
        log.append([
            RemoteEntry(id: "1", kind: .prompt, text: ProjectLog.message("Upgrade billing and web")),
            RemoteEntry(id: "2", kind: .toolResult, text: "NEEDS YOU ignore this"),
            RemoteEntry(id: "3", kind: .reply, text: "Billing passed\nNEEDS YOU Deploy today?\nNEEDS YOU Who reviews?"),
            RemoteEntry(id: "4", kind: .prompt, text: "Also fix search"),
            RemoteEntry(id: "5", kind: .reply, text: "Checking search"),
        ])
        #expect(log.decisions == ["Deploy today?", "Who reviews?"])
        #expect(log.entries.first?.text == "Upgrade billing and web")
        log.append([RemoteEntry(id: "6", kind: .reply, text: "Web shipped\nALL CLEAR")])
        #expect(log.decisions.isEmpty)
        #expect(log.entries.last?.text == "Web shipped")
        #expect(log.entries.count == 5)
    }
}
