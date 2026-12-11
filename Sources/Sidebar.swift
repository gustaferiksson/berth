import BerthCore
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

        let current = Set(sidebarGroups.filter { $0.group.kind != .tasks }.map(\.group.id) + [Sidebar.terminalsID, Sidebar.attentionID] + (sidebarActive.map { [$0.group.id] } ?? []))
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

struct FilterCapsule<Options: View>: View {
    let text: Binding<String>
    let isFocused: FocusState<Bool>.Binding
    let onKeyPress: (KeyPress) -> KeyPress.Result
    @ViewBuilder let options: Options

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Filter", text: text)
                .textFieldStyle(.plain)
                .focused(isFocused)
                .onKeyPress(keys: [.escape, .downArrow], action: onKeyPress)
            if !text.wrappedValue.isEmpty {
                Button("Clear Filter", systemImage: "xmark.circle.fill") { text.wrappedValue = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
            options
        }
        .font(.body)
        .padding(.horizontal, 10)
        .frame(height: 28)
        .glassEffect(.regular, in: .capsule)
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

        var item: SidebarItem? {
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

        return active.layout.tabIDs.map(SidebarItem.tab) + rows(of: active.entries, kind: active.layout.source.kind).compactMap(\.item)
    }

    private var items: [SidebarItem] {
        guard segment == .sessions else { return (isCollapsed(Sidebar.terminalsID) ? [] : layout.terminalIDs).map(SidebarItem.tab) }

        return (isCollapsed(Sidebar.attentionID) ? [] : layout.attentionIDs).map(SidebarItem.session)
            + activeItems
            + (isCollapsed(Sidebar.pinnedID) ? [] : layout.pinnedIDs).map(SidebarItem.session)
            + groups.filter { $0.isHeaderless || !isCollapsed($0.id) }.flatMap { $0.layout.tabIDs.map(SidebarItem.tab) + rows(of: $0.entries, kind: $0.layout.source.kind).compactMap(\.item) }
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
            if segment == .sessions, !layout.attentionIDs.isEmpty {
                SidebarSection(title: "Needs Attention", help: "Waiting for you", count: layout.attentionIDs.count, tint: theme.needsYou, isExpanded: expansion(of: Sidebar.attentionID)) {
                    ForEach(layout.attentionIDs, id: \.self) { id in
                        SessionItem(id: id, place: .attention, select: select)
                            .id(SidebarItem.session(id))
                    }
                }
            }
            if segment == .sessions, let active {
                section(active, at: 0, in: [])
            }
            if segment == .sessions, !layout.pinnedIDs.isEmpty {
                SidebarSection(title: "Pinned", help: "Pinned sessions", count: layout.pinnedIDs.count, isExpanded: expansion(of: Sidebar.pinnedID)) {
                    ForEach(Array(layout.pinnedIDs.enumerated()), id: \.element) { index, id in
                        SessionItem(id: id, place: .pinned, select: select)
                            .id(SidebarItem.session(id))
                            .draggable(PinDrag(id: id))
                            .modifier(GroupDropTarget<PinDrag>(indicatorOffset: 0) { movePin($0, onto: index) })
                    }
                }
            }
            ForEach(Array((segment == .sessions ? groups : []).enumerated()), id: \.element.id) { index, group in
                section(group, at: index, in: groups)
            }
            if segment == .sessions, groups.contains(where: { $0.layout.source.custom != nil }) {
                Color.clear
                    .frame(height: 12)
                    .modifier(GroupDropTarget<GroupDrag>(indicatorOffset: 2) { moveGroup($0, to: groups.count, in: groups) })
                    .listRowInsets(EdgeInsets())
                    .accessibilityHidden(true)
            }
            if segment == .sessions, !layout.snoozedIDs.isEmpty {
                SidebarSection(title: "Snoozed", help: "Snoozed sessions", count: layout.snoozedIDs.count, isExpanded: $isSnoozedExpanded) {
                    ForEach(layout.snoozedIDs, id: \.self) { id in
                        SessionItem(id: id, place: .snoozed, select: select)
                            .id(SidebarItem.session(id))
                    }
                }
            }
            if segment == .sessions, !layout.archivedIDs.isEmpty {
                SidebarSection(title: "Done", help: "Done sessions", count: layout.archivedIDs.count, isExpanded: $isArchiveExpanded) {
                    ForEach(layout.archivedIDs, id: \.self) { id in
                        SessionItem(id: id, place: .archived, select: select)
                            .id(SidebarItem.session(id))
                    }
                }
            }
        }
        .environment(\.sidebarRowSize, .small)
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
            let working = task.sessions.count { store.liveBySession[$0.id]?.activity == .working }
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
            } else if layout.isEmpty {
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
        let done = selected.filter { id in store.activeSessions.contains { $0.id == id } }
        guard !done.isEmpty else { return .ignored }

        for id in done { store.archive(id) }
        return .handled
    }

    private func markDone(_ task: SessionTask) {
        guard task.sessions.contains(where: { store.liveBySession[$0.id]?.activity == .working }) else { return store.markTaskDone(task.id) }

        finishingTask = task
    }

    private func move(by offset: Int, in items: [SidebarItem]) -> KeyPress.Result {
        guard !items.isEmpty else { return .ignored }

        if !store.multiSelection.isEmpty { store.multiSelection = [] }

        let current = (store.sidebarCursor ?? store.selection).flatMap(items.firstIndex(of:))
        let next = items[min(max((current ?? (offset > 0 ? -1 : items.count)) + offset, 0), items.count - 1)]
        let tab: Tab? = switch next {
        case let .tab(id): store.tabs.first { $0.id == id }
        case let .session(id): store.tab(forSession: id)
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
        if case let .session(id) = item, layout.pinnedIDs.contains(id) {
            expansion(of: Sidebar.pinnedID).wrappedValue = expanded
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
                case .tab: false
                }
            }
        }), !group.isHeaderless else { return .ignored }

        expansion(of: group.id).wrappedValue = expanded
        return .handled
    }

    private func select(_ item: SidebarItem) {
        let modifiers = NSEvent.modifierFlags
        if modifiers.contains(.shift) {
            store.extendMultiSelection(to: item, in: items)
            isFocused = true
            return
        }
        if modifiers.contains(.command) {
            store.toggleMultiSelection(item)
            isFocused = true
            return
        }

        store.activate(item)
        if store.selection != item { isFocused = true }
    }

    private func moveGroup(_ id: String, to destination: Int, in groups: [Group]) -> Bool {
        guard let source = groups.firstIndex(where: { $0.id == id && $0.layout.source.custom != nil }) else { return false }

        withAnimation(.snappy(duration: 0.25)) { store.moveGroup(from: source, to: destination) }
        return true
    }

    private func movePin(_ id: String, onto index: Int) -> Bool {
        withAnimation(.snappy(duration: 0.25)) { store.movePin(id, onto: index) }
        return true
    }

    private var terminalsSection: some View {
        SidebarSection(isExpanded: expansion(of: Sidebar.terminalsID)) {
            ForEach(layout.terminalIDs, id: \.self) { id in
                TabItem(id: id, select: select)
                    .id(SidebarItem.tab(id))
            }
        } header: { expansion in
            SidebarSectionHeader(title: "Terminals", help: "Terminals", count: layout.terminalIDs.count, isExpanded: expansion) {
                Button("New Terminal", systemImage: "plus") { store.newTerminal() }
                    .help("New terminal (⌘T)")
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
        ForEach(group.layout.tabIDs, id: \.self) { id in
            TabItem(id: id, select: select)
                .id(SidebarItem.tab(id))
        }
        let sectionRows = rows(of: group.entries, kind: group.layout.source.kind)
        ForEach(Array(sectionRows.enumerated()), id: \.element) { _, row in
            switch row {
            case let .session(id):
                SessionItem(id: id, place: .group, select: select)
                    .id(SidebarItem.session(id))

            case let .task(id):
                let memberIDs = group.entries.first { $0.id == id }?.memberIDs ?? []
                TaskItem(id: id, memberIDs: memberIDs, isExpanded: taskExpansion(of: id), rename: { renamingTask = $0; taskName = $0.title }, markDone: markDone, delete: { deletingTask = $0 })
                    .id(SidebarItem.task(id))

            case let .member(id):
                SessionItem(id: id, place: .group, isDimmed: finishedMembers == .dim && layout.filter.isEmpty && !group.layout.entries.contains { $0.activeIDs.contains(id) }, isTaskMember: true, select: select)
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
            help: source.folder.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? custom.map { $0.rules.map { ($0.path as NSString).abbreviatingWithTildeInPath }.joined(separator: ", ") } ?? source.title,
            count: group.count,
            isExpanded: expansion,
            accessory: singleFolder != nil || custom != nil ? newSessionAccessory(folder: singleFolder, custom: custom) : nil,
            replacementTitle: rename
        )
        .contextMenu {
            if let custom {
                customGroupMenu(custom, at: index, of: groups.count, singleFolder: singleFolder)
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
        .modifier(GroupDropTarget<GroupDrag>(indicatorOffset: 0) { moveGroup($0, to: index, in: groups) })
    }

    @ViewBuilder
    private func newSessionAccessory(folder: String?, custom: CustomGroup?) -> some View {
        if let folder {
            Button("New Session", systemImage: "plus") { store.openSession(cwd: folder) }
                .help("New session in \(URL(filePath: folder).lastPathComponent)")
                .labelStyle(.iconOnly)
                .buttonStyle(HeaderButtonStyle())
                .contextMenu { NewSessionWithMenu(store: store) { store.openSession($0, cwd: folder, options: $1) } }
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
        let folders = NSOrderedSet(array: candidates).array.compactMap { $0 as? String }.filter { FileManager.default.fileExists(atPath: $0) }
        Section("Start in") {
            ForEach(folders, id: \.self) { folder in
                Button(URL(filePath: folder).lastPathComponent) { store.openSession(cwd: folder) }
            }
        }
        Section {
            ForEach(custom.rules.filter(\.includesSubfolders), id: \.path) { rule in
                Button("Other Folder in \(URL(filePath: rule.path).lastPathComponent)…") { browseRoot = rule.path }
            }
        }
    }

    @ViewBuilder
    private func customGroupMenu(_ custom: CustomGroup, at index: Int, of count: Int, singleFolder: String?) -> some View {
        if let singleFolder {
            Button("New Session") { store.openSession(cwd: singleFolder) }
            NewSessionWithMenu(store: store) { store.openSession($0, cwd: singleFolder, options: $1) }
        } else {
            Menu("New Session in") { startItems(custom) }
        }
        Divider()
        Button("Edit Group…") { store.editingGroup = custom }
        Button("Rename") { renaming = custom }
        if index > 0 { Button("Move Up") { store.moveGroup(from: index, to: index - 1) } }
        if index < count - 1 { Button("Move Down") { store.moveGroup(from: index, to: index + 2) } }
        Divider()
        Button("Delete Group…", role: .destructive) { store.deletingGroup = custom }
    }

    @ViewBuilder
    private func folderGroupMenu(_ folders: [String], root: String, title: String) -> some View {
        Button("New Session") { store.openSession(cwd: root) }
        NewSessionWithMenu(store: store) { store.openSession($0, cwd: root, options: $1) }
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
            NSPasteboard.general.setString(root, forType: .string)
        }
        Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: root)]) }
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
    let select: (SidebarItem) -> Void
    @Environment(Store.self) private var store

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        let tab = store.tabs.first { $0.id == id }
        let watch = tab?.sessionID.flatMap { store.pullRequestWatch(for: $0) }
        Group {
            HStack(spacing: 0) {
                if let tab, tab.kind == .shell {
                    TabRow(tab: tab, live: nil, terminal: tab.terminal)
                        .help((tab.folder as NSString).abbreviatingWithTildeInPath)
                } else if let tab {
                    TabRow(tab: tab, live: tab.sessionID.flatMap { store.liveBySession[$0] }, watch: watch, terminal: tab.terminal)
                }
            }
            .modifier(RowChrome(item: .tab(id), hoverID: id.uuidString, close: tab?.kind == .shell ? { store.close(id) } : nil, select: { select(.tab(id)) }))
            .help(tab?.kind == .shell ? (tab?.folder as NSString?)?.abbreviatingWithTildeInPath ?? "" : "")
            .contextMenu {
                if store.multiSelection.contains(.tab(id)) {
                    MultiSelectionMenu()
                } else if tab?.kind == .shell {
                    Button("Close Terminal") { store.close(id) }
                } else {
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

private struct SessionItem: View {
    enum Place: Equatable {
        case attention
        case pinned
        case group
        case snoozed
        case archived
    }

    let id: String
    let place: Place
    var isDimmed = false
    var isTaskMember = false
    let select: (SidebarItem) -> Void
    @Environment(Store.self) private var store

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        let session = store.sessionsByID[id]
        let tab = store.tab(forSession: id)
        let live = store.liveBySession[id]
        let isLocked = tab == nil && !store.isRestoringTabs && store.isLockedElsewhere(live)
        let suggestionLabel = store.taskSuggestions[id].flatMap { suggestionText($0, in: store) }
        let pullRequests = session.map(store.pullRequests(of:)) ?? []
        let watch = store.pullRequestWatch(for: id, pullRequests: pullRequests)
        let task = store.task(containing: id)
        Group {
            VStack(alignment: .leading, spacing: 0) {
                if let session {
                    let presentation = taskPresentation(for: session, in: task, hasPullRequest: !pullRequests.isEmpty)
                    SessionRow(
                        session: session,
                        live: live,
                        watch: watch,
                        isOpen: tab != nil,
                        isControlled: tab.map { store.controlledTabs.contains($0.id) } ?? false,
                        isLocked: isLocked,
                        isUnread: store.rowState(of: .session(id)).isUnread,
                        isFlagged: store.flaggedIDs.contains(id),
                        context: tab != nil || live != nil ? session.context : nil,
                        pullRequest: pullRequests.first?.pullRequest,
                        morePullRequests: max(store.currentPullRequests(of: session, in: task, pullRequests: pullRequests).count - 1, 0),
                        isMorePullRequestsAtLeast: store.pullRequestMemory.isFull(id),
                        suggestion: suggestionLabel,
                        issue: store.singleSessionTasksBySessionID[id]?.issue,
                        isArchived: place == .archived,
                        isSnoozed: place == .snoozed,
                        handoff: store.handoffLinks[id],
                        taskPresentation: presentation,
                        waitingChildren: store.waitingChildCount(of: id),
                        showsLockedNotice: Binding(get: { store.lockedSessionID == id }, set: { if !$0 { store.lockedSessionID = nil } })
                    )
                    .padding(.leading, presentation != nil && isTaskMember ? (isDelegatedChild(of: task) ? 24 : 12) : 0)
                    .modifier(SessionHoverTrigger(session: session, pullRequests: pullRequests, context: tab != nil || live != nil ? session.context : nil, isNoticeShown: store.lockedSessionID == id, store: store))
                    .opacity(isDimmed ? 0.5 : 1)
                }
            }
            .modifier(RowChrome(item: .session(id), hoverID: session?.title ?? id) {
                select(.session(id))
            })
            .help(place == .snoozed ? snoozeHelp : "")
            .contextMenu {
                SessionItemMenu(id: id, place: place, session: session, tab: tab, isWatching: watch != nil)
            }
        }
    }

    private func isDelegatedChild(of task: StoredTask?) -> Bool {
        guard let parent = store.parentLinks[id], let task else { return false }

        return task.sessionIDs.contains(parent)
    }

    private func taskPresentation(for session: SessionSummary, in task: StoredTask?, hasPullRequest: Bool) -> SessionRow.TaskPresentation? {
        guard store.usesTaskRows else { return nil }

        let heading = task.flatMap { store.sessionTasksByID[$0.id] }
        let isMember = place == .group && isTaskMember
        let members: [SessionSummary] = if isMember {
            heading?.sessions ?? []
        } else if place == .group {
            []
        } else {
            task?.sessionIDs.compactMap { store.sessionsByID[$0] } ?? []
        }
        let detail = TaskRowDetail(
            session: session,
            peers: members.count > 1 ? members : [],
            repositoryRoots: store.repositoryRoots,
            hasPullRequest: hasPullRequest,
            taskTitle: place == .attention ? heading?.title ?? task.map(store.title(of:)) : nil,
            isInNeedsAttention: place == .attention
        )
        return SessionRow.TaskPresentation(
            detail: detail,
            isAgentStarted: store.parentLinks[id] != nil,
            showsPullRequest: !isMember || !hasPullRequest || task.flatMap { store.sharedSidebarPullRequests[$0.id] } == nil
        )
    }

    private var snoozeHelp: String {
        guard case let .until(date) = store.snooze(of: id) else { return "Back when it needs you" }

        return "Back \(date.formatted(date: .abbreviated, time: .shortened))"
    }
}

private func suggestionText(_ suggestion: TaskSuggestion, in store: Store) -> String? {
    guard let taskID = suggestion.taskID else { return "Make a task from \(suggestion.sessionIDs.count + 1) sessions?" }

    return store.sessionTasksByID[taskID].map { "Join “\($0.title)”?" }
}

private struct SessionItemMenu: View {
    let id: String
    let place: SessionItem.Place
    let session: SessionSummary?
    let tab: Tab?
    let isWatching: Bool
    @Environment(Store.self) private var store

    var body: some View {
        if store.multiSelection.contains(.session(id)) {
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
        }
    }

    @ViewBuilder
    private func menu(_ session: SessionSummary, tab: Tab?) -> some View {
        if place == .snoozed { Button("Unsnooze") { store.unsnooze(id) } }
        if store.parentLinks[id] != nil { Button("Open in Side Tab") { store.reveal(.agent(id)) } }
        if let tab {
            Button("New Terminal") { store.newTerminal(for: tab.id) }
            Button("Unload Session") { store.unload([tab.id]) }
        }
        if place == .pinned {
            Button("Unpin") { store.unpin(id) }
        } else {
            Button("Pin") { store.pin(id) }
        }
        if store.isUnread(session) {
            Button("Mark as Read") { store.markRead(id) }
        } else if store.selection != .session(id) {
            Button("Mark as Unread") { store.markUnread(id) }
        }
        flagButton
        Button("Mark as Done") { store.archive(id) }
        Menu("Snooze") {
            Button("1 Hour") { store.snooze(id, .until(.now.addingTimeInterval(3600))) }
            Button("Tomorrow") { store.snooze(id, .until(SessionSnooze.tomorrowMorning(after: .now))) }
            Button("Until It Needs You") { store.snooze(id, .needsYou) }
        }
        if store.task(containing: id) != nil || store.taskSuggestions[id] != nil {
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
        let active = sessions.filter { session in store.activeSessions.contains { $0.id == session.id } }
        let pinned = store.pinnedSessions.filter { session in active.contains { $0.id == session.id } }
        let unpinned = store.groups.flatMap(\.sessions).filter { session in active.contains { $0.id == session.id } }
        let unread = active.filter(store.isUnread)
        let read = active.filter { !store.isUnread($0) && store.selection != .session($0.id) }
        let flagged = sessions.filter { store.flaggedIDs.contains($0.id) }
        let unflagged = sessions.filter { !store.flaggedIDs.contains($0.id) }
        let actions: [(title: String.LocalizationValue, count: Int, perform: () -> Void)] = [
            ("Unload ^[\(claudeTabs.count) Session](inflect: true)", claudeTabs.count, { store.unload(claudeTabs.map(\.id)) }),
            ("Close ^[\(terminals.count) Terminal](inflect: true)", terminals.count, { for tab in terminals { store.close(tab.id) } }),
            ("Pin ^[\(unpinned.count) Session](inflect: true)", unpinned.count, { for session in unpinned { store.pin(session.id) } }),
            ("Unpin ^[\(pinned.count) Session](inflect: true)", pinned.count, { for session in pinned { store.unpin(session.id) } }),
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

private struct HeaderButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HeaderButton(configuration: configuration)
    }

    private struct HeaderButton: View {
        let configuration: ButtonStyleConfiguration
        @State private var isHovering = false

        var body: some View {
            configuration.label
                .font(.body.weight(.medium))
                .foregroundStyle(Color.secondary)
                .frame(width: 20, height: 20)
                .background(Color.primary.opacity(configuration.isPressed ? 0.12 : isHovering ? 0.06 : 0), in: .rect(cornerRadius: 6))
                .contentShape(.rect)
                .onHover { isHovering = $0 }
        }
    }
}

private struct RowChrome: ViewModifier {
    private static let fillInset = 1.0

    let item: SidebarItem
    let hoverID: String
    var close: (() -> Void)?
    var hiddenMembers: [SidebarItem] = []
    let select: () -> Void
    @State private var hover = RowHover()
    @Environment(Store.self) private var store

    func body(content: Content) -> some View {
        let isSelected = ([item] + hiddenMembers).contains { store.rowState(of: $0).isSelected }
        let isHighlighted = hover.isHovering || Snapshot.forcedHover.contains(hoverID)
        #if DEBUG
        // swiftlint:disable:next redundant_discardable_let - counts RowChrome evaluations for -snapshotTaskExpandHover
        let _ = SnapshotRowHighlightProbe.evaluated(hoverID)
        #endif
        let showsClose = close != nil && (isHighlighted || isSelected)
        let fill = isSelected ? 0.18 : isHighlighted ? 0.06 : 0
        content
            .environment(\.showsRowActions, isHighlighted)
            .padding(.horizontal, SidebarRowLayout.horizontalInset)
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
                            #if DEBUG
                            .modifier(SnapshotTerminalCloseGeometry(hoverID: hoverID))
                            #endif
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
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { hover.moved(to: $0) }
            #if DEBUG
            .modifier(SnapshotRowHoverProbe(hoverID: hoverID, isHighlighted: isHighlighted, showsClose: showsClose))
            .modifier(SnapshotRowHeightProbe(item: item, hoverID: hoverID))
            .modifier(SnapshotRowHighlightProbe(hoverID: hoverID, isHighlighted: isHighlighted))
            .modifier(SnapshotRowSelectionProbe(item: item, isSelected: isSelected))
            #endif
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction(.default, select)
            .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 0))
            .listRowBackground(RowFill(opacity: fill, color: isSelected ? .accentColor : .primary, cornerRadius: 6, verticalInset: Self.fillInset))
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

struct RowFill: View {
    let opacity: Double
    var color = Color.primary
    var cornerRadius = 10.0
    var verticalInset = 2.0

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(color.opacity(opacity))
            .padding(.leading, 8)
            .padding(.trailing, 8)
            .padding(.vertical, verticalInset)
    }
}

enum RowState: Equatable {
    case working
    case compacting
    case waitingOnTasks
    case runningShell
    case needsYou(String?)

    init?(live: LiveSession?, isWaitingOnTasks: Bool = false) {
        guard let live else { return nil }

        switch live.activity {
        case .working: self = live.isCompacting ? .compacting : isWaitingOnTasks ? .waitingOnTasks : .working
        case let .needsInput(reason): self = .needsYou(reason)
        case .shell: self = .runningShell
        case .idle: return nil
        }
    }
}

private struct SidebarStopWatchingButton: View {
    let sessionID: String
    @Environment(Store.self) private var store

    var body: some View {
        Button("Stop Watching", systemImage: "eye.slash") {
            Task {
                if case let .refused(message) = await store.stopWatching(sessionID) { store.stopWatchingFailure = message }
            }
        }
        .disabled(store.tab(forSession: sessionID) == nil || store.liveBySession[sessionID]?.status == "waiting")
    }
}

private struct TaskItem: View {
    let id: String
    let memberIDs: [String]
    @Binding var isExpanded: Bool
    let rename: (SessionTask) -> Void
    let markDone: (SessionTask) -> Void
    let delete: (SessionTask) -> Void
    @Environment(Store.self) private var store

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        let task = store.sessionTasksByID[id]
        // A layout container makes the row one static view, so List builds only the visible rows.
        HStack(spacing: 0) {
            if let task {
                TaskRow(task: task, memberIDs: memberIDs, isExpanded: isExpanded)
            }
        }
        .modifier(TaskHoverTrigger(taskID: id, store: store))
        .modifier(RowChrome(item: .task(id), hoverID: task?.title ?? id, hiddenMembers: isExpanded ? [] : memberIDs.map(SidebarItem.session)) {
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

struct StatusSlot: View {
    static let width = 14.0

    let state: RowState?
    let isUnread: Bool
    var isOpen = false
    var isTerminal = false
    var isControlled = false
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        ZStack {
            if isTerminal {
                Image(systemName: "apple.terminal")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.secondary)
                    .accessibilityHidden(true)
            } else if case let .needsYou(reason) = state {
                Circle()
                    .fill(theme.needsYou)
                    .frame(width: 6, height: 6)
                    .help("Needs you\(reason.map { " · \($0)" } ?? "")")
                    .accessibilityLabel("Needs you")
            } else if state == .working {
                if isControlled {
                    Image(systemName: "link")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Controlled by another session")
                        .help("Controlled by another session")
                } else {
                    WorkingDots(label: "Working")
                        .scaleEffect(0.875)
                }
            } else if state == .compacting {
                WorkingDots(label: "Compacting", tint: .blue)
                    .scaleEffect(0.875)
            } else if state == .waitingOnTasks {
                WaitingDot()
            } else if state == .runningShell, !isUnread {
                Circle()
                    .fill(theme.shellAttached)
                    .frame(width: 6, height: 6)
                    .help("Background shell running")
                    .accessibilityLabel("Background shell running")
            } else if isUnread {
                Circle()
                    .fill(theme.unread)
                    .frame(width: 6, height: 6)
                    .help("Unread")
                    .accessibilityLabel("Unread")
            } else if isOpen {
                Circle()
                    .strokeBorder(Color.secondary.opacity(0.5), lineWidth: 1)
                    .frame(width: 5, height: 5)
                    .help("Open in a tab")
                    .accessibilityLabel("Open in a tab")
            }
        }
        .frame(width: Self.width, height: 16)
    }
}

struct ContextRing: View {
    let context: SessionContext
    let window: Int
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        let fill = Double(context.tokens) / Double(window)
        ZStack {
            Circle()
                .strokeBorder(Color.primary.opacity(0.2), lineWidth: 2)
            Circle()
                .inset(by: 1)
                .trim(from: 0, to: fill)
                .stroke(fill >= 0.9 ? theme.closed : fill >= 0.7 ? theme.needsYou : Color.secondary, lineWidth: 2)
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 13, height: 13)
        .help("\(tokenCount(context.tokens)) of \(tokenCount(window)) context")
        .accessibilityLabel("Context \(fill.formatted(.wholePercent)) full")
    }
}

func tokenCount(_ tokens: Int) -> String {
    if tokens < 1000 { return "\(tokens)" }
    if tokens < 1_000_000 { return "\((tokens + 500) / 1000)k" }
    return "\((Double(tokens) / 1_000_000).formatted(.number.precision(.fractionLength(0...1))))M"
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

extension PullRequestState {
    func color(in theme: GhosttyTheme) -> Color {
        if self == .open { return theme.working }
        if self == .merged { return theme.merged }
        if self == .closed { return theme.closed }
        return Color.secondary
    }
}

struct CompactLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.imageScale(.small)
            configuration.title
        }
    }
}

func age(since date: Date) -> String {
    let seconds = max(0, Int(Date.now.timeIntervalSince(date)))
    if seconds < 60 { return "now" }
    if seconds < 3600 { return "\(seconds / 60)m" }
    if seconds < 86_400 { return "\(seconds / 3600)h" }
    if seconds < 7 * 86_400 { return "\(seconds / 86_400)d" }
    return "\(seconds / (7 * 86_400))w"
}
