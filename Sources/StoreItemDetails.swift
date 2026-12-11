import BerthCore
import Foundation

extension Store {
    @discardableResult
    func showPullRequestDetails(_ link: PullRequestLink) -> Bool {
        showItemDetails(ReviewDocument(path: "", compare: nil, pullRequestLink: PullRequestLink(repository: link.repository.lowercased(), number: link.number), pullRequestTab: .details))
    }

    @discardableResult
    func showIssueDetails(_ issue: IssueRef) -> Bool {
        showItemDetails(ReviewDocument(path: "", compare: nil, issue: issue))
    }

    func sessions(workingOn issue: IssueRef) -> [SessionSummary] {
        activeSessions.filter { namedIssues(of: $0).contains(issue) }.sorted { $0.lastPrompt > $1.lastPrompt }
    }

    func openPullRequestDiff(of page: ItemPage, path: String?) async -> String? {
        let repository = page.preview.repository
        guard let model = reviewModel else { return "Open a session with Review turned on to see the diff" }
        guard let root = localCheckout(of: repository) else { return "Berth has no local clone of \(repository)" }

        let state: PullRequestState = switch page.preview.state {
        case .draft: .draft
        case .merged: .merged
        case .closed, .completed, .notPlanned: .closed
        case .open: .open
        }
        let pullRequest = PullRequest(number: page.preview.number, url: page.preview.url, title: page.preview.title, state: state, baseRefName: page.preview.baseRefName, headRefName: page.preview.headRefName)
        let entry = ReviewPullRequest(pullRequest: pullRequest, repository: repository, root: root)
        await model.openPullRequestDiff(entry)
        guard let path, let document = model.selectedDocument, let file = model.pullRequestFiles[entry.location]?.files.first(where: { $0.path == path }) else { return nil }

        model.selectPullRequestFile(file, in: document)
        return nil
    }

    func checkOutPullRequest(of page: ItemPage) async -> String? {
        let preview = page.preview
        guard let sessionID = selectedSessionID, let root = localCheckout(of: preview.repository) else { return "Berth has no local clone of \(preview.repository)" }

        let pullRequest = PullRequest(number: preview.number, url: preview.url, title: preview.title, state: .open, baseRefName: preview.baseRefName, headRefName: preview.headRefName)
        return await checkOutReviewPullRequest(pullRequest, replacing: root, in: sessionID)
    }

    func cycleShownTabs(by offset: Int) {
        if shownPane == .browser {
            browser.selectTab(offset: offset)
        } else if [.review, .files].contains(PaletteContext(in: self)), let model = reviewModel, model.tabs.count > 1 {
            model.cycleTab(by: offset)
        } else {
            cycleTab(by: offset)
        }
    }

    @discardableResult
    func showAgentTab(_ sessionID: String) -> Bool {
        guard sessionID != selectedSessionID, openDocumentTab(ReviewDocument(path: "", compare: nil, agent: sessionID)), let model = reviewModel, let id = model.selectedTabID else { return false }

        model.keep(id)
        return true
    }

    @discardableResult
    func showSubagentTab(_ subagent: Subagent, ofSession sessionID: String) -> Bool {
        guard openDocumentTab(ReviewDocument(path: "", compare: nil, subagent: ReviewSubagent(sessionID: sessionID, id: subagent.id, title: subagent.description))),
              let model = reviewModel, let id = model.selectedTabID else { return false }

        model.keep(id)
        return true
    }

    var selectedSubagentTab: ReviewTab? {
        guard shownPane == .changes, let model = reviewModel, !model.isPreviewSelected, let tab = model.selectedTab, tab.document.subagent != nil else { return nil }

        return tab
    }

    func tasks(ofOpenSession sessionID: String) -> [SessionBackgroundTask] {
        if sessionTab?.sessionID == sessionID { return backgroundTasks }

        return tab(forSession: sessionID).flatMap { sideConversationModels[$0.id] }?.tasks.map(SessionBackgroundTask.init) ?? []
    }

    func subagentModel(agentID: String?, toolUseID: String?, inSession sessionID: String) -> ConversationSubagentModel? {
        guard let tab = tab(forSession: sessionID) else { return nil }

        let index = sessionIndex(for: tab.agent)
        guard let session = index.url(ofSession: sessionID),
              let subagent = tab.agent.harness.locateSubagent(index.root, session, agentID, toolUseID)
        else { return nil }

        return ConversationSubagentModel(subagent: subagent, root: index.root, session: session, harness: tab.agent.harness)
    }

    private func showItemDetails(_ document: ReviewDocument) -> Bool {
        guard openDocumentTab(document), let sessionID = selectedSessionID else { return false }

        reviewScopes[sessionID] = ReviewScope.pullRequests.rawValue
        return true
    }

    private func openDocumentTab(_ document: ReviewDocument) -> Bool {
        guard UserDefaults.standard.bool(forKey: GeneralSettings.reviewKey), let session = sessionTab else { return false }

        showsReviewPanel = true
        prepareReviewModel()
        guard let model = reviewModel else { return false }

        sessionPanes[session.id] = nil
        model.open(document)
        return true
    }
}
