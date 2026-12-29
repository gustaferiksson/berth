import AppKit
import BerthCore
import BerthUI
import Foundation

struct ReviewPullRequestCopy {
    let head: String
    let folder: URL
    let language: ReviewLanguage
}

extension ReviewModel {
    nonisolated static let pullRequestCopyCache = URL.cachesDirectory
        .appending(path: Bundle.main.bundleIdentifier ?? "dev.gustaf.berth", directoryHint: .isDirectory)
        .appending(path: "pr-copies", directoryHint: .isDirectory)
    static var pullRequestStates: [PullRequestLink: PullRequestState] = [:]
    static let launchPrune: Void = {
        let cache = pullRequestCopyCache
        Task.detached(priority: .utility) { PullRequestCopy.prune(in: cache) }
    }()

    private static var openCopyFolders: Set<URL> = []
    private static var approvedCopies: Set<PullRequestLink> = []
    private static var declinedCopies: Set<PullRequestLink> = []

    func language(for document: ReviewDocument) -> ReviewLanguage? {
        guard let link = document.pullRequestLink else { return language }

        return pullRequestCopies[link]?.language
    }

    func pullRequestCopy(of entry: ReviewPullRequest, head: String) async -> ReviewPullRequestCopy? {
        let link = entry.id
        Self.pullRequestStates[link] = entry.pullRequest.state
        guard UserDefaults.standard.bool(forKey: GeneralSettings.languageServersKey), !MachinePath.isElsewhere(entry.location.root), [.open, .draft].contains(entry.pullRequest.state) else { return nil }

        if let copy = pullRequestCopies[link], copy.head == head { return copy }
        guard !Self.declinedCopies.contains(link), await approvesPullRequestCopy(entry) else { return nil }

        let cache = Self.pullRequestCopyCache
        guard let folder = try? await PullRequestCopy.build(link: link, head: head, repositoryRoot: entry.location.root, in: cache) else { return nil }

        if let copy = pullRequestCopies[link], copy.head == head { return copy }

        pullRequestCopies[link]?.language.stop()
        let copy = ReviewPullRequestCopy(head: head, folder: folder, language: ReviewLanguage(root: folder.path))
        pullRequestCopies[link] = copy
        Self.openCopyFolders.insert(folder)

        let finished = Set(Self.pullRequestStates.filter { ![.open, .draft].contains($0.value) }.keys)
        let open = Self.openCopyFolders
        Task.detached(priority: .utility) { PullRequestCopy.prune(in: cache, keeping: open, finished: finished) }
        return copy
    }

    func releasePullRequestCopies() {
        for (link, copy) in pullRequestCopies where !tabs.contains(where: { $0.history.contains { $0.pullRequestLink == link } }) {
            copy.language.stop()
            Self.openCopyFolders.remove(copy.folder)
            pullRequestCopies[link] = nil
        }
    }

    func stopLanguages() {
        language?.stop()
        stopPullRequestCopies()
    }

    func stopPullRequestCopies() {
        for copy in pullRequestCopies.values {
            copy.language.stop()
            Self.openCopyFolders.remove(copy.folder)
        }
        pullRequestCopies = [:]
    }

    private func approvesPullRequestCopy(_ entry: ReviewPullRequest) async -> Bool {
        let link = entry.id
        if Self.approvedCopies.contains(link) { return true }

        let trust = await Self.trust(of: entry)
        if trust?.isOwn == true {
            Self.approvedCopies.insert(link)
            return true
        }

        let isApproved = Self.confirmPullRequestCopy(of: entry, trust: trust)
        if isApproved { Self.approvedCopies.insert(link) } else { Self.declinedCopies.insert(link) }
        return isApproved
    }

    private static func trust(of entry: ReviewPullRequest) async -> PullRequestTrust? {
        #if DEBUG
        if Snapshot.output != nil {
            let parts = (UserDefaults.standard.string(forKey: "snapshotReviewPullRequestTrust") ?? "mara:mara").split(separator: ":").map(String.init)
            return PullRequestTrust(author: parts[0], viewer: parts.count > 1 ? parts[1] : parts[0], isFork: parts.contains("fork"))
        }
        #endif
        let link = entry.id
        return await Task.detached { PullRequestStatus.trust(of: link) }.value
    }

    private static func confirmPullRequestCopy(of entry: ReviewPullRequest, trust: PullRequestTrust?) -> Bool {
        #if DEBUG
        if Snapshot.output != nil {
            let answer = UserDefaults.standard.bool(forKey: "snapshotReviewPullRequestConfirm")
            print("PR copy gate asked for PR #\(entry.id.number) by \(trust?.author ?? "unknown"), fork \(trust?.isFork == true), answered \(answer)")
            return answer
        }
        #endif
        let alert = NSAlert()
        alert.messageText = "Run language servers on this pull request’s code?"
        let source = trust.map { $0.isFork ? "a fork by \($0.author)" : "\($0.author)" } ?? "an author Berth couldn’t look up"
        alert.informativeText = "PR #\(entry.id.number) comes from \(source). Language servers and the build scripts they run execute the code in a copy of the pull request."
        alert.addButton(withTitle: "Run Language Servers")
        alert.addButton(withTitle: "Not Now")
        return alert.runModal() == .alertFirstButtonReturn
    }
}
