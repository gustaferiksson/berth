import BerthCore
import SwiftUI

struct ReviewJump: Identifiable {
    let anchor: String
    let title: String
    let count: Int?
    let isExpanded: Binding<Bool>

    var id: String { anchor }
}

struct ReviewJumpMenu: View {
    let jumps: [ReviewJump]
    let current: String?
    let jump: (ReviewJump) -> Void

    var body: some View {
        Menu("Jump to Section", systemImage: "list.bullet.rectangle") {
            ForEach(jumps) { section in
                Toggle(isOn: Binding(get: { section.anchor == current }, set: { _ in jump(section) })) {
                    Text(section.count.map { "\(section.title) · \($0)" } ?? section.title)
                }
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(width: 22, height: 24)
        .help("Jump to Section (⌥↑ ⌥↓)")
    }
}

extension ReviewFileList {
    var jumps: [ReviewJump] {
        let isSingleSource = !isStacked || shownRepo != nil
        let extra = extras.first { $0.repository.root == shownRepo }
        let target = extra?.model ?? model
        let root = extra?.repository.root
        let pullRequestCount = sessionPullRequests(in: model.changes).reduce(0) { $0 + $1.entries.count }
        let pullRequests = pullRequestCount > 0 && (isSingleSource || !store.shownReviewPullRequests[sessionID, default: [:]].isEmpty)
            ? ReviewJump(anchor: "jump:pullRequests", title: "Session pull requests", count: pullRequestCount, isExpanded: expansion(of: "otherPullRequests", defaultExpanded: false)) : nil
        let edited = shownRepo == nil && sessionFilesModel != nil && !sessionFiles.isEmpty
            ? ReviewJump(anchor: "jump:sessionFiles", title: "Edited by Session", count: sessionFiles.count, isExpanded: expansion(of: "sessionFiles")) : nil
        let ownCommits = model.changes == nil ? [] : [
            ReviewJump(anchor: "jump:commits", title: "Commits", count: branchCommits.isEmpty ? nil : branchCommits.count, isExpanded: expansion(of: "commits", defaultExpanded: false)),
            ReviewJump(anchor: "jump:files", title: "Files", count: nil, isExpanded: expansion(of: "files", defaultExpanded: false)),
        ]
        guard isSingleSource else {
            let repositories = ([(ownRoot, URL(filePath: ownRoot).lastPathComponent, model)] + extras.map { ($0.repository.root, $0.repository.name, $0.model) }).map { root, name, model in
                ReviewJump(anchor: root == ownRoot ? "jump:repo:" + root : root, title: name, count: model.changes.map { $0.uncommitted.count + $0.committed.count }, isExpanded: repositoryExpansion(root))
            }
            return [pullRequests].compactMap(\.self) + repositories.prefix(1) + ownCommits + repositories.dropFirst() + [edited].compactMap(\.self)
        }

        let detail = store.shownReviewPullRequest(for: target, sessionID: sessionID, root: root, branchOnly: !isStacked)?.pullRequest.flatMap { target.pullRequestDetails[$0.number] }
        let threads = detail.flatMap { detail in
            detail.threads.isEmpty ? nil : ReviewJump(anchor: "reviewThreads:" + (root ?? ownRoot), title: "Review Threads", count: detail.threads.count, isExpanded: expansion(of: "reviewThreads", defaultExpanded: isStacked || detail.unresolvedThreads > 0))
        }
        let uncommitted = target.changes.flatMap { changes in
            changes.uncommitted.isEmpty ? nil : ReviewJump(anchor: "jump:uncommitted", title: "Uncommitted", count: changes.uncommitted.count, isExpanded: expansion(of: "uncommitted", root: shownRepo))
        }
        let committed = target.changes.flatMap { changes in
            changes.committed.isEmpty ? nil : ReviewJump(anchor: "jump:committed", title: "Committed", count: changes.committed.count, isExpanded: expansion(of: "committed", root: shownRepo))
        }
        return [pullRequests, threads, uncommitted, committed].compactMap(\.self) + (extra == nil ? ownCommits : []) + [edited].compactMap(\.self)
    }

    func jump(to section: ReviewJump) {
        model.jumpedSection = section.anchor
        section.isExpanded.wrappedValue = true
        model.sectionScroll = section.anchor
    }

    func jumpSection(_ offset: Int) -> KeyPress.Result {
        let jumps = jumps
        guard jumps.count > 4, !isFiltering else { return .ignored }

        let current = jumps.firstIndex { $0.anchor == model.jumpedSection }
        jump(to: jumps[min(max((current ?? (offset > 0 ? -1 : jumps.count)) + offset, 0), jumps.count - 1)])
        return .handled
    }
}
