import BerthCore
import BerthUI
import Foundation

#if DEBUG
enum SnapshotPullRequests {
    static let persists: Bool = {
        guard UserDefaults.standard.bool(forKey: "snapshotSessionPullRequestLinks") else { return false }
        guard ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil, Bundle.main.bundleIdentifier != "dev.gustaf.berth" else {
            FileHandle.standardError.write(Data("snapshot: -snapshotSessionPullRequestLinks needs CFFIXED_USER_HOME and a copy of Berth.app with another bundle identifier, because CFFIXED_USER_HOME does not move UserDefaults\n".utf8))
            exit(1)
        }

        return true
    }()

    static func merged(in repository: String) -> [PullRequestLink: PullRequest] {
        let count = max(UserDefaults.standard.integer(forKey: "snapshotMergedPullRequests"), 0)
        return Dictionary(uniqueKeysWithValues: (0..<count).map { index in
            let number = 4810 + index
            return (PullRequestLink(repository: repository, number: number), PullRequest(number: number, url: URL(string: "https://github.com/\(repository)/pull/\(number)")!, title: "Settlement export step \(index + 1)", state: .merged, headRefName: "feature/settlement-step-\(index + 1)", closedAt: Date.now.addingTimeInterval(-Double(index + 1) * 24 * 3600)))
        })
    }

    static func many(in repository: String) -> [PullRequestLink: PullRequest] {
        let count = max(UserDefaults.standard.integer(forKey: "snapshotManyPullRequests"), 0)
        let hoursAgo = [0, 0, 0, 1, 4, 8, 26, 30, 50, 60, 72, 84, 96, 108, 120, 132, 144] + (0..<count).map { 200 + $0 * 37 }
        return Dictionary(uniqueKeysWithValues: (0..<count).map { index in
            let number = 2000 + index
            let state: PullRequestState = index < 2 ? .open : index == 2 ? .draft : index % 11 == 7 ? .closed : .merged
            let closedAt = state == .open || state == .draft ? nil : Date.now.addingTimeInterval(-Double(hoursAgo[index]) * 3600)
            return (PullRequestLink(repository: repository, number: number), PullRequest(number: number, url: URL(string: "https://github.com/\(repository)/pull/\(number)")!, title: "Settlement export batch \(index + 1)", state: state, headRefName: "feature/settlement-batch-\(index + 1)", closedAt: closedAt))
        })
    }
}

extension SnapshotPullRequests {
    static func openFile(_ path: String, of entry: ReviewPullRequest, in model: ReviewModel) async {
        let head = UserDefaults.standard.string(forKey: "snapshotReviewPullRequestHead") ?? String(repeating: "1", count: 40)
        let file = ReviewFile(path: path, oldPath: nil, status: .modified, additions: nil, deletions: nil)
        await model.openPullRequestFile(file, of: entry, compare: .range(base: head, head: head))
        let active = Store.shared.reviewModel ?? model
        while let document = active.selectedDocument, active.contents[document] == nil { try? await Task.sleep(for: .milliseconds(100)) }
        let document = active.selectedDocument
        print("PR file opened in root \(active.changes?.root ?? "-"), path \(document?.path ?? "-"), PR #\(document?.pullRequestNumber ?? 0), drift \(document?.pullRequestOrigin?.drift ?? "none"), read only \(document.map(active.isReadOnly) ?? true), editor \(active.editors[path] != nil)")
        let numbers = (UserDefaults.standard.string(forKey: "snapshotReviewPullRequestDefinition") ?? "").split(separator: ":").compactMap { Int($0) }
        let text: String? = if let document, case let .text(shown)? = active.contents[document]?.modified { shown } else { active.workingText(path) }
        if numbers.count == 2, let text {
            var location: LanguageServerLocation?
            let language = document.flatMap { active.language(for: $0) }
            for _ in 0..<30 where location == nil {
                location = await language?.definition(path, text: text, at: LanguageServerPosition(line: numbers[0] - 1, character: numbers[1] - 1))
                if location == nil { try? await Task.sleep(for: .seconds(1)) }
            }
            print("PR file language root \(language?.root ?? "-")")
            print("PR file definition at \(numbers[0]):\(numbers[1]) resolves to \(location.map { "\($0.url.path) at \($0.range.start.line + 1):\($0.range.start.character + 1)" } ?? "nothing")")
            if let location {
                let origin = LanguageServerPosition(line: numbers[0] - 1, character: numbers[1] - 1)
                active.goToDefinition(location, from: LanguageServerRange(start: origin, end: origin))
                print("PR file definition opened \(Snapshot.describe(active))")
            }
        }
    }
}

#endif

extension Snapshot {
    static var fixturePreparingPullRequests: [PullRequestLink] {
        #if DEBUG
        UserDefaults.standard.string(forKey: "snapshotPreparingPullRequest").flatMap(Int.init).map { [PullRequestLink(repository: "acme/billing", number: $0)] } ?? []
        #else
        []
        #endif
    }
}
