import BerthCore
import Foundation
import Testing

struct PushMutesTests {
    @Test func everythingIsOnForADeviceThatSentNoPreferences() {
        let mutes = PushMutes()

        for alert in [PushAlert.needsYou, .finished, .browserAccess, .simulatorAccess, .test] {
            #expect(mutes.allows(alert, for: "aa"))
        }
    }

    @Test func mutesApplyPerDeviceAndPerKind() {
        var mutes = PushMutes()
        mutes.set(["finished", "browserAccess"], for: "AA")

        #expect(!mutes.allows(.finished, for: "aa"))
        #expect(!mutes.allows(.browserAccess, for: "aa"))
        #expect(mutes.allows(.needsYou, for: "aa"))
        #expect(mutes.allows(.simulatorAccess, for: "aa"))
        #expect(mutes.allows(.finished, for: "bb"))
    }

    @Test func theTestPushAndUnknownKindsAreNeverMuted() {
        var mutes = PushMutes()
        mutes.set(["test", "nonsense"], for: "aa")

        #expect(mutes.allows(.test, for: "aa"))
        #expect(mutes == PushMutes())
    }

    @Test func sendingAnEmptyListTurnsEverythingBackOn() {
        var mutes = PushMutes()
        mutes.set(["needsYou"], for: "aa")
        mutes.set([], for: "aa")

        #expect(mutes.allows(.needsYou, for: "aa"))
    }

    @Test func forgettingADeviceDropsItsMutes() {
        var mutes = PushMutes()
        mutes.set(["needsYou"], for: "aa")
        mutes.forget("aa")

        #expect(mutes.allows(.needsYou, for: "aa"))
    }

    @Test func mutesSurviveEncoding() throws {
        var mutes = PushMutes()
        mutes.set(["finished"], for: "aa")
        let decoded = try JSONDecoder().decode(PushMutes.self, from: JSONEncoder().encode(mutes))

        #expect(!decoded.allows(.finished, for: "aa"))
    }

    @Test func preferencesMessageRoundTrips() throws {
        let data = try JSONEncoder().encode(RemoteClientMessage.pushPreferences(token: "aa", muted: ["finished"]))
        guard case let .pushPreferences(token, muted) = try JSONDecoder().decode(RemoteClientMessage.self, from: data) else { throw CancellationError() }

        #expect(token == "aa")
        #expect(muted == ["finished"])
    }
}
