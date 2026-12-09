import Foundation

public struct SlashCommand: Equatable, Sendable {
    public let name: String
    public let summary: String
    public let source: String
    public let requiresArguments: Bool
    public let argumentHint: String?

    private init(_ name: String, _ summary: String, source: String = "built-in", requiresArguments: Bool = false, argumentHint: String? = nil) {
        self.name = name
        self.summary = summary
        self.source = source
        self.requiresArguments = requiresArguments
        self.argumentHint = argumentHint
    }

    public init(_ command: RemoteSlashCommand) {
        self.init(command.name, command.summary, source: command.source, requiresArguments: command.requiresArguments, argumentHint: command.argumentHint)
    }

    public static let claudeBuiltIns: [Self] = [
        Self("/add-dir", "Add a working directory", requiresArguments: true, argumentHint: "<path>"),
        Self("/advisor", "Configure a second model to advise Claude"),
        Self("/agents", "Show how to create and manage subagents"),
        Self("/auto-mode-setup", "Draft project-specific settings for auto mode"),
        Self("/autocompact", "Set the context threshold for automatic compaction"),
        Self("/batch", "Run a large code change in parallel worktrees"),
        Self("/claude-api", "Load Claude API and Managed Agents guidance"),
        Self("/clear", "Start a fresh conversation"),
        Self("/code-review", "Check changes for correctness bugs"),
        Self("/color", "Set the session's prompt bar color"),
        Self("/compact", "Summarize the conversation to free up context", argumentHint: "[instructions]"),
        Self("/config", "View or change Claude Code settings"),
        Self("/context", "Show context window usage"),
        Self("/cost", "Show token usage and cost"),
        Self("/debug", "Enable debug logging and troubleshoot the session"),
        Self("/doctor", "Diagnose Claude Code installation and settings issues"),
        Self("/effort", "View or change the model's reasoning effort"),
        Self("/fast", "Toggle fast mode"),
        Self("/fewer-permission-prompts", "Allow commonly used read-only tool calls"),
        Self("/focus", "Toggle a condensed view of the conversation"),
        Self("/goal", "Set or view a condition for completing the task", argumentHint: "<condition>"),
        Self("/heapdump", "Save a heap snapshot and memory diagnostics"),
        Self("/import", "Import configuration from another coding assistant"),
        Self("/init", "Create project instructions in CLAUDE.md"),
        Self("/insights", "Generate a report on recent Claude Code sessions"),
        Self("/list-agents", "List agents and sessions Claude can message"),
        Self("/loop", "Run a prompt repeatedly during the session"),
        Self("/mcp", "Manage MCP server connections"),
        Self("/model", "Change the model for this conversation", requiresArguments: true, argumentHint: "<model>"),
        Self("/output-style", "List or switch output styles"),
        Self("/recap", "Summarize the current session in one line"),
        Self("/reload-plugins", "Apply plugin changes without restarting"),
        Self("/reload-skills", "Rescan skill and command directories"),
        Self("/rename", "Rename the current session", argumentHint: "[name]"),
        Self("/review", "Review changes or a pull request"),
        Self("/run", "Launch and interact with the project's app"),
        Self("/security-review", "Review changes for security vulnerabilities"),
        Self("/simplify", "Find and apply cleanups to changed code"),
        Self("/skill-doctor", "Show context costs and usage for each skill"),
        Self("/team-onboarding", "Draft a team onboarding guide from usage history"),
        Self("/update-config", "Edit settings from a plain-language request"),
        Self("/usage", "Show session cost, usage limits, and activity"),
        Self("/verify", "Build and run the app to confirm a change works"),
    ]

    public static let codexBuiltIns: [Self] = [
        Self("/compact", "Summarize the conversation to free up context"),
        Self("/init", "Create project instructions in AGENTS.md"),
        Self("/review", "Review changes with custom instructions", requiresArguments: true, argumentHint: "<instructions>"),
        Self("/status", "Show session settings and usage"),
    ]

    public static let antigravityBuiltIns: [Self] = [
        Self("/agents", "Manage agents"),
        Self("/config", "View or change settings"),
        Self("/hooks", "Manage lifecycle hooks"),
        Self("/mcp", "Manage MCP server connections"),
        Self("/model", "Change the model for this conversation", requiresArguments: true, argumentHint: "<model>"),
        Self("/skills", "List available skills"),
        Self("/usage", "Show account quota usage"),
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
        return antigravityBuiltIns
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
