import Foundation

enum SidebarSecondaryLine: String, CaseIterable {
    case single, repository, activity, both

    static let key = "sidebarSecondaryLine"

    var showsRepository: Bool { self == .repository || self == .both }
    var showsActivity: Bool { self == .activity || self == .both }

    var title: String {
        switch self {
        case .single: "None"
        case .repository: "Repository and branch"
        case .activity: "Last activity"
        case .both: "Repository, branch and last activity"
        }
    }
}
