import BerthCore
import SwiftUI

struct PullRequestPageBody: View {
    enum Tab: String, CaseIterable {
        case summary = "Summary"
        case timeline = "Timeline"
        case files = "Files"
        case checks = "Checks"
    }

    let model: ItemPageModel
    let page: ItemPage
    @State private var tab = Tab.summary
    @Environment(Store.self) private var store
    @Environment(\.ghosttyTheme) private var theme
    @Environment(\.itemPageIsNarrow) private var isNarrow

    init(model: ItemPageModel, page: ItemPage) {
        self.model = model
        self.page = page
        #if DEBUG
        _tab = State(initialValue: Snapshot.itemPageTab.flatMap { Tab(rawValue: $0.capitalized) } ?? .summary)
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PillPicker(title: "Section", values: Tab.allCases, selection: $tab) { tab, isSelected in
                if isNarrow {
                    PillSegmentLabel(symbol: symbol(of: tab), isSelected: isSelected)
                        .help(tab.rawValue)
                        .accessibilityLabel(tab.rawValue)
                } else {
                    PillSegmentLabel(title: tab.rawValue, count: count(of: tab), isSelected: isSelected)
                }
            }
            .controlSize(.small)
            switch tab {
            case .summary:
                ItemDescriptionBox(page: page)
                ItemTimelineView(entries: page.timeline, density: .full)
                ItemMergeBox(model: model, page: page)
                ItemPageComposer(model: model, page: page)

            case .timeline: ItemTimelineView(entries: page.timeline, density: .compact)

            case .files: files

            case .checks: ItemChecksList(checks: page.preview.checks?.items ?? [])
            }
        }
    }

    private func symbol(of tab: Tab) -> String {
        switch tab {
        case .summary: "text.alignleft"
        case .timeline: "clock"
        case .files: "doc"
        case .checks: "checkmark.circle"
        }
    }

    private func count(of tab: Tab) -> String? {
        switch tab {
        case .summary: nil
        case .timeline: String(page.timeline.count)
        case .files: String(page.files.count)
        case .checks: String(page.preview.checks?.items.count ?? 0)
        }
    }

    private var files: some View {
        VStack(alignment: .leading, spacing: 8) {
            FlowLayout(spacing: 8, rowSpacing: 8) {
                Text("^[\(page.files.count) changed file](inflect: true) \(Text(verbatim: "+\(page.files.reduce(0) { $0 + $1.additions })").foregroundStyle(theme.working)) \(Text(verbatim: "−\(page.files.reduce(0) { $0 + $1.deletions })").foregroundStyle(theme.closed))")
                Button("Open Diff in Review", systemImage: "plus.forwardslash.minus") { openDiff(path: nil) }
                    .buttonStyle(.berth)
                    .controlSize(.small)
            }
            .font(.callout.monospacedDigit())
            VStack(spacing: 0) {
                ForEach(page.files, id: \.path) { file in
                    Button { openDiff(path: file.path) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "doc")
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                            Text(file.path)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 4)
                            Text(verbatim: "+\(file.additions)").foregroundStyle(theme.working)
                            Text(verbatim: "−\(file.deletions)").foregroundStyle(theme.closed)
                        }
                        .font(.callout.monospacedDigit())
                        .padding(.horizontal, 12)
                        .frame(minHeight: 34)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .overlay(alignment: .bottom) { if file.path != page.files.last?.path { Divider() } }
                }
            }
            .itemBox(theme)
        }
    }

    private func openDiff(path: String?) {
        Task { model.actionNotice = await store.openPullRequestDiff(of: page, path: path) }
    }
}

extension View {
    func itemBox(_ theme: GhosttyTheme) -> some View {
        background(theme.background ?? Color(nsColor: .textBackgroundColor))
            .clipShape(.rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.foreground.opacity(0.15)))
    }
}

struct ItemChecksList: View {
    let checks: [ItemChecks.Check]
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        let sorted = checks.sorted { ($0.outcome == .failed ? 0 : $0.outcome == .running ? 1 : 2) < ($1.outcome == .failed ? 0 : $1.outcome == .running ? 1 : 2) }
        VStack(spacing: 0) {
            if sorted.isEmpty {
                Text("No checks")
                    .foregroundStyle(.secondary)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(sorted.enumerated(), id: \.offset) { index, check in
                let appearance = check.outcome.appearance(in: theme)
                HStack(spacing: 8) {
                    Image(systemName: appearance.icon)
                        .foregroundStyle(appearance.color)
                        .accessibilityHidden(true)
                    Text(check.name).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(check.duration.map { Duration.seconds($0).formatted(.units(allowed: [.minutes, .seconds], width: .narrow)) } ?? appearance.label)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .font(.callout)
                .padding(.horizontal, 12)
                .frame(minHeight: 32)
                .overlay(alignment: .bottom) { if index < sorted.count - 1 { Divider() } }
            }
        }
        .itemBox(theme)
    }
}

struct ItemMergeBox: View {
    let model: ItemPageModel
    let page: ItemPage
    @State private var confirmsMerge = false
    @State private var showsChecks = false
    @Environment(\.ghosttyTheme) private var theme
    @Environment(\.itemPageIsNarrow) private var isNarrow

    var body: some View {
        let preview = page.preview
        VStack(alignment: .leading, spacing: 0) {
            if page.isOpen {
                reviewRow
                checksRow
                if showsChecks { ItemChecksList(checks: preview.checks?.items ?? []).padding(12) }
                mergeRow
            } else {
                let merged = preview.state == .merged
                row(
                    symbol: merged ? nil : "xmark",
                    octicon: merged ? .merge : nil,
                    tint: merged ? theme.merged : theme.closed,
                    title: merged ? "Pull request successfully merged and closed" : "Closed with unmerged commits",
                    detail: merged ? "The \(preview.headRefName ?? "head") branch was merged into \(preview.baseRefName ?? "the base branch")." : "This pull request is closed."
                )
            }
        }
        .itemBox(theme)
        .id("merge")
        .confirmationDialog("Merge pull request #\(preview.number)?", isPresented: $confirmsMerge, titleVisibility: .visible) {
            ForEach(methods, id: \.self) { method in
                Button(method.title) { Task { await model.merge(method) } }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This merges \(preview.headRefName ?? "the branch") into \(preview.baseRefName ?? "the base branch") on GitHub.")
        }
    }

    private var methods: [ItemPage.MergeMethod] {
        page.mergeMethods.isEmpty ? ItemPage.MergeMethod.allCases : page.mergeMethods
    }

    private var reviewRow: some View {
        let reviewers = page.preview.reviewers
        let requested = reviewers.count(where: { $0.state == .requested })
        let (symbol, tint, title): (String, Color, String) = switch page.preview.reviewDecision {
        case .approved: ("checkmark", theme.working, "Changes approved")
        case .changesRequested: ("exclamationmark", theme.closed, "Changes requested")
        case .reviewRequired, nil: ("eye", .secondary, "Review required")
        }
        let decided = reviewers.filter { $0.state != .requested }.map { "\($0.login) \($0.state.appearance(in: theme).label.lowercased())" }
        let detail = (decided + (requested > 0 ? ["^[\(requested) review](inflect: true) pending"] : [])).joined(separator: ", ")
        return row(symbol: symbol, tint: tint, title: title, detail: detail.isEmpty ? "No reviews yet" : detail)
    }

    private var checksRow: some View {
        let checks = page.preview.checks
        let failed = checks?.failed ?? 0
        let running = checks?.running ?? 0
        let passed = checks?.passed ?? 0
        let (symbol, tint, title): (String, Color, String) = if checks?.items.isEmpty ?? true {
            ("circle.dashed", .secondary, "No checks")
        } else if failed > 0 {
            ("xmark", theme.closed, "Some checks were not successful")
        } else if running > 0 {
            ("circle.dotted", theme.needsYou, "Some checks haven’t completed yet")
        } else {
            ("checkmark", theme.working, "All checks have passed")
        }
        let parts = [failed > 0 ? "\(failed) failing" : nil, running > 0 ? "\(running) in progress" : nil, passed > 0 ? "\(passed) successful" : nil].compactMap(\.self)
        return row(symbol: symbol, tint: tint, title: title, detail: parts.joined(separator: ", ")) {
            if !(checks?.items.isEmpty ?? true) {
                Button(showsChecks ? "Hide" : "Show All") { withAnimation(.smooth(duration: 0.25)) { showsChecks.toggle() } }
                    .buttonStyle(.berth)
                    .controlSize(.small)
            }
        }
    }

    private var mergeRow: some View {
        let isBlocked = page.preview.state == .draft || page.mergeState == .conflicts || model.isSending
        let (symbol, tint): (String, Color) = switch page.mergeState {
        case .clean: ("checkmark", theme.working)
        case .conflicts: ("exclamationmark.triangle", theme.closed)
        case .blocked, .behind, .unstable, .draft, .unknown: ("lock", .secondary)
        }
        let title = page.preview.state == .draft ? "This pull request is still a draft" : page.mergeState == .clean ? "No conflicts with the base branch" : page.mergeState.summary ?? "Merge status unknown"
        return VStack(alignment: .leading, spacing: 10) {
            row(symbol: symbol, tint: tint, title: title, detail: nil, isLast: true)
            HStack(spacing: 8) {
                Button(isNarrow ? "Merge" : methods.first?.title ?? "Merge", systemImage: "arrow.triangle.merge") { confirmsMerge = true }
                    .buttonStyle(.berthPrimary(tint: theme.working.mix(with: .gray, by: 0.35)))
                    .disabled(isBlocked)
                    .help(page.mergeState.summary ?? "Merge this pull request")
                if model.isSending { ProgressView().controlSize(.small) }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
            .padding(.leading, isNarrow ? 0 : 34)
        }
    }

    private func row(symbol: String? = nil, octicon: Octicon? = nil, tint: Color, title: String, detail: String?, isLast: Bool = false) -> some View {
        row(symbol: symbol, octicon: octicon, tint: tint, title: title, detail: detail, isLast: isLast) { EmptyView() }
    }

    private func row(symbol: String? = nil, octicon: Octicon? = nil, tint: Color, title: String, detail: String?, isLast: Bool = false, @ViewBuilder accessory: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 12) {
            TimelineBadge(symbol: symbol, octicon: octicon, fill: tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.semibold)
                if let detail, !detail.isEmpty {
                    Text(LocalizedStringKey(detail))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            accessory()
        }
        .font(.callout)
        .padding(12)
        .overlay(alignment: .bottom) { if !isLast { Divider() } }
    }
}

struct TimelineBadge: View {
    var symbol: String?
    var octicon: Octicon?
    var fill: Color?
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        ZStack {
            Circle().fill(fill ?? theme.foreground.opacity(0.1))
            if let octicon {
                OcticonImage(octicon, size: 12)
            } else if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .semibold))
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(fill == nil || fill == .secondary ? Color.secondary : .white)
        .frame(width: 22, height: 22)
        .background(Circle().fill(theme.background ?? Color(nsColor: .textBackgroundColor)))
    }
}

struct ItemTimelineView: View {
    enum Density {
        case full, compact
    }

    let entries: [ItemPage.TimelineEntry]
    let density: Density
    @Environment(Store.self) private var store
    @Environment(\.ghosttyTheme) private var theme
    @Environment(\.itemPageIsNarrow) private var isNarrow

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if entries.isEmpty {
                Text("No activity yet")
                    .foregroundStyle(.secondary)
                    .padding(.leading, 36)
                    .padding(.vertical, 8)
            }
            ForEach(density == .full ? entries : entries.reversed()) { entry in
                switch (entry.kind, density) {
                case let (.comment(body), .full):
                    ItemCommentBox(author: entry.author, avatarURL: entry.avatarURL, verb: "commented", date: entry.date, text: body)
                        .padding(.vertical, 8)

                case let (.review(state, body), .full) where !body.isEmpty:
                    let appearance = state?.appearance(in: theme)
                    VStack(alignment: .leading, spacing: 0) {
                        line(entry, badge: reviewBadge(state), text: reviewText(state))
                        ItemCommentBox(author: entry.author, avatarURL: entry.avatarURL, verb: "reviewed", date: entry.date, text: body, tint: appearance?.color)
                            .padding(.leading, 36)
                            .padding(.bottom, 8)
                    }

                case let (.review(state, body), _):
                    line(entry, badge: reviewBadge(state), text: body.isEmpty ? reviewText(state) : "\(reviewText(state)): \(body)")

                case let (.comment(body), .compact):
                    line(entry, badge: TimelineBadge(symbol: "text.bubble"), text: "commented: \(body.replacing(/\s+/, with: " "))")

                case let (.commit(sha, headline), _):
                    line(entry, badge: TimelineBadge(symbol: "smallcircle.filled.circle"), text: headline, trailing: sha, showsAuthor: false)

                case let (.event(text), _):
                    line(entry, badge: badge(for: entry), text: text)
                }
            }
        }
        .background(alignment: .topLeading) {
            Rectangle()
                .fill(theme.foreground.opacity(0.13))
                .frame(width: 2)
                .frame(maxHeight: .infinity)
                .offset(x: 18)
        }
        .font(.callout)
    }

    private func reviewText(_ state: ItemPreview.Reviewer.State?) -> String {
        switch state {
        case .approved: "approved these changes"
        case .changesRequested: "requested changes"
        case .dismissed: "had a review dismissed"
        case .commented, .requested, nil: "reviewed"
        }
    }

    private func reviewBadge(_ state: ItemPreview.Reviewer.State?) -> TimelineBadge {
        switch state {
        case .approved: TimelineBadge(symbol: "checkmark", fill: theme.working)
        case .changesRequested: TimelineBadge(symbol: "exclamationmark", fill: theme.closed)
        case .commented, .requested, .dismissed, nil: TimelineBadge(symbol: "eye")
        }
    }

    private func badge(for entry: ItemPage.TimelineEntry) -> TimelineBadge {
        switch entry.event {
        case .closed: TimelineBadge(octicon: entry.reference?.isPullRequest == false ? .issueClosed : .pullRequestClosed, fill: theme.merged)
        case .reopened: TimelineBadge(octicon: .issueOpened, fill: theme.working)
        case .merged: TimelineBadge(octicon: .merge, fill: theme.merged)
        case .labeled, .unlabeled: TimelineBadge(symbol: "tag")
        case .assigned: TimelineBadge(symbol: "person")
        case .renamed: TimelineBadge(symbol: "pencil")
        case .referenced: TimelineBadge(symbol: "arrow.turn.up.right")
        case .reviewRequested, .readyForReview: TimelineBadge(symbol: "eye")
        case .convertedToDraft: TimelineBadge(octicon: .pullRequestDraft)
        case .forcePushed: TimelineBadge(octicon: .branch)
        case nil: TimelineBadge(symbol: "circle.fill")
        }
    }

    private func line(_ entry: ItemPage.TimelineEntry, badge: TimelineBadge, text: String, trailing: String? = nil, showsAuthor: Bool = true) -> some View {
        HStack(alignment: .center, spacing: 10) {
            badge
                .padding(.leading, 8)
            content(entry, text: text, showsAuthor: showsAuthor)
                .lineLimit(density == .compact ? 1 : 2)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let trailing, !isNarrow {
                Text(verbatim: trailing)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            if let date = entry.date, !isNarrow {
                Text(date.formatted(.relative(presentation: .numeric)))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private func content(_ entry: ItemPage.TimelineEntry, text: String, showsAuthor: Bool) -> some View {
        let author = Text(showsAuthor ? "\(entry.author ?? "ghost") " : "").fontWeight(.semibold).foregroundStyle(.primary)
        if let label = entry.label, let verb = entry.event == .labeled ? "added" : entry.event == .unlabeled ? "removed" : nil {
            HStack(spacing: 6) {
                Text("\(author)\(verb)").foregroundStyle(.secondary)
                ItemLabelChip(label: label)
            }
        } else if entry.event == .referenced, let reference = entry.reference {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(author)mentioned this").foregroundStyle(.secondary)
                ItemDevelopmentRow(item: reference)
            }
        } else {
            Text("\(author)\(Text(verbatim: text))").foregroundStyle(.secondary)
        }
    }
}

struct ItemPageSidebar: View {
    let page: ItemPage
    @AppStorage(ProjectsModel.enabledKey) private var projectsEnabled = false
    @Environment(Store.self) private var store
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        let preview = page.preview
        let development = development
        VStack(alignment: .leading, spacing: 0) {
            if preview.kind == .pullRequest {
                ItemSidebarSection(title: "Reviewers") {
                    if preview.reviewers.isEmpty { Text("No reviews").foregroundStyle(.secondary) }
                    ForEach(preview.reviewers.enumerated(), id: \.offset) { _, reviewer in
                        let appearance = reviewer.state.appearance(in: theme)
                        HStack(spacing: 8) {
                            ItemPreviewAvatar(login: reviewer.login, size: 20)
                            Text(reviewer.login).lineLimit(1)
                            Spacer(minLength: 4)
                            Image(systemName: appearance.icon)
                                .foregroundStyle(appearance.color)
                                .help(appearance.label)
                                .accessibilityLabel(appearance.label)
                        }
                    }
                }
            }
            ItemSidebarSection(title: "Assignees") {
                if preview.assignees.isEmpty { Text("No one assigned").foregroundStyle(.secondary) }
                ForEach(preview.assignees, id: \.self) { login in
                    HStack(spacing: 8) {
                        ItemPreviewAvatar(login: login, size: 20)
                        Text(login).lineLimit(1)
                    }
                }
            }
            ItemSidebarSection(title: "Labels") {
                if preview.labels.isEmpty { Text("None yet").foregroundStyle(.secondary) }
                FlowLayout(spacing: 6, rowSpacing: 6) {
                    ForEach(preview.labels, id: \.name) { ItemLabelChip(label: $0) }
                }
            }
            if projectsEnabled {
                ItemSidebarSection(title: "Projects") {
                    if page.projectStatuses.isEmpty { Text("None yet").foregroundStyle(.secondary) }
                    ForEach(page.projectStatuses.enumerated(), id: \.offset) { _, status in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(status.project).lineLimit(1)
                            Text(status.status ?? "No status")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 7)
                                .frame(height: 18)
                                .background(theme.foreground.opacity(0.08), in: .capsule)
                        }
                    }
                }
            }
            ItemSidebarSection(title: "Milestone") {
                Text(page.milestone ?? "No milestone")
                    .foregroundStyle(page.milestone == nil ? .secondary : .primary)
            }
            ItemSidebarSection(title: "Development") {
                if development.isEmpty {
                    Text(preview.kind == .pullRequest ? "No linked issues" : "No linked pull requests").foregroundStyle(.secondary)
                }
                ForEach(development, id: \.key) { item in
                    ItemDevelopmentRow(item: item)
                }
            }
            .itemPageProbe("development", values: development.map { "\($0.title) \($0.repository)#\($0.number)" })
        }
    }

    private var development: [ItemPreview.Related] {
        let preview = page.preview
        let berthLinked: [ItemPreview.Related] = preview.kind == .pullRequest ? [] : (store.issueLinks.links(of: IssueRef(repository: preview.repository, number: preview.number)) ?? []).map { link in
            let known = store.linkedPullRequests[link]
            return ItemPreview.Related(repository: link.repository, number: link.number, title: known?.title ?? "Pull request #\(link.number)", isPullRequest: true, state: known?.state.rawValue ?? "Open")
        }
        return ItemPreview.merging(preview.related, pullRequests: berthLinked).reduce(into: []) { items, item in
            if !items.contains(where: { $0.key == item.key }) { items.append(item) }
        }
    }
}

extension ItemPreview.Related {
    var key: String { "\(repository.lowercased())#\(number)" }
}

struct ItemDevelopmentRow: View {
    let item: ItemPreview.Related
    @State private var isHovering = false
    @Environment(Store.self) private var store
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        let state = item.state.uppercased()
        let (icon, color): (Octicon, Color) = switch (item.isPullRequest, state) {
        case (true, "MERGED"): (.merge, theme.merged)
        case (true, "CLOSED"): (.pullRequestClosed, theme.closed)
        case (true, "DRAFT"): (.pullRequestDraft, .secondary)
        case (true, _): (.pullRequest, theme.working)
        case (false, "OPEN"): (.issueOpened, theme.working)
        case (false, "NOT_PLANNED"): (.skip, .secondary)
        case (false, _): (.issueClosed, theme.merged)
        }
        Button {
            if let url = URL(string: "https://github.com/\(item.repository)/\(item.isPullRequest ? "pull" : "issues")/\(item.number)") { store.openLink(url) }
        } label: {
            HStack(alignment: .top, spacing: 8) {
                OcticonImage(icon, size: 14)
                    .foregroundStyle(color)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                    Text(verbatim: "\(item.repository)#\(item.number)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 3)
            .padding(.horizontal, 6)
            .background(theme.foreground.opacity(isHovering ? 0.06 : 0), in: .rect(cornerRadius: 6))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .onHover { isHovering = $0 }
        .accessibilityLabel("\(item.title), \(item.repository) #\(String(item.number)), \(item.state.capitalized)")
    }
}
