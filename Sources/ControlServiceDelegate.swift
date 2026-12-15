import BerthCore
import Foundation

struct DelegateRecord {
    let parent: Tab.ID
    let agent: Agent
    let title: String?
    let model: String?
    var isCancelled = false
    var delivery: Task<ControlResponse, Never>?
    var isReported = false
    var sentAt = Date.now
    var hasLanded = false
    var lastStatus = DelegateStatus.starting
    var lastSummary: String?
    var repliedAt = Date.distantPast
}

extension ControlService {
    private static let deliveryWait = 30.0 * 60
    private static let replyRefresh = 5.0
    private static let startedNote = "Running in the background. Berth sends you its result as a message when it finishes, so do not poll with delegate_status or delegate_wait: keep working, or end your turn."

    func handleDelegate(_ request: ControlRequest, for caller: Tab.ID) async -> ControlResponse {
        guard let parent = browserSession(for: caller) else { return .failure("Only an agent session can delegate") }

        switch request.operation {
        case .capabilities: return await capabilities(for: parent)

        case .delegateTask: return await startDelegate(request, from: parent)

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
        case .delegateStatus: return await ControlResponse(delegate: reporting(snapshot(of: id), id))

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

        let launch = LaunchOptions(model: options.model, effort: options.effort, startsInPlan: startsInPlan)
        guard launch.model == options.model, launch.effort == options.effort else { return .failure("model and effort may only hold letters, digits, dots, dashes and underscores") }

        let id: Tab.ID
        do {
            startingChildren[parent.id, default: 0] += 1
            defer { startingChildren[parent.id, default: 1] -= 1 }

            var running = 0
            for (id, record) in delegates where record.parent == parent.id {
                if await status(of: id).isRunning { running += 1 }
            }
            if let refusal = DelegatePolicy.refusal(runningChildren: running + (startingChildren[parent.id] ?? 1) - 1, parentDepth: store.delegationDepth(of: parent)) { return .failure(refusal) }

            let cwd = request.cwd ?? parent.folder
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: cwd, isDirectory: &isDirectory), isDirectory.boolValue else { return .failure("No folder \(cwd)") }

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
            store.delegateStates[id] = DelegateState(delegateID: Self.shortID(id), parentTab: parent.id, agent: agent, model: options.model, title: title, startedAt: .now, status: .starting)
            store.linkChildTab(id, to: parent)
            delegates[id] = DelegateRecord(parent: parent.id, agent: agent, title: title, model: options.model)
            if !startsWithPrompt {
                delegates[id]?.delivery = Task {
                    await store.deliver(wrapped, to: id, waiting: Self.deliveryWait)
                    delegates[id]?.delivery = nil
                    return ControlResponse()
                }
            }
            watch(id)
        }
        guard options.waits == true else { return ControlResponse(delegate: ControlDelegate(delegateId: Self.shortID(id), status: .starting, harness: agent.rawValue, title: title, note: Self.startedNote)) }

        return await ControlResponse(delegate: settled(id, within: DelegatePolicy.waitSeconds(request.timeout)))
    }

    private func status(of id: Tab.ID) async -> DelegateStatus {
        let status = await observedStatus(of: id)
        if delegates[id]?.isCancelled == true { return .cancelled }
        if delegates[id]?.lastStatus == .takenOver { return .takenOver }

        delegates[id]?.lastStatus = status
        store.setDelegate(id, \.status, to: status)
        store.setDelegate(id, \.settledAt, to: status.isRunning ? nil : store.delegateStates[id]?.settledAt ?? .now)
        return status
    }

    private func observedStatus(of id: Tab.ID) async -> DelegateStatus {
        guard let record = delegates[id] else { return .failed }
        guard record.lastStatus != .takenOver else { return .takenOver }
        guard let tab = store.tabs.first(where: { $0.id == id }) else { return record.isCancelled ? .cancelled : record.lastStatus.isRunning ? .failed : record.lastStatus }

        store.refreshLive()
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
            return await observedStatus(of: id)
        }
        return status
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

    private func snapshot(of id: Tab.ID, withSummary: Bool = true) async -> ControlDelegate {
        guard let record = delegates[id] else { return ControlDelegate(delegateId: Self.shortID(id), status: .failed, harness: "") }

        let status = await status(of: id)
        var result = ControlDelegate(delegateId: Self.shortID(id), status: status, harness: record.agent.rawValue, title: record.title)
        if let takeover = takeoverResult(for: id) { return takeover }
        guard let tab = store.tabs.first(where: { $0.id == id }) else {
            result.summary = withSummary ? record.lastSummary : nil
            result.note = record.isCancelled ? "Cancelled and closed" : "The delegate's tab was closed"
            return result
        }

        if tab.sessionID == nil { result.pendingQuestion = store.delegateStates[id]?.pendingQuestion }
        guard withSummary else { return result }

        if status == .waiting, let session = tab.sessionID, let live = store.liveBySession[session] {
            result.pendingQuestion = if let url = await transcriptURL(of: tab) { await pendingQuestion(of: tab, live: live, transcript: url) } else { live.waitingFor ?? "waiting for an answer" }
            if let takeover = takeoverResult(for: id) { return takeover }

            store.setDelegate(id, \.pendingQuestion, to: result.pendingQuestion)
            result.note = "It needs an answer from the user in Berth. Berth shows it under Needs Attention."
        }
        if status == .idle || status == .failed {
            let reply = await read(tab, turns: 1).turns?.last?.reply
            if let takeover = takeoverResult(for: id) { return takeover }
            guard let reply else { return result }

            result.summary = DelegatePolicy.summary(of: reply)
            delegates[id]?.lastSummary = result.summary
            if let summary = result.summary { store.setDelegate(id, \.latestReply, to: summary) }
        }
        return result
    }

    private func reporting(_ result: ControlDelegate, _ id: Tab.ID) -> ControlDelegate {
        guard result.status == .idle || result.status == .failed || result.status == .cancelled else { return result }

        delegates[id]?.isReported = true
        archiveDelivered(id)
        return result
    }

    private func archiveDelivered(_ id: Tab.ID) {
        guard delegates[id]?.lastStatus != .takenOver, let session = store.tabs.first(where: { $0.id == id })?.sessionID else { return }

        store.archiveKeepingTab(session)
    }

    private func settled(_ id: Tab.ID, within seconds: Double) async -> ControlDelegate {
        let deadline = Date.now.addingTimeInterval(seconds)
        while true {
            var result = await snapshot(of: id)
            if result.status.isSettled { return reporting(result, id) }
            guard Date.now < deadline else {
                result.note = "Still \(result.status.rawValue) after \(Int(seconds)) s. It keeps running and Berth messages you when it finishes, so do not poll."
                return result
            }

            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    private func followUp(_ text: String, to id: Tab.ID) async -> ControlResponse {
        guard let tab = store.tabs.first(where: { $0.id == id }) else { return .failure("The delegate's tab is closed") }
        guard !text.isEmpty else { return .failure("text is required") }
        guard delegates[id]?.delivery == nil else { return .failure("The previous message is still being sent") }

        let delivery = Task { await submit(text, to: tab) }
        delegates[id]?.delivery = delivery
        let sent = await delivery.value
        delegates[id]?.delivery = nil
        guard delegates[id]?.lastStatus != .takenOver else { return .failure(DelegatePolicy.takeoverNote) }
        guard sent.succeeded else { return sent }

        if let session = tab.sessionID { store.stoppedChildren.remove(session) }
        delegates[id]?.isReported = false
        delegates[id]?.hasLanded = false
        delegates[id]?.sentAt = .now
        delegates[id]?.lastStatus = .working
        watch(id)
        return ControlResponse(delegate: ControlDelegate(delegateId: Self.shortID(id), status: .working, harness: delegates[id]?.agent.rawValue ?? "", title: delegates[id]?.title, note: Self.startedNote))
    }

    private func takeoverResult(for id: Tab.ID) -> ControlDelegate? {
        guard let record = delegates[id], record.lastStatus == .takenOver else { return nil }

        return ControlDelegate(delegateId: Self.shortID(id), status: .takenOver, harness: record.agent.rawValue, title: record.title, note: DelegatePolicy.takeoverNote)
    }

    func takeOver(_ id: Tab.ID) {
        guard let parent = store.delegateParent(of: id), let tab = store.tabs.first(where: { $0.id == id }) else { return }

        delegates[id]?.lastStatus = .takenOver
        delegates[id]?.delivery?.cancel()
        delegateWatchers.removeValue(forKey: id)?.cancel()
        openedBy[id] = nil
        pendingTurns[id] = nil
        store.controlDrives.release(id.uuidString)
        store.refreshControlDrives()
        store.setDelegate(id, \.status, to: .takenOver)
        store.setDelegate(id, \.settledAt, to: .now)
        store.parentClaims[id] = nil
        if store.confirmingUnload?.children.contains(id) == true { store.confirmingUnload = nil }
        if let session = tab.sessionID {
            store.parentLinks[session] = nil
            store.pendingChildJoins.remove(session)
            store.stoppedChildren.remove(session)
            if let parentID = parent.sessionID, store.task(containing: session)?.sessionIDs.contains(parentID) == true {
                store.removeFromTask(session)
            }
            store.unarchive(session)
        }

        if let result = takeoverResult(for: id) { enqueue(result, from: id, to: parent.id) }
    }

    private func cancelDelegate(_ id: Tab.ID) async -> ControlResponse {
        delegates[id]?.isCancelled = true
        delegates[id]?.delivery?.cancel()
        store.setDelegate(id, \.status, to: .cancelled)
        delegateWatchers[id]?.cancel()
        delegateWatchers[id] = nil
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

    private func watch(_ id: Tab.ID) {
        delegateWatchers[id]?.cancel()
        delegateWatchers[id] = Task { [weak self] in await self?.settleAndWake(id) }
    }

    private func settleAndWake(_ id: Tab.ID) async {
        while !Task.isCancelled, delegates[id]?.isCancelled == false, store.tabs.contains(where: { $0.id == id }) {
            let status = await status(of: id)
            guard !Task.isCancelled else { return }

            if status.isSettled, status != .waiting, await wake(id) { return }
            if status == .working { await refreshLatestReply(of: id) }

            try? await Task.sleep(for: .seconds(1))
        }
        if !Task.isCancelled, delegates[id]?.lastStatus.isRunning == true { _ = await wake(id) }
    }

    private func wake(_ id: Tab.ID) async -> Bool {
        guard let record = delegates[id] else { return true }

        if let session = store.tabs.first(where: { $0.id == id })?.sessionID, store.stoppedChildren.contains(session) { return true }

        let result = await snapshot(of: id)
        guard !Task.isCancelled, delegates[id]?.isReported == false, delegates[id]?.isCancelled == false else { return true }
        guard result.status.isSettled, result.status != .waiting else { return false }

        enqueue(result, from: id, to: record.parent)
        return true
    }

    private func enqueue(_ result: ControlDelegate, from id: Tab.ID, to parent: Tab.ID) {
        wakeQueues[parent, default: []].append((id, DelegatePolicy.wakeMessage(for: result)))
        guard wakeDeliveries[parent] == nil else { return }

        wakeDeliveries[parent] = Task { [weak self] in await self?.deliverWakes(to: parent) }
    }

    private func deliverWakes(to parent: Tab.ID) async {
        defer { wakeDeliveries[parent] = nil }

        while let tab = store.tabs.first(where: { $0.id == parent }), let queued = wakeQueues[parent], !queued.isEmpty, !Task.isCancelled {
            store.refreshLive()
            guard let session = tab.sessionID, store.liveBySession[session]?.controlState == "idle" else {
                try? await Task.sleep(for: .seconds(1))
                continue
            }
            guard case .sent = await store.submit(queued.map(\.message).joined(separator: "\n\n"), files: [], to: session) else {
                try? await Task.sleep(for: .seconds(2))
                continue
            }

            for child in queued.map(\.child) { archiveDelivered(child) }
            wakeQueues[parent] = Array((wakeQueues[parent] ?? []).dropFirst(queued.count))
            try? await Task.sleep(for: .seconds(3))
        }
        wakeQueues[parent] = nil
    }
}
