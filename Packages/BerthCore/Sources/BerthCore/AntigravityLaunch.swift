import Foundation

public enum AntigravityLaunch {
    public static let promptVariable = "BERTH_PROMPT"

    public static func command(_ start: LaunchStart, _ options: LaunchOptions) -> String {
        guard start == .resume || start == .attach else {
            let model = options.model.map { " --model \($0)" } ?? ""
            let effort = options.effort.map { " --effort \($0)" } ?? ""
            let mode = options.startsInPlan ? " --mode plan" : ""
            let launch = start == .newInWorktree ? #"wt switch --create "agy-$(date +%m%d-%H%M%S)" --no-cd -x agy --"# : "agy"
            return "/bin/zsh -ilc '\(launch)\(model)\(effort)\(mode) ${\(promptVariable):+-i} ${\(promptVariable):+\"$\(promptVariable)\"} || exec /bin/zsh -il'"
        }

        return "/bin/zsh -ilc 'agy --conversation \"$\(ClaudeLaunch.sessionVariable)\" || exec /bin/zsh -il'"
    }

    public static func claim(for opened: Date, cwd: String, in sessions: [SessionSummary], excluding claimed: Set<String>) -> SessionSummary? {
        let path = URL(filePath: cwd).resolvingSymlinksInPath().path
        let candidates = sessions
            .filter { session in
                session.agent == .antigravity && !claimed.contains(session.id)
                    && session.startedAt.map { $0 >= opened } == true
            }
            .sorted { ($0.startedAt ?? .distantFuture) < ($1.startedAt ?? .distantFuture) }
        if let exact = candidates.first(where: { URL(filePath: $0.cwd).resolvingSymlinksInPath().path == path }) { return exact }
        guard !candidates.isEmpty else { return nil }

        let repository = RepositoryRoot.resolve(cwd)
        return candidates.first { session in
            guard let worktree = RepositoryRoot.worktree(containing: session.cwd) else { return false }

            return worktree.identity != worktree.folder && worktree.identity == repository
        }
    }
}
