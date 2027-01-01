import SwiftUI

enum ItemStyle {
    static func state(_ state: String, kind: RemoteInboxItem.Kind) -> (title: String, octicon: Octicon, color: Color) {
        switch state {
        case "open": ("Open", kind == .pullRequest ? .pullRequest : .issueOpened, .green)
        case "draft": ("Draft", .pullRequestDraft, .secondary)
        case "merged": ("Merged", .merge, .purple)
        case "completed": ("Completed", .issueClosed, .purple)
        case "notPlanned": ("Not Planned", .skip, .secondary)
        default: ("Closed", kind == .pullRequest ? .pullRequestClosed : .issueClosed, .red)
        }
    }

    static func decision(_ decision: String) -> (title: String, symbol: String, color: Color) {
        switch decision {
        case "APPROVED": ("Approved", "checkmark.seal.fill", .green)
        case "CHANGES_REQUESTED": ("Changes requested", "exclamationmark.bubble.fill", .red)
        default: ("Review required", "eye", .secondary)
        }
    }

    static func review(_ state: String?) -> String {
        switch state {
        case "APPROVED": "approved"
        case "CHANGES_REQUESTED": "requested changes"
        case "DISMISSED": "review dismissed"
        default: "reviewed"
        }
    }
}

struct ItemBrowser: View {
    let kind: RemoteInboxItem.Kind
    let openID: String?
    let open: (RemoteListedItem) -> Void

    @Environment(RemoteClient.self) private var client
    @State private var chosenScope: String?
    @State private var state = "open"
    @State private var draft = ""
    @State private var text = ""

    private var scopes: [RemoteItemScope] {
        (client.itemScopes ?? []).filter { $0.kind == kind }
    }

    private var scope: RemoteItemScope? {
        scopes.first { $0.id == chosenScope } ?? scopes.first
    }

    var body: some View {
        let list = client.itemList.flatMap { $0.scope == scope?.id && $0.state == state && $0.text == text ? $0 : nil }

        List {
            Section(scope?.title ?? "") {
                ForEach(list?.items ?? []) { item in
                    Button { open(item) } label: {
                        ItemRow(item: item)
                            .contentShape(.rect)
                            .hoverEffect()
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(.vertical, 0)
                    .listRowBackground(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(openID == item.id ? Color.accentColor.opacity(0.18) : .clear)
                    )
                    .accessibilityAddTraits(openID == item.id ? .isSelected : [])
                    .onAppear {
                        guard item.id == list?.items.last?.id, let cursor = list?.endCursor, list?.phase == .loaded, let scope else { return }

                        client.loadItems(scope: scope.id, state: state, text: text, after: cursor)
                    }
                }
                if list?.phase == .loading, !(list?.items.isEmpty ?? true) {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                }
                if list?.phase == .failed, !(list?.items.isEmpty ?? true) {
                    Button("Couldn’t Load More, Try Again") { load(after: list?.endCursor) }
                }
            }
        }
        .listStyle(.sidebar)
        .overlay {
            if client.state != .connected, list?.items.isEmpty ?? true {
                ContentUnavailableView("\(client.mac.name) Isn’t Connected", systemImage: "desktopcomputer", description: Text("Issues and PRs come from your primary Mac."))
            } else if list == nil || list?.phase == .loading, list?.items.isEmpty ?? true {
                ProgressView()
            } else if list?.phase == .failed, list?.items.isEmpty == true {
                ContentUnavailableView("Couldn’t List Items", systemImage: "exclamationmark.circle", description: Text("Your Mac couldn’t reach GitHub with the GitHub CLI (gh)."))
            } else if list?.items.isEmpty == true {
                ContentUnavailableView(kind == .pullRequest ? "No Pull Requests" : "No Issues", image: (kind == .pullRequest ? Octicon.pullRequest : .issueOpened).assetName(size: 24))
            }
        }
        .searchable(text: $draft, prompt: "Search")
        .onSubmit(of: .search) { text = draft }
        .onChange(of: draft) { if draft.isEmpty { text = "" } }
        .refreshable { load() }
        .navigationTitle(kind == .pullRequest ? "PRs" : "Issues")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Filter", systemImage: state == "open" ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill") {
                    Picker("State", selection: $state) {
                        Text("Open \(list?.openCount.formatted() ?? "")").tag("open")
                        Text("Closed \(list?.closedCount.formatted() ?? "")").tag("closed")
                    }
                    Picker("List", selection: Binding { scope?.id ?? "" } set: { chosenScope = $0 }) {
                        Section("Saved") {
                            ForEach(scopes) { scope in
                                if !scope.isRepository { Label(scope.title, systemImage: scope.symbol).tag(scope.id) }
                            }
                        }
                        Section("Repositories") {
                            ForEach(scopes) { scope in
                                if scope.isRepository { Label(scope.title, systemImage: scope.symbol).tag(scope.id) }
                            }
                        }
                    }
                    .pickerStyle(.inline)
                }
            }
        }
        .task(id: client.state) {
            guard client.state == .connected else { return }

            client.loadItemScopes()
            client.loadInbox()
        }
        .onChange(of: scope?.id, initial: true) { load() }
        .onChange(of: state) { load() }
        .onChange(of: text) { load() }
    }

    private func load(after: String? = nil) {
        guard let scope else { return }

        client.loadItems(scope: scope.id, state: state, text: text, after: after)
    }
}

private struct ItemRow: View {
    let item: RemoteListedItem

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var octiconSize = 16.0

    var body: some View {
        let style = ItemStyle.state(item.state, kind: item.kind)
        let isAccessibility = dynamicTypeSize.isAccessibilitySize
        let decision = ["open", "draft"].contains(item.state) ? item.reviewDecision.map(ItemStyle.decision) : nil
        let origin = Text("#\(String(item.number))\(item.author.map { " by \($0)" } ?? "")").foregroundStyle(.secondary)
        let repository = Text(verbatim: item.repository).foregroundStyle(.tertiary)

        HStack(alignment: .top, spacing: 10) {
            OcticonImage(style.octicon, size: octiconSize)
                .foregroundStyle(style.color)
                .padding(.top, 3)
                .accessibilityLabel(style.title)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(item.title)
                        .lineLimit(isAccessibility ? nil : 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !isAccessibility { ItemGlyphs(item: item) }
                }
                Text("\(origin) \(repository)")
                    .font(.subheadline)
                    .lineLimit(isAccessibility ? nil : 1)
                if decision != nil || !item.labels.isEmpty {
                    let labels = Text(item.labels.joined(separator: ", ")).foregroundStyle(.secondary)
                    Text(decision.map { "\(Text($0.title).foregroundStyle($0.color))  \(labels)" } ?? "\(labels)")
                        .font(.subheadline)
                        .lineLimit(isAccessibility ? nil : 1)
                }
                if isAccessibility { ItemGlyphs(item: item) }
            }
        }
        .padding(.vertical, 8)
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        .accessibilityElement(children: .combine)
    }
}

private struct ItemGlyphs: View {
    let item: RemoteListedItem

    var body: some View {
        HStack(spacing: 6) {
            if let checks = item.checks {
                Image(systemName: ChecksStyle.symbol(checks))
                    .foregroundStyle(ChecksStyle.color(checks))
                    .accessibilityLabel(ChecksStyle.title(checks))
            }
            if item.commentCount > 0 {
                Text("\(Image(systemName: "bubble")) \(item.commentCount)")
                    .accessibilityLabel(Text("^[\(item.commentCount) comment](inflect: true)"))
            }
            AgeText(since: item.updatedAt)
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
}

struct ItemDetailView: View {
    let repository: String
    let number: Int
    let title: String
    let didStart: () -> Void

    @Environment(RemoteClient.self) private var client
    @State private var comment = ""
    @State private var isSendingComment = false
    @State private var isRequestingChanges = false

    private var key: RemoteClient.ItemKey { RemoteClient.ItemKey(repository: repository, number: number) }

    var body: some View {
        let isSending = client.itemActions[key] == .sending

        Group {
            switch client.itemPages[key] {
            case let .loaded(page):
                let inbox = (page.kind == .pullRequest ? client.inbox?.pullRequests : client.inbox?.issues) ?? []
                let listed = inbox.first { $0.repository == repository && $0.number == number }

                ItemContent(page: page, lacksCheckout: listed?.isOpenable == false, start: listed?.isOpenable == true ? {
                    guard client.send(.startItem(kind: page.kind, repository: repository, number: number)) else {
                        client.notice = "Berth Remote isn’t connected to your Mac"
                        return
                    }

                    didStart()
                } : nil)

            case .failed:
                ContentUnavailableView {
                    Label("Couldn’t Load \(title)", systemImage: "exclamationmark.triangle")
                } actions: {
                    Button("Try Again") { client.loadItemPage(repository: repository, number: number) }
                }

            default:
                ProgressView()
            }
        }
        .navigationTitle(Text(verbatim: "\(repository) #\(String(number))"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if case let .loaded(page)? = client.itemPages[key] {
                ToolbarItem(placement: .primaryAction) {
                    if page.kind == .issue {
                        Button(page.isOpen ? "Close Issue" : "Reopen Issue", systemImage: page.isOpen ? "xmark.circle" : "arrow.counterclockwise.circle") {
                            client.performItemAction(page.isOpen ? .close : .reopen, repository: repository, number: number)
                        }
                        .disabled(isSending)
                    } else if page.canReview {
                        Menu("Review", systemImage: "checkmark.bubble") {
                            Button("Approve", systemImage: "checkmark.circle") {
                                client.performItemAction(.approve(""), repository: repository, number: number)
                            }
                            Button("Request Changes", systemImage: "exclamationmark.bubble") { isRequestingChanges = true }
                        }
                        .disabled(isSending)
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Add a comment", text: $comment, axis: .vertical)
                    .lineLimit(1...5)
                    .textFieldStyle(.roundedBorder)
                Button("Send Comment", systemImage: "arrow.up.circle.fill") {
                    isSendingComment = true
                    client.performItemAction(.comment(comment), repository: repository, number: number)
                }
                .labelStyle(.iconOnly)
                .font(.title)
                .frame(minWidth: 44, minHeight: 44)
                .disabled(isSending || comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(Color(.systemGroupedBackground))
        }
        .sheet(isPresented: $isRequestingChanges) {
            RequestChangesSheet { client.performItemAction(.requestChanges($0), repository: repository, number: number) }
        }
        .alert("Berth", isPresented: Binding { client.notice != nil } set: { if !$0 { client.notice = nil } }) {
            Button("OK") {}
        } message: {
            Text(client.notice ?? "")
        }
        .onChange(of: client.itemActions[key]) { old, new in
            if old == .sending, new == nil, isSendingComment, client.state == .connected { comment = "" }
            if new != .sending { isSendingComment = false }
        }
        .task(id: client.state) {
            guard client.state == .connected else { return }

            client.loadInbox()
            client.loadItemPage(repository: repository, number: number)
        }
    }
}

private struct ItemContent: View {
    let page: RemoteItemPage
    let lacksCheckout: Bool
    let start: (() -> Void)?

    var body: some View {
        let style = ItemStyle.state(page.state, kind: page.kind)

        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(page.title)
                        .font(.title3.weight(.semibold))
                    Label {
                        Text(style.title)
                    } icon: {
                        OcticonImage(style.octicon, size: 16)
                    }
                    .foregroundStyle(style.color)
                    if let author = page.author {
                        Text("Opened by \(author)")
                            .foregroundStyle(.secondary)
                    }
                    if !page.labels.isEmpty {
                        Text(page.labels.joined(separator: ", "))
                            .foregroundStyle(.secondary)
                    }
                }
                if let checks = page.checks {
                    Label(ChecksStyle.title(checks), systemImage: ChecksStyle.symbol(checks))
                        .foregroundStyle(ChecksStyle.color(checks))
                }
                if let decision = page.reviewDecision {
                    let style = ItemStyle.decision(decision)
                    Label(style.title, systemImage: style.symbol)
                        .foregroundStyle(style.color)
                }
                if let files = page.changedFiles {
                    LabeledContent("Files", value: files.formatted())
                    LabeledContent("Changes") {
                        Text("+\((page.additions ?? 0).formatted()) −\((page.deletions ?? 0).formatted())")
                            .monospacedDigit()
                    }
                }
                if let start {
                    Button("Start Session", systemImage: "play.fill", action: start)
                } else if lacksCheckout {
                    Text("Your Mac has no local checkout to start a session in.")
                        .foregroundStyle(.secondary)
                }
                Link(destination: page.url) {
                    Label("Open on GitHub", systemImage: "safari")
                }
            }
            Section("Description") {
                if page.body.isEmpty {
                    Text("No description provided.")
                        .foregroundStyle(.secondary)
                } else {
                    MarkdownText(text: page.body)
                }
            }
            if !page.timeline.isEmpty {
                Section("Activity") {
                    ForEach(page.timeline) { ItemEntryRow(entry: $0) }
                }
            }
        }
        .listStyle(.insetGrouped)
    }
}

private struct ItemEntryRow: View {
    let entry: RemoteItemEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(header)
                    .font(.subheadline.weight(.semibold))
                if let date = entry.date {
                    Text(date, format: .relative(presentation: .named))
                        .foregroundStyle(.secondary)
                }
            }
            .font(.caption)
            if entry.kind == "comment" || entry.kind == "review", !entry.text.isEmpty {
                MarkdownText(text: entry.text)
            } else if entry.kind == "commit" {
                Text(entry.text)
                    .font(.callout.monospaced())
            }
        }
    }

    private var header: String {
        let author = entry.author ?? "Someone"
        return switch entry.kind {
        case "review": "\(author) \(ItemStyle.review(entry.state))"
        case "commit": "\(author) committed"
        case "event": "\(author) \(entry.text)"
        default: author
        }
    }
}

private struct RequestChangesSheet: View {
    let send: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("What needs to change", text: $text, axis: .vertical)
                    .lineLimit(4...10)
            }
            .navigationTitle("Request Changes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send") {
                        send(text)
                        dismiss()
                    }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
    }
}
