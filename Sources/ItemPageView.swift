import AppKit
import BerthCore
import BerthUI
import SwiftUI

enum ItemPageLayout {
    static let mainMaxWidth = 900.0
    static let sidebarWidth = 296.0
    static let columnGap = 28.0
    static let minimumMainWidth = 440.0
    static let minimumContentWidth = 150.0

    static func padding(forPage width: CGFloat) -> CGFloat {
        width < 520 ? 12 : 24
    }
}

enum ItemPageMetric: Hashable {
    case page, content, main, sessionsCard
    case sessionRow(String)
}

extension View {
    func itemPageProbe(_ metric: ItemPageMetric) -> some View {
        #if DEBUG
        onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            if Snapshot.output != nil { ItemPageProbe.frames[metric] = frame }
        }
        #else
        self
        #endif
    }

    func itemPageProbe(pendingMarkdown source: String) -> some View {
        #if DEBUG
        onAppear { if Snapshot.output != nil { ItemPageProbe.pendingMarkdown.insert(source) } }
            .onDisappear { ItemPageProbe.pendingMarkdown.remove(source) }
        #else
        self
        #endif
    }

    func itemPageProbe(_ key: String, values: [String]) -> some View {
        #if DEBUG
        onChange(of: values, initial: true) { if Snapshot.output != nil { ItemPageProbe.values[key] = values } }
        #else
        self
        #endif
    }
}

extension EnvironmentValues {
    @Entry var itemPageIsNarrow = false
}

extension ItemPage {
    var reference: ItemReference { ItemReference(repository: preview.repository, number: preview.number, isPullRequest: preview.kind == .pullRequest) }
}

struct ItemPageView: View {
    let reference: ItemReference
    @State private var model: ItemPageModel
    @State private var width = 0.0
    @Environment(Store.self) private var store

    init(reference: ItemReference) {
        self.reference = reference
        _model = State(initialValue: ItemPageModel(reference: reference))
    }

    var body: some View {
        Group {
            switch model.phase {
            case .loading:
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Loading")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

            case .unavailable:
                ContentUnavailableView {
                    Label("Couldn’t load \(reference.isPullRequest ? "the pull request" : "the issue")", systemImage: "exclamationmark.triangle")
                } description: {
                    Text("Check that the GitHub CLI (gh) is signed in with access to \(reference.repository).")
                } actions: {
                    Button("Try Again") { Task { await model.load() } }
                        .buttonStyle(.berth)
                }

            case let .loaded(page):
                loaded(page)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .itemPageProbe(.page)
        .task(id: reference) {
            await model.load()
            if let title = model.page?.preview.title { store.itemTitles[reference] = title }
        }
    }

    private func loaded(_ page: ItemPage) -> some View {
        let padding = ItemPageLayout.padding(forPage: width)
        let available = width - padding * 2
        let hasSidebarColumn = available >= ItemPageLayout.minimumMainWidth + ItemPageLayout.columnGap + ItemPageLayout.sidebarWidth
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ItemPageHeader(model: model, page: page, isCompact: available < 620)
                    if hasSidebarColumn {
                        HStack(alignment: .top, spacing: ItemPageLayout.columnGap) {
                            main(page)
                                .frame(maxWidth: ItemPageLayout.mainMaxWidth, alignment: .leading)
                            VStack(alignment: .leading, spacing: 8) {
                                ItemSessionsCard(page: page)
                                ItemPageSidebar(page: page)
                            }
                            .frame(width: ItemPageLayout.sidebarWidth)
                        }
                    } else {
                        ItemSessionsCard(page: page)
                        main(page)
                        ItemPageSidebar(page: page)
                    }
                }
                .environment(\.itemPageIsNarrow, available < 360)
                .itemPageProbe(.content)
                .frame(maxWidth: ItemPageLayout.mainMaxWidth + ItemPageLayout.columnGap + ItemPageLayout.sidebarWidth, alignment: .leading)
                .padding(padding)
                .frame(maxWidth: .infinity)
            }
            #if DEBUG
            .task {
                guard let anchor = Snapshot.itemPageScroll else { return }

                try? await Task.sleep(for: .milliseconds(300))
                proxy.scrollTo(anchor, anchor: .bottom)
            }
            #endif
        }
    }

    private func main(_ page: ItemPage) -> some View {
        Group {
            if page.preview.kind == .pullRequest {
                PullRequestPageBody(model: model, page: page)
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    ItemDescriptionBox(page: page)
                    ItemTimelineView(entries: page.timeline, density: .full, isPullRequest: page.preview.kind == .pullRequest)
                    ItemPageComposer(model: model, page: page)
                }
            }
        }
        .itemPageProbe(.main)
    }
}

struct ItemPageHeader: View {
    let model: ItemPageModel
    let page: ItemPage
    let isCompact: Bool
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isCompact {
                title
                ItemPageActions(model: model, page: page)
            } else {
                HStack(alignment: .top, spacing: 16) {
                    title.frame(maxWidth: .infinity, alignment: .leading)
                    ItemPageActions(model: model, page: page).fixedSize()
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                statePill
                summary
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let notice = model.actionNotice {
                Text(notice)
                    .font(.caption)
                    .foregroundStyle(theme.closed)
                    .textSelection(.enabled)
            }
        }
        .padding(.bottom, 14)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var title: some View {
        let preview = page.preview
        return Text("\(Text(preview.title)) \(Text(verbatim: "#\(preview.number)").foregroundStyle(.secondary).fontWeight(.regular))")
            .font(.title2.weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
            .accessibilityAddTraits(.isHeader)
    }

    private var statePill: some View {
        let (color, icon, title) = page.preview.appearance(in: theme)
        return HStack(spacing: 5) {
            OcticonImage(icon, size: 13)
            Text(title).fontWeight(.semibold)
        }
        .font(.callout)
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(color.opacity(page.preview.state == .draft ? 0.55 : 0.9), in: .capsule)
        .fixedSize()
        .accessibilityElement(children: .combine)
    }

    private var summary: Text {
        let preview = page.preview
        let author = Text(preview.author?.login ?? "ghost").fontWeight(.semibold).foregroundStyle(.primary)
        let comments = preview.commentCount > 0 ? Text(", ^[\(preview.commentCount) comment](inflect: true)") : Text("")
        let opened = preview.createdAt.formatted(.relative(presentation: .named))
        guard preview.kind == .pullRequest, let head = preview.headRefName, let base = preview.baseRefName else {
            return Text("\(author) opened this issue \(opened)\(comments)")
        }

        let branch = { (name: String) in Text(verbatim: name).monospaced().foregroundStyle(theme.branch) }
        let commits = Text(verbatim: page.commitCount.map { $0 == 1 ? "1 commit" : "\($0) commits" } ?? "commits")
        let verb = switch preview.state {
        case .merged: "merged"
        case .closed, .completed, .notPlanned: "wanted to merge"
        case .open, .draft: "wants to merge"
        }
        return Text("\(author) \(verb) \(commits) into \(branch(base)) from \(branch(head))\(comments)")
    }
}

struct ItemPageActions: View {
    let model: ItemPageModel
    let page: ItemPage
    @State private var launch = LaunchChoice()
    @Environment(Store.self) private var store

    var body: some View {
        let preview = page.preview
        let sessions = store.sessions(on: page.reference)
        let canStart = store.localCheckout(of: preview.repository) != nil
        FlowLayout(spacing: 8, rowSpacing: 8) {
            if let session = sessions.first {
                Button("Resume Session", systemImage: "play.fill") { store.activate(.session(session.id)) }
                    .buttonStyle(.berthPrimary)
                    .help("Switch to “\(session.title)”")
            } else {
                Button("Start Session", systemImage: "play.fill") { store.startSession(on: preview, launch: launch) }
                    .buttonStyle(.berthPrimary)
                    .disabled(!canStart)
                    .help(canStart ? "Start a session on this \(preview.kind == .pullRequest ? "pull request" : "issue")" : "Berth has no local clone of \(preview.repository)")
                if canStart { LaunchChip(choice: $launch, agents: Store.enabledAgents, store: store) }
            }
            Button("Open on GitHub", systemImage: "arrow.up.right") { store.browser.openOutside(preview.url) }
                .buttonStyle(.berth)
            Menu {
                Button("Copy Link", systemImage: "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(preview.url.absoluteString, forType: .string)
                }
                if preview.kind == .pullRequest {
                    Divider()
                    Button("Check Out", systemImage: "arrow.down.to.line") { Task { model.actionNotice = await store.checkOutPullRequest(of: page) } }
                        .disabled(!page.isOpen || !canStart)
                    Button("Open Diff in Review", systemImage: "plus.forwardslash.minus") { Task { model.actionNotice = await store.openPullRequestDiff(of: page, path: nil) } }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .accessibilityLabel("More Actions")
                    .frame(width: 28, height: 28)
                    .background(Color.primary.opacity(0.08), in: .circle)
                    .contentShape(.circle)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }
}

struct ItemDescriptionBox: View {
    let page: ItemPage

    var body: some View {
        let preview = page.preview
        ItemCommentBox(author: preview.author?.login, avatarURL: preview.author?.avatarURL, verb: "opened", date: preview.createdAt, text: preview.body, badge: "Author")
    }
}

struct ItemCommentBox: View {
    let author: String?
    var avatarURL: URL?
    let verb: String
    let date: Date?
    let text: String
    var badge: String?
    var tint: Color?
    @Environment(\.ghosttyTheme) private var theme
    @Environment(\.itemPageIsNarrow) private var isNarrow

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                ItemPreviewAvatar(login: author, url: avatarURL, size: 20)
                Text("\(Text(author ?? "ghost").fontWeight(.semibold).foregroundStyle(.primary)) \(verb)")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let badge, !isNarrow {
                    Text(badge)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .frame(height: 18)
                        .overlay(Capsule().strokeBorder(theme.foreground.opacity(0.2)))
                        .fixedSize()
                }
                if let date {
                    Text(date.formatted(.relative(presentation: .numeric, unitsStyle: isNarrow ? .narrow : .wide)))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .font(.callout)
            .padding(.horizontal, 12)
            .frame(minHeight: 38)
            .background((tint ?? theme.foreground).opacity(tint == nil ? 0.045 : 0.1))
            .overlay(alignment: .bottom) { Rectangle().fill(theme.foreground.opacity(0.1)).frame(height: 1) }
            ItemMarkdownView(source: text)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(theme.background ?? Color(nsColor: .textBackgroundColor))
        .clipShape(.rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder((tint ?? theme.foreground).opacity(tint == nil ? 0.15 : 0.45)))
        .accessibilityElement(children: .contain)
    }
}

struct ItemPageComposer: View {
    let model: ItemPageModel
    let page: ItemPage
    @State private var text = ""
    @FocusState private var isFocused: Bool
    @Environment(\.ghosttyTheme) private var theme
    @Environment(\.itemPageIsNarrow) private var isNarrow

    var body: some View {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        HStack(alignment: .top, spacing: 10) {
            if !isNarrow {
                ItemPreviewAvatar(login: page.viewer, size: 24)
                    .padding(.top, 3)
            }
            VStack(alignment: .leading, spacing: 8) {
                editor
                if let notice = model.notice {
                    Text(notice)
                        .font(.caption)
                        .foregroundStyle(theme.closed)
                        .textSelection(.enabled)
                }
                FlowLayout(spacing: 8, rowSpacing: 8) {
                    if page.preview.kind == .pullRequest {
                        reviewMenu(body: trimmed)
                    } else {
                        stateButton
                    }
                    if model.isSending { ProgressView().controlSize(.small) }
                    Button("Comment") { Task { if await model.comment(trimmed) { text = "" } } }
                        .buttonStyle(.berthPrimary)
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(trimmed.isEmpty || model.isSending)
                }
                .controlSize(.small)
            }
        }
        .padding(.top, 8)
        .id("composer")
    }

    private var editor: some View {
        ZStack(alignment: .topLeading) {
            Text(verbatim: text.isEmpty ? " " : text + " ")
                .font(.callout)
                .padding(.horizontal, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .hidden()
            TextEditor(text: $text)
                .font(.callout)
                .scrollContentBackground(.hidden)
                .focused($isFocused)
                .accessibilityLabel("Comment")
            if text.isEmpty {
                Text(page.preview.kind == .pullRequest ? "Leave a comment or write a review" : "Leave a comment")
                    .font(.callout)
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 5)
                    .allowsHitTesting(false)
            }
        }
        .frame(maxHeight: 220)
        .padding(.horizontal, 6)
        .padding(.vertical, 7)
        .background(theme.foreground.opacity(0.05), in: .rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.foreground.opacity(isFocused ? 0.32 : 0.14)))
        .animation(.easeOut(duration: 0.15), value: isFocused)
    }

    private func reviewMenu(body: String) -> some View {
        Menu("Review") {
            Button("Approve", systemImage: "checkmark.circle") { Task { if await model.review(.approve, body: body) { text = "" } } }
                .disabled(page.viewerIsAuthor)
            Button("Request Changes", systemImage: "exclamationmark.circle") { Task { if await model.review(.requestChanges, body: body) { text = "" } } }
                .disabled(page.viewerIsAuthor || body.isEmpty)
        }
        .menuStyle(.button)
        .buttonStyle(.berth)
        .fixedSize()
        .disabled(!page.isOpen || model.isSending)
        .help(page.viewerIsAuthor ? "You can’t review your own pull request" : "Approve or request changes with the text above")
    }

    @ViewBuilder private var stateButton: some View {
        if page.isOpen {
            Button("Close Issue", systemImage: "checkmark.circle") { Task { await model.setOpen(false) } }
                .buttonStyle(.berth)
                .disabled(model.isSending)
        } else {
            Button("Reopen Issue", systemImage: "arrow.counterclockwise") { Task { await model.setOpen(true) } }
                .buttonStyle(.berth)
                .disabled(model.isSending)
        }
    }
}

struct ItemMarkdownView: View {
    let source: String
    @State private var nodes: [MarkdownNode]?
    @Environment(\.ghosttyTheme) private var theme
    @Environment(\.openURL) private var openURL

    var body: some View {
        Group {
            if let nodes, !nodes.isEmpty {
                let style = ReviewStyle(scheme: .terminal, fontFamily: "", fontSize: 13, lineHeightMultiple: 1.35, ghostty: theme)
                let markdown = MarkdownRenderStyle(style: style, source: .preview, size: 13)
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(nodes.enumerated(), id: \.offset) { _, node in
                        MarkdownNodeView(node: node, markdown: markdown)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .environment(\.openURL, OpenURLAction { url in
                    guard let scheme = url.scheme?.lowercased(), ["https", "http", "mailto"].contains(scheme) else { return .discarded }

                    openURL(url)
                    return .handled
                })
            } else if nodes != nil {
                Text("No description provided.")
                    .font(.callout)
                    .italic()
                    .foregroundStyle(.secondary)
            } else {
                Color.clear.frame(height: 16)
                    .itemPageProbe(pendingMarkdown: source)
            }
        }
        .task(id: source) {
            let source = source
            let parsed = await Task.detached { ItemPreviewView.markdownNodes(in: source) }.value
            guard !Task.isCancelled else { return }

            nodes = parsed
        }
    }
}

struct ItemSidebarSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            content()
                .font(.callout)
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { Divider() }
    }
}
