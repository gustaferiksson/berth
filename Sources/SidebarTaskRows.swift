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

struct SidebarSecondLine: RawRepresentable, Equatable {
    static let key = "sidebarHistoryLine"

    var showsProject = false
    var showsBranch = false
    var showsActivity = false

    var isEmpty: Bool { !showsProject && !showsBranch && !showsActivity }

    var rawValue: String {
        let parts = [showsProject ? "project" : nil, showsBranch ? "branch" : nil, showsActivity ? "activity" : nil].compactMap(\.self)
        return parts.isEmpty ? "off" : parts.joined(separator: ",")
    }

    init() {}

    init(rawValue: String) {
        let parts = Set(rawValue.split(separator: ","))
        showsProject = parts.contains("project") || parts.contains("projectAndBranch")
        showsBranch = parts.contains("branch") || parts.contains("projectAndBranch")
        showsActivity = parts.contains("activity")
    }
}

extension EnvironmentValues {
    @Entry var sidebarSecondLine = SidebarSecondLine()
    @Entry var waitingDelegateCounts: [SidebarItem: Int] = [:]
}
