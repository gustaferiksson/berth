import Foundation

extension AntigravityTranscript {
    private static let userInputKey = Data(#""type":"USER_INPUT""#.utf8)
    private static let pullKey = Data("/pull/".utf8)
    private static let commandKey = Data("gh pr".utf8)
    private static let taskKeys = ["background task with task id", "Task id ", #""schedule""#].map { Data($0.utf8) }

    private static func lines(in url: URL, from offset: Int, containingAny keys: [Data]) -> (lines: [Data], end: Int) {
        let newline = UInt8(ascii: "\n")
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), offset < data.count, let last = data.lastIndex(of: newline), last >= offset else { return ([], offset) }

        ScanStats.record(bytesRead: last + 1 - offset)
        let matching = data[offset...last].split(separator: newline).filter { line in keys.contains { line.range(of: $0) != nil } }
        return (matching.map { Data($0) }, last + 1)
    }

    func references(from offset: Int) -> (pullRequests: [PullRequestLink], issueRefs: [IssueRef], issueNumbers: [Int], referenced: [PullRequestLink], end: Int) {
        let decoder = JSONDecoder()
        let (lines, end) = Self.lines(in: url, from: offset, containingAny: [Self.userInputKey, Self.pullKey, Self.commandKey])
        var pullRequests: [PullRequestLink] = []
        var issueRefs: [IssueRef] = []
        var issueNumbers: [Int] = []
        var referenced: [PullRequestLink] = []
        for step in lines.compactMap({ try? decoder.decode(Step.self, from: $0) }) {
            if step.type == "USER_INPUT", let prompt = step.prompt {
                issueRefs += IssueRef.typed(in: prompt).filter { !issueRefs.contains($0) }
                issueNumbers += IssueRef.shortNumbers(in: prompt).filter { !issueNumbers.contains($0) }
            }
            let commands = (step.toolCalls ?? []).flatMap { $0.args?.strings.values.map(\.self) ?? [] }.joined(separator: "\n")
            referenced += PullRequestCommand.links(in: commands).filter { !referenced.contains($0) }
            guard step.type == "GENERIC", step.content?.contains("Command exited with code 0.") == true else { continue }

            for text in step.result.text.components(separatedBy: "\n") {
                let parts = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "/", omittingEmptySubsequences: false)
                guard parts.count == 7, parts[0] == "https:", parts[1].isEmpty, parts[2] == "github.com", parts[5] == "pull", let number = Int(parts[6]),
                      (parts[3] + parts[4]).allSatisfy({ $0.isLetter || $0.isNumber || "_.-".contains($0) })
                else { continue }

                let link = PullRequestLink(repository: "\(parts[3])/\(parts[4])", number: number)
                if !pullRequests.contains(link) { pullRequests.append(link) }
            }
        }
        return (pullRequests, issueRefs, issueNumbers, referenced, end)
    }

    static func tasks(root _: URL, session: URL) -> [RemoteTask] {
        let decoder = JSONDecoder()
        let dateFormat = Date.ISO8601FormatStyle()
        let steps = lines(in: session, from: 0, containingAny: taskKeys).lines.compactMap { try? decoder.decode(Step.self, from: $0) }
        let timers = Set(steps.flatMap { step -> [Int] in
            guard step.type == "PLANNER_RESPONSE", let index = step.index, let calls = step.toolCalls, index <= Int.max - calls.count else { return [] }

            return calls.indices.filter { calls[$0].name == "schedule" }.map { index + 1 + $0 }
        })
        let ended = steps.filter { $0.type == "SYSTEM_MESSAGE" }.compactMap(\.content)
        return steps.compactMap { step -> RemoteTask? in
            guard step.type == "GENERIC", step.status == "RUNNING", let index = step.index, !timers.contains(index), let content = step.content,
                  let id = content.firstMatch(of: /background task with task id: (\S+)/)?.1,
                  !ended.contains(where: { $0.contains("Task id \"\(id)\" ") })
            else { return nil }

            let description = content.firstMatch(of: /Task Description: ([^\n]*)/).map { String($0.1) } ?? "Background command"
            return RemoteTask(
                id: String(id), kind: RemoteTask.shell, title: String(description.prefix(TranscriptTail.maxDetail)),
                started: step.createdAt.flatMap { try? dateFormat.parse($0) } ?? .now,
                command: String(description.prefix(TranscriptTail.maxText)), toolUseID: "step-\(index)"
            )
        }
    }
}
