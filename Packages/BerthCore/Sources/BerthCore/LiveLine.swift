import Foundation

public extension RecentEntries {
    mutating func liveLine(for live: LiveSession, using harness: Harness) -> LiveLine? {
        switch live.activity {
        case .working:
            read(using: harness)
            return LiveStep(entries: entries).phrase.map(LiveLine.doing)

        case let .needsInput(reason):
            if let readApproval = harness.readApproval, reason != WaitingReason.startQuestion {
                return .waitsFor(LiveLine.request(reason, approval: readApproval(url)))
            }

            read(using: harness)
            let call = LiveStep(entries: entries).openCall.map { ToolCall(use: $0, result: nil) }
            return .waitsFor(LiveLine.request(reason, approval: .resolve(waitingFor: reason, call: call)))

        case .shell, .idle:
            return nil
        }
    }
}

public enum LiveLine: Codable, Equatable, Sendable {
    case doing(String)
    case waitsFor(String)

    public static func request(_ waitingFor: String?, approval: PendingApproval? = nil) -> String {
        if case let .question(question, _, _) = approval { return question }
        if case let .questions(questions) = approval, let first = questions.first { return first.text }
        if case .plan = approval { return "Wants approval for a plan" }
        if case let .permission(tool, target, _, _) = approval {
            let kind = ToolKind(name: tool)
            if kind == .command { return "Wants to run \(target.split(whereSeparator: \.isNewline).first ?? "")" }
            if tool == "apply_patch" {
                guard let path = CodexTranscript.patchPath(in: target) else { return "Wants to apply a patch" }

                return "Wants to edit \(URL(filePath: path).lastPathComponent)"
            }
            if kind == .read { return "Wants to read \(URL(filePath: target).lastPathComponent)" }
            if kind == .edit { return "Wants to edit \(URL(filePath: target).lastPathComponent)" }
            return "Wants to use \(tool)"
        }
        if waitingFor == WaitingReason.permissionPrompt { return "Waiting for permission" }
        if let waitingFor, WaitingReason.inputNeeded.contains(waitingFor) { return "Waiting for your answer" }
        guard let waitingFor, let first = waitingFor.first else { return "Needs you" }

        return first.uppercased() + waitingFor.dropFirst()
    }
}
