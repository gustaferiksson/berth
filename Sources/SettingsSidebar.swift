import SwiftUI

struct SidebarSettings: View {
    static let showsHeadlessKey = "showsHeadlessSessions"

    @Environment(Store.self) private var store
    @AppStorage("sidebarPosition") private var sidebarPosition = SidebarPosition.left
    @AppStorage(PlanUsageFetch.enabledKey) private var showsPlanUsage = false
    @AppStorage("showsSessionUsageDivisions") private var showsSessionUsageDivisions = false
    @AppStorage("showsWeeklyUsageDivisions") private var showsWeeklyUsageDivisions = false
    @AppStorage(UsageMeterStyle.key) private var usageMeterStyle = UsageMeterStyle.barGrid
    @AppStorage(UsageMeterStyle.showsPercentagesKey) private var showsUsagePercentages = true
    @AppStorage(ItemPreviewSetting.key) private var richPreviews = false
    @AppStorage(FinishedMembers.key) private var finishedMembers = FinishedMembers.show
    @AppStorage(Self.showsHeadlessKey) private var showsHeadless = false

    var body: some View {
        Form {
            Section {
                Picker("Position", selection: $sidebarPosition) {
                    Text("Left").tag(SidebarPosition.left)
                    Text("Right").tag(SidebarPosition.right)
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Layout")
            }
            SidebarRowEditor()
            Section {
                Picker("Finished members", selection: $finishedMembers) {
                    ForEach(FinishedMembers.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            } header: {
                Text("Tasks")
            } footer: {
                Text("A task lists the sessions that are working, need you, are unread or open. The others are idle or finished.")
            }
            Section {
                Toggle("Show plan usage", isOn: $showsPlanUsage)
                Toggle("Divide session bar into hours", isOn: $showsSessionUsageDivisions)
                    .disabled(!showsPlanUsage)
                Toggle("Divide weekly bar into days", isOn: $showsWeeklyUsageDivisions)
                    .disabled(!showsPlanUsage)
            } header: {
                Text("Usage")
            } footer: {
                Text("Shows the 5-hour and weekly limits with a pace marker. Berth reads Claude Code’s sign-in from the Keychain (macOS may ask once), asks Anthropic for your usage at most once a minute and never stores the token. With Codex on, it adds Codex’s limits from your latest session, which only update while Codex runs.")
            }
            Section {
                Picker("Style", selection: $usageMeterStyle) {
                    Text("Grid").tag(UsageMeterStyle.barGrid)
                    Text("Rings").tag(UsageMeterStyle.doubleRings)
                }
                Toggle("Show percentages", isOn: $showsUsagePercentages)
            } header: {
                Text("Experimental")
            } footer: {
                Text("The Rings style for plan usage is experimental.")
            }
            Section {
                Toggle("Show Headless Sessions", isOn: $showsHeadless)
            } header: {
                Text("Sessions")
            } footer: {
                Text("Sessions started by scripts and agents with claude -p have no terminal. Berth hides them from the sidebar, tasks, Harbor and Remote, and search and the palette still find them.")
            }
            Section {
                Toggle("Rich previews", isOn: $richPreviews)
            } header: {
                Text("Previews")
            } footer: {
                Text("Hover a pull request in the sidebar or a row in the launcher, or press Space on a launcher row, for a preview with checks, reviews and the description. Berth asks GitHub through the gh CLI.")
            }
        }
        .formStyle(.grouped)
        .frame(height: 600)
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
