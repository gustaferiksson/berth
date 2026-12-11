import BerthCore
import Foundation

struct StoredDocumentTabs: Codable, Equatable {
    struct Tab: Codable, Equatable {
        var path = ""
        var compare: String?
        var pullRequest: PullRequestLink?
        var issue: IssueRef?
        var agent: String?
        var isPreview = false

        init?(_ tab: ReviewTab) {
            let document = tab.document
            guard document.subagent == nil else { return nil }

            path = document.path
            issue = document.issue
            agent = document.agent
            isPreview = tab.isPreview
            if document.pullRequestTab == .details {
                pullRequest = document.pullRequestLink
            } else if document.pullRequestTab != nil || document.pullRequestLink != nil {
                return nil
            }
            switch document.compare {
            case nil: break
            case .uncommitted: compare = "uncommitted"
            case .committed: compare = "committed"
            case let .commit(sha): compare = "commit:\(sha)"
            case .range: return nil
            }
        }

        var document: ReviewDocument {
            let compare: ReviewCompare? = switch compare {
            case "uncommitted": .uncommitted
            case "committed": .committed
            case let .some(value) where value.hasPrefix("commit:"): .commit(String(value.dropFirst("commit:".count)))
            default: nil
            }
            return ReviewDocument(path: path, compare: compare, pullRequestLink: pullRequest, pullRequestTab: pullRequest == nil ? nil : .details, issue: issue, agent: agent)
        }
    }

    var tabs: [Tab]
    var selected: Int?

    init?(_ model: ReviewModel) {
        let stored = model.tabs.compactMap { tab in Tab(tab).map { (id: tab.id, tab: $0) } }
        guard !stored.isEmpty else { return nil }

        tabs = stored.map(\.tab)
        selected = stored.firstIndex { $0.id == model.selectedTabID }
    }
}

extension ReviewModel {
    func restore(_ stored: StoredDocumentTabs) {
        tabs = stored.tabs.map { ReviewTab(id: UUID(), history: [$0.document], index: 0, isPreview: $0.isPreview) }
        selectedTabID = stored.selected.flatMap { tabs.indices.contains($0) ? tabs[$0].id : nil } ?? tabs.last?.id
    }
}

extension Store {
    func attachDocumentTabs(to model: ReviewModel, key: String) {
        if persistsTabs, model.tabs.isEmpty, let stored = documentTabs[key] { model.restore(stored) }
        model.onTabsChange = { [weak self, weak model] in
            guard let self, let model else { return }

            let stored = StoredDocumentTabs(model)
            if documentTabs[key] != stored { documentTabs[key] = stored }
        }
    }
}
