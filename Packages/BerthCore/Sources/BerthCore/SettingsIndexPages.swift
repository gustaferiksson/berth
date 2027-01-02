extension SettingsIndex {
    static let general = SettingsPage(.general, "General", "Choose how new sessions start, what quitting keeps running and when Berth tells you a session needs you.", symbol: "gearshape.fill", tint: .gray, place: .category(group: 0), sections: [
        SettingSection("New Sessions", footer: "Sessions started in a folder inside a git repository get their own worktree and branch. Hold ⌥ in the launcher to start in the main checkout.", [
            .row(.startsInWorktree, "Start new sessions in a worktree", "Gives each new session in a git repository its own worktree and branch", keywords: ["git", "branch", "checkout", "isolate"], key: "startsInWorktree"),
        ]),
        SettingSection("Startup", footer: "Your other devices reach this Mac’s sessions only while Berth is open. After a restart Berth opens once someone has logged in, or by itself if the Mac logs in automatically.", [
            .row(.opensAtLogin, "Open at login", "Opens Berth when you log in to this Mac", keywords: ["login item", "startup", "start", "launch", "restart", "headless", "boot"]),
        ]),
        SettingSection("Experimental", [
            .row(.localProjects, "Projects", "Give each folder one orchestrator across repositories, with its questions and tasks beside the conversation", keywords: ["agent", "orchestrator", "folder"], key: "localProjectsEnabled"),
        ]),
        SettingSection("Quitting", footer: "New tabs run behind a small background helper, so quitting or updating Berth leaves shells and agents running and relaunching reattaches them. Closing a tab or unloading an idle session still ends it. Applies to tabs opened after you turn it on.", [
            .row(.keepsSessionsRunning, "Keep sessions running when Berth quits", "Tabs survive quitting and updating Berth", keywords: ["quit", "background", "helper", "host", "persist", "update"], key: "keepsSessionsRunning"),
        ]),
        SettingSection("Memory", footer: "Unloaded sessions stay in the sidebar and resume when clicked. Pinned, working and waiting sessions stay loaded.", [
            .row(.unloadIdleSessions, "Unload idle sessions after", "Frees memory held by sessions left idle", keywords: ["memory", "idle", "unload", "ram"], key: "unloadIdleSessionsAfter"),
        ]),
        SettingSection("Notifications", footer: "The Dock icon always shows how many sessions need you.", [
            .row(.notifiesWhenNeeded, "Notify when a session needs you", "Posts a notification when a session starts waiting for you", keywords: ["notification", "alert", "waiting", "dock"], key: "notifiesWhenSessionNeedsYou"),
        ]),
    ])

    static let openingPrompts = SettingsPage(.openingPrompts, "Opening Prompts", "The first prompt a session gets when you open a pull request or an issue in it.", symbol: "text.bubble.fill", tint: .blue, place: .subpage(parent: .general), sections: [
        SettingSection(nil, footer: "Sent as the first prompt when you open a pull request, or an issue without a pull request, in a new session. Use {number}, {url} and {repo} (owner/name) anywhere, and {title} for issues. Leave a prompt empty to open the session without one.", [
            .row(.pullRequestPrompt, "Pull requests", "First prompt of a session opened for a pull request", keywords: ["PR", "prompt", "template", "summarize"], key: "pullRequestPrompt"),
            .row(.issuePrompt, "Issues", "First prompt of a session opened for an issue", keywords: ["prompt", "template", "ticket"], key: "issuePrompt"),
        ]),
        SettingSection(nil, [
            .row(.issueCheckout, "Issues without a pull request open in", "Whether issue sessions start in a worktree or the main checkout", keywords: ["worktree", "checkout", "branch"], key: "issueCheckout"),
        ]),
    ])

    static let appearance = SettingsPage(.appearance, "Appearance", "Pick light or dark, and how the window background and sidebar look behind your sessions.", symbol: "paintbrush.fill", tint: .cyan, place: .category(group: 0), sections: [
        SettingSection("Theme", footer: "Picks the light or dark half of a Ghostty theme written as light:Name,dark:Name, and follows the system with System. A single theme keeps its own look.", [
            .row(.appearanceMode, "Appearance", "Light, dark or follow the system", keywords: ["dark mode", "light mode", "theme", "system"], key: "appearanceMode"),
        ]),
        SettingSection("Window", [
            .captioned(.windowBackground, "Window Background", "Theme uses the theme’s window colour. Glass adds Liquid Glass. Darker matches the cards.", keywords: ["glass", "liquid glass", "transparent", "colour", "color", "darker"], key: "windowBackground"),
            .captioned(.matchesSidebarBackground, "Match Sidebar and Window", "Fills the sidebar and Review panel with the terminal theme’s background. Glass keeps both glass.", keywords: ["sidebar", "background", "colour", "color"], key: "matchesSidebarBackground"),
            .captioned(.windowTransparency, "Window Transparency", "Lets the desktop show through behind the sidebar and Review panel, and through the gaps around the cards with Theme or Darker.", keywords: ["opacity", "translucent", "see through", "blur"], key: "windowTransparency"),
        ]),
    ])

    static let sidebar = SettingsPage(.sidebar, "Sidebar", "Arrange the sidebar and choose what its tasks, sessions and previews show.", symbol: "sidebar.left", tint: .blue, place: .category(group: 0), sections: [
        SettingSection("Layout", [
            .row(.sidebarPosition, "Position", "Show the sidebar on the left or the right", keywords: ["left", "right", "side"], key: "sidebarPosition"),
            .captioned(.groupingMode, "Group By", "Activity, Tasks or Repository, like View ▸ Group By", keywords: ["group", "grouping", "tasks", "repository", "activity", "sort"], key: "groupingMode"),
        ]),
        SettingSection("Tasks", footer: "A task lists the sessions that are working, need you, are unread or open. The others are idle or finished.", [
            .row(.finishedMembers, "Finished members", "Show, dim or hide idle and finished sessions in a task", keywords: ["task", "idle", "done", "dim", "hide"], key: "sidebarFinishedMembers"),
        ]),
        SettingSection("Second Line", footer: "Rows in projects, Today, This Week, Older, Snoozed and Done get a second line with what you turn on, in this order. Active cards always show what the session is doing or its last activity, with the project and branch before it when they are on.", [
            .row(.secondLineProject, "Project", "Show the project folder under session titles", keywords: ["second line", "extra row line", "repository", "folder", "row"], key: "sidebarHistoryLine"),
            .row(.secondLineBranch, "Branch", "Show the git branch under session titles", keywords: ["second line", "extra row line", "git", "row"], key: "sidebarHistoryLine"),
            .row(.secondLineActivity, "Last activity", "Show the session’s recap or last reply under session titles", keywords: ["second line", "extra row line", "recap", "live activity", "history", "row"], key: "sidebarHistoryLine"),
        ]),
        SettingSection("Sessions", footer: "Sessions started by scripts and agents with claude -p have no terminal, and agents run their tests in temporary folders. Berth hides both from the sidebar, tasks, Harbor and Remote, unless one is open in a tab. Search and the palette still find them.", [
            .row(.showsHeadlessSessions, "Show Headless Sessions", "Lists sessions started with claude -p and sessions in temporary folders", keywords: ["headless", "test", "tmp", "temporary", "sdk", "scripts", "claude -p", "hidden"], key: "showsHeadlessSessions"),
        ]),
        SettingSection("Previews", footer: "Hover a pull request in the sidebar or a row in the launcher, or press Space on a launcher row, for a preview with checks, reviews and the description. Berth asks GitHub through the gh CLI.", [
            .row(.richPreviews, "Rich previews", "Hover cards for pull requests and issues with checks and reviews", keywords: ["hover", "card", "pull request", "issue", "github"], key: "richPreviews"),
        ]),
    ])

    static let usage = SettingsPage(.usage, "Usage", "Show your plan limits at the foot of the sidebar and choose how the meter draws them.", symbol: "gauge.with.dots.needle.67percent", tint: .green, place: .subpage(parent: .sidebar), sections: [
        SettingSection(nil, footer: "Shows the 5-hour and weekly limits with a pace marker. Berth reads Claude Code’s sign-in from the Keychain (macOS may ask once), asks Anthropic for your usage at most once a minute and never stores the token. With Codex on, it adds Codex’s limits from your latest session, which only update while Codex runs.", [
            .row(.showsPlanUsage, "Show plan usage", "Shows your 5-hour and weekly plan limits in the sidebar", keywords: ["limits", "quota", "rate limit", "subscription", "meter"], key: "showsPlanUsage"),
            .row(.sessionUsageDivisions, "Divide session bar into hours", "Marks each hour on the 5-hour bar", keywords: ["usage", "ticks"], key: "showsSessionUsageDivisions", gate: .showsPlanUsage),
            .row(.weeklyUsageDivisions, "Divide weekly bar into days", "Marks each day on the weekly bar", keywords: ["usage", "ticks"], key: "showsWeeklyUsageDivisions", gate: .showsPlanUsage),
        ]),
        SettingSection("Meter", [
            .row(.usageMeterStyle, "Style", "Draw the usage meter as a grid or rings", keywords: ["usage", "meter", "grid", "rings"], key: "usageMeterStyle"),
            .row(.showsUsagePercentages, "Show percentages", "Show usage percentages beside the meter, or on hover only", keywords: ["usage", "percent"], key: "showsUsagePercentages"),
        ]),
    ])

    static let terminal = SettingsPage(.terminal, "Terminal", "Berth draws its terminals from your Ghostty config, plus overrides that apply only inside Berth.", symbol: "apple.terminal.fill", tint: .graphite, place: .category(group: 0), sections: [
        SettingSection("Ghostty", footer: "Berth takes its colours and terminal settings from your Ghostty config. Edits apply right away.", [
            .row(.ghosttyConfig, "Ghostty Config", "Reveal the Ghostty config Berth reads in Finder", keywords: ["ghostty", "config", "file", "finder"]),
            .row(.ghosttyTheme, "Theme", "The Ghostty theme Berth draws the terminal with", keywords: ["colours", "colors", "ghostty"]),
        ]),
        SettingSection("Overrides", footer: "~/.config/berth/ghostty is read after your Ghostty config, so its settings win. Set the font, font size or theme there.", [
            .captioned(.terminalOverrides, "Terminal Overrides", "Ghostty settings that apply only inside Berth", keywords: ["font", "font size", "font-size", "theme", "cursor", "ghostty", "edit"]),
        ]),
    ])

    static let agents = SettingsPage(.agents, "Agents", "Choose which agents Berth lists and launches, and the model each one starts new sessions with.", symbol: "sparkles", tint: .orange, place: .category(group: 1), sections: [
        SettingSection(nil, footer: "Hold ⌥⇧ in the launcher to start the first enabled agent other than the one picked in its agent chip. At least one stays on.", [
            .captioned(.newSessionAgent, "New sessions start with", "The agent ⌘N and the launcher start, once two are on", keywords: ["default", "agent", "harness", "launcher"], key: "newSessionAgent"),
        ]),
    ])

    static let claude = SettingsPage(.claude, "Claude", "Claude Code sessions from ~/.claude, and the model and effort new ones start with.", symbol: "sparkles", image: "HarnessClaude", tint: .orange, place: .subpage(parent: .agents), sections: [
        SettingSection(nil, footer: "Lists Claude sessions from ~/.claude. Model and effort apply per launch. Berth never edits settings.json.", [
            .row(.claudeEnabled, "Enabled", "Lists and launches Claude Code sessions", keywords: ["claude", "claude code", "anthropic", "agent"], key: "claudeEnabled"),
            .row(.claudeModel, "Model", "Model for new Claude sessions", keywords: ["opus", "sonnet", "haiku"], key: "launchModel.claude", gate: .claudeEnabled),
            .row(.claudeEffort, "Reasoning effort", "Reasoning effort for new Claude sessions", keywords: ["thinking"], key: "launchEffort.claude", gate: .claudeEnabled),
        ]),
    ])

    static let codex = SettingsPage(.codex, "Codex", "Codex sessions from ~/.codex, and the model and effort new ones start with.", symbol: "sparkles", image: "HarnessCodex", tint: .graphite, place: .subpage(parent: .agents), sections: [
        SettingSection(nil, footer: "Lists Codex sessions from ~/.codex. Model and effort apply per launch. Berth never edits config.toml.", [
            .row(.codexEnabled, "Enabled", "Lists and launches Codex sessions", keywords: ["codex", "openai", "agent"], key: "codexEnabled"),
            .row(.codexModel, "Model", "Model for new Codex sessions", keywords: ["gpt"], key: "launchModel.codex", gate: .codexEnabled),
            .row(.codexEffort, "Reasoning effort", "Reasoning effort for new Codex sessions", keywords: ["thinking"], key: "launchEffort.codex", gate: .codexEnabled),
        ]),
    ])

    static let antigravity = SettingsPage(.antigravity, "Antigravity", "Antigravity CLI sessions, and the model new ones start with.", symbol: "sparkles", image: "HarnessAntigravity", tint: .blue, place: .subpage(parent: .agents), sections: [
        SettingSection(nil, footer: "Lists Antigravity sessions from ~/.gemini/antigravity-cli. The model applies to new sessions, and its reasoning effort is part of the model name. Berth never edits its files.", [
            .row(.antigravityEnabled, "Enabled", "Lists and launches Antigravity CLI sessions", keywords: ["antigravity", "agy", "gemini", "google", "agent"], key: "antigravityEnabled"),
            .row(.antigravityModel, "Model", "Model and reasoning effort for new Antigravity sessions", keywords: ["gemini"], key: "launchModel.antigravity", gate: .antigravityEnabled),
        ]),
    ])

    static let control = SettingsPage(.control, "Agent Control", "Let agents in Berth tabs list tabs, open terminals, read their output and delegate tasks.", symbol: "command", tint: .purple, place: .category(group: 1), sections: [
        SettingSection(nil, footer: "Sessions in tabs opened after you turn this on get a berth command that lists tabs, opens terminals in their folder, reads their output and closes the ones they opened. It talks to Berth over a private socket in Application Support.", [
            .row(.controlEnabled, "Let sessions control Berth", "Gives agents in Berth tabs the berth command", keywords: ["agent", "control", "socket", "cli", "mcp", "delegate"], key: "controlEnabled"),
            .captioned(.installBerthCommand, "berth command", "Links ~/.local/bin/berth to the tool inside Berth. Add that folder to your PATH if it isn’t there.", keywords: ["install", "cli", "path", "symlink"], gate: .controlEnabled),
            .row(.installAgentSkill, "Agent skill and hook", "Installs the berth skill and SessionStart hook for each enabled agent", keywords: ["install", "skill", "hook", "mcp"], gate: .controlEnabled),
            .captioned(.claudeChannels, "Claude delegate results as channel events", "Loads Berth as a Claude development channel and needs Claude’s feature flags, so DO_NOT_TRACK and similar variables turn it off", keywords: ["channel", "delegate", "result", "wake", "claude", "do_not_track"], key: "claudeChannelsEnabled", gate: .controlEnabled),
        ]),
    ])

    static let conversation = SettingsPage(.conversation, "Conversation", "Show an agent session as a native transcript in place of its terminal.", symbol: "bubble.left.and.text.bubble.right.fill", tint: .green, place: .category(group: 1), sections: [
        SettingSection(nil, footer: "Experimental. The conversation view (⌥⌘J) shows an agent session as a native transcript in place of the terminal. The agent keeps running in the terminal underneath, so switching back loses nothing.", [
            .row(.conversationEnabled, "Conversation view", "Shows an agent session as a native transcript in place of the terminal", keywords: ["transcript", "chat", "gui", "experimental"], key: "conversationEnabled"),
            .row(.conversationDefaultView, "New tabs open in", "Open new agent tabs in the terminal or the conversation", keywords: ["default", "terminal", "tab"], key: "conversationDefaultView", gate: .conversationEnabled),
        ]),
        SettingSection(nil, [
            .captioned(.conversationShellCompletions, "Shell completions (tine)", "Suggests commands, flags and paths while you type after ! in the composer", keywords: ["tine", "autocomplete", "bash", "shell", "completion"], key: "conversationShellCompletions", gate: .conversationEnabled),
        ]),
    ])

    static let conversationText = SettingsPage(.conversationText, "Text", "The font, size, spacing and width of conversation text.", symbol: "textformat.size", tint: .blue, place: .subpage(parent: .conversation), sections: [
        SettingSection(nil, footer: "Code blocks, inline code and shell lines use Review's font, size and colours (Review › Diff Style).", [
            .row(.conversationStyle, "Style", "Presets that set the font, size, spacing and width together", keywords: ["preset", "clean", "spacious", "reading", "terminal"], gate: .conversationEnabled),
            .row(.conversationBodyFont, "Font", "System, monospaced or a custom font for conversation text", keywords: ["typeface", "monospaced", "text"], key: "conversationBodyFont", gate: .conversationEnabled),
            .row(.conversationBodyFamily, "Family", "The font family used when Font is Custom", keywords: ["font", "typeface", "custom"], key: "conversationBodyFamily", gate: .conversationBodyFont),
            .row(.conversationBodySize, "Size", "Conversation text size in points", keywords: ["font size", "points", "bigger", "smaller"], key: "conversationBodySize", gate: .conversationEnabled),
            .row(.conversationLineSpacing, "Line spacing", "Space between lines of conversation text", keywords: ["line height", "leading", "compact", "relaxed"], key: "conversationLineSpacing", gate: .conversationEnabled),
            .row(.conversationMessageWidth, "Message width", "Narrow, normal or full width messages", keywords: ["column", "narrow", "wide", "full"], key: "conversationMessageWidth", gate: .conversationEnabled),
        ]),
        SettingSection(nil, [
            .row(.resetConversationText, "Reset Text Settings", "Puts the conversation text settings back to their defaults", keywords: ["default", "restore"], gate: .conversationEnabled),
        ]),
    ])

    static let review = SettingsPage(.review, "Review", "Review the branch and uncommitted work beside the agent and send line comments back to it.", symbol: "plusminus", tint: .red, place: .category(group: 1), sections: [
        SettingSection(nil, footer: "Experimental. Adds Review Changes (⇧⌘R) to agent sessions. Review the branch and uncommitted work and send line comments back to the agent.", [
            .row(.reviewEnabled, "Review changes in Berth", "Adds Review Changes (⇧⌘R) with a diff of the branch and uncommitted work", keywords: ["diff", "changes", "code review", "experimental"], key: "reviewEnabled"),
        ]),
    ])

    static let diffStyle = SettingsPage(.diffStyle, "Diff Style", "The colours, font and extras of the diff and the code beside it.", symbol: "paintpalette.fill", tint: .purple, place: .subpage(parent: .review), sections: [
        SettingSection("Colors", [
            .row(.reviewColorScheme, "Color Scheme", "Match the terminal theme or use One or GitHub colours", keywords: ["colour", "theme", "dark", "light", "github", "one dark"], key: "reviewColorScheme", gate: .reviewEnabled),
            .captioned(.reviewSyntaxColors, "Syntax Colors", "Read from your active VS Code theme when Berth launches. Falls back to the terminal theme if it can’t be read or is light where the review is dark.", keywords: ["vscode", "vs code", "highlighting", "colour", "tokens"], key: "reviewSyntaxColors", gate: .reviewEnabled),
        ]),
        SettingSection("Font", [
            .row(.reviewFontFamily, "Font", "Monospaced font for diffs and code, or the terminal font", keywords: ["typeface", "monospaced", "code"], key: "reviewFontFamily", gate: .reviewEnabled),
            .row(.reviewFontSize, "Size", "Diff font size in points", keywords: ["font size", "points", "bigger", "smaller"], key: "reviewFontSize", gate: .reviewEnabled),
            .row(.reviewLineHeight, "Line Height", "Line height multiple for diffs", keywords: ["spacing", "leading"], key: "reviewLineHeight", gate: .reviewEnabled),
        ]),
        SettingSection("Editor", [
            .row(.reviewShowsMinimap, "Show minimap", "Shows an overview of the whole diff beside it", keywords: ["overview", "scroll"], key: "reviewShowsMinimap", gate: .reviewEnabled),
            .row(.reviewShowsBlame, "Show inline blame", "Shows Git blame on the caret line in the editor", keywords: ["git", "blame", "author", "annotate"], key: "reviewShowsBlame", gate: .reviewEnabled),
            .row(.reviewWrapsLines, "Wrap lines", "Soft-wraps long lines instead of scrolling sideways (⌥⌘Z)", keywords: ["soft wrap", "wrap", "long lines"], key: "reviewWrapsLines", gate: .reviewEnabled),
        ]),
        SettingSection("Preview", [
            .row(.reviewStylePreview, "Preview", "A sample diff in the chosen style", keywords: ["sample"], gate: .reviewEnabled),
        ]),
    ])

    static let reviewLayout = SettingsPage(.reviewLayout, "Layout", "How the diff, the agent terminal and the list of changes are arranged.", symbol: "rectangle.split.2x1.fill", tint: .blue, place: .subpage(parent: .review), sections: [
        SettingSection(nil, [
            .captioned(.reviewDiffLayout, "Diff layout", "Auto shows side by side from 760 pt of diff column", keywords: ["side by side", "split", "inline", "unified"], key: "reviewDiffLayout", gate: .reviewEnabled),
            .captioned(.reviewTerminalBelow, "Terminal below the diff", "Puts the agent terminal under the diff instead of beside it", keywords: ["layout", "stack", "vertical", "pane"], key: "reviewTerminalBelow", gate: .reviewEnabled),
            .captioned(.reviewChangesAsTree, "Show changes as a tree", "Lists changed files in a folder tree instead of a flat list", keywords: ["folders", "tree", "list", "files"], key: "reviewChangesAsTree", gate: .reviewEnabled),
        ]),
    ])

    static let languageServers = SettingsPage(.languageServers, "Language Servers", "Go to definition, hover and diagnostics in Review, from the servers you choose.", symbol: "curlybraces", tint: .indigo, place: .subpage(parent: .review), sections: [
        SettingSection(nil, footer: "Language servers add go to definition (⌘-click), hover and diagnostics. They and the build scripts they run execute the repository’s code. For a pull request that isn’t checked out, they run on a copy of its files kept in the cache and removed when the pull request closes.", [
            .row(.languageServersEnabled, "Enable language servers", "Go to definition, hover and diagnostics in Review", keywords: ["lsp", "diagnostics", "definition", "hover", "intellisense"], key: "languageServersEnabled", gate: .reviewEnabled),
            .row(.deletePullRequestCopies, "Pull request copies", "Deletes the cached copies of pull requests that language servers run on", keywords: ["cache", "disk", "delete", "storage"], gate: .reviewEnabled),
        ]),
        SettingSection("Servers", footer: "A server starts in the nearest folder above the file with one of its root markers, or the repository root when it has none. Commands resolve from that folder’s node_modules/.bin, then PATH.", [
            .row(.languageServerList, "Servers", "SourceKit-LSP, rust-analyzer, TypeScript and the servers you add", keywords: ["lsp", "sourcekit", "rust-analyzer", "typescript", "linter"], key: "languageServers", gate: .addLanguageServer),
            .row(.addLanguageServer, "Add Server", "Adds a language server or linter such as Biome, oxlint or ESLint", keywords: ["lsp", "linter", "biome", "eslint", "oxlint"], gate: .languageServersEnabled),
        ]),
    ])

    static let github = SettingsPage(.github, "GitHub", "Bring GitHub Projects into the launcher and move items between statuses.", symbol: "checklist", tint: .indigo, place: .category(group: 2), sections: [
        SettingSection("GitHub Projects", footer: "Adds a Project scope to the launcher. Berth asks the GitHub CLI (gh) for your projects and never writes unless you allow it below.", [
            .row(.projectsEnabled, "Show GitHub Projects", "Adds a Project scope to the launcher, grouped by Status", keywords: ["gh", "token", "auth", "permission", "scope", "read:project", "board", "kanban", "status"], key: "projectsEnabled"),
        ]),
        SettingSection("Projects", [
            .row(.projectList, "Projects", "Choose the projects the launcher shows", keywords: ["gh", "token", "auth", "permission", "scope", "read:project", "board"], key: "projectsSelected", gate: .projectsEnabled),
        ]),
        SettingSection("Changes", footer: "Adds Move To Status to project items in the launcher. This needs the broader project permission.", [
            .row(.projectsAllowsEditing, "Allow changing an item’s status", "Adds Move To Status to project items in the launcher", keywords: ["gh", "token", "auth", "permission", "scope", "project", "write", "edit", "move"], key: "projectsAllowsEditing", gate: .projectsEnabled),
        ]),
    ])

    static let browser = SettingsPage(.browser, "Browser", "Search, website data, developer tools and what agents may do in the Browser pane.", symbol: "globe", tint: .teal, place: .category(group: 2), sections: [
        SettingSection(nil, footer: "Auto page appearance follows macOS, not Berth’s theme. The Browser pane (⇧⌘B) forgets cookies and logins when Berth quits. Keep website data so logins stick for tabs opened after you change it. Pull request and issue links to GitHub open inside Berth, other GitHub links in the Browser pane. Ask shows a prompt the first time each session’s agent uses the berth browser commands, and the answer lasts until Berth quits. Developer tools let you open Web Inspector from Page Actions or with ⌥⌘I.", [
            .row(.browserSearchEngine, "Search with", "The search engine for the Browser pane’s address field", keywords: ["duckduckgo", "google", "bing", "kagi", "startpage", "engine"], key: "browserSearchEngine"),
            .row(.browserAppearance, "Web page appearance", "Light, dark or auto pages in the Browser pane", keywords: ["dark mode", "prefers-color-scheme", "light"], key: "browserAppearance"),
            .row(.browserKeepsWebsiteData, "Keep website data between launches", "Keeps cookies and logins for tabs opened afterwards", keywords: ["cookies", "login", "session", "persistent", "storage"], key: "browserKeepsWebsiteData"),
            .row(.browserDeveloperTools, "Developer tools", "Web Inspector from Page Actions or ⌥⌘I", keywords: ["inspector", "devtools", "inspect element", "console"], key: "browserDeveloperTools"),
            .row(.agentBrowserControl, "Agent browser control", "Whether agents may drive the Browser pane with berth browser", keywords: ["agent", "permission", "allow", "ask", "automation"], key: "agentBrowserControl"),
        ]),
    ])

    static let extensions = SettingsPage(.extensions, "Extensions", "Load Chrome and Safari web extensions into the Browser pane.", symbol: "puzzlepiece.extension.fill", tint: .gray, place: .subpage(parent: .browser), sections: [
        SettingSection(nil, footer: "Load an unpacked extension folder, a zip, a Chrome .crx file, or a Safari web extension from Applications. Each extension asks before it gets permissions.", [
            .row(.browserExtensionsEnabled, "Extensions", "Loads web extensions into the Browser pane", keywords: ["chrome", "safari", "crx", "add-on", "plugin"], key: "browserExtensionsEnabled"),
            .row(.browserExtensionList, "Installed extensions", "Turn installed extensions on or off and pin them to the toolbar", keywords: ["pin", "toolbar", "remove"], key: "browserExtensions", gate: .addBrowserExtension),
            .row(.addBrowserExtension, "Add Extension", "Loads an extension folder, zip, .crx file or Safari web extension", keywords: ["install", "crx", "zip", "unpacked"], gate: .browserExtensionsEnabled),
        ]),
    ])

    static let simulator = SettingsPage(.simulator, "Simulator", "Show iOS simulators in a pane and choose what agents may do with them.", symbol: "iphone", tint: .blue, place: .category(group: 2), sections: [
        SettingSection(nil, footer: "The Simulator pane needs Xcode. Its bundled helper provides a live view and handles input. Install AXe with brew install axe for agent input and as a fallback for the pane. Ask shows a prompt the first time each session’s agent uses the berth sim commands, and the answer lasts until Berth quits.", [
            .row(.simulatorEnabled, "Show Simulator in the pane switcher", "Adds the iOS Simulator pane (⇧⌘I)", keywords: ["ios", "iphone", "xcode", "simctl", "pane"], key: "simulatorEnabled"),
            .row(.agentSimulatorControl, "Agent simulator control", "Whether agents may boot and drive simulators with berth sim", keywords: ["agent", "permission", "allow", "ask", "axe"], key: "agentSimulatorControl"),
        ]),
        SettingSection(nil, footer: "This caps how many simulators can be booted at once, counting every booted device on the Mac, because each booted iPhone simulator holds memory.", [
            .row(.simulatorMaxRunning, "Maximum running simulators", "Caps how many simulators can be booted at once", keywords: ["limit", "memory", "boot"], key: "simulatorMaxRunning"),
        ]),
    ])

    static let remote = SettingsPage(.remote, "Remote", "Use this Mac’s sessions from your iPhone and your other Macs, over your own tailnet.", symbol: "iphone.gen3.radiowaves.left.and.right", tint: .pink, place: .category(group: 2), sections: [
        SettingSection(nil, footer: "Experimental. Regenerating the token disconnects every phone and Mac.", [
            .row(.remoteEnabled, "Allow remote control", "Control sessions from Berth Remote on your phone", keywords: ["phone", "iphone", "mobile", "ios", "tailscale", "berth remote", "websocket"], key: "remoteEnabled"),
            .row(.remoteTerminals, "Share sessions with your other Macs", "Lists this Mac’s sessions and terminals in Berth on your other Macs, where they open and run as if they were there. Tabs keep running when Berth quits.", keywords: ["mac", "mini", "machine", "computer", "host", "terminal", "tailscale"], key: "remoteTerminalsEnabled", gate: .remoteEnabled),
            .row(.remoteToken, "Token", "The secret Berth Remote connects with", keywords: ["password", "secret", "auth"], key: "remoteToken", gate: .remoteEnabled),
            .row(.pairIPhone, "Pair iPhone", "Shows a QR code that pairs Berth Remote", keywords: ["qr", "code", "scan", "connect"], gate: .remoteEnabled),
            .row(.copyMacLink, "Copy Link for Another Mac", "Copies the link that adds this Mac to Berth on another Mac", keywords: ["mac", "mini", "machine", "pair", "connect"], gate: .remoteEnabled),
            .row(.regenerateRemoteToken, "Regenerate Token", "Makes a new token and disconnects every phone and Mac", keywords: ["reset", "rotate", "revoke"], gate: .remoteEnabled),
        ]),
        SettingSection("Other Macs", footer: "Their sessions show in the sidebar next to this Mac’s. Berth needs to be open on them.", [
            .row(.otherMacs, "Other Macs", "The Macs whose sessions show here", keywords: ["mac", "mini", "machine", "computer", "host"], key: "otherMacs"),
            .row(.addMac, "Add Mac", "Shows another Mac’s sessions here, using the link copied there", keywords: ["mac", "mini", "machine", "pair", "connect", "link"]),
        ]),
    ])

    static let pushNotifications = SettingsPage(.pushNotifications, "Push Notifications", "Tell Berth Remote on your iPhone when a session needs you, even while it sleeps.", symbol: "bell.badge.fill", tint: .red, place: .subpage(parent: .remote), sections: [
        SettingSection(nil, footer: "Needs an APNs auth key (.p8) from the Apple developer portal. Choose it yourself, since a secret can't ship in Berth. The key stays on this Mac, only its location is stored. Notifications carry the session title and status, never transcript text.", [
            .row(.remotePushKeyFile, "Key File", "The APNs auth key (.p8) push notifications are signed with", keywords: ["apns", "p8", "push", "certificate"], key: "remotePushKeyPath", gate: .remoteEnabled),
            .row(.remotePushKeyID, "Key ID", "The APNs auth key’s ID", keywords: ["apns", "push"], key: "remotePushKeyID", gate: .remoteEnabled),
            .row(.remotePushTeamID, "Team ID", "Your Apple developer team ID", keywords: ["apns", "push", "apple developer"], key: "remotePushTeamID", gate: .remoteEnabled),
            .row(.sendTestNotification, "Send Test Notification", "Sends a push notification to every registered phone", keywords: ["apns", "push", "test"], gate: .remoteEnabled),
        ]),
    ])

    static let about = SettingsPage(.about, "About", "A terminal for your Claude Code, Codex and Antigravity sessions.", symbol: "info", tint: .gray, place: .category(group: 3), sections: [
        SettingSection(nil, [
            .row(.checkForUpdates, "Check for Updates", "Looks for a newer version of Berth", keywords: ["update", "upgrade", "version", "release", "install"]),
        ]),
    ])
}
