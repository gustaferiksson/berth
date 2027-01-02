import BerthCore
import Foundation
import GhosttyTerminal

extension Store {
    func handoffTargets(from tab: Tab?) -> [Agent] {
        guard let tab, isConversationEnabled, tab.kind == .claude, tab.sessionID != nil, tab.agent.harness.readTranscript != nil else { return [] }

        return launchAgents(on: machines.connection(for: tab.cwd)).filter { $0 != tab.agent && $0.harness.supports(.conversation) }
    }

    func beginHandoff(from id: Tab.ID, to target: Agent) {
        guard handoffTargets(from: tabs.first { $0.id == id }).contains(target) else { return }

        pendingHandoffs[id] = target
        handoffLaunch[id] = LaunchChoice(agent: target, on: tabs.first { $0.id == id }?.remote?.connection)
        activate(.tab(id))
        if canShowConversation, !selectedShowsConversation { setConversation(true) }
    }

    func sendHandoff(from id: Tab.ID, message: String) async -> String? {
        guard let tab = tabs.first(where: { $0.id == id }), let target = pendingHandoffs[id], let sessionID = tab.sessionID else { return "The handoff is no longer pending" }

        let name = tab.agent.name
        refreshLive()
        if let status = liveBySession[sessionID]?.status, status == "waiting" || status == "busy" {
            return "\(name) is \(status == "waiting" ? "waiting for an answer" : "working"), so the handoff wasn’t started. Wait for it to finish."
        }
        guard let reader = reader(ofSession: sessionID, agent: tab.agent), let chunk = await reader.transcript(after: nil, queue: []), let path = await reader.path() else { return "\(name)’s transcript couldn’t be read, so the handoff wasn’t started" }

        let history = Handoff.history(of: Turn.turns(from: chunk.entries.filter { $0.name != "compaction" }), source: tab.agent, sessionID: sessionID, transcript: URL(filePath: path), hasEarlier: chunk.start > 0)
        guard let saved = try? await save(history, of: tab) else { return "\(name)’s conversation couldn’t be saved, so the handoff wasn’t started" }

        let prompt = Handoff.prompt(for: message, source: tab.agent, history: saved)
        let startsWithPrompt = target.harness.launchPromptVariable != nil
        guard let newID = openSession(target, cwd: tab.cwd, checkout: .main, pasting: startsWithPrompt ? prompt : nil, options: handoffLaunch[id]?.options) else { return "The folder is missing" }

        let link = HandoffLink(source: tab.agent, sessionID: sessionID, title: sessionsByID[sessionID]?.title)
        if let newSession = tabs.first(where: { $0.id == newID })?.sessionID { linkHandoff(link, to: newSession) } else { handoffClaims[newID] = link }
        linkChildTab(newID, to: tab)
        pendingHandoffs[id] = nil
        if !startsWithPrompt { Task { await deliver(prompt, to: newID) } }
        return nil
    }

    private func save(_ history: String, of tab: Tab) async throws -> String {
        let folder = URL.cachesDirectory.appending(path: "\(Bundle.main.bundleIdentifier ?? "Berth")/ConversationAttachments/\(UUID().uuidString)")
        let file = folder.appending(path: "\(tab.agent.rawValue)-conversation.md")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try history.write(to: file, atomically: true, encoding: .utf8)
        return try await tab.remote?.connection.upload(file) ?? file.path
    }

    func handoffWarning(from id: Tab.ID) -> String? {
        guard let tab = tabs.first(where: { $0.id == id }), let target = pendingHandoffs[id], let sessionID = tab.sessionID, let tasks = conversationModels[id]?.tasks, !tasks.isEmpty else { return nil }

        refreshLive()
        if let status = liveBySession[sessionID]?.status, status == "waiting" || status == "busy" { return nil }

        let isOne = tasks.count == 1
        return "\(tab.agent.name) still has \(RemoteTask.summary(of: tasks)) running. \(isOne ? "It keeps" : "They keep") running in this session after the handoff, and \(target.name) won’t see \(isOne ? "its" : "their") results."
    }

    func reviewOpener(of sessionID: String) -> () -> Void {
        { [weak self] in
            self?.activeReviewRoots[sessionID] = nil
            self?.leaveTerminalPane(of: self?.tab(forSession: sessionID))
        }
    }

    func finishClaim(of tab: Tab.ID, session: String) {
        let temporaryKey = tab.uuidString
        if let model = reviewModels.removeValue(forKey: temporaryKey), reviewModels[session] == nil {
            model.onOpen = reviewOpener(of: session)
            reviewModels[session] = model
        }
        for key in reviewModels.keys where key.hasPrefix(temporaryKey + "\n") { reviewModels[key] = nil }
        if let scope = reviewScopes.removeValue(forKey: temporaryKey) { reviewScopes[session] = scope }
        if let folders = addedReviewFolders.removeValue(forKey: temporaryKey) { addedReviewFolders[session] = folders }
        if let hidden = hiddenReviewRepositories.removeValue(forKey: temporaryKey) { hiddenReviewRepositories[session] = hidden }
        if let link = handoffClaims.removeValue(forKey: tab) { linkHandoff(link, to: session) }
        prepareReviewModel()
    }

    func linkHandoff(_ link: HandoffLink, to session: String) {
        handoffLinks[session] = link
        pendingInheritance[session] = link.sessionID
        summaries = carryingHandoffTitles(summaries)
        inheritPending()
    }

    func inheritPending() {
        for (child, source) in pendingInheritance where summaries.contains(where: { $0.id == child }) {
            pendingInheritance[child] = nil
            inheritState(of: source, into: child)
        }
    }

    func carryingHandoffTitles(_ sessions: [SessionSummary]) -> [SessionSummary] {
        sessions.map { session in
            guard session.titleIsDerived, let title = handoffLinks[session.id]?.title, title != session.title else { return session }

            var carried = session
            carried.title = title
            return carried
        }
    }

    func inheritState(of source: String, into child: String) {
        pullRequestMemory.copy(source, to: child)
        if let index = pinnedIDs.firstIndex(of: source), !pinnedIDs.contains(child) { pinnedIDs.insert(child, at: index + 1) }
        if flaggedIDs.contains(source) { flaggedIDs.insert(child) }
        addedReviewFolders[child] = addedReviewFolders[source]
        hiddenReviewRepositories[child] = hiddenReviewRepositories[source]
        reviewScopes[child] = reviewScopes[source]
        applyGroups()
    }

    func deliver(_ prompt: String, to id: Tab.ID, waiting seconds: TimeInterval = 60, sends: Bool = true) async {
        if case .refused = await sendWhenReady(prompt, to: id, waiting: seconds, sends: sends), !Task.isCancelled, tabs.contains(where: { $0.id == id }) {
            draftPrompt(prompt, in: id)
        }
    }

    func sendWhenReady(_ prompt: String, to id: Tab.ID, waiting seconds: TimeInterval, sends: Bool = true) async -> InputOutcome {
        var deadline = Date.now + seconds
        while let tab = tabs.first(where: { $0.id == id }) {
            guard !Task.isCancelled else { return .refused("Message cancelled") }

            let start = tab.sessionID == nil ? liveBySession[id.uuidString] : nil
            if start != nil { deadline = .now + seconds }

            if sends, tab.sessionID != nil || tab.agent == .antigravity {
                return await submit(prompt, files: [], to: BrowserModel.key(of: tab))
            }
            if tab.agent == .codex, start?.status != "waiting", CodexRunState(title: tab.label.title) == .ready {
                tab.input.paste(text: prompt)
                guard sends else { return .sent }
                guard await (try? Task.sleep(for: .milliseconds(300))) != nil else { return .refused("Message cancelled") }

                tab.input.sendKey(TerminalKeyPress(.enter))
                return .sent
            }
            guard Date.now < deadline, await (try? Task.sleep(for: .milliseconds(250))) != nil else { break }
        }
        return .refused("The session isn’t ready. Open the terminal to check whether it needs input.")
    }

    func hasStarted(_ sessionID: String) -> Bool {
        guard let live = liveBySession[sessionID], live.waitingFor != WaitingReason.startQuestion else { return false }

        return live.pid > 0 || live.status != nil
    }

    // Claude asks before it loads a server that is not on the channel allowlist, and Berth's own server never is.
    // It has no launch option that trusts a folder, and that question starts on No.
    // No agent writes a session record until its questions are answered, so Berth reads them off the terminal.
    func answerStart(in id: Tab.ID, trustsFolder: Bool) async {
        guard let sessionID = tabs.first(where: { $0.id == id }).map(BrowserModel.key) else { return }

        defer { if startingSessions.removeValue(forKey: sessionID) != nil { refreshLive() } }
        var deadline = Date.now + 300
        while Date.now < deadline, let tab = tabs.first(where: { $0.id == id }), BrowserModel.key(of: tab) == sessionID {
            guard tab.agent == .claude ? !hasStarted(sessionID) : startingSessions[sessionID] != nil || CodexRunState(title: tab.label.title) == nil else { return }

            let lines = tab.input.visibleLines ?? []
            let start = startingSessions[sessionID]
            if start != nil, ClaudeScreenDialog.declinedFolderTrust(lines) { return close(id) }

            let question = tab.agent == .claude ? ClaudeScreenDialog.approval(lines: lines) : ClaudeScreenDialog.folderTrustQuestion(lines)
            if ClaudeScreenDialog.asksToLoadDevelopmentChannels(lines) {
                tab.input.sendKey(TerminalKeyPress(.enter))
                try? await Task.sleep(for: .seconds(1))
            } else if trustsFolder, let isSelected = ClaudeScreenDialog.selectsFolderTrust(lines) {
                tab.input.sendKey(TerminalKeyPress(isSelected ? .enter : .arrowDown))
                try? await Task.sleep(for: .seconds(1))
            } else if case .question? = question {
                deadline = .now + 300
                if tab.agent == .claude || start?.status != "waiting" { showStart(question, of: sessionID, in: tab.cwd) }
            } else if start?.status == "waiting", lines.contains(where: { !$0.allSatisfy(\.isWhitespace) }), tab.agent != .codex || CodexRunState(title: tab.label.title) != nil {
                if tab.agent == .codex { try? await Task.sleep(for: .seconds(1)) } // after No it shows its usual screen before its Command Center
                if ClaudeScreenDialog.showsCodexCommandCenter(tab.input.visibleLines ?? []) { return close(id) }

                showStart(nil, of: sessionID, in: tab.cwd)
            }
            guard await (try? Task.sleep(for: .milliseconds(250))) != nil else { return }
        }
    }

    private func showStart(_ question: PendingApproval?, of sessionID: String, in folder: String) {
        guard question == nil || startingSessions[sessionID].flatMap(screenApproval) != question else { return }

        let now = (Date.now.timeIntervalSince1970 * 1000).rounded()
        let live = LiveSession(pid: 0, sessionId: sessionID, cwd: folder, status: question == nil ? nil : "waiting", waitingFor: question == nil ? nil : WaitingReason.startQuestion, statusUpdatedAt: now, startedAt: now)
        startingSessions[sessionID] = live
        screenApprovals[sessionID] = question.map { (now, $0) }
        refreshLive()
    }
}
