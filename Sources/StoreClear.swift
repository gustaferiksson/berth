import BerthCore
import Foundation

extension Store {
    func unclaimClearedTabs(in summaries: [SessionSummary]) {
        let clears = Dictionary(summaries.compactMap { summary in summary.clearedAt.map { (summary.id, $0) } }) { first, _ in first }
        for tab in tabs where tab.agent.harness.claimsNewSession {
            guard let cleared = tab.sessionID.flatMap({ clears[$0] }), cleared > tab.cleared?.date ?? tab.opened else { continue }

            // agy creates the new conversation's database up to a second before it writes the /clear history line
            unclaim(tab.id, clearedAt: cleared.addingTimeInterval(-2))
        }
    }

    func unclaim(_ id: Tab.ID, clearedAt date: Date) {
        guard let index = tabs.firstIndex(where: { $0.id == id }), let sessionID = tabs[index].sessionID else { return }

        var tab = tabs[index]
        tab.sessionID = nil
        tab.cleared = (sessionID, date)
        rekey(from: sessionID, to: id.uuidString)
        tabs[index] = tab
    }

    /// Pages, the simulator and their access answers follow a tab whose session changes.
    func rekey(from old: String, to new: String) {
        guard old != new else { return }

        browser.rekey(from: old, to: new)
        browser.access.rekey(from: old, to: new)
        localSimulator.rekey(from: old, to: new)
    }
}
