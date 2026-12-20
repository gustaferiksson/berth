import BerthCore
import Foundation
import GhosttyTerminal

extension Store {
    func handoffTargets(from tab: Tab?) -> [Agent] {
        guard let tab, isConversationEnabled, tab.kind == .claude, tab.sessionID != nil, tab.agent.harness.readTranscript != nil else { return [] }

        return Agent.allCases.filter { $0 != tab.agent && Self.isEnabled($0) && $0.harness.supports(.conversation) }
    }

    func beginHandoff(from id: Tab.ID, to target: Agent) {
        guard handoffTargets(from: tabs.first { $0.id == id }).contains(target) else { return }

        pendingHandoffs[id] = target
        handoffLaunch[id] = LaunchChoice(agent: target)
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
        guard let url = sessionIndex(for: tab.agent).url(ofSession: sessionID), let read = tab.agent.harness.readTranscript,
              let chunk = await Task.detached(operation: { read(url, nil, []) }).value
        else { return "\(name)’s transcript couldn’t be read, so the handoff wasn’t started" }

        let prompt = Handoff.prompt(for: message, turns: Turn.turns(from: chunk.entries), source: tab.agent, sessionID: sessionID, transcript: url, hasEarlier: chunk.start > 0)
        let startsWithPrompt = target.harness.launchPromptVariable != nil
        guard let newID = openSession(target, cwd: tab.cwd, checkout: .main, pasting: startsWithPrompt ? prompt : nil, options: handoffLaunch[id]?.options) else { return "The folder is missing" }

        let link = HandoffLink(source: tab.agent, sessionID: sessionID, title: sessionsByID[sessionID]?.title)
        if let newSession = tabs.first(where: { $0.id == newID })?.sessionID { linkHandoff(link, to: newSession) } else { handoffClaims[newID] = link }
        linkChildTab(newID, to: tab)
        pendingHandoffs[id] = nil
        if !startsWithPrompt { Task { await deliver(prompt, to: newID) } }
        return nil
    }

    func handoffWarning(from id: Tab.ID) -> String? {
        guard let tab = tabs.first(where: { $0.id == id }), let target = pendingHandoffs[id], let sessionID = tab.sessionID, let tasks = conversationModels[id]?.tasks, !tasks.isEmpty else { return nil }

        refreshLive()
        if let status = liveBySession[sessionID]?.status, status == "waiting" || status == "busy" { return nil }

        let isOne = tasks.count == 1
        return "\(tab.agent.name) still has \(RemoteTask.summary(of: tasks).replacing(" · ", with: " and ")) running. \(isOne ? "It keeps" : "They keep") running in this session after the handoff, and \(target.name) won’t see \(isOne ? "its" : "their") results."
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

    func deliver(_ prompt: String, to id: Tab.ID, waiting seconds: TimeInterval = 60) async {
        let deadline = Date.now + seconds
        while let tab = tabs.first(where: { $0.id == id }) {
            guard !Task.isCancelled else { return }

            if let sessionID = tab.sessionID {
                if case .refused = await submit(prompt, files: [], to: sessionID), !Task.isCancelled { draftPrompt(prompt, in: id) }
                return
            }
            if tab.agent == .codex, CodexRunState(title: tab.terminal.title) == .ready {
                tab.terminal.paste(text: prompt)
                guard await (try? Task.sleep(for: .milliseconds(300))) != nil else { return }

                tab.terminal.sendKey(.enter)
                return
            }
            guard Date.now < deadline, await (try? Task.sleep(for: .milliseconds(250))) != nil else { break }
        }
        if !Task.isCancelled, tabs.contains(where: { $0.id == id }) { draftPrompt(prompt, in: id) }
    }

    // Claude asks before it loads a server that is not on the channel allowlist, and Berth's own server never is
    func confirmDevelopmentChannels(in id: Tab.ID) async {
        let deadline = Date.now + 300
        while Date.now < deadline, let tab = tabs.first(where: { $0.id == id }), tab.sessionID.flatMap({ liveBySession[$0] }) == nil {
            if let lines = tab.terminal.visibleLines, ClaudeScreenDialog.asksToLoadDevelopmentChannels(lines) {
                tab.terminal.sendKey(.enter)
                return
            }
            guard await (try? Task.sleep(for: .milliseconds(250))) != nil else { return }
        }
    }
}
