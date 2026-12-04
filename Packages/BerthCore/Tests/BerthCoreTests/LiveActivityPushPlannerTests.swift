import BerthCore
import Foundation
import Testing

struct LiveActivityPushPlannerTests {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    private func state(_ title: String) -> LiveActivityState {
        .init(rows: [.init(id: "a", title: title, repo: "atlas", phase: .working)], active: 1, attention: 0)
    }

    @Test func startsOnceThenWaitsForTheActivityToReportItsToken() {
        var planner = LiveActivityPushPlanner()

        #expect(planner.action(for: state("one"), hasUpdateToken: false, hasStartToken: true, now: now) == .start)
        #expect(planner.action(for: state("two"), hasUpdateToken: false, hasStartToken: true, now: now + 60) == nil)
        #expect(planner.action(for: state("three"), hasUpdateToken: false, hasStartToken: true, now: now + 300) == nil)
    }

    @Test func everyChangeAfterTheTokenArrivesIsAnUpdate() {
        var planner = LiveActivityPushPlanner()
        _ = planner.action(for: state("one"), hasUpdateToken: false, hasStartToken: true, now: now)
        planner.updateTokenArrived()

        #expect(planner.action(for: state("two"), hasUpdateToken: true, hasStartToken: true, now: now + 5) == .update)
        #expect(planner.action(for: state("two"), hasUpdateToken: true, hasStartToken: true, now: now + 6) == nil)
        #expect(planner.action(for: state("three"), hasUpdateToken: true, hasStartToken: true, now: now + 7) == .update)
    }

    @Test func aLostStartIsRetriedOnlyAfterTheRetryWindow() {
        var planner = LiveActivityPushPlanner()
        _ = planner.action(for: state("one"), hasUpdateToken: false, hasStartToken: true, now: now)

        #expect(planner.action(for: state("two"), hasUpdateToken: false, hasStartToken: true, now: now + LiveActivityState.startRetryAfter + 1) == .start)
    }

    @Test func endingTheActivityAllowsTheNextStart() {
        var planner = LiveActivityPushPlanner()
        _ = planner.action(for: state("one"), hasUpdateToken: false, hasStartToken: true, now: now)
        planner.activityEnded()

        #expect(planner.action(for: state("one"), hasUpdateToken: false, hasStartToken: true, now: now + 5) == .start)
    }

    @Test func noStartTokenMeansNoPush() {
        var planner = LiveActivityPushPlanner()

        #expect(planner.action(for: state("one"), hasUpdateToken: false, hasStartToken: false, now: now) == nil)
    }
}
