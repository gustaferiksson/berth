import BerthCore
import SwiftUI

struct SettingsView: View {
    @AppStorage("settingsTab") private var storedTab = SettingsTab.general.rawValue
    @State private var navigation = SettingsNavigation(page: SettingsTab(rawValue: UserDefaults.standard.string(forKey: "settingsTab") ?? "") ?? .general)
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        @Bindable var navigation = navigation
        let groups = SettingsSearch.groups(for: navigation.query)
        let hits = groups.flatMap(\.hits)
        // swiftlint:disable:next overlay_column_insets - the sidebar toggle is removed, so the column never slides
        NavigationSplitView {
            sidebar(groups)
                .searchable(text: $navigation.query, placement: .sidebar, prompt: "Search")
                .searchFocused($isSearchFocused)
                .navigationSplitViewColumnWidth(215)
                .toolbar(removing: .sidebarToggle)
        } detail: {
            detail
                .id(navigation.page)
                .navigationTitle(SettingsIndex.page(navigation.page).title)
                .toolbar {
                    ToolbarItemGroup(placement: .navigation) {
                        Button("Back", systemImage: "chevron.left", action: navigation.goBack)
                            .disabled(navigation.back.isEmpty)
                        Button("Forward", systemImage: "chevron.right", action: navigation.goForward)
                            .disabled(navigation.forward.isEmpty)
                    }
                }
        }
        .environment(navigation)
        .background(UnifiedToolbar())
        .onKeyPress(.downArrow, phases: [.down, .repeat]) { _ in move(by: 1, in: hits) }
        .onKeyPress(.upArrow, phases: [.down, .repeat]) { _ in move(by: -1, in: hits) }
        .onKeyPress(.return, phases: .down) { _ in
            guard isSearchFocused, let id = navigation.highlightedResult else { return .ignored }

            navigation.open(id)
            return .handled
        }
        .onKeyPress(.escape, phases: .down) { _ in
            guard isSearchFocused, !navigation.query.isEmpty else { return .ignored }

            navigation.query = ""
            return .handled
        }
        .onChange(of: navigation.query) { navigation.highlightedResult = hits.first?.id }
        .onChange(of: storedTab) {
            if let page = SettingsTab(rawValue: storedTab) { navigation.go(to: page) }
        }
        .onChange(of: navigation.page) {
            if !SettingsNavigation.isSnapshot { storedTab = navigation.page.rawValue }
        }
        .frame(width: 780)
        .frame(minHeight: 568)
        #if DEBUG
        .onAppear { SettingsNavigation.shown = navigation }
        #endif
    }

    @ViewBuilder
    private func sidebar(_ groups: [SettingsSearch.PageHits]) -> some View {
        if navigation.query.trimmingCharacters(in: .whitespaces).isEmpty {
            List(selection: pageSelection) {
                ForEach(SettingsIndex.sidebarGroups.indices, id: \.self) { index in
                    Section {
                        ForEach(SettingsIndex.sidebarGroups[index]) { page in
                            Label { Text(page.title) } icon: { SettingsIcon(page: page, size: 20) }
                        }
                    }
                }
            }
        } else if groups.isEmpty {
            ContentUnavailableView.search(text: navigation.query)
        } else {
            List(selection: resultSelection) {
                ForEach(groups) { group in
                    Section(group.page.trail) {
                        ForEach(group.hits) { hit in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(hit.entry.title)
                                Text(hit.entry.detail)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .listRowBackground(hit.id == navigation.highlightedResult ? RoundedRectangle(cornerRadius: 8).fill(.tint.opacity(0.25)).padding(.horizontal, 10) : nil)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private var detail: some View {
        let page = navigation.page
        switch page {
        case .general, .openingPrompts: GeneralSettings(page: page)
        case .appearance: AppearanceSettings()
        case .sidebar, .usage: SidebarSettings(page: page)
        case .terminal: TerminalSettings()
        case .agents, .claude, .codex, .antigravity: AgentsSettings(page: page)
        case .control: AgentControlSettings()
        case .conversation, .conversationText: ConversationSettings(page: page)
        case .review, .diffStyle, .reviewLayout, .languageServers: ReviewSettings(page: page)
        case .github: GitHubSettings()
        case .browser, .extensions: BrowserSettings(page: page)
        case .simulator: SimulatorSettings()
        case .remote, .pushNotifications: RemoteSettings(page: page)
        case .about: AboutSettings()
        }
    }

    private var pageSelection: Binding<SettingsTab?> {
        Binding {
            SettingsIndex.page(navigation.page).parent ?? navigation.page
        } set: { page in
            if let page { navigation.go(to: page) }
        }
    }

    private var resultSelection: Binding<SettingID?> {
        Binding {
            nil
        } set: { id in
            guard let id else { return }

            navigation.highlightedResult = id
            navigation.open(id)
        }
    }

    private func move(by offset: Int, in hits: [SettingsSearch.Hit]) -> KeyPress.Result {
        guard isSearchFocused, !hits.isEmpty else { return .ignored }

        let current = hits.firstIndex { $0.id == navigation.highlightedResult } ?? -offset
        navigation.highlightedResult = hits[min(max(current + offset, 0), hits.count - 1)].id
        return .handled
    }
}

// Settings scenes get the preference toolbar style, which centres the toolbar under the title.
private struct UnifiedToolbar: NSViewRepresentable {
    final class WindowStyler: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.toolbarStyle = .unified
        }
    }

    func makeNSView(context _: Context) -> NSView { WindowStyler() }

    func updateNSView(_: NSView, context _: Context) {}
}
