import BerthCore
import SwiftUI

struct SidebarSettings: View {
    static let showsHeadlessKey = "showsHeadlessSessions"

    @Environment(Store.self) private var store
    @AppStorage("sidebarPosition") private var sidebarPosition = SidebarPosition.left
    @AppStorage(PlanUsageFetch.enabledKey) private var showsPlanUsage = false
    @AppStorage("showsSessionUsageDivisions") private var showsSessionUsageDivisions = false
    @AppStorage("showsWeeklyUsageDivisions") private var showsWeeklyUsageDivisions = false
    @AppStorage(UsageMeterStyle.key) private var usageMeterStyle = UsageMeterStyle.doubleRings
    @AppStorage(UsageMeterStyle.showsPercentagesKey) private var showsUsagePercentages = true
    @AppStorage(ItemPreviewSetting.key) private var richPreviews = false
    @AppStorage(FinishedMembers.key) private var finishedMembers = FinishedMembers.show
    @AppStorage(Self.showsHeadlessKey) private var showsHeadless = false

    var body: some View {
        @Bindable var store = store
        SettingsForm(page: .sidebar) { id in
            switch id {
            case .sidebarPosition:
                Picker(selection: $sidebarPosition) {
                    Text("Left").tag(SidebarPosition.left)
                    Text("Right").tag(SidebarPosition.right)
                } label: {
                    SettingLabel(id)
                }
                .pickerStyle(.segmented)
                .settingRow(id, key: "sidebarPosition")

            case .groupingMode:
                Picker(selection: $store.groupingMode) {
                    ForEach(GroupingMode.allCases, id: \.self) { Text($0.title).tag($0) }
                } label: {
                    SettingLabel(id)
                }
                .settingRow(id, key: "groupingMode")

            case .finishedMembers:
                Picker(selection: $finishedMembers) {
                    ForEach(FinishedMembers.allCases, id: \.self) { Text($0.title).tag($0) }
                } label: {
                    SettingLabel(id)
                }
                .settingRow(id, key: FinishedMembers.key)

            case .showsPlanUsage:
                Toggle(isOn: $showsPlanUsage) { SettingLabel(id) }
                    .settingRow(id, key: PlanUsageFetch.enabledKey)

            case .sessionUsageDivisions:
                Toggle(isOn: $showsSessionUsageDivisions) { SettingLabel(id) }
                    .disabled(!showsPlanUsage)
                    .settingRow(id, key: "showsSessionUsageDivisions")

            case .weeklyUsageDivisions:
                Toggle(isOn: $showsWeeklyUsageDivisions) { SettingLabel(id) }
                    .disabled(!showsPlanUsage)
                    .settingRow(id, key: "showsWeeklyUsageDivisions")

            case .usageMeterStyle:
                Picker(selection: $usageMeterStyle) {
                    Text("Grid").tag(UsageMeterStyle.barGrid)
                    Text("Rings").tag(UsageMeterStyle.doubleRings)
                } label: {
                    SettingLabel(id)
                }
                .settingRow(id, key: UsageMeterStyle.key)

            case .showsUsagePercentages:
                Toggle(isOn: $showsUsagePercentages) { SettingLabel(id) }
                    .settingRow(id, key: UsageMeterStyle.showsPercentagesKey)

            case .showsHeadlessSessions:
                Toggle(isOn: $showsHeadless) { SettingLabel(id) }
                    .settingRow(id, key: Self.showsHeadlessKey)

            case .richPreviews:
                Toggle(isOn: $richPreviews) { SettingLabel(id) }
                    .settingRow(id, key: ItemPreviewSetting.key)

            default:
                EmptyView()
            }
        }
        .onChange(of: showsHeadless) { store.formTasks() }
        .onChange(of: showsPlanUsage) {
            Task {
                await store.refreshPlanUsage()
                await store.refreshCodexUsage()
                await store.refreshAntigravityUsage()
            }
        }
    }
}
