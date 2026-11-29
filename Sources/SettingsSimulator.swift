import SwiftUI

struct SimulatorSettings: View {
    static let enabledKey = "simulatorEnabled"
    static let maxRunningKey = "simulatorMaxRunning"
    static let deviceFrameKey = "simulatorShowsDeviceFrame"
    static let defaultMaxRunning = 2
    static let maxRunningRange = 1...6

    @AppStorage(Self.enabledKey) private var isEnabled = false
    @AppStorage(BrowserAccess.Subject.simulator.policyKey) private var agentControl = AgentBrowserPolicy.ask
    @AppStorage(Self.maxRunningKey) private var maxRunning = Self.defaultMaxRunning

    static var maximumRunning: Int {
        let stored = UserDefaults.standard.object(forKey: maxRunningKey)
        let value = (stored as? Int) ?? (stored as? String).flatMap { Int($0) } ?? defaultMaxRunning
        return min(max(value, maxRunningRange.lowerBound), maxRunningRange.upperBound)
    }

    var body: some View {
        Form {
            Section {
                Toggle("Show Simulator in the pane switcher", isOn: $isEnabled)
                Picker("Agent simulator control", selection: $agentControl) {
                    ForEach(AgentBrowserPolicy.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            } footer: {
                Text("The Simulator pane needs Xcode and shows its iOS simulators next to the session. AXe adds a live view of the screen and lets you and agents tap and type. Install it with brew install axe. Without it the pane refreshes a screenshot every two seconds. Ask shows a prompt the first time each session’s agent uses the berth sim commands, and the answer lasts until Berth quits.")
            }
            Section {
                LabeledContent("Maximum running simulators") {
                    let value = Binding(
                        get: { min(max(maxRunning, Self.maxRunningRange.lowerBound), Self.maxRunningRange.upperBound) },
                        set: { maxRunning = $0 }
                    )
                    Stepper("\(value.wrappedValue)", value: value, in: Self.maxRunningRange)
                }
            } footer: {
                Text("This caps how many simulators can be booted at once, counting every booted device on the Mac, because each booted iPhone simulator holds memory.")
            }
        }
        .formStyle(.grouped)
    }
}
