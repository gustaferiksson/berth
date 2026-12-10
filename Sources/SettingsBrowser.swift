import SwiftUI

struct BrowserSettings: View {
    @AppStorage(BrowserModel.searchKey) private var search = BrowserSearch.duckDuckGo
    @AppStorage(BrowserModel.persistentDataKey) private var keepsWebsiteData = false
    @AppStorage(BrowserModel.appearanceKey) private var browserAppearance = BrowserAppearance.auto
    @AppStorage(BrowserModel.developerToolsKey) private var developerTools = true
    @AppStorage(BrowserAccess.Subject.browser.policyKey) private var agentControl = AgentBrowserPolicy.ask

    var body: some View {
        Form {
            Section {
                Picker("Search with", selection: $search) {
                    ForEach(BrowserSearch.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker("Web page appearance", selection: $browserAppearance) {
                    ForEach(BrowserAppearance.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Toggle("Keep website data between launches", isOn: $keepsWebsiteData)
                Toggle("Developer tools", isOn: $developerTools)
                Picker("Agent browser control", selection: $agentControl) {
                    ForEach(AgentBrowserPolicy.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            } footer: {
                Text("Auto page appearance follows macOS, not Berth’s theme. The Browser pane (⇧⌘B) forgets cookies and logins when Berth quits. Keep website data so logins stick for tabs opened after you change it. Pull request and issue links to GitHub open inside Berth, other GitHub links in the Browser pane. Ask shows a prompt the first time each session’s agent uses the berth browser commands, and the answer lasts until Berth quits. Developer tools let you open Web Inspector from Page Actions or with ⌥⌘I.")
            }

            BrowserExtensionSettings()
        }
        .formStyle(.grouped)
    }
}
