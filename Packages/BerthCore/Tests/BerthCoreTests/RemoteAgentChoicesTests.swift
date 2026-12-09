import BerthCore
import Foundation
import Testing

struct RemoteAgentChoicesTests {
    @Test func olderPayloadsWithoutModelsStillDecode() throws {
        let agent = try JSONDecoder().decode(RemoteAgent.self, from: Data(#"{"name":"Claude","glyph":"HarnessClaude","canChangeSettings":true,"canAttach":true}"#.utf8))
        let launch = try JSONDecoder().decode(RemoteLaunchAgent.self, from: Data(#"{"id":"claude","name":"Claude","asset":"HarnessClaude","worktreeFolders":[]}"#.utf8))
        let start = try JSONDecoder().decode(RemoteSessionStart.self, from: Data(#"{"folder":"/atlas","prompt":"go"}"#.utf8))

        #expect(agent.models == nil)
        #expect(launch.models == nil && launch.defaultModel == nil)
        #expect(start.model == nil && start.effort == nil)
    }

    @Test func modelSlugSettingRoundTrips() throws {
        let data = try JSONEncoder().encode(RemoteSessionSetting.modelSlug("fixture-model"))

        #expect(try JSONDecoder().decode(RemoteSessionSetting.self, from: data) == .modelSlug("fixture-model"))
    }
}
