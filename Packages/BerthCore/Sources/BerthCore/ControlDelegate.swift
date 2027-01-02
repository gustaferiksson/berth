import Foundation

public enum DelegateStatus: String, Codable, Sendable {
    case starting, working, waiting, idle, failed, cancelled, takenOver

    public init(sessionState state: String) {
        if state.hasPrefix("waiting") {
            self = .waiting
        } else if let known = Self(rawValue: state), known != .cancelled, known != .takenOver {
            self = known
        } else {
            self = .failed
        }
    }

    public var isSettled: Bool { self != .starting && self != .working }

    public var isRunning: Bool { self == .starting || self == .working || self == .waiting }

    public var label: String {
        switch self {
        case .starting: "Starting"
        case .working: "Working"
        case .waiting: "Waiting"
        case .idle: "Done"
        case .failed: "Failed"
        case .cancelled: "Cancelled"
        case .takenOver: "Taken Over"
        }
    }
}

public struct DelegateRefusal: Error, Equatable {
    public let message: String
}

public enum DelegatePermission {
    public static func startsInPlan(parentMode: String?, child: Agent) throws(DelegateRefusal) -> Bool {
        guard parentMode == "plan" else { return false }
        guard child != .codex else { throw DelegateRefusal(message: "Codex can't start in plan mode, so it wasn't started. Switch this session out of plan mode or pick another harness.") }

        return true
    }
}

public struct ControlDelegateOptions: Codable, Equatable, Sendable {
    public var model: String?
    public var effort: String?
    public var title: String?
    public var isolation: String?
    public var permission: String?
    public var waits: Bool?

    public init(model: String? = nil, effort: String? = nil, title: String? = nil, isolation: String? = nil, permission: String? = nil, waits: Bool? = nil) {
        self.model = model
        self.effort = effort
        self.title = title
        self.isolation = isolation
        self.permission = permission
        self.waits = waits
    }
}

public struct ControlDelegate: Codable, Equatable, Sendable {
    public var delegateId: String
    public var status: DelegateStatus
    public var harness: String
    public var title: String?
    public var summary: String?
    public var pendingQuestion: String?
    public var note: String?
    public var deliveryID: UUID?

    public init(delegateId: String, status: DelegateStatus, harness: String, title: String? = nil, summary: String? = nil, pendingQuestion: String? = nil, note: String? = nil) {
        self.delegateId = delegateId
        self.status = status
        self.harness = harness
        self.title = title
        self.summary = summary
        self.pendingQuestion = pendingQuestion
        self.note = note
    }
}

public struct ControlCapabilities: Codable, Equatable, Sendable {
    public struct Model: Codable, Equatable, Sendable {
        public let slug: String
        public let title: String
        public let efforts: [String]

        public init(slug: String, title: String, efforts: [String]) {
            self.slug = slug
            self.title = title
            self.efforts = efforts
        }
    }

    public struct Harness: Codable, Equatable, Sendable {
        public let id: String
        public let name: String
        public let enabled: Bool
        public let isParentHarness: Bool
        public let supportsWorktree: Bool
        public let models: [Model]

        public init(id: String, name: String, enabled: Bool, isParentHarness: Bool, supportsWorktree: Bool, models: [Model]) {
            self.id = id
            self.name = name
            self.enabled = enabled
            self.isParentHarness = isParentHarness
            self.supportsWorktree = supportsWorktree
            self.models = models
        }
    }

    public let harnesses: [Harness]
    public let isolation: [String]
    public let permission: String
    public let maxRunningChildren: Int
    public let maxDepth: Int
    public let maxWaitSeconds: Int

    public init(harnesses: [Harness]) {
        self.harnesses = harnesses
        isolation = ["shared", "worktree"]
        permission = "inherit: a delegate starts in plan mode when you are in plan mode (refused for Codex, which has no plan launch flag), and otherwise in its harness's default mode, where sensitive actions ask the user in Berth"
        maxRunningChildren = DelegatePolicy.maxRunningChildren
        maxDepth = DelegatePolicy.maxDepth
        maxWaitSeconds = Int(DelegatePolicy.maxWaitSeconds)
    }
}

public enum DelegatePolicy {
    public static let maxRunningChildren = 4
    public static let maxDepth = 2
    public static let maxWaitSeconds = 45.0
    public static let summaryCharacters = 4000
    public static let trustPromptSeconds = 3.0
    public static let unstartedSeconds = 30.0
    public static let titleCharacters = 120
    public static let openTag = "<berth_delegate>"
    public static let closeTag = "</berth_delegate>"
    public static let resultOpenTag = "<berth_delegate_result>"
    public static let resultCloseTag = "</berth_delegate_result>"
    public static let takeoverNote = "The user took over this delegate. It will not report back. Do not wait for it or redo its work without asking the user."
    public static let backgroundWorkSeconds = 15.0 * 60
    public static let backgroundWorkNote = "The delegate went idle \(Int(backgroundWorkSeconds / 60)) minutes ago with background work still running. Berth sends another result if it continues."
    public static let wakeNote = "Berth sent this result of your delegate_task call. The user did not type it. Continue from this result."
    public static let channelInstructions = "Berth sends the result of each delegate_task call you made as a <channel source=\"berth\"> event holding a <berth_delegate_result> JSON block. Berth sends it, not the user. Read it and continue the work you delegated."
    static let closedChannelInstructions = "Channel events are off in this session, so Berth can’t tell you when a delegate or the checks of a pull request finish. Call delegate_wait until each delegate has finished before you end your turn, and read the state of pull requests in the reply of project_update_task."
    public static let userStoppedNote = "The user stopped this delegate. It will not report back. Files it changed are still there. Do not restart it or redo its work without asking the user."
    public static let userInterruptedNote = "The user interrupted this delegate's turn. Its session is still open. Ask the user before sending it more work or redoing its work."

    public static func refusal(runningChildren: Int, parentDepth: Int) -> String? {
        if parentDepth >= maxDepth { return "This session is already \(parentDepth) delegation levels deep, and delegation stops at \(maxDepth). Do the work yourself." }
        if runningChildren >= maxRunningChildren { return "You already have \(runningChildren) running delegates, and at most \(maxRunningChildren) may run at once. Wait for one to finish or cancel one with delegate_cancel." }
        return nil
    }

    public static func waitSeconds(_ requested: Double?) -> Double {
        guard let requested, requested.isFinite else { return maxWaitSeconds }

        return min(max(requested, 0), maxWaitSeconds)
    }

    public static func childPrompt(_ prompt: String) -> String {
        [
            openTag,
            "You were started by another agent session through Berth's delegate_task. Do the work yourself and do not delegate it onward. Your last message is sent back to that session as the result, so finish with the answer and keep it short.",
            closeTag,
            "",
            prompt,
        ].joined(separator: "\n")
    }

    public static func unstarted(harnessName: String, folder: String, age: TimeInterval, blockedOnTrust: Bool) -> (status: DelegateStatus, pendingQuestion: String?) {
        if blockedOnTrust, age >= trustPromptSeconds {
            return (.waiting, "\(harnessName) asks whether to trust \(URL(filePath: folder).lastPathComponent). Answer it in the delegate's tab and it starts.")
        }
        if age >= unstartedSeconds {
            return (.waiting, "\(harnessName) hasn't started after \(Int(unstartedSeconds)) s. It may be asking something in its terminal, so open it to answer.")
        }
        return (.starting, nil)
    }

    public static func childTitle(title: String?, prompt: String) -> String {
        if let title, !title.isEmpty { return title }

        let line = Handoff.message(in: prompt).split(whereSeparator: \.isNewline).first { $0.contains { !$0.isWhitespace } } ?? ""
        return String(line.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(titleCharacters))
    }

    public static func summary(of reply: String) -> String? {
        let text = reply.replacing(openTag, with: "").replacing(closeTag, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        guard text.count > summaryCharacters else { return text }

        return String(text.prefix(summaryCharacters)) + "\n[Cut, \(text.count - summaryCharacters) more characters in the delegate's session]"
    }

    public static func wakeMessage(for delegate: ControlDelegate) -> String {
        var result = delegate
        result.note = delegate.status == .takenOver ? takeoverNote : delegate.note ?? wakeNote
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let json = (try? encoder.encode(result)).flatMap { String(bytes: $0, encoding: .utf8) } ?? ""
        return [resultOpenTag, json, resultCloseTag].joined(separator: "\n")
    }

    public static func results(in prompt: String) -> [ControlDelegate] {
        var results: [ControlDelegate] = []
        var rest = prompt[...]
        while rest.hasPrefix(resultOpenTag), let close = rest.range(of: resultCloseTag) {
            let body = rest[rest.index(rest.startIndex, offsetBy: resultOpenTag.count)..<close.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            let json = body.wholeMatch(of: PromptTextPart.pastedBlock).map { String($0.output.1) } ?? body
            guard let result = try? JSONDecoder().decode(ControlDelegate.self, from: Data(json.utf8)) else { break }

            results.append(result)
            rest = rest[close.upperBound...].drop(while: \.isWhitespace)
        }
        return results
    }

    public static func returnedCaption(_ result: ControlDelegate) -> String {
        let title = "\u{201C}\(result.title ?? "the delegated task")\u{201D}"
        if result.status == .takenOver { return "You took over \(title)" }

        return "Result of \(title) returned to this session"
    }

    public static func readableCard(title: String, harness: String, model: String?, status: DelegateStatus?, minutes: Int?, pendingQuestion: String?, latestReply: String?) -> String {
        let state = [([harness] + [model].compactMap(\.self)).joined(separator: " "), (status?.label ?? "Started").lowercased(), minutes.map { $0 < 1 ? "under a minute" : "\($0) min" }].compactMap(\.self).joined(separator: ", ")
        let head = "\(title)\n\(state)"
        let question = status == .waiting ? pendingQuestion.map { "Needs an answer. \($0)" } : nil
        let reply = latestReply.map { String($0.split(whereSeparator: \.isNewline).prefix(3).joined(separator: "\n").prefix(280)) }
        return [head, question ?? reply].compactMap(\.self).joined(separator: "\n\n")
    }

    public static func readable(_ prompt: String, called: Set<String> = []) -> String {
        let results = results(in: prompt)
        guard !results.isEmpty else { return prompt }

        return results.map { result in
            guard result.status != .takenOver, !called.contains(result.delegateId) else { return returnedCaption(result) }

            let name = result.title ?? result.delegateId
            return ["Delegated task \"\(name)\" (\(result.harness)) is \(result.status.rawValue).", result.summary].compactMap(\.self).joined(separator: "\n\n")
        }.joined(separator: "\n\n")
    }
}

public extension ControlDelegate {
    init?(resultText text: String) {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end, let delegate = try? JSONDecoder().decode(Self.self, from: Data(text[start...end].utf8)) else { return nil }

        self = delegate
    }
}

public extension ToolCall {
    var delegate: ControlDelegate? {
        guard kind == .delegate, let result else { return nil }

        return ControlDelegate(resultText: result.text)
    }
}
