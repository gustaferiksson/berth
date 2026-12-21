import BerthCore
import SwiftUI

struct SidebarSettings: View {
    static let showsHeadlessKey = "showsHeadlessSessions"

    let page: SettingsTab

    @Environment(Store.self) private var store
    @AppStorage("sidebarPosition") private var sidebarPosition = SidebarPosition.left
    @AppStorage(PlanUsageFetch.enabledKey) private var showsPlanUsage = false
    @AppStorage("showsSessionUsageDivisions") private var showsSessionUsageDivisions = false
    @AppStorage("showsWeeklyUsageDivisions") private var showsWeeklyUsageDivisions = false
    @AppStorage(UsageMeterStyle.key) private var usageMeterStyle = UsageMeterStyle.doubleRings
    @AppStorage(UsageMeterStyle.showsPercentagesKey) private var showsUsagePercentages = true
    @AppStorage(ItemPreviewSetting.key) private var richPreviews = false
    @AppStorage(FinishedMembers.key) private var finishedMembers = FinishedMembers.show
    @AppStorage(SidebarSecondLine.key) private var secondLine = SidebarSecondLine()
    @AppStorage(Self.showsHeadlessKey) private var showsHeadless = false

    var body: some View {
        @Bindable var store = store
        SettingsForm(page: page, values: [.usage: showsPlanUsage ? "On" : "Off"]) { id in
            if id == .sidebarPosition {
                Picker(selection: $sidebarPosition) {
                    Text("Left").tag(SidebarPosition.left)
                    Text("Right").tag(SidebarPosition.right)
                } label: {
                    SettingLabel(id)
                }
                .pickerStyle(.segmented)
                .settingRow(id, key: "sidebarPosition")
            } else if id == .groupingMode {
                Picker(selection: $store.groupingMode) {
                    ForEach(GroupingMode.allCases, id: \.self) { Text($0.title).tag($0) }
                } label: {
                    SettingLabel(id)
                }
                .settingRow(id, key: "groupingMode")
            } else if id == .finishedMembers {
                Picker(selection: $finishedMembers) {
                    ForEach(FinishedMembers.allCases, id: \.self) { Text($0.title).tag($0) }
                } label: {
                    SettingLabel(id)
                }
                .settingRow(id, key: FinishedMembers.key)
            } else if id == .secondLineProject {
                Toggle(isOn: $secondLine.showsProject) { SettingLabel(id) }
                    .settingRow(id, key: SidebarSecondLine.key)
            } else if id == .secondLineBranch {
                Toggle(isOn: $secondLine.showsBranch) { SettingLabel(id) }
                    .settingRow(id, key: SidebarSecondLine.key)
            } else if id == .secondLineActivity {
                Toggle(isOn: $secondLine.showsActivity) { SettingLabel(id) }
                    .settingRow(id, key: SidebarSecondLine.key)
            } else if id == .showsPlanUsage {
                Toggle(isOn: $showsPlanUsage) { SettingLabel(id) }
                    .settingRow(id, key: PlanUsageFetch.enabledKey)
            } else if id == .sessionUsageDivisions {
                Toggle(isOn: $showsSessionUsageDivisions) { SettingLabel(id) }
                    .disabled(!showsPlanUsage)
                    .settingRow(id, key: "showsSessionUsageDivisions")
            } else if id == .weeklyUsageDivisions {
                Toggle(isOn: $showsWeeklyUsageDivisions) { SettingLabel(id) }
                    .disabled(!showsPlanUsage)
                    .settingRow(id, key: "showsWeeklyUsageDivisions")
            } else if id == .usageMeterStyle {
                Picker(selection: $usageMeterStyle) {
                    Text("Grid").tag(UsageMeterStyle.barGrid)
                    Text("Rings").tag(UsageMeterStyle.doubleRings)
                } label: {
                    SettingLabel(id)
                }
                .settingRow(id, key: UsageMeterStyle.key)
            } else if id == .showsUsagePercentages {
                Toggle(isOn: $showsUsagePercentages) { SettingLabel(id) }
                    .settingRow(id, key: UsageMeterStyle.showsPercentagesKey)
            } else if id == .showsHeadlessSessions {
                Toggle(isOn: $showsHeadless) { SettingLabel(id) }
                    .settingRow(id, key: Self.showsHeadlessKey)
            } else if id == .richPreviews {
                Toggle(isOn: $richPreviews) { SettingLabel(id) }
                    .settingRow(id, key: ItemPreviewSetting.key)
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
