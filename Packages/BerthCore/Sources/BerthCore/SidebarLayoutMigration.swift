import Foundation

public enum SidebarLayoutMigration {
    public static let version = 3

    public static func groupingMode(stored: String?) -> GroupingMode {
        switch stored {
        case "tasks": .tasks
        case "repository", "project": .repository
        default: .flat
        }
    }

    public static func migratedGroupingMode(stored: String?, version storedVersion: Int) -> String? {
        guard storedVersion < version else { return stored }

        if storedVersion == 2, stored == "tasks" { return GroupingMode.flat.rawValue }
        return groupingMode(stored: stored).rawValue
    }

    public static func collapsedGroups(_ collapsed: [String], showsCustomGroups: Bool?, customGroupIDs: [UUID]) -> [String] {
        let kept = collapsed.filter { !$0.hasPrefix("recent:") && !$0.hasPrefix("task:") }
        guard showsCustomGroups == false else { return kept }

        let hidden = customGroupIDs.map { "custom:\($0.uuidString)" }.filter { !kept.contains($0) }
        return kept + hidden
    }
}
