import BerthCore
import BerthUI
import Foundation
import GhosttyTerminal
import Observation
import os

struct ConversationDraft {
    var text = ""
    var files: [URL] = []
    private(set) var numbers: [URL: Int] = [:]

    var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && files.isEmpty }

    var orderedFiles: [URL] {
        files.sorted { (text.range(of: token(for: $0))?.lowerBound ?? text.endIndex) < (text.range(of: token(for: $1))?.lowerBound ?? text.endIndex) }
    }

    static func isImage(_ url: URL) -> Bool {
        ["jpg", "jpeg", "png", "gif", "webp"].contains(url.pathExtension.lowercased())
    }

    private func token(for url: URL) -> String {
        numbers[url].map { "[Image #\($0)]" } ?? "\0"
    }

    mutating func attach(_ urls: [URL], afterImage lastSent: Int) -> String {
        var tokens: [String] = []
        for url in urls where !files.contains(url) {
            files.append(url)
            guard Self.isImage(url) else { continue }

            numbers[url] = max(numbers.values.max() ?? 0, lastSent) + 1
            tokens.append(token(for: url))
        }
        return tokens.joined(separator: " ")
    }

    mutating func remove(_ url: URL) {
        let token = token(for: url)
        files.removeAll { $0 == url }
        numbers[url] = nil
        text = text.replacing(token, with: "")
    }

    mutating func prune() {
        for url in files where numbers[url] != nil && !text.contains(token(for: url)) {
            files.removeAll { $0 == url }
            numbers[url] = nil
        }
    }
}

@Observable
final class ComposerDraft {
    @ObservationIgnored private(set) var value = ConversationDraft()
    private(set) var isEmpty = true
    private(set) var startsWithBang = false
    private(set) var files: [URL] = []
    private(set) var externalWrites = 0

    func edit(_ draft: ConversationDraft) {
        value = draft
        if draft.isEmpty != isEmpty { isEmpty = draft.isEmpty }
        if draft.text.hasPrefix("!") != startsWithBang { startsWithBang = draft.text.hasPrefix("!") }
        if draft.files != files { files = draft.files }
    }

    func replace(with draft: ConversationDraft) {
        externalWrites += 1
        edit(draft)
    }
}

@Observable
final class ConversationModel {
    let tabID: Tab.ID
    private(set) var turns: [Turn] = []
    @ObservationIgnored private(set) var details: [String: ToolCallDetails] = [:]
    @ObservationIgnored private var completedCalls: Set<String> = []
    private var transcriptTasks: [RemoteTask] = []
    private(set) var runningScripts: Set<String> = []
    private var shellTasks: [RemoteTask] = []
    private var processShells: [RemoteTask] = []
    private(set) var foreground: ProcessShells.Foreground?
    private var rolloutApproval: (live: LiveSession, approval: PendingApproval)?
    private var screenApproval: (sessionID: String, since: Double?, approval: PendingApproval)?
    private var reportedContext: RemoteContext?
    private(set) var isTurnOpen = false
    private(set) var permissionMode: String?
    private(set) var pickedMode: String?
    private(set) var lastChange = Date.now
    private(set) var queued: [String] = []
    private(set) var pending: [PendingPrompt] = []
    private(set) var hasLoaded = false
    private static let maxMissingTranscriptRetries = 10
    @ObservationIgnored private var missingTranscriptRetries = 0
    @ObservationIgnored private var missingTranscriptRetry: Task<Void, Never>?
    private(set) var earlierStart: Int?
    private(set) var isLoadingEarlier = false
    private(set) var isSending = false
    private(set) var pickedModel: ModelChoice?
    private var pickedModelSlug: (slug: String, date: Date)?
    private(set) var pickedEffort: EffortLevel?
    private(set) var advisorModel: String?
    var openSubagent: ConversationSubagentModel?
    var notice: String?
    var handoffWarning: String?

    @ObservationIgnored private unowned let store: Store
    @ObservationIgnored private var entries: [RemoteEntry] = []
    @ObservationIgnored private var tailTurns: [Turn] = []
    @ObservationIgnored private var earlierTurns: [Turn] = []
    @ObservationIgnored private var earlierDetails: [String: ToolCallDetails] = [:]
    @ObservationIgnored private var url: URL?
    @ObservationIgnored private var readEarlier: Harness.ReadEarlier?
    @ObservationIgnored private var imageLines: [String: Range<Int>] = [:]
    @ObservationIgnored private var end: Int?
    @ObservationIgnored private var queue: [String] = []
    @ObservationIgnored private var activity = TranscriptActivity(scope: .sinceLastCompaction)
    @ObservationIgnored private var modeClicks = 0
    @ObservationIgnored private var modeBeforeClicks: String?
    @ObservationIgnored private var modeRecordsBeforeClicks = 0
    @ObservationIgnored private var agentLogs: [String: AgentLog] = [:]
    @ObservationIgnored private var isReading = false
    @ObservationIgnored private var needsRead = false
    @ObservationIgnored private var watcher: FileWatcher?
    @ObservationIgnored private(set) lazy var openAgentAction = OpenAgentConversation { [weak self] in self?.openAgent(agentID: $0, toolUseID: $1) }
    @ObservationIgnored private(set) lazy var toolOutputAction = ConversationToolOutput { [weak self] in await self?.toolOutput(of: $0) }
    @ObservationIgnored private(set) lazy var promptImageAction = PromptImageLoader { [weak self] in await self?.promptImage(entryID: $0, index: $1) }

    init(tabID: Tab.ID, store: Store) {
        self.tabID = tabID
        self.store = store
        let folder = store.tabs.first { $0.id == tabID }?.cwd
        let claudeDirectory = Store.claudeDirectory
        Task {
            advisorModel = await Task.detached { AdvisorModel.load(claudeDirectory: claudeDirectory, folder: folder) }.value
        }
    }

    var workingLabel: String {
        guard turns.last?.openCall?.kind == .advisor else { return "Working" }

        return advisorModel.map { "Advising using \($0)" } ?? "Advising"
    }

    var context: RemoteContext? {
        guard let tab = store.tabs.first(where: { $0.id == tabID }) else { return nil }
        guard !tab.agent.harness.usesTranscriptActivity else { return reportedContext }
        guard let sessionID = tab.sessionID, let summary = store.sessionsByID[sessionID] else { return nil }

        return tab.agent.harness.summaryContext?(summary)
    }

    var pullRequestWatch: PullRequestWatch? {
        sessionID.flatMap { store.pullRequestWatch(for: $0) }
    }

    func stopWatching() async {
        guard let sessionID, !isSending else { return }

        isSending = true
        notice = nil
        defer { isSending = false }
        if case let .refused(message) = await store.stopWatching(sessionID) { notice = message }
    }

    var processShellIDs: Set<String> {
        Set(processShells.map(\.id)).subtracting(transcriptTasks.map(\.id))
    }

    func stopProcessShell(_ id: String) {
        guard let sessionID, let pid = store.liveBySession[sessionID]?.pid else { return }

        Task {
            _ = await Task.detached { await ProcessShells.stop(id: id, under: pid, session: sessionID) }.value
            refresh()
        }
    }

    var tasks: [RemoteTask] {
        let base = transcriptTasks + processShells.filter { processShellIDs.contains($0.id) }
        guard !shellTasks.isEmpty, let sessionID, let live = store.liveBySession[sessionID], live.status == "idle", live.reportsWaiting else { return base }

        return base + shellTasks
    }

    var pillTasks: [RemoteTask] {
        let delegates = store.delegateStates.compactMap { id, state -> RemoteTask? in
            guard state.parentTab == tabID, state.status.isRunning else { return nil }

            return RemoteTask(id: id.uuidString, kind: RemoteTask.agent, title: state.title, started: state.startedAt, agentType: state.agent.harness.name)
        }

        return tasks + store.runningTerminalTasks(of: tabID).map(RemoteTask.init(terminal:)) + delegates.sorted { $0.started < $1.started }
    }

    func approval(for live: LiveSession?, harness: Harness) -> PendingApproval? {
        guard let live, live.status == "waiting" else { return nil }
        guard harness.readApproval != nil else {
            let resolved = PendingApproval.resolve(waitingFor: live.waitingFor, call: turns.last?.openCall)
            guard resolved == .loading, let screenApproval, screenApproval.sessionID == live.sessionId, screenApproval.since == live.statusUpdatedAt else { return resolved }

            return screenApproval.approval
        }

        return rolloutApproval?.live == live ? rolloutApproval?.approval : nil
    }

    var entryCount: Int { entries.count }

    #if DEBUG
    var isWatchingTranscript: Bool { watcher?.isRunning == true }
    #endif

    private var sessionID: String? { store.tabs.first { $0.id == tabID }?.sessionID }

    func blocksSending(with live: LiveSession?) -> Bool {
        if harness?.supports(.sendsWhileWorking) == false { return live?.status == "busy" }

        return isTurnOpen && !(live?.reportsWaiting ?? false)
    }

    private var composerDraft: ComposerDraft { store.composerDraft(for: tabID) }

    var externalWrites: Int { composerDraft.externalWrites }

    var isDraftEmpty: Bool { composerDraft.isEmpty }

    var draftStartsWithBang: Bool { composerDraft.startsWithBang }

    var draftFiles: [URL] { composerDraft.files }

    var draft: ConversationDraft {
        get { composerDraft.value }
        set { composerDraft.replace(with: newValue) }
    }

    func attach(_ urls: [URL]) -> String {
        var draft = draft
        let lastSent = turns.lazy.compactMap { $0.prompt?.imageNumbers?.max() }.max() ?? 0
        let tokens = draft.attach(urls, afterImage: lastSent)
        self.draft = draft
        return tokens
    }

    func append(_ urls: [URL]) {
        let tokens = attach(urls)
        guard !tokens.isEmpty else { return }

        draft.text += (draft.text.isEmpty || draft.text.last?.isWhitespace == true ? "" : " ") + tokens + " "
    }

    func remove(_ url: URL) {
        var draft = draft
        draft.remove(url)
        self.draft = draft
    }

    func clearDraft() {
        draft = ConversationDraft()
    }

    func setText(_ text: String) {
        draft = edited(text)
    }

    func typeText(_ text: String) {
        let edited = edited(text)
        guard edited.text == text else { return draft = edited }

        composerDraft.edit(edited)
    }

    private func edited(_ text: String) -> ConversationDraft {
        var draft = draft
        draft.text = text.hasPrefix("!") && store.tabs.first(where: { $0.id == tabID })?.agent.harness.supports(.bashMode) == true ? "!" + text.dropFirst().drop(while: \.isWhitespace) : text
        draft.prune()
        return draft
    }

    private var startsOnFirstMessage: Bool {
        guard let tab = store.tabs.first(where: { $0.id == tabID }) else { return false }

        return tab.sessionID == nil && tab.agent.harness.claimsNewSession
    }

    func handOffAnyway() async {
        handoffWarning = nil
        guard !draft.isEmpty, !isSending, store.pendingHandoffs[tabID] != nil else { return }

        await handOff(draft.text)
    }

    private func handOff(_ text: String) async {
        handoffWarning = nil
        isSending = true
        notice = nil
        defer { isSending = false }

        if let refusal = await store.sendHandoff(from: tabID, message: text.trimmingCharacters(in: .whitespacesAndNewlines)) {
            notice = refusal
            return
        }
        draft = ConversationDraft()
    }

    func send() async {
        let sent = draft
        guard !sent.isEmpty, !isSending, allowsSendingCommand(sent.text) else { return }
        guard sessionID != nil || startsOnFirstMessage else {
            notice = "This session isn’t ready yet, so the message wasn’t sent. Try again in a moment."
            return
        }

        if let refusal = workingRefusal {
            notice = refusal
            return
        }

        if store.pendingHandoffs[tabID] != nil, !sent.text.hasPrefix("/"), !sent.text.hasPrefix("!") {
            if let warning = store.handoffWarning(from: tabID) {
                handoffWarning = warning
                return
            }

            return await handOff(sent.text)
        }

        isSending = true
        notice = nil
        draft = ConversationDraft()
        defer { isSending = false }

        let text = sent.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let sentAt = Date.now
        let imageFiles = sent.orderedFiles.filter(ConversationDraft.isImage)
        let images = await Task.detached { imageFiles.compactMap { try? Data(contentsOf: $0) }.compactMap { TranscriptImages.jpeg($0, maxPixel: 640, quality: 0.7) } }.value
        let numbers = text.matches(of: PromptTextPart.imageToken).compactMap { Int($0.output.1) }
        if !text.isEmpty, text.split(whereSeparator: \.isWhitespace).first?.lowercased() != "/clear" { show(pending: text, sentAt: sentAt, images: images, imageNumbers: numbers.count == images.count ? numbers : nil, isSubmitting: true) }

        let outcome = if let sessionID { await store.submit(sent.text, files: sent.orderedFiles, to: sessionID) } else { await store.submit(sent.text, files: sent.orderedFiles, toUnclaimedTab: tabID) }
        guard case let .refused(message) = outcome else {
            store.suspendForDialog(afterSending: text, in: tabID)
            finishSubmitting(sentAt: sentAt)
            return
        }

        pending.removeAll { $0.sentAt == sentAt }
        notice = message
        if draft.isEmpty {
            draft = sent
        }
    }

    func send(prompt: String) async -> String? {
        guard !isSending else { return "The previous message is still being sent" }
        guard let sessionID else { return "This session isn’t ready yet, so the message wasn’t sent" }

        if let refusal = workingRefusal { return refusal }

        isSending = true
        defer { isSending = false }

        let sentAt = Date.now
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { show(pending: text, sentAt: sentAt, isSubmitting: true) }

        if case let .refused(message) = await store.submit(prompt, files: [], to: sessionID) {
            pending.removeAll { $0.sentAt == sentAt }
            return message
        }

        finishSubmitting(sentAt: sentAt)
        return nil
    }

    private var workingRefusal: String? {
        guard blocksSending(with: sessionID.flatMap { store.liveBySession[$0] }) else { return nil }

        let name = store.tabs.first { $0.id == tabID }?.agent.harness.name ?? "Agent"
        return "\(name) is working, so the message wasn’t sent. Stop it or wait for it to finish."
    }

    var canRecallQueued: Bool {
        !queued.isEmpty && draft.isEmpty && !isSending
    }

    func recallQueued() async {
        guard canRecallQueued, let sessionID else { return }

        let recalled = PendingPrompts.recall(queued, pending: pending)
        isSending = true
        defer { isSending = false }

        if case let .refused(message) = await store.recallQueued(recalled.text, in: sessionID) {
            notice = message
            return
        }

        pending = recalled.pending
        setText(draft.text.isEmpty ? recalled.text : recalled.text + "\n" + draft.text)
    }

    func show(pending text: String, sentAt: Date, images: [Data] = [], imageNumbers: [Int]? = nil, isSubmitting: Bool = false) {
        pending.append(PendingPrompt(text: text, sentAt: sentAt, images: images, imageNumbers: imageNumbers, isSubmitting: isSubmitting))
        reconcilePending()
        if !isSubmitting { expirePending() }
    }

    private func finishSubmitting(sentAt: Date) {
        guard let index = pending.firstIndex(where: { $0.sentAt == sentAt }) else { return }

        pending[index].isSubmitting = false
        pending[index].submittedAt = .now
        expirePending()
    }

    private func expirePending() {
        Task {
            while !pending.isEmpty, store.tabs.contains(where: { $0.id == tabID }) {
                try? await Task.sleep(for: .seconds(PendingPrompts.grace + 1))
                reconcilePending()
            }
        }
    }

    private var holdsPendingUntilRecorded: Bool {
        guard let tab = store.tabs.first(where: { $0.id == tabID }), !tab.agent.harness.usesTranscriptActivity else { return false }

        return store.liveBySession[tab.sessionID ?? ""]?.status != "idle"
    }

    private func reconcilePending(dequeued: [String] = []) {
        let kept = PendingPrompts.reconcile(pending, entries: entries, queued: queued, dequeued: dequeued, holding: holdsPendingUntilRecorded, now: .now)
        #if DEBUG
        for prompt in pending where !kept.contains(where: { $0.sentAt == prompt.sentAt }) {
            print("pending prompt \"\(prompt.text.prefix(20))\" dropped \(Int(Date.now.timeIntervalSince(prompt.sentAt) * 1000)) ms after send")
        }
        #endif
        if pending != kept { pending = kept }
    }

    func decline(waitingFor: String?, since: Double?) async {
        let sent = draft
        guard let sessionID, !sent.isEmpty, !isSending, allowsSendingCommand(sent.text) else { return }

        isSending = true
        notice = nil
        defer { isSending = false }

        if case let .refused(message) = store.press(.escape, in: sessionID, answering: waitingFor, since: since) {
            notice = message
            return
        }

        for _ in 0..<50 {
            try? await Task.sleep(for: .milliseconds(100))
            store.refreshLive()
            guard store.liveBySession[sessionID]?.status != "waiting" else { continue }

            draft = ConversationDraft()
            if case let .refused(message) = await store.submit(sent.text, files: sent.orderedFiles, to: sessionID) {
                notice = message
                if draft.isEmpty {
                    draft = sent
                }
            }
            return
        }
        let name = store.tab(forSession: sessionID)?.agent.harness.name ?? "Agent"
        notice = "\(name) is still waiting, so your message wasn’t sent"
    }

    private func allowsSendingCommand(_ text: String) -> Bool {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.hasPrefix("/"), let tab = store.tabs.first(where: { $0.id == tabID }), tab.kind != .shell,
              let command = SlashCommand.builtIns(for: tab.agent.harness).first(where: { $0.requiresArguments && $0.name == name.lowercased() }) else { return true }

        notice = "\(command.name) needs an argument"
        return false
    }

    func choose(_ setting: RemoteSessionSetting) async {
        guard let sessionID, let context, !isSending else { return }

        let current: RemoteSessionSetting
        switch setting {
        case .model:
            current = .model(pickedModel ?? ModelChoice(modelID: context.model) ?? .default)

        case .effort:
            guard let effort = (pickedEffort?.rawValue ?? context.effort).flatMap(EffortLevel.init) else {
                notice = "Effort is unknown until the agent has replied"
                return
            }

            current = .effort(effort)

        case .modelSlug:
            return
        }

        isSending = true
        notice = nil
        defer { isSending = false }

        if case let .refused(message) = await store.change(setting, from: current, in: sessionID) {
            notice = message
            return
        }

        switch setting {
        case let .model(choice): pickedModel = choice
        case let .effort(level): pickedEffort = level
        case .modelSlug: break
        }
    }

    var harness: Harness? { store.tabs.first { $0.id == tabID }?.agent.harness }

    var shownModelSlug: String? {
        guard let picked = pickedModelSlug, picked.date >= context?.date ?? .distantPast else { return nil }

        return picked.slug
    }

    func chooseModel(_ slug: String) async {
        guard let sessionID, !isSending else { return }

        isSending = true
        notice = nil
        defer { isSending = false }

        let started = Date.now
        if case let .refused(message) = await store.switchModel(slug, in: sessionID) {
            notice = message
            return
        }
        pickedModelSlug = (slug, started)
    }

    var shownPermissionMode: String? { pickedMode ?? permissionMode ?? store.trackedMode(of: tabID) }

    func cycleMode() {
        guard let sessionID, let shown = shownPermissionMode else { return }

        if harness?.modeTracking != nil {
            if case let .refused(message) = store.cycleMode(sessionID) { notice = message }
            return
        }

        let start = ContinuousClock.now
        let previous = pickedMode
        if modeClicks == 0 {
            modeBeforeClicks = shown
            modeRecordsBeforeClicks = activity.permissionModeRecords
        }
        modeClicks += 1
        pickedMode = store.permissionModeCycle.next(after: shown) ?? pickedMode
        guard case let .refused(message) = store.cycleMode(sessionID) else {
            composerLog.info("mode chip \(shown, privacy: .public) to \(self.pickedMode ?? "unknown", privacy: .public), key sent in \(ContinuousClock.now - start, privacy: .public)")
            return
        }

        modeClicks -= 1
        pickedMode = previous
        notice = message
    }

    func backgroundWait(with live: LiveSession?) -> BackgroundWait? {
        guard let sessionID, isWorking(with: live), let wait = store.backgroundWaits[sessionID], !tasks.isEmpty else { return nil }

        return BackgroundWait(tasks: RemoteTask.summary(of: tasks), since: wait.since)
    }

    func isWorking(with live: LiveSession?) -> Bool {
        live?.activity == .working || isTurnOpen && !(live?.reportsWaiting ?? false)
    }

    func interrupt() {
        guard let sessionID, case let .refused(message) = store.interrupt(sessionID) else { return }

        notice = message
    }

    func answer(_ key: RemoteKey, waitingFor: String?, since: Double?) {
        guard let sessionID, case let .refused(message) = store.press(key, in: sessionID, answering: waitingFor, since: since) else { return }

        notice = message
    }

    func answer(_ steps: [RemoteQuestion.Step], waitingFor: String?, since: Double?) async {
        for step in steps {
            guard let sessionID else { return }

            let outcome = switch step {
            case let .key(key): store.press(key, in: sessionID, answering: waitingFor, since: since)
            case let .text(text): store.pasteAnswer(text, in: sessionID, answering: waitingFor, since: since)
            }
            if case let .refused(message) = outcome {
                notice = message
                return
            }

            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    func toolOutput(of toolID: String) async -> RemoteToolOutput? {
        guard let url, let tab = store.tabs.first(where: { $0.id == tabID }) else { return nil }

        let read = tab.agent.harness.readToolOutput
        return await Task.detached { read(toolID, url) }.value
    }

    func promptImage(entryID: String, index: Int) async -> Data? {
        guard let url, let line = imageLines[TranscriptImages.promptImageID(entryID: entryID, index: index)] else { return nil }

        return await Task.detached { TranscriptImages.promptImage(entryID: entryID, index: index, in: url, line: line) }.value
    }

    func openAgent(agentID: String?, toolUseID: String?) {
        guard let sessionID = store.tabs.first(where: { $0.id == tabID })?.sessionID,
              let subagent = store.subagentModel(agentID: agentID, toolUseID: toolUseID, inSession: sessionID)
        else { return }

        if store.showSubagentTab(subagent.subagent, ofSession: sessionID) { return }

        openSubagent = subagent
    }

    func start() {
        guard let tab = store.tabs.first(where: { $0.id == tabID }) else { return }

        lastChange = .now
        let harness = tab.agent.harness
        watcher = FileWatcher(paths: [store.sessionIndex(for: tab.agent).root.path], latency: 0.3) { [weak self] paths in
            guard let self else { return }

            if harness.readTasks == nil, let sessionID, !paths.contains(where: { $0.contains(sessionID) }) { return }

            refresh()
        }
        refresh()
    }

    func pollProcesses() async {
        guard let harness = store.tabs.first(where: { $0.id == tabID })?.agent.harness else { return }

        let pollsShells = harness.supports(.backgroundTasks) && harness.readyTerminalProcess != nil
        guard pollsShells || harness.usesTranscriptActivity else { return }

        // swiftlint:disable:next polling_loop - process trees have no change event; the conversation view runs this only while it is shown
        while !Task.isCancelled {
            if pollsShells { await refreshShellTasks() }
            if harness.usesTranscriptActivity { await refreshForeground() }
            try? await Task.sleep(for: .seconds(2))
        }
    }

    func stop() {
        watcher = nil
        needsRead = false
        openSubagent = nil
        notice = nil
        pending.removeAll { $0.shellCommand == nil }
        shellTasks.removeAll()
        processShells.removeAll()
        foreground = nil
        pickedModel = nil
        pickedModelSlug = nil
        pickedEffort = nil
        pickedMode = nil
        modeClicks = 0
        rolloutApproval = nil
        screenApproval = nil
    }

    // A Code Mode script's inner question or permission has no transcript record until the script ends, so its dialog is read off the hidden terminal
    func readScreenApproval(for live: LiveSession) async {
        guard let terminal = store.tabs.first(where: { $0.id == tabID })?.terminal else { return }

        var approval = PendingApproval.unrepresentable(reason: "terminal screen unreadable")
        for _ in 0..<12 where !Task.isCancelled {
            approval = terminal.visibleLines.map(ClaudeScreenDialog.approval) ?? .unrepresentable(reason: "terminal screen unreadable")
            guard case .unrepresentable = approval else { break }

            try? await Task.sleep(for: .milliseconds(250))
        }
        guard !Task.isCancelled, store.liveBySession[live.sessionId] == live else { return }

        screenApproval = (live.sessionId, live.statusUpdatedAt, approval)
    }

    private func refreshForeground() async {
        guard let sessionID, let live = store.liveBySession[sessionID], live.status == "busy" else {
            if foreground != nil { foreground = nil }
            return
        }

        let pid = live.pid
        let found = await Task.detached { ProcessShells.foreground(under: pid, session: sessionID) }.value
        if found != foreground { foreground = found }
    }

    private func refreshShellTasks() async {
        guard let tab = store.tabs.first(where: { $0.id == tabID }), let sessionID = tab.sessionID,
              let process = tab.agent.harness.readyTerminalProcess?(tab.terminal.title),
              let rollout = store.sessionIndex(for: tab.agent).url(ofSession: sessionID)
        else {
            if !shellTasks.isEmpty { shellTasks = [] }
            return
        }

        #if DEBUG
        if let tasks = store.fakeTerminalTasks[sessionID] {
            if tasks != shellTasks { shellTasks = tasks }
            return
        }
        #endif

        let socket = store.hostSocket(of: tabID)
        let isHosted = tab.isHosted
        let found = await Task.detached {
            let root: Int32
            if isHosted {
                guard let socket, let host = SessionHost.probe(socketPath: socket) else { return [RemoteTask]() }

                root = host.child
            } else {
                root = ProcessInfo.processInfo.processIdentifier
            }
            return ProcessAncestry.terminalTasks(for: rollout, under: root, named: process.name, excluding: process.excludedChildren)
        }.value
        guard !Task.isCancelled, let current = store.tab(forSession: sessionID), current.id == tabID else { return }

        let tasks = current.agent.harness.readyTerminalProcess?(current.terminal.title) == nil ? [] : found
        if tasks != shellTasks { shellTasks = tasks }
    }

    private func retryMissingTranscript(sessionID: String) {
        guard missingTranscriptRetries < Self.maxMissingTranscriptRetries else {
            conversationLog.info("no transcript for session \(sessionID, privacy: .public) after \(self.missingTranscriptRetries, privacy: .public) retries, giving up")
            hasLoaded = true
            return
        }
        guard missingTranscriptRetry == nil else { return }

        missingTranscriptRetries += 1
        conversationLog.info("no transcript for session \(sessionID, privacy: .public) yet, retry \(self.missingTranscriptRetries, privacy: .public)")
        missingTranscriptRetry = Task {
            try? await Task.sleep(for: .seconds(1))
            missingTranscriptRetry = nil
            refresh()
        }
    }

    func refresh() {
        guard !isReading else {
            needsRead = true
            return
        }
        guard let tab = store.tabs.first(where: { $0.id == tabID }), let sessionID = tab.sessionID else {
            hasLoaded = true
            return
        }

        let harness = tab.agent.harness
        let live = store.liveBySession[sessionID]
        let index = store.sessionIndex(for: tab.agent)
        guard let harnessRead = harness.readTranscript else {
            hasLoaded = true
            return
        }
        guard let url = index.url(ofSession: sessionID) else {
            if harness.readApproval != nil, let live, live.status == "waiting" { rolloutApproval = (live, .loading) }
            retryMissingTranscript(sessionID: sessionID)
            return
        }

        missingTranscriptRetries = 0
        readEarlier = harness.readEarlier

        let readTranscript: Harness.ReadTranscript = if harness.usesTranscriptActivity {
            { url, offset, queue in TranscriptTail.read(url, after: offset, queue: queue, includesCompaction: true) }
        } else {
            harnessRead
        }

        isReading = true
        needsRead = false
        let isSameFile = url == self.url
        let after = isSameFile ? end : nil
        let queue = queue
        let previous = isSameFile ? activity : TranscriptActivity(scope: .sinceLastCompaction)
        let previousLogs = isSameFile ? agentLogs : [:]
        let root = index.root
        let claudePID = live?.pid
        let recordedTasks = Set(transcriptTasks.map(\.id))
        let catalogDirectory = Store.claudeDirectory.appending(path: "cache/model-catalog")
        Task {
            let began = ContinuousClock.now
            let chunk = await Task.detached { readTranscript(url, after, queue) }.value
            conversationLog.info("read \(url.lastPathComponent, privacy: .public) after \(after ?? -1, privacy: .public) in \(ContinuousClock.now - began, privacy: .public), chunk \(chunk == nil ? "nil" : "ok", privacy: .public), entries \(chunk?.entries.count ?? 0, privacy: .public), prompts \(chunk?.entries.count { $0.kind == .prompt } ?? 0, privacy: .public), start \(chunk?.start ?? 0, privacy: .public), end \(chunk?.end ?? 0, privacy: .public), same session \(self.sessionID == sessionID, privacy: .public)")
            if self.sessionID == sessionID { ConversationPerfCounters.time("apply") { apply(chunk, url: url) } }

            let (result, tasks, approval, shells) = await Task.detached {
                let result = harness.usesTranscriptActivity ? TranscriptActivity.report(url, previous: previous, logs: previousLogs, live: live, catalogDirectory: catalogDirectory, isProcessGone: { output in claudePID.map { ProcessAncestry.isOutputGone(output, under: $0) } ?? false }) : nil
                let tasks = harness.supports(.backgroundTasks) ? harness.readTasks?(root, url) : nil
                let approval = live?.status == "waiting" ? harness.readApproval?(url) : nil
                let hasRunningAgent = (result?.report.tasks ?? []).contains { $0.kind == RemoteTask.agent }
                let shells: [RemoteTask]? = if !harness.usesTranscriptActivity {
                    nil
                } else if live == nil {
                    []
                } else if let claudePID {
                    ProcessShells.running(under: claudePID, session: sessionID, transcript: hasRunningAgent || live?.status == "busy" || live?.status == "waiting" ? url : nil, recorded: recordedTasks)
                } else {
                    nil
                }
                return (result, tasks, approval, shells)
            }.value
            isReading = false
            if self.sessionID == sessionID {
                if harness.readApproval != nil, live == store.liveBySession[sessionID] {
                    let updated: PendingApproval = approval ?? .loading
                    if let live, live.status == "waiting" {
                        if rolloutApproval?.live != live || rolloutApproval?.approval != updated { rolloutApproval = (live, updated) }
                    } else if rolloutApproval != nil {
                        rolloutApproval = nil
                    }
                }
                if let tasks, transcriptTasks != tasks { transcriptTasks = tasks }
                if let shells, processShells != shells { processShells = shells }
                if let result { apply(result) }
            }
            if needsRead { refresh() }
        }
    }

    private func apply(_ result: (activity: TranscriptActivity, logs: [String: AgentLog], report: RemoteActivity)) {
        activity = result.activity
        if permissionMode != result.activity.permissionMode { permissionMode = result.activity.permissionMode }
        if modeClicks > 0, result.activity.permissionModeRecords != modeRecordsBeforeClicks {
            if modeClicks == 1, let from = modeBeforeClicks, let to = result.activity.permissionMode, from != to { store.permissionModeCycle.learn(from: from, to: to) }
            composerLog.info("mode chip reported \(result.activity.permissionMode ?? "none", privacy: .public) after \(self.modeClicks, privacy: .public) clicks, shown \(self.pickedMode ?? "none", privacy: .public)")
            pickedMode = nil
            modeClicks = 0
        }
        agentLogs = result.logs
        if transcriptTasks != result.report.tasks { transcriptTasks = result.report.tasks }
        let scripts = result.activity.runningScripts
        if runningScripts != scripts { runningScripts = scripts }
        if reportedContext != result.report.context {
            if reportedContext?.model != result.report.context?.model || reportedContext?.date != result.report.context?.date { pickedModel = nil }
            if reportedContext?.effort != result.report.context?.effort { pickedEffort = nil }
            reportedContext = result.report.context
        }
    }

    private func apply(_ chunk: TranscriptTail.Chunk?, url: URL) {
        hasLoaded = true
        guard let chunk else { return }

        self.url = url
        imageLines = (chunk.isContinuation ? imageLines : [:]).merging(chunk.imageLines) { $1 }
        end = chunk.end
        queue = chunk.queue
        let previousCount = entries.count
        let wasTurnOpen = isTurnOpen
        if let open = chunk.isTurnOpen {
            let newest = chunk.entries.compactMap(\.date).max() ?? .distantPast
            isTurnOpen = open && (chunk.isContinuation || newest > Date.now.addingTimeInterval(-3600))
        }
        if queued != chunk.queuedPrompts { queued = chunk.queuedPrompts }
        let added = chunk.isContinuation ? chunk.entries.filter { entry in !entry.isError || entry.kind != .reply || !entries.contains { $0.id == entry.id } } : chunk.entries
        if !chunk.isContinuation || !added.isEmpty {
            if !chunk.isContinuation {
                entries.removeAll()
                details.removeAll()
                completedCalls.removeAll()
                earlierTurns.removeAll()
                earlierDetails.removeAll()
                earlierStart = chunk.start > 0 ? chunk.start : nil
            }
            entries.append(contentsOf: added)
            if chunk.isContinuation, let continued = Turn.continuing(tailTurns, with: added) {
                tailTurns = continued
                turns = earlierTurns + tailTurns
            } else {
                rebuildTurns()
            }
        }
        if entries.count > previousCount || isTurnOpen != wasTurnOpen { lastChange = .now }
        reconcilePending(dequeued: chunk.dequeuedPrompts)
        if !chunk.dequeuedPrompts.isEmpty { expirePending() }
        if !chunk.isContinuation, earlierStart != nil, !chunk.entries.contains(where: { $0.kind == .prompt }) { Task { await showEarlierUntilPrompt() } }
    }

    private func showEarlierUntilPrompt() async {
        for _ in 0..<4 where earlierStart != nil && !turns.contains(where: { $0.prompt != nil }) {
            await showEarlier()
        }
    }

    func showEarlier() async {
        guard let url, let readEarlier, let before = earlierStart, !isLoadingEarlier else { return }

        isLoadingEarlier = true
        defer { isLoadingEarlier = false }

        let loaded = await Task.detached { () -> (start: Int, imageLines: [String: Range<Int>], turns: [Turn], details: [String: ToolCallDetails])? in
            guard let chunk = readEarlier(url, before, TranscriptTail.earlierBytes) else { return nil }

            let turns = Turn.turns(from: chunk.entries)
            return (chunk.start, chunk.imageLines, turns, Dictionary(Self.calls(in: turns).map { ($0.id, $0.details) }) { $1 })
        }.value
        guard let loaded, self.url == url, earlierStart == before else { return }

        imageLines.merge(loaded.imageLines) { $1 }
        earlierDetails.merge(loaded.details) { $1 }
        details.merge(loaded.details) { $1 }
        earlierTurns = loaded.turns + earlierTurns
        earlierStart = loaded.start > 0 ? loaded.start : nil
        turns = earlierTurns + tailTurns
    }

    private nonisolated static func calls(in turns: [Turn]) -> [ToolCall] {
        turns.flatMap { turn in
            turn.parts.flatMap { part -> [ToolCall] in
                switch part {
                case let .work(calls), let .cards(calls): calls
                case .reply: []
                }
            }
        }
    }

    private func rebuildTurns() {
        tailTurns = ConversationPerfCounters.time("turns") { Turn.turns(from: entries) }
        turns = earlierTurns + tailTurns
        var currentDetails = earlierDetails
        var currentCompleted: Set<String> = []
        for call in Self.calls(in: tailTurns) {
            currentDetails[call.id] = if let cached = details[call.id], call.result == nil || completedCalls.contains(call.id) { cached } else { call.details }
            if call.result != nil { currentCompleted.insert(call.id) }
        }
        details = currentDetails
        completedCalls = currentCompleted
    }
}
