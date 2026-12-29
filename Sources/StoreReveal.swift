import BerthCore
import BerthUI
import Foundation

enum RevealTarget {
    case pullRequest(PullRequestLink)
    case issue(IssueRef)
    case commit(String, model: ReviewModel)
    case session(String)
    case agent(String)

    var url: URL? {
        switch self {
        case let .pullRequest(link): URL(string: "https://github.com/\(link.repository)/pull/\(link.number)")
        case let .issue(issue): issue.url
        case .commit, .session, .agent: nil
        }
    }
}

extension Store {
    func continueHandoff(_ activity: NSUserActivity) -> Bool {
        guard let id = SessionHandoff.sessionID(in: activity) else { return false }

        return activate(.session(id))
    }

    func openLink(_ url: URL) {
        if let link = PullRequestLink.parse(url.absoluteString) { return reveal(.pullRequest(link)) }
        if let reference = ItemReference(url: url) { return reveal(.issue(IssueRef(repository: reference.repository, number: reference.number))) }

        openExternalLink(url)
    }

    func openExternalLink(_ url: URL) {
        guard !browser.isSnapshot, let session = sessionTab, LinkDestination.resolve(url) == .berth || session.remote != nil && LoopbackURL.allows(url) else {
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
        case let .agent(id): if !showAgentTab(id) { activate(.session(id)) }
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
        guard reviewSession != nil else {
            let plan = opening(of: link)
            switch plan {
            case .session, .tab:
                if let url = RevealTarget.pullRequest(link).url { openPullRequest(link, url: url, opening: plan) }

            case .worktree, .noCheckout:
                showItem(ItemReference(repository: link.repository, number: link.number, isPullRequest: true))
            }
            return
        }

        showPullRequestDetails(link)
    }

    private func revealIssue(_ issue: IssueRef) {
        guard reviewSession != nil else {
            showItem(ItemReference(repository: issue.repository, number: issue.number, isPullRequest: false))
            return
        }

        showIssueDetails(issue)
    }
}
