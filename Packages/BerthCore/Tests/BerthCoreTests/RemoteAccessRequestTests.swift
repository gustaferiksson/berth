import BerthCore
import Foundation
import Testing

struct RemoteAccessRequestTests {
    @Test func requestListRoundTrips() throws {
        let request = RemoteAccessRequest(id: "r1", subject: .simulator, title: "Fix the import", folder: "/tmp/repo", url: nil)
        let data = try JSONEncoder().encode(RemoteServerMessage.accessRequests([request]))
        guard case let .accessRequests(requests) = try JSONDecoder().decode(RemoteServerMessage.self, from: data) else { throw CancellationError() }

        #expect(requests == [request])
    }

    @Test func decisionRoundTrips() throws {
        let data = try JSONEncoder().encode(RemoteClientMessage.accessDecision(id: "r1", isAllowed: false))
        guard case let .accessDecision(id, isAllowed) = try JSONDecoder().decode(RemoteClientMessage.self, from: data) else { throw CancellationError() }

        #expect(id == "r1")
        #expect(!isAllowed)
    }

    @Test func subscriptionRoundTrips() throws {
        let data = try JSONEncoder().encode(RemoteClientMessage.accessRequests)

        guard case .accessRequests = try JSONDecoder().decode(RemoteClientMessage.self, from: data) else { throw CancellationError() }
    }

    @Test func accessPushesCarryTheAccessStatusAndLeaveTheWidgetAlone() throws {
        let request = try APNs.request(deviceToken: String(repeating: "ab", count: 32), isSandbox: false, jwt: "jwt", sessionID: "s1", title: "Fix the import", alert: .simulatorAccess)
        let body = try #require(request.httpBody)
        let payload = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let widget = WidgetSnapshot(needsYou: [.init(id: "s1", title: "Fix the import")])

        #expect(payload["status"] as? String == "access")
        #expect(widget.applying(pushStatus: "access", sessionID: "s1", title: "Fix the import") == widget)
    }
}
