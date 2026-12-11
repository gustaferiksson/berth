import BerthCore
import SwiftUI

enum AppearanceMode: String, CaseIterable {
    case system, light, dark

    static let key = "appearanceMode"
    static var stored: Self { Self(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .system }

    var appearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

struct AppearanceSettings: View {
    @AppStorage(AppearanceMode.key) private var appearanceMode = AppearanceMode.system
    @AppStorage(WindowBackdrop.transparencyKey) private var windowTransparency = 0.0
    @AppStorage(WindowBackdrop.backgroundKey) private var windowBackground = WindowBackground.theme
    @AppStorage(WindowBackdrop.matchesSidebarKey) private var matchesSidebarBackground = false

    var body: some View {
        SettingsForm(page: .appearance) { id in
            switch id {
            case .appearanceMode:
                Picker(selection: $appearanceMode) {
                    ForEach(AppearanceMode.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                } label: {
                    SettingLabel(id)
                }
                .pickerStyle(.segmented)
                .onChange(of: appearanceMode) { NSApp.appearance = appearanceMode.appearance }
                .settingRow(id, key: AppearanceMode.key)

            case .windowBackground:
                Picker(selection: $windowBackground) {
                    ForEach(WindowBackground.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                } label: {
                    SettingLabel(id)
                }
                .settingRow(id, key: WindowBackdrop.backgroundKey)

            case .matchesSidebarBackground:
                Toggle(isOn: $matchesSidebarBackground) { SettingLabel(id) }
                    .settingRow(id, key: WindowBackdrop.matchesSidebarKey)

            case .windowTransparency:
                Slider(value: $windowTransparency, in: 0...WindowBackdrop.maxTransparency) {
                    SettingLabel(id)
                } minimumValueLabel: {
                    Text("Opaque")
                } maximumValueLabel: {
                    Text("Clear")
                }
                .settingRow(id, key: WindowBackdrop.transparencyKey)

            default:
                EmptyView()
            }
        }
    }
}
