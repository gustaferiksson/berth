import Foundation

public enum AntigravityLaunch {
    public static let promptVariable = "BERTH_PROMPT"
    public static let settingsVariable = "BERTH_AGY_SETTINGS"
    public static let instructionsVariable = "BERTH_AGY_INSTRUCTIONS"

    public static func command(_ start: LaunchStart, _ options: LaunchOptions) -> String {
        let prompt = " ${\(promptVariable):+-i} ${\(promptVariable):+\"$\(promptVariable)\"}"
        let settings = " ${\(settingsVariable):+--settings} ${\(settingsVariable):+\"$\(settingsVariable)\"}"
        guard start == .resume || start == .attach else {
            let model = options.model.map { " --model \($0)" } ?? ""
            let effort = options.effort.map { " --effort \($0)" } ?? ""
            let mode = options.startsInPlan ? " --mode plan" : ""
            let launch = start == .newInWorktree ? #"wt switch --create "agy-$(date +%m%d-%H%M%S)-$$" --no-cd -x agy --"# : "agy"
            return "/bin/zsh -ilc '\(launch)\(model)\(effort)\(mode)\(settings)\(prompt) || exec /bin/zsh -il'"
        }

        return "/bin/zsh -ilc 'agy --conversation \"$\(ClaudeLaunch.sessionVariable)\"\(settings)\(start == .resume ? prompt : "") || exec /bin/zsh -il'"
    }

    public static func trustingSettings(for folder: String, start: LaunchStart) -> String {
        guard start != .newInWorktree else { return #"{"trustedWorkspaces":[{{ worktree_path | tojson }}]}"# }

        let resolved = URL(filePath: folder).resolvingSymlinksInPath().path
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let data = try? encoder.encode(["trustedWorkspaces": folder == resolved ? [folder] : [folder, resolved]])
        return data.map { String(decoding: $0, as: UTF8.self) } ?? ""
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
