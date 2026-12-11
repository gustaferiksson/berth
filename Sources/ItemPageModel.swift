import BerthCore
import Foundation

@MainActor
@Observable
final class ItemPageModel {
    enum Phase {
        case loading
        case loaded(ItemPage)
        case unavailable
    }

    let reference: ItemReference
    private(set) var phase = Phase.loading
    private(set) var isSending = false
    var notice: String?
    var actionNotice: String?

    var page: ItemPage? {
        guard case let .loaded(page) = phase else { return nil }

        return page
    }

    private var servesFixtures: Bool {
        #if DEBUG
        Snapshot.output != nil && Snapshot.itemActionsRepository != reference.repository
        #else
        false
        #endif
    }

    init(reference: ItemReference) {
        self.reference = reference
    }

    func load() async {
        #if DEBUG
        if servesFixtures {
            phase = Snapshot.itemPage(for: reference).map(Phase.loaded) ?? .unavailable
            return
        }
        #endif
        let reference = reference
        let includesProjects = UserDefaults.standard.bool(forKey: ProjectsModel.enabledKey)
        let loaded = await Task.detached { PullRequestStatus.page(repository: reference.repository, number: reference.number, includesProjects: includesProjects) }.value
        guard !Task.isCancelled else { return }

        if let loaded {
            phase = .loaded(loaded)
        } else if page == nil {
            phase = .unavailable
        }
    }

    func comment(_ body: String) async -> Bool {
        await perform(ItemAction.comment(repository: reference.repository, number: reference.number, isPullRequest: reference.isPullRequest, body: body))
    }

    func review(_ event: ItemAction.ReviewEvent, body: String) async -> Bool {
        guard let page else { return false }

        let arguments = page.pendingReviewID.map { ItemAction.submitPendingReview(reviewID: $0, event: event, body: body) }
            ?? ItemAction.review(repository: reference.repository, number: reference.number, event: event, body: body)
        return await perform(arguments)
    }

    func merge(_ method: ItemPage.MergeMethod) async {
        _ = await perform(ItemAction.merge(repository: reference.repository, number: reference.number, method: method))
    }

    func setOpen(_ isOpen: Bool) async {
        _ = await perform(ItemAction.setIssueOpen(repository: reference.repository, number: reference.number, isOpen: isOpen))
    }

    private func perform(_ arguments: [String]) async -> Bool {
        guard !isSending else { return false }

        isSending = true
        notice = nil
        defer { isSending = false }

        if servesFixtures { return true }

        switch await Task.detached(operation: { PullRequestStatus.perform(arguments) }).value {
        case let .failure(failure):
            notice = failure.message
            return false

        case .success:
            await load()
            return true
        }
    }
}
