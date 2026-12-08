#if DEBUG
import BerthCore
import Foundation

extension Snapshot {
    static func applyUsageFixtures(to store: Store) {
        let ahead = UserDefaults.standard.bool(forKey: "snapshotPlanUsageAhead")
        let now = Date.now

        if UserDefaults.standard.bool(forKey: "snapshotPlanUsage") {
            store.planUsage = PlanUsage(windows: [
                UsageWindow(id: "five_hour", title: "Session", length: 5 * 3600, used: ahead ? 0.55 : 0.42, resetsAt: now.addingTimeInterval(ahead ? 3.5 * 3600 : 2 * 3600)),
                UsageWindow(id: "seven_day", title: "Week", length: 7 * 86_400, used: ahead ? 0.66 : 0.81, resetsAt: now.addingTimeInterval(ahead ? 4 * 86_400 : 3 * 86_400)),
            ])
        }

        if UserDefaults.standard.bool(forKey: "snapshotCodexUsage") {
            let stale = UserDefaults.standard.bool(forKey: "snapshotCodexUsageStale")
            let monthly = UserDefaults.standard.bool(forKey: "snapshotCodexUsageMonthly")
            let windows = monthly ? [
                UsageWindow(id: "codex_primary", title: "Month", length: 30 * 86_400, used: 0.47, resetsAt: now.addingTimeInterval(12 * 86_400)),
            ] : [
                UsageWindow(id: "codex_primary", title: "Session", length: 5 * 3600, used: ahead ? 0.78 : 0.18, resetsAt: now.addingTimeInterval(3.5 * 3600)),
                UsageWindow(id: "codex_secondary", title: "Week", length: 7 * 86_400, used: 0.47, resetsAt: now.addingTimeInterval(3.5 * 86_400)),
            ]
            store.codexUsage = CodexUsage(usage: PlanUsage(windows: windows), recordedAt: now.addingTimeInterval(stale ? -3 * 3600 : -120))
        }

        if UserDefaults.standard.bool(forKey: "snapshotAntigravityUsage") {
            let sessionReset = now.addingTimeInterval(4 * 3600).ISO8601Format()
            let weekReset = now.addingTimeInterval(5 * 86_400).ISO8601Format()
            let partnerWeekRemaining = ahead ? "8%" : "52%"
            store.antigravityUsage = AntigravityUsage.parse("""
            Gemini Models\tFive Hour Limit Remaining\t73%\t\(sessionReset)
            Gemini Models\tWeekly Limit Remaining\t61%\t\(weekReset)
            Claude and GPT models\tFive Hour Limit Remaining\t86%\t\(sessionReset)
            Claude and GPT models\tWeekly Limit Remaining\t\(partnerWeekRemaining)\t\(weekReset)
            """, at: now)
        }
    }
}
#endif
