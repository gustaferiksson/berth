import Foundation

public enum ControlInstall {
    public struct SettingsError: Error, Equatable {
        public let message: String

        public init(message: String) {
            self.message = message
        }
    }

    private static let hint = "You are running inside Berth, tab %s. Use berth show-pr to show a GitHub PR in Review and berth review add <path> to show another worktree or folder. When the user asks where something changed, use berth review mark to point at it in Review. Use berth browser open to open the dev server and berth browser snapshot to find elements to interact with. To hand work to another agent session, see Delegating to a sub-session in the berth skill. Browser commands see only the current session tabs and omit pinned tabs. See the berth skill for command syntax."

    public static let hookCommand = #"[ -z "$BERTH_TAB_ID" ] || printf '\#(hint)\n' "$BERTH_TAB_ID""#

    public static let antigravityHookCommand = #"[ -z "$BERTH_TAB_ID" ] && printf '{}' || printf '{"injectSteps":[{"systemMessage":{"systemMessage":"\#(hint)"}}]}' "$BERTH_TAB_ID""#

    public static let skill = """
    ---
    name: berth
    description: Drive the Berth workspace this session runs in, from any agent (Claude, Codex or Antigravity). Delegate to a sub-session, meaning start, prompt, wait for and read the reply of another agent session, when asked to spin up another agent, hand work off or run a task in parallel. Show a GitHub PR in Review or a folder in Berth, open and interact with pages in the current session’s Browser pane, boot and drive an iOS Simulator, open and group sessions, or run and manage dev servers and tests in background terminal tabs. Only applies when BERTH_TAB_ID is set.
    ---

    # Berth

    This session runs inside a Berth tab when `BERTH_TAB_ID` is set. The `berth` CLI talks to the app over a local socket (`BERTH_SOCKET` and `BERTH_TOKEN`, both already in the environment). Tabs are named by the ids `berth ls` prints.

    - `berth ls [--json]`: every tab (terminals and sessions) with its id, kind, status, title and folder. A leading `*` marks tabs you opened. A session's status is `starting`, `working`, `idle`, `waiting:<reason>` or `exited`. With `--json` each tab also has `session` (the session id) and `agent`.
    - `berth open-terminal [--cwd <dir>] [--background] -- <command>`: opens a terminal tab in your folder (or `--cwd`), runs the command and prints the new tab's id. Use `--background` so it doesn't take focus. Without a command it opens a plain shell. The tab closes when the command exits.
    - `berth open-session [--agent claude|codex|antigravity] [--cwd <dir>] [--background] [--json] [-- <prompt words>]` opens a session in your folder or an existing folder given by `--cwd` and prints its tab id. Omit `--agent` to use Berth’s default. Use `--background` to keep the current tab selected. Text after `--` becomes the session’s first prompt. A session you open joins your task automatically. Berth creates a task for both sessions if you have none.
    - Tasks group sessions. `berth task ls [--json]` lists tasks, their members and open ungrouped sessions. `berth task new <name> [<session>...]` creates a task. `berth task add <task> [<session>...]` moves sessions into a task. `berth task remove [<session>...]` removes sessions and keeps them out of that task until explicitly added. Add and remove default to the calling session. `berth task rename <task> <name>` changes the name. Use a task id or unique case-insensitive name, and a session id or unique tab id prefix from `berth ls`.
    - `berth open <path> [--background] [--json]`: shows a folder to the user. Selects the Claude session tab already in that folder, or opens one there, and prints the tab id. The path must exist and be a folder, Berth cannot open a single file. Use it when the user asks you to open or show a project in Berth.
    - `berth open-url <url|file> [--background] [--json]`: opens an http or https page, or a local file (a file:// URL, or an absolute or relative path to an HTML file or a folder with an index.html), as a new tab in the current session’s Browser pane, so the user sees it next to the session (a dev server, a deploy preview, docs, a static index.html: pass its path, never start a local web server just to show it). `--background` adds the tab without switching the pane to Browser.
    - `berth browser tabs [--json]` lists the current session’s browser tabs with their ids, titles, URLs and loading states. A leading `*` marks the active session tab.
    - `berth browser screenshot [--tab <id>] [--out <path>] [--full-page] [--json]` saves a PNG and prints its path. Without `--out` it uses a new temporary file. Full-page screenshots are capped at 10000 points in height.
    - `berth browser console [--tab <id>] [--since <n>] [--follow] [--json]` prints recent console messages, JS errors and network failures. `--since` returns only sequences after `n`. `--follow` polls for new entries and prints one JSON object per line with `--json`.
    - `berth browser url [--tab <id>] [--json]` prints the current URL.
    - `berth browser reload [--tab <id>] [--json]` reloads the current page.
    - `berth browser navigate <url|file> [--tab <id>] [--json]` takes the tab to an http or https URL or a local file. The page can read only its own folder.
    - `berth browser text [--tab <id>] [--json]` prints the page’s visible text, capped at 100000 characters.
    - `berth browser html [--tab <id>] [--selector <css>] [--json]` prints the formatted DOM for the page or the first matching element, capped at 100000 characters.
    - `berth browser snapshot [--tab <id>] [--json]` prints an accessibility-style outline with roles, names, states and element refs, capped at 100000 characters.
    - `berth browser open [<url|file>] [--background] [--json]` opens an http or https URL or a local file like `berth open-url`. Omit the URL to open a blank tab and show the Browser pane. Use `--background` to keep the current pane and tab selected.
    - `berth browser click <target> [--tab <id>] [--json]` clicks an element.
    - `berth browser fill <target> <text> [--tab <id>] [--json]` replaces an editable element’s value.
    - `berth browser type <text> [--tab <id>] [--json]` types into the focused element.
    - `berth browser press <key> [--tab <id>] [--json]` sends Enter, Tab, Escape, Backspace, Delete, Space, ArrowUp, ArrowDown, ArrowLeft, ArrowRight, Home, End, PageUp, PageDown or a single character. Join modifiers with `+`, as in `Shift+Tab`, `Control+a`, `Meta+Enter` or `Alt+ArrowLeft`.
    - `berth browser select <target> <value> [--tab <id>] [--json]` selects an option by value, falling back to its label.
    - `berth browser hover <target> [--tab <id>] [--json]` sends pointer and mouse hover events.
    - `berth browser scroll (<target> | --to top|bottom | --by <px>) [--tab <id>] [--json]` scrolls an element into view or scrolls the page to an edge or by a signed pixel offset. Choose one mode.
    - `berth browser wait (<selector> | --text <text> | --url <substring> | --load | --ms <n>) [--timeout <seconds>] [--tab <id>] [--json]` waits for a visible CSS match, visible page text, a URL substring, page load or a duration in milliseconds. Choose one condition. The timeout defaults to 10 seconds.
    - `berth browser back [--tab <id>] [--json]` goes back in the tab’s history.
    - `berth browser forward [--tab <id>] [--json]` goes forward in the tab’s history.
    - `berth browser eval <js> [--tab <id>] [--json]` runs an async JavaScript body in the page for cases the other commands do not cover. Use `return` to return a JSON value, for example `return document.title`. Results are limited to 100000 characters.
    - `berth sim devices [--json]` lists the iOS simulators; `*` marks this session’s. `berth sim boot [<name|udid>]` boots this session’s simulator (creating one Berth owns if it has none) and shows the Simulator pane. By name it only boots a device Berth created or the user picked. `berth sim shutdown` and `berth sim delete` act on this session’s device only, and delete only on one Berth created.
    - `berth sim screenshot [--out <path>]` saves a PNG and prints its path. `berth sim install <app-path>`, `launch <bundle-id> [-- <args>]`, `openurl <url>`, `appearance light|dark` and `log [--last <n>s|m|h] [--process <name>]` wrap simctl on that device.
    - `berth sim snapshot` prints the screen’s accessibility outline with labels, ids and tap points. `berth sim tap (<x> <y> | --label <text> | --id <id>)`, `type <text>`, `swipe <x1> <y1> <x2> <y2>` and `button home|lock|side-button|siri` need AXe (`brew install axe`) and a booted device.
    - `berth show-pr <number|url> [--repo <path>] [--json]` expands a GitHub pull request in the current session’s Review panel and opens its first changed file. A number uses the origin of your current repo or `--repo`. For a URL such as `https://github.com/acme/api/pull/42`, Berth looks for a matching local clone. Use `--repo` if the clone is elsewhere.
    - `berth review mark <path>:<start>[-<end>] [--note <text>] ... [--base <ref>] [--json]` opens each file in the current session’s Review diff, scrolls to the first mark and marks the line ranges with a faint tint and a note icon in the gutter. Hovering the icon shows the note. Paths are relative to the session’s repo and line numbers are on the new side of the diff. A `--note` belongs to the mark before it. Pass up to 50 marks in one call, with notes up to 500 characters. The session must be the one shown in Berth. `--base <ref>` (a commit, tag or branch) first narrows Review to what changed since that ref, so marks land on the diff against it; the header shows `since <sha>` and the user clears it there.
    - `berth review marks clear [--json]` removes all marks for the session.
    - `berth review add <folder> [--base <ref>] [--json]` adds another local folder, such as a worktree on a different branch, to the current session’s Review as its own group. It shows the whole branch as one diff: everything since the merge base with the default branch (or `--base`), committed and uncommitted. The folder must be inside a Git work tree and not the session’s own folder. Adding it twice does nothing. `berth review remove <folder>` takes it out again and `berth review folders [--json]` lists the added folders. Berth keeps them for the session.
    - `berth send <tab> <text> [--no-enter]`: sends text to a tab you opened. A session gets it like a message typed in Berth (multi-line safe, queued while the agent is working where it supports that, refused with the reason while it waits on an approval). A terminal gets the text typed and Return pressed. `--no-enter` only types it.
    - `berth capture <tab>`: prints the tab's recent output. Works only for tabs running behind Berth's session host ("Keep sessions running when Berth quits" on); otherwise it reports that capture is unsupported.
    - `berth read <tab> [--last | --turns <n>] [--json]`: prints the last reply of a session tab you opened, or its last `n` turns (prompt and reply). It adds a `[working]` or `[waiting]` line when the reply may be incomplete or a question or approval is pending. `--json` adds `state`, `turns` and `pending`. It reads the transcript, so it works without the session host.
    - `berth wait <tab> [--timeout <seconds>]`: for a terminal, blocks until its command exits and exits with its status. For a session, blocks until its turn ends and prints `idle`, `waiting:<reason>` (it needs an answer in Berth, `read` shows the question) or `exited`. A timeout exits non-zero.
    - `berth close <tab>`: closes a tab you opened.

    Sending to, reading, capturing output from or waiting on a session you opened shows it as controlled while it is working.

    ## Delegating to a sub-session

    When the user asks you to start a sub-session, delegate, hand off or spin up another agent, do it through Berth instead of a subagent or a new process:

    If your tools include `delegate_task` (Berth's MCP server), prefer it: it returns at once, Berth messages you the result when the delegate finishes, and you do not poll. The steps below are the fallback.

    1. `berth open-session [--agent claude|codex|antigravity] --background -- "<prompt>"` prints the tab id and sends the prompt once the agent is ready. Put everything the sub-session needs in the prompt, it doesn't see this conversation.
    2. `berth wait <tab> --timeout 1800` blocks until it is `idle` or `waiting:<reason>`.
    3. `berth read <tab>` prints its reply. If it was `waiting`, the question is printed and only the user can answer it in Berth.
    4. `berth send <tab> "<follow-up>"` and repeat from step 2.
    5. `berth close <tab>` when you are done.

    When the user asks to see work from another worktree or folder in Review, run `berth review add <path>`. When the user asks to review or check out a PR in Berth, use `berth show-pr` to show it in their current tab. If the user asks for a separate working session, open it with `berth open-session --cwd <worktree> --background -- "<prompt>"` so each session shows in the sidebar.

    When the user asks where something changed (for example "where were the lib changes?"), mark it instead of only listing paths, then say briefly what you marked. Give each mark a note that says why the lines matter. Clear stale marks first with `berth review marks clear`. When the user asks what changed since a commit, mark with `--base <that ref>`. For "since my last review" use `--base last-review`, which resolves to the user's latest submitted review on the session's pull request.

    ```sh
    berth review mark src/auth.ts:42-60 --note "Token refresh now retries once" src/api.ts:12 --note "New 401 handler"
    ```

    Run `berth browser open <dev server url>`, then `berth browser snapshot`. Act on the refs it reports with commands such as `berth browser click e12` or `berth browser fill e7 "text"`. Check the result with `berth browser screenshot` or `berth browser console`.

    Targets accept a snapshot ref such as `e12`, `text=<visible text>` or a CSS selector. Text targets prefer exact matches, then partial matches, and favor interactive elements. Take a new snapshot if a ref is stale. When multiple elements match, the outcome reports that Berth used the first in document order.

    Browser commands see only the current session’s tabs and omit pinned tabs. `--tab` accepts a unique id prefix. When omitted, Berth uses the selected session tab or falls back to the last session tab.

    The first browser command in a session may wait up to 2 minutes while the user approves it in Berth. Don't retry it meanwhile. If it fails because access was denied or agent browser control is off, tell the user instead of retrying.

    Use `berth sim` for every UI action on the simulator (boot, tap, type, swipe, snapshot), never raw `simctl` or `axe` for taps or typing, so the user sees the same device in Berth’s Simulator pane. Raw `simctl` and `xcodebuild` are fine for building, installing and reading logs. Snapshot first, then tap by `--label` or `--id`. The first sim command in a session may wait up to 2 minutes for the user’s approval and AXe’s first call can take 15 seconds, so don’t retry meanwhile. If access was denied or the Simulator is off, tell the user.

    You can only send to and close terminal and session tabs you opened. Close them when you are done with them. Output of a command that has exited is gone, so redirect it to a file if you need it.
    """

    public static let compactHookCommand = #"[ -z "$BERTH_TAB_ID" ] || grep -q '"agent_id":' || berth compacting >/dev/null 2>&1; true"#

    private static let hookSignature = #"[ -z "$BERTH_TAB_ID" ] ||"#

    private static let antigravityHookName = "berth"

    private static func hooks(for agent: Agent) -> [(String, String)] {
        agent == .claude ? [("SessionStart", hookCommand), ("PreCompact", compactHookCommand)] : [("SessionStart", hookCommand)]
    }

    /// Brings a skill and hooks that Berth installed earlier up to date, adding the PreCompact hook beside an installed SessionStart one. Installs nothing else that is absent.
    public static func refreshInstalled(skillFile: URL, settingsFile: URL, agent: Agent = .claude) throws {
        if let installed = try? String(contentsOf: skillFile, encoding: .utf8), installed.contains("\nname: berth\n"), installed.contains("BERTH_TAB_ID"), installed != skill {
            try Data(skill.utf8).write(to: skillFile, options: .atomic)
        }
        guard let existing = try? Data(contentsOf: settingsFile), let refreshed = agent == .antigravity ? refreshedAntigravityHook(in: existing) : refreshedHook(in: existing, agent: agent) else { return }

        let backup = settingsFile.appendingPathExtension("berth-backup")
        try? FileManager.default.removeItem(at: backup)
        try FileManager.default.copyItem(at: settingsFile, to: backup)
        try refreshed.write(to: settingsFile, options: .atomic)
    }

    private static func refreshedHook(in settings: Data, agent: Agent) -> Data? {
        guard var root = (try? JSONSerialization.jsonObject(with: settings)) as? [String: Any], var hooks = root["hooks"] as? [String: Any], hooks["SessionStart"] is [[String: Any]] else { return nil }

        var isChanged = false
        for (event, current) in Self.hooks(for: agent) {
            guard var groups = hooks[event] as? [[String: Any]] else { continue }

            for group in groups.indices {
                guard var entries = groups[group]["hooks"] as? [[String: Any]] else { continue }

                for entry in entries.indices {
                    guard let command = entries[entry]["command"] as? String, command.hasPrefix(hookSignature), command != current else { continue }

                    entries[entry]["command"] = current
                    isChanged = true
                }
                groups[group]["hooks"] = entries
            }
            hooks[event] = groups
        }
        let installsSessionStart = (hooks["SessionStart"] as? [[String: Any]])?.contains { ($0["hooks"] as? [[String: Any]])?.contains { ($0["command"] as? String)?.hasPrefix(hookSignature) == true } == true } == true
        if agent == .claude, installsSessionStart, hooks["PreCompact"] == nil || hooks["PreCompact"] is [[String: Any]], !contains(compactHookCommand, in: hooks["PreCompact"]) {
            hooks["PreCompact"] = (hooks["PreCompact"] as? [[String: Any]] ?? []) + [["hooks": [["type": "command", "command": compactHookCommand]]]]
            isChanged = true
        }
        guard isChanged else { return nil }

        root["hooks"] = hooks
        return try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    private static func contains(_ command: String, in groups: Any?) -> Bool {
        (groups as? [[String: Any]])?.contains { ($0["hooks"] as? [[String: Any]])?.contains { $0["command"] as? String == command } == true } == true
    }

    private static func antigravityRoot(of existing: Data?) throws -> [String: Any] {
        guard let existing, !existing.allSatisfy(\.isASCIIWhitespace) else { return [:] }
        guard let parsed = (try? JSONSerialization.jsonObject(with: existing)) as? [String: Any] else {
            throw SettingsError(message: "hooks.json isn't a JSON object, so Berth left it alone")
        }

        return parsed
    }

    private static var antigravityEntry: [String: Any] {
        ["SessionStart": [["type": "command", "command": antigravityHookCommand]]]
    }

    private static func isAntigravityHook(_ value: Any?) -> Bool {
        ((value as? [String: Any])?["SessionStart"] as? [[String: Any]])?.contains { $0["command"] as? String == antigravityHookCommand } == true
    }

    private static func refreshedAntigravityHook(in existing: Data) -> Data? {
        guard var root = try? antigravityRoot(of: existing), let current = root[antigravityHookName] as? [String: Any], let handlers = current["SessionStart"] as? [[String: Any]], handlers.contains(where: { ($0["command"] as? String)?.hasPrefix(hookSignature) == true }), !isAntigravityHook(current) else { return nil }

        root[antigravityHookName] = antigravityEntry
        return try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    public static func settings(adding existing: Data?, agent: Agent = .claude) throws -> Data {
        if agent == .antigravity {
            var root = try antigravityRoot(of: existing)
            guard !isAntigravityHook(root[antigravityHookName]) else { return existing ?? Data() }

            root[antigravityHookName] = antigravityEntry
            return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        }

        var root: [String: Any] = [:]
        if let existing, !existing.allSatisfy(\.isASCIIWhitespace) {
            guard let parsed = (try? JSONSerialization.jsonObject(with: existing)) as? [String: Any] else {
                throw SettingsError(message: "settings.json isn't a JSON object, so Berth left it alone")
            }

            root = parsed
        }
        guard root["hooks"] == nil || root["hooks"] is [String: Any] else {
            throw SettingsError(message: "settings.json has hooks in a shape Berth doesn't recognise, so it left them alone")
        }

        var hooks = root["hooks"] as? [String: Any] ?? [:]
        for (event, _) in Self.hooks(for: agent) {
            guard hooks[event] == nil || hooks[event] is [[String: Any]] else {
                throw SettingsError(message: "settings.json has hooks in a shape Berth doesn't recognise, so it left them alone")
            }
        }

        let missing = Self.hooks(for: agent).filter { !contains($0.1, in: hooks[$0.0]) }
        guard !missing.isEmpty else { return existing ?? Data() }

        for (event, command) in missing {
            hooks[event] = (hooks[event] as? [[String: Any]] ?? []) + [["hooks": [["type": "command", "command": command]]]]
        }
        root["hooks"] = hooks
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    public static func hasHook(in settings: Data?, agent: Agent = .claude) -> Bool {
        guard let settings, let root = (try? JSONSerialization.jsonObject(with: settings)) as? [String: Any] else { return false }
        guard agent != .antigravity else { return isAntigravityHook(root[antigravityHookName]) }
        guard let hooks = root["hooks"] as? [String: Any] else { return false }

        return Self.hooks(for: agent).allSatisfy { contains($0.1, in: hooks[$0.0]) }
    }

    /// What the install adds to settings.json, for the confirmation.
    public static func hookPreview(for agent: Agent = .claude) -> String {
        let entry: [String: Any] = agent == .antigravity ? [antigravityHookName: antigravityEntry] : ["hooks": Dictionary(uniqueKeysWithValues: hooks(for: agent).map { ($0.0, [["hooks": [["type": "command", "command": $0.1]]]]) })]
        let data = try? JSONSerialization.data(withJSONObject: entry, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return data.map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}

private extension UInt8 {
    var isASCIIWhitespace: Bool { self == 0x20 || self == 0x0A || self == 0x0D || self == 0x09 }
}
