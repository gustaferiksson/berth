import BerthCore
import Foundation
import Testing

struct RemotePermissionModeMenuTests {
    @Test func pressCountsFollowTheCycle() {
        let cycle = PermissionModeCycle()
        #expect(cycle.presses(from: "default", to: "default") == 0)
        #expect(cycle.presses(from: "default", to: "acceptEdits") == 1)
        #expect(cycle.presses(from: "default", to: "plan") == 2)
        #expect(cycle.presses(from: "plan", to: "default") == 1)
        #expect(cycle.presses(from: "plan", to: "auto") == nil)
        #expect(cycle.presses(from: "plan", to: "bypassPermissions") == nil)
        #expect(cycle.presses(from: "default", to: "dontAsk") == nil)
        #expect(cycle.presses(from: "dontAsk", to: "default") == nil)
        #expect(cycle.next(after: "dontAsk") == nil)
        #expect(cycle.reachable(from: "dontAsk") == ["dontAsk"])
    }

    @Test func theCurrentModeCountsAsAvailable() {
        let cycle = PermissionModeCycle()
        #expect(cycle.reachable(from: "auto") == ["auto", "default", "acceptEdits", "plan"])
        #expect(cycle.presses(from: "auto", to: "auto") == 0)
        #expect(cycle.presses(from: "auto", to: "default") == 1)
        #expect(cycle.presses(from: "auto", to: "acceptEdits") == 2)
        #expect(cycle.presses(from: "auto", to: "plan") == 3)
        #expect(cycle.presses(from: "auto", to: "bypassPermissions") == nil)
        #expect(cycle.next(after: "bypassPermissions") == "default")
        #expect(cycle.reachable(from: "bypassPermissions") == ["bypassPermissions", "default", "acceptEdits", "plan"])
    }

    @Test func availableModesFollowPlanInOrder() {
        let auto = PermissionModeCycle(available: ["auto"])
        #expect(auto.reachable(from: "plan") == ["plan", "auto", "default", "acceptEdits"])
        #expect(auto.presses(from: "auto", to: "plan") == 3)

        let both = PermissionModeCycle(available: ["bypassPermissions", "auto"])
        #expect(both.reachable(from: "default") == ["default", "acceptEdits", "plan", "bypassPermissions", "auto"])
        #expect(both.presses(from: "plan", to: "auto") == 2)
        #expect(both.presses(from: "auto", to: "bypassPermissions") == 4)
        #expect(both.next(after: "auto") == "default")
    }

    @Test func learnedSuccessorsOverrideTheCycle() {
        var cycle = PermissionModeCycle()
        cycle.learn(from: "acceptEdits", to: "auto")
        cycle.learn(from: "auto", to: "plan")
        #expect(cycle.reachable(from: "default") == ["default", "acceptEdits", "auto", "plan"])
        #expect(cycle.presses(from: "plan", to: "auto") == 3)

        cycle.learn(from: "auto", to: "dontAsk")
        cycle.learn(from: "dontAsk", to: "default")
        #expect(cycle.next(after: "auto") == "plan")
        #expect(cycle.next(after: "dontAsk") == nil)
    }

    @Test func settingsEnableOptionalModes() {
        #expect(PermissionModeCycle.available(settings: Data(#"{"permissions":{"defaultMode":"auto"}}"#.utf8)) == ["auto"])
        #expect(PermissionModeCycle.available(settings: Data(#"{"permissions":{"defaultMode":"bypassPermissions"}}"#.utf8)) == ["bypassPermissions"])
        #expect(PermissionModeCycle.available(settings: Data(#"{"autoMode":{}}"#.utf8)) == ["auto"])
        #expect(PermissionModeCycle.available(settings: Data(#"{"skipAutoPermissionPrompt":true}"#.utf8)) == ["auto"])
        #expect(PermissionModeCycle.available(settings: Data(#"{"skipDangerousModePermissionPrompt":true}"#.utf8)) == ["bypassPermissions"])
        #expect(PermissionModeCycle.available(settings: Data(#"{"autoMode":null,"skipDangerousModePermissionPrompt":true}"#.utf8)) == ["auto", "bypassPermissions"])
    }

    @Test func unusableSettingsEnableNoOptionalModes() {
        #expect(PermissionModeCycle.available(settings: Data(#"{"permissions":{"defaultMode":"dontAsk"},"skipAutoPermissionPrompt":false,"skipDangerousModePermissionPrompt":false}"#.utf8)).isEmpty)
        #expect(PermissionModeCycle.available(settings: Data(#"[{"autoMode":{}}]"#.utf8)).isEmpty)
        #expect(PermissionModeCycle.available(settings: Data(#"{"autoMode":"#.utf8)).isEmpty)
    }

    @Test func setModeMessageRoundTrips() throws {
        let request = RemoteClientMessage.permissionMode(sessionID: "s", to: "plan")
        let data = try JSONEncoder().encode(request)
        let payload = try JSONSerialization.jsonObject(with: data) as? [String: [String: String]]
        #expect(payload == ["permissionMode": ["sessionID": "s", "to": "plan"]])

        guard case let .permissionMode(sessionID, to) = try JSONDecoder().decode(RemoteClientMessage.self, from: data) else { throw CancellationError() }

        #expect(sessionID == "s")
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
