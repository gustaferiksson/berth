import AppKit
import BerthCore
import SwiftUI

struct ItemPageView: View {
    let reference: ItemReference
    @State private var model: ItemPageModel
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
                }

            case let .loaded(page):
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            ItemPageHeader(page: page)
                            if reference.isPullRequest {
                                PullRequestPageBody(model: model, page: page)
                            } else {
                                IssuePageBody(model: model, page: page)
                            }
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Divider()
                    ItemPageComposer(model: model, page: page)
                }
            }
        }
        .task(id: reference) {
            await model.load()
            if let title = model.page?.preview.title { store.itemTitles[reference] = title }
        }
    }
}

struct ItemPageHeader: View {
    let page: ItemPage
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        let preview = page.preview
        let (color, icon, title) = preview.appearance(in: theme)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    OcticonImage(icon)
                    Text(title).fontWeight(.semibold)
                }
                .foregroundStyle(color)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(color.opacity(0.13), in: (preview.kind == .pullRequest ? PillKind.pullRequest : .issue).shape)
                Text(verbatim: "\(preview.repository) #\(preview.number)")
                    .monospacedDigit()
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
                Text("Updated \(preview.updatedAt.formatted(.relative(presentation: .numeric)))")
                    .lineLimit(1)
                    .fixedSize()
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            Text(preview.title)
                .font(.title3.weight(.semibold))
                .textSelection(.enabled)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 6) {
                ItemPreviewAvatar(login: preview.author?.login, url: preview.author?.avatarURL, size: 18)
                Text(preview.author?.login ?? "Unknown author").fontWeight(.medium).lineLimit(1)
                Text("opened \(preview.createdAt.formatted(.relative(presentation: .numeric)))")
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            .font(.caption)
            .accessibilityElement(children: .combine)
            if let head = preview.headRefName, let base = preview.baseRefName {
                HStack(spacing: 6) {
                    Text(head).truncationMode(.middle)
                    Image(systemName: "arrow.right").accessibilityHidden(true)
                    Text(base).truncationMode(.middle)
                }
                .font(.caption.monospaced())
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(theme.foreground.opacity(0.07), in: .rect(cornerRadius: 5))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("From \(head) into \(base)")
            }
        }
    }
}

struct ItemPageComposer: View {
    let model: ItemPageModel
    let page: ItemPage
    @State private var text = ""
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        VStack(alignment: .leading, spacing: 8) {
            if let notice = model.notice {
                Text(notice)
                    .font(.caption)
                    .foregroundStyle(theme.closed)
                    .textSelection(.enabled)
            }
            TextEditor(text: $text)
                .font(.callout)
                .scrollContentBackground(.hidden)
                .padding(6)
                .frame(height: 76)
                .background(theme.foreground.opacity(0.06), in: .rect(cornerRadius: 7))
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text(page.preview.kind == .pullRequest ? "Leave a comment or write a review" : "Leave a comment")
                            .font(.callout)
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .allowsHitTesting(false)
                    }
                }
                .accessibilityLabel("Comment")
            HStack(spacing: 8) {
                if page.preview.kind == .pullRequest {
                    reviewMenu(body: trimmed)
                } else {
                    stateButton
                }
                Spacer(minLength: 0)
                if model.isSending { ProgressView().controlSize(.small) }
                Button("Comment") { Task { if await model.comment(trimmed) { text = "" } } }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(trimmed.isEmpty || model.isSending)
            }
        }
        .padding(12)
    }

    private func reviewMenu(body: String) -> some View {
        Menu("Review") {
            Button("Approve", systemImage: "checkmark.circle") { Task { if await model.review(.approve, body: body) { text = "" } } }
                .disabled(page.viewerIsAuthor)
            Button("Request Changes", systemImage: "exclamationmark.circle") { Task { if await model.review(.requestChanges, body: body) { text = "" } } }
                .disabled(page.viewerIsAuthor || body.isEmpty)
        }
        .menuIndicator(.visible)
        .fixedSize()
        .disabled(!page.isOpen || model.isSending)
        .help(page.viewerIsAuthor ? "You can’t review your own pull request" : "Approve or request changes with the text above")
    }

    @ViewBuilder private var stateButton: some View {
        if page.isOpen {
            Button("Close Issue", systemImage: "checkmark.circle") { Task { await model.setOpen(false) } }
                .disabled(model.isSending)
        } else {
            Button("Reopen Issue", systemImage: "arrow.counterclockwise") { Task { await model.setOpen(true) } }
                .disabled(model.isSending)
        }
    }
}

struct ItemMarkdownView: View {
    let source: String
    @State private var nodes: [MarkdownNode]?
    @Environment(\.ghosttyTheme) private var theme
    @Environment(\.openURL) private var openURL

    init(source: String) {
        self.source = source
        #if DEBUG
        _nodes = State(initialValue: Snapshot.output == nil ? nil : ItemPreviewView.markdownNodes(in: source))
        #endif
    }

    var body: some View {
        Group {
            if let nodes, !nodes.isEmpty {
                let style = ReviewStyle(scheme: .terminal, fontFamily: "", fontSize: 12, lineHeightMultiple: 1.3, ghostty: theme)
                let markdown = MarkdownRenderStyle(style: style, source: .preview, size: 12)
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
                    .font(.caption)
                    .foregroundStyle(.secondary)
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

struct ItemPageActions<Extra: View>: View {
    let page: ItemPage
    @ViewBuilder let extra: () -> Extra
    @Environment(Store.self) private var store

    var body: some View {
        FlowLayout(spacing: 8, rowSpacing: 8) {
            extra()
            Button("Copy Link", systemImage: "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(page.preview.url.absoluteString, forType: .string)
            }
            Button("Open on GitHub", systemImage: "arrow.up.right") { store.browser.openOutside(page.preview.url) }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }
}

struct ItemPageSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            content()
                .font(.callout)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
