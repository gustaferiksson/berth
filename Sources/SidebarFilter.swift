import BerthCore
import Foundation
import GhosttyTerminal

enum SidebarStatus: String, CaseIterable, Identifiable {
    case all
    case working
    case needsYou
    case unread
    case flagged
    case shell

    var id: Self { self }

    var title: String {
        switch self {
        case .all: "All"
        case .working: "Working"
        case .needsYou: "Needs You"
        case .unread: "Unread"
        case .flagged: "Flagged"
        case .shell: "Background Shell"
        }
    }

    var symbol: String {
        switch self {
        case .all: "tray"
        case .working: "ellipsis.circle"
        case .needsYou: "exclamationmark.circle"
        case .unread: "circlebadge"
        case .flagged: "flag"
        case .shell: "terminal"
        }
    }
}

typealias SidebarSource = (group: SessionGroup, entries: [GroupEntry])

struct SidebarSources {
    let groups: [SidebarSource]
    let attention: [GroupEntry]
}

extension Store {
    func matchesStatus(_ status: SidebarStatus, _ session: SessionSummary) -> Bool {
        switch status {
        case .all: true
        case .working: liveBySession[session.id]?.activity == .working
        case .needsYou: if case .needsInput = liveBySession[session.id]?.activity { true } else { false }
        case .unread: isUnread(session)
        case .flagged: flaggedIDs.contains(session.id)
        case .shell: backgroundShellIDs.contains(session.id)
        }
    }

    func sidebarCount(_ status: SidebarStatus) -> Int {
        let hidden = Set((archivedSessions + snoozedSessions).map(\.id))
        return sessionsByID.values.count(where: { !hidden.contains($0.id) && matchesStatus(status, $0) })
    }

    var sidebarSources: SidebarSources {
        let groups = sidebarGroups
        let entries = groups.flatMap(\.entries)
        let standalone = (entries + pinnedSessions.map { GroupEntry.session($0.id) }).compactMap { entry -> SessionSummary? in
            guard case let .session(id) = entry else { return nil }

            return sessionsByID[id]
        }
        let tasks = entries.compactMap { entry -> SessionTask? in
            guard case let .task(id) = entry else { return nil }

            return sessionTasks.first { $0.id == id }
        }
        let waiting = Set(liveBySession.values.filter { if case .needsInput = $0.activity { true } else { false } }.map(\.sessionId))
        return SidebarSources(groups: groups, attention: SessionGrouping.needingYou(standalone, tasks: tasks, waiting: waiting))
    }

    var sidebarLayout: SidebarLayout { sidebarLayout(filter: sidebarFilter, status: sidebarStatus) }

    func sidebarLayout(filter: String, status: SidebarStatus) -> SidebarLayout {
        let words = filter.split(whereSeparator: \.isWhitespace).map(String.init)
        let matches = { (fields: [String]) in words.allSatisfy { word in fields.contains { $0.localizedStandardContains(word) } } }
        let matchesSession = { (session: SessionSummary) in
            self.matchesStatus(status, session) && (words.isEmpty || matches([session.title, URL(filePath: session.checkout).lastPathComponent] + session.branches + (self.pullRequest(for: session).map { ["#\($0.number)"] } ?? []) + session.issueRefs.map { "#\($0.number)" }))
        }
        let isFiltering = !words.isEmpty || status != .all
        let matchesTab = { (tab: Tab) in
            status == .all && (words.isEmpty || matches([tab.title(terminalTitle: tab.terminal.title, sessionTitle: self.sessionTitle(of: tab)), URL(filePath: tab.folder).lastPathComponent]))
        }
        let sources = sidebarSources
        let selected = selectedSessionID
        let layoutEntry = { (entry: GroupEntry) -> SidebarLayout.Entry? in
            switch entry {
            case let .session(id):
                return self.sessionsByID[id].map(matchesSession) == false ? nil : .session(id)

            case let .task(id):
                let task = self.sessionTasks.first { $0.id == id }
                let isTaskMatch = words.isEmpty || task.map { matches([$0.title] + ($0.issue.map { ["#\($0.number)"] } ?? [])) } == true
                let members = task?.sessions.filter { self.matchesStatus(status, $0) && (isTaskMatch || matchesSession($0)) }.map(\.id) ?? []
                guard task?.sessions.count != 1 else { return members.first.map { .session($0) } }

                let isAutoExpanded = task?.sessions.contains { session in
                    if session.id == selected { return true }
                    if case .needsInput = self.liveBySession[session.id]?.activity { return true }
                    return false
                } == true
                return members.isEmpty ? nil : .task(id: id, memberIDs: members, isAutoExpanded: isAutoExpanded)
            }
        }
        let attention = sources.attention.compactMap(layoutEntry)
        let attentionIDs = Set(attention.map(\.id))
        let sidebarGroups = sources.groups.compactMap { group, entries -> SidebarLayout.Group? in
            let entries = entries.compactMap(layoutEntry).filter { !attentionIDs.contains($0.id) }
            guard !entries.isEmpty || (group.custom != nil && !isFiltering) else { return nil }

            let lastInUse = entries.lastIndex { entry in
                guard case let .session(id) = entry else { return false }

                return selected == id || (liveBySession[id]?.activity ?? .idle) != .idle
            }
            let visibleLimit = max(group.kind == .flat ? 15 : 5, (lastInUse ?? -1) + 1)

            return SidebarLayout.Group(
                source: SessionGroup(kind: group.kind, sessions: []),
                entries: entries,
                visibleLimit: visibleLimit,
                folders: group.folder.map { Array(Set(group.sessions.map(\.checkout)).union([$0])).sorted() } ?? []
            )
        }
        let tabIDs = (terminals + unlistedClaudeTabs).filter(matchesTab).map(\.id)
        let pinnedIDs = pinnedSessions.filter { !attentionIDs.contains($0.id) && matchesSession($0) }.map(\.id)
        let archivedIDs = archivedSessions.filter(matchesSession).map(\.id)
        let snoozedIDs = snoozedSessions.filter(matchesSession).map(\.id)
        let hasHidden = !archivedSessions.isEmpty || !snoozedSessions.isEmpty
        let isEmpty = hasScanned && groups.isEmpty && pinnedSessions.isEmpty && tabs.isEmpty && !hasHidden
        return SidebarLayout(
            tabIDs: tabIDs,
            attention: attention,
            pinnedIDs: pinnedIDs,
            groups: sidebarGroups,
            snoozedIDs: snoozedIDs,
            archivedIDs: archivedIDs,
            isEmpty: isEmpty,
            filter: filter,
            status: status,
            hasNoMatches: isFiltering && tabIDs.isEmpty && attention.isEmpty && pinnedIDs.isEmpty && sidebarGroups.isEmpty && snoozedIDs.isEmpty && archivedIDs.isEmpty
        )
    }
}
