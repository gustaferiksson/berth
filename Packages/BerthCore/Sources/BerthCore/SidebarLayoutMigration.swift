import Foundation

public enum SidebarLayoutMigration {
    public static let version = 1

    public static func groupingMode(stored: String?) -> GroupingMode {
        stored == "repository" || stored == "project" ? .repository : .flat
    }

    public static func collapsedGroups(_ collapsed: [String], showsCustomGroups: Bool?, customGroupIDs: [UUID]) -> [String] {
        let kept = collapsed.filter { !$0.hasPrefix("recent:") && !$0.hasPrefix("task:") }
        guard showsCustomGroups == false else { return kept }

        let hidden = customGroupIDs.map { "custom:\($0.uuidString)" }.filter { !kept.contains($0) }
        return kept + hidden
    }
}
