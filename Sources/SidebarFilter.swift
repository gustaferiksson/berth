import BerthCore
import BerthUI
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

typealias SidebarSource = (group: SessionGroup, tabs: [Tab], entries: [GroupEntry])

struct SidebarSources {
    let active: SidebarSource?
    let groups: [SidebarSource]
    let attention: [SessionSummary]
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
        let active = sidebarActive
        let groups = sidebarGroups
        let liveIDs = activeLiveIDs
        let candidates: [SessionSummary]
        if groupingMode == .tasks {
            candidates = groups.flatMap(\.group.sessions) + pinnedSessions
        } else {
            let pinned = pinnedSessions.filter { !liveIDs.contains($0.id) }.map { GroupEntry.session($0.id) }
            let entries = (active.map { [$0.entries] } ?? []) + groups.map(\.entries) + [pinned]
            let children = ((active.map { [$0] } ?? []) + groups).flatMap(\.group.sessions).filter { parentLinks[$0.id] != nil && handoffLinks[$0.id] == nil }
            candidates = entries.joined().compactMap { entry -> SessionSummary? in
                guard case let .session(id) = entry else { return nil }

                return sessionsByID[id]
            } + children
        }
        let attention = Dictionary(candidates.map { ($0.id, $0) }) { first, _ in first }.values
            .filter { if case .needsInput = liveBySession[$0.id]?.activity { true } else { false } }
            .sorted { ($1.lastPrompt, $0.id) < ($0.lastPrompt, $1.id) }
        return SidebarSources(active: active, groups: groups, attention: attention)
    }

    var sidebarLayout: SidebarLayout { sidebarLayout(filter: sidebarFilter, status: sidebarStatus) }

    var sidebarOrderedTabs: [Tab] {
        let layout = sidebarLayout(filter: "", status: .all)
        let tabsByID = Dictionary(tabs.map { ($0.id, $0) }) { first, _ in first }
        func withChildren(_ id: String) -> [Tab] {
            [tab(forSession: id)].compactMap(\.self) + (layout.childIDs[id] ?? []).flatMap(withChildren) + (layout.delegateTabIDs[id] ?? []).compactMap { tabsByID[$0] }
        }
        let groupTabs = { (group: SidebarLayout.Group) -> [Tab] in
            group.tabIDs.compactMap { tabsByID[$0] } + group.entries.flatMap { entry in
                switch entry {
                case let .session(id): [id]
                case let .task(_, memberIDs, _): memberIDs
                }
            }.flatMap(withChildren)
        }
        return layout.terminalIDs.compactMap { tabsByID[$0] } + layout.attentionTabIDs.compactMap { tabsByID[$0] } + layout.attentionIDs.flatMap(withChildren)
            + (layout.active.map(groupTabs) ?? []) + layout.pinnedIDs.flatMap(withChildren)
            + layout.groups.flatMap(groupTabs)
    }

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
        let source = (sources.active.map { [$0] } ?? []) + sources.groups
        let attentionIDs = sources.attention.filter(matchesSession).map(\.id)
        let attention = Set(sources.attention.map(\.id))
        let entryIDs = source.flatMap(\.entries).flatMap { entry -> [String] in
            switch entry {
            case let .session(id): [id]
            case let .task(id): sessionTasksByID[id]?.sessions.map(\.id) ?? []
            }
        }
        let parentIDs = Set(entryIDs + sources.attention.map(\.id) + pinnedSessions.map(\.id))
        let isChild = { (id: String) in
            !isFiltering && self.handoffLinks[id] == nil && self.parentLinks[id].map { $0 != id && parentIDs.contains($0) } == true
        }
        let nests = { (id: String) in isChild(id) && !attention.contains(id) }
        let childIDs = Dictionary(grouping: entryIDs.filter(nests)) { self.parentLinks[$0] ?? "" }
        let sidebarGroups = source.compactMap { group, tabs, entries -> SidebarLayout.Group? in
            let tabs = tabs.filter(matchesTab)
            let entries = entries.compactMap { entry -> SidebarLayout.Entry? in
                switch entry {
                case let .session(id):
                    return attention.contains(id) || nests(id) || sessionsByID[id].map(matchesSession) == false ? nil : .session(id)

                case let .task(id):
                    guard let task = sessionTasks.first(where: { $0.id == id }) else { return nil }

                    let isTaskMatch = words.isEmpty || matches([task.title] + (task.issue.map { ["#\($0.number)"] } ?? []))
                    let roots = task.sessions.filter { !isChild($0.id) }
                    let matchingIDs = roots.filter { !attention.contains($0.id) && matchesStatus(status, $0) && (isTaskMatch || matchesSession($0)) }.map(\.id)
                    guard !matchingIDs.isEmpty else { return nil }
                    guard task.sessions.count != 1, roots.count != 1 || self.tasks.tasks.first(where: { $0.id == id })?.origin == .local else { return matchingIDs.first.map { .session($0) } }

                    let members = SessionTask.orderedMembers(roots.map(\.id), parentLinks: parentLinks, driven: Set(roots.map(\.id))).filter(Set(matchingIDs).contains)

                    let activeIDs = members.filter { memberID in
                        guard let session = sessionsByID[memberID] else { return false }

                        return tab(forSession: memberID) != nil || hasUnseenActivity(session) || RowState(live: liveBySession[memberID]) != nil
                    }
                    return .task(id: id, memberIDs: members, activeIDs: activeIDs)
                }
            }
            guard !tabs.isEmpty || !entries.isEmpty || (group.custom != nil && !isFiltering) else { return nil }

            let lastInUse = entries.lastIndex { entry in
                guard case let .session(id) = entry else { return false }

                return tab(forSession: id) != nil || (liveBySession[id]?.activity ?? .idle) != .idle
            }
            let visibleLimit = switch group.kind {
            case .tasks: 40
            case .recent: 15
            case .active: max(5, (lastInUse ?? -1) + 1)
            default: 5
            }

            return SidebarLayout.Group(
                source: SessionGroup(kind: group.kind, sessions: []),
                tabIDs: tabs.map(\.id),
                entries: entries,
                visibleLimit: visibleLimit,
                folders: group.folder.map { Array(Set(group.sessions.map(\.checkout)).union([$0])).sorted() } ?? []
            )
        }
        let terminalIDs = terminals.filter(matchesTab).map(\.id)
        let unclaimedDelegates = tabs.filter { $0.sessionID == nil && delegateParent(of: $0.id) != nil && matchesTab($0) }
        let attentionTabIDs = unclaimedDelegates.filter { delegateStates[$0.id]?.status == .waiting }.map(\.id)
        let delegateTabIDs = unclaimedDelegates.filter { delegateStates[$0.id]?.status != .waiting }.reduce(into: [String: [Tab.ID]]()) { nested, child in
            guard let parentTab = delegateStates[child.id]?.parentTab, let parent = tabs.first(where: { $0.id == parentTab })?.sessionID else { return }

            nested[parent, default: []].append(child.id)
        }
        let liveIDs = activeLiveIDs
        let pinnedIDs = pinnedSessions.filter { !liveIDs.contains($0.id) && !attention.contains($0.id) && matchesSession($0) }.map(\.id)
        let archivedIDs = archivedSessions.filter(matchesSession).map(\.id)
        let snoozedIDs = snoozedSessions.filter(matchesSession).map(\.id)
        let hasHidden = !archivedSessions.isEmpty || !snoozedSessions.isEmpty
        let isEmpty = hasScanned && groups.isEmpty && pinnedSessions.isEmpty && tabs.isEmpty && !hasHidden
        return SidebarLayout(
            terminalIDs: terminalIDs,
            attentionIDs: attentionIDs,
            attentionTabIDs: attentionTabIDs,
            delegateTabIDs: delegateTabIDs,
            childIDs: childIDs,
            pinnedIDs: pinnedIDs,
            active: sidebarGroups.first { $0.source.kind == .active },
            groups: sidebarGroups.filter { $0.source.kind != .active },
            snoozedIDs: snoozedIDs,
            archivedIDs: archivedIDs,
            isEmpty: isEmpty,
            filter: filter,
            status: status,
            hasNoMatches: isFiltering && terminalIDs.isEmpty && attentionIDs.isEmpty && attentionTabIDs.isEmpty && pinnedIDs.isEmpty && sidebarGroups.isEmpty && snoozedIDs.isEmpty && archivedIDs.isEmpty
        )
    }
}
