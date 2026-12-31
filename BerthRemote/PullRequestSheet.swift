import SwiftUI

struct PullRequestSheet: View {
    let sessionID: String

    @Environment(\.dismiss) private var dismiss
    @State private var path: [PullRequestRoute]

    init(sessionID: String) {
        self.sessionID = sessionID
        let key = RemoteClient.PullRequestKey(sessionID: sessionID, number: nil)
        let initial: [PullRequestRoute] = switch UserDefaults.standard.string(forKey: "snapshotPullRequestPage") {
        case "diff": [.diff(key, startingAt: nil)]
        case "commits": [.commits(key)]
        default: []
        }
        _path = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack(path: $path) {
            PullRequestScreen(key: RemoteClient.PullRequestKey(sessionID: sessionID, number: nil))
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                            .keyboardShortcut(.cancelAction)
                    }
                }
        }
        .presentationDetents([.medium, .large])
        .presentationSizing(.page)
    }
}

enum PullRequestRoute: Hashable {
    case diff(RemoteClient.PullRequestKey, startingAt: String?)
    case commits(RemoteClient.PullRequestKey)
}

struct PullRequestScreen: View {
    let key: RemoteClient.PullRequestKey
    var url: URL?

    @Environment(RemoteClient.self) private var client
    @Environment(\.dismiss) private var dismiss
    @State private var isConfirmingUnlink = false

    var body: some View {
        let session = client.groups.lazy.flatMap(\.sessions).first { $0.id == key.sessionID }
        let number = key.number ?? session?.pullRequest?.number
        let loaded: RemotePullRequestDetail? = if case let .loaded(detail) = client.pullRequests[key] { detail } else { nil }
        let url = url ?? loaded?.url ?? session?.pullRequest?.url

        List {
            switch client.pullRequests[key] {
            case let .loaded(detail):
                PullRequestContent(detail: detail, key: key)

            case .failed:
                Section {
                    ContentUnavailableView {
                        Label("Couldn’t Load Pull Request", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text("Berth couldn’t reach GitHub for this pull request.")
                    } actions: {
                        Button("Try Again") {
                            client.loadPullRequest(key)
                        }
                        if let url = session?.pullRequest?.url, url.scheme == "https" {
                            Link("Open on GitHub", destination: url)
                        }
                    }
                }

            case nil:
                Section {
                    ProgressView("Loading")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                }
            }
            if let url, client.features.contains(RemotePullRequestUnlinkFeature.name) {
                Section {
                    Button("Unlink Pull Request", role: .destructive) { isConfirmingUnlink = true }
                        .disabled(client.state != .connected)
                        .confirmationDialog("Unlink this pull request from the session?", isPresented: $isConfirmingUnlink, titleVisibility: .visible) {
                            Button("Unlink", role: .destructive) {
                                client.unlinkPullRequest(url, from: key.sessionID)
                                dismiss()
                            }
                        } message: {
                            Text("The pull request on GitHub doesn’t change.")
                        }
                }
            }
        }
        .navigationTitle((number ?? loaded?.number).map { "Pull Request #\(String($0))" } ?? "Pull Request")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: PullRequestRoute.self) { route in
            switch route {
            case let .diff(key, startingAt): PullRequestDiffView(key: key, startingAt: startingAt)
            case let .commits(key): PullRequestCommitsView(key: key)
            }
        }
        .task(id: client.state) {
            guard client.state == .connected else { return }

            client.loadPullRequest(key)
            client.loadPullRequestFiles(key)
        }
    }
}

private struct PullRequestContent: View {
    let detail: RemotePullRequestDetail
    let key: RemoteClient.PullRequestKey
    private let sortedChecks: [RemotePullRequestCheck]

    @Environment(RemoteClient.self) private var client
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var isShowingChecks = UserDefaults.standard.bool(forKey: "snapshotPullRequestChecks")

    init(detail: RemotePullRequestDetail, key: RemoteClient.PullRequestKey) {
        self.detail = detail
        self.key = key
        sortedChecks = (detail.checkItems ?? []).sorted { PullRequestCheckRow.rank($0.outcome) < PullRequestCheckRow.rank($1.outcome) }
    }

    private static let previewFiles = 5

    var body: some View {
        let hasDiff = client.features.contains(RemotePullRequestDiffFeature.name)

        Section {
            VStack(alignment: .leading, spacing: 10) {
                Text(detail.title)
                    .font(.title3.bold())
                HStack(spacing: 8) {
                    PullRequestStatePill(state: detail.state)
                    if let author = detail.author {
                        Text("\(author) opened \(detail.createdAt.map { Text($0, format: .relative(presentation: .named)) } ?? Text(verbatim: ""))")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                if let repository = detail.repository {
                    Text("\(repository) #\(String(detail.number))")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if let head = detail.head, let base = detail.base {
                    Text("\(base) \(Text(Image(systemName: "arrow.left")).accessibilityLabel("from")) \(head)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else if let branch = detail.head ?? detail.base {
                    Text(branch)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)
        }
        if let body = detail.body?.trimmingCharacters(in: .whitespacesAndNewlines), !body.isEmpty {
            Section("Description") {
                PullRequestDescription(text: body)
            }
        }
        Section {
            if let checks = detail.checks {
                if !sortedChecks.isEmpty {
                    DisclosureGroup(isExpanded: $isShowingChecks) {
                        ForEach(sortedChecks, id: \.name) { PullRequestCheckRow(check: $0) }
                    } label: {
                        checksLabel(checks)
                    }
                } else {
                    checksLabel(checks)
                }
            }
            if let decision = detail.reviewDecision {
                LabeledContent("Review") {
                    Text(Self.reviewTitle(decision))
                        .foregroundStyle(decision == "APPROVED" ? .green : decision == "CHANGES_REQUESTED" ? .red : .secondary)
                }
            }
            ForEach(detail.reviewers ?? [], id: \.login) { reviewer in
                LabeledContent {
                    Text(Self.reviewerTitle(reviewer.state))
                        .foregroundStyle(Self.reviewerColor(reviewer.state))
                } label: {
                    Label(reviewer.login, systemImage: "person.crop.circle")
                }
            }
            if let threads = detail.unresolvedThreads {
                LabeledContent("Open Threads", value: threads.formatted())
            }
            if hasDiff, let commits = detail.commits {
                NavigationLink(value: PullRequestRoute.commits(key)) {
                    LabeledContent("Commits", value: commits.formatted())
                }
            }
        }
        if hasDiff {
            filesSection
        } else if let additions = detail.additions, let deletions = detail.deletions {
            Section("Changes") {
                LabeledContent("Lines") {
                    Text("\(Text("+\(additions.formatted())").foregroundStyle(.green)) \(Text("−\(deletions.formatted())").foregroundStyle(.red))")
                        .monospacedDigit()
                }
                if let files = detail.changedFiles {
                    LabeledContent("Files", value: files.formatted())
                }
                if let commits = detail.commits {
                    LabeledContent("Commits", value: commits.formatted())
                }
            }
        }
        if detail.url.scheme == "https" {
            Section {
                Link(destination: detail.url) {
                    Label("Open on GitHub", systemImage: "arrow.up.right.square")
                }
            }
        }
    }

    @ViewBuilder private var filesSection: some View {
        let loaded: [RemoteChangedFile] = if case let .loaded(files, _) = client.pullRequestFiles[key] { files } else { [] }
        let isAccessibility = dynamicTypeSize.isAccessibilitySize
        let layout = isAccessibility ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))

        Section("Files Changed") {
            ForEach(loaded.prefix(Self.previewFiles)) { file in
                NavigationLink(value: PullRequestRoute.diff(key, startingAt: file.path)) {
                    HStack(spacing: 8) {
                        Image(systemName: ChangeStatus.symbol(file.status))
                            .foregroundStyle(ChangeStatus.color(file.status))
                            .accessibilityLabel(ChangeStatus.title(file.status))
                        layout {
                            Text(file.path)
                                .font(.footnote)
                                .lineLimit(isAccessibility ? nil : 1)
                                .truncationMode(.middle)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if let additions = file.additions, let deletions = file.deletions {
                                Text("\(Text("+\(additions.formatted())").foregroundStyle(.green)) \(Text("−\(deletions.formatted())").foregroundStyle(.red))")
                                    .font(.footnote)
                                    .monospacedDigit()
                                    .accessibilityLabel("\(additions) added, \(deletions) removed")
                            }
                        }
                    }
                }
            }
            NavigationLink(value: PullRequestRoute.diff(key, startingAt: nil)) {
                LabeledContent {
                    if let additions = detail.additions, let deletions = detail.deletions {
                        Text("\(Text("+\(additions.formatted())").foregroundStyle(.green)) \(Text("−\(deletions.formatted())").foregroundStyle(.red))")
                            .monospacedDigit()
                            .accessibilityLabel("\(additions) added, \(deletions) removed")
                    }
                } label: {
                    Label {
                        detail.changedFiles.map { Text("View Diff of ^[\($0) File](inflect: true)") } ?? Text("View Diff")
                    } icon: {
                        Image(systemName: "plus.forwardslash.minus")
                    }
                }
            }
        }
    }

    private func checksLabel(_ checks: String) -> some View {
        LabeledContent("Checks") {
            Text("\(Text(Image(systemName: ChecksStyle.symbol(checks))).accessibilityLabel(ChecksStyle.title(checks))) \(checksSummary)")
                .foregroundStyle(ChecksStyle.color(checks))
        }
    }

    private var checksSummary: String {
        let counts = [("passed", detail.checksPassed), ("failed", detail.checksFailed), ("running", detail.checksRunning)]
            .compactMap { name, count in count.flatMap { $0 > 0 ? "\($0) \(name)" : nil } }
        return counts.isEmpty ? ChecksStyle.title(detail.checks ?? "") : counts.joined(separator: ", ")
    }

    private static func reviewTitle(_ decision: String) -> String {
        switch decision {
        case "APPROVED": "Approved"
        case "CHANGES_REQUESTED": "Changes Requested"
        case "REVIEW_REQUIRED": "Review Required"
        default: decision.capitalized
        }
    }

    private static func reviewerTitle(_ state: String) -> String {
        switch state {
        case "APPROVED": "Approved"
        case "CHANGES_REQUESTED": "Requested Changes"
        case "COMMENTED": "Commented"
        case "DISMISSED": "Dismissed"
        default: "Review Requested"
        }
    }

    private static func reviewerColor(_ state: String) -> Color {
        state == "APPROVED" ? .green : state == "CHANGES_REQUESTED" ? .red : .secondary
    }
}

private struct PullRequestDescription: View {
    let text: String

    @State private var isExpanded = false

    private var isLong: Bool { text.count > 240 || text.count(where: { $0 == "\n" }) > 4 }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            MarkdownText(text: text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxHeight: isExpanded || !isLong ? nil : 96, alignment: .top)
                .clipped()
                .mask {
                    LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: isExpanded || !isLong ? 1 : 0.6), .init(color: isExpanded || !isLong ? .black : .clear, location: 1)], startPoint: .top, endPoint: .bottom)
                }
            if isLong {
                Button(isExpanded ? "Show Less" : "Show More") {
                    withAnimation(.smooth(duration: 0.2)) { isExpanded.toggle() }
                }
                .font(.footnote.weight(.medium))
            }
        }
        .padding(.vertical, 4)
    }
}

private struct PullRequestCheckRow: View {
    let check: RemotePullRequestCheck

    static func rank(_ outcome: String) -> Int {
        outcome == "failed" ? 0 : outcome == "running" ? 1 : outcome == "passed" ? 2 : 3
    }

    var body: some View {
        let duration = check.seconds.map { Duration.seconds($0).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow)) }

        HStack(spacing: 8) {
            Image(systemName: check.outcome == "skipped" ? "minus.circle.fill" : ChecksStyle.symbol(check.outcome))
                .foregroundStyle(check.outcome == "skipped" ? .secondary : ChecksStyle.color(check.outcome))
                .accessibilityHidden(true)
            Text(check.name)
                .font(.subheadline)
                .lineLimit(2)
            Spacer(minLength: 4)
            if let duration {
                Text(duration)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(check.name), \(check.outcome)\(duration.map { ", \($0)" } ?? "")")
    }
}

struct PullRequestStatePill: View {
    let state: String

    @ScaledMetric(relativeTo: .footnote) private var iconSize = 14.0

    var body: some View {
        let color: Color = state == "Open" ? .green : state == "Merged" ? .purple : state == "Closed" ? .red : .gray
        HStack(spacing: 4) {
            OcticonImage(Octicon(pullRequestState: state), size: iconSize)
            Text(state)
        }
        .lineLimit(1)
        .fixedSize()
        .font(.footnote.bold())
        .foregroundStyle(color)
        .padding(.horizontal, 10)
        .padding(.vertical, 3)
        .background(color.opacity(0.15), in: PillKind.pullRequest.shape)
    }
}

extension Octicon {
    init(pullRequestState: String) {
        switch pullRequestState {
        case "Draft": self = .pullRequestDraft
        case "Merged": self = .merge
        case "Closed": self = .pullRequestClosed
        default: self = .pullRequest
        }
    }
}

enum ChecksStyle {
    static func symbol(_ state: String) -> String {
        state == "passed" ? "checkmark.circle.fill" : state == "failed" ? "xmark.circle.fill" : "clock.fill"
    }

    static func color(_ state: String) -> Color {
        state == "passed" ? .green : state == "failed" ? .red : .orange
    }

    static func title(_ state: String) -> String {
        state == "passed" ? "Checks passed" : state == "failed" ? "Checks failed" : "Checks running"
    }
}
