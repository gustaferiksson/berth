import SwiftUI

enum FinishedMembers: String, CaseIterable {
    case show, dim, hide

    static let key = "sidebarFinishedMembers"

    var title: LocalizedStringKey {
        switch self {
        case .show: "Show"
        case .dim: "Show dimmed"
        case .hide: "Hide"
        }
    }
}

enum HistoryRowLine: String, CaseIterable {
    case off, activity, project, branch, projectAndBranch

    static let key = "sidebarHistoryLine"

    var title: LocalizedStringKey {
        if self == .activity { return "Last Activity" }
        if self == .project { return "Project" }
        if self == .branch { return "Branch" }
        if self == .projectAndBranch { return "Project and Branch" }
        return "None"
    }
}

extension EnvironmentValues {
    @Entry var historyRowLine = HistoryRowLine.off
}
