import BerthCore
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
        SettingsForm(page: .simulator) { id in
            switch id {
            case .simulatorEnabled:
                Toggle(isOn: $isEnabled) { SettingLabel(id) }
                    .settingRow(id, key: Self.enabledKey)

            case .agentSimulatorControl:
                Picker(selection: $agentControl) {
                    ForEach(AgentBrowserPolicy.allCases, id: \.self) { Text($0.title).tag($0) }
                } label: {
                    SettingLabel(id)
                }
                .settingRow(id, key: BrowserAccess.Subject.simulator.policyKey)

            case .simulatorMaxRunning:
                LabeledContent {
                    let value = Binding(
                        get: { min(max(maxRunning, Self.maxRunningRange.lowerBound), Self.maxRunningRange.upperBound) },
                        set: { maxRunning = $0 }
                    )
                    Stepper("\(value.wrappedValue)", value: value, in: Self.maxRunningRange)
                } label: {
                    SettingLabel(id)
                }
                .settingRow(id, key: Self.maxRunningKey)

            default:
                EmptyView()
            }
        }
    }
}
