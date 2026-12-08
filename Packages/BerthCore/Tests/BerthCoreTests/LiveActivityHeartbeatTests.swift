import BerthCore
import Foundation
import Testing

struct LiveActivityHeartbeatTests {
    @Test func aLongBusyTurnWithNoChangeStillPushesEveryFewMinutes() {
        var planner = LiveActivityPushPlanner()
        let start = Date(timeIntervalSince1970: 1_000_000)
        let busy = LiveActivityState(rows: [.init(id: "a", title: "Rebuild the index", repo: "atlas", phase: .working)], active: 1, attention: 0)
        var pushes = 0
        for second in stride(from: 0, through: 15 * 60, by: 5) where planner.action(for: busy, hasUpdateToken: true, hasStartToken: false, now: start + TimeInterval(second)) != nil { pushes += 1 }

        #expect(pushes >= 4)
    }
}
