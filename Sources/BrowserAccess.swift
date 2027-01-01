import AppKit
import BerthCore
import Foundation
import UserNotifications

enum AgentBrowserPolicy: String, CaseIterable {
    case ask
    case allow
    case off

    var title: String {
        switch self {
        case .ask: "Ask"
        case .allow: "Always allow"
        case .off: "Off"
        }
    }
}

@Observable
final class BrowserAccess {
    enum Decision {
        case allowed
        case denied
    }

    struct Request: Identifiable {
        var id = UUID()
        let key: String
        let title: String
        let session: SessionSummary?
        let folder: String
        let url: String?
        /// Set for an agent on another Mac, which decides there.
        var answer: ((Decision) -> Void)?
    }

    enum Subject {
        case browser
        case simulator

        var policyKey: String {
            switch self {
            case .browser: "agentBrowserControl"
            case .simulator: "agentSimulatorControl"
            }
        }

        var deniedMessage: String {
            switch self {
            case .browser: "Browser access was denied for this session"
            case .simulator: "Simulator access was denied for this session"
            }
        }

        var offMessage: String {
            switch self {
            case .browser: "Agent browser control is off in Berth’s Settings"
            case .simulator: "Agent simulator control is off in Berth’s Settings"
            }
        }

        var unansweredMessage: String {
            switch self {
            case .browser: "Browser access wasn’t approved in time. Run the command again once the user can answer the prompt in Berth"
            case .simulator: "Simulator access wasn’t approved in time. Run the command again once the user can answer the prompt in Berth"
            }
        }

        var notificationTitle: String {
            switch self {
            case .browser: "Browser access requested"
            case .simulator: "Simulator access requested"
            }
        }

        var notificationNoun: String {
            switch self {
            case .browser: "browser"
            case .simulator: "simulator"
            }
        }

        var promptTitle: String {
            switch self {
            case .browser: "Allow Browser Access?"
            case .simulator: "Allow Simulator Access?"
            }
        }

        var promptMessage: String {
            switch self {
            case .browser: "This agent wants to open and control pages in Berth’s browser."
            case .simulator: "This agent wants to boot and control an iOS Simulator from Berth."
            }
        }
    }

    static var promptTimeout = Duration.seconds(120)

    let subject: Subject
    private(set) var decisions: [String: Decision] = [:]
    private(set) var requests: [Request] = []
    @ObservationIgnored private var waiters: [String: [CheckedContinuation<Decision?, Never>]] = [:]

    var policy: AgentBrowserPolicy {
        AgentBrowserPolicy(rawValue: UserDefaults.standard.string(forKey: subject.policyKey) ?? "") ?? .ask
    }

    init(subject: Subject) {
        self.subject = subject
    }

    func authorize(key: String, title: String, session: SessionSummary?, folder: String, url: String?) async -> String? {
        if policy == .off { return subject.offMessage }

        if decisions[key] == .denied { return subject.deniedMessage }

        if policy == .allow || decisions[key] == .allowed { return nil }

        let decision = await withCheckedContinuation { continuation in
            waiters[key, default: []].append(continuation)
            guard waiters[key]?.count == 1 else { return }

            let request = Request(key: key, title: title, session: session, folder: folder, url: url)
            requests.append(request)
            notifyIfInactive(request)
            Task {
                try? await Task.sleep(for: Self.promptTimeout)
                resolve(request, with: nil)
            }
        }
        switch decision {
        case .allowed: return nil
        case .denied: return subject.deniedMessage
        case nil: return subject.unansweredMessage
        }
    }

    func resolve(_ request: Request, with decision: Decision?) {
        guard let index = requests.firstIndex(where: { $0.id == request.id }) else { return }

        requests.remove(at: index)
        if let answer = request.answer {
            if let decision { answer(decision) }
            return
        }

        if let decision { decisions[request.key] = decision }
        for waiter in waiters.removeValue(forKey: request.key) ?? [] { waiter.resume(returning: decision) }
    }

    func show(_ shown: [Request], from machine: String) {
        let known = Set(requests.map(\.id))
        let others = requests.filter { MachinePath.split($0.folder)?.machine != machine }
        guard !shown.isEmpty || others.count != requests.count else { return }

        requests = others + shown
        for request in shown where !known.contains(request.id) { notifyIfInactive(request) }
    }

    func rekey(from old: String, to new: String) {
        guard let decision = decisions.removeValue(forKey: old) else { return }

        decisions[new] = decision
    }

    func decide(_ decision: Decision, for key: String) {
        decisions[key] = decision
    }

    private func notifyIfInactive(_ request: Request) {
        guard NSApp?.isActive == false else { return }

        let content = UNMutableNotificationContent()
        content.title = subject.notificationTitle
        content.body = "The agent in \(request.title) wants to use Berth’s \(subject.notificationNoun)."
        content.userInfo = ["sessionID": request.key]
        if Snapshot.output != nil { return print("would notify \(request.key): \(content.title) | \(content.body)") }

        NeedsYouAlerts.post(UNNotificationRequest(identifier: "\(subject.notificationNoun)-access-" + request.key, content: content, trigger: nil))
    }
}
