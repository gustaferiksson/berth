import BerthCore
import BerthUI
import Foundation
import GhosttyTerminal
import WebKit

@Observable
final class ControlService {
    static let enabledKey = "controlEnabled"
    static let channelsKey = "claudeChannelsEnabled"
    static let directory: String = {
        #if DEBUG
        if let override = UserDefaults.standard.string(forKey: "snapshotControlDirectory") { return override }
        #endif
        return URL.applicationSupportDirectory.appending(path: Bundle.main.bundleIdentifier ?? "dev.gustaf.berth").appending(path: "control").path
    }()

    static let cliTool = Bundle.main.executableURL?.deletingLastPathComponent().appending(path: "berth-cli")

    private static let exitsDirectory = directory + "/exits"
    private static let noBrowserSession = "Only an agent session tab, or a terminal it opened, has a browser"
    private static let browserTabLeftSession = "The browser tab is no longer in this session"

    private(set) var failure: String?
    @ObservationIgnored unowned let store: Store
    @ObservationIgnored private var server: ControlServer?
    @ObservationIgnored private var token = ""
    @ObservationIgnored var openedBy: [UUID: UUID] = [:]
    @ObservationIgnored var startingChildren: [UUID: Int] = [:]
    @ObservationIgnored var pendingTurns: [UUID: Date] = [:]
    @ObservationIgnored var delegates: [UUID: DelegateRecord] = [:]
    @ObservationIgnored var didRestoreDelegates = false
    @ObservationIgnored var delegateWatchers: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored var wakeQueues: [UUID: [DelegateWake]] = [:]
    @ObservationIgnored var wakeDeliveries: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored var submittingWakes = Set<Tab.ID>()
    @ObservationIgnored var channelWaiters: [Tab.ID: (token: UUID, continuation: CheckedContinuation<ControlResponse, Never>)] = [:]
    @ObservationIgnored var channelPolls: [Tab.ID: Date] = [:]
    @ObservationIgnored private var deferredBrowserSelections: [String: (tab: BrowserTab.ID, visible: BrowserTab.ID?)] = [:]

    init(store: Store) {
        self.store = store
    }

    func update() {
        guard UserDefaults.standard.bool(forKey: Self.enabledKey) else { return stop() }
        guard server == nil else { return }

        for agent in Agent.allCases where !Self.isIsolated {
            try? ControlInstall.refreshInstalled(skillFile: ControlInstaller.skillFile(for: agent), settingsFile: ControlInstaller.hooksFile(for: agent), agent: agent)
        }
        if !Self.isIsolated { ControlInstaller.refreshAntigravityMCP() }
        do {
            let token = try ControlEnvironment.persistentToken(directory: Self.directory)
            try? FileManager.default.removeItem(atPath: Self.exitsDirectory)
            let server = ControlServer(path: ControlEnvironment.socketPath(directory: Self.directory), token: token) { [weak self] request in
                await self?.handle(request) ?? .failure("Berth is quitting")
            }
            try server.start()
            self.token = token
            self.server = server
            failure = nil
        } catch {
            failure = "Couldn’t listen for the berth command: \(error)"
        }
    }

    #if DEBUG
    static let isIsolated = UserDefaults.standard.string(forKey: "snapshotControlDirectory") != nil
    #else
    static let isIsolated = false
    #endif

    func mcpEnvironment(for agent: Agent) -> [String: String] {
        guard server != nil, let command = Self.cliTool?.path else { return [:] }

        switch agent {
        case .claude:
            let channels = UserDefaults.standard.bool(forKey: Self.channelsKey) ? [ControlEnvironment.channels: "1"] : [:]
            return [ClaudeLaunch.mcpConfigVariable: ControlInstall.claudeMCPConfig(command: command)].merging(channels) { current, _ in current }

        case .codex: return [ClaudeLaunch.mcpCommandVariable: command]

        case .antigravity: return [:]
        }
    }

    func environment(for tab: UUID) -> [String: String] {
        guard server != nil else { return [:] }

        return ControlEnvironment.variables(socketPath: ControlEnvironment.socketPath(directory: Self.directory), token: token, tab: tab.uuidString)
    }

    private func stop() {
        if server != nil, store.persistsTabs { UserDefaults.standard.removeObject(forKey: DelegateJournal.key) }
        server?.stop()
        server = nil
        try? FileManager.default.removeItem(atPath: Self.directory + "/token")
        failure = nil
        openedBy = [:]
        pendingTurns = [:]
        for record in delegates.values { record.delivery?.cancel() }
        for task in Array(delegateWatchers.values) + Array(wakeDeliveries.values) { task.cancel() }
        delegates = [:]
        store.delegateStates = [:]
        delegateWatchers = [:]
        wakeQueues = [:]
        wakeDeliveries = [:]
        for waiter in channelWaiters.values { waiter.continuation.resume(returning: .failure("Agent control is off")) }
        channelWaiters = [:]
        channelPolls = [:]
        deferredBrowserSelections = [:]
    }

    func handle(_ request: ControlRequest) async -> ControlResponse {
        let reviewMarks: [ControlReviewMark]?
        switch request.operation {
        case .reviewMark, .reviewClearMarks:
            switch ControlReviewMarks.validate(request) {
            case let .success(marks): reviewMarks = marks
            case let .failure(error): return .failure(error.message)
            }

        default: reviewMarks = nil
        }
        // The agent's MCP server stops listening for results when this fails, and a tab kept by the session host asks before it is restored.
        while request.operation == .delegateInbox, store.isRestoringTabs { try? await Task.sleep(for: .milliseconds(200)) }
        guard let caller = UUID(uuidString: request.caller), store.tabs.contains(where: { $0.id == caller }) else { return .failure("Unknown calling tab") }

        if request.operation == .reviewAddFolder || request.operation == .reviewRemoveFolder || request.operation == .reviewFolders { return await store.updateReviewFolders(request, in: caller) }

        if let reviewMarks { return await store.updateReviewMarks(reviewMarks, base: request.base, in: caller) }

        if request.operation == .list { return list(for: caller) }

        if request.operation.isTask { return handleTask(request, for: caller) }

        if request.operation.isDelegate {
            guard !store.isRestoringTabs else { return .failure("Berth is still restoring its tabs. Try again in a moment.") }

            return await handleDelegate(request, for: caller)
        }

        if request.operation == .compacting {
            store.markCompacting(tab: caller)
            return ControlResponse()
        }

        if request.operation == .open || request.operation == .openSession { return await open(request, for: caller) }

        if request.operation == .openPath { return await openPath(request, for: caller) }

        if request.operation.isSimulator { return await simulator(request, for: caller) }

        let isBrowserCommand = request.operation == .openURL || request.operation == .browserOpen || request.operation.isBrowser
        if isBrowserCommand, let session = browserSession(for: caller) {
            let summary = session.sessionID.flatMap { store.sessionsByID[$0] }
            let title = summary?.title ?? URL(filePath: session.cwd).lastPathComponent
            if let denial = await store.browser.access.authorize(key: BrowserModel.key(of: session), title: title, session: summary, folder: session.cwd, url: request.url) { return .failure(denial) }
        }

        if request.operation == .openURL || request.operation == .browserOpen { return openURL(request, for: caller) }

        if request.operation.isBrowser { return await browser(request, for: caller) }

        if request.operation == .showPullRequest {
            guard let number = request.pullRequest else { return .failure("Missing pull request number") }

            switch await store.showPullRequestInReview(number: number, repository: request.repository, repositoryPath: request.repositoryPath, in: caller) {
            case let .success(link): return ControlResponse(text: "Showing \(link.repository) PR #\(link.number) in Review")
            case let .failure(error): return .failure(error.message)
            }
        }

        guard let tab = request.tab else { return .failure("Missing tab") }

        let matches = store.tabs.filter { $0.id.uuidString.lowercased().hasPrefix(tab.lowercased()) }
        guard matches.count == 1, let target = matches.first else { return .failure(matches.isEmpty ? "No tab \(tab)" : "\(tab) matches more than one tab") }

        let drivesChild = target.kind == .claude && openedBy[target.id] == caller
        if drivesChild, request.operation == .send || request.operation == .capture || request.operation == .read {
            store.controlDrives.record(target.id.uuidString, now: .now)
            store.refreshControlDrives()
        }
        switch request.operation {
        case .capture: return await capture(target)

        case .wait: return await wait(for: target.id, timeout: request.timeout, drivesChild: drivesChild)

        default: break
        }
        guard openedBy[target.id] == caller else { return .failure("You can only send to or close tabs you opened") }

        if request.operation == .close {
            store.close(target.id, stopsTask: true)
            return ControlResponse()
        }

        if request.operation == .read { return await read(target, turns: request.turns ?? 1) }

        if target.kind == .claude, request.enter != false { return await submit(request.text ?? "", to: target) }

        store.lastKeyInput = .now
        guard target.input.paste(text: request.text ?? "") else { return .failure("The tab didn’t accept the text") }

        if request.enter != false { target.input.sendKey(TerminalKeyPress(.enter)) }

        return ControlResponse()
    }

    private func list(for caller: UUID) -> ControlResponse {
        store.refreshLive()
        return ControlResponse(tabs: store.tabs.map { tab in
            ControlTab(
                id: Self.shortID(tab.id),
                kind: tab.kind.rawValue,
                title: tab.title(terminalTitle: tab.label.title, sessionTitle: store.sessionTitle(of: tab)),
                cwd: tab.folder,
                session: tab.sessionID,
                status: sessionState(of: tab),
                openedByYou: openedBy[tab.id] == caller,
                agent: tab.kind == .claude ? tab.agent.rawValue : nil
            )
        })
    }

    private func open(_ request: ControlRequest, for caller: UUID) async -> ControlResponse {
        let cwd = request.cwd ?? store.tabs.first { $0.id == caller }?.folder ?? NSHomeDirectory()
        let isDirectory = await Task.detached {
            var flag: ObjCBool = false
            return assertingOffMain { FileManager.default.fileExists(atPath: cwd, isDirectory: &flag) } && flag.boolValue
        }.value
        guard isDirectory else { return .failure("No folder \(cwd)") }

        let id: UUID
        let previous = store.selectedTabID
        if request.operation == .openSession {
            let agent = request.agent ?? Store.defaultAgent
            let name = agent.harness.name
            guard Store.isEnabled(agent) else { return .failure("\(name) is disabled. Turn on Enabled in Settings > General > \(name).") }

            let startsWithPrompt = agent.harness.launchPromptVariable != nil
            guard let opened = store.openSession(agent, cwd: cwd, checkout: .main, pasting: startsWithPrompt ? request.text : nil, selectsTab: request.background != true) else { return .failure("Couldn’t open a \(name) session in \(cwd)") }

            id = opened
            if let prompt = request.text {
                pendingTurns[opened] = .now
                if !startsWithPrompt { Task { await store.deliver(prompt, to: opened) } }
            }
        } else {
            id = UUID()
            let command = request.command.map { ControlExitStatus.wrapping($0, recordingIn: Self.exitsDirectory + "/" + id.uuidString) }
            try? FileManager.default.createDirectory(atPath: Self.exitsDirectory, withIntermediateDirectories: true)
            let callerTab = store.tabs.first { $0.id == caller }
            let parent = callerTab?.kind == .claude ? callerTab?.id : callerTab?.parentTabID
            store.openShell(cwd: cwd, command: command, id: id, parent: parent, taskTitle: request.command?.split(separator: "\n").first.map(String.init) ?? "Interactive terminal")
        }
        openedBy = openedBy.filter { opened in store.tabs.contains { $0.id == opened.key } }
        openedBy[id] = caller
        if request.background != true {
            store.activate(.tab(id))
        } else if request.operation == .open {
            store.selectedTabID = previous
        }
        return ControlResponse(tab: Self.shortID(id))
    }

    private func openPath(_ request: ControlRequest, for caller: UUID) async -> ControlResponse {
        guard let path = request.path, path.hasPrefix("/") else { return .failure("Missing absolute path") }

        let probe = await Task.detached { () -> (exists: Bool, isDirectory: Bool) in
            var flag: ObjCBool = false
            let exists = assertingOffMain { FileManager.default.fileExists(atPath: path, isDirectory: &flag) }
            return (exists, flag.boolValue)
        }.value
        guard probe.exists else { return .failure("No such path \(path)") }
        guard probe.isDirectory else { return .failure("\(path) is a file, and Berth opens folders only") }

        let id: UUID
        if let shown = store.tabs.first(where: { $0.kind == .claude && $0.folder == path }) {
            id = shown.id
        } else {
            let agent = Store.defaultAgent
            guard let opened = store.openSession(agent, cwd: path, checkout: .main, selectsTab: false) else { return .failure("Couldn’t open a \(agent.harness.name) session in \(path)") }

            id = opened
            openedBy = openedBy.filter { opened in store.tabs.contains { $0.id == opened.key } }
            openedBy[id] = caller
        }
        if request.background != true { store.activate(.tab(id)) }
        return ControlResponse(tab: Self.shortID(id))
    }

    private func openURL(_ request: ControlRequest, for caller: UUID) -> ControlResponse {
        var url = request.url.flatMap { WebAddress.agentURL($0, relativeTo: "/") }
        var allowsURL = url != nil
        #if DEBUG
        if Snapshot.output != nil, Snapshot.probesBrowserFocus, request.url == Snapshot.browserFocusPage.absoluteString {
            url = Snapshot.browserFocusPage
            allowsURL = true
        }
        #endif
        guard allowsURL || (request.operation == .browserOpen && request.url == nil) else { return .failure(WebAddress.agentURLError) }
        guard let session = browserSession(for: caller) else { return .failure(Self.noBrowserSession) }

        let browser = store.browser
        let key = BrowserModel.key(of: session)
        let foreground = request.background != true
        let selects = foreground && (browser.sessionKey != key || store.canShowAgentBrowser(in: key))
        let tab = browser.open(url, in: key, selects: selects, fromAgent: true)
        if foreground {
            deferredBrowserSelections[key] = selects ? nil : (tab.id, browser.selectedIDs[key])
            if selects { store.showAgentBrowser(in: session) }
        }
        return ControlResponse(text: "Opened \(url?.absoluteString ?? "a blank tab") in the session’s browser")
    }

    func browserSession(for caller: UUID) -> Tab? {
        guard let tab = store.tabs.first(where: { $0.id == caller }) else { return nil }

        if tab.kind == .claude { return tab }

        return store.tabs.first { $0.kind == .claude && $0.id == tab.parentTabID }
    }

    private func browser(_ request: ControlRequest, for caller: UUID) async -> ControlResponse {
        guard let session = browserSession(for: caller) else { return .failure(Self.noBrowserSession) }

        let key = BrowserModel.key(of: session)
        let tabs = store.browser.tabs(in: key)
        let selected = store.browser.selectedIDs[key]
        if let deferred = deferredBrowserSelections[key],
           deferred.visible != selected || !tabs.contains(where: { $0.id == deferred.tab }) {
            deferredBrowserSelections[key] = nil
        }
        let activeID = deferredBrowserSelections[key]?.tab ?? selected
        let active = tabs.first { $0.id == activeID } ?? tabs.last
        if request.operation == .browserTabs {
            return ControlResponse(browserTabs: tabs.map { tab in
                ControlBrowserTab(id: Self.shortID(tab.id), title: tab.displayTitle, url: tab.url?.absoluteString, loading: tab.isLoading, active: tab === active)
            })
        }

        let tab: BrowserTab
        if let id = request.tab {
            let matches = tabs.filter { !id.isEmpty && $0.id.uuidString.lowercased().hasPrefix(id.lowercased()) }
            guard matches.count == 1, let match = matches.first else {
                return .failure(matches.isEmpty ? "No browser tab \(id) in this session" : "\(id) matches more than one browser tab in this session")
            }

            tab = match
        } else {
            guard let active else { return .failure("This session has no browser tabs. Open one with berth open-url.") }

            tab = active
        }

        tab.isDrivenByAgent = true
        switch request.operation {
        case .browserURL: return ControlResponse(text: tab.url?.absoluteString ?? "")

        case .browserReload:
            tab.reload()
            return ControlResponse()

        case .browserNavigate:
            guard let url = request.url.flatMap({ WebAddress.agentURL($0, relativeTo: "/") }) else { return .failure(WebAddress.agentURLError) }

            tab.load(url)
            return ControlResponse()

        case .browserConsole: return tab.console(since: request.since)

        case .browserText, .browserHTML, .browserSnapshot:
            do {
                let content: BrowserPageContent = switch request.operation {
                case .browserHTML: .html(request.selector)
                case .browserSnapshot: .snapshot
                default: .text
                }
                let text = try await tab.pageContent(content)
                guard browserSessionContains(tab, session: session.id, caller: caller) else { return .failure(Self.browserTabLeftSession) }

                return ControlResponse(text: text)
            } catch {
                return .failure(error.localizedDescription)
            }

        case .browserScreenshot:
            guard let path = request.path, path.hasPrefix("/") else { return .failure("Missing absolute screenshot path") }

            do {
                let png = try await tab.screenshot(fullPage: request.fullPage == true, fallbackSize: store.browser.lastPaneSize)
                guard browserSessionContains(tab, session: session.id, caller: caller) else { return .failure(Self.browserTabLeftSession) }

                try png.write(to: URL(filePath: path), options: .atomic)
                return ControlResponse(text: path)
            } catch {
                return .failure(error.localizedDescription)
            }

        case .browserClick, .browserFill, .browserType, .browserPress, .browserSelect, .browserHover, .browserScroll, .browserWait, .browserBack, .browserForward, .browserEval:
            let response = await interact(request, with: tab) { self.browserSessionContains(tab, session: session.id, caller: caller) }
            guard browserSessionContains(tab, session: session.id, caller: caller) else { return .failure(Self.browserTabLeftSession) }

            return response

        default: return .failure("Unknown browser operation")
        }
    }

    private func interact(_ request: ControlRequest, with tab: BrowserTab, isInSession: @escaping () -> Bool) async -> ControlResponse {
        let view = tab.webView
        if view.window == nil, view.frame.isEmpty { view.setFrameSize(store.browser.lastPaneSize) }

        let canUseView = { isInSession() && view === tab.loadedWebView }
        let action = String(request.operation.rawValue.dropFirst("browser-".count))
        if request.operation == .browserWait {
            let response = await waitForPage(request, in: tab, view: view, canUseView: canUseView)
            return canUseView() ? response : .failure(Self.browserTabLeftSession)
        }

        await tab.waitForNavigation(in: view)
        guard canUseView() else { return .failure(Self.browserTabLeftSession) }

        let window = view.window
        let responder = window?.firstResponder
        tab.beginAgentInteraction(in: view)
        defer {
            tab.endAgentInteraction(in: view)
            if let window, view.window === window, let current = window.firstResponder as? NSView,
               current.isDescendant(of: view), current !== responder {
                if let responder = responder as? NSView, responder.window === window {
                    window.makeFirstResponder(responder)
                } else if responder === window {
                    window.makeFirstResponder(nil)
                }
            }
        }

        let url = view.url
        let historyItem = view.backForwardList.currentItem
        let sequence = tab.navigationSequence
        do {
            if request.operation == .browserEval {
                guard let script = request.text else { return .failure("Missing JavaScript body") }

                let value = try await BrowserInteraction.evaluate(script, in: view)
                guard canUseView() else { return .failure(Self.browserTabLeftSession) }

                return ControlResponse(text: value)
            }
            let target: String?
            let notes: [String]?
            switch request.operation {
            case .browserBack, .browserForward:
                let back = request.operation == .browserBack
                guard back ? view.canGoBack : view.canGoForward else { return .failure("No page to go \(action) to") }

                _ = back ? view.goBack() : view.goForward()

                target = nil
                notes = nil

            default:
                let result = try await BrowserInteraction.perform(action, request: request, in: view)
                guard canUseView() else { return .failure(Self.browserTabLeftSession) }

                target = result.target
                notes = result.notes
            }
            try await Task.sleep(for: .milliseconds(300))
            guard canUseView() else { return .failure(Self.browserTabLeftSession) }

            let navigating = tab.isNavigating
            if navigating {
                await tab.waitForNavigation(in: view)
                guard canUseView() else { return .failure(Self.browserTabLeftSession) }
            }
            let navigated = navigating || tab.navigationSequence != sequence || view.url != url || view.backForwardList.currentItem !== historyItem
            return try BrowserInteraction.outcome(action, target: target, in: view, navigated: navigated, notes: notes)
        } catch {
            guard canUseView() else { return .failure(Self.browserTabLeftSession) }

            return .failure(error.localizedDescription)
        }
    }

    private func waitForPage(_ request: ControlRequest, in tab: BrowserTab, view: WKWebView, canUseView: () -> Bool) async -> ControlResponse {
        guard let condition = BrowserInteraction.Wait(request) else { return .failure("Pass one browser wait condition") }

        let url = view.url
        let sequence = tab.navigationSequence
        let start = ProcessInfo.processInfo.systemUptime
        let longEnough = if case let .milliseconds(milliseconds) = condition { max(10, Double(milliseconds) / 1000) } else { 10.0 }
        let timeout = request.timeout ?? longEnough
        guard timeout.isFinite, timeout >= 0 else { return .failure("Pass a nonnegative timeout in seconds") }

        do {
            while true {
                let matched: Bool
                switch condition {
                case let .milliseconds(milliseconds):
                    matched = ProcessInfo.processInfo.systemUptime - start >= Double(milliseconds) / 1000 && Double(milliseconds) / 1000 <= timeout

                case let .url(substring):
                    matched = view.url?.absoluteString.contains(substring) ?? (!tab.isNavigating && "about:blank".contains(substring))

                case .load where tab.isNavigating: matched = false

                default:
                    matched = try await condition.matches(in: view, navigating: { tab.isNavigating })
                    guard canUseView() else { return .failure(Self.browserTabLeftSession) }
                }
                if matched {
                    return try BrowserInteraction.outcome("wait", target: condition.description, in: view, navigated: tab.navigationSequence != sequence || view.url != url)
                }
                let remaining = timeout - (ProcessInfo.processInfo.systemUptime - start)
                guard remaining > 0 else { return .failure("Timed out waiting for \(condition.description)") }

                let delay = if case let .milliseconds(milliseconds) = condition {
                    min(0.1, remaining, max(0, Double(milliseconds) / 1000 - (ProcessInfo.processInfo.systemUptime - start)))
                } else {
                    min(0.1, remaining)
                }
                try await Task.sleep(for: .seconds(delay))
                guard canUseView() else { return .failure(Self.browserTabLeftSession) }
            }
        } catch {
            guard canUseView() else { return .failure(Self.browserTabLeftSession) }

            return .failure(error.localizedDescription)
        }
    }

    private func browserSessionContains(_ tab: BrowserTab, session: UUID, caller: UUID) -> Bool {
        guard let current = browserSession(for: caller), current.id == session else { return false }

        return store.browser.tabs(in: BrowserModel.key(of: current)).contains { $0 === tab }
    }

    private func capture(_ tab: Tab) async -> ControlResponse {
        guard tab.isHosted, let socket = store.hostSocket(of: tab.id) else {
            return .failure("Capture is unsupported for this tab: Berth can only read tabs opened with Keep sessions running when Berth quits on")
        }
        guard let bytes = await Task.detached(operation: { SessionHost.dump(socketPath: socket) }).value else { return .failure("The tab’s session host didn’t answer") }

        return ControlResponse(text: TerminalText.plain(bytes))
    }

    private func wait(for id: UUID, timeout: Double?, drivesChild: Bool) async -> ControlResponse {
        let child = id.uuidString
        if drivesChild {
            store.controlDrives.beginWait(child)
            store.refreshControlDrives()
        }
        defer {
            if drivesChild {
                store.controlDrives.endWait(child, now: .now)
                store.refreshControlDrives()
            }
        }

        if store.tabs.first(where: { $0.id == id })?.kind == .claude { return await waitForTurn(id, timeout: timeout) }

        let file = Self.exitsDirectory + "/" + id.uuidString
        let deadline = timeout.map { Date.now.addingTimeInterval($0) }
        while store.tabs.contains(where: { $0.id == id }) {
            if await Task.detached(operation: { assertingOffMain { FileManager.default.fileExists(atPath: file) } }).value { break }
            if let deadline, Date.now > deadline { return .failure("Timed out") }

            try? await Task.sleep(for: .milliseconds(200))
        }
        defer { try? FileManager.default.removeItem(atPath: file) }

        guard let status = Self.terminalExitStatus(of: id) else { return .failure("The tab closed without an exit status") }

        if store.tabs.contains(where: { $0.id == id && $0.taskTitle != nil && $0.parentTabID != nil }) { store.terminalTaskExitStatuses[id] = status }
        return ControlResponse(exit: status)
    }

    func sessionState(of tab: Tab) -> String? {
        guard tab.kind == .claude else { return nil }
        guard let sessionID = tab.sessionID else { return "starting" }

        return store.liveBySession[sessionID]?.controlState ?? (tab.opened.timeIntervalSinceNow > -20 ? "starting" : "exited")
    }

    func submit(_ text: String, to tab: Tab) async -> ControlResponse {
        guard !Task.isCancelled else { return .failure("Message cancelled") }

        let outcome = if let sessionID = tab.sessionID { await store.submit(text, files: [], to: sessionID) } else { await store.submit(text, files: [], toUnclaimedTab: tab.id) }
        if case let .refused(message) = outcome { return .failure(message) }

        pendingTurns[tab.id] = .now
        return ControlResponse()
    }

    func transcriptURL(of tab: Tab) async -> URL? {
        guard let sessionID = tab.sessionID else { return nil }

        if let url = store.sessionIndex(for: tab.agent).url(ofSession: sessionID) { return url }

        store.refresh()
        await store.waitForScan()
        return store.sessionIndex(for: tab.agent).url(ofSession: sessionID)
    }

    func pendingQuestion(of tab: Tab, live: LiveSession, transcript url: URL) async -> String {
        let harness = tab.agent.harness
        if let readApproval = harness.readApproval {
            let approval = await Task.detached { readApproval(url) }.value
            return approval.map { ControlSessionRead.describe($0, waitingFor: live.waitingFor) } ?? live.waitingFor ?? "waiting for an answer"
        }

        guard let read = harness.readTranscript, let entries = await Task.detached(operation: { read(url, nil, [])?.entries }).value else { return live.waitingFor ?? "waiting for an answer" }

        return ControlSessionRead.describe(PendingApproval.resolve(waitingFor: live.waitingFor, call: Turn.turns(from: entries).last?.openCall), waitingFor: live.waitingFor)
    }

    func read(_ tab: Tab, turns count: Int) async -> ControlResponse {
        guard tab.kind == .claude, let read = tab.agent.harness.readTranscript else { return .failure("Only a session tab has a transcript to read") }
        guard let url = await transcriptURL(of: tab) else { return .failure("The session hasn’t written a transcript yet. Try again in a moment.") }
        guard let entries = await Task.detached(operation: { read(url, nil, [])?.entries }).value else { return .failure("The session’s transcript couldn’t be read") }

        store.refreshLive()
        let live = tab.sessionID.flatMap { store.liveBySession[$0] }
        let state = live?.controlState ?? "exited"
        let pending = live.flatMap { $0.status == "waiting" ? $0 : nil }
        let question = if let pending { await pendingQuestion(of: tab, live: pending, transcript: url) } else { nil as String? }
        let turns = ControlSessionRead.turns(from: entries, last: count)
        return ControlResponse(text: ControlSessionRead.text(of: turns, pending: question, state: state), state: state, turns: turns, pending: question)
    }

    func waitForTurn(_ id: UUID, timeout: Double?) async -> ControlResponse {
        let deadline = timeout.map { Date.now.addingTimeInterval($0) }
        var sawWorking = false
        var liveSince: Date?
        var missingSince: Date?
        var state = "starting"
        while let tab = store.tabs.first(where: { $0.id == id }) {
            store.refreshLive()
            if let live = tab.sessionID.flatMap({ store.liveBySession[$0] }) {
                missingSince = nil
                liveSince = liveSince ?? .now
                state = live.controlState
                sawWorking = sawWorking || state == "working"
                if live.status == "waiting" {
                    pendingTurns[id] = nil
                    guard let url = await transcriptURL(of: tab) else { return ControlResponse(text: state, state: state, pending: live.waitingFor) }

                    return await ControlResponse(text: state, state: state, pending: pendingQuestion(of: tab, live: live, transcript: url))
                }
                if state == "idle", await hasStartedTurn(tab, sawWorking: sawWorking, liveSince: liveSince) {
                    pendingTurns[id] = nil
                    return ControlResponse(text: state, state: state)
                }
            } else {
                missingSince = missingSince ?? .now
                state = tab.sessionID == nil ? "starting" : "missing"
                if tab.sessionID != nil, Date.now.timeIntervalSince(missingSince ?? .now) > 5, tab.opened.timeIntervalSinceNow < -20 { break }
            }
            if let deadline, Date.now > deadline { return .failure("Timed out, the session is still \(state)") }

            try? await Task.sleep(for: .milliseconds(500))
        }
        pendingTurns[id] = nil
        return ControlResponse(text: "exited", state: "exited")
    }

    func hasStartedTurn(_ tab: Tab, sawWorking: Bool, liveSince: Date?) async -> Bool {
        guard let sentAt = pendingTurns[tab.id], !sawWorking, Date.now.timeIntervalSince(max(sentAt, liveSince ?? sentAt)) <= 20 else { return true }
        guard let url = await transcriptURL(of: tab), let read = tab.agent.harness.readTranscript, let entries = await Task.detached(operation: { read(url, nil, [])?.entries }).value else { return false }

        return entries.contains { $0.kind == .prompt && ($0.date ?? .distantPast) >= sentAt }
    }

    static func terminalExitStatus(of id: UUID) -> Int32? {
        // swiftlint:disable:next blocking_io - tiny exit status file, read only after the shell wrote it
        (try? String(contentsOfFile: exitsDirectory + "/" + id.uuidString, encoding: .utf8)).flatMap(Int32.init)
    }

    static func shortID(_ id: UUID) -> String {
        String(id.uuidString.lowercased().prefix(8))
    }
}
