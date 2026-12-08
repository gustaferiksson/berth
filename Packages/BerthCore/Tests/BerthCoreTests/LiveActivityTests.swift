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

    @Test func aggregateOrdersAttentionFirstCapsAtFourRowsAndCountsAll() {
        var tracker = LiveActivityTracker()
        let state = tracker.state(from: [
            source("a", "busy"), source("b", "waiting", waitingFor: "needs input"), source("c", "waiting", waitingFor: "permission prompt"),
            source("d", "busy"), source("e", "busy"), source("f", "idle"),
        ], now: now)

        #expect(state?.rows.map(\.id) == ["c", "b", "a", "d"])
        #expect(state?.rows.map(\.phase) == [.approval, .input, .working, .working])
        #expect(state?.rows.first?.repo == "atlas-api")
        #expect(state?.active == 5)
        #expect(state?.attention == 2)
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
        #expect(endAPS["dismissal-date"] as? Int == 1_700_000_000 + LiveActivityState.dismissAfter)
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
        let start = try JSONDecoder().decode(RemoteClientMessage.self, from: JSONEncoder().encode(RemoteClientMessage.liveActivityStartToken(token: token, isSandbox: true)))
        let update = try JSONDecoder().decode(RemoteClientMessage.self, from: JSONEncoder().encode(RemoteClientMessage.liveActivityUpdateToken(token: token, isSandbox: false)))
        let end = try JSONDecoder().decode(RemoteClientMessage.self, from: JSONEncoder().encode(RemoteClientMessage.liveActivityEnded))

        guard case let .liveActivityStartToken(startToken, startSandbox) = start, case let .liveActivityUpdateToken(updateToken, updateSandbox) = update, case .liveActivityEnded = end else { throw CancellationError() }

        #expect(startToken == token && startSandbox && updateToken == token && !updateSandbox)
    }

    @Test func timestampDoesNotChangeContentAndOldPayloadsDecode() throws {
        let state = LiveActivityState(rows: [.init(id: "a", title: "T", repo: "r", phase: .working)], active: 1, attention: 0)
        let stamped = state.updated(at: now)
        let legacy = Data(#"{"rows":[{"id":"a","title":"T","repo":"r","phase":"working"}],"active":1,"attention":0}"#.utf8)

        #expect(stamped.hasSameContent(as: state))
        #expect(try JSONDecoder().decode(LiveActivityState.self, from: legacy).updatedAt == nil)
    }
}
