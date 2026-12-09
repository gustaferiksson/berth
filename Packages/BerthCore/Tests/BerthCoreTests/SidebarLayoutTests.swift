@testable import BerthCore
import Foundation
import Testing

struct SidebarLayoutTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let calendar = { var calendar = Calendar(identifier: .gregorian); calendar.timeZone = .gmt; return calendar }()

    private func session(_ id: String, _ cwd: String, minutesAgo: Double) -> SessionSummary {
        SessionSummary(id: id, cwd: cwd, title: id, lastActivity: now.addingTimeInterval(-minutesAgo * 60))
    }

    private struct Sidebar {
        let attention: [String]
        let active: [GroupEntry]
        let pinned: [String]
        let groups: [(id: String, entries: [GroupEntry])]
        let snoozed: [String]
        let done: [String]
    }

    private func sidebar(
        mode: GroupingMode,
        customGroups: [CustomGroup] = [],
        roots: [String: String] = [:],
        waiting: Set<String> = [],
        live: Set<String> = []
    ) -> Sidebar {
        let sessions = [
            session("api", "/r/acme", minutesAgo: 1),
            session("web", "/r/acme-web", minutesAgo: 2),
            session("docs", "/r/docs", minutesAgo: 3),
            session("pinned", "/r/acme", minutesAgo: 4),
            session("snoozed", "/r/docs", minutesAgo: 5),
            session("done", "/r/docs", minutesAgo: 6),
            session("solo", "/r/infra", minutesAgo: 7),
        ]
        let task = SessionTask(id: "task:one", title: "One", issue: nil, sessions: [sessions[0], sessions[1], sessions[2]])
        let archive = SessionArchive.split(sessions, archivedAt: ["done": now])
        let snooze = SessionSnooze.split(archive.active, snoozes: ["snoozed": .until(now.addingTimeInterval(3600))], waiting: [], now: now)
        let pins = SessionPins.split(snooze.awake, pinned: ["pinned"])
        let grouping = SessionGrouping(mode: mode, customGroups: customGroups, repositoryRoots: roots, now: now, calendar: calendar)
        let liveSessions = Dictionary(uniqueKeysWithValues: live.map { ($0, LiveSession(pid: 1, sessionId: $0, cwd: "/", status: waiting.contains($0) ? "waiting" : "busy")) })
        let active = grouping.active(pins.rest, live: liveSessions)
        let liveIDs = Set(active.map(\.id))
        let groups = grouping.groups(pins.rest).map { ($0.id, SessionTask.entries(of: $0.sessions, tasks: [task], liveIDs: liveIDs)) }
        let standalone = active.map(\.id).filter { id in waiting.contains(id) && task.sessions.allSatisfy { $0.id != id } }
        return Sidebar(
            attention: standalone,
            active: SessionTask.activeEntries(of: active, tasks: [task]),
            pinned: pins.pinned.map(\.id),
            groups: groups.filter { !$0.1.isEmpty || $0.0.hasPrefix("custom:") },
            snoozed: snooze.snoozed.map(\.id),
            done: archive.archived.map(\.id)
        )
    }

    @Test func activityIsDayGroupsNewestFirstWithTheTaskAtItsNewestMember() {
        let layout = sidebar(mode: .flat)
        #expect(layout.groups.map(\.id) == ["recent:today"])
        #expect(layout.groups[0].entries == [.task("task:one"), .session("solo")])
        #expect(layout.active.isEmpty)
        #expect(layout.pinned == ["pinned"])
        #expect(layout.snoozed == ["snoozed"])
        #expect(layout.done == ["done"])
    }

    @Test func repositoryMergesWorktreesAndPutsTheTaskInItsNewestMembersRepository() {
        let layout = sidebar(mode: .repository, roots: ["/r/acme-web": "/r/acme"])
        #expect(layout.groups.map(\.id) == ["/r/acme", "/r/infra"])
        #expect(layout.groups[0].entries == [.task("task:one")])
        #expect(layout.groups[1].entries == [.session("solo")])
    }

    @Test func liveSessionsLeaveTheListsInBothModes() {
        for mode in [GroupingMode.flat, .repository] {
            let layout = sidebar(mode: mode, waiting: ["solo"], live: ["web", "solo"])
            #expect(layout.active == [.task("task:one"), .session("solo")])
            #expect(layout.attention == ["solo"])
            #expect(layout.groups.flatMap(\.entries).isEmpty)
        }
    }

    @Test func customGroupsSitInTheirSlotInBothModes() {
        let docs = CustomGroup(name: "Docs", rules: [FolderRule(path: "/r/docs", includesSubfolders: false)], slot: 1)
        let empty = CustomGroup(name: "Empty", rules: [], slot: 0)
        let activity = sidebar(mode: .flat, customGroups: [empty, docs])
        #expect(activity.groups.map(\.id) == ["custom:\(empty.id.uuidString)", "custom:\(docs.id.uuidString)", "recent:today"])
        let repository = sidebar(mode: .repository, customGroups: [empty, docs])
        #expect(repository.groups.map(\.id) == ["custom:\(empty.id.uuidString)", "custom:\(docs.id.uuidString)", "/r/acme", "/r/infra"])
    }

    @Test func tasksUseOneGroupByPromptRecencyAndIgnoreCustomGroups() throws {
        let custom = CustomGroup(name: "Web", rules: [FolderRule(path: "/r/web", includesSubfolders: false)])
        let grouping = SessionGrouping(mode: .tasks, customGroups: [custom], repositoryRoots: [:])
        let older = SessionSummary(id: "older", cwd: "/r/web", title: "Older", lastActivity: now, lastPrompt: now - 60)
        let newer = session("newer", "/r/api", minutesAgo: 0.5)
        let groups = grouping.groups([older, newer])
        let group = try #require(groups.first)
        #expect(groups.count == 1)
        #expect(group.kind == .tasks)
        #expect(group.id == "tasks")
        #expect(group.title == "Tasks")
        #expect(group.sessions.map(\.id) == ["newer", "older"])
        #expect(grouping.groups([]).isEmpty)
    }

    @Test func storedGroupingModesIncludeTheDefaultAndLegacyValues() {
        #expect(GroupingMode.allCases == [.tasks, .flat, .repository])
        #expect(SidebarLayoutMigration.version == 3)
        #expect(SidebarLayoutMigration.groupingMode(stored: nil) == .flat)
        #expect(SidebarLayoutMigration.groupingMode(stored: "tasks") == .tasks)
        #expect(SidebarLayoutMigration.groupingMode(stored: "flat") == .flat)
        #expect(SidebarLayoutMigration.groupingMode(stored: "recent") == .flat)
        #expect(SidebarLayoutMigration.groupingMode(stored: "unknown") == .flat)
        #expect(SidebarLayoutMigration.groupingMode(stored: "project") == .repository)
        #expect(SidebarLayoutMigration.groupingMode(stored: "repository") == .repository)
    }

    @Test func groupingModeMigrationRestoresActivityFromVersionTwoTasks() {
        #expect(SidebarLayoutMigration.migratedGroupingMode(stored: "tasks", version: 2) == "flat")
        #expect(SidebarLayoutMigration.migratedGroupingMode(stored: "flat", version: 2) == "flat")
        #expect(SidebarLayoutMigration.migratedGroupingMode(stored: "repository", version: 2) == "repository")
        #expect(SidebarLayoutMigration.migratedGroupingMode(stored: "project", version: 2) == "repository")
    }

    @Test func groupingModeMigrationPreservesActivityAndTasksBeforeVersionTwo() {
        #expect(SidebarLayoutMigration.migratedGroupingMode(stored: "tasks", version: 1) == "tasks")
        #expect(SidebarLayoutMigration.migratedGroupingMode(stored: "flat", version: 1) == "flat")
        #expect(SidebarLayoutMigration.migratedGroupingMode(stored: nil, version: 0) == "flat")
    }

    @Test func groupingModeMigrationLeavesCurrentAndFutureVersionsUntouched() {
        #expect(SidebarLayoutMigration.migratedGroupingMode(stored: "tasks", version: 3) == "tasks")
        #expect(SidebarLayoutMigration.migratedGroupingMode(stored: nil, version: 3) == nil)
        #expect(SidebarLayoutMigration.migratedGroupingMode(stored: "future", version: 4) == "future")
    }

    @Test func hiddenCustomGroupsBecomeCollapsedAndOldBucketsAndTasksAreDropped() {
        let first = UUID()
        let second = UUID()
        let collapsed = ["/r/web", "recent:older", "recent:active", "task:one", "custom:\(second.uuidString)"]
        let hidden = SidebarLayoutMigration.collapsedGroups(collapsed, showsCustomGroups: false, customGroupIDs: [first, second])
        #expect(hidden == ["/r/web", "custom:\(second.uuidString)", "custom:\(first.uuidString)"])
        #expect(SidebarLayoutMigration.collapsedGroups(collapsed, showsCustomGroups: true, customGroupIDs: [first]) == ["/r/web", "custom:\(second.uuidString)"])
        #expect(SidebarLayoutMigration.collapsedGroups(collapsed, showsCustomGroups: nil, customGroupIDs: [first]) == ["/r/web", "custom:\(second.uuidString)"])
    }
}
