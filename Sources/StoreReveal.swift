import BerthCore
import Foundation

enum RevealTarget {
    case pullRequest(PullRequestLink)
    case issue(IssueRef)
    case commit(String, model: ReviewModel)
    case session(String)

    var url: URL? {
        switch self {
        case let .pullRequest(link): URL(string: "https://github.com/\(link.repository)/pull/\(link.number)")
        case let .issue(issue): issue.url
        case .commit, .session: nil
        }
    }
}

extension Store {
    func openLink(_ url: URL, from origin: LinkOrigin = .app) {
        if let link = PullRequestLink.parse(url.absoluteString) { return reveal(.pullRequest(link)) }
        if let reference = ItemReference(url: url) { return reveal(.issue(IssueRef(repository: reference.repository, number: reference.number))) }

        openExternalLink(url, from: origin)
    }

    func openExternalLink(_ url: URL, from origin: LinkOrigin = .app) {
        let defaults = UserDefaults.standard
        let destination = LinkDestination.resolve(
            url,
            opensGitHubInBerth: defaults.bool(forKey: BrowserModel.githubLinksKey),
            opensConversationLinksInBerth: origin == .conversation && defaults.string(forKey: BrowserModel.linksKey) == BrowserLinkTarget.berth.rawValue
        )
        guard !browser.isSnapshot, destination == .berth, let session = sessionTab else {
            browser.openOutside(url)
            return
        }

        browser.open(url, in: BrowserModel.key(of: session))
        showBrowserPane()
    }

    func reveal(_ target: RevealTarget) {
        switch target {
        case let .pullRequest(link): revealPullRequest(link)
        case let .issue(issue): revealIssue(issue)
        case let .commit(sha, model): Task { await model.openCommit(sha) }
        case let .session(id): activate(.session(id))
        }
    }

    func reveal(_ pullRequest: PullRequest) {
        guard let link = pullRequest.link else { return openExternalLink(pullRequest.url) }

        reveal(.pullRequest(link))
    }

    private var reviewSession: Tab? {
        guard UserDefaults.standard.bool(forKey: GeneralSettings.reviewKey), sessionTab?.sessionID != nil else { return nil }

        return sessionTab
    }

    private func revealPullRequest(_ link: PullRequestLink) {
        guard let session = reviewSession else {
            let plan = opening(of: link)
            switch plan {
            case .session, .tab:
                if let url = RevealTarget.pullRequest(link).url { openPullRequest(link, url: url, opening: plan) }

            case .worktree, .noCheckout:
                showPullRequestFailure = "Enable Review in Settings to show PR #\(link.number) here"
            }
            return
        }

        Task { await showPullRequestDetails(link, in: session) }
    }

    private func revealIssue(_ issue: IssueRef) {
        guard let session = reviewSession, let sessionID = session.sessionID else {
            launcherQuery = "\(issue.repository)#\(issue.number)"
            launcherMode = .issues
            return
        }

        activate(.tab(session.id))
        showsReviewPanel = true
        reviewScopes[sessionID] = ReviewScope.pullRequests.rawValue
        reviewModels[sessionID]?.openIssueDetails(issue)
    }

    private func showPullRequestDetails(_ link: PullRequestLink, in session: Tab) async {
        let pullRequest = if let known = linkedPullRequests[link] {
            known
        } else if Snapshot.output != nil {
            Snapshot.fixtureShownPullRequests[link] ?? Snapshot.fixtureLinkedPullRequests[link]
        } else {
            await PullRequestStatus.fetch([], linked: [link]).linked[link]
        }
        guard let sessionID = session.sessionID, let pullRequest else {
            showPullRequestFailure = "Couldn’t load \(link.repository) PR #\(link.number). Check that gh is signed in with access to the repository"
            return
        }
        guard activate(.tab(session.id)) else { return }

        showsReviewPanel = true
        guard let model = reviewModels[sessionID] else { return }

        reviewScopes[sessionID] = ReviewScope.pullRequests.rawValue
        model.openPullRequestDetails(link, pullRequest)
        guard let location = try? await resolveReviewPullRequest(number: link.number, repository: link.repository, path: nil, caller: session.folder, session: session.folder) else { return }

        shownReviewPullRequests[sessionID, default: [:]][link] = ReviewPullRequest(location: location, pullRequest: pullRequest)
        pullRequestMemory.add(link, root: location.root, to: sessionID)
    }
}
