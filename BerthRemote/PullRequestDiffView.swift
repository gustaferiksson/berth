import SwiftUI

struct PullRequestDiffView: View {
    let key: RemoteClient.PullRequestKey
    let startingAt: String?

    @Environment(RemoteClient.self) private var client
    @AppStorage("changesWrapsLines") private var wraps = false
    @State private var expanded: Set<RemoteClient.ChangeKey> = []
    @State private var seeded = false

    var body: some View {
        Group {
            switch client.pullRequestFiles[key] {
            case let .loaded(files, total):
                content(files, total: total)

            case .failed:
                ContentUnavailableView {
                    Label("Couldn’t Load Files", systemImage: "exclamationmark.triangle")
                } description: {
                    Text("Berth couldn’t read this pull request from your Mac’s checkout.")
                } actions: {
                    Button("Try Again") { client.loadPullRequestFiles(key) }
                }

            case nil:
                ProgressView("Loading")
            }
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Files Changed")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: client.state) {
            guard client.state == .connected, client.pullRequestFiles[key] == nil else { return }

            client.loadPullRequestFiles(key)
        }
    }

    private func changeKey(_ file: RemoteChangedFile) -> RemoteClient.ChangeKey {
        RemoteClient.ChangeKey(sessionID: key.sessionID, path: file.path, source: .pullRequest(key.number))
    }

    private func content(_ files: [RemoteChangedFile], total: Int) -> some View {
        let keys = files.map(changeKey)
        let additions = files.reduce(0) { $0 + ($1.additions ?? 0) }
        let deletions = files.reduce(0) { $0 + ($1.deletions ?? 0) }

        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 12) {
                    if files.isEmpty {
                        ContentUnavailableView {
                            Label("No Files", systemImage: "checkmark.circle")
                        } description: {
                            Text("This pull request changes no files.")
                        }
                    }
                    ForEach(files) { file in
                        let key = changeKey(file)
                        FileCard(file: file, key: key, wraps: wraps, isExpanded: Binding { expanded.contains(key) } set: { if $0 { expanded.insert(key) } else { expanded.remove(key) } })
                            .id(file.path)
                    }
                    if files.count < total {
                        Button("Load \(min(RemotePullRequestDiffFeature.pageSize, total - files.count).formatted()) More Files") {
                            client.loadPullRequestFiles(key, offset: files.count)
                        }
                        .font(.footnote)
                        .padding(12)
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal)
                .padding(.bottom)
            }
            .navigationSubtitle("+\(additions.formatted()) −\(deletions.formatted()) in ^[\(total) file](inflect: true)")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    DiffOptionsMenu(wraps: $wraps, expanded: $expanded, keys: keys)
                }
            }
            .task {
                guard !seeded else { return }

                seeded = true
                let first = files.first { $0.path == startingAt } ?? files.first
                guard let first else { return }

                expanded.insert(changeKey(first))
                guard startingAt != nil else { return }

                try? await Task.sleep(for: .milliseconds(150))
                withAnimation { proxy.scrollTo(first.path, anchor: .top) }
            }
        }
    }
}

struct PullRequestCommitsView: View {
    let key: RemoteClient.PullRequestKey

    @Environment(RemoteClient.self) private var client

    var body: some View {
        List {
            switch client.pullRequestCommits[key] {
            case let .loaded(commits):
                ForEach(commits) { commit in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(commit.subject)
                            .lineLimit(3)
                        Text("\(Text(commit.sha).monospaced()) \(Text(commit.date, format: .relative(presentation: .named)))")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }

            case .failed:
                ContentUnavailableView {
                    Label("Couldn’t Load Commits", systemImage: "exclamationmark.triangle")
                } actions: {
                    Button("Try Again") { client.loadPullRequestCommits(key) }
                }

            case nil:
                ProgressView("Loading")
                    .frame(maxWidth: .infinity)
            }
        }
        .navigationTitle("Commits")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: client.state) {
            guard client.state == .connected, client.pullRequestCommits[key] == nil else { return }

            client.loadPullRequestCommits(key)
        }
    }
}
