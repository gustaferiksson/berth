import BerthCore
import Foundation
import GhosttyTerminal

struct DelegateRecord: Codable {
    enum CodingKeys: String, CodingKey {
        case parent, agent, title, model, startedAt, initialPrompt, isCancelled, cancellationNote, wasInterrupted
        case reports, reportedReply, reportedStatus, sentAt, hasLanded, lastStatus, lastSummary, settledAt
    }

    let parent: Tab.ID
    let agent: Agent
    let title: String?
    let model: String?
    var startedAt = Date.now
    var initialPrompt: String?
    var isCancelled = false
    var cancellationNote: String?
    var wasInterrupted = false
    var delivery: Task<ControlResponse, Never>?
    var reports = 0
    var reportedReply: String?
    var reportedStatus: DelegateStatus?
    var sentAt = Date.now
    var hasLanded = false
    var lastStatus = DelegateStatus.starting
    var lastSummary: String?
    var settledAt: Date?
    var repliedAt = Date.distantPast
    var backgroundCheck: (live: LiveSession?, running: Bool, at: Date)?
    var backgroundSince: Date?
}

private enum DelegateDelivery {
    case response, wake
}

extension ControlService {
    private static let deliveryWait = 30.0 * 60
    private static let replyRefresh = 5.0
    private static let backgroundRecheck = 5.0
    private static let channelPoll = 25.0
    private static let channelFallback = 20.0

    func handleDelegate(_ request: ControlRequest, for caller: Tab.ID) async -> ControlResponse {
        guard let parent = browserSession(for: caller) else { return .failure("Only an agent session can delegate") }

        switch request.operation {
        case .capabilities: return await capabilities(for: parent)

        case .delegateTask: return await startDelegate(request, from: parent)

        case .delegateInbox: return await channelWakes(for: parent)

        case .delegateList:
            let owned = delegates.filter { $0.value.parent == parent.id }.keys.sorted { $0.uuidString < $1.uuidString }
            var listed: [ControlDelegate] = []
            for id in owned { await listed.append(snapshot(of: id, withSummary: false)) }
            return ControlResponse(delegates: listed)

        default: break
        }
        guard let reference = request.tab, !reference.isEmpty else { return .failure("Missing delegateId") }

        let matches = delegates.filter { $0.value.parent == parent.id && $0.key.uuidString.lowercased().hasPrefix(reference.lowercased()) }.keys
        guard matches.count == 1, let id = matches.first else { return .failure(matches.isEmpty ? "No delegate \(reference) of yours" : "\(reference) matches more than one delegate") }

        if delegates[id]?.lastStatus == .takenOver, request.operation != .delegateStatus { return .failure(DelegatePolicy.takeoverNote) }

        switch request.operation {
        case .delegateStatus: return await ControlResponse(delegate: snapshot(of: id, delivery: .response))

        case .delegateWait: return await ControlResponse(delegate: settled(id, within: DelegatePolicy.waitSeconds(request.timeout)))

        case .delegateCancel: return await cancelDelegate(id)

        default: return await followUp(request.text ?? "", to: id)
        }
    }

    private func capabilities(for parent: Tab) async -> ControlResponse {
        var harnesses: [ControlCapabilities.Harness] = []
        for agent in Agent.allCases {
            let harness = agent.harness
            let enabled = Store.isEnabled(agent)
            let models = enabled ? await harness.launchModels().map { ControlCapabilities.Model(slug: $0.slug, title: $0.title, efforts: $0.efforts) } : []
            harnesses.append(ControlCapabilities.Harness(id: agent.rawValue, name: harness.name, enabled: enabled, isParentHarness: agent == parent.agent, supportsWorktree: harness.supports(.worktrees), models: models))
        }
        return ControlResponse(capabilities: ControlCapabilities(harnesses: harnesses))
    }

    private func startDelegate(_ request: ControlRequest, from parent: Tab) async -> ControlResponse {
        guard let prompt = request.text, prompt.contains(where: { !$0.isWhitespace }) else { return .failure("prompt is required") }

        let agent = request.agent ?? parent.agent
        let name = agent.harness.name
        guard Store.isEnabled(agent) else { return .failure("\(name) is disabled. Turn on Enabled in Settings > General > \(name).") }

        let options = request.delegate ?? ControlDelegateOptions()
        let title = DelegatePolicy.childTitle(title: options.title, prompt: prompt)
        guard options.permission == nil || options.permission == "inherit" else { return .failure("permission must be inherit") }

        let startsInPlan: Bool
        do {
            startsInPlan = try DelegatePermission.startsInPlan(parentMode: store.conversationModels[parent.id]?.shownPermissionMode ?? store.trackedMode(of: parent.id), child: agent)
        } catch {
            return .failure(error.message)
        }

        let launch = LaunchOptions(model: options.model, effort: options.effort, startsInPlan: startsInPlan, trustsFolder: true)
        guard launch.model == options.model, launch.effort == options.effort else { return .failure("model and effort may only hold letters, digits, dots, dashes and underscores") }

        let id: Tab.ID
        do {
            startingChildren[parent.id, default: 0] += 1
            defer { startingChildren[parent.id, default: 1] -= 1 }

            var running = 0
            for (id, record) in delegates where record.parent == parent.id {
                if await status(of: id).isRunning { running += 1 }
            }
            if let refusal = DelegatePolicy.refusal(runningChildren: running + (startingChildren[parent.id] ?? 1) - 1, parentDepth: store.delegationChain(of: parent).count - 1) { return .failure(refusal) }

            let cwd = request.cwd ?? parent.folder
            let isDirectory = await Task.detached {
                var flag: ObjCBool = false
                return assertingOffMain { FileManager.default.fileExists(atPath: cwd, isDirectory: &flag) } && flag.boolValue
            }.value
            guard isDirectory else { return .failure("No folder \(cwd)") }

            let isolation = options.isolation ?? "shared"
            guard isolation == "shared" || isolation == "worktree" else { return .failure("isolation must be shared or worktree") }
            guard isolation == "shared" || Store.canStartInWorktree(agent, in: cwd) else { return .failure("\(name) can't start in a worktree here: \(cwd) needs to be a git repository and \(name) needs worktree support. Use isolation shared.") }

            let wrapped = DelegatePolicy.childPrompt(prompt)
            let startsWithPrompt = agent.harness.launchPromptVariable != nil
            guard let opened = store.openSession(agent, cwd: cwd, checkout: isolation == "worktree" ? .worktree : .main, pasting: startsWithPrompt ? wrapped : nil, options: launch, selectsTab: false) else { return .failure("Couldn’t open a \(name) session in \(cwd)") }

            id = opened
            openedBy = openedBy.filter { opened in store.tabs.contains { $0.id == opened.key } }
            openedBy[id] = parent.id
            pendingTurns[id] = .now
            let startedAt = store.tabs.first { $0.id == id }?.opened ?? .now
            let record = DelegateRecord(parent: parent.id, agent: agent, title: title, model: options.model, startedAt: startedAt, initialPrompt: startsWithPrompt ? nil : wrapped, sentAt: startedAt)
            delegates[id] = record
            restorePresentation(of: id, record: record)
            store.linkChildTab(id, to: parent)
            store.saveOpenTabs()
            deliverInitialPrompt(to: id)
            watch(id)
        }
        guard options.waits == true else { return ControlResponse(delegate: ControlDelegate(delegateId: Self.shortID(id), status: .starting, harness: agent.rawValue, title: title, note: startedNote(for: parent.id))) }

        return await ControlResponse(delegate: settled(id, within: DelegatePolicy.waitSeconds(request.timeout)))
    }

    func deliverInitialPrompt(to id: Tab.ID) {
        guard let record = delegates[id], let prompt = record.initialPrompt else { return }

        delegates[id]?.delivery = Task {
            let landed = if let tab = store.tabs.first(where: { $0.id == id }), tab.sessionID != nil, tab.opened > record.startedAt {
                await promptLanded(tab, since: record.sentAt)
            } else {
                false
            }
            if !landed, !Task.isCancelled { await store.deliver(prompt, to: id, waiting: Self.deliveryWait) }
            guard !Task.isCancelled else { return ControlResponse() }

            delegates[id]?.initialPrompt = nil
            delegates[id]?.delivery = nil
            saveDelegates()
            return ControlResponse()
        }
    }

    private func status(of id: Tab.ID) async -> DelegateStatus {
        let status = await observedStatus(of: id)
        if delegates[id]?.isCancelled == true { return .cancelled }
        if delegates[id]?.lastStatus == .takenOver { return .takenOver }

        if status.isRunning, delegates[id]?.lastStatus == .idle, let session = store.tabs.first(where: { $0.id == id })?.sessionID, !store.stoppedChildren.contains(session) {
            store.unarchive(session)
        }
        if let record = delegates[id], record.lastStatus != status {
            delegates[id]?.lastStatus = status
            delegates[id]?.settledAt = status.isRunning ? nil : record.settledAt ?? .now
            saveDelegates()
        }
        store.setDelegate(id, \.status, to: status)
        store.setDelegate(id, \.settledAt, to: delegates[id]?.settledAt)
        return status
    }

    private func observedStatus(of id: Tab.ID) async -> DelegateStatus {
        guard let record = delegates[id] else { return .failed }
        guard record.lastStatus != .takenOver else { return .takenOver }
        guard let tab = store.tabs.first(where: { $0.id == id }) else { return record.isCancelled ? .cancelled : record.lastStatus.isRunning ? .failed : record.lastStatus }

        let status: DelegateStatus
        if tab.sessionID == nil {
            let unstarted = await unstartedState(of: tab, since: record.sentAt)
            if delegates[id]?.lastStatus == .takenOver { return .takenOver }

            status = unstarted.status
            store.setDelegate(id, \.pendingQuestion, to: unstarted.pendingQuestion)
        } else {
            status = DelegateStatus(sessionState: sessionState(of: tab) ?? "starting")
            if status != .waiting { store.setDelegate(id, \.pendingQuestion, to: nil) }
        }
        if status == .working { delegates[id]?.hasLanded = true }
        if status == .idle, !record.hasLanded {
            guard await promptLanded(tab, since: record.sentAt) else { return Date.now.timeIntervalSince(record.sentAt) < 180 ? .working : .failed }

            delegates[id]?.hasLanded = true
            store.refreshLive()
            return await observedStatus(of: id)
        }
        if status == .idle, await runsBackgroundWork(id, in: tab) { return .working }

        return status
    }

    private func runsBackgroundWork(_ id: Tab.ID, in tab: Tab) async -> Bool {
        guard let session = tab.sessionID, let record = delegates[id] else { return false }

        let live = store.liveBySession[session]
        let running: Bool
        if let check = record.backgroundCheck, check.live == live, !check.running || Date.now.timeIntervalSince(check.at) < Self.backgroundRecheck {
            running = check.running
        } else {
            running = if live?.activity == .shell {
                true
            } else {
                await store.backgroundTasks(ofSession: session).contains { $0.status == .running && !$0.runsInForeground }
            }
            delegates[id]?.backgroundCheck = (live, running, .now)
        }
        guard running else {
            delegates[id]?.backgroundSince = nil
            return false
        }

        let since = delegates[id]?.backgroundSince ?? .now
        delegates[id]?.backgroundSince = since
        return Date.now.timeIntervalSince(since) < DelegatePolicy.backgroundWorkSeconds
    }

    private func unstartedState(of tab: Tab, since sentAt: Date) async -> (status: DelegateStatus, pendingQuestion: String?) {
        let age = Date.now.timeIntervalSince(sentAt)
        let isBlocked = tab.agent == .codex && age >= DelegatePolicy.trustPromptSeconds ? await !isTrusted(tab.cwd) : false
        return DelegatePolicy.unstarted(harnessName: tab.agent.harness.name, folder: tab.cwd, age: age, blockedOnTrust: isBlocked)
    }

    private func isTrusted(_ folder: String) async -> Bool {
        let configFile = Store.codexDirectory.appending(path: "config.toml")
        guard let config = await Task.detached(operation: { try? String(contentsOf: configFile, encoding: .utf8) }).value else { return false }

        let resolved = URL(filePath: folder).resolvingSymlinksInPath().path
        return CodexTrust.isTrusted(resolved, repositoryRoot: RepositoryRoot.resolve(resolved), config: config)
    }

    private func refreshLatestReply(of id: Tab.ID) async {
        guard let record = delegates[id], Date.now.timeIntervalSince(record.repliedAt) >= Self.replyRefresh, let tab = store.tabs.first(where: { $0.id == id }) else { return }

        delegates[id]?.repliedAt = .now
        guard let reply = await read(tab, turns: 1).turns?.last?.reply, !Task.isCancelled, let summary = DelegatePolicy.summary(of: reply) else { return }

        store.setDelegate(id, \.latestReply, to: summary)
    }

    private func promptLanded(_ tab: Tab, since: Date) async -> Bool {
        guard let url = await transcriptURL(of: tab), let read = tab.agent.harness.readTranscript, let entries = await Task.detached(operation: { read(url, nil, [])?.entries }).value else { return false }

        return entries.contains { $0.kind == .prompt && ($0.date.map { $0 >= since } ?? true) }
    }

    private func snapshot(of id: Tab.ID, withSummary: Bool = true, delivery: DelegateDelivery = .response) async -> ControlDelegate {
        guard let record = delegates[id] else { return ControlDelegate(delegateId: Self.shortID(id), status: .failed, harness: "") }

        let status = await status(of: id)
        var result = ControlDelegate(delegateId: Self.shortID(id), status: status, harness: record.agent.rawValue, title: record.title)
        if let takeover = takeoverResult(for: id) { return takeover }
        guard let tab = store.tabs.first(where: { $0.id == id }) else {
            result.summary = withSummary ? record.lastSummary : nil
            result.note = record.cancellationNote ?? (record.isCancelled ? "Cancelled and closed" : "The delegate's tab was closed")
            return result
        }

        if tab.sessionID == nil { result.pendingQuestion = store.delegateStates[id]?.pendingQuestion }
        guard withSummary else { return result }

        if status == .waiting, let session = tab.sessionID, let live = store.liveBySession[session] {
            result.pendingQuestion = if let url = await transcriptURL(of: tab) { await pendingQuestion(of: tab, live: live, transcript: url) } else { live.waitingFor ?? "waiting for an answer" }
            if let takeover = takeoverResult(for: id) { return takeover }

            store.setDelegate(id, \.pendingQuestion, to: result.pendingQuestion)
            result.note = "It needs an answer from the user in Berth. The parent session’s sidebar row shows that a delegate is waiting."
        }
        guard status == .idle || status == .failed else { return result }

        return await completedResult(result, of: tab, sentAt: record.sentAt, delivery: delivery)
    }

    private func completedResult(_ result: ControlDelegate, of tab: Tab, sentAt: Date, delivery: DelegateDelivery) async -> ControlDelegate {
        let id = tab.id
        let live = tab.sessionID.flatMap { store.liveBySession[$0] }
        let replies: [RemoteEntry] = if let url = await transcriptURL(of: tab), let read = tab.agent.harness.readTranscript {
            await Task.detached {
                let turns = Turn.turns(from: read(url, nil, [])?.entries ?? [])
                let turn = turns.last { !$0.isCompaction && $0.prompt?.name != "bash" && $0.prompt?.name != "slash" }
                return turn?.parts.compactMap { part in
                    if case let .reply(entry) = part { return entry }
                    return nil
                } ?? []
            }.value
        } else {
            []
        }

        var result = result
        if result.status == .idle, delegates[id]?.backgroundSince != nil { result.note = DelegatePolicy.backgroundWorkNote }

        if let takeover = takeoverResult(for: id) { return takeover }
        guard let record = delegates[id], !Task.isCancelled, !record.isCancelled, record.delivery == nil, record.sentAt == sentAt,
              let current = store.tabs.first(where: { $0.id == id }), current.sessionID == tab.sessionID else { return result }
        guard live == current.sessionID.flatMap({ store.liveBySession[$0] }),
              record.lastStatus == result.status else {
            result.status = record.lastStatus.isRunning ? record.lastStatus : .working
            return result
        }

        let replyID = replies.last?.id
        let previous = replies.lastIndex { $0.id == record.reportedReply }
        let newReplies = replies.suffix(from: previous.map { $0 + 1 } ?? replies.startIndex)
        result.summary = if replyID == nil || replyID == record.reportedReply {
            record.lastSummary
        } else {
            DelegatePolicy.summary(of: newReplies.map(\.text).joined(separator: "\n\n"))
        }
        guard tab.sessionID.map({ !store.stoppedChildren.contains($0) }) ?? true else { return result }

        if !record.wasInterrupted, record.reportedStatus == result.status, replyID == nil || replyID == record.reportedReply {
            if delivery == .response, let wake = wakeQueues[record.parent]?.firstIndex(where: { $0.child == id && $0.report == record.reports && $0.attemptedAt == nil }) {
                wakeQueues[record.parent]?.remove(at: wake)
                saveDelegates()
                archiveDelivered(id, report: record.reports)
            }
            return result
        }

        let report = record.reports + 1
        delegates[id]?.reports = report
        delegates[id]?.reportedReply = replyID ?? record.reportedReply
        delegates[id]?.reportedStatus = result.status
        delegates[id]?.lastSummary = result.summary
        if let summary = result.summary { store.setDelegate(id, \.latestReply, to: summary) }
        if record.wasInterrupted {
            delegates[id]?.wasInterrupted = false
            var notice = result
            notice.status = .cancelled
            notice.note = DelegatePolicy.userInterruptedNote
            notice.summary = result.summary ?? store.delegateStates[id]?.latestReply
            enqueue(notice, from: id, to: record.parent)
        } else if delivery == .wake {
            enqueue(result, from: id, to: record.parent, report: report)
        } else {
            saveDelegates()
            archiveDelivered(id, report: report)
        }
        return result
    }

    private func archiveDelivered(_ id: Tab.ID, report: Int) {
        guard let record = delegates[id], record.reports == report, !record.isCancelled, !record.wasInterrupted,
              record.lastStatus == .idle || record.lastStatus == .failed,
              let tab = store.tabs.first(where: { $0.id == id }), let session = tab.sessionID,
              !store.stoppedChildren.contains(session), !DelegateStatus(sessionState: sessionState(of: tab) ?? "starting").isRunning else { return }

        store.archiveKeepingTab(session)
    }

    private func settled(_ id: Tab.ID, within seconds: Double) async -> ControlDelegate {
        // The watcher would send the parent the same result as a message.
        delegateWatchers[id]?.cancel()
        defer { watch(id) }

        let deadline = Date.now.addingTimeInterval(seconds)
        while true {
            var result = await snapshot(of: id)
            if result.status.isSettled { return result }
            guard Date.now < deadline else {
                let next = delegates[id].map { sendsResults(to: $0.parent) } == false ? "does not message you when it finishes, so call delegate_wait again" : "messages you when it finishes, so do not poll"
                result.note = "Still \(result.status.rawValue) after \(Int(seconds)) s. It keeps running and Berth \(next)."
                return result
            }

            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    private func followUp(_ text: String, to id: Tab.ID) async -> ControlResponse {
        guard let tab = store.tabs.first(where: { $0.id == id }) else { return .failure("The delegate's tab is closed") }
        guard !text.isEmpty else { return .failure("text is required") }
        guard delegates[id]?.delivery == nil else { return .failure("The previous message is still being sent") }

        let sentAt = Date.now
        let delivery = Task { await submit(text, to: tab) }
        delegates[id]?.delivery = delivery
        let sent = await delivery.value
        delegates[id]?.delivery = nil
        guard delegates[id]?.lastStatus != .takenOver else { return .failure(DelegatePolicy.takeoverNote) }
        guard sent.succeeded else { return sent }

        if let session = tab.sessionID { store.stoppedChildren.remove(session) }
        delegates[id]?.reportedStatus = nil
        delegates[id]?.hasLanded = false
        delegates[id]?.sentAt = sentAt
        saveDelegates()
        watch(id)
        return ControlResponse(delegate: ControlDelegate(delegateId: Self.shortID(id), status: .working, harness: delegates[id]?.agent.rawValue ?? "", title: delegates[id]?.title, note: delegates[id].map { startedNote(for: $0.parent) }))
    }

    private func takeoverResult(for id: Tab.ID) -> ControlDelegate? {
        guard let record = delegates[id], record.lastStatus == .takenOver else { return nil }

        return ControlDelegate(delegateId: Self.shortID(id), status: .takenOver, harness: record.agent.rawValue, title: record.title, note: DelegatePolicy.takeoverNote)
    }

    func takeOver(_ id: Tab.ID) {
        guard let parent = store.delegateParent(of: id), let tab = store.tabs.first(where: { $0.id == id }) else { return }

        delegates[id]?.lastStatus = .takenOver
        delegates[id]?.settledAt = .now
        delegates[id]?.delivery?.cancel()
        delegateWatchers.removeValue(forKey: id)?.cancel()
        openedBy[id] = nil
        pendingTurns[id] = nil
        store.controlDrives.release(id.uuidString)
        store.refreshControlDrives()
        store.setDelegate(id, \.status, to: .takenOver)
        store.setDelegate(id, \.settledAt, to: .now)
        if store.confirmingUnload?.children.contains(id) == true { store.confirmingUnload = nil }
        if let session = tab.sessionID {
            store.stoppedChildren.remove(session)
            store.delegateSessionIDs.insert(session)
            store.takenOverSessionIDs.insert(session)
        }

        if let result = takeoverResult(for: id) { enqueue(result, from: id, to: parent.id) }
    }

    func interruptDelegate(_ tab: Tab) {
        guard let session = tab.sessionID, !store.stoppedChildren.contains(session),
              sessionState(of: tab) == "working", delegateWatchers[tab.id] != nil,
              delegates[tab.id]?.isCancelled == false else { return }

        delegates[tab.id]?.wasInterrupted = true
        saveDelegates()
    }

    func delegateTabClosing(_ tab: Tab, cause: Tab.CloseCause) -> Bool {
        let id = tab.id
        let watcher = delegateWatchers.removeValue(forKey: id)
        watcher?.cancel()
        guard let record = delegates[id], record.lastStatus != .takenOver, !store.isTerminating,
              tab.sessionID.map({ !store.stoppedChildren.contains($0) }) ?? true else { return false }

        let liveStatus = DelegateStatus(sessionState: sessionState(of: tab) ?? "starting")
        let unreported = watcher != nil && record.reportedStatus != record.lastStatus
        let needsNotice = liveStatus.isRunning || record.lastStatus.isRunning || record.wasInterrupted || unreported
        guard record.cancellationNote != nil || !record.isCancelled && needsNotice else { return false }

        let userStopped = cause == .user || record.cancellationNote != nil
        let status: DelegateStatus = userStopped ? .cancelled : .failed
        let note = userStopped ? DelegatePolicy.userStoppedNote : "The delegate's tab was closed"
        delegates[id]?.delivery?.cancel()
        delegates[id]?.isCancelled = userStopped
        delegates[id]?.lastStatus = status
        delegates[id]?.cancellationNote = note
        openedBy[id] = nil
        pendingTurns[id] = nil
        let fallback = store.delegateStates[id]?.latestReply ?? record.lastSummary
        Task {
            let turns = await read(tab, turns: 2).turns ?? []
            guard delegates[id]?.lastStatus == status else { return }

            if userStopped, let session = tab.sessionID, store.tab(forSession: session) == nil, !store.archivedSessions.contains(where: { $0.id == session }) {
                store.archiveKeepingTab(session)
            }
            let summary = turns.reversed().lazy.compactMap { DelegatePolicy.summary(of: $0.reply) }.first ?? fallback
            delegates[id]?.lastSummary = summary
            let result = ControlDelegate(delegateId: Self.shortID(id), status: status, harness: record.agent.rawValue, title: record.title, summary: summary, note: note)
            enqueue(result, from: id, to: record.parent)
        }
        return userStopped
    }

    func cancelDelegate(_ id: Tab.ID, note: String? = nil) async -> ControlResponse {
        if delegates[id]?.isCancelled == true { return await ControlResponse(delegate: snapshot(of: id)) }

        delegates[id]?.isCancelled = true
        delegates[id]?.lastStatus = .cancelled
        delegates[id]?.cancellationNote = note
        delegates[id]?.delivery?.cancel()
        store.setDelegate(id, \.status, to: .cancelled)
        delegateWatchers[id]?.cancel()
        delegateWatchers[id] = nil
        saveDelegates()
        if let tab = store.tabs.first(where: { $0.id == id }) {
            if let session = tab.sessionID, DelegateStatus(sessionState: sessionState(of: tab) ?? "starting").isRunning {
                _ = store.interrupt(session)
                try? await Task.sleep(for: .milliseconds(400))
            }
            store.close(id, stopsTask: true)
            if let session = tab.sessionID { store.archive(session) }
        }
        openedBy[id] = nil
        delegates[id]?.lastStatus = .cancelled
        return await ControlResponse(delegate: snapshot(of: id))
    }

    func watch(_ id: Tab.ID) {
        delegateWatchers[id]?.cancel()
        delegateWatchers[id] = Task { [weak self] in await self?.settleAndWake(id) }
    }

    private func settleAndWake(_ id: Tab.ID) async {
        defer { if !Task.isCancelled { delegateWatchers[id] = nil } }

        var checkedLive: LiveSession?
        // swiftlint:disable:next polling_loop - runs only while a delegate is in flight; its status joins the live file, transcript and terminal with no single change event
        while !Task.isCancelled, let record = delegates[id], !record.isCancelled, let tab = store.tabs.first(where: { $0.id == id }) {
            let status = await status(of: id)
            guard !Task.isCancelled else { return }

            if let session = tab.sessionID, store.stoppedChildren.contains(session) {
                if !status.isRunning { return }
                try? await Task.sleep(for: .seconds(1))
                continue
            }
            let live = tab.sessionID.flatMap { store.liveBySession[$0] }
            if status == .working { await refreshLatestReply(of: id) }
            if status == .failed || status == .idle && (record.wasInterrupted || record.reportedStatus != .idle || record.lastStatus != .idle || live != checkedLive) {
                let result = await snapshot(of: id, delivery: .wake)
                if result.status == .failed { return }
                if result.status == .idle { checkedLive = live }
            }

            try? await Task.sleep(for: .seconds(1))
        }
    }

    func enqueue(_ result: ControlDelegate, from id: Tab.ID, to parent: Tab.ID, report: Int? = nil) {
        let token = UUID()
        var result = result
        result.deliveryID = token
        let wake = DelegateWake(id: token, child: id, message: DelegatePolicy.wakeMessage(for: result), report: report)
        wakeQueues[parent, default: []].append(wake)
        saveDelegates()
        watchWakes(to: parent)
    }

    private func startedNote(for parent: Tab.ID) -> String {
        sendsResults(to: parent)
            ? "Running in the background. Berth sends you its result as a message when it finishes, so do not poll with delegate_status or delegate_wait: keep working, or end your turn."
            : "Running in the background. Berth does not message you when it finishes, so call delegate_wait until it has before you end your turn."
    }

    /// Berth never types into a project's orchestrator, so its results wait there until a channel or a tool call takes them.
    private func sendsResults(to parent: Tab.ID) -> Bool {
        !store.isOrchestrator(parent) || isChannelOpen(to: parent)
    }

    private func isChannelOpen(to parent: Tab.ID) -> Bool {
        channelPolls[parent].map { Date.now.timeIntervalSince($0) < Self.channelPoll + 5 } == true
    }

    func watchWakes(to parent: Tab.ID) {
        guard wakeDeliveries[parent] == nil, sendsResults(to: parent) else { return }

        wakeDeliveries[parent] = Task { [weak self] in await self?.deliverWakes(to: parent) }
    }

    private func deliverWakes(to parent: Tab.ID) async {
        defer { if !Task.isCancelled { wakeDeliveries[parent] = nil } }

        var idleSince: Date?
        while let tab = store.tabs.first(where: { $0.id == parent }), let queued = wakeQueues[parent], !queued.isEmpty, !Task.isCancelled, !store.isTerminating {
            store.refreshLive()
            guard let session = tab.sessionID, tab.input.isReady, let state = store.liveBySession[session]?.controlState else {
                try? await Task.sleep(for: .seconds(1))
                continue
            }

            let received = await receivedWakes(queued, in: tab)
            guard !Task.isCancelled, !store.isTerminating else { return }

            finishWakes(received, to: parent)
            guard store.tab(forSession: session)?.id == parent else { continue }

            let now = Date.now
            idleSince = state == "idle" ? idleSince ?? now : nil
            sendThroughChannel(to: parent, at: now)
            guard sendsResults(to: parent) else { return }

            let channelIsOpen = isChannelOpen(to: parent)
            let pending = wakeQueues[parent, default: []].filter { wake in
                guard wake.viaChannel == true else { return !channelIsOpen || wake.attemptedAt != nil }
                guard let idleSince, let attempted = wake.attemptedAt else { return false }

                return now.timeIntervalSince(max(idleSince, attempted)) >= Self.channelFallback
            }
            guard !pending.isEmpty, state == "idle" || state == "working" && tab.agent.harness.supports(.sendsWhileWorking),
                  !pending.contains(where: { $0.viaChannel != true && ($0.attemptedAt ?? .distantPast) > now - 5 }) else {
                try? await Task.sleep(for: .seconds(1))
                continue
            }

            let ids = Set(pending.map(\.id))
            let isOrchestrator = store.isOrchestrator(parent)
            wakeQueues[parent] = wakeQueues[parent]?.map { wake in
                guard ids.contains(wake.id) else { return wake }

                var wake = wake
                wake.attemptedAt = isOrchestrator ? nil : now
                wake.viaChannel = false
                return wake
            }
            saveDelegates()
            guard !isOrchestrator else { continue }

            submittingWakes.insert(parent)
            let outcome = await store.submit(pending.map(\.message).joined(separator: "\n\n"), files: [], to: session)
            submittingWakes.remove(parent)
            guard case .sent = outcome else {
                guard !Task.isCancelled, !store.isTerminating else { return }

                for index in wakeQueues[parent, default: []].indices where wakeQueues[parent]?[index].attemptedAt == now {
                    wakeQueues[parent]?[index].attemptedAt = nil
                }
                saveDelegates()
                try? await Task.sleep(for: .seconds(2))
                continue
            }

            finishWakes(pending, to: parent)
            try? await Task.sleep(for: .seconds(3))
        }
        if !store.isTerminating, !Task.isCancelled {
            wakeQueues[parent] = nil
            saveDelegates()
        }
    }

    private func channelWakes(for parent: Tab) async -> ControlResponse {
        guard parent.agent.harness.supports(.channelEvents) else { return .failure("\(parent.agent.harness.name) takes no channel events") }

        let token = UUID()
        channelPolls[parent.id] = .now
        if wakeQueues[parent.id]?.isEmpty == false { watchWakes(to: parent.id) }
        if let message = await store.pullRequestMessage(for: parent) { return ControlResponse(messages: [message]) }

        endChannelWait(of: parent.id)
        return await withCheckedContinuation { continuation in
            channelWaiters[parent.id] = (token, continuation)
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(Self.channelPoll))
                guard self?.channelWaiters[parent.id]?.token == token else { return }

                self?.channelWaiters.removeValue(forKey: parent.id)?.continuation.resume(returning: ControlResponse(messages: []))
            }
        }
    }

    /// The MCP server asks again at once, which picks up what is new.
    func endChannelWait(of tab: Tab.ID) {
        channelWaiters.removeValue(forKey: tab)?.continuation.resume(returning: ControlResponse(messages: []))
    }

    private func sendThroughChannel(to parent: Tab.ID, at now: Date) {
        let fresh = wakeQueues[parent, default: []].filter { $0.attemptedAt == nil }
        guard !fresh.isEmpty, let waiter = channelWaiters.removeValue(forKey: parent) else { return }

        let ids = Set(fresh.map(\.id))
        wakeQueues[parent] = wakeQueues[parent]?.map { wake in
            guard ids.contains(wake.id) else { return wake }

            var wake = wake
            wake.attemptedAt = now
            wake.viaChannel = true
            return wake
        }
        saveDelegates()
        waiter.continuation.resume(returning: ControlResponse(messages: fresh.map(\.message)))
    }

    private func finishWakes(_ delivered: [DelegateWake], to parent: Tab.ID) {
        guard !delivered.isEmpty else { return }

        let ids = Set(delivered.map(\.id))
        wakeQueues[parent]?.removeAll { ids.contains($0.id) }
        saveDelegates()
        for wake in delivered {
            if let report = wake.report { archiveDelivered(wake.child, report: report) }
        }
    }

    private func receivedWakes(_ queued: [DelegateWake], in tab: Tab) async -> [DelegateWake] {
        let attempted = queued.filter { $0.attemptedAt != nil }
        guard !attempted.isEmpty, let read = tab.agent.harness.readTranscript, let url = await transcriptURL(of: tab) else { return [] }

        let prompts = await Task.detached { read(url, nil, [])?.entries.filter { $0.kind == .prompt }.map(\.text) ?? [] }.value
        return attempted.filter { wake in prompts.contains { $0.contains(wake.id.uuidString) } }
    }
}
