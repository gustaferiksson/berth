import BerthCore
import BerthUI
import GhosttyTerminal
import SwiftUI
import UniformTypeIdentifiers

struct SidebarLayout: Equatable {
    enum Entry: Equatable, Identifiable {
        case session(String)
        case task(id: String, memberIDs: [String], activeIDs: [String])

        var id: String {
            switch self {
            case let .session(id), let .task(id, _, _): id
            }
        }

        var memberIDs: [String] {
            guard case let .task(_, memberIDs, _) = self else { return [] }

            return memberIDs
        }

        var activeIDs: [String] {
            guard case let .task(_, _, activeIDs) = self else { return [] }

            return activeIDs
        }

        var sessionCount: Int {
            guard case let .task(_, memberIDs, _) = self else { return 1 }

            return memberIDs.count
        }
    }

    struct Group: Equatable, Identifiable {
        let source: SessionGroup
        let tabIDs: [Tab.ID]
        let entries: [Entry]
        let visibleLimit: Int
        let folders: [String]
        var id: String { source.id }
    }

    let terminalIDs: [Tab.ID]
    let attentionIDs: [String]
    let attentionTabIDs: [Tab.ID]
    let waitingDelegateCounts: [SidebarItem: Int]
    let showsProjects: Bool
    let projectIDs: [UUID]
    let pinnedIDs: [String]
    let active: Group?
    let groups: [Group]
    let snoozedIDs: [String]
    let archivedIDs: [String]
    let isEmpty: Bool
    let filter: String
    let status: SidebarStatus
    let hasNoMatches: Bool
}

extension Store {
    func setGroupsExpanded(_ expanded: Bool) {
        guard persistsTabs else { return }

        let current = Set(sidebarGroups.filter { $0.group.kind != .tasks }.map(\.group.id) + [Sidebar.terminalsID, Sidebar.attentionID, Sidebar.projectsID] + (sidebarActive.map { [$0.group.id] } ?? []))
        let others = (UserDefaults.standard.string(forKey: "collapsedGroups") ?? "").split(separator: "\n").map(String.init).filter { !current.contains($0) }
        let listed = expanded ? [] : current.sorted()
        UserDefaults.standard.set((others + listed).joined(separator: "\n"), forKey: "collapsedGroups")
    }
}

struct Sidebar: View, Equatable {
    @Environment(Store.self) private var store
    @State private var mountedSegments: Set<SidebarSegment> = []

    static let terminalsID = "terminals"
    static let attentionID = "attention"
    static let projectsID = "projects"
    static let pinnedID = "pinned"

    // Its property wrappers never compare equal, so SwiftUI would re-render it on every ContentView update.
    static func == (_: Self, _: Self) -> Bool { true }

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        let segment = store.sidebarSegment
        let mounted = SidebarSegment.allCases.filter { $0 == segment || mountedSegments.contains($0) }
        ZStack {
            SessionLists(segments: mounted.filter { $0.itemKind == nil })
                .equatable()
            // swiftlint:disable:next foreach_inline_transform - at most the four sidebar segments
            ForEach(mounted.filter { $0.itemKind != nil }) { itemSegment in
                if let kind = itemSegment.itemKind {
                    ItemScopeList(kind: kind)
                        .equatable()
                        .opacity(itemSegment == segment ? 1 : 0)
                        .allowsHitTesting(itemSegment == segment)
                        .accessibilityHidden(itemSegment != segment)
                }
            }
        }
        .onChange(of: segment, initial: true) { mountedSegments.insert(segment) }
        .safeAreaInset(edge: .top, spacing: 0) {
            SidebarSegmentPicker()
                .padding(.horizontal, 10)
                .padding(.bottom, 6)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            GlassEffectContainer(spacing: 4) {
                VStack(spacing: 8) {
                    UsageBar()
                    if segment.itemKind == nil { SidebarFilterField() }
                }
            }
            .padding(10)
        }
    }
}

private struct SessionLists: View, Equatable {
    let segments: [SidebarSegment]
    @Environment(Store.self) private var store

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.segments == rhs.segments }

    var body: some View {
        let layout = store.sidebarLayout
        ZStack {
            ForEach(segments) { segment in
                SegmentScroller(segment: segment) {
                    SidebarList(layout: layout, segment: segment)
                        .equatable()
                }
            }
        }
        .onChange(of: store.selection) { previous, selection in
            if previous != selection, store.sidebarCursor != nil { store.sidebarCursor = nil }
        }
    }
}

private struct SegmentScroller<Content: View>: View {
    let segment: SidebarSegment
    @ViewBuilder let content: Content
    @Environment(Store.self) private var store

    var body: some View {
        let isShown = store.sidebarSegment == segment
        ScrollViewReader { proxy in
            content
                .onChange(of: isShown ? store.selection : nil, initial: true) { _, selection in
                    guard let selection else { return }

                    Task { proxy.scrollTo(selection) }
                }
                .onChange(of: store.lockedSessionID) { _, id in
                    guard isShown, let id else { return }

                    Task { proxy.scrollTo(SidebarItem.session(id)) }
                }
                .onChange(of: store.archivedSessions.last?.id, initial: true) { _, id in
                    guard isShown, Snapshot.scrollsToArchive, let id else { return }

                    Task { proxy.scrollTo(SidebarItem.session(id)) }
                }
                .onChange(of: store.sidebarCursor) { _, cursor in
                    guard isShown, let cursor else { return }

                    proxy.scrollTo(cursor)
                }
        }
        .opacity(isShown ? 1 : 0)
        .allowsHitTesting(isShown)
        .accessibilityHidden(!isShown)
    }
}

// Reads the segment in its own body, so showing or hiding a list never re-evaluates its rows.
private struct FocusableWhenShown: ViewModifier {
    let segment: SidebarSegment
    let isFocused: FocusState<Bool>.Binding
    @Environment(Store.self) private var store

    func body(content: Content) -> some View {
        content
            .focusable(store.sidebarSegment == segment)
            .focused(isFocused)
    }
}

private struct SidebarFilterField: View {
    @Environment(Store.self) private var store
    @FocusState private var isFocused: Bool

    var body: some View {
        @Bindable var store = store
        FilterCapsule(text: $store.sidebarFilter, isFocused: $isFocused) { press in
            guard press.key == .escape else { return .ignored }

            if store.sidebarFilter.isEmpty, store.sidebarStatus == .all {
                isFocused = false
                store.focusSelected()
            } else {
                store.sidebarFilter = ""
                store.sidebarStatus = .all
            }
            return .handled
        } options: {
            Menu {
                Picker("Show", selection: $store.sidebarStatus) {
                    ForEach(SidebarStatus.allCases) { status in
                        let count = status == .all ? 0 : store.sidebarCount(status)
                        Label(count > 0 ? "\(status.title) (\(count))" : status.title, systemImage: status.symbol).tag(status)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                Image(systemName: store.sidebarStatus == .all ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                    .foregroundStyle(store.sidebarStatus == .all ? Color.secondary : Color.accentColor)
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .accessibilityLabel("Show")
            .buttonStyle(.plain)
            .fixedSize()
            .help(store.sidebarStatus == .all ? "Show only the sessions a status dot marks: needs you, working, background shell, unread or flagged" : "Showing \(store.sidebarStatus.title.lowercased()) sessions")
        }
        .onChange(of: isFocused) { store.isSidebarFilterFocused = isFocused }
        .onDisappear { store.isSidebarFilterFocused = false }
        .onChange(of: store.sidebarFilterFocusRequests) { isFocused = true }
    }
}

private struct SidebarList: View, Equatable {
    let layout: SidebarLayout
    let segment: SidebarSegment
    @Environment(Store.self) private var store
    @Environment(\.ghosttyTheme) private var theme
    @AppStorage("collapsedGroups") private var collapsedGroups = ""
    @AppStorage("collapsedTasks") private var collapsedTasks = ""
    @AppStorage(FinishedMembers.key) private var finishedMembers = FinishedMembers.show
    @AppStorage(SidebarSecondLine.key) private var secondLine = SidebarSecondLine()
    @AppStorage("archivedExpanded") private var isArchiveExpanded = false
    @AppStorage("snoozedExpanded") private var isSnoozedExpanded = false
    @State private var expandedGroups = Snapshot.expandedGroups
    @State private var renaming: CustomGroup?
    @State private var renamingTask: SessionTask?
    @State private var taskName = ""
    @State private var deletingTask: SessionTask?
    @State private var finishingTask: SessionTask?
    @State private var browseRoot: String?
    @FocusState private var isFocused: Bool

    private struct Group {
        let layout: SidebarLayout.Group
        let entries: [SidebarLayout.Entry]
        let hiddenSessions: Int
        var id: String { layout.id }
        var isHeaderless: Bool { layout.source.kind == .tasks }
        var count: Int { layout.tabIDs.count + layout.entries.reduce(0) { $0 + $1.sessionCount } }
    }

    private enum Row: Hashable {
        case session(String)
        case task(String)
        case member(String)

        var item: SidebarItem {
            switch self {
            case let .session(id), let .member(id): .session(id)
            case let .task(id): .task(id)
            }
        }
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.layout == rhs.layout && lhs.segment == rhs.segment }

    private var groups: [Group] {
        layout.groups.map(visible)
    }

    private var active: Group? {
        layout.active.map(visible)
    }

    private var isFiltering: Bool {
        !layout.filter.isEmpty || layout.status != .all
    }

    private func visible(_ group: SidebarLayout.Group) -> Group {
        let entries = expandedGroups.contains(group.id) || !layout.filter.isEmpty ? group.entries : Array(group.entries.prefix(group.visibleLimit))
        return Group(layout: group, entries: entries, hiddenSessions: group.entries.count - entries.count)
    }

    private func rows(of entries: [SidebarLayout.Entry], kind: SessionGroup.Kind) -> [Row] {
        entries.flatMap { entry -> [Row] in
            guard case let .task(id, memberIDs, activeIDs) = entry else { return [.session(entry.id)] }

            if !isFiltering, collapsedTasks.split(separator: "\n").contains(Substring(id)) { return [.task(id)] }
            let active = memberIDs.filter(activeIDs.contains)
            guard isFiltering || finishedMembers != .hide else { return [.task(id)] + active.map(Row.member) }

            let ordered = kind == .tasks ? memberIDs : active + memberIDs.filter { !activeIDs.contains($0) }
            return [.task(id)] + ordered.map(Row.member)
        }
    }

    private var activeItems: [SidebarItem] {
        guard let active, !isCollapsed(active.id) else { return [] }

        return active.layout.tabIDs.map(SidebarItem.tab) + rows(of: active.entries, kind: active.layout.source.kind).map(\.item)
    }

    private var items: [SidebarItem] {
        guard segment == .sessions else { return (isCollapsed(Sidebar.terminalsID) ? [] : layout.terminalIDs).map(SidebarItem.tab) }

        let isAttentionCollapsed = isCollapsed(Sidebar.attentionID)
        return (isAttentionCollapsed ? [] : layout.attentionTabIDs).map(SidebarItem.tab)
            + (isAttentionCollapsed ? [] : layout.attentionIDs).map(SidebarItem.session)
            + (isCollapsed(Sidebar.projectsID) ? [] : layout.projectIDs).map(SidebarItem.project)
            + activeItems
            + (isCollapsed(Sidebar.pinnedID) ? [] : layout.pinnedIDs).map(SidebarItem.session)
            + groups.filter { $0.isHeaderless || !isCollapsed($0.id) }.flatMap { $0.layout.tabIDs.map(SidebarItem.tab) + rows(of: $0.entries, kind: $0.layout.source.kind).map(\.item) }
            + (isSnoozedExpanded ? layout.snoozedIDs : []).map(SidebarItem.session)
            + (isArchiveExpanded ? layout.archivedIDs : []).map(SidebarItem.session)
    }

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        let groups = groups
        List {
            if segment == .terminals {
                terminalsSection
            }
            if segment == .sessions, !layout.attentionIDs.isEmpty || !layout.attentionTabIDs.isEmpty {
                SidebarSection(title: "Needs Attention", help: "Waiting for you", count: layout.attentionTabIDs.count + layout.attentionIDs.count, tint: theme.needsYou, isExpanded: expansion(of: Sidebar.attentionID)) {
                    ForEach(layout.attentionTabIDs, id: \.self) { id in
                        TabItem(id: id, waitingDelegates: layout.waitingDelegateCounts[.tab(id), default: 0], card: .whole)
                            .id(SidebarItem.tab(id))
                    }
                    ForEach(layout.attentionIDs, id: \.self) { id in
                        SessionItem(id: id, place: .attention, waitingDelegates: layout.waitingDelegateCounts[.session(id), default: 0], card: .whole)
                            .id(SidebarItem.session(id))
                    }
                }
            }
            if segment == .sessions, layout.showsProjects {
                ProjectsSection(layout: layout, isExpanded: expansion(of: Sidebar.projectsID))
            }
            if segment == .sessions, let active {
                section(active, at: 0, in: [])
            }
            if segment == .sessions, !layout.pinnedIDs.isEmpty {
                SidebarSection(title: "Pinned", help: "Pinned sessions", count: layout.pinnedIDs.count, isExpanded: expansion(of: Sidebar.pinnedID)) {
                    ForEach(layout.pinnedIDs, id: \.self) { id in
                        SessionItem(id: id, place: .pinned)
                            .id(SidebarItem.session(id))
                            .draggable(PinDrag(id: id))
                            .modifier(GroupDropTarget<PinDrag>(indicatorOffset: 0) { movePin($0, onto: id) })
                    }
                }
            }
            ForEach(Array((segment == .sessions ? groups : []).enumerated()), id: \.element.id) { index, group in
                section(group, at: index, in: groups)
            }
            if segment == .sessions, groups.contains(where: { $0.layout.source.custom != nil }) {
                Color.clear
                    .frame(height: 12)
                    .modifier(GroupDropTarget<GroupDrag>(indicatorOffset: 2) { moveGroup($0, before: nil) })
                    .listRowInsets(EdgeInsets())
                    .accessibilityHidden(true)
            }
            if segment == .sessions, !layout.snoozedIDs.isEmpty {
                SidebarSection(title: "Snoozed", help: "Snoozed sessions", count: layout.snoozedIDs.count, isExpanded: $isSnoozedExpanded) {
                    ForEach(layout.snoozedIDs, id: \.self) { id in
                        SessionItem(id: id, place: .snoozed)
                            .id(SidebarItem.session(id))
                    }
                }
            }
            if segment == .sessions, !layout.archivedIDs.isEmpty {
                SidebarSection(title: "Done", help: "Done sessions", count: layout.archivedIDs.count, isExpanded: $isArchiveExpanded) {
                    ForEach(layout.archivedIDs, id: \.self) { id in
                        SessionItem(id: id, place: .archived)
                            .id(SidebarItem.session(id))
                    }
                }
            }
        }
        .environment(\.sidebarRowSize, .small)
        .environment(\.sidebarSecondLine, secondLine)
        .environment(\.sidebarSelection, SidebarSelection(items: items, isFocused: $isFocused))
        .modifier(FocusableWhenShown(segment: segment, isFocused: $isFocused))
        .focusEffectDisabled()
        .onChange(of: isFocused) { store.isSidebarListFocused = isFocused }
        .onDisappear { store.isSidebarListFocused = false }
        .onKeyPress(.downArrow, phases: [.down, .repeat]) { $0.modifiers.contains(.shift) ? extend(by: 1, in: items) : move(by: 1, in: items) }
        .onKeyPress(.upArrow, phases: [.down, .repeat]) { $0.modifiers.contains(.shift) ? extend(by: -1, in: items) : move(by: -1, in: items) }
        .onKeyPress(.return) {
            guard let item = store.sidebarCursor ?? store.selection else { return .ignored }

            store.activate(item)
            return .handled
        }
        .onKeyPress(keys: ["e"], phases: .down) { press in
            guard press.modifiers.isEmpty else { return .ignored }

            return markDone()
        }
        .onKeyPress(.escape) {
            guard !store.multiSelection.isEmpty || store.sidebarStatus != .all || !store.sidebarFilter.isEmpty else { return .ignored }

            store.multiSelection = []
            store.sidebarStatus = .all
            store.sidebarFilter = ""
            return .handled
        }
        .alert("Rename Task", isPresented: Binding(get: { renamingTask != nil }, set: { if !$0 { renamingTask = nil } })) {
            TextField("Task Name", text: $taskName)
            Button("Rename") { if let task = renamingTask { store.renameTask(task.id, to: taskName) } }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete “\(deletingTask?.title ?? "")”?", isPresented: Binding(get: { deletingTask != nil }, set: { if !$0 { deletingTask = nil } }), presenting: deletingTask) { task in
            Button("Delete Task", role: .destructive) { store.deleteTask(task.id) }
        } message: { _ in
            Text("Its sessions stay where they are and the task won’t form again from the same issue or pull request. No transcripts are deleted.")
        }
        .confirmationDialog("Mark “\(finishingTask?.title ?? "")” as Done?", isPresented: Binding(get: { finishingTask != nil }, set: { if !$0 { finishingTask = nil } }), presenting: finishingTask) { task in
            Button("Mark Task as Done") { store.markTaskDone(task.id) }
        } message: { task in
            let working = task.sessions.count { store.rowState(of: .session($0.id)).live?.activity == .working }
            Text("^[\(working) session](inflect: true) \(working == 1 ? "is" : "are") still working. Marking the task as done closes them.")
        }
        .onKeyPress(.leftArrow) { setExpanded(false, in: (active.map { [$0] } ?? []) + groups) }
        .onKeyPress(.rightArrow) { setExpanded(true, in: (active.map { [$0] } ?? []) + groups) }
        .onHover { store.isPointerInSidebar = $0 }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .fileImporter(isPresented: Binding(get: { browseRoot != nil }, set: { if !$0 { browseRoot = nil } }), allowedContentTypes: [.folder]) { result in
            guard case let .success(url) = result else { return }

            store.openSession(cwd: url.path)
        }
        .fileDialogDefaultDirectory(browseRoot.map { URL(filePath: $0) })
        .overlay {
            if segment == .terminals, layout.terminalIDs.isEmpty {
                ContentUnavailableView {
                    Label("No Terminals", systemImage: "apple.terminal")
                } actions: {
                    Button("New Terminal") { store.newTerminal() }
                }
            } else if segment == .terminals {
                EmptyView()
            } else if layout.hasNoMatches, layout.filter.isEmpty {
                ContentUnavailableView("No \(layout.status.title) Sessions", systemImage: layout.status.symbol)
            } else if layout.hasNoMatches {
                ContentUnavailableView.search(text: layout.filter)
            } else if layout.isEmpty, !store.localProjectsEnabled {
                ContentUnavailableView("No Sessions", systemImage: "bubble.left.and.text.bubble.right", description: Text("Start a session with the launcher (⌘N)."))
            }
        }
    }

    private func markDone() -> KeyPress.Result {
        if store.multiSelection.isEmpty, case let .task(id) = store.sidebarCursor ?? store.selection, let task = store.sessionTasks.first(where: { $0.id == id }) {
            markDone(task)
            return .handled
        }

        let selected = store.multiSelection.isEmpty ? [store.sidebarCursor ?? store.selection].compactMap { item -> String? in
            guard case let .session(id) = item else { return nil }

            return id
        } : store.multiSelectedSessions.map(\.id)
        // swiftlint:disable:next store_collection_in_row - the keyboard command acts on the entire selection
        let done = selected.filter { id in store.activeSessions.contains { $0.id == id } }
        guard !done.isEmpty else { return .ignored }

        for id in done { store.archive(id) }
        return .handled
    }

    private func markDone(_ task: SessionTask) {
        guard task.sessions.contains(where: { store.rowState(of: .session($0.id)).live?.activity == .working }) else { return store.markTaskDone(task.id) }

        finishingTask = task
    }

    private func move(by offset: Int, in items: [SidebarItem]) -> KeyPress.Result {
        guard !items.isEmpty else { return .ignored }

        if !store.multiSelection.isEmpty { store.multiSelection = [] }

        let current = (store.sidebarCursor ?? store.selection).flatMap(items.firstIndex(of:))
        let next = items[min(max((current ?? (offset > 0 ? -1 : items.count)) + offset, 0), items.count - 1)]
        let tab: Tab? = switch next {
        case let .tab(id): store.rowState(of: .tab(id)).tab
        case let .session(id): store.tab(forSession: id)
        case let .project(id): store.listedProjects.first { $0.id == id }.flatMap(store.tab(of:))
        case .task: nil
        }
        guard let tab else {
            store.sidebarCursor = next
            return .handled
        }

        store.selectedTabID = tab.id
        store.isHarborShown = false
        return .handled
    }

    private func extend(by offset: Int, in items: [SidebarItem]) -> KeyPress.Result {
        guard let lead = store.multiSelection.last ?? store.sidebarCursor ?? store.selection, let index = items.firstIndex(of: lead) else { return .ignored }

        store.extendMultiSelection(to: items[min(max(index + offset, 0), items.count - 1)], in: items)
        return .handled
    }

    private func setExpanded(_ expanded: Bool, in groups: [Group]) -> KeyPress.Result {
        let item = store.sidebarCursor ?? store.selection
        if layout.terminalIDs.contains(where: { .tab($0) == item }) {
            expansion(of: Sidebar.terminalsID).wrappedValue = expanded
            return .handled
        }
        if case let .session(id) = item, layout.attentionIDs.contains(id) {
            expansion(of: Sidebar.attentionID).wrappedValue = expanded
            return .handled
        }
        if case let .tab(id) = item, layout.attentionTabIDs.contains(id) {
            expansion(of: Sidebar.attentionID).wrappedValue = expanded
            return .handled
        }
        if case let .session(id) = item, layout.pinnedIDs.contains(id) {
            expansion(of: Sidebar.pinnedID).wrappedValue = expanded
            return .handled
        }
        if case .project = item {
            expansion(of: Sidebar.projectsID).wrappedValue = expanded
            return .handled
        }
        if case let .task(id) = item {
            taskExpansion(of: id).wrappedValue = expanded
            return .handled
        }
        guard let item, let group = groups.first(where: { group in
            group.layout.tabIDs.contains { .tab($0) == item } || group.layout.entries.contains { entry in
                switch item {
                case let .session(id): entry.id == id || entry.memberIDs.contains(id)
                case let .task(id): entry.id == id
                case .tab, .project: false
                }
            }
        }), !group.isHeaderless else { return .ignored }

        expansion(of: group.id).wrappedValue = expanded
        return .handled
    }

    private func moveGroup(_ id: String, before target: String?) -> Bool {
        withAnimation(.snappy(duration: 0.25)) { store.moveGroup(id, before: target) }
        return true
    }

    private func movePin(_ id: String, onto target: String) -> Bool {
        withAnimation(.snappy(duration: 0.25)) { store.movePin(id, onto: target) }
        return true
    }

    private var terminalsSection: some View {
        SidebarSection(isExpanded: expansion(of: Sidebar.terminalsID)) {
            ForEach(layout.terminalIDs, id: \.self) { id in
                TabItem(id: id)
                    .id(SidebarItem.tab(id))
            }
        } header: { expansion in
            SidebarSectionHeader(title: "Terminals", help: "Terminals", count: layout.terminalIDs.count, isExpanded: expansion) {
                let machines = store.machines.connections
                HStack(spacing: 0) {
                    Button("New Terminal", systemImage: "plus") { store.newTerminal() }
                        .help("New terminal (⌘T)")
                    if !machines.isEmpty {
                        Menu("New Terminal on Another Mac", systemImage: "chevron.down") {
                            ForEach(machines) { machine in
                                Button("New Terminal on \(machine.machine.name)") { machine.home.map { store.newTerminal(in: $0) } }
                                    .disabled(machine.state != .connected || machine.home == nil)
                            }
                        }
                        .menuStyle(.button)
                        .menuIndicator(.hidden)
                        .imageScale(.small)
                        .fixedSize()
                        .help("New terminal on another Mac")
                    }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(HeaderButtonStyle())
            }
        }
    }

    @ViewBuilder
    private func section(_ group: Group, at index: Int, in groups: [Group]) -> some View {
        if group.isHeaderless {
            groupRows(group)
        } else {
            SidebarSection(isExpanded: expansion(of: group.id)) {
                groupRows(group)
            } header: { expansion in
                header(group, at: index, in: groups, expansion: expansion)
            }
        }
    }

    @ViewBuilder
    private func groupRows(_ group: Group) -> some View {
        let isCards = group.layout.source.kind == .active
        ForEach(group.layout.tabIDs, id: \.self) { id in
            TabItem(id: id, card: isCards ? .whole : nil)
                .id(SidebarItem.tab(id))
        }
        let sectionRows = rows(of: group.entries, kind: group.layout.source.kind)
        let place: SessionItem.Place = [.active, .tasks].contains(group.layout.source.kind) ? .group : .history
        ForEach(Array(sectionRows.enumerated()), id: \.element) { index, row in
            let card = isCards ? cardSegment(at: index, in: sectionRows) : nil
            switch row {
            case let .session(id):
                SessionItem(id: id, place: place, card: card)
                    .id(SidebarItem.session(id))

            case let .task(id):
                let memberIDs = group.entries.first { $0.id == id }?.memberIDs ?? []
                TaskItem(id: id, memberIDs: memberIDs, isExpanded: taskExpansion(of: id), isOneLine: place == .history && secondLine.isEmpty, card: card, rename: { renamingTask = $0; taskName = $0.title }, markDone: markDone, delete: { deletingTask = $0 })
                    .id(SidebarItem.task(id))

            case let .member(id):
                SessionItem(id: id, place: place, isDimmed: finishedMembers == .dim && layout.filter.isEmpty && !group.layout.entries.contains { $0.activeIDs.contains(id) }, isTaskMember: true, card: card)
                    .id(SidebarItem.session(id))
            }
        }
        if group.hiddenSessions > 0 || expandedGroups.contains(group.id) && group.entries.count > group.layout.visibleLimit {
            let isExpanded = expandedGroups.contains(group.id)
            let toggle = {
                if isExpanded { expandedGroups.remove(group.id) } else { expandedGroups.insert(group.id) }
            }
            ShowMoreRow(isExpanded: isExpanded, hiddenCount: group.hiddenSessions, toggle: toggle)
        }
    }

    private func cardSegment(at index: Int, in rows: [Row]) -> CardSegment {
        let isMember = if case .member = rows[index] { true } else { false }
        let continues = if rows.indices.contains(index + 1), case .member = rows[index + 1] { true } else { false }
        if isMember { return continues ? .middle : .bottom }

        return continues ? .top : .whole
    }

    @ViewBuilder
    private func header(_ group: Group, at index: Int, in groups: [Group], expansion: Binding<Bool>) -> some View {
        let source = group.layout.source
        let custom = source.custom
        let singleFolder = source.folder ?? custom.flatMap { $0.rules.count == 1 && !$0.rules[0].includesSubfolders ? $0.rules[0].path : nil }
        let rename = renaming.flatMap { group in
            group.id == custom?.id ? GroupRenameField(group: group, renaming: $renaming) : nil
        }
        let header = SidebarSectionHeader(
            title: source.title,
            help: source.folder.map { MachinePath.display($0) } ?? custom.map { $0.rules.map { MachinePath.display($0.path) }.joined(separator: ", ") } ?? source.title,
            count: group.count,
            symbol: source.folder == nil && custom == nil ? nil : "folder",
            isExpanded: expansion,
            accessory: singleFolder != nil || custom != nil ? newSessionAccessory(folder: singleFolder, custom: custom) : nil,
            replacementTitle: rename
        )
        .contextMenu {
            if let custom {
                customGroupMenu(custom, at: index, in: groups, singleFolder: singleFolder)
            } else if let folder = source.folder {
                folderGroupMenu(group.layout.folders, root: folder, title: source.title)
            }
        }
        SwiftUI.Group {
            if custom != nil, rename == nil {
                header.draggable(GroupDrag(id: source.id))
            } else {
                header
            }
        }
        .modifier(GroupDropTarget<GroupDrag>(indicatorOffset: 0) { moveGroup($0, before: group.id) })
    }

    @ViewBuilder
    private func newSessionAccessory(folder: String?, custom: CustomGroup?) -> some View {
        if let folder {
            Button("New Session", systemImage: "plus") { store.openSession(cwd: folder) }
                .help("New session in \(URL(filePath: folder).lastPathComponent)")
                .labelStyle(.iconOnly)
                .buttonStyle(HeaderButtonStyle())
                .contextMenu { NewSessionWithMenu(store: store, folder: folder) }
        } else if let custom {
            Menu {
                startItems(custom)
            } label: {
                Label("New Session", systemImage: "plus").labelStyle(.iconOnly)
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(HeaderButtonStyle())
            .fixedSize()
            .help("New session in \(custom.name)")
        }
    }

    @ViewBuilder
    private func startItems(_ custom: CustomGroup) -> some View {
        let candidates = store.knownFolders.map(\.path).filter(custom.matches) + custom.rules.filter { !$0.includesSubfolders }.map(\.path)
        // swiftlint:disable:next main_thread_file_probe - built lazily when opening a custom group's start menu
        let folders = NSOrderedSet(array: candidates).array.compactMap { $0 as? String }.filter { MachinePath.isElsewhere($0) || FileManager.default.fileExists(atPath: $0) }
        Section("Start in") {
            ForEach(folders, id: \.self) { folder in
                Button(URL(filePath: folder).lastPathComponent) { store.openSession(cwd: folder) }
            }
        }
        Section {
            // swiftlint:disable:next foreach_inline_transform - a menu over one group's few folder rules, built when it opens
            ForEach(custom.rules.filter { $0.includesSubfolders && !MachinePath.isElsewhere($0.path) }, id: \.path) { rule in
                Button("Other Folder in \(URL(filePath: rule.path).lastPathComponent)…") { browseRoot = rule.path }
            }
        }
    }

    @ViewBuilder
    private func customGroupMenu(_ custom: CustomGroup, at index: Int, in groups: [Group], singleFolder: String?) -> some View {
        let count = store.groupingMode == .flat ? groups.count { $0.layout.source.custom != nil } : groups.count
        if let singleFolder {
            Button("New Session") { store.openSession(cwd: singleFolder) }
            NewSessionWithMenu(store: store, folder: singleFolder)
        } else {
            Menu("New Session in") { startItems(custom) }
        }
        Divider()
        Button("Edit Group…") { store.editingGroup = custom }
        Button("Rename") { renaming = custom }
        if index > 0 { Button("Move Up") { store.moveGroup(groups[index].id, before: groups[index - 1].id) } }
        if index < count - 1 { Button("Move Down") { store.moveGroup(groups[index].id, before: groups.dropFirst(index + 2).first?.id) } }
        Divider()
        Button("Delete Group…", role: .destructive) { store.deletingGroup = custom }
    }

    @ViewBuilder
    private func folderGroupMenu(_ folders: [String], root: String, title: String) -> some View {
        Button("New Session") { store.openSession(cwd: root) }
        NewSessionWithMenu(store: store, folder: root)
        Menu("Add to Group") {
            ForEach(store.customGroups) { custom in
                Button(custom.name) { for folder in folders { store.addFolder(folder, to: custom.id) } }
            }
            if !store.customGroups.isEmpty { Divider() }
            Button("New Group from \(title)…") { store.editingGroup = CustomGroup(name: title, rules: folders.map { FolderRule(path: $0, includesSubfolders: false) }) }
        }
        Divider()
        Button("Copy Path") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(MachinePath.unwrapped(root), forType: .string)
        }
        if !MachinePath.isElsewhere(root) { Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: root)]) } }
    }

    private func isCollapsed(_ id: String) -> Bool {
        if !layout.filter.isEmpty { return false }

        return collapsedGroups.split(separator: "\n").contains { $0 == id }
    }

    private func taskExpansion(of id: String) -> Binding<Bool> {
        Binding {
            isFiltering || !collapsedTasks.split(separator: "\n").contains(Substring(id))
        } set: { expanded in
            guard !isFiltering else { return }

            let others = collapsedTasks.split(separator: "\n").filter { $0 != id }.map(String.init)
            collapsedTasks = (expanded ? others : others + [id]).joined(separator: "\n")
        }
    }

    private func expansion(of id: String) -> Binding<Bool> {
        Binding {
            !isCollapsed(id)
        } set: { expanded in
            let others = collapsedGroups.split(separator: "\n").filter { $0 != id }.map(String.init)
            collapsedGroups = (expanded ? others : others + [id]).joined(separator: "\n")
        }
    }
}

private struct TabItem: View {
    let id: Tab.ID
    var waitingDelegates = 0
    var card: CardSegment?
    @Environment(Store.self) private var store

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        let tab = store.rowState(of: .tab(id)).tab
        let watch = tab?.sessionID.flatMap { store.pullRequestWatch(for: $0) }
        Group {
            HStack(spacing: 0) {
                if let tab, tab.kind == .shell {
                    TabRow(tab: tab)
                        .help(MachinePath.display(tab.folder))
                } else if let tab {
                    TabRow(tab: tab, status: store.rowState(of: .session(BrowserModel.key(of: tab))).status, watch: watch, waitingChildren: waitingDelegates)
                }
            }
            .modifier(RowChrome(item: .tab(id), hoverID: id.uuidString, height: card == nil ? SidebarRowLayout.twoLineHeight : SidebarRowLayout.cardHeight, close: tab?.kind == .shell ? { store.close(id) } : nil, card: card))
            .help(tab?.kind == .shell ? tab.map { MachinePath.display($0.folder) } ?? "" : "")
            .contextMenu {
                if store.multiSelection.contains(.tab(id)) {
                    MultiSelectionMenu()
                } else if tab?.kind == .shell {
                    Button("Open in Separate Window") { store.openInSeparateWindow(.tab(id)) }
                    Button("Close Terminal") { store.close(id) }
                } else {
                    Button("Open in Separate Window") { store.openInSeparateWindow(.tab(id)) }
                    Button("New Terminal") { store.newTerminal(for: id) }
                    Button("Unload Session") { store.unload([id]) }
                    ForEach(store.handoffTargets(from: tab), id: \.self) { target in
                        Button("Continue in \(target.name)") { store.beginHandoff(from: id, to: target) }
                    }
                    if let sessionID = tab?.sessionID {
                        if watch != nil { SidebarStopWatchingButton(sessionID: sessionID) }
                        CopySessionIDButton(sessionID: sessionID)
                    }
                }
            }
        }
    }
}

struct SessionItem: View {
    enum Place: Equatable {
        case attention
        case project
        case pinned
        case group
        case history
        case snoozed
        case archived
    }

    static let memberIndent = 12.0

    let id: String
    let place: Place
    var isDimmed = false
    var isTaskMember = false
    var waitingDelegates = 0
    var card: CardSegment?
    var project: ListedProject?
    var removeProject: (() -> Void)?
    @Environment(Store.self) private var store
    @Environment(\.sidebarSecondLine) private var secondLine

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        let row = store.rowState(of: .session(id))
        let session = row.session
        let isHistory = [.history, .snoozed, .archived].contains(place)
        let item = project.map { SidebarItem.project($0.id) } ?? .session(id)
        let projectTab = project.flatMap(store.tab(of:))?.id
        let tabID = row.tabID ?? projectTab
        let live = row.live
        let isLocked = tabID == nil && !store.isRestoringTabs && store.isLockedElsewhere(live)
        let suggestionLabel = row.suggestion.flatMap { suggestionText($0, in: store) }
        let pullRequests = session.map(store.pullRequests(of:)) ?? []
        let watch = store.pullRequestWatch(for: id, pullRequests: pullRequests)
        let task = row.task
        let context = tabID != nil || live != nil ? session?.context : nil
        let height = if card == .whole { SidebarRowLayout.cardHeight } else if card != nil || isHistory && secondLine.isEmpty { SidebarRowLayout.oneLineHeight } else { SidebarRowLayout.twoLineHeight }
        Group {
            VStack(alignment: .leading, spacing: 0) {
                if let session {
                    let presentation = taskPresentation(for: session, in: task, hasPullRequest: !pullRequests.isEmpty)
                    SessionRow(
                        session: session,
                        row: row,
                        watch: watch,
                        isOpen: tabID != nil,
                        isControlled: tabID.map { store.controlledTabs.contains($0) } ?? false,
                        isLocked: isLocked,
                        isUnread: row.isUnread,
                        isFlagged: store.flaggedIDs.contains(id),
                        context: context,
                        pullRequest: pullRequests.first?.pullRequest,
                        morePullRequests: max(store.currentPullRequests(of: session, in: task, pullRequests: pullRequests).count - 1, 0),
                        isMorePullRequestsAtLeast: store.pullRequestMemory.isFull(id),
                        suggestion: suggestionLabel,
                        issue: row.issue,
                        isArchived: place == .archived,
                        isHistory: isHistory,
                        handoff: store.handoffLinks[id],
                        taskPresentation: presentation,
                        waitingChildren: store.waitingChildCount(of: id, waitingDelegates: waitingDelegates),
                        takenOver: store.takenOverDelegates(of: id),
                        showsLockedNotice: store.lockedSessionID == id,
                        style: card == nil ? .list : card == .whole ? .card : .cardMember,
                        project: project.map { ProjectRowContent($0, in: store) }
                    )
                    .padding(.leading, presentation != nil && isTaskMember ? Self.memberIndent : 0)
                    .modifier(SessionHoverTrigger(session: session, pullRequests: pullRequests, context: context, isNoticeShown: store.lockedSessionID == id, store: store))
                    .opacity(isDimmed ? 0.5 : 1)
                } else if let project {
                    StartingProjectRow(project: ProjectRowContent(project, in: store), state: row.status, isOpen: tabID != nil)
                }
            }
            .modifier(RowChrome(item: item, hoverID: project?.name ?? session?.title ?? id, height: height, hiddenMembers: projectTab.map { [.tab($0)] } ?? [], card: card))
            .help(place == .snoozed ? snoozeHelp : "")
            .contextMenu {
                SessionItemMenu(id: id, item: item, place: place, session: session, tab: tabID.flatMap { store.rowState(of: .tab($0)).tab }, isWatching: watch != nil)
                if let removeProject, !store.multiSelection.contains(item) {
                    Divider()
                    Button("Remove Project…", role: .destructive, action: removeProject)
                }
            }
        }
    }

    private func taskPresentation(for session: SessionSummary, in task: StoredTask?, hasPullRequest: Bool) -> SessionRow.TaskPresentation? {
        guard store.usesTaskRows else { return nil }

        let taskRow = task.map { store.rowState(of: .task($0.id)) }
        let isGrouped = [.group, .history].contains(place)
        let isMember = isGrouped && isTaskMember
        let members: [SessionSummary] = if isMember {
            taskRow?.heading?.sessions ?? []
        } else if isGrouped {
            []
        } else {
            task?.sessionIDs.compactMap { store.rowState(of: .session($0)).session } ?? []
        }
        let detail = TaskRowDetail(
            session: session,
            peers: members.count > 1 ? members : [],
            repositoryRoots: store.repositoryRoots,
            hasPullRequest: hasPullRequest,
            taskTitle: place == .attention ? taskRow?.heading?.title ?? task.map(store.title(of:)) : nil,
            isInNeedsAttention: place == .attention
        )
        return SessionRow.TaskPresentation(
            detail: detail,
            showsPullRequest: !isMember || !hasPullRequest || taskRow?.sharedPullRequest == nil
        )
    }

    private var snoozeHelp: String {
        guard case let .until(date) = store.snooze(of: id) else { return "Back when it needs you" }

        return "Back \(date.formatted(date: .abbreviated, time: .shortened))"
    }
}

private func suggestionText(_ suggestion: TaskSuggestion, in store: Store) -> String? {
    guard let taskID = suggestion.taskID else { return "Make a task from \(suggestion.sessionIDs.count + 1) sessions?" }

    return store.rowState(of: .task(taskID)).heading.map { "Join “\($0.title)”?" }
}

private struct SessionItemMenu: View {
    let id: String
    let item: SidebarItem
    let place: SessionItem.Place
    let session: SessionSummary?
    let tab: Tab?
    let isWatching: Bool
    @Environment(Store.self) private var store

    var body: some View {
        if store.multiSelection.contains(item) {
            MultiSelectionMenu()
        } else if place == .archived {
            if isWatching { SidebarStopWatchingButton(sessionID: id) }
            if let tab { Button("New Terminal") { store.newTerminal(for: tab.id) } }
            Button("Mark as Not Done") { store.unarchive(id) }
            if store.task(containing: id) != nil { Button("Mark Task as Not Done") { store.markTaskNotDone(containing: id) } }
            flagButton
            Divider()
            CopySessionIDButton(sessionID: id)
        } else if let session {
            if isWatching { SidebarStopWatchingButton(sessionID: id) }
            menu(session, tab: tab)
        } else if let tab {
            Button("Open in Separate Window") { store.openInSeparateWindow(item) }
            tabButtons(tab)
        }
    }

    @ViewBuilder
    private func tabButtons(_ tab: Tab) -> some View {
        Button("New Terminal") { store.newTerminal(for: tab.id) }
        Button("Unload Session") { store.unload([tab.id]) }
    }

    @ViewBuilder
    private func menu(_ session: SessionSummary, tab: Tab?) -> some View {
        if place == .snoozed { Button("Unsnooze") { store.unsnooze(id) } }
        if store.parentLinks[id] != nil, store.handoffLinks[id] != nil { Button("Open in Side Tab") { store.reveal(.agent(id)) } }
        ForEach(store.takenOverDelegates(of: id)) { delegate in
            Button("Open “\(delegate.title)”") { store.openTakenOver(delegate.id) }
        }
        if let tab {
            let delegates = store.activeDelegates(of: tab.id)
            if !delegates.isEmpty {
                Menu("Take Over") {
                    ForEach(delegates, id: \.id) { delegate in
                        Button(delegate.title) { store.control.takeOver(delegate.id) }
                    }
                }
            }
        }
        Button("Open in Separate Window") { store.openInSeparateWindow(item) }
        if let tab { tabButtons(tab) }
        if place == .pinned {
            Button("Unpin") { store.unpin(id) }
        } else if place != .project {
            Button("Pin") { store.pin(id) }
        }
        if store.rowState(of: .session(id)).live?.question != nil { Button("Remove from Needs Attention") { store.dismissQuestion(id) } }
        if store.isUnread(session) {
            Button("Mark as Read") { store.markRead(id) }
        } else if store.selection != item {
            Button("Mark as Unread") { store.markUnread(id) }
        }
        flagButton
        if place != .project {
            Button("Mark as Done") { store.archive(id) }
            Menu("Snooze") {
                Button("1 Hour") { store.snooze(id, .until(.now.addingTimeInterval(3600))) }
                Button("Tomorrow") { store.snooze(id, .until(SessionSnooze.tomorrowMorning(after: .now))) }
                Button("Until It Needs You") { store.snooze(id, .needsYou) }
            }
            ForEach(store.moveTargets(for: id), id: \.self) { target in
                Button(AppAction.moveTo(target).title) { store.confirmingMove = PendingMove(sessionID: id, target: target) }
            }
        }
        if let found = store.pullRequests(of: session).first {
            Button("Unlink Pull Request #\(String(found.number))") {
                store.setUnlinked(true, PullRequestLink(repository: found.repository, number: found.number), of: [id], undoManager: store.windowUndoManager)
            }
        }
        if place != .project, store.task(containing: id) != nil || store.taskSuggestions[id] != nil {
            Divider()
            if store.task(containing: id) != nil { Button("Remove from Task") { store.removeFromTask(id) } }
            if let suggestion = store.taskSuggestions[id], let text = suggestionText(suggestion, in: store) {
                Button(String(text.dropLast())) { store.accept(suggestion) }
                Button("Not Related") { store.dismiss(suggestion) }
            }
        }
        Divider()
        CopySessionIDButton(sessionID: id)
    }

    @ViewBuilder private var flagButton: some View {
        if store.flaggedIDs.contains(id) {
            Button("Unflag") { store.unflag(id) }
        } else {
            Button("Flag") { store.flag(id) }
        }
    }
}

struct MultiSelectionMenu: View {
    @Environment(Store.self) private var store

    var body: some View {
        ForEach(Array(Self.actions(in: store).enumerated()), id: \.offset) { _, action in
            Button(action.title, action: action.perform)
        }
    }

    static func actions(in store: Store) -> [(title: String, perform: () -> Void)] {
        let tabs = store.multiSelectedTabs
        let claudeTabs = tabs.filter { $0.kind == .claude }
        let terminals = tabs.filter { $0.kind == .shell }
        let sessions = store.multiSelectedSessions
        // swiftlint:disable:next store_collection_in_row - menu actions span the selection
        let active = sessions.filter { session in store.activeSessions.contains { $0.id == session.id } }
        let pinned = store.pinnedSessions.filter { session in active.contains { $0.id == session.id } }
        // swiftlint:disable:next store_collection_in_row - pin selected sessions in group order
        let unpinned = store.groups.flatMap(\.sessions).filter { session in active.contains { $0.id == session.id } }
        let unread = active.filter(store.isUnread)
        let read = active.filter { !store.isUnread($0) && store.selection != .session($0.id) }
        let asking = active.filter { store.rowState(of: .session($0.id)).live?.question != nil }
        let flagged = sessions.filter { store.flaggedIDs.contains($0.id) }
        let unflagged = sessions.filter { !store.flaggedIDs.contains($0.id) }
        let actions: [(title: String.LocalizationValue, count: Int, perform: () -> Void)] = [
            ("Unload ^[\(claudeTabs.count) Session](inflect: true)", claudeTabs.count, { store.unload(claudeTabs.map(\.id)) }),
            ("Close ^[\(terminals.count) Terminal](inflect: true)", terminals.count, { for tab in terminals { store.close(tab.id) } }),
            ("Pin ^[\(unpinned.count) Session](inflect: true)", unpinned.count, { for session in unpinned { store.pin(session.id) } }),
            ("Unpin ^[\(pinned.count) Session](inflect: true)", pinned.count, { for session in pinned { store.unpin(session.id) } }),
            ("Remove ^[\(asking.count) Session](inflect: true) from Needs Attention", asking.count, { for session in asking { store.dismissQuestion(session.id) } }),
            ("Mark ^[\(unread.count) Session](inflect: true) as Read", unread.count, { for session in unread { store.markRead(session.id) } }),
            ("Mark ^[\(read.count) Session](inflect: true) as Unread", read.count, { for session in read { store.markUnread(session.id) } }),
            ("Flag ^[\(unflagged.count) Session](inflect: true)", unflagged.count, { for session in unflagged { store.flag(session.id) } }),
            ("Unflag ^[\(flagged.count) Session](inflect: true)", flagged.count, { for session in flagged { store.unflag(session.id) } }),
            ("Mark ^[\(active.count) Session](inflect: true) as Done", active.count, { for session in active { store.archive(session.id) } }),
            ("New Task from ^[\(active.count) Session](inflect: true)", active.count > 1 ? active.count : 0, { store.newTask(from: active.map(\.id)) }),
        ]
        return actions.filter { $0.count > 0 }.map { (String(AttributedString(localized: $0.title).characters), $0.perform) }
    }
}

private struct CopySessionIDButton: View {
    let sessionID: String

    var body: some View {
        Button("Copy Session ID") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(sessionID, forType: .string)
        }
    }
}

struct GroupingMenuItems: View {
    @Bindable var store: Store

    var body: some View {
        Picker("Group By", selection: $store.groupingMode) {
            ForEach(GroupingMode.allCases, id: \.self) { mode in
                Text(mode.title)
                    .tag(mode)
                    .keyboardShortcut(AppAction.groupBy(mode).shortcut)
            }
        }
        .pickerStyle(.inline)
        .labelsHidden()
    }
}

private struct GroupRenameField: View {
    let group: CustomGroup
    @Binding var renaming: CustomGroup?
    @Environment(Store.self) private var store
    @State private var name = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField("Group Name", text: $name)
            .textFieldStyle(.plain)
            .fontWeight(.semibold)
            .focused($isFocused)
            .onAppear {
                name = group.name
                isFocused = true
            }
            .onSubmit(commit)
            .onExitCommand { renaming = nil }
            .onChange(of: isFocused) { if !isFocused { commit() } }
    }

    private func commit() {
        guard var group = renaming, group.id == self.group.id else { return }

        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty {
            group.name = trimmed
            store.save(group)
        }
        renaming = nil
    }
}

private struct GroupDrag: Codable, Transferable, Identifiable {
    let id: String

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: UTType(exportedAs: "dev.gustaf.berth.group"))
    }
}

private struct PinDrag: Codable, Transferable, Identifiable {
    let id: String

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: UTType(exportedAs: "dev.gustaf.berth.pin"))
    }
}

private struct GroupDropTarget<Drag: Transferable & Identifiable<String>>: ViewModifier {
    let indicatorOffset: Double
    let drop: (String) -> Bool
    @State private var isTargeted = false

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if isTargeted {
                    HStack(spacing: 0) {
                        Circle()
                            .strokeBorder(Color.accentColor, lineWidth: 2)
                            .frame(width: 8, height: 8)
                        Rectangle()
                            .fill(Color.accentColor)
                            .frame(height: 2)
                    }
                    .padding(.top, indicatorOffset)
                    .allowsHitTesting(false)
                }
            }
            .dropDestination(for: Drag.self) { drags, _ in
                drags.first.map { drop($0.id) } ?? false
            } isTargeted: { targeted in
                isTargeted = targeted
            }
    }
}

private struct SidebarSelection {
    let items: [SidebarItem]
    let isFocused: FocusState<Bool>.Binding
}

private extension EnvironmentValues {
    @Entry var sidebarSelection: SidebarSelection?
}

private struct RowChrome: ViewModifier {
    private static let fillInset = 1.0
    private static let listInset = 8.0

    let item: SidebarItem
    let hoverID: String
    var height = SidebarRowLayout.twoLineHeight
    var close: (() -> Void)?
    var hiddenMembers: [SidebarItem] = []
    var card: CardSegment?
    var toggleTask: (() -> Void)?
    @Environment(\.sidebarSelection) private var selection
    @State private var hover = RowHover()
    @Environment(Store.self) private var store

    private func select() {
        if let toggleTask { return toggleTask() }
        guard let selection else { return }

        let modifiers = NSEvent.modifierFlags
        if modifiers.contains(.shift) {
            store.extendMultiSelection(to: item, in: selection.items)
            selection.isFocused.wrappedValue = true
            return
        }
        if modifiers.contains(.command) {
            store.toggleMultiSelection(item)
            selection.isFocused.wrappedValue = true
            return
        }

        store.activate(item)
        if store.selection != item { selection.isFocused.wrappedValue = true }
        if let event = NSApp.currentEvent, [.leftMouseDown, .leftMouseUp].contains(event.type), event.clickCount == 2 { store.openInSeparateWindow(item) }
    }

    func body(content: Content) -> some View {
        let isSelected = ([item] + hiddenMembers).contains { store.rowState(of: $0).isSelected }
        let isHighlighted = hover.isHovering || Snapshot.forcedHover.contains(hoverID)
        let showsClose = close != nil && (isHighlighted || isSelected)
        let fill = isSelected ? 0.18 : isHighlighted ? 0.06 : 0
        let endInset = card == .top || card == .bottom ? SidebarRowLayout.cardEndInset : 0
        content
            .frame(height: card == nil ? nil : height + endInset, alignment: card == .top ? .bottom : card == .bottom ? .top : .center)
            .environment(\.showsRowActions, isHighlighted)
            .padding(.horizontal, SidebarRowLayout.horizontalInset)
            .background {
                SwiftUI.Group {
                    if let card {
                        CardFill(segment: card, isSelected: isSelected, isHighlighted: isHighlighted)
                    } else {
                        RowFill(opacity: fill, color: isSelected ? .accentColor : .primary, cornerRadius: 6, verticalInset: Self.fillInset)
                    }
                }
                // swiftlint:disable:next negative_padding - a fill with no controls, reaching the list edge as the row background did
                .padding(.leading, -Self.listInset)
            }
            .contentShape(.rect)
            .onTapGesture(perform: select)
            // swiftlint:disable:next negative_padding - widens the row's hit area back to the list edges, the close button is an overlay added after
            .padding(.horizontal, -SidebarRowLayout.horizontalInset)
            .overlay(alignment: .trailing) {
                if let close {
                    Button(action: close) {
                        Label("Close Terminal", systemImage: "xmark")
                            .labelStyle(.iconOnly)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color.secondary)
                            .frame(width: 14, height: 24)
                            .frame(width: 24, alignment: .trailing)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.borderless)
                    .help("Close terminal")
                    .opacity(showsClose ? 1 : 0)
                    .allowsHitTesting(showsClose)
                    .accessibilityHidden(!showsClose)
                }
            }
            .onContinuousHover(coordinateSpace: .global) { hover.update($0) }
            .background {
                if hover.isHovering || card != nil && LayoutAudit.tracksCards {
                    Color.clear
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                            hover.moved(to: frame)
                            if card != nil, LayoutAudit.tracksCards { LayoutAudit.cardFrames[item] = frame }
                        }
                        .onDisappear { LayoutAudit.cardFrames[item] = nil }
                }
            }
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction(.default, select)
            .listRowInsets(EdgeInsets(top: 0, leading: Self.listInset, bottom: 0, trailing: 0))
            .listRowSeparator(.hidden)
    }
}

@MainActor
@Observable
private final class RowHover {
    private weak static var holder: RowHover?
    private static var pointer = CGPoint.zero

    private(set) var isHovering = false

    func update(_ phase: HoverPhase) {
        guard case let .active(location) = phase else {
            if Self.holder === self { release() }
            return
        }

        Self.pointer = location
        guard Self.holder !== self else { return }

        Self.holder?.isHovering = false
        Self.holder = self
        isHovering = true
    }

    func moved(to frame: CGRect) {
        guard Self.holder === self, !frame.contains(Self.pointer) else { return }

        release()
    }

    private func release() {
        isHovering = false
        Self.holder = nil
    }
}

private struct SidebarStopWatchingButton: View {
    let sessionID: String
    @Environment(Store.self) private var store

    var body: some View {
        let row = store.rowState(of: .session(sessionID))
        Button("Stop Watching", systemImage: "eye.slash") {
            Task {
                if case let .refused(message) = await store.stopWatching(sessionID) { store.stopWatchingFailure = message }
            }
        }
        .disabled(row.tabID == nil || row.live?.status == "waiting")
    }
}

private struct TaskItem: View {
    let id: String
    let memberIDs: [String]
    @Binding var isExpanded: Bool
    var isOneLine = false
    var card: CardSegment?
    let rename: (SessionTask) -> Void
    let markDone: (SessionTask) -> Void
    let delete: (SessionTask) -> Void
    @Environment(Store.self) private var store

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        let task = store.rowState(of: .task(id)).heading
        // A layout container makes the row one static view, so List builds only the visible rows.
        HStack(spacing: 0) {
            if let task {
                TaskRow(task: task, memberIDs: memberIDs, isExpanded: isExpanded, isOneLine: isOneLine || card == .top, isCard: card != nil)
            }
        }
        .modifier(TaskHoverTrigger(taskID: id, store: store))
        .modifier(RowChrome(item: .task(id), hoverID: task?.title ?? id, height: card == .whole ? SidebarRowLayout.cardHeight : isOneLine || card == .top ? SidebarRowLayout.oneLineHeight : SidebarRowLayout.twoLineHeight, hiddenMembers: isExpanded ? [] : memberIDs.map(SidebarItem.session), card: card) {
            isExpanded.toggle()
        })
        .contextMenu {
            if let task {
                Button("Rename Task…") { rename(task) }
                Button("Mark Task as Done") { markDone(task) }
                if let done = task.sessions.first, store.task(containing: done.id)?.sessionIDs.contains(where: { id in store.archivedSessions.contains { $0.id == id } }) == true {
                    Button("Mark Task as Not Done") { store.markTaskNotDone(containing: done.id) }
                }
                Divider()
                Button("Delete Task…", role: .destructive) { delete(task) }
            }
        }
    }
}

struct IssueStatePill: View {
    let issue: IssueRef
    @Environment(Store.self) private var store
    @Environment(\.ghosttyTheme) private var theme
    @State private var isHovering = false

    var body: some View {
        let state = store.state(of: issue)
        let color = state.color(in: theme)
        HStack(spacing: 6) {
            Button {
                store.reveal(.issue(issue))
            } label: {
                Label { Text(state.title) } icon: { OcticonImage(Octicon(state)) }
                    .labelStyle(CompactLabel())
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(color)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(color.opacity(isHovering ? 0.28 : 0.16), in: PillKind.issue.shape)
            }
            .buttonStyle(.plain)
            .onHover { isHovering = $0 }
            .pointerStyle(.link)
            Text(verbatim: "#\(issue.number)")
                .font(.caption.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(Color.secondary)
            Spacer(minLength: 0)
        }
        .contextMenu { RevealMenu(.issue(issue)) }
        .help("Show issue \(issue.repository)#\(String(issue.number))")
    }
}

extension IssueState? {
    func color(in theme: GhosttyTheme) -> Color {
        if self == .open { return theme.working }
        if self == .completed { return theme.merged }
        return Color.secondary
    }

    var title: String {
        if self == .open { return "Open" }
        if self == .completed { return "Completed" }
        if self == .notPlanned { return "Not planned" }
        return "Issue"
    }
}

struct PullRequestTag: View {
    let pullRequest: PullRequest
    var more = 0
    var isMoreAtLeast = false
    @Environment(\.ghosttyTheme) private var theme
    @Environment(Store.self) private var store
    @State private var isHovering = false

    var body: some View {
        let checks = [.open, .draft].contains(pullRequest.state) ? pullRequest.checks : nil
        Button { store.reveal(pullRequest) } label: { tag(checks: checks) }
            .buttonStyle(.plain)
            .onHover { isHovering = $0 }
            .pointerStyle(.link)
            .help("Show pull request #\(String(pullRequest.number))\(checks.map { ", checks \($0.rawValue)" } ?? "")\(more > 0 ? (isMoreAtLeast ? ", \(more) or more other pull requests on this session" : ", \(more) more on this session") : "")")
            .contextMenu { pullRequest.link.map { RevealMenu(.pullRequest($0)) } }
    }

    private func tag(checks: PullRequestChecks.State?) -> some View {
        let color = pullRequest.state.color(in: theme)
        return HStack(spacing: 4) {
            Label {
                Text(verbatim: "#\(pullRequest.number)")
            } icon: {
                OcticonImage(Octicon(pullRequest.state))
            }
            .labelStyle(CompactLabel())
            if let checks {
                Rectangle()
                    .fill(color.opacity(0.35))
                    .frame(width: 1, height: 8)
                Group {
                    if checks == .running {
                        Circle().frame(width: 6, height: 6)
                    } else {
                        Image(systemName: checks == .passed ? "checkmark" : "xmark")
                            .imageScale(.small)
                            .fontWeight(.bold)
                            .frame(width: 7)
                    }
                }
                .foregroundStyle(checks == .passed ? theme.working : checks == .failed ? theme.closed : theme.needsYou)
                .accessibilityLabel("Checks \(checks.rawValue)")
            }
            if more > 0 {
                Text(verbatim: isMoreAtLeast ? "\(more)+" : "+\(more)")
                    .foregroundStyle(Color.secondary)
            }
        }
        .font(.caption.monospaced())
        .foregroundStyle(color)
        .padding(.horizontal, 4)
        .frame(height: 16)
        .background(color.opacity(isHovering ? 0.28 : 0.16), in: PillKind.pullRequest.shape)
    }
}
