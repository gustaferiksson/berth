import BerthCore
import Foundation
import Testing

struct LiveActivityTests {
    private let token = String(repeating: "cd", count: 32)
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    private func source(_ id: String, _ status: String?, waitingFor: String? = nil) -> LiveActivityState.Source {
        .init(id: id, title: "Session \(id)", folder: "/Projects/atlas-api", status: status, waitingFor: waitingFor)
    }

    private func aps(_ request: URLRequest) throws -> [String: Any] {
        let data = try #require(request.httpBody)
        let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try #require(body["aps"] as? [String: Any])
    }

    @Test func backgroundShellsAreActiveRowsBelowWorkingSessions() {
        var tracker = LiveActivityTracker()
        let state = tracker.state(from: [source("a", "shell"), source("b", "busy")], now: now)

        #expect(state?.rows.map(\.phase) == [.working, .shell])
        #expect(state?.active == 2)
        #expect(state?.attention == 0)
    }

    @Test func questionsAreInputAndPermissionsAreApproval() {
        var tracker = LiveActivityTracker()
        let state = tracker.state(from: [source("a", "waiting", waitingFor: "input needed"), source("b", "waiting", waitingFor: "needs input"), source("c", "waiting", waitingFor: "permission prompt")], now: now)

        #expect(state?.rows.map(\.phase) == [.approval, .input, .input])
    }

    @Test func aggregateOrdersAttentionFirstCapsAtThreeRowsAndCountsAll() {
        var tracker = LiveActivityTracker()
        let state = tracker.state(from: [
            source("a", "busy"), source("b", "waiting", waitingFor: "needs input"), source("c", "waiting", waitingFor: "permission prompt"),
            source("d", "busy"), source("e", "busy"), source("f", "idle"),
        ], now: now)

        #expect(state?.rows.map(\.id) == ["c", "b", "a"])
        #expect(state?.rows.map(\.phase) == [.approval, .input, .working])
        #expect(state?.rows.first?.repo == "atlas-api")
        #expect(state?.active == 5)
        #expect(state?.attention == 2)
    }

    @Test func phaseStartStaysAcrossTicksAndResetsWhenThePhaseChanges() {
        var tracker = LiveActivityTracker()
        let busy = LiveActivityState.Source(id: "a", title: "Session a", folder: "/atlas", status: "busy", waitingFor: nil, statusSince: now - 60)
        let first = tracker.state(from: [busy], now: now)
        let next = tracker.state(from: [source("a", "busy")], now: now + 5)
        let waiting = tracker.state(from: [source("a", "waiting")], now: now + 10)
        let done = tracker.state(from: [], now: now + 15)

        #expect(first?.rows.first?.since == now - 60)
        #expect(next?.rows.first?.since == now - 60)
        #expect(waiting?.rows.first?.since == now + 10)
        #expect(done?.rows.first?.phase == .done)
        #expect(done?.rows.first?.since == nil)
    }

    @Test func onlyWorkingRowsCarryStepsAndStepsAreCappedAtSixtyCharacters() {
        var tracker = LiveActivityTracker()
        let step = "Running " + String(repeating: "ø", count: 70)
        let busy = LiveActivityState.Source(id: "a", title: "Session a", folder: "/atlas", status: "busy", waitingFor: nil, step: step)
        let shell = LiveActivityState.Source(id: "b", title: "Session b", folder: "/atlas", status: "shell", waitingFor: nil, step: step)
        let working = tracker.state(from: [busy, shell], now: now)
        let done = tracker.state(from: [shell], now: now + 5)

        #expect(working?.rows.first?.step == String(step.prefix(60)))
        #expect(working?.rows.last?.step == nil)
        #expect(done?.rows.last?.phase == .done)
        #expect(done?.rows.last?.step == nil)
    }

    @Test func carryingFillsMissingMetadataOnlyForMatchingRows() {
        let previous = LiveActivityState(rows: [
            .init(id: "a", title: "A", repo: "r", phase: .working, since: now, step: "Running swift test"),
            .init(id: "b", title: "B", repo: "r", phase: .working, since: now, step: "Reading Ledger.swift"),
            .init(id: "c", title: "C", repo: "r", phase: .working, since: now, step: "Reading Index.swift"),
        ], active: 3, attention: 0)
        let local = LiveActivityState(rows: [
            .init(id: "a", title: "Renamed", repo: "r", phase: .working),
            .init(id: "b", title: "B", repo: "r", phase: .working, since: now + 5, step: "Editing Ledger.swift"),
            .init(id: "c", title: "C", repo: "r", phase: .approval),
        ], active: 3, attention: 1, updatedAt: now + 10)
        let merged = local.carrying(from: previous)

        #expect(merged.rows[0].since == now)
        #expect(merged.rows[0].step == "Running swift test")
        #expect(merged.rows[1].since == now)
        #expect(merged.rows[1].step == "Editing Ledger.swift")
        #expect(merged.rows[2] == local.rows[2])
        #expect(merged.hasSameContent(as: local))
        #expect(merged.updatedAt == local.updatedAt)
    }

    @Test func contentComparisonIgnoresSinceAndStepButChangeDistinguishesThem() {
        let base = LiveActivityState(rows: [.init(id: "a", title: "A", repo: "r", phase: .working)], active: 1, attention: 0)
        let step = LiveActivityState(rows: [.init(id: "a", title: "A", repo: "r", phase: .working, step: "Running swift test")], active: 1, attention: 0)
        let timed = LiveActivityState(rows: [.init(id: "a", title: "A", repo: "r", phase: .working, since: now, step: "Running swift test")], active: 1, attention: 0)

        #expect(base.hasSameContent(as: timed))
        #expect(step.change(from: base) == .step)
        #expect(timed.change(from: step) == .structural)
        #expect(timed.change(from: timed) == .unchanged)
    }

    @Test func aSessionThatStopsStaysAsDoneForTwoMinutesThenTheActivityHasNothingToShow() {
        var tracker = LiveActivityTracker()
        _ = tracker.state(from: [source("a", "busy"), source("b", "busy")], now: now)
        let finished = tracker.state(from: [source("a", "busy"), source("b", "idle")], now: now.addingTimeInterval(10))
        let last = tracker.state(from: [source("a", "idle"), source("b", "idle")], now: now.addingTimeInterval(20))
        let expired = tracker.state(from: [], now: now.addingTimeInterval(20 + LiveActivityState.doneVisible))

        #expect(finished?.rows.map(\.phase) == [.working, .done])
        #expect(finished?.active == 1)
        #expect(last?.active == 0 && last?.rows.map(\.phase) == [.done, .done])
        #expect(expired == nil)
    }

    @Test func aSessionThatIsActiveAgainLeavesTheDoneRows() {
        var tracker = LiveActivityTracker()
        _ = tracker.state(from: [source("a", "busy")], now: now)
        _ = tracker.state(from: [], now: now.addingTimeInterval(5))
        let again = tracker.state(from: [source("a", "busy")], now: now.addingTimeInterval(8))

        #expect(again?.rows.map(\.phase) == [.working])
    }

    @Test func contentStateRoundTripsThroughTheDefaultDecoderAndStaysSmall() throws {
        var tracker = LiveActivityTracker()
        let sources = (0..<6).map { LiveActivityState.Source(id: "\($0)", title: String(repeating: "x", count: 500), folder: "/Projects/atlas-api", status: "busy", waitingFor: nil) }
        let result = tracker.state(from: sources, now: now)
        let state = try #require(result)
        let data = try JSONEncoder().encode(state)

        #expect(try JSONDecoder().decode(LiveActivityState.self, from: data) == state)
        #expect(state.rows.allSatisfy { $0.title.count == LiveActivityState.maxTitle })
        #expect(data.count < 2000)
    }

    @Test func startRequestCarriesTheAttributesTypeAndContentStateButNoAlert() throws {
        let state = LiveActivityState(rows: [.init(id: "a", title: "Repair the import checks", repo: "fieldnotes", phase: .approval)], active: 1, attention: 1)
        let request = try APNs.liveActivityRequest(deviceToken: token, isSandbox: true, jwt: "jwt", event: .start, state: state, now: now)
        let aps = try aps(request)

        let contentState = try #require(aps["content-state"])

        #expect(request.value(forHTTPHeaderField: "apns-push-type") == "liveactivity")
        #expect(request.value(forHTTPHeaderField: "apns-topic") == "dev.gustaf.berth.remote.push-type.liveactivity")
        #expect(aps["event"] as? String == "start")
        #expect(aps["attributes-type"] as? String == "OverviewActivityAttributes")
        #expect((aps["attributes"] as? [String: Any])?.isEmpty == true)
        #expect(aps["input-push-token"] as? Int == 1)
        #expect(aps["alert"] == nil && aps["sound"] == nil)
        #expect(try JSONDecoder().decode(LiveActivityState.self, from: JSONSerialization.data(withJSONObject: contentState)) == state.updated(at: now))
    }

    @Test func updateContentStateCarriesTheTimeOfThePush() throws {
        let state = LiveActivityState(rows: [.init(id: "a", title: "T", repo: "r", phase: .working)], active: 1, attention: 0)
        let aps = try aps(APNs.liveActivityRequest(deviceToken: token, isSandbox: false, jwt: "jwt", event: .update, state: state, now: now))
        let contentState = try #require(aps["content-state"])
        let decoded = try JSONDecoder().decode(LiveActivityState.self, from: JSONSerialization.data(withJSONObject: contentState))

        #expect(decoded.updatedAt == now)
    }

    @Test func updateAndEndRequestsCarryStaleAndDismissalDates() throws {
        let state = LiveActivityState(rows: [.init(id: "a", title: "T", repo: "r", phase: .done)], active: 0, attention: 0)
        let update = try APNs.liveActivityRequest(deviceToken: token, isSandbox: false, jwt: "jwt", event: .update, state: state, now: now)
        let end = try APNs.liveActivityRequest(deviceToken: token, isSandbox: false, jwt: "jwt", event: .end, state: state, now: now)
        let updateAPS = try aps(update)
        let endAPS = try aps(end)

        #expect(update.url?.host() == "api.push.apple.com")
        #expect(updateAPS["stale-date"] as? Int == 1_700_000_000 + LiveActivityState.staleAfter)
        #expect(updateAPS["alert"] == nil && updateAPS["attributes-type"] == nil)
        #expect(endAPS["dismissal-date"] as? Int == 1_700_000_000)
        #expect(endAPS["stale-date"] == nil)
        #expect(throws: URLError.self) { try APNs.liveActivityRequest(deviceToken: "../x", isSandbox: false, jwt: "j", event: .end, state: state, now: now) }
    }

    @Test func aSequenceOfChangesStartsOnceThenUpdatesAndNeverCarriesAnAlert() throws {
        var tracker = LiveActivityTracker()
        var planner = LiveActivityPushPlanner()
        var sent: [(event: String, hasAlert: Bool)] = []
        let steps: [(sources: [LiveActivityState.Source], hasUpdateToken: Bool)] = [
            ([source("a", "busy")], false),
            ([source("a", "waiting", waitingFor: "needs input")], false),
            ([source("a", "busy"), source("b", "busy")], true),
            ([source("a", "waiting"), source("b", "busy")], true),
            ([source("a", "waiting"), source("b", "busy")], true),
            ([], true),
        ]
        for (index, step) in steps.enumerated() {
            let when = now.addingTimeInterval(Double(index) * 20)
            guard let state = tracker.state(from: step.sources, now: when) else { continue }

            if step.hasUpdateToken { planner.updateTokenArrived() }
            let event: LiveActivityEvent
            if state.active == 0 {
                event = .end
            } else if let action = planner.action(for: state, hasUpdateToken: step.hasUpdateToken, hasStartToken: true, now: when) {
                event = action == .start ? .start : .update
            } else {
                continue
            }
            let aps = try aps(APNs.liveActivityRequest(deviceToken: token, isSandbox: true, jwt: "jwt", event: event, state: state, now: when))
            sent.append((event.rawValue, aps["alert"] != nil))
        }

        #expect(sent.map(\.event) == ["start", "update", "update", "end"])
        #expect(sent.allSatisfy { !$0.hasAlert })
    }

    @Test func sessionLinkRoundTripsAndRejectsOtherURLs() throws {
        let id = "3b1f0c9e-7d2a-4c55-9a40-0e6f1d2b8a11"

        #expect(RemoteSessionLink.url(for: id).absoluteString == "berthremote://session/\(id)")
        #expect(RemoteSessionLink.sessionID(in: RemoteSessionLink.url(for: id)) == id)
        #expect(try RemoteSessionLink.sessionID(in: #require(URL(string: "berthremote://pair?url=x"))) == nil)
        #expect(try RemoteSessionLink.sessionID(in: #require(URL(string: "https://session/\(id)"))) == nil)
        #expect(try RemoteSessionLink.sessionID(in: #require(URL(string: "berthremote://session/"))) == nil)
    }

    @Test func tokenMessagesRoundTrip() throws {
        let start = try JSONDecoder().decode(RemoteClientMessage.self, from: JSONEncoder().encode(RemoteClientMessage.liveActivityStartToken(token: token, isSandbox: true, isStandby: true)))
        let update = try JSONDecoder().decode(RemoteClientMessage.self, from: JSONEncoder().encode(RemoteClientMessage.liveActivityUpdateToken(token: token, isSandbox: false)))
        let end = try JSONDecoder().decode(RemoteClientMessage.self, from: JSONEncoder().encode(RemoteClientMessage.liveActivityEnded))

        guard case let .liveActivityStartToken(startToken, startSandbox, isStandby) = start, case let .liveActivityUpdateToken(updateToken, updateSandbox) = update, case .liveActivityEnded = end else { throw CancellationError() }

        #expect(startToken == token && startSandbox && isStandby == true && updateToken == token && !updateSandbox)
    }

    @Test func timestampDoesNotChangeContentAndOldPayloadsDecode() throws {
        let state = LiveActivityState(rows: [.init(id: "a", title: "T", repo: "r", phase: .working)], active: 1, attention: 0)
        let stamped = state.updated(at: now)
        let legacy = Data(#"{"rows":[{"id":"a","title":"T","repo":"r","phase":"working"}],"active":1,"attention":0}"#.utf8)

        #expect(stamped.hasSameContent(as: state))
        #expect(try JSONDecoder().decode(LiveActivityState.self, from: legacy).updatedAt == nil)
    }
}
