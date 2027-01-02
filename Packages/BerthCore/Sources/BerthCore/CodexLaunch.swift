import Foundation

public enum CodexLaunch {
    public typealias Start = LaunchStart

    public static let trustVariable = "BERTH_CODEX_TRUST"
    public static let instructionsVariable = "BERTH_CODEX_INSTRUCTIONS"

    public static func command(_ start: Start, _ options: LaunchOptions) -> String {
        let model = options.model.map { " -m \($0)" } ?? ""
        let effort = options.effort.map { " -c model_reasoning_effort=\($0)" } ?? ""
        let launch = start == .newInWorktree ? #"wt switch --create "codex-$(date +%m%d-%H%M%S)-$$" --no-cd -x codex --"# : "codex"
        let resumes = start == .resume || start == .attach
        let prompt = start == .resume ? " ${\(AntigravityLaunch.promptVariable):+\"$\(AntigravityLaunch.promptVariable)\"}" : ""
        let resume = resumes ? " resume \"$\(ClaudeLaunch.sessionVariable)\"\(prompt)" : ""
        let trust = start != .attach ? " ${\(trustVariable):+-c} ${\(trustVariable):+\"$\(trustVariable)\"}" : ""
        let instructions = options.hasInstructions ? #",\"\#(instructionsVariable)\""# : ""
        let mcp = options.berthMCP && start != .attach ? #" -c "mcp_servers.berth.command=\"$\#(ClaudeLaunch.mcpCommandVariable)\"" -c "mcp_servers.berth.args=[\"mcp\"]" -c "mcp_servers.berth.env_vars=[\"BERTH_TAB_ID\",\"BERTH_SOCKET\",\"BERTH_TOKEN\"\#(instructions)]" -c "mcp_servers.berth.default_tools_approval_mode=\"approve\"""# : ""
        return #"/bin/zsh -ilc '\#(launch) -c "tui.terminal_title=[\"spinner\",\"run-state\"]" -c check_for_update_on_startup=false\#(mcp)\#(model)\#(effort)\#(trust)\#(resume) || exec /bin/zsh -il'"#
    }

    public static func trustingOverride(for folder: String, start: Start) -> String {
        guard start != .newInWorktree else { return #"projects={ {{ worktree_path | tojson }} = { trust_level = "trusted" } }"# }

        let path = URL(filePath: folder).resolvingSymlinksInPath().path
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let data = try? encoder.encode(path)
        return data.map { "projects={ \(String(decoding: $0, as: UTF8.self)) = { trust_level = \"trusted\" } }" } ?? ""
    }

    public static func claim(for opened: Date, cwd: String, in sessions: [SessionSummary], excluding claimed: Set<String>) -> SessionSummary? {
        let path = URL(filePath: cwd).resolvingSymlinksInPath().path
        let candidates = sessions
            .filter { session in
                session.agent == .codex && !claimed.contains(session.id)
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
