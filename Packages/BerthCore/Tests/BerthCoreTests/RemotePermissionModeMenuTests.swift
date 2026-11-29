import BerthCore
import Foundation
import Testing

struct RemotePermissionModeMenuTests {
    @Test func pressCountsFollowTheCycle() {
        var cycle = PermissionModeCycle()
        #expect(cycle.presses(from: "default", to: "default") == 0)
        #expect(cycle.presses(from: "default", to: "acceptEdits") == 1)
        #expect(cycle.presses(from: "default", to: "plan") == 2)
        #expect(cycle.presses(from: "plan", to: "default") == 1)
        #expect(cycle.presses(from: "plan", to: "auto") == nil)
        #expect(cycle.presses(from: "auto", to: "plan") == nil)
        #expect(cycle.presses(from: "auto", to: "auto") == 0)

        cycle.learn(from: "acceptEdits", to: "auto")
        cycle.learn(from: "auto", to: "plan")
        #expect(cycle.reachable(from: "default") == ["default", "acceptEdits", "auto", "plan"])
        #expect(cycle.presses(from: "plan", to: "auto") == 3)
    }

    @Test func setModeMessageRoundTrips() throws {
        let request = RemoteClientMessage.permissionMode(sessionID: "s", from: "default", to: "plan")
        guard case let .permissionMode(sessionID, from, to) = try JSONDecoder().decode(RemoteClientMessage.self, from: JSONEncoder().encode(request)) else { throw CancellationError() }

        #expect(sessionID == "s")
        #expect(from == "default")
        #expect(to == "plan")
    }

    @Test func activityCarriesTheReachableModesAndReadsOlderOnesWithoutThem() throws {
        let activity = RemoteActivity(tasks: [], context: nil, permissionMode: "plan", permissionModes: ["plan", "default", "acceptEdits"])
        let decoded = try JSONDecoder().decode(RemoteActivity.self, from: JSONEncoder().encode(activity))
        #expect(decoded.permissionModes == ["plan", "default", "acceptEdits"])

        let older = try JSONDecoder().decode(RemoteActivity.self, from: Data(#"{"tasks":[],"permissionMode":"plan"}"#.utf8))
        #expect(older.permissionMode == "plan")
        #expect(older.permissionModes == nil)
    }
}
