import SwiftUI

struct SimulatorSettings: View {
    static let enabledKey = "simulatorEnabled"
    static let deviceFrameKey = "simulatorShowsDeviceFrame"

    @AppStorage(Self.enabledKey) private var isEnabled = false
    @AppStorage(BrowserAccess.Subject.simulator.policyKey) private var agentControl = AgentBrowserPolicy.ask

    var body: some View {
        Form {
            Section {
                Toggle("Show Simulator in the pane switcher", isOn: $isEnabled)
                Picker("Agent simulator control", selection: $agentControl) {
                    ForEach(AgentBrowserPolicy.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            } footer: {
                Text("The Simulator pane needs Xcode. Its bundled helper provides a live view and handles input. Install AXe with brew install axe for agent input and as a fallback for the pane. Ask shows a prompt the first time each session’s agent uses the berth sim commands, and the answer lasts until Berth quits.")
            }
        }
        .formStyle(.grouped)
    }
}
