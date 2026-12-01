@testable import BerthCore
import Foundation
import Testing

struct SidebarLayoutTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func session(_ id: String, _ cwd: String, minutesAgo: Double) -> SessionSummary {
        SessionSummary(id: id, cwd: cwd, title: id, lastActivity: now.addingTimeInterval(-minutesAgo * 60))
    }

    private struct Sidebar {
        let attention: [GroupEntry]
        let pinned: [String]
        let groups: [(id: String, entries: [GroupEntry])]
        let snoozed: [String]
        let done: [String]
    }

    private func sidebar(
        mode: GroupingMode,
        customGroups: [CustomGroup] = [],
        roots: [String: String] = [:],
        waiting: Set<String> = []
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
        let grouping = SessionGrouping(mode: mode, customGroups: customGroups, repositoryRoots: roots)
        let all = grouping.groups(pins.rest).map { ($0.id, SessionTask.entries(of: $0.sessions, tasks: [task])) }
        let standalone = (all.flatMap(\.1) + pins.pinned.map { GroupEntry.session($0.id) }).compactMap { entry -> SessionSummary? in
            guard case let .session(id) = entry else { return nil }

            return sessions.first { $0.id == id }
        }
        let shownTasks = all.flatMap(\.1).filter { if case .task = $0 { true } else { false } }.map { _ in task }
        let attention = SessionGrouping.needingYou(standalone, tasks: shownTasks, waiting: waiting)
        let groups = all.map { ($0.0, $0.1.filter { !attention.contains($0) }) }
        return Sidebar(
            attention: attention,
            pinned: pins.pinned.map(\.id).filter { id in !attention.contains(.session(id)) },
            groups: groups.filter { !$0.1.isEmpty || $0.0.hasPrefix("custom:") },
            snoozed: snooze.snoozed.map(\.id),
            done: archive.archived.map(\.id)
        )
    }

    @Test func activityIsOneNewestFirstListWithTheTaskAtItsNewestMember() {
        let layout = sidebar(mode: .flat)
        #expect(layout.groups.map(\.id) == ["flat"])
        #expect(layout.groups[0].entries == [.task("task:one"), .session("solo")])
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

    @Test func waitingSessionsAndTasksFloatToTheTopNewestFirstAndLeaveTheirGroups() {
        for mode in GroupingMode.allCases {
            let layout = sidebar(mode: mode, waiting: ["solo", "web", "pinned"])
            #expect(layout.attention == [.task("task:one"), .session("pinned"), .session("solo")])
            #expect(layout.pinned.isEmpty)
            #expect(layout.groups.flatMap(\.entries).isEmpty)
        }
    }

    @Test func busySessionsStayInTheirGroupsWithoutAnActiveSection() {
        let layout = sidebar(mode: .flat, waiting: ["solo"])
        #expect(layout.attention == [.session("solo")])
        #expect(layout.pinned == ["pinned"])
        #expect(layout.groups[0].entries == [.task("task:one")])
    }

    @Test func nothingFloatsWhenNothingIsWaiting() {
        #expect(sidebar(mode: .flat).attention.isEmpty)
    }

    @Test func customGroupsSitInTheirSlotInBothModes() {
        let docs = CustomGroup(name: "Docs", rules: [FolderRule(path: "/r/docs", includesSubfolders: false)], slot: 1)
        let empty = CustomGroup(name: "Empty", rules: [], slot: 0)
        let activity = sidebar(mode: .flat, customGroups: [empty, docs])
        #expect(activity.groups.map(\.id) == ["custom:\(empty.id.uuidString)", "custom:\(docs.id.uuidString)", "flat"])
        let repository = sidebar(mode: .repository, customGroups: [empty, docs])
        #expect(repository.groups.map(\.id) == ["custom:\(empty.id.uuidString)", "custom:\(docs.id.uuidString)", "/r/acme", "/r/infra"])
    }

    @Test func storedGroupingModesMapOntoTheTwoThatRemain() {
        #expect(SidebarLayoutMigration.groupingMode(stored: nil) == .flat)
        #expect(SidebarLayoutMigration.groupingMode(stored: "flat") == .flat)
        #expect(SidebarLayoutMigration.groupingMode(stored: "recent") == .flat)
        #expect(SidebarLayoutMigration.groupingMode(stored: "project") == .repository)
        #expect(SidebarLayoutMigration.groupingMode(stored: "repository") == .repository)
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
