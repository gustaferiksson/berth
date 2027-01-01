import BerthCore
import Foundation

enum SidebarSegment: String, CaseIterable, Identifiable {
    case sessions, terminals, issues, pullRequests, projects

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sessions: "Sessions"
        case .terminals: "Terminals"
        case .projects: "Projects"
        case .issues: "Issues"
        case .pullRequests: "PRs"
        }
    }

    var symbol: String {
        switch self {
        case .sessions: "bubble.left.and.text.bubble.right"
        case .terminals: "terminal"
        case .projects: "folder"
        case .issues: "smallcircle.filled.circle"
        case .pullRequests: "arrow.triangle.pull"
        }
    }

    var showsSessions: Bool { self == .sessions || self == .terminals }

    var itemKind: ItemKind? {
        switch self {
        case .issues: .issue
        case .pullRequests: .pullRequest
        case .sessions, .terminals, .projects: nil
        }
    }
}

extension Store {
    var knownRepositories: [String] {
        Array(Set(repositories.values.compactMap(\.self)))
    }

    var needsAttention: Bool {
        let layout = sidebarLayout
        return !layout.attentionIDs.isEmpty || !layout.attentionTabIDs.isEmpty
    }

    func sidebarSegmentDidChange(from previous: SidebarSegment) {
        guard sidebarSegment != previous else { return }

        if persistsTabs { UserDefaults.standard.set(sidebarSegment.rawValue, forKey: "sidebarSegment") }
        guard let kind = sidebarSegment.itemKind else { return }

        itemLists.activate(kind)
        itemLists.link(itemSessionIDs())
        itemLists.refreshCounts(repositories: knownRepositories)
    }

    func refreshItemLists() {
        guard Snapshot.output == nil, sidebarSegment.itemKind != nil else { return }

        itemLists.refresh()
        itemLists.refreshCounts(repositories: knownRepositories)
    }

    func showItem(_ reference: ItemReference) {
        sidebarSegment = reference.isPullRequest ? .pullRequests : .issues
        itemLists.opened = reference
        itemLists.cursorID = "\(reference.repository.lowercased())#\(reference.number)"
    }

    func revealSidebarSegment(of item: SidebarItem) {
        if case let .tab(id) = item, terminals.contains(where: { $0.id == id }) {
            sidebarSegment = .terminals
        } else if sidebarSegment != .sessions {
            sidebarSegment = .sessions
        }
    }
}
