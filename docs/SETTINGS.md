# Settings

Berth keeps its settings in UserDefaults under the bundle id `dev.gustaf.berth` (Release and
Debug builds share it). Everything here can be set in Settings (⌘,); this guide is for changing
it from a terminal with `defaults`, for example to add a language server or linter to Review.

```sh
ID=dev.gustaf.berth
defaults read $ID reviewEnabled
defaults write $ID reviewEnabled -bool true
```

Changes apply to a running Berth without a relaunch, except where the table says otherwise.

## Settings

| Key | Type | Default | What it does |
| --- | --- | --- | --- |
| `berth.layoutAudit` | `-bool` | `false` | Audit window layout a second after each update (`Sources/LayoutAudit.swift`, docs/SNAPSHOTS.md Regression gallery) and append new violations to `~/Library/Logs/Berth/layout-audit.log`. Read at launch; off costs nothing. |
| `notifiesWhenSessionNeedsYou` | `-bool` | `true` | Notify when a session open in Berth starts waiting for you or ends its reply with a question, and when a project asks you something. |
| `unloadIdleSessionsAfter` | `-float` | `14400` | Seconds before an idle Claude tab is unloaded; `0` is never. Settings offers 3600, 14400 and 86400. |
| `startsInWorktree` | `-bool` | `false` | Start new sessions in a git repo with `claude -w`. |
| `localProjectsEnabled` | `-bool` | `false` | Show Projects in the sidebar for folder-based orchestration across repositories. |
| `sidebarPosition` | `-string` | `left` | `left` or `right`. |
| `sidebarFinishedMembers` | `-string` | `show` | What a sidebar task does with idle or finished members: `show`, `dim` or `hide` (an old `count` falls back to `show`). |
| `sidebarHistoryLine` | `-string` | `off` | Second line on history rows (custom group, repository and day sections, Snoozed, Done), and the project and branch before the live line on Active cards: `off`, or a comma-separated list of `project`, `branch` and `activity` (Settings > Sidebar > Second Line). The older single value `projectAndBranch` still reads as `project,branch`. |
| `groupingMode` | `-string` | `flat` | `flat` (Activity), `tasks`, or `repository`. Older `project` reads as `repository` and `recent` as `flat`. Read at launch; Settings > Sidebar and View ▸ Group By change it live. |
| `reviewEnabled` | `-bool` | `false` | Turn on Review (⇧⌘R). |
| `languageServersEnabled` | `-bool` | `false` | Run language servers in Review. Needs `reviewEnabled`. |
| `languageServers` | `-string` | unset | JSON array of server entries, see below. Unset means the built-ins. |
| `reviewSyntaxColors` | `-string` | `terminal` | `terminal` or `vscode` (token colours from the active VS Code theme, read once at launch, in Review and Conversation code; falls back to terminal when unreadable or light/dark differs). |
| `reviewColorScheme` | `-string` | `terminal` | `oneDark`, `oneLight`, `gitHubDark`, `gitHubLight` or `terminal` (match the Ghostty theme). |
| `reviewFontFamily` | `-string` | empty | A monospaced font family; empty uses the terminal font. |
| `reviewFontSize` | `-float` | `0` | Points; `0` uses the terminal font size. Settings offers 9 to 24. |
| `reviewLineHeight` | `-float` | `1.3` | Line height multiple, 1.0 to 2.0. |
| `reviewShowsMinimap` | `-bool` | `true` | Show the diff minimap. |
| `reviewShowsBlame` | `-bool` | `true` | Show inline Git blame on the caret line in the working-tree editor. |
| `reviewWrapsLines` | `-bool` | `false` | Soft-wrap long lines in the diff and file viewer instead of scrolling horizontally (strip button, View ▸ Wrap Lines, ⌥⌘Z, Settings > Review > Diff Style). |
| `reviewDiffLayout` | `-string` | `auto` | `auto` (side by side from 760 pt of diff column), `sideBySide` or `inline`. Settings > Review > Layout. |
| `reviewTerminalBelow` | `-bool` | `false` | Put the Claude terminal under the diff instead of beside it. Settings > Review > Layout. |
| `conversationBodyFont` | `-string` | `system` | Conversation text: `system`, `monospaced` (the terminal font) or `custom`. Settings > Conversation > Text (Style presets Clean, Spacious, Reading and Terminal write these keys together). |
| `conversationBodyFamily` | `-string` | empty | Font family used when `conversationBodyFont` is `custom`. |
| `conversationBodySize` | `-float` | `14` | Points; `0` uses the terminal font size. Settings offers 11 to 20. |
| `conversationLineSpacing` | `-string` | `relaxed` | `compact`, `normal`, `comfortable`, `relaxed` or `spacious` (line height multiples 0.9, 1, 1.15, 1.3, 1.45). |
| `conversationMessageWidth` | `-string` | `narrow` | `narrow` (680 pt), `normal` (860 pt) or `full`. |
| `reviewTerminalBelowRatio` | `-float` | `0.6` | The diff's share of the height in that layout, written by dragging the divider. |
| `reviewChangesAsTree` | `-bool` | `false` | Show Uncommitted and Committed as a folder tree instead of a list. Settings > Review > Layout. |
| `reviewBaseBranches` | `-dict` | unset | The base picked in Review's header, per repository root: `{"<root>" = {"<branch>" = "<ref>";};}`. Unset branches use the PR's base, else `gh-merge-base` or an upstream on another branch, else the nearest branch towards the default branch. |
| `windowTransparency` | `-float` | `0` | How much of the desktop shows through behind the sidebars and through the gaps around cards with Theme or Darker. The range is 0 to 0.8, with `0` opaque. Settings > Appearance. |
| `windowBackground` | `-string` | `theme` | Background behind the cards. Use `theme` for the window's chrome colour, `glass` for Liquid Glass or `darker` for the cards' theme background colour. Unknown values use `theme`. Settings > Appearance. |
| `showsHeadlessSessions` | `-bool` | `NO` | List headless `claude -p` sessions (transcripts whose `entrypoint` is `sdk-cli`) and sessions in temporary folders (`/tmp`, `/private`, `/var`) in the sidebar, tasks, Harbor and Remote. Off hides them, except a temporary one whose session or folder is open in a tab on that Mac. Settings > Sidebar > Sessions. |
| `matchesSidebarBackground` | `-bool` | `NO` | Fill the sidebar and the Review panel with the terminal theme's background (the colour the cards use) instead of the system material, in both sidebar positions, and the window background behind the cards and title bar follows it, overriding Glass. Settings > Appearance. |
| `pullRequestPrompt` | `-string` | `Summarize PR #{number} ({url}).` | First prompt of a session Berth opens for a pull request (also from an issue). `{number}`, `{url}` and `{repo}` (owner/name) are replaced; empty sends no prompt. Settings > General > Opening Prompts. |
| `issueCheckout` | `-string` | `preferred` | Where an issue without a pull request opens: `preferred` (follows `startsInWorktree`), `worktree` or `main`. Settings > General > Opening Prompts. |
| `issuePrompt` | `-string` | `Work on issue #{number} ({url}).` | First prompt of a session Berth opens for an issue. `{number}`, `{url}`, `{repo}` and `{title}` are replaced; empty sends no prompt. Settings > General > Opening Prompts. |
| `claudeChannelsEnabled` | `-bool` | `false` | Agent Control: Claude tabs opened afterwards launch with `--dangerously-load-development-channels server:berth` (Berth confirms Claude's warning) and `BERTH_CHANNELS=1`, so delegate results reach them as channel events instead of typed messages. A project's Claude orchestrator always launches this way. Needs Claude's feature flags: `DO_NOT_TRACK`, `DISABLE_TELEMETRY` or `CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC` in Claude's environment turn it off, and results fall back to typed messages. |
| `controlEnabled` | `-bool` | `false` | Agent Control: sessions in tabs opened afterwards get `BERTH_SOCKET`, `BERTH_TAB_ID` and `BERTH_TOKEN`, can run `berth`, and (Claude and Codex) get the `berth mcp` delegation and project tools on their launch line. The Antigravity install in Settings > Agent Control also adds a `berth` entry to `~/.gemini/config/mcp_config.json`. Settings > Agent Control installs the command, skill and hook. |
| `browserSearchEngine` | `-string` | `duckDuckGo` | What the Browser pane's address field searches with: `duckDuckGo`, `google`, `bing`, `kagi` or `startpage`. Settings > Browser. |
| `browserKeepsWebsiteData` | `-bool` | `false` | The Browser pane uses the default persistent website data store, so logins stick. Off, all tabs share one non-persistent store. Applies to tabs opened afterwards. |
| `browserAppearance` | `-string` | `auto` | Appearance of web pages in the Browser pane (their `prefers-color-scheme`): `auto` follows the macOS system appearance (not Berth's own), `light` or `dark` overrides it. Browser chrome always follows the app. Settings > Browser. |
| `browserDeveloperTools` | `-bool` | `true` | Enables Show Web Inspector in Page Actions and ⌥⌘I while the Browser pane has focus. WebKit applies the Inspect Element preference when a tab’s web view is created. Settings > Browser. |
| `browserExtensionsEnabled` | `-bool` | `false` | Loads the browser extensions listed in `browserExtensions` into the Browser pane (WebKit's web extension support). Off loads nothing. Settings > Browser > Extensions. design/browser-extensions.md. |
| `browserExtensions` | data | unset | JSON array of installed extensions with their on and pinned state. Settings > Browser > Extensions adds, removes, toggles and pins them. |
| `agentBrowserControl` | `-string` | `ask` | Whether agents may run `berth browser` and `berth open-url`: `ask` prompts once per Claude session (Allow for This Session or Deny, kept until Berth quits), `allow` skips the prompt and `off` refuses every command. A command waits up to 2 minutes for the answer. A tab an agent drives shows an Agent badge whose menu stops access. Settings > Browser. |
| `simulatorEnabled` | `-bool` | `false` | Shows Simulator in the pane switcher (⇧⌘I) when Xcode's `simctl` exists. The sidebar lists the Mac's simulators. AXe (`brew install axe`) adds live view and input for iOS simulators. Settings > Simulator. See design/simulator-pane.md. |
| `simulatorMaxRunning` | `-int` | `2` | Maximum running simulators in Settings > Simulator. Berth counts every booted device on the Mac before starting another. Values are clamped to 1 through 6. Stored in UserDefaults independently of `persistsTabs`. |
| `agentSimulatorControl` | `-string` | `ask` | Whether agents may boot and control a simulator: `ask` prompts once per Claude session (kept until Berth quits), `allow` skips the prompt and `off` refuses. Separate from `agentBrowserControl`, so allowing one never allows the other. Settings > Simulator. |
| `remoteEnabled` | `-bool` | `false` | Berth Remote. Turn it on in Settings, which creates the token; a `defaults write` alone does nothing. |
| `remoteToken` | `-string` | unset | The token Berth Remote authenticates with (an HMAC of a nonce, never sent). Created when you turn on Remote; Regenerate Token in Settings > Remote replaces it and disconnects every phone and Mac. |
| `remoteTerminalsEnabled` | `-bool` | `false` | Shares this Mac's sessions, terminals and simulators with Berth on your other Macs. Needs `remoteEnabled`. New tabs then run in a session host, as with `keepsSessionsRunning`. Settings > Remote. |
| `otherMacs` | JSON data | unset | The Macs whose sessions show in this Mac's sidebar: id, name and `wss` address. The name is part of their paths (`/@name/...`), so it can't be changed. Their tokens are in the Keychain. Settings > Remote > Other Macs. |
| `remotePushKeyPath` | `-string` | empty | Path of the APNs auth key (`.p8`) Remote push notifications are signed with. Only the location is stored. Settings > Remote > Push Notifications. |
| `remotePushKeyID` | `-string` | empty | The APNs auth key's ID, filled from an `AuthKey_<ID>.p8` file name. Settings > Remote > Push Notifications. |
| `remotePushTeamID` | `-string` | empty | The Apple developer team ID for APNs, filled from the app's signing team when empty. Settings > Remote > Push Notifications. |
| `appearanceMode` | `-string` | `system` | Berth's appearance: `system`, `light` or `dark`. Picks the matching half of a `light:Name,dark:Name` Ghostty theme. Settings > Appearance. |
| `claudeEnabled` | `-bool` | `true` | List and launch Claude Code sessions. Settings > Agents keeps at least one agent on. |
| `codexEnabled` | `-bool` | `false` | List and launch Codex sessions from `~/.codex`. Settings > Agents > Codex. |
| `antigravityEnabled` | `-bool` | `false` | List and launch Antigravity CLI (`agy`) sessions. Settings > Agents > Antigravity. |
| `launchModel.claude` | `-string` | empty | Model slug or alias for new Claude sessions; empty leaves it to the CLI. Settings > Agents > Claude. |
| `launchEffort.claude` | `-string` | empty | Reasoning effort for new Claude sessions; empty leaves it to the CLI. Settings > Agents > Claude. |
| `launchModel.codex` | `-string` | empty | Model slug for new Codex sessions; empty leaves it to the CLI. Settings > Agents > Codex. |
| `launchEffort.codex` | `-string` | empty | Reasoning effort for new Codex sessions; empty leaves it to the CLI. Settings > Agents > Codex. |
| `launchModel.antigravity` | `-string` | empty | A slug from `agy models` (effort included) for new Antigravity sessions. Settings > Agents > Antigravity. |
| `newSessionAgent` | `-string` | `claude` | The agent ⌘N and the launcher start: `claude`, `codex` or `antigravity`. A disabled agent falls back to the first enabled one. Settings > Agents. |
| `keepsSessionsRunning` | `-bool` | `false` | Run new tabs behind the session host so they survive quitting and updating Berth. Applies to tabs opened afterwards. Settings > General. |
| `conversationEnabled` | `-bool` | `false` | Turn on the Conversation view (⌥⌘J). Settings > Conversation. |
| `conversationDefaultView` | `-string` | `terminal` | Where new agent tabs open: `terminal` or `conversation`. Needs `conversationEnabled`. Settings > Conversation. |
| `conversationNativeTranscript` | `-bool` | `true` | Draw the Conversation's messages in an AppKit scroll view that keeps only the rows near the viewport. `false` brings back the SwiftUI list until it is removed. No settings control. |
| `conversationShellCompletions` | `-bool` | `false` | Suggest commands, flags and paths after `!` in the composer through tine (needs tine 0.1.48 running). Settings > Conversation. |
| `projectsEnabled` | `-bool` | `false` | GitHub Projects: a Project scope in the launcher, read through `gh` (`read:project`). Settings > GitHub. |
| `projectsAllowsEditing` | `-bool` | `false` | Allow Move To Status on project items (needs the `project` scope). Settings > GitHub. |
| `projectsSelected` | `-string` | `[]` | JSON array of the project node ids the launcher shows, in selection order. Written only while `persistsTabs` is on. Settings > GitHub. |
| `showsPlanUsage` | `-bool` | `false` | Show the 5-hour and weekly plan limits in the sidebar (Claude from Anthropic, Codex from its latest session). Settings > Sidebar > Usage. |
| `showsSessionUsageDivisions` | `-bool` | `false` | Divide the 5-hour bar into hours. Settings > Sidebar > Usage. |
| `showsWeeklyUsageDivisions` | `-bool` | `false` | Divide the weekly bar into days. Settings > Sidebar > Usage. |
| `usageMeterStyle` | `-string` | `rings` | The usage meter: `rings` or `grid`. Settings > Sidebar > Usage. |
| `showsUsagePercentages` | `-bool` | `true` | Show usage percentages beside the meter; `false` shows them on hover only. Settings > Sidebar > Usage. |
| `richPreviews` | `-bool` | `false` | Hover cards for pull requests and issues (checks, reviews, description) from one `gh` GraphQL call. Settings > Sidebar. |

## Terminal overrides

`~/.config/berth/ghostty` holds Ghostty settings that apply only inside Berth. It is read after your Ghostty config, so its keys win (a `theme` there also drives Berth's colours). Edit it from Settings > Terminal, or by hand; edits apply right away. Berth never creates it on its own. If Ghostty rejects the file (an unknown key, say), Berth ignores it, keeps your own config and shows the error in red in Settings.

```
font-size = 14
theme = Atom One Dark
cursor-style = bar
```

Remove a key with `defaults delete $ID <key>` to go back to its default.

## Language servers and linters

Review runs language servers for diagnostics, hover and ⌘-click go to definition. Both
`reviewEnabled` and `languageServersEnabled` must be `true`. `languageServers` is a JSON string
holding an array of entries:

| Field | Type | Default | Meaning |
| --- | --- | --- | --- |
| `id` | string | required | Unique id. An entry with a built-in's id replaces that built-in. |
| `name` | string | required | Shown in Settings, and as the diagnostic's source when the server sends none. |
| `command` | string | required | Executable name, absolute path, or `~/` path. |
| `languages` | [string] | required | File extensions (`vue`) or language ids. Ids: `javascript`, `javascriptreact`, `typescript`, `typescriptreact`, `swift`, `rust`; any other extension is its own id (`json`, `css`). |
| `arguments` | [string] | `[]` | Arguments, e.g. `["--stdio"]`. |
| `rootMarkers` | [string] | `[]` | Files that mark the server's root, e.g. `["biome.json"]`. |
| `settings` | string | none | JSON, as a string, for the server's configuration. |
| `isDiagnosticsOnly` | bool | `false` | `true` for linters: never asked for hover or definition. |
| `isEnabled` | bool | `true` | `false` turns the entry off. |

An entry that can't be read (a required field missing, a wrong type) is skipped and the others
still run. Settings > Review > Language Servers then says how many were skipped, and keeps them
(after the readable entries) when it writes the list back.

- **Built-ins.** SourceKit-LSP (`sourcekit-lsp`), rust-analyzer (`rust-analyzer`) and TypeScript
  (`typescript-language-server`) are always there. Stored entries come first, then each built-in
  whose id isn't stored. Hover and definition ask servers in that order and take the first answer;
  diagnostics from every matching server are merged.
- **Root.** For each file Berth walks up from its folder to the repository root and uses the first
  folder holding one of `rootMarkers`. If none holds one, that server doesn't run for the file.
  Empty `rootMarkers` means the repository root.
- **Command.** An absolute or `~/` path is used as is. A name is looked up in
  `<root>/node_modules/.bin`, then `PATH`, then known install folders for the built-ins (such as
  `~/.cargo/bin`), then `/opt/homebrew/bin` and `/usr/local/bin`. A script with a `node` shebang
  runs with a `node` found on `PATH`, in `~/.nvm`, Homebrew or Zed, since an app opened from
  Finder has a bare `PATH`.
- **Settings.** The parsed `settings` answer the server's `workspace/configuration` requests by
  dotted section and are sent once as `workspace/didChangeConfiguration`.
- **Pull requests that aren't checked out.** A file opened from a pull request whose branch is in
  no worktree gets servers too. Berth extracts the PR head's tree (`git archive`, read only, no
  branch, ref, worktree or fetch of its own) into
  `~/Library/Caches/<bundle id>/pr-copies/<owner>-<repo>/<number>-<head sha>/` and runs the
  servers there; the files stay read only in Review. `node_modules`, `Pods`, `.venv` and
  `vendor` are APFS-cloned from the main checkout, or symlinked to it when cloning takes over 8 s
  or the volumes differ (the servers then see the main checkout's dependencies and may write into
  them). Build output is never copied. A copy for a pull request by someone else, or from a fork,
  asks once per launch (per pull request) before any server starts; declining keeps the read-only view. Servers
  stop when the last tab of that pull request closes. A copy is deleted when its pull request is
  merged or closed (as far as Berth has seen), when a new push makes a newer one, beyond the 5 most
  recently used, or unused for 7 days; Berth checks at launch and after each new copy. Settings > Review > Language Servers shows their size and deletes them. Files
  marked `export-ignore` in `.gitattributes` are missing from a copy. Nothing is stored in
  defaults.

### Read, add, remove

Read the current entries:

```sh
defaults export $ID - | plutil -extract languageServers raw -o - - | jq .
```

Add or replace an entry by id, keeping the others (`ENTRY` from the examples below):

```sh
defaults write $ID languageServers -string "$(
  { defaults export $ID - | plutil -extract languageServers raw -o - - 2>/dev/null || echo '[]'; } |
  jq -c --argjson entry "$ENTRY" 'map(select(.id != $entry.id)) + [$entry]'
)"
```

Remove one (removing a built-in's override brings the built-in back):

```sh
defaults write $ID languageServers -string "$(
  defaults export $ID - | plutil -extract languageServers raw -o - - | jq -c 'map(select(.id != "biome"))'
)"
```

`jq` ships with macOS. The linters below resolve from the repository's `node_modules/.bin`, so
install them there (`npm i -D @biomejs/biome`, `oxlint`, or `eslint vscode-langservers-extracted`).

### Biome

```sh
ENTRY='{"id":"biome","name":"Biome","command":"biome","arguments":["lsp-proxy"],"languages":["javascript","javascriptreact","typescript","typescriptreact","json","css"],"rootMarkers":["biome.json","biome.jsonc"],"isDiagnosticsOnly":true}'
```

### oxlint

```sh
ENTRY='{"id":"oxlint","name":"oxlint","command":"oxlint","arguments":["--lsp"],"languages":["javascript","javascriptreact","typescript","typescriptreact"],"rootMarkers":[".oxlintrc.json"],"isDiagnosticsOnly":true}'
```

### ESLint

`vscode-eslint-language-server` comes from `vscode-langservers-extracted`. It lints nothing
without settings; these are the minimum:

```sh
ENTRY=$(jq -nc '{
  id: "eslint", name: "ESLint", command: "vscode-eslint-language-server", arguments: ["--stdio"],
  languages: ["javascript", "javascriptreact", "typescript", "typescriptreact"],
  rootMarkers: ["eslint.config.js", "eslint.config.mjs", "eslint.config.ts"],
  settings: ({validate: "on", nodePath: null, experimental: {}, problems: {}, rulesCustomizations: []} | tojson),
  isDiagnosticsOnly: true
}')
```

### Turn off a built-in

Store the built-in under its own id with `isEnabled` false, then run the add command:

```sh
ENTRY='{"id":"typescript-language-server","name":"TypeScript","command":"typescript-language-server","languages":[],"isEnabled":false}'
```

The other built-in ids are `sourcekit-lsp` and `rust-analyzer`.

### Relaunch

Not needed. A running Berth picks up `languageServers` and `languageServersEnabled` while Review
shows a file: new or edited entries start, and removed or disabled ones stop.

**View ▸ Show Tasks Pane** (⇧⌘A) opens the current session’s background tasks. The toolbar shows Tasks when the session has task history or Tasks is selected. This mode is available with Review off.

## Stored state

Moved from CLAUDE.md.

The session scan cache lives in `~/Library/Caches/<bundle id>/scan-claude.json` and `scan-codex.json`: per transcript path, its size, modification date and parsed `SessionSummary` (Codex also its pull request links and how far they were scanned), so an unchanged file is never parsed again. It is rebuildable, so any unreadable file or a different `ScanCache.schema` is discarded; bump the schema whenever `Transcript` or `CodexRollout` parsing changes. It is saved at most every 30 s and only when entries changed. Snapshots never write it.

The Issues and PRs lists are cached in `~/Library/Application Support/<bundle id>/item-lists.json` as `ItemListCache` JSON `{schemaVersion, pages, counts}` (`pages` is keyed by scope, state, search, filters and sort, each with its rows, next cursor, open and closed counts and `fetchedAt`). A page is fresh for 2 minutes, entries older than 7 days are pruned on write, and the file is written two seconds after a change, never by snapshots.

Browser history is stored in `~/Library/Application Support/<bundle id>/browser-history.json` as `BrowserHistory` JSON. It holds up to 5,000 entries in newest-first order, each with `url`, `title`, `visitCount` and `lastVisit`. Berth records only HTTP and HTTPS navigations, strips fragments and skips agent-driven navigations. It writes the file only when `persistsTabs` is enabled, so snapshots never write it. **Show History** (⌘Y) opens the sheet, where **Clear History** removes all entries.

The last known state of every repository Review has shown and of every pull request lookup is stored in `~/Library/Application Support/<bundle id>/repo-status.json` as `RepoStatusCache` JSON `{schemaVersion, summaries, branches, numbers}`. `summaries` is keyed by the repository folder: branch, base, ahead, behind, changed file count and a fingerprint (HEAD, index, packed refs, the branch ref and the base ref, by modification time and size). `branches` (key `owner/name` lowercased, a unit separator, the branch) and `numbers` (key `owner/name#n`) hold the pull request, its state and `fetchedAt`; the store hydrates `pullRequests` and `linkedPullRequests` from them at launch, so the sidebar pills, task cards, Review rows and Remote read one source. A lookup is fresh for 4 minutes while the pull request is open, a draft or absent, and for 6 hours once it is merged or closed; only stale lookups are fetched, one `gh` GraphQL query per batch of up to 8 repositories of one owner. Entries older than 30 days and summaries of folders that no longer exist are pruned on write. A collapsed repository row shows its summary dimmed until the repository changes (file events on the work tree, HEAD, the index and refs) or it is expanded. The file is written at most once a minute and on quit, only when `persistsTabs` is enabled, so snapshots never write it.

The sidebar is read from `~/.claude` on every change; the app persists only UI state in UserDefaults. Behind the `persistsTabs` gate (snapshots set it off, so they never write these): open tabs (`openTabs`: kind, folder, session id, `isSelected`, and the optional `isTaskTerminal` flag for reattaching an owned terminal), archived sessions (`archivedSessions`: session id to archive time), pins (`pinnedSessions`, ordered `[String]`), unread (`seenSessions`: session id to last seen), flags (`flaggedSessions`), dismissed questions (`dismissedQuestions`: session id to the question), `groupingMode`, `sidebarSegment` (`sessions`, `terminals`, `issues` or `pullRequests`, the sidebar's segmented control), `sidebarLayoutVersion` (the one-time sidebar layout migration, which also removes `showsCustomGroups` and `showsTriage`), custom groups (`customGroups`, a JSON string), Collapse/Expand All's `collapsedGroups`, `tasks` (`TaskState` JSON `{"version":1,"tasks":[…],"dismissed":[…]}`, read per task so an unreadable entry is kept on write-back), the remembered layout, written only from user drags and the same for every session (`trailingSidebarWidth`, `leadingSidebarWidth`, `panelSidebarWidth` for the Changes, Files, Browser and Terminal list, `paneSessionWidth` for the session column beside the pane, `reviewTerminalBelowRatio` for the pane height with the terminal below), the pull requests linked to the issues sessions name (`issueLinks`, JSON `{links: {"issue:owner/repo#n": [{repository, number}]}, notIssues: ["issue:owner/repo#n"]}`, at most 12 per issue, an empty list is a verified issue with no pull requests, `notIssues` are numbers that turned out to be pull requests or missing), the pull requests of each session (`sessionPullRequests`, JSON session id to `[{repository, number, root, isUnlinked}]`, newest first, at most 100 per session, `root` only for pull requests added to Review, `isUnlinked` for ones the user unlinked, merged into the transcript's `pr-link` records on every scan because transcripts are read only in their first 32 KB and last 64 KB, pruned to sessions that still exist), the installed browser extensions (`browserExtensions`, JSON `[{id, name, source: {kind: folder|zip|safari, path}, isEnabled, isPinned}]`, `isPinned` optional and default false: only pinned extensions get their own Browser header button, the rest sit under the Extensions button, read in full or ignored) and their granted permissions and match patterns (`browserExtensionGrants`, JSON keyed by extension id, restored on load; extension storage lives in `~/Library/Application Support/<bundle id>/extensions`), the folders agents added to a session's Review with `berth review add` (`reviewAddedFolders`, JSON session id to `[String]` of absolute work tree roots, dropped quietly once a folder is gone, the compared base lives in `reviewBaseBranches`), the repositories hidden from a session's Review (`reviewHiddenRepositories`, JSON session id to `[String]` of roots and repository identities, set by Remove from Review on any extra row and cleared when that repository is added again), the Browser pane's pinned tabs (`browserPinnedTabs`, JSON `[{url, title}]`) and session tabs (`browserSessionTabs`, JSON session id to `[{url, title}]`, dropped when the session is marked done), `showsReviewPanel` and `rendersMarkdown` (rendered Markdown in Review's file viewer, strip button, View ▸ Show Rendered Markdown, ⇧⌘M), `simulatorShowsDeviceFrame` (the Simulator pane's device bezel, default on, header button, View ▸ Show Device Frame), `simulatorScale` (the Simulator pane's scale as `fit`, `physical`, `point` or `pixel`, default `fit`), `handoffLinks` (JSON session id to `{source, sessionID}`, the session a harness handoff continued from, shown as the sidebar caption and the Conversation divider), `parentLinks` (JSON child session id to parent session id), `delegateSessionIDs` (array of session IDs started by `delegate_task`, pruned when the parent link is dropped), `takenOverSessionIDs` (the subset the user took over, shown as marks on the parent row, pruned with the parent link), `delegateJournal` (hosted delegate records and pending result delivery, restored after the tabs reattach), `documentTabs` (JSON review model key, the session id or `<session id>\n<repository root>`, to `{tabs: [{path, compare, pullRequest, issue, agent, isPreview}], selected}`: the open document tabs of that model, restored when the model is created; `compare` is `uncommitted`, `committed`, `commit:<sha>` or unset, and PR diffs and history are not stored), `remotePushDevices` (JSON `[{token, isSandbox}]`, the APNs device tokens phones registered over the Remote socket, at most 20, dropped when Apple reports one unregistered), `separateWindows` (dictionary session id to `{frame, floats}`: the last frame of that session's separate window as an `NSStringFromRect` string, ignored when it is off every screen, and Float on Top, default on).

Plain `@AppStorage`, not gated: `collapsedGroups` (chevron clicks), `collapsedTasks` (newline-separated ids of sidebar tasks collapsed to their header, default none), `sidebarFinishedMembers` (`show`, `dim`, `hide`: what a task does with idle members; the old `expandedTasks` key is no longer read), `sidebarHistoryLine`, `archivedExpanded`, `sidebarPosition`, `richPreviews`, `showsHeadlessSessions`, `usageMeterStyle` (`rings` by default, or `grid`), `showsUsagePercentages` (`true` by default, `false` shows percentages on hover only), `windowTransparency`, `windowBackground`, `matchesSidebarBackground`, `showsTrailingSidebar`, `settingsTab`, `notifiesWhenSessionNeedsYou`, `unloadIdleSessionsAfter`, `startsInWorktree`, `pullRequestPrompt`, `issuePrompt`, `issueCheckout`, `keepsSessionsRunning`, `controlEnabled`, `claudeChannelsEnabled`, `reviewEnabled`, `languageServersEnabled`, `languageServers` (JSON `[LanguageServerEntry]`), `reviewColorScheme`, `reviewSyntaxColors`, `reviewFontFamily`, `reviewFontSize`, `reviewLineHeight`, `reviewShowsMinimap`, `reviewShowsBlame`, `reviewWrapsLines`, `reviewDiffLayout`, `reviewTerminalBelow`, `reviewTerminalBelowRatio`, `reviewReferencesSplitRatio`, `reviewSplitRatio`, `reviewChangesAsTree`, `reviewBaseBranches` (root → branch → picked base ref; an unresolvable pick is removed on load only while `persistsTabs` is on), `remoteEnabled`, `remoteToken`, `remotePairAddress`, `remotePushKeyPath`, `remotePushKeyID`, `remotePushTeamID`, `conversationShellCompletions`, `browserSearchEngine`, `browserKeepsWebsiteData`, `browserAppearance`, `browserDeveloperTools`, `browserExtensionsEnabled`, `simulatorEnabled`, `simulatorMaxRunning`, `agentSimulatorControl`, `updateSwapFailure`; plus the window frame.

Set the meter preferences from a terminal with `defaults write dev.gustaf.berth usageMeterStyle -string grid` and `defaults write dev.gustaf.berth showsUsagePercentages -bool false`.

Review stores which repositories are expanded in `reviewRepositoryExpansion` (repository root to Boolean, behind `persistsTabs`; unset means the session's own repository is open and the others are collapsed) and the scope each session shows in `reviewScopes` (session id to `changes`, `pullRequests`, `commits`, `files` or `edited`, behind `persistsTabs`; unset picks Changes, else Edited by Session, else Pull Requests, whichever has items). It stores the remaining disclosure state in `collapsedReviewSections` behind `persistsTabs`. The comma-separated ids are `history`, `pullRequests.today`, `pullRequests.yesterday`, `pullRequests.thisWeek` and `pullRequests.older`; ids left over from the old accordions are ignored. A bare id collapses the group and `+id` opens a group that defaults to collapsed. A legacy `reviewPanelTab` of `preview`, `comments`, `files` or `graph` is applied once (`files` and `graph` pick the scope).

Agents use plain `@AppStorage` for `claudeEnabled` (on by default), `codexEnabled` and `antigravityEnabled` (off by default). `launchModel.<agent>` (model slug or alias) and `launchEffort.<agent>` (effort) apply to `claude` and `codex`, and `launchModel.antigravity` (a slug from `agy models`, effort included) to `antigravity`. Empty or unset strings leave the choice to the CLI. They seed the agent and model chip (`LaunchChip`) in the launcher, the issue and pull request hover card and the handoff row; the chip changes one launch and never these keys. `newSessionAgent` (`claude`, `codex` or `antigravity`) selects the default for ⌘N and the launcher. While the stored agent is disabled, the launcher uses the first enabled agent. Settings locks the last enabled toggle. When an agent is off, Berth hides its sessions and uses `claudeSessionIDs`, `codexSessionIDs` or `antigravitySessionIDs` to keep their stored pins, flags, archive, seen and snoozes. [Antigravity design](../design/antigravity.md).

Local Projects is off by default. Turn on Settings > General > Experimental > Projects (`localProjectsEnabled`). Point at the Projects header above Active in the Sessions sidebar and click the plus button, or choose File > New Project, and pick a folder, often the parent of your repositories. The list covers this Mac and every connected Mac that has Projects on. The project uses your default agent unless you pick another beside Browse. Creating a project trusts its folder for that agent, so its sessions there skip the trust question. A project is its orchestrator’s session: clicking it opens that session like any other, and the session is listed only under Projects. This needs Agent Control (`controlEnabled`), and for Antigravity also the skill and hook from Settings > Agent Control, because the orchestrator reports through Berth’s MCP tools. Close and reopen an orchestrator tab that was open before Agent Control was on, or before Berth was updated.

The Tasks pane shows, above Running and Finished, the work the orchestrator and its delegates report with `project_update_task` as To Do, In Progress, Blocked or Completed. It opens by itself at a project’s first task (`projectsWithShownTasks` holds the ids it did that for, behind `persistsTabs`) and then stays as you leave it. Changes isn’t available when the project’s folder isn’t a repository, and Files opens its files read-only. Reported pull requests appear under their task with their state and checks, and open in Berth. Needs You lists the decisions the orchestrator sets with `project_set_questions` until it clears them, and a new one sends a notification. When the checks of a pull request on an open task finish, or it merges or closes, Berth tells a Claude orchestrator within about 5 minutes and opens it if needed, so it can continue. This uses Claude’s channel events, which the environment variables under `claudeChannelsEnabled` turn off. Codex and Antigravity see the state the next time they update a task. These tasks belong to the project and do not change session grouping. Projects on your other Macs are in the same list with a computer symbol, also while that Mac isn’t connected. Berth Remote lists the projects of paired Macs above the sessions. A project opens its orchestrator’s session, where the Tasks button shows the same tasks and decisions. The + button starts a project, and Remove Project is in the menu you get by touching and holding its row.

Berth stores each folder, agent, tab ID, session IDs, tasks and open decisions in `folderProjects` when `persistsTabs` is on. Projects saved before tasks were stored start with an empty list. Removing a project forgets all of this and leaves the folder and transcripts intact. Disabling Projects hides the section and the project tools and keeps what is stored. Berth Server always has Projects on, whatever `localProjectsEnabled` says. It has no Settings window, so turn Agent Control on there with `defaults write dev.gustaf.berth controlEnabled -bool true` and restart it.

GitHub Projects uses `projectsEnabled`, `projectsMineOnly` and `projectsAllowsEditing` (all Booleans that default to false). `projectsSelected` stores the selected project node IDs in selection order as a JSON array of strings, with an empty selection by default. Berth writes this key only when `persistsTabs` is on. Project lists and boards are cached in memory.

Changing settings from a terminal (`defaults`, the `languageServers` JSON, linter examples): `docs/SETTINGS.md`. `languageServers` is decoded per entry (`LanguageServerEntry.stored`): unreadable entries are skipped, counted in Settings and kept when Settings writes the list back (`storage(_:keeping:)`).
