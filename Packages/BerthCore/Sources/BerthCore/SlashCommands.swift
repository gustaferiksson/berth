import Foundation

public struct SlashCommand: Codable, Equatable, Sendable {
    public let name: String
    public let summary: String
    public let source: String
    public let requiresArguments: Bool
    public let argumentHint: String?
    public let dialog: Dialog?

    public enum Dialog: String, Codable, Sendable {
        case always, withoutArguments
    }

    private init(_ name: String, _ summary: String, source: String = "built-in", requiresArguments: Bool = false, argumentHint: String? = nil, dialog: Dialog? = nil) {
        self.name = name
        self.summary = summary
        self.source = source
        self.requiresArguments = requiresArguments
        self.argumentHint = argumentHint
        self.dialog = dialog
    }

    public init(_ command: RemoteSlashCommand) {
        self.init(command.name, command.summary, source: command.source, requiresArguments: command.requiresArguments, argumentHint: command.argumentHint)
    }

    public static func opensDialog(_ text: String, in commands: [Self]) -> Self? {
        let words = text.split(whereSeparator: \.isWhitespace)
        guard let name = words.first?.lowercased(), let command = commands.first(where: { $0.name == name }), let dialog = command.dialog else { return nil }

        return dialog == .always || words.count == 1 ? command : nil
    }

    public static let claudeBuiltIns: [Self] = [
        Self("/add-dir", "Add a working directory", requiresArguments: true, argumentHint: "<path>"),
        Self("/advisor", "Configure a second model to advise Claude"),
        Self("/agents", "Show how to create and manage subagents"),
        Self("/auto-mode-setup", "Draft project-specific settings for auto mode"),
        Self("/autocompact", "Set the context threshold for automatic compaction"),
        Self("/background", "Send this session to the background and free the terminal"),
        Self("/batch", "Run a large code change in parallel worktrees"),
        Self("/branch", "Create a branch of the current conversation at this point"),
        Self("/btw", "Ask a side question without interrupting Claude", argumentHint: "<question>"),
        Self("/cd", "Move this session to a new working directory", requiresArguments: true, argumentHint: "<path>"),
        Self("/claude-api", "Load Claude API and Managed Agents guidance"),
        Self("/clear", "Start a fresh conversation"),
        Self("/code-review", "Check changes for correctness bugs"),
        Self("/color", "Set the session's prompt bar color"),
        Self("/compact", "Summarize the conversation to free up context", argumentHint: "[instructions]"),
        Self("/config", "View or change Claude Code settings", dialog: .always),
        Self("/context", "Show context window usage"),
        Self("/copy", "Copy the last response to the clipboard"),
        Self("/cost", "Show token usage and cost"),
        Self("/debug", "Enable debug logging and troubleshoot the session"),
        Self("/diff", "Toggle the diff panel showing uncommitted changes"),
        Self("/doctor", "Diagnose Claude Code installation and settings issues", dialog: .always),
        Self("/effort", "View or change the model's reasoning effort", argumentHint: "[level]", dialog: .withoutArguments),
        Self("/export", "Export this session to a file or clipboard", dialog: .always),
        Self("/fast", "Toggle fast mode"),
        Self("/feedback", "Send feedback to Anthropic or report a bug", dialog: .always),
        Self("/fewer-permission-prompts", "Allow commonly used read-only tool calls"),
        Self("/focus", "Toggle a condensed view of the conversation"),
        Self("/fork", "Copy this conversation into a new background session"),
        Self("/goal", "Set or view a condition for completing the task", argumentHint: "<condition>"),
        Self("/heapdump", "Save a heap snapshot and memory diagnostics"),
        Self("/help", "Show help and available commands", dialog: .always),
        Self("/hooks", "View hook configurations for tool events", dialog: .always),
        Self("/ide", "Manage IDE integrations and show status", dialog: .always),
        Self("/import", "Import configuration from another coding assistant"),
        Self("/init", "Create project instructions in CLAUDE.md"),
        Self("/insights", "Generate a report on recent Claude Code sessions"),
        Self("/keybindings", "Open your keyboard shortcuts file", dialog: .always),
        Self("/list-agents", "List agents and sessions Claude can message"),
        Self("/login", "Sign in with your Anthropic account", dialog: .always),
        Self("/loop", "Run a prompt repeatedly during the session"),
        Self("/mcp", "Manage MCP server connections", argumentHint: "[reconnect|enable|disable]", dialog: .withoutArguments),
        Self("/memory", "Edit CLAUDE.md files and memory settings", dialog: .always),
        Self("/mobile", "Show QR code to download the Claude mobile app", dialog: .always),
        Self("/model", "Change the model for this conversation", argumentHint: "[model]", dialog: .withoutArguments),
        Self("/output-style", "List or switch output styles"),
        Self("/permissions", "Manage allow and deny tool permission rules", dialog: .always),
        Self("/plan", "Turn on plan mode or view the plan", argumentHint: "[description]"),
        Self("/recap", "Summarize the current session in one line"),
        Self("/release-notes", "View release notes", dialog: .always),
        Self("/reload-plugins", "Apply plugin changes without restarting"),
        Self("/reload-skills", "Rescan skill and command directories"),
        Self("/rename", "Rename the current session", argumentHint: "[name]"),
        Self("/resume", "Resume a previous session", argumentHint: "[session ID or search term]", dialog: .withoutArguments),
        Self("/review", "Review changes or a pull request"),
        Self("/rewind", "Restore earlier code, conversation, or both", dialog: .always),
        Self("/run", "Launch and interact with the project's app"),
        Self("/sandbox", "Configure the command sandbox", dialog: .always),
        Self("/security-review", "Review changes for security vulnerabilities"),
        Self("/simplify", "Find and apply cleanups to changed code"),
        Self("/skill-doctor", "Show context costs and usage for each skill"),
        Self("/skills", "List available skills", dialog: .always),
        Self("/status", "Show version, account, model, MCP servers, and setup warnings", dialog: .always),
        Self("/statusline", "Set up the status line"),
        Self("/tasks", "View and manage this session's background work", dialog: .always),
        Self("/team-onboarding", "Draft a team onboarding guide from usage history"),
        Self("/terminal-setup", "Set up Shift+Enter for newlines"),
        Self("/theme", "Change the theme", dialog: .withoutArguments),
        Self("/tui", "Set the terminal UI renderer", argumentHint: "<classic|fullscreen>"),
        Self("/update-config", "Edit settings from a plain-language request"),
        Self("/usage", "Show session cost, usage limits, and activity", dialog: .always),
        Self("/verify", "Build and run the app to confirm a change works"),
        Self("/voice", "Toggle voice mode"),
    ]

    public static let codexBuiltIns: [Self] = [
        Self("/agents", "Open the agent command center", dialog: .always),
        Self("/cd", "Change the current working directory", requiresArguments: true, argumentHint: "<path>"),
        Self("/clear", "Clear the terminal and start a new chat"),
        Self("/compact", "Summarize the conversation to free up context"),
        Self("/config", "Configure Codex preferences", dialog: .always),
        Self("/copy", "Copy the last response or part of it"),
        Self("/diff", "Show git diff, including untracked files"),
        Self("/experimental", "Toggle experimental features", dialog: .always),
        Self("/export", "Export the conversation as markdown"),
        Self("/fast", "Toggle fast mode"),
        Self("/fork", "Fork the current chat"),
        Self("/goal", "Set or view the goal for a long-running task"),
        Self("/hooks", "View and manage lifecycle hooks", dialog: .always),
        Self("/init", "Create project instructions in AGENTS.md"),
        Self("/keymap", "Remap TUI shortcuts", dialog: .always),
        Self("/memories", "Configure memory use and generation", dialog: .always),
        Self("/mention", "Mention a file", dialog: .always),
        Self("/model", "Choose the model and reasoning effort", dialog: .always),
        Self("/new", "Start a new chat during a conversation"),
        Self("/permissions", "Choose what Codex is allowed to do", dialog: .always),
        Self("/plan", "Switch to Plan mode"),
        Self("/recap", "Summarize the current conversation now"),
        Self("/rename", "Rename the current thread", argumentHint: "[name]", dialog: .withoutArguments),
        Self("/resume", "Resume a saved chat", dialog: .always),
        Self("/review", "Review changes with custom instructions", argumentHint: "[instructions]", dialog: .withoutArguments),
        Self("/side", "Start a side conversation"),
        Self("/skills", "Use skills to improve how Codex performs specific tasks", dialog: .always),
        Self("/status", "Show session settings and usage"),
        Self("/statusline", "Configure which items appear in the status line", dialog: .always),
        Self("/theme", "Choose a syntax highlighting theme", dialog: .always),
        Self("/title", "Configure which items appear in the terminal title", dialog: .always),
        Self("/tui", "Choose the TUI mode for the next launch", dialog: .always),
        Self("/usage", "View account usage or use a usage limit reset"),
    ]

    public static let antigravityBuiltIns: [Self] = [
        Self("/add-dir", "Add a directory to the workspace", requiresArguments: true, argumentHint: "<path>"),
        Self("/agents", "List available custom agents"),
        Self("/artifact", "View and review artifacts", dialog: .always),
        Self("/btw", "Ask a side question without interrupting the current task", argumentHint: "<question>"),
        Self("/changelog", "Show release notes and changes"),
        Self("/clear", "Clear conversation and start a new one"),
        Self("/codesearch", "Search code in the workspace", requiresArguments: true, argumentHint: "<query>"),
        Self("/compact", "Compact the conversation now"),
        Self("/config", "Open settings panel", dialog: .always),
        Self("/context", "Visualize current context usage"),
        Self("/copy", "Copy the last planner response to the clipboard"),
        Self("/credits", "Show remaining credits and purchase link"),
        Self("/diff", "View uncommitted changes and per-turn diffs", dialog: .always),
        Self("/effort", "Set the reasoning effort", dialog: .withoutArguments),
        Self("/feedback", "Submit qualitative feedback to improve the agent", dialog: .always),
        Self("/fork", "Create a branch of the current conversation at this point"),
        Self("/goal", "Run until the specified goal is completely finished", argumentHint: "<goal>"),
        Self("/help", "Show available commands and keybindings", dialog: .always),
        Self("/hooks", "Manage hook configurations for tool events", dialog: .always),
        Self("/keybindings", "Set custom keybindings", dialog: .always),
        Self("/mcp", "Manage MCP servers", dialog: .withoutArguments),
        Self("/model", "Set a model, or run a single prompt on another model", dialog: .withoutArguments),
        Self("/open", "Open a file or view opened and edited files", dialog: .always),
        Self("/permissions", "Manage tool permissions", dialog: .always),
        Self("/plan", "Plan carefully before executing a task", argumentHint: "<task>"),
        Self("/plugin", "Manage, discover, install and remove plugins", dialog: .always),
        Self("/projects", "Create and edit projects", dialog: .always),
        Self("/rename", "Rename the current conversation", argumentHint: "[name]"),
        Self("/resume", "Browse and resume past conversations", dialog: .always),
        Self("/rewind", "Rewind conversation to a previous message", dialog: .always),
        Self("/skills", "List available skills", dialog: .always),
        Self("/statusline", "Toggle the statusline"),
        Self("/tasks", "View background tasks", dialog: .always),
        Self("/theme", "Select the CLI color scheme", dialog: .always),
        Self("/usage", "View model quota usage", dialog: .always),
    ]

    public static func matching(_ query: String, in commands: [Self]) -> [Self] {
        let query = query.hasPrefix("/") ? String(query.dropFirst()) : query
        return commands.compactMap { command -> (command: Self, score: Int)? in
            let name = String(command.name.dropFirst())
            guard let score = FuzzyMatch.score(query, name: name, path: "") else { return nil }

            return (command, score)
        }
        .sorted { $0.score > $1.score }
        .map(\.command)
    }
}

#if os(macOS)
public extension RemoteSlashCommand {
    init(_ command: SlashCommand) {
        self.init(name: command.name, summary: command.summary, source: command.source, requiresArguments: command.requiresArguments, argumentHint: command.argumentHint)
    }
}

public extension SlashCommand {
    static func builtIns(for harness: Harness) -> [Self] {
        if harness.agent == .codex { return codexBuiltIns }
        if harness.agent == .claude { return claudeBuiltIns }
        if harness.agent == .antigravity { return antigravityBuiltIns }
        return []
    }

    static func load(home: URL, folder: URL?, harness: Harness) -> [Self] {
        let builtIns = builtIns(for: harness)
        guard !builtIns.isEmpty else { return [] }

        var groups = [builtIns]
        if harness.agent == .codex {
            let prompts = home.appending(path: ".codex/prompts")
            groups.append(markdown(in: prompts).compactMap { read($0, source: "user", namespace: "prompts") })
            groups += [".codex", ".agents"].map { skills(in: home.appending(path: $0), source: "user") }
        } else if harness.agent == .antigravity {
            let cwd = folder?.standardizedFileURL
            let root = cwd.flatMap { RepositoryRoot.enclosingRepository($0.path)?.root }
            groups += [cwd, root == cwd ? nil : root].compactMap(\.self).map { skills(in: $0.appending(path: ".agents"), source: "project") }
            groups.append(skills(in: home.appending(path: ".agents"), source: "user"))
        } else if harness.agent == .claude {
            let cwd = folder?.standardizedFileURL
            let root = cwd.flatMap { RepositoryRoot.enclosingRepository($0.path)?.root }
            let user = home.appending(path: ".claude")
            let project = [cwd, root == cwd ? nil : root].compactMap(\.self)
                .flatMap { claudeCommands(in: $0.appending(path: ".claude"), source: "project") }
            let settings = claudeSettings(home: home, folder: cwd)
            let custom = [project, claudeCommands(in: user, source: "user"), pluginCommands(in: user, folder: cwd, enabled: settings.enabledPlugins)]
            groups += custom.map { $0.filter { !settings.hiddenSkills.contains(String($0.name.dropFirst())) } }
        }

        var seen: Set<String> = []
        return groups.flatMap { group in
            group.filter { seen.insert($0.name).inserted }.sorted { $0.name < $1.name }
        }
    }

    private struct InstalledPlugins: Decodable {
        struct Install: Decodable {
            let installPath: String
            let projectPath: String?
        }

        let plugins: [String: [Install]]
    }

    private static func claudeSettings(home: URL, folder: URL?) -> (enabledPlugins: [String: Bool], hiddenSkills: Set<String>) {
        let project = folder?.appending(path: ".claude")
        let files = [home.appending(path: ".claude/settings.json"), project?.appending(path: "settings.json"), project?.appending(path: "settings.local.json")].compactMap(\.self)
        var plugins: [String: Bool] = [:]
        var overrides: [String: String] = [:]
        for file in files {
            guard let data = try? Data(contentsOf: file),
                  let settings = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }

            plugins.merge((settings["enabledPlugins"] as? [String: Any] ?? [:]).compactMapValues { $0 as? Bool }) { $1 }
            overrides.merge((settings["skillOverrides"] as? [String: Any] ?? [:]).compactMapValues { $0 as? String }) { $1 }
        }
        return (plugins, Set(overrides.filter { $0.value == "off" }.keys))
    }

    private static func pluginCommands(in directory: URL, folder: URL?, enabled: [String: Bool]) -> [Self] {
        guard let data = try? Data(contentsOf: directory.appending(path: "plugins/installed_plugins.json")),
              let manifest = try? JSONDecoder().decode(InstalledPlugins.self, from: data) else { return [] }

        var commands: [Self] = []
        for (id, installs) in manifest.plugins.sorted(by: { $0.key < $1.key }) {
            guard enabled[id] == true, let name = id.split(separator: "@").first else { continue }

            let applicable = installs.filter { install in
                guard let project = install.projectPath else { return true }
                guard let folder else { return false }

                let root = URL(filePath: project, directoryHint: .isDirectory).standardizedFileURL.path
                return folder.path == root || folder.path.hasPrefix(root + "/")
            }
            if let install = applicable.sorted(by: { ($0.projectPath?.count ?? 0) > ($1.projectPath?.count ?? 0) }).first(where: { $0.installPath.hasPrefix("/") }) {
                let path = URL(filePath: install.installPath, directoryHint: .isDirectory)
                commands += claudeCommands(in: path, source: String(name), namespace: String(name))
            }
        }
        return commands
    }

    private static func claudeCommands(in directory: URL, source: String, namespace: String? = nil) -> [Self] {
        let commands = markdown(in: directory.appending(path: "commands"), recursively: namespace == nil)
        return commands.compactMap { read($0, source: source, namespace: namespace) } + skills(in: directory, source: source, namespace: namespace)
    }

    private static func skills(in directory: URL, source: String, namespace: String? = nil) -> [Self] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: directory.appending(path: "skills"), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return folders.sorted(by: { $0.path < $1.path }).compactMap { skill in
            read(skill.appending(path: "SKILL.md"), source: source, namespace: namespace, skillName: skill.lastPathComponent)
        }
    }

    private static func markdown(in directory: URL, recursively: Bool = false) -> [URL] {
        let options: FileManager.DirectoryEnumerationOptions = recursively ? [.skipsHiddenFiles] : [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
        guard let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isDirectoryKey], options: options) else { return [] }

        return files.compactMap { $0 as? URL }.filter { file in
            file.pathExtension == "md" && (try? file.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == false
        }
        .sorted { $0.path < $1.path }
    }

    private static func read(_ file: URL, source: String, namespace: String?, skillName: String? = nil) -> Self? {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }

        let frontmatter = MarkdownFrontmatter.split(text)
        var metadata: [String: String] = [:]
        if case let .entries(entries)? = frontmatter?.content {
            for entry in entries where !entry.value.isEmpty { metadata[entry.key] = entry.value }
        }
        if skillName != nil, metadata["user-invocable"]?.lowercased() == "false" { return nil }

        let name = if let skillName { metadata["name"] ?? skillName } else { file.deletingPathExtension().lastPathComponent }
        guard !name.isEmpty, !name.contains(where: \.isWhitespace), !name.contains("/") else { return nil }

        let description = metadata["description"]?.split(whereSeparator: \.isNewline).drop(while: { $0.wholeMatch(of: /[|>][-+]?/) != nil })
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
        let bodyLine = (frontmatter?.body ?? text).split(whereSeparator: \.isNewline).lazy
            .map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? ""
        let summary = description.flatMap { $0.isEmpty ? nil : $0 } ?? bodyLine
        let prefix = namespace.map { "\($0):" } ?? ""
        return Self("/\(prefix)\(name)", summary.count > 120 ? String(summary.prefix(119)) + "…" : summary, source: source, argumentHint: metadata["argument-hint"])
    }
}
#endif
