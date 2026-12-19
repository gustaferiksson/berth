import Foundation

public enum LiveLine: Equatable, Sendable {
    case doing(String)
    case waitsFor(String)

    public init?(live: LiveSession, entries: [RemoteEntry]) {
        let step = LiveStep(entries: entries)
        switch live.activity {
        case .working:
            guard let phrase = step.phrase else { return nil }

            self = .doing(phrase)

        case let .needsInput(reason):
            self = .waitsFor(Self.request(reason, call: step.openCall))

        case .shell, .idle:
            return nil
        }
    }

    public static func request(_ waitingFor: String?, call: RemoteEntry?) -> String {
        let approval = PendingApproval.resolve(waitingFor: waitingFor, call: call.map { ToolCall(use: $0, result: nil) })
        if case let .question(question, _) = approval { return question }
        if case let .questions(questions) = approval, let first = questions.first { return first.text }
        if case .plan = approval { return "Wants approval for a plan" }
        if case let .permission(tool, target, _, _) = approval {
            let kind = ToolKind(name: tool)
            if kind == .command { return "Wants to run \(target.split(whereSeparator: \.isNewline).first ?? "")" }
            if kind == .edit { return "Wants to edit \(URL(filePath: target).lastPathComponent)" }
            return "Wants to use \(tool)"
        }
        if waitingFor == WaitingReason.permissionPrompt { return "Waiting for permission" }
        if let waitingFor, WaitingReason.inputNeeded.contains(waitingFor) { return "Waiting for your answer" }
        guard let waitingFor, let first = waitingFor.first else { return "Needs you" }

        return first.uppercased() + waitingFor.dropFirst()
    }
}
