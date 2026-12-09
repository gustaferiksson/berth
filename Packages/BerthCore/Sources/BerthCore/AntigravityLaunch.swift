import Foundation

public enum AntigravityLaunch {
    public static let promptVariable = "BERTH_PROMPT"

    public static func command(_ start: LaunchStart, _ options: LaunchOptions) -> String {
        guard start == .resume || start == .attach else {
            let model = options.model.map { " --model \($0)" } ?? ""
            let effort = options.effort.map { " --effort \($0)" } ?? ""
            return "/bin/zsh -ilc 'agy\(model)\(effort) ${\(promptVariable):+-i} ${\(promptVariable):+\"$\(promptVariable)\"} || exec /bin/zsh -il'"
        }

        return "/bin/zsh -ilc 'agy --conversation \"$\(ClaudeLaunch.sessionVariable)\" || exec /bin/zsh -il'"
    }

    public static func claim(for opened: Date, cwd: String, in sessions: [SessionSummary], excluding claimed: Set<String>) -> SessionSummary? {
        let path = URL(filePath: cwd).resolvingSymlinksInPath().path
        return sessions.lazy.compactMap { session -> (session: SessionSummary, started: Date)? in
            guard session.agent == .antigravity, !claimed.contains(session.id),
                  let started = session.startedAt, started >= opened,
                  URL(filePath: session.cwd).resolvingSymlinksInPath().path == path
            else { return nil }

            return (session, started)
        }.min { $0.started < $1.started }?.session
    }
}
