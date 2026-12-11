@testable import BerthCore
import Foundation
import Testing

struct TaskFormationBenchmarkTests {
    private static let repositories = (0..<12).map { "acme/repo-\($0)" }

    private static let sessions = (0..<500).map { index in
        let repository = repositories[index % repositories.count]
        let pullRequests = index.isMultiple(of: 5) ? [] : [PullRequestLink(repository: repository, number: index / 3)]
        let issues = index.isMultiple(of: 4) ? [IssueRef(repository: repositories[(index / 8) % repositories.count], number: index / 8)] : []
        let linked = index.isMultiple(of: 9) ? [PullRequestLink(repository: repositories[(index + 1) % repositories.count], number: 4000 + index / 9)] : []
        return TaskSession(
            id: "session-\(index)",
            lastPrompt: Date(timeIntervalSince1970: 1_800_000_000 - Double(index * 60)),
            repository: repository,
            repositories: [repository],
            typedIssues: issues,
            pullRequests: pullRequests,
            issuePullRequests: linked,
            branches: ["work/topic-\(index / 6)"]
        )
    }

    private static let stored = TaskState(
        tasks: stride(from: 0, to: 480, by: 4).map { start in
            StoredTask(
                id: "task:\(start)",
                name: start.isMultiple(of: 3) ? "Task \(start)" : nil,
                origin: start.isMultiple(of: 8) ? .local : .auto,
                sessionIDs: (start..<start + 2).map { "session-\($0)" },
                excluded: start.isMultiple(of: 12) ? ["session-\(start + 3)"] : []
            )
        },
        dismissed: ["pr:acme/repo-1#7", "issue:acme/repo-2#2"]
    )

    private func form(_ state: TaskState) -> TaskFormationMemo.Result {
        var next = 0
        return TaskFormation.form(state, sessions: Self.sessions) {
            next += 1
            return "task:formed-\(next)"
        }
    }

    @Test func formsFiveHundredSessionsAndReachesAFixedPoint() {
        let durations = (0..<7).map { _ in ContinuousClock().measure { _ = form(Self.stored) } }
        let median = durations.sorted()[durations.count / 2]
        print("TaskFormation 500 sessions median \(median / .microseconds(1)) µs")

        let first = form(Self.stored)
        #expect(form(first.state).state == first.state)
    }
}
