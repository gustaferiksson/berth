public enum ClaudeLaunch {
    public static let sessionVariable = "BERTH_SESSION_ID"
    public static let mcpConfigVariable = "BERTH_MCP_CONFIG"
    public static let mcpCommandVariable = "BERTH_MCP_COMMAND"
    public static let channelServer = "server:berth"

    public typealias Start = LaunchStart

    public static let models = ["opus", "sonnet", "haiku"]
    public static let efforts = ["low", "medium", "high", "xhigh", "max"]

    public static func command(_ start: Start, _ options: LaunchOptions = LaunchOptions()) -> String {
        let flag = switch start {
        case .new, .newInWorktree: "--session-id"
        case .resume: "--resume"
        case .attach: "attach"
        }
        let joins = start == .attach
        let prompt = start == .resume ? " ${\(AntigravityLaunch.promptVariable):+\"$\(AntigravityLaunch.promptVariable)\"}" : ""
        let model = options.model.flatMap { joins ? nil : " --model \($0)" } ?? ""
        let effort = options.effort.flatMap { joins ? nil : " --effort \($0)" } ?? ""
        let permission = options.startsInPlan && !joins ? " --permission-mode plan" : ""
        let mcp = options.berthMCP && !joins ? " --mcp-config \"$\(mcpConfigVariable)\" --allowedTools \"mcp__berth__*\"" : ""
        let channels = options.berthMCP && options.berthChannels && !joins ? " --dangerously-load-development-channels \(channelServer)" : ""
        return "/bin/zsh -ilc 'claude \(flag) \"$\(sessionVariable)\"\(prompt)\(start == .newInWorktree ? " -w" : "")\(model)\(effort)\(permission)\(mcp)\(channels) || exec /bin/zsh -il'"
    }
}
