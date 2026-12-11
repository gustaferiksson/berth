import BerthCore
import BerthUI
import SwiftUI

struct ItemsCentre: View {
    @Environment(Store.self) private var store

    var body: some View {
        HStack(spacing: 8) {
            ItemListColumn()
                .frame(width: 400)
            ItemDetailColumn()
        }
        .onChange(of: [store.activeSessions.count, store.archivedSessions.count, store.pullRequests.count, store.linkedPullRequests.count], initial: true) {
            store.itemLists.link(store.itemSessionIDs())
        }
    }
}

private struct ItemCard<Content: View>: View {
    @Environment(\.ghosttyTheme) private var theme
    @ViewBuilder let content: Content

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(theme.background ?? Color(nsColor: .textBackgroundColor))
            .clipShape(.rect(cornerRadius: CardBorder.radius, style: .continuous))
            .overlay { CardBorder() }
    }
}

private struct ItemDetailColumn: View {
    @Environment(Store.self) private var store

    var body: some View {
        ItemCard {
            if let reference = store.itemLists.opened {
                ItemPageView(reference: reference)
                    .id(reference)
            } else {
                ContentUnavailableView("Select \(store.sidebarSegment == .issues ? "an Issue" : "a Pull Request")", systemImage: store.sidebarSegment == .issues ? "smallcircle.filled.circle" : "arrow.triangle.pull")
            }
        }
        .environment(\.openURL, store.linkOpeningAction)
    }
}

private struct ItemListColumn: View {
    @Environment(Store.self) private var store
    @State private var search = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        let model = store.itemLists
        ItemCard {
            VStack(spacing: 0) {
                ItemListHeader(search: $search)
                Divider()
                ScrollViewReader { proxy in
                    List {
                        ForEach(model.rows) { row in
                            ItemRowView(row: row, isCursor: model.cursorID == row.id)
                                .equatable()
                                .id(row.id)
                                .onTapGesture { open(row) }
                                .listRowBackground(Color.accentColor.opacity(model.cursorID == row.id ? 0.16 : 0))
                        }
                        if model.page?.hasMore == true {
                            ProgressView()
                                .controlSize(.small)
                                .frame(maxWidth: .infinity)
                                .onAppear { model.loadMore() }
                                .listRowSeparator(.hidden)
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .focusable()
                    .focused($isFocused)
                    .focusEffectDisabled()
                    .onKeyPress(.downArrow, phases: [.down, .repeat]) { _ in move(by: 1) }
                    .onKeyPress(.upArrow, phases: [.down, .repeat]) { _ in move(by: -1) }
                    .onKeyPress(.return) {
                        guard let row = model.rows.first(where: { $0.id == model.cursorID }) else { return .ignored }

                        open(row)
                        return .handled
                    }
                    .onChange(of: model.cursorID) { _, id in
                        guard let id else { return }

                        proxy.scrollTo(id)
                    }
                    .overlay { ItemListStatus() }
                }
            }
        }
        .onChange(of: model.query.scope) { search = "" }
        .task {
            try? await Task.sleep(for: .milliseconds(50))
            guard store.launcherMode == nil else { return }

            isFocused = true
        }
    }

    private func open(_ row: ItemRow) {
        store.itemLists.cursorID = row.id
        store.itemLists.opened = ItemReference(repository: row.item.repository, number: row.item.number, isPullRequest: row.item.kind == .pullRequest)
        isFocused = true
    }

    private func move(by offset: Int) -> KeyPress.Result {
        let model = store.itemLists
        guard !model.rows.isEmpty else { return .ignored }

        let current = model.rows.firstIndex { $0.id == model.cursorID }
        let next = current.map { min(max($0 + offset, 0), model.rows.count - 1) } ?? 0
        model.cursorID = model.rows[next].id
        return .handled
    }
}

private struct ItemListStatus: View {
    @Environment(Store.self) private var store

    var body: some View {
        let model = store.itemLists
        let noun = model.query.scope.kind == .pullRequest ? "Pull Requests" : "Issues"
        switch model.phase {
        case .loading, .idle:
            ProgressView()
                .controlSize(.small)
                .accessibilityLabel("Loading")

        case .failed:
            ContentUnavailableView {
                Label("Couldn’t load \(noun)", systemImage: "exclamationmark.triangle")
            } description: {
                Text("Check that the GitHub CLI (gh) is signed in.")
            } actions: {
                Button("Try Again") { model.refresh() }
            }

        case .loaded:
            if model.rows.isEmpty {
                ContentUnavailableView("No \(noun)", systemImage: model.query.scope.kind == .pullRequest ? "arrow.triangle.pull" : "smallcircle.filled.circle")
            }
        }
    }
}

private struct ItemListHeader: View {
    @Binding var search: String
    @Environment(Store.self) private var store

    var body: some View {
        let model = store.itemLists
        let query = model.query
        let noun = query.scope.kind == .pullRequest ? "pull requests" : "issues"
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    TextField("Search \(noun)", text: $search)
                        .textFieldStyle(.plain)
                }
                .padding(.horizontal, 8)
                .frame(height: 28)
                .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
                Menu(query.sort.title) {
                    Picker("Sort", selection: Binding(get: { query.sort }, set: { value in model.update { $0.sort = value } })) {
                        ForEach(ItemListQuery.Sort.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            HStack(spacing: 12) {
                ForEach(ItemListQuery.State.allCases, id: \.self) { state in
                    let count = state == .open ? model.page?.openCount : model.page?.closedCount
                    Button {
                        model.update { $0.state = state }
                    } label: {
                        Label("\(count.map(String.init) ?? "") \(state == .open ? "Open" : "Closed")", systemImage: state == .open ? "circle.dotted" : "checkmark")
                            .fontWeight(query.state == state ? .semibold : .regular)
                            .foregroundStyle(query.state == state ? .primary : .secondary)
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
                ItemFilterMenu(title: "Author", options: model.authors, selection: query.author) { value in model.update { $0.author = value } }
                ItemFilterMenu(title: "Label", options: model.labels, selection: query.label) { value in model.update { $0.label = value } }
            }
            .font(.callout)
        }
        .padding(10)
        .task(id: search) {
            guard search != store.itemLists.query.text else { return }

            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }

            store.itemLists.update { $0.text = search }
        }
    }
}

private struct ItemFilterMenu: View {
    let title: String
    let options: [String]
    let selection: String?
    let choose: (String?) -> Void

    var body: some View {
        Menu(selection ?? title) {
            Button("Any \(title)") { choose(nil) }
            Divider()
            ForEach(options, id: \.self) { option in
                Toggle(option, isOn: Binding(get: { selection == option }, set: { choose($0 ? option : nil) }))
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .foregroundStyle(selection == nil ? .secondary : .primary)
    }
}

private struct ItemRowView: View, Equatable {
    let row: ItemRow
    let isCursor: Bool
    @Environment(\.ghosttyTheme) private var theme

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.row == rhs.row && lhs.isCursor == rhs.isCursor }

    var body: some View {
        let item = row.item
        HStack(alignment: .top, spacing: 10) {
            OcticonImage(octicon, size: 14)
                .foregroundStyle(tint)
                .padding(.top, 3)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.title)
                        .fontWeight(.medium)
                        .lineLimit(1)
                    ForEach(item.labels.prefix(2), id: \.name) { label in
                        LabelChip(label: label)
                    }
                }
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            HStack(spacing: 8) {
                if !row.sessionIDs.isEmpty { ItemSessionBadge(sessionIDs: row.sessionIDs) }
                if let checks = item.checks { Image(systemName: checkSymbol(checks)).foregroundStyle(checkTint(checks)).accessibilityLabel("Checks \(checks.rawValue)") }
                if item.commentCount > 0 {
                    Label("\(item.commentCount)", systemImage: "bubble")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 6)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isCursor ? [.isButton, .isSelected] : .isButton)
    }

    private var octicon: Octicon {
        switch row.item.state {
        case .open: row.item.kind == .pullRequest ? .pullRequest : .issueOpened
        case .draft: .pullRequestDraft
        case .merged: .merge
        case .closed: .pullRequestClosed
        case .completed: .issueClosed
        case .notPlanned: .skip
        }
    }

    private var tint: Color {
        switch row.item.state {
        case .open: theme.working
        case .merged, .completed: theme.merged
        case .closed: theme.closed
        case .draft, .notPlanned: .secondary
        }
    }

    private var detail: String {
        let item = row.item
        let opened = age(since: item.createdAt)
        let decision: String? = switch item.reviewDecision {
        case .approved: "Approved"
        case .changesRequested: "Changes requested"
        case .reviewRequired: "Review required"
        case nil: nil
        }
        let parts = [
            "#\(item.number) \(item.state == .draft ? "draft " : "")opened \(opened == "now" ? "just now" : "\(opened) ago")\(item.author.map { " by \($0)" } ?? "")",
            item.repository,
            item.state == .open || item.state == .draft ? decision : nil,
        ]
        return parts.compactMap(\.self).joined(separator: " · ")
    }

    private func checkSymbol(_ state: PullRequestChecks.State) -> String {
        switch state {
        case .passed: "checkmark.circle"
        case .failed: "xmark.circle"
        case .running: "circle.dotted"
        }
    }

    private func checkTint(_ state: PullRequestChecks.State) -> Color {
        switch state {
        case .passed: theme.working
        case .failed: theme.closed
        case .running: theme.needsYou
        }
    }
}

struct ItemSessionBadge: View {
    let sessionIDs: [String]
    @Environment(Store.self) private var store
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        let states = sessionIDs.compactMap { store.rowState(of: store.liveBySession[$0]) }
        let needsYou = states.contains { if case .needsYou = $0 { true } else { false } }
        let working = states.contains { [.working, .compacting, .waitingOnTasks].contains($0) }
        let status = needsYou ? "needs you" : working ? "working" : "idle"
        HStack(spacing: 4) {
            if let harness = sessionIDs.first.flatMap({ store.sessionsByID[$0] })?.agent.harness { HarnessGlyph(harness: harness) }
            Text(sessionIDs.count, format: .number)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            Circle()
                .fill(needsYou ? theme.needsYou : working ? theme.working : Color.secondary.opacity(0.5))
                .frame(width: 6, height: 6)
        }
        .padding(.horizontal, 6)
        .frame(height: 18)
        .background(theme.foreground.opacity(0.07), in: .capsule)
        .animation(.easeOut(duration: 0.2), value: status)
        .help("^[\(sessionIDs.count) session](inflect: true) on this item, \(status)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("^[\(sessionIDs.count) session](inflect: true), \(status)")
    }
}

private struct LabelChip: View {
    let label: ListedItem.Label
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        let color = (RGB(hex: label.color)?.color ?? .secondary).mix(with: theme.isDark ? .white : .black, by: 0.35)
        Text(label.name)
            .font(.caption)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .foregroundStyle(color)
            .background(color.opacity(0.18), in: .capsule)
    }
}
