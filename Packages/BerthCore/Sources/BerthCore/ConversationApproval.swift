import Foundation

public enum PendingApproval: Codable, Equatable, Sendable {
    public struct Option: Codable, Equatable, Sendable {
        public let label: String
        public let detail: String?
    }

    public struct Edit: Codable, Equatable, Sendable {
        public let old: String
        public let new: String
    }

    case permission(tool: String, target: String, detail: String?, edit: Edit?)
    case question(String, [Option], takesText: Bool = true)
    case questions([RemoteQuestion])
    case plan(String)
    case loading
    case unrepresentable(reason: String)

    public var remoteCall: RemoteEntry? {
        if case let .permission(tool, target, detail, _) = self {
            return RemoteEntry(id: "pending-approval", kind: .toolUse, text: target, name: tool, command: target, detail: detail)
        }
        if case let .question(question, options, takesText) = self {
            struct Question: Encodable {
                struct Choice: Encodable {
                    let label: String
                    let description: String?
                }

                let question: String
                let options: [Choice]
                let takesText: Bool?
            }

            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let choices = options.map { Question.Choice(label: $0.label, description: $0.detail) }
            guard let data = try? encoder.encode(["questions": [Question(question: question, options: choices, takesText: takesText ? nil : false)]]) else { return nil }

            return RemoteEntry(id: "pending-approval", kind: .toolUse, text: String(decoding: data, as: UTF8.self), name: "AskUserQuestion")
        }
        return nil
    }

    public static func resolve(waitingFor: String?, call: ToolCall?) -> Self {
        guard let waitingFor, waitingFor == WaitingReason.permissionPrompt || WaitingReason.inputNeeded.contains(waitingFor) else { return .unrepresentable(reason: "waitingFor \(waitingFor ?? "none")") }
        guard let call, waitingFor != WaitingReason.startQuestion else { return .loading }

        let name = call.use.name ?? ""
        guard WaitingReason.isAnswerable(waitingFor, tool: name) else { return .unrepresentable(reason: "waitingFor \(waitingFor) for \(name)") }

        let input = (try? JSONSerialization.jsonObject(with: Data(call.use.text.utf8))) as? [String: Any]
        if name == "AskUserQuestion" {
            guard let questions = RemoteQuestion.parse(input) else {
                let optionCounts = (input?["questions"] as? [[String: Any]] ?? []).map { ($0["options"] as? [Any])?.count ?? 0 }
                return .unrepresentable(reason: "AskUserQuestion questions \(optionCounts.count) options \(optionCounts)")
            }
            guard questions.count == 1, !questions[0].isMultiSelect, questions[0].options.allSatisfy({ $0.preview == nil }) else { return .questions(questions) }

            return .question(questions[0].text, questions[0].options.map { Option(label: $0.label, detail: $0.detail) })
        }
        if name == "ExitPlanMode" {
            return (input?["plan"] as? String).map(Self.plan) ?? .unrepresentable(reason: "ExitPlanMode without a plan")
        }
        guard let target = call.use.command ?? call.use.filePath ?? input?["url"] as? String ?? (call.use.text.isEmpty ? nil : call.use.text) else { return .unrepresentable(reason: "\(name) without a target") }

        let edit = call.use.newText.map { Edit(old: call.use.oldText ?? "", new: $0) }
        return .permission(tool: name, target: target, detail: call.use.detail.flatMap { $0.isEmpty ? nil : $0 }, edit: edit)
    }
}

public enum ConversationFallback {
    public static let startGrace: TimeInterval = 10
    public static let detailGrace: TimeInterval = 4

    public static func terminalReason(live: LiveSession?, approval: PendingApproval?, tabAge: TimeInterval, detailObservedAt: Date?, now: Date) -> String? {
        guard let live else { return tabAge > startGrace ? "no live session after \(Int(startGrace)) s" : nil }
        guard live.status == "waiting" else { return nil }

        if case let .unrepresentable(reason)? = approval { return reason }
        guard approval == .loading, let detailObservedAt, now.timeIntervalSince(detailObservedAt) >= detailGrace else { return nil }

        return "tool call still loading after \(Int(detailGrace)) s"
    }

    public static func canLeaveTerminal(live: LiveSession?) -> Bool {
        guard let live else { return false }

        return live.status != "waiting"
    }
}
