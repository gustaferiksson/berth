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
    func matchesStatus(_ status: SidebarStatus, _ session: SessionSummary, waitingDelegates: Int = 0) -> Bool {
        if status != .all, status != .flagged, isDelegate(session.id) { return false }

        return switch status {
        case .all: true
        case .working: liveBySession[session.id]?.activity == .working
        case .needsYou: if case .needsInput = liveBySession[session.id]?.activity { true } else { waitingDelegates > 0 }
        case .unread: isUnread(session)
        case .flagged: flaggedIDs.contains(session.id)
        case .shell: backgroundShellIDs.contains(session.id)
        }
    }

    func sidebarCount(_ status: SidebarStatus) -> Int {
        let hidden = Set((archivedSessions + snoozedSessions).map(\.id))
        let waiting = status == .needsYou ? waitingDelegateCounts : [:]
        let sessions = sessionsByID.values.count { session in
            let count = waiting[.session(session.id), default: 0]
            return (showsDelegates || !isDelegate(session.id)) && (!hidden.contains(session.id) || count > 0)
                && matchesStatus(status, session, waitingDelegates: count)
        }
        return sessions + waiting.keys.count { if case .tab = $0 { true } else { false } }
    }

    private func sidebarSources(waiting: [SidebarItem: Int]) -> SidebarSources {
        let active = sidebarActive
        let groups = sidebarGroups
        let liveIDs = activeLiveIDs
        let candidates: [SessionSummary]
        if groupingMode == .tasks {
            candidates = groups.flatMap(\.group.sessions) + pinnedSessions
        } else {
            let pinned = pinnedSessions.filter { !liveIDs.contains($0.id) }.map { GroupEntry.session($0.id) }
            let entries = (active.map { [$0.entries] } ?? []) + groups.map(\.entries) + [pinned]
            candidates = entries.joined().compactMap { entry -> SessionSummary? in
                guard case let .session(id) = entry else { return nil }

                return sessionsByID[id]
            }
        }
        let parents = waiting.keys.compactMap { item -> SessionSummary? in
            guard case let .session(id) = item else { return nil }

            return sessionsByID[id]
        }
        let attention = Dictionary((candidates + parents).map { ($0.id, $0) }) { first, _ in first }.values
            .filter { matchesStatus(.needsYou, $0, waitingDelegates: waiting[.session($0.id), default: 0]) }
            .sorted { ($1.lastPrompt, $0.id) < ($0.lastPrompt, $1.id) }
        return SidebarSources(active: active, groups: groups, attention: attention)
    }

    var activeLiveIDs: Set<String> { groupingMode == .tasks ? [] : Set(liveSessions.map(\.id)) }

    var sidebarActive: SidebarSource? {
        guard groupingMode != .tasks else { return nil }

        let starting = unlistedClaudeTabs
        guard !liveSessions.isEmpty || !starting.isEmpty else { return nil }

        return (SessionGroup(kind: .active, sessions: liveSessions), starting, SessionTask.activeEntries(of: liveSessions, tasks: sessionTasks))
    }

    private var unlistedClaudeTabs: [Tab] {
        let listed = Set(activeSessions.map(\.id))
        return tabs.filter { tab in
            guard tab.kind == .claude else { return false }
            guard let id = tab.sessionID else { return true }

            return !listed.contains(id) && (!isDelegate(id, tabID: tab.id) || sessionsByID[id] == nil)
        }
    }

    var sidebarGroups: [SidebarSource] {
        if groupingMode == .tasks {
            let group = groups.first ?? SessionGroup(kind: .tasks, sessions: [])
            let starting = unlistedClaudeTabs
            let entries = SessionTask.taskEntries(of: group.sessions, tasks: sessionTasks)
            return entries.isEmpty && starting.isEmpty ? [] : [(group, starting, entries)]
        }

        let liveIDs = activeLiveIDs
        return groups
            .map { group in (group, [], SessionTask.entries(of: group.sessions, tasks: sessionTasks, liveIDs: liveIDs)) }
            .filter { $0.0.custom != nil || !$0.2.isEmpty }
    }

    func selectTab(number: Int) {
        let candidates = sidebarOrderedTabs
        guard !candidates.isEmpty else { return }

        let target = number >= 9 ? candidates[candidates.count - 1] : candidates.indices.contains(number - 1) ? candidates[number - 1] : nil
        guard let target else { return }

        activate(.tab(target.id))
    }

    func cycleTab(by offset: Int) {
        let candidates = sidebarOrderedTabs
        guard !candidates.isEmpty else { return }

        let current = candidates.firstIndex { $0.id == mainTabID } ?? 0
        activate(.tab(candidates[(current + offset + candidates.count) % candidates.count].id))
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

    func sidebarLayout(filter: String, status: SidebarStatus, showsDelegates: Bool? = nil) -> SidebarLayout {
        let words = filter.split(whereSeparator: \.isWhitespace).map(String.init)
        let includesDelegates = (showsDelegates ?? self.showsDelegates) || !words.isEmpty
        let waiting = waitingDelegateCounts
        let matches = { (fields: [String]) in words.allSatisfy { word in fields.contains { $0.localizedStandardContains(word) } } }
        let handoffSources = words.isEmpty ? Set(handoffLinks.compactMap { sessionsByID[$0.key] == nil ? nil : $0.value.sessionID }) : []
        let includesSession = { (id: String) in (includesDelegates || !self.isDelegate(id)) && !handoffSources.contains(id) }
        let matchesSessionStatus = { (session: SessionSummary) in
            includesSession(session.id) && self.matchesStatus(status, session, waitingDelegates: waiting[.session(session.id), default: 0])
        }
        let matchesSession = { (session: SessionSummary) in
            matchesSessionStatus(session) && (words.isEmpty || matches([session.title, URL(filePath: session.checkout).lastPathComponent] + session.branches + (self.pullRequest(for: session).map { ["#\($0.number)"] } ?? []) + session.issueRefs.map { "#\($0.number)" }))
        }
        let isFiltering = !words.isEmpty || status != .all
        let matchesTab = { (tab: Tab) in
            (status == .all || status == .needsYou && waiting[.tab(tab.id)] != nil)
                && (includesDelegates || !self.isDelegate(tab.sessionID, tabID: tab.id))
                && (words.isEmpty || matches([tab.title(terminalTitle: tab.terminal.title, sessionTitle: self.sessionTitle(of: tab)), URL(filePath: tab.folder).lastPathComponent]))
        }
        let sources = sidebarSources(waiting: waiting)
        let source = (sources.active.map { [$0] } ?? []) + sources.groups
        let attentionIDs = sources.attention.filter(matchesSession).map(\.id)
        let attention = Set(sources.attention.map(\.id))
        let entryIDs = source.flatMap(\.entries).flatMap { entry -> [String] in
            switch entry {
            case let .session(id): [id]
            case let .task(id): sessionTasksByID[id]?.sessions.map(\.id) ?? []
            }
        }.filter(includesSession)
        let parentIDs = Set(entryIDs + sources.attention.map(\.id) + pinnedSessions.lazy.map(\.id).filter(includesSession))
        let isChild = { (id: String) in
            !isFiltering && self.isDelegate(id) && self.parentLinks[id].map { $0 != id && parentIDs.contains($0) } == true
        }
        let nests = { (id: String) in isChild(id) && !attention.contains(id) }
        let childIDs = Dictionary(grouping: entryIDs.filter(nests)) { self.parentLinks[$0] ?? "" }
        let attentionTabIDs = tabs.filter { waiting[.tab($0.id)] != nil && matchesTab($0) }.map(\.id)
        let attentionTabs = Set(attentionTabIDs)
        var delegateTabIDs: [String: [Tab.ID]] = [:]
        if includesDelegates, !isFiltering {
            for child in tabs where child.sessionID == nil && isDelegate(nil, tabID: child.id) {
                guard let parentTab = delegateStates[child.id]?.parentTab, let parent = tabs.first(where: { $0.id == parentTab })?.sessionID,
                      parentIDs.contains(parent) else { continue }

                delegateTabIDs[parent, default: []].append(child.id)
            }
        }
        let nestedTabs = Set(delegateTabIDs.values.joined())
        let sidebarGroups = source.compactMap { group, tabs, entries -> SidebarLayout.Group? in
            let tabs = tabs.filter { !attentionTabs.contains($0.id) && !nestedTabs.contains($0.id) && matchesTab($0) }
            let entries = entries.compactMap { entry -> SidebarLayout.Entry? in
                switch entry {
                case let .session(id):
                    return !includesSession(id) || attention.contains(id) || nests(id) || sessionsByID[id].map(matchesSession) == false ? nil : .session(id)

                case let .task(id):
                    guard let task = sessionTasks.first(where: { $0.id == id }) else { return nil }

                    let isTaskMatch = words.isEmpty || matches([task.title] + (task.issue.map { ["#\($0.number)"] } ?? []))
                    let roots = task.sessions.filter { includesSession($0.id) && !isChild($0.id) }
                    let matchingIDs = roots.filter { !attention.contains($0.id) && matchesSessionStatus($0) && (isTaskMatch || matchesSession($0)) }.map(\.id)
                    guard !matchingIDs.isEmpty else { return nil }
                    guard task.sessions.count != 1, roots.count != 1 || self.tasks.tasks.first(where: { $0.id == id })?.origin == .local else { return matchingIDs.first.map { .session($0) } }

                    let members = SessionTask.orderedMembers(roots.map(\.id), parentLinks: parentLinks, driven: Set(roots.map(\.id).filter { isDelegate($0) || handoffLinks[$0] != nil })).filter(Set(matchingIDs).contains)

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
        let liveIDs = activeLiveIDs
        let pinnedIDs = pinnedSessions.filter { !liveIDs.contains($0.id) && !attention.contains($0.id) && matchesSession($0) }.map(\.id)
        let archivedIDs = archivedSessions.filter { matchesSession($0) && !attention.contains($0.id) }.map(\.id)
        let snoozedIDs = snoozedSessions.filter { matchesSession($0) && !attention.contains($0.id) }.map(\.id)
        let hasHidden = !archivedSessions.isEmpty || !snoozedSessions.isEmpty
        let isEmpty = hasScanned && groups.isEmpty && pinnedSessions.isEmpty && tabs.isEmpty && !hasHidden
        return SidebarLayout(
            terminalIDs: terminalIDs,
            attentionIDs: attentionIDs,
            attentionTabIDs: attentionTabIDs,
            waitingDelegateCounts: waiting,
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
