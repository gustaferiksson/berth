import AppKit
import BerthCore
import BerthUI
import GhosttyTerminal
import SwiftUI
import UserNotifications

#if DEBUG
private let settingsSnapshot = SettingsSnapshot.output
private let simulatorHardwareProbe = Snapshot.simulatorHardwareUDID
#else
private let settingsSnapshot: URL? = nil
private let simulatorHardwareProbe: String? = nil
#endif

@main
enum Launch {
    static func main() {
        if BerthServer.isThisProcess { BerthServer.main() }

        guard Snapshot.output != nil || settingsSnapshot != nil || BerthServer.lock(LOCK_SH | LOCK_NB) else {
            let alert = NSAlert()
            alert.messageText = "Berth Server is running on this Mac"
            alert.informativeText = "Only one of them can manage your sessions. To use Berth here, run “brew services stop berth-server” in Terminal, then open Berth again."
            alert.addButton(withTitle: "Quit")
            NSApplication.shared.setActivationPolicy(.regular)
            NSApplication.shared.activate()
            alert.runModal()
            return
        }

        BerthApp.main()
    }
}

struct BerthApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @AppStorage(GeneralSettings.reviewKey) private var isReviewEnabled = false
    @AppStorage(SimulatorSettings.enabledKey) private var isSimulatorEnabled = false
    @AppStorage(GeneralSettings.conversationKey) private var isConversationEnabled = false

    init() {
        guard simulatorHardwareProbe == nil else { return }

        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["BERTH_HOT_RELOAD"], dlopen(path, RTLD_NOW) == nil {
            print("hot reload unavailable: \(String(cString: dlerror()))")
        }
        #endif

        GhosttyConfig.registerBundledFonts()
        NSApplication.shared.appearance = AppearanceMode.stored.appearance
        // The AutoFill heuristic controller loops in SwiftUI's key-view search and hangs the main thread; macOS 26 reads the first key, macOS 27 the second.
        UserDefaults.standard.register(defaults: ["NSAutoFillHeuristicControllerEnabled": false, "NSAutoFillHeuristicsEnabled": false])
        UserDefaults.standard.register(defaults: [BrowserModel.developerToolsKey: true])
        // Restyling a SwiftUI List's scroll view afterwards re-tiles it inside a SwiftUI update, which crashes outline lists.
        var arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        arguments["AppleShowScrollBars"] = "WhenScrolling"
        // Glass and behind-window blur have nothing behind an offscreen window and render white, so a stored glass setting falls back to the theme backdrop unless a flag asks for it.
        if Snapshot.output != nil, arguments[WindowBackdrop.backgroundKey] == nil, UserDefaults.standard.string(forKey: WindowBackdrop.backgroundKey) == "glass" {
            arguments[WindowBackdrop.backgroundKey] = "theme"
            arguments[WindowBackdrop.transparencyKey] = arguments[WindowBackdrop.transparencyKey] ?? 0.0
        }
        UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)

        LaunchTiming.mark("appInit")
        Snapshot.prepareReviewImages()
        guard Snapshot.output != nil, UserDefaults.standard.string(forKey: "snapshotReview") != nil || UserDefaults.standard.bool(forKey: "snapshotTasksReview") else { return }

        UserDefaults.standard.register(defaults: [GeneralSettings.reviewKey: true])
    }

    var body: some Scene {
        Window("Berth", id: "main") {
            ContentView()
                .environment(appDelegate.store)
        }
        .defaultSize(width: 1200, height: 760)
        .defaultLaunchBehavior(Snapshot.output == nil && settingsSnapshot == nil && simulatorHardwareProbe == nil && !Snapshot.probesSimulatorLatency ? .presented : .suppressed)
        .commands {
            CommandGroup(after: .appInfo) {
                AppAction.checkForUpdates.menuButton(appDelegate.store)
            }
            CommandGroup(after: .newItem) {
                let newItems: [AppAction] = [.newSession, .pullRequests, .showPullRequestInReview, .searchSessions] + (appDelegate.store.isBrowserShown ? [.newBrowserTab] : []) + [.newTerminal, .newTerminalForSession, .newGroup]
                ForEach(newItems, id: \.self) { action in
                    action.menuButton(appDelegate.store)
                        .disabled(!action.isAvailable(in: appDelegate.store))
                }
                Divider()
                AppAction.reopenStaleSessions.menuButton(appDelegate.store)
                    .disabled(!AppAction.reopenStaleSessions.isAvailable(in: appDelegate.store))
            }
            CommandGroup(replacing: .saveItem) {
                if appDelegate.store.isBrowserShown {
                    AppAction.closeBrowserTab.menuButton(appDelegate.store)
                } else {
                    Button("Close") { NSApp.keyWindow?.performClose(nil) }
                        .keyboardShortcut("w")
                }
                Button("Close All") { NSApp.windows.filter(\.isVisible).forEach { $0.performClose(nil) } }
                    .keyboardShortcut("w", modifiers: [.command, .option])
            }
            CommandGroup(before: .saveItem) {
                if isReviewEnabled {
                    SaveMenuItem(store: appDelegate.store)
                }
            }
            CommandGroup(after: .pasteboard) {
                if AppAction.findInPage.isAvailable(in: appDelegate.store) {
                    ForEach([AppAction.findInPage, .findNextInPage, .findPreviousInPage], id: \.self) { action in
                        action.menuButton(appDelegate.store)
                            .disabled(!action.isAvailable(in: appDelegate.store))
                    }
                } else {
                    AppAction.findInTerminal.menuButton(appDelegate.store)
                }
                AppAction.clearTerminal.menuButton(appDelegate.store)
                if isReviewEnabled {
                    SelectionMenu(store: appDelegate.store)
                }
            }
            CommandGroup(before: .windowList) {
                let isBrowser = appDelegate.store.isBrowserShown
                let tabNoun = isBrowser ? "Browser Tab" : "Tab"
                Button(AppAction.nextTab.title(in: appDelegate.store)) { appDelegate.store.cycleShownTabs(by: 1) }
                    .keyboardShortcut("]", modifiers: [.command, .shift])
                Button(AppAction.previousTab.title(in: appDelegate.store)) { appDelegate.store.cycleShownTabs(by: -1) }
                    .keyboardShortcut("[", modifiers: [.command, .shift])
                ForEach(1..<9) { number in
                    Button("Select \(tabNoun) \(number)") { isBrowser ? appDelegate.store.browser.selectTab(number: number) : appDelegate.store.selectTab(number: number) }
                        .keyboardShortcut(KeyEquivalent(Character("\(number)")))
                }
                Button("Select Last \(tabNoun)") { isBrowser ? appDelegate.store.browser.selectTab(number: 9) : appDelegate.store.selectTab(number: 9) }
                    .keyboardShortcut("9")
                Divider()
                AppAction.openInSeparateWindow.menuButton(appDelegate.store)
                    .disabled(!AppAction.openInSeparateWindow.isAvailable(in: appDelegate.store))
                Divider()
            }
            CommandGroup(after: .sidebar) {
                AppAction.commandPalette.menuButton(appDelegate.store)
                AppAction.switchTerminal.menuButton(appDelegate.store)
                AppAction.showBrowser.menuButton(appDelegate.store)
                    .disabled(!AppAction.showBrowser.isAvailable(in: appDelegate.store))
                AppAction.showBrowserHistory.menuButton(appDelegate.store)
                    .disabled(!AppAction.showBrowserHistory.isAvailable(in: appDelegate.store))
                AppAction.showTasksPane.menuButton(appDelegate.store)
                    .disabled(!AppAction.showTasksPane.isAvailable(in: appDelegate.store))
                if isSimulatorEnabled {
                    AppAction.showSimulator.menuButton(appDelegate.store)
                        .disabled(!AppAction.showSimulator.isAvailable(in: appDelegate.store))
                    Toggle(AppAction.toggleDeviceFrame.title, isOn: Bindable(appDelegate.store).showsDeviceFrame)
                        .disabled(!AppAction.toggleDeviceFrame.isAvailable(in: appDelegate.store))
                    Menu("Simulator") {
                        ForEach(AppAction.simulatorDeviceActions, id: \.self) { action in
                            action.simulatorMenuButton(appDelegate.store)
                        }
                    }
                    .disabled(appDelegate.store.bootedSimulatorDevice == nil)
                    Menu("Simulator Scale") {
                        Picker("Simulator Scale", selection: Bindable(appDelegate.store).simulatorScale) {
                            ForEach(SimulatorScale.allCases, id: \.self) { mode in
                                let action = AppAction.simulatorScale(mode)
                                Text(action.title)
                                    .tag(mode)
                                    .help(action.shortcutLabel ?? "")
                            }
                        }
                        .labelsHidden()
                    }
                    .disabled(!AppAction.simulatorScale(.fit).isAvailable(in: appDelegate.store))
                    .help("Scale uses Fit when the selected mode needs unavailable display measurements")
                }
                if isReviewEnabled {
                    AppAction.showChangesPane.menuButton(appDelegate.store)
                        .disabled(!AppAction.showChangesPane.isAvailable(in: appDelegate.store))
                    AppAction.showFilesPane.menuButton(appDelegate.store)
                        .disabled(!AppAction.showFilesPane.isAvailable(in: appDelegate.store))
                }
                if isConversationEnabled {
                    (AppAction.showTerminal.isAvailable(in: appDelegate.store) ? AppAction.showTerminal : .showConversation).menuButton(appDelegate.store)
                        .disabled(!(AppAction.showTerminal.isAvailable(in: appDelegate.store) || AppAction.showConversation.isAvailable(in: appDelegate.store)))
                }
                AppAction.filterSidebar.menuButton(appDelegate.store)
                Divider()
                Menu("Group By") { GroupingMenuItems(store: appDelegate.store) }
                AppAction.collapseAllGroups.menuButton(appDelegate.store)
                AppAction.expandAllGroups.menuButton(appDelegate.store)
                Divider()
                AppAction.showStats.menuButton(appDelegate.store)
                Toggle(AppAction.harbor.title, isOn: Bindable(appDelegate.store).isHarborShown)
                if isReviewEnabled {
                    ChangesMenuItem(store: appDelegate.store)
                }
            }
        }

        Window("Stats", id: "stats") {
            StatsView()
                .environment(appDelegate.store)
        }
        .defaultSize(width: 960, height: 800)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)

        Settings {
            SettingsView()
                .environment(appDelegate.store)
        }
    }
}

private struct ChangesMenuItem: View {
    let store: Store
    @AppStorage(GeneralSettings.terminalBelowKey) private var isTerminalBelow = false
    @AppStorage(ReviewStyle.wrapsLinesKey) private var wrapsLines = false

    var body: some View {
        (AppAction.hideChanges.isAvailable(in: store) ? AppAction.hideChanges : .showChanges).menuButton(store)
        AppAction.openPreview.menuButton(store)
            .disabled(!AppAction.openPreview.isAvailable(in: store))
        let layout = AppAction.showInline.isAvailable(in: store) ? AppAction.showInline : .showSideBySide
        layout.menuButton(store)
            .disabled(!layout.isAvailable(in: store))
        Toggle(AppAction.wrapLines.title, isOn: $wrapsLines)
            .keyboardShortcut(AppAction.wrapLines.shortcut)
            .disabled(!AppAction.wrapLines.isAvailable(in: store))
        let markdown = AppAction.showMarkdownSource.isAvailable(in: store) ? AppAction.showMarkdownSource : .showRenderedMarkdown
        markdown.menuButton(store)
            .disabled(!markdown.isAvailable(in: store))
        let terminalPlacement = isTerminalBelow ? AppAction.showClaudeBeside : .showClaudeBelow
        terminalPlacement.menuButton(store)
            .disabled(!terminalPlacement.isAvailable(in: store))
        ForEach([AppAction.goBack, .goForward, .previousChange, .nextChange], id: \.self) { action in
            action.menuButton(store)
                .disabled(!action.isAvailable(in: store))
        }
        AppAction.restartLanguageServers.menuButton(store)
            .disabled(!AppAction.restartLanguageServers.isAvailable(in: store))
    }
}

private struct SelectionMenu: View {
    let store: Store

    var body: some View {
        Menu("Selection") {
            ForEach(AppAction.carets, id: \.self) { action in
                if [.caret(.collapseCursors), .caret(.quickFix)].contains(action) { Divider() }
                action.menuButton(store)
                    .disabled(!action.isAvailable(in: store))
            }
        }
    }
}

private struct SaveMenuItem: View {
    let store: Store

    var body: some View {
        AppAction.save.menuButton(store)
            .disabled(!AppAction.save.isAvailable(in: store))
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = Store.shared

    private var keyMonitor: Any?
    private var appearanceObservation: NSKeyValueObservation?

    func applicationWillFinishLaunching(_: Notification) {
        guard simulatorHardwareProbe == nil, Snapshot.output != nil || settingsSnapshot != nil || Snapshot.probesSimulatorLatency else { return }

        UserDefaults.standard.register(defaults: ["ApplePersistenceIgnoreState": true])
    }

    func applicationDidFinishLaunching(_: Notification) {
        #if DEBUG
        if let simulatorHardwareProbe {
            store.persistsTabs = false
            Task { await Snapshot.probeSimulatorHardware(simulatorHardwareProbe, store: store) }
            return
        }
        if Snapshot.probesSimulatorLatency {
            store.persistsTabs = SnapshotPullRequests.persists
            Task { await Snapshot.captureSimulatorLatency(store: store) }
            return
        }
        #endif
        appearanceObservation = NSApplication.shared.observe(\.effectiveAppearance) { [store] _, _ in
            MainActor.assumeIsolated { store.reloadTheme() }
        }
        // Rows draw their own grey selection and hover; AppKit's blue context-menu ring has no public switch.
        if let method = class_getInstanceMethod(NSTableView.self, NSSelectorFromString("drawContextMenuHighlightForRow:")) {
            let noHighlight: @convention(block) (NSTableView, Int) -> Void = { _, _ in }
            method_setImplementation(method, imp_implementationWithBlock(noHighlight))
        }

        #if DEBUG
        if let output = SettingsSnapshot.output {
            store.persistsTabs = false
            Task { await SettingsSnapshot.capture(to: output) }
            return
        }
        #endif
        LayoutAudit.startIfEnabled { [store] in
            "segment \(store.sidebarSegment.rawValue) tab \(store.tabs.first { $0.id == store.selectedTabID }.map { "\($0.kind)" } ?? "none") pane \(store.shownPane.map { "\($0)" } ?? "none") launcher \(store.launcherMode.map { "\($0)" } ?? "closed")"
        }
        let routeKey = { [store] (event: NSEvent) -> NSEvent? in
            guard let window = event.window, window.identifier?.rawValue.hasPrefix("main") == true || window is SeparateTabWindow else { return event }

            store.lastKeyInput = .now
            let flags = event.modifierFlags.intersection([.command, .shift, .control, .option])
            if window is SeparateTabWindow, flags == .command, event.charactersIgnoringModifiers?.lowercased() == "w" {
                window.performClose(nil)
                return nil
            }
            if store.launcherMode != nil, !(window is SeparateTabWindow), store.launcherField?.currentEditor() == nil {
                store.launcherField?.holdFocus()
                // Keys queued behind ⌘N arrive before the launcher field can take focus, so they would reach the session view.
                let isPending = store.launcherField?.currentEditor() == nil
                if isPending, flags.isSubset(of: .shift), let characters = event.characters, !characters.isEmpty, characters.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7F && !(0xF700...0xF8FF).contains($0.value) }) {
                    store.launcherQuery += characters
                    return nil
                }
                if isPending, event.keyCode == 51, flags.isEmpty {
                    _ = store.launcherQuery.popLast()
                    return nil
                }
            }
            let isTab = event.keyCode == 48
            let isTabCycle = isTab && (flags == .control || flags == [.control, .shift])
            if isTabCycle, store.launcherMode == .projects {
                store.projects.stepColumn(by: flags.contains(.shift) ? -1 : 1)
                return nil
            }
            let tabNumber = flags == .command ? event.charactersIgnoringModifiers.flatMap(Int.init).flatMap { (1...9).contains($0) ? $0 : nil } : nil
            if flags == [.command, .shift], event.keyCode == 30 || event.keyCode == 33 {
                let offset = event.keyCode == 30 ? 1 : -1
                store.cycleShownTabs(by: offset)
                return nil
            }
            let modifiers = EventModifiers([(NSEvent.ModifierFlags.command, EventModifiers.command), (.shift, .shift), (.option, .option), (.control, .control)].filter { flags.contains($0.0) }.map(\.1))
            let responder = event.window?.firstResponder as? NSView
            let ancestors = responder.map { Array(sequence(first: $0, next: \.superview)) } ?? []
            if store.shownPane == .simulator, flags.contains(.command),
               let key = event.charactersIgnoringModifiers?.lowercased().first,
               let action = AppAction.simulatorPaneShortcuts.first(where: { $0.shortcut?.key.character == key && $0.shortcut?.modifiers == modifiers }),
               action.isAvailable(in: store) {
                if !event.isARepeat { action.perform(on: store) }
                return nil
            }
            if store.isBrowserShown {
                if event.keyCode == 53, flags.isEmpty, let tab = store.browser.shownTab, tab.find != nil {
                    tab.closeFind()
                    return nil
                }
                if isTabCycle {
                    store.browser.selectTab(offset: flags.contains(.shift) ? -1 : 1)
                    return nil
                }
                if let tabNumber {
                    store.browser.selectTab(number: tabNumber)
                    return nil
                }
            }
            if isTabCycle {
                store.cycleShownTabs(by: flags.contains(.shift) ? -1 : 1)
                return nil
            }
            if flags.contains(.command), let key = [33: "[", 30: "]"][event.keyCode] ?? event.charactersIgnoringModifiers?.lowercased().first, let action = AppAction.browser.first(where: { $0.shortcut?.key.character == key && $0.shortcut?.modifiers == modifiers }), action.isAvailable(in: store) {
                action.perform(on: store)
                return nil
            }
            if flags == .command, event.charactersIgnoringModifiers == "f", store.isReviewPanelFocused {
                store.primaryReviewModel?.filterRequests += 1
                return nil
            }
            if flags == .command, event.charactersIgnoringModifiers == "f", store.sessionPane == .changes || store.sessionPane == .files, ancestors.contains(where: { $0 is NSHostingView<PaneHost> }) {
                let textView = ancestors.lazy.compactMap { $0 as? ReviewTextView }.first
                if let textView, textView.selectedRanges.count == 1, textView.selectedRange().length > 0, textView.textStorage?.mutableString.rangeOfCharacter(from: .newlines, options: [], range: textView.selectedRange()).location == NSNotFound {
                    let setSearchString = NSMenuItem()
                    setSearchString.tag = NSTextFinder.Action.setSearchString.rawValue
                    textView.performTextFinderAction(setSearchString)
                }
                let showFindInterface = NSMenuItem()
                showFindInterface.tag = NSTextFinder.Action.showFindInterface.rawValue
                textView?.performTextFinderAction(showFindInterface)
                return nil
            }
            if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "w", !store.tabs.contains(where: { $0.parentTabID != nil && $0.terminal.attachedPlatformView === responder }), AppAction.hideChanges.isAvailable(in: store) || store.reviewModel?.selectedTab != nil && !store.tabs.contains(where: { $0.terminal.attachedPlatformView === responder }) {
                store.closeDiff()
                return nil
            }
            if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "k", store.launcherMode?.hasItemActions == true {
                store.launcherActionsShown.toggle()
                return nil
            }
            let keys = [event.charactersIgnoringModifiers?.lowercased(), event.characters(byApplyingModifiers: [])]
            if let action = AppAction.routedPastTerminal.first(where: { [$0.shortcut, $0.alternateShortcut].contains { $0?.modifiers == modifiers && keys.contains($0.map { String($0.key.character) }) } && (!([.showPullRequestInReview, .showChanges, .hideChanges, .showChangesPane, .showFilesPane, .showTasksPane, .showSimulator, .wrapLines, .showRenderedMarkdown, .showMarkdownSource, .showConversation, .showTerminal, .findInTerminal, .save, .goBack, .goForward, .previousChange, .nextChange] + AppAction.carets).contains($0) || $0.isAvailable(in: store)) }) {
                action.perform(on: store)
                return nil
            }
            if store.conversationFind != nil, store.isConversationFindAvailable, event.keyCode == 5, flags == .command || flags == [.command, .shift] {
                store.stepConversationFind(backwards: flags.contains(.shift))
                return nil
            }
            if store.terminalSearch != nil, event.keyCode == 5, flags == .command || flags == [.command, .shift] {
                store.focusedTerminal?.performBindingAction(flags.contains(.shift) ? "navigate_search:previous" : "navigate_search:next")
                return nil
            }
            if let tabNumber {
                store.selectTab(number: tabNumber)
                return nil
            }
            if (event.keyCode == 53 && flags.isEmpty) || (flags == .control && event.charactersIgnoringModifiers == "c"),
               let responder, let tab = store.tabs.first(where: { $0.terminal.attachedPlatformView === responder }) {
                store.recordTerminalInterrupt(in: tab)
            }
            return event
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { Snapshot.deliverPlainKey(routeKey($0)) }
        for key in ProcessInfo.processInfo.environment.keys where key == "CLAUDECODE" || key.hasPrefix("CLAUDE_CODE_") {
            unsetenv(key)
        }
        guard let output = Snapshot.output else {
            UNUserNotificationCenter.current().delegate = self
            store.control.update()
            store.start(restoringTabs: true)
            store.updater.start()
            store.remote.update()
            store.machines.start()
            return
        }

        #if DEBUG
        Snapshot.seedConversationFixture()
        store.persistsTabs = (SnapshotPullRequests.persists || Snapshot.persistsDocumentTabs) && !Snapshot.timesLaunch
        #else
        store.persistsTabs = false
        #endif
        store.start(restoringTabs: false)
        #if DEBUG
        if Snapshot.timesLaunch {
            Task { await Snapshot.captureLaunchTiming(store: store) }
            return
        }
        if let fixture = Snapshot.probesRepoStatus {
            Task { await Snapshot.captureRepoStatus(store: store, fixture: fixture) }
            return
        }
        #endif
        Task { await Snapshot.capture(to: output, store: store) }
    }

    func application(_: NSApplication, open urls: [URL]) {
        for url in urls { store.openIncomingURL(url) }
    }

    func application(_: NSApplication, continue userActivity: NSUserActivity, restorationHandler _: @escaping ([any NSUserActivityRestoring]) -> Void) -> Bool {
        store.continueHandoff(userActivity)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !store.control.submittingWakes.isEmpty else { return .terminateNow }

        store.isTerminating = true
        let deadline = ContinuousClock.now + .seconds(3)
        // swiftlint:disable:next polling_loop - waits at most 3 s at quit for wakes in flight
        let timer = Timer(timeInterval: 0.05, repeats: true) { [store] timer in
            let shouldQuit = MainActor.assumeIsolated {
                store.control.submittingWakes.isEmpty || ContinuousClock.now >= deadline
            }
            guard shouldQuit else { return }

            timer.invalidate()
            MainActor.assumeIsolated { sender.reply(toApplicationShouldTerminate: true) }
        }
        RunLoop.main.add(timer, forMode: .common)
        RunLoop.main.add(timer, forMode: .modalPanel)
        return .terminateLater
    }

    func applicationWillTerminate(_: Notification) {
        store.prepareToQuit()
        store.updater.installOnQuit()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool { true }
}
