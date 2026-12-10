import BerthCore
import Foundation
import Testing

struct LiveActivityPushPlannerTests {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    private func state(_ title: String, step: String? = nil) -> LiveActivityState {
        .init(rows: [.init(id: "a", title: title, repo: "atlas", phase: .working, step: step)], active: 1, attention: 0)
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

    @Test func aFinishedSessionKeepsTheCardUntilTheDoneWindowEnds() {
        var tracker = LiveActivityTracker()
        var planner = LiveActivityPushPlanner()
        let busy = LiveActivityState.Source(id: "a", title: "one", folder: "/atlas", status: "busy", waitingFor: nil)
        let idle = LiveActivityState.Source(id: "a", title: "one", folder: "/atlas", status: "idle", waitingFor: nil)
        let started = tracker.state(from: [busy], now: now)
        _ = planner.action(for: started ?? state("x"), hasUpdateToken: true, hasStartToken: true, now: now)

        let finished = tracker.state(from: [idle], now: now + 30)
        #expect(finished?.active == 0)
        #expect(finished.flatMap { planner.action(for: $0, hasUpdateToken: true, hasStartToken: true, now: now + 30) } == .update)
        #expect(tracker.state(from: [idle], now: now + 30 + LiveActivityState.doneVisible + 1) == nil)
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

    @Test func aDeferredStepPushSendsTheLatestStepAtTwentySeconds() {
        var planner = LiveActivityPushPlanner()
        let latest = state("one", step: "Reading Ledger.swift")

        #expect(planner.action(for: state("one"), hasUpdateToken: true, hasStartToken: false, now: now) == .update)
        #expect(planner.nextDue(now: now) == now + 20)
        #expect(planner.action(for: state("one", step: "Running swift test"), hasUpdateToken: true, hasStartToken: false, now: now + 5) == nil)
        #expect(planner.nextDue(now: now + 5) == now + 20)
        #expect(planner.action(for: latest, hasUpdateToken: true, hasStartToken: false, now: now + 19) == nil)
        #expect(planner.action(for: latest, hasUpdateToken: true, hasStartToken: false, now: now + 20) == .update)
        #expect(planner.lastSent == latest)
        #expect(planner.nextDue(now: now + 20) == now + 40)
    }

    @Test func aStructuralChangeSendsImmediatelyAndClearsTheDeferredStepDeadline() {
        var planner = LiveActivityPushPlanner()
        _ = planner.action(for: state("one"), hasUpdateToken: true, hasStartToken: false, now: now)
        _ = planner.action(for: state("one", step: "Running swift test"), hasUpdateToken: true, hasStartToken: false, now: now + 5)
        let renamed = state("two", step: "Running swift test")

        #expect(planner.action(for: renamed, hasUpdateToken: true, hasStartToken: false, now: now + 10) == .update)
        #expect(planner.lastSent == renamed)
        #expect(planner.nextDue(now: now + 10) == now + 30)
    }

    @Test func unchangedActiveStateSendsAHeartbeatAtFiveMinutes() {
        var planner = LiveActivityPushPlanner()
        let unchanged = state("one")

        #expect(planner.nextDue(now: now) == nil)
        #expect(planner.action(for: unchanged, hasUpdateToken: false, hasStartToken: true, now: now) == .start)
        planner.updateTokenArrived()
        #expect(planner.action(for: unchanged, hasUpdateToken: true, hasStartToken: true, now: now + 299) == nil)
        #expect(planner.action(for: unchanged, hasUpdateToken: true, hasStartToken: true, now: now + 300) == .update)
        #expect(planner.nextDue(now: now + 300) == now + 320)
        planner.activityEnded()
        #expect(planner.nextDue(now: now + 300) == nil)
    }

    @Test func aQuietWorkingTurnIsRecheckedEveryTwentySecondsButAShellOnlyWaitsForTheHeartbeat() {
        var working = LiveActivityPushPlanner()
        var shell = LiveActivityPushPlanner()
        let shellState = LiveActivityState(rows: [.init(id: "a", title: "A", repo: "atlas", phase: .shell)], active: 1, attention: 0)
        _ = working.action(for: state("one"), hasUpdateToken: true, hasStartToken: false, now: now)
        _ = shell.action(for: shellState, hasUpdateToken: true, hasStartToken: false, now: now)

        #expect(working.nextDue(now: now + 100) == now + 120)
        #expect(shell.nextDue(now: now + 100) == now + 300)
    }

    @Test func inactiveStateDoesNotSendAHeartbeat() {
        var planner = LiveActivityPushPlanner()
        let inactive = LiveActivityState(rows: [], active: 0, attention: 0)

        #expect(planner.action(for: inactive, hasUpdateToken: true, hasStartToken: false, now: now) == .update)
        #expect(planner.nextDue(now: now) == nil)
        #expect(planner.action(for: inactive, hasUpdateToken: true, hasStartToken: false, now: now + 300) == nil)
    }
}
