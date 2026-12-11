import BerthCore
import Foundation

enum SidebarSegment: String, CaseIterable, Identifiable {
    case sessions, terminals, issues, pullRequests

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sessions: "Sessions"
        case .terminals: "Terminals"
        case .issues: "Issues"
        case .pullRequests: "PRs"
        }
    }

    var symbol: String {
        switch self {
        case .sessions: "bubble.left.and.text.bubble.right"
        case .terminals: "terminal"
        case .issues: "smallcircle.filled.circle"
        case .pullRequests: "arrow.triangle.pull"
        }
    }

    var itemKind: ItemKind? {
        switch self {
        case .issues: .issue
        case .pullRequests: .pullRequest
        case .sessions, .terminals: nil
        }
    }
}

extension Store {
    var knownRepositories: [String] {
        Array(Set(repositories.values.compactMap(\.self)))
    }

    var needsAttention: Bool {
        !sidebarLayout.attentionIDs.isEmpty
    }

    func sidebarSegmentDidChange(from previous: SidebarSegment) {
        guard sidebarSegment != previous else { return }

        if persistsTabs { UserDefaults.standard.set(sidebarSegment.rawValue, forKey: "sidebarSegment") }
        guard let kind = sidebarSegment.itemKind else { return }

        itemLists.activate(kind)
        itemLists.link(linkedAgents())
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
        if case let .tab(id) = item, tabs.first(where: { $0.id == id })?.kind == .shell {
            sidebarSegment = .terminals
        } else if sidebarSegment != .sessions {
            sidebarSegment = .sessions
        }
    }

    func linkedAgents() -> [String: Agent] {
        activeSessions.sorted { $0.lastPrompt > $1.lastPrompt }.reduce(into: [:]) { map, session in
            let keys = pullRequests(of: session).map { "\($0.repository.lowercased())#\($0.number)" } + namedIssues(of: session).map { "\($0.repository.lowercased())#\($0.number)" }
            for key in keys where map[key] == nil { map[key] = session.agent }
        }
    }
}
