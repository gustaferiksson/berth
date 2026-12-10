import Foundation

public enum DelegateStatus: String, Codable, Sendable {
    case starting, working, waiting, idle, failed, cancelled

    public init(sessionState state: String) {
        if state.hasPrefix("waiting") {
            self = .waiting
        } else if let known = Self(rawValue: state), known != .failed, known != .cancelled {
            self = known
        } else {
            self = .failed
        }
    }

    public var isSettled: Bool { self != .starting && self != .working }

    public var isRunning: Bool { self == .starting || self == .working || self == .waiting }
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
    public static let openTag = "<berth_delegate>"
    public static let closeTag = "</berth_delegate>"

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

    public static func summary(of reply: String) -> String? {
        let text = reply.replacing(openTag, with: "").replacing(closeTag, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        guard text.count > summaryCharacters else { return text }

        return String(text.prefix(summaryCharacters)) + "\n[Cut, \(text.count - summaryCharacters) more characters in the delegate's session]"
    }

    public static func wakeMessage(for delegate: ControlDelegate) -> String {
        let name = delegate.title ?? delegate.delegateId
        let lines = [
            openTag,
            "Delegated task \"\(name)\" (id \(delegate.delegateId), \(delegate.harness)) is \(delegate.status.rawValue).",
            delegate.summary.map { "Its last message:\n\($0)" },
            closeTag,
            "Delegated task \"\(name)\" is \(delegate.status.rawValue). Continue from its result above.",
        ]
        return lines.compactMap(\.self).joined(separator: "\n")
    }
}
