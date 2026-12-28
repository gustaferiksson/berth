import Foundation

public struct ControlTurn: Codable, Equatable, Sendable {
    public let prompt: String?
    public let reply: String

    public init(prompt: String?, reply: String) {
        self.prompt = prompt
        self.reply = reply
    }
}

public extension LiveSession {
    var controlState: String {
        switch activity {
        case .working: "working"
        case let .needsInput(reason): "waiting:" + (reason ?? "input")
        case .shell, .idle: "idle"
        }
    }
}

public enum ControlSessionRead {
    public static func turns(from entries: [RemoteEntry], last count: Int) -> [ControlTurn] {
        let turns = Turn.turns(from: entries)
            .filter { !$0.isCompaction && $0.prompt?.name != "bash" && $0.prompt?.name != "slash" }
            .suffix(max(count, 1))
        return turns.map { turn in
            let replies = turn.parts.compactMap { part -> String? in
                guard case let .reply(entry) = part else { return nil }

                return entry.text
            }
            return ControlTurn(prompt: turn.prompt?.text, reply: replies.joined(separator: "\n\n"))
        }
    }

    public static func text(of turns: [ControlTurn], pending: String?, state: String) -> String {
        let body = turns.count == 1 ? turns[0].reply : turns.map { turn in ["> " + (turn.prompt ?? ""), turn.reply].joined(separator: "\n\n") }.joined(separator: "\n\n")
        let note = if let pending { "[\(state)] \(pending)" } else if state == "working" { "[working] the reply may be incomplete" } else { nil as String? }
        return [body, note].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    public static func describe(_ approval: PendingApproval, waitingFor: String?) -> String {
        switch approval {
        case let .permission(tool, target, detail, _):
            ["Approve \(tool): \(target)", detail].compactMap(\.self).joined(separator: "\n")

        case let .question(question, options, _):
            ([question] + options.map { "- " + $0.label }).joined(separator: "\n")

        case let .questions(questions):
            questions.map { question in ([question.text] + question.options.map { "- " + $0.label }).joined(separator: "\n") }.joined(separator: "\n\n")

        case let .plan(plan):
            "Approve this plan: " + plan

        case .loading, .unrepresentable:
            waitingFor ?? "waiting for an answer"
        }
    }
}
