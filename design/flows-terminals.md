# Terminals in the sidebar: flows

Plain shells leave the bottom/right panel and become sidebar rows, selected and shown in
the terminal area exactly like Claude tabs.

## Model

- One list of open tabs (`Store.tabs`), kind `claude` or `shell`, one `selectedTabID`.
  Every surface stays mounted; only the shown ones are visible (opacity 0 and
  `isSurfaceVisible = false` for the rest): the terminal area's tab and, with the Terminal
  pane, one owned terminal of its session.
- Selection history: every change of `selectedTabID` moves that id to the front of a
  most-recently-selected list. Closing a tab removes it from the list.
- A shell tab's optional `parentTabID` links it to a Claude tab. Owned terminals open
  in the session's folder. `SavedTab.parentID` persists that link only behind `persistsTabs`.
- Owned terminals show in their session's Terminal mode: the trailing sidebar
  lists them (title, folder, ×; + is New Terminal) and the column beside the terminal area shows
  the selected one under a slim path bar (folder and title), never the terminal area. Selecting
  one (row click, ↑/↓, ⌘1 to ⌘9, ⌃⇥, the Terminal list, CLI `open-terminal` without `--background`) keeps the session's
  Claude tab in the terminal area, switches the session's pane to Terminal and shows that
  shell there. `Store.mainTabID` is the tab the terminal area shows (the selected tab, or its
  parent) and `Store.sessionTab` the session Review, the conversation view and the pane follow.
- Clicking into a visible surface selects its tab (`SelectsOnFocus`), so the sidebar
  highlight, ⌘F and Clear Terminal follow focus between the Claude surface and a pane terminal.
- A terminal's folder is its OSC 7 directory, else the folder it was opened in.
- Terminals are restored on relaunch like the panel shells were (same `openTabs` entry,
  opened in the folder they started in).

## Sidebar

- Terminals are the sidebar's Terminals segment (`Store.sidebarSegment`, design/flows-sidebar.md), a
  list under the same header as other groups: chevron, title, count, + (New Terminal). Collapse
  state is shared with the other groups (`collapsedGroups`, id `terminals`). The Sessions segment
  has no Terminals group.
- Rows in opening order. Line 1: Ghostty's title while a command runs, else the folder
  name. Line 2: the folder, abbreviated with `~`. Working dots while a command runs, else a terminal symbol in the same leading slot as session status dots, so titles align with session titles; the close button sits at the same trailing inset as a session's age.
  Same selection and hover chrome as session rows. Context menu: Close Terminal.
- Only unowned terminals appear in Terminals. Owned terminals have no sidebar rows: the
  session row shows nothing about them. Selecting an owned terminal highlights its session row.
- Sidebar order for ↑/↓, ⌘1 to ⌘9 and ⌃⇥ / ⇧⌘] lists top-level tabs only. Owned terminals are
  reached from the Terminal list, ⌘J, the Tasks pane or `berth ls`.

## Why owned terminals left the sidebar

Sources: VS Code terminal docs, Zed Terminal Threads docs, Conductor run script docs, Superset and cmux READMEs, Warp vertical tabs and CLI agent docs, Cursor forum reports, Claude Code desktop write-ups.

- Workspace-scoped terminals live in a panel of their workspace, not in the workspace list: VS Code (tabs list inside the Terminal panel), Conductor (run scripts and terminal inside the workspace), Superset (terminal tabs per workspace), Claude Code desktop (a terminal pane per session).
- The sidebar carries status, not every process: cmux and Warp show branch, PR, ports and a notification light on the workspace tab, and Warp shows third-party CLI agents as status on their tab only. Zed lists a terminal in its threads sidebar only when it is the thread itself (a Terminal Thread), which is Berth's standalone shell.
- Agent-started shells that get their own list rows pile up: Cursor users report stale agent terminal rows that outlive the command and block new ones.
- Xcode, iTerm2 and Ghostty have no session owner; their terminals are global tabs or windows, which is Berth's standalone shell.

Decision: a terminal that a session owns lives with that session (Terminal mode list, Tasks pane), and only standalone shells keep sidebar rows in the Terminals group, which already hides when empty. Rejected: one collapsed "Terminals" row per session, and a terminal count on the session row (clutter next to the age, PR and status glyphs; the Terminal pane mode shows them).

## Keys

| Key | From | Result |
|---|---|---|
| ⌘T, + on the header | anywhere | New terminal in the current folder, added to Terminals, selected and focused |
| New Terminal for Session, session row New Terminal | an open Claude tab | New owned terminal in the session folder, selected and focused; no shortcut |
| ⌘J | a Claude tab or one of its owned terminals | Toggles the session's Terminal pane. On: the most recently selected owned terminal is selected and focused; none open: a new one in the session folder. Off: the pane goes back to Changes (the column hides unless Review's panel shows) and the Claude tab is selected and focused |
| ⌘J | Harbor or nothing selected | Most recently selected terminal, selected and focused; none open: a new one in the current folder |
| ⌘J | an unowned terminal | Most recently selected Claude tab, selected and focused; none open: nothing happens |
| + in the Terminal list | Terminal mode | New owned terminal in the session folder, shown and focused |
| Terminal in the toolbar's mode switcher | a session | Terminal mode on, as ⌘J; clicking it again hides the sidebar and column |
| ⌘W | a terminal | Ghostty closes the surface; the row goes away |
| Double-click a row, ⌥⌘N, Open in Separate Window | a session or terminal | Moves the tab into its own floating window (below) |
| ⌘W | a separate window | Closes the window; the tab moves back into the main window |

Current folder: the selected terminal's folder, else the selected Claude tab's session
folder, else home.

## Focus

- Selecting a terminal (click, ⌘J, ⌘T, ⌘1 to ⌘9, ⌃⇥) focuses its surface through
  `requestFocus`, the path a sidebar click uses. ↑/↓ select without leaving the sidebar.
- Closing the launcher focuses the selected tab, whatever it is.

## Edge cases

- Closing a session tab closes all its owned terminals through `Store.close`, including
  hosted terminals. Relaunch and host reattachment re-link saved ownership; a terminal
  whose parent was not restored becomes plain.
- CLI `open-terminal` belongs to the caller's Claude tab, or an owned caller's parent.
  Other callers create plain terminals; an explicit `--cwd` still sets the folder.
- Closing the selected terminal selects the most recently selected remaining tab
  (terminal or Claude) and focuses it. An owned one selects the session's most recently
  selected remaining owned terminal, else the session. Closing a session's last owned
  terminal returns its pane to Changes. Closing a background terminal changes nothing.
- Review off: Terminal mode still shows its list and column, and the mode switcher offers only Terminal.
- `--background` owned terminals start at once although their pane is hidden: owned surfaces
  float over the split with its size while the column is collapsed.
- Relaunch opens or reattaches an owned terminal with its parent already set, so its surface
  never moves between the terminal area and the pane.
- Closing the last terminal: the Terminals segment shows no rows and selection falls back as
  above; with no tabs left the terminal area shows "No Open Session".
- ⌘J with no Claude tab while on a terminal: no-op, focus stays.
- ⌘J or ⌘T while the launcher is open: the launcher closes, then the switch happens.
- ⌘J with the Terminals list collapsed: the terminal is selected and shown; the group
  stays collapsed (its count still shows), the same as a Claude tab in a collapsed group.
- Update when idle treats any terminal running a command as busy.

## Separate windows

Double-clicking a session or terminal row, Window ▸ Open in Separate Window (⌥⌘N) or the row's Open in Separate Window menu item moves that tab into its own window. The single click on the way still selects it, so double-click adds no delay. The same terminal or Conversation moves; nothing relaunches.

- The window floats above other apps and joins every Space by default. Its toolbar's pin button toggles Float on Top. Frame and float state are remembered per session id (`separateWindows`, docs/SETTINGS.md).
- The tab's sidebar row stays where it was. Selecting it in the main window shows "In a Separate Window" with Show Window, which brings the window forward.
- The separate window becoming key selects its tab, so Review's panel, the palette and every shortcut act on it. The main window becoming key returns to its previous tab, unless its session column is open: then it keeps the moved session, so Review shows its changes. ⌘N or ⌘K from the separate window opens the launcher in the main window and brings it forward.
- A tab in a separate window counts as shown: it is marked read, never raises Needs Attention while the app is active and is never unloaded when idle.
- Closing the window, or ⌘W in it, moves the tab back into the main window. Closing the tab closes its window. Quitting behaves as before.

## Implementation notes

Moved from CLAUDE.md.

### Terminals and tabs

Terminals (`design/flows-terminals.md`): plain shells and Claude tabs share `Store.tabs` (kind `shell` / `claude`) and `selectedTabID`. Unowned shells sit in a "Terminals" group at the very top (id `terminals`, hidden when empty, + is New Terminal, row menu Close Terminal); Claude tabs sit in their session's group (row menu New Terminal and Unload Session). Owned shells carry `Tab.parentTabID`, have no sidebar rows, show in the owner's Terminal pane (`PaneHost`, `PaneTerminals`) and close with it. `SavedTab.parentID` restores the link across resumed or reattached tabs, falling back to plain when the parent is absent. `recentTabIDs` is the selection history, pushed only by `activate` and `openClaude`; closing the selected tab falls back to its first entry. ⌘J (View ▸ Toggle Terminal) toggles the session's Terminal pane from a Claude tab or its owned terminal; from an unowned terminal, Harbor or nothing it activates the most recent tab of the other kind, else the last one of that kind, and from a terminal with no Claude tab it does nothing.

⌘T (File menu, the group's +) opens a terminal in `Store.currentCwd`: the selected tab's folder (a terminal's OSC 7 directory, `TerminalViewState .workingDirectory`, else the folder it opened in; a Claude tab's session folder), else home. libghostty injects its zsh integration via `ZDOTDIR` for plain shells (verified). Terminal rows show Ghostty's title and working dots while a command runs (the integration's OSC 2), else the folder's name; line 2 is the folder. Relaunch reopens terminals in their last folder and Claude tabs (skipping locked sessions and a missing resume folder) and reselects the saved `isSelected` tab.

Claude tabs run `claude … || exec /bin/zsh -il`: a clean exit closes the tab, a failure leaves a shell with the error. That exec'd shell gets no integration (the `-c` shell already restored `ZDOTDIR`), so a dead claude tab is detected as "not live and open over 10 s"; clicking its row closes it and resumes.

### Shortcuts and the key monitor

Every `AppAction` shortcut (`AppAction.routedPastTerminal`: ⌘K ⌘N ⇧⌘F ⌘T ⌘J ⇧⌘D (Show Changes Pane, only while available) ⌥⌘K ⌃⌘1–3 ⇧⌘S ⌘S ⌘, ⌘- ⌘⇧- (and ⌃- ⌃⇧- through `AppAction.alternateShortcut`); ⌘S only while Review's Save is available; Go Back ⌘- and Go Forward ⌘⇧- (View menu and palette) only while a Review text view or the Review panel has focus and the history has somewhere to go, so otherwise ⌘- reaches the terminal (Ghostty's font decrease) and ⌃- reaches it too (readline undo); the monitor matches a shortcut's key against `charactersIgnoringModifiers` lowercased or `characters(byApplyingModifiers: [])` (⇧- arrives as `_` in the first, arrows only match the first); Settings opens via `Store.isSettingsRequested` → ContentView's `openSettings`), ⇧⌘[ ⇧⌘] ⌃⇥ ⌃⇧⇥ and ⌘1–⌘9 go through a local key monitor in `AppDelegate` (only for windows whose identifier starts with `main`; it also stamps `Store.lastKeyInput`), because a focused Ghostty surface can claim key equivalents before the menu sees them.

The generated Ghostty config unbinds Ghostty's defaults for app and tab shortcuts (⌘, ⇧⌘, ⌘N ⌘T ⌘K ⌘Q ⇧⌘F ⇧⌘D ⇧⌘W ⌥⌘W ⌘↩, ⌘1–⌘9, ⇧⌘[ ⇧⌘], ⌃⇥ ⌃⇧⇥). Tab cycling and ⌘1–⌘9 run over `Store.sidebarOrderedTabs`: terminals, pinned, then each group's tabs. Ghostty's ⌘K clear screen is Edit ▸ Clear Terminal (⌥⌘K, also in the palette), which runs the `clear_screen` binding action on `Store.focusedTerminal`. Copy, paste, font size and ⌘W shortcuts stay with Ghostty, except that while Review's panel is shown the key monitor takes ⌘W (see design/review-implementation.md); in a pane terminal ⌘W always reaches Ghostty and closes that shell. See [AppAction](../Sources/AppAction.swift) for terminal commands in the palette.

Edit ▸ Find… (⌘F, `AppAction.findInTerminal`, Ghostty's `super+f` unbound) sends `start_search`; `TerminalFindBar` (top-right glass capsule) is driven by `Store.terminalSearch`, fed by `extension TerminalViewState: @retroactive TerminalSurfaceSearchDelegate` through `Store.shared` (the package's state never conformed, so counts went nowhere). Typing sends `search:<needle>`, ↩/⇧↩ and ⌘G/⇧⌘G navigate, Esc sends `end_search`; switching tabs and Harbor end it. ⌘F in a `ReviewTextView` opens its own find bar instead (the key monitor checks it first).


#### Context routing

The context is the pane the session shows (`Store.shownPane`), not the first responder, so a shortcut does the same thing whether focus sits in the Claude terminal, the composer, the sidebar or the pane (the menu cannot see first responder, so it would lie otherwise). The monitor in `BerthApp` resolves it in one place; a shortcut with no meaning in the pane falls through to the global row. Only ⌘F outside Browser stays focus-driven (terminal find follows the focused surface, Review's find bar needs focus in the pane). Find in Page counts matches with a script over `document.body.innerText` and highlights with `WKWebView.find`, which reports no count, so the "n of m" position is tracked by the bar and can drift from the page's own order. Probes: `-snapshotShortcutsBrowser YES`, `-snapshotShortcutsFiles YES` (docs/SNAPSHOTS.md).

| Key | Browser pane | Review or Files pane | Simulator pane | Terminal, Conversation, no pane |
| --- | --- | --- | --- | --- |
| ⌘T | New Browser Tab (File menu title follows; New Terminal stays in the menu without a key) | New Terminal | New Terminal | New Terminal |
| ⌘W | Close Browser Tab; closing the last one hides the pane, never the session | Close the open file or diff tab (preview first) | Ghostty or window | Ghostty closes the surface |
| ⇧⌘T | Reopen Closed Tab | none | none | none |
| ⌘L | Open Location (focus the address) | none | Lock | none |
| ⌘R | Reload Page | none | none | none |
| ⌘[ ⌘] | Back, Forward | none | none | none |
| ⇧⌘[ ⇧⌘] | previous, next browser tab | previous, next session tab | previous, next session tab | previous, next session tab |
| ⌃⇥ ⌃⇧⇥ | next, previous browser tab | next, previous session tab | next, previous session tab | next, previous session tab |
| ⌘1–⌘8, ⌘9 | browser tab 1–8, last browser tab | session tab 1–8, last | ⌘1–⌘4 set the scale, others session tab | session tab 1–8, last |
| ⌘Y, ⌥⌘I | History, Web Inspector | none | none | none |
| ⌘F | Find in Page (`BrowserFindBar` over the page; a blank tab falls through to terminal find) | Review's find bar (focus in the pane) | terminal find if focused | terminal find |
| ⌘G ⇧⌘G, esc | next, previous match; esc closes the bar and clears the highlight | none | none | terminal find navigation |
| ⌘S | none | Save the draft | Save Screenshot | none |
| ⇧⌘H | none | none | Home | none |

Window menu titles follow the pane ("Show Next Browser Tab", "Select Browser Tab 1"), and File's Close item reads Close Browser Tab in the Browser pane.

### Session host

Session host (opt-in, Settings > General `keepsSessionsRunning`, off by default; #224): new tabs then run `berth-host new <hosts dir> <tab id> '<command>'` in the surface, which only holds a client. `berth-host` (target in `Packages/BerthCore/Sources/berth-host`, logic in BerthCore `SessionHost*`, embedded in `Contents/MacOS`) is one detached host per tab (double fork + `setsid`, owned by launchd) running `/bin/sh -c <command>` on a `forkpty` pty behind `~/Library/Application Support/<bundle id>/hosts/<first 12 hex of tab id>.sock` (0600, dir 0700; `sun_path` holds 104 bytes, a too-long path falls back to a plain tab).

One client at a time (a new attach sends `replaced`), a 256 KB scrollback ring replayed on attach (earlier terminal modes are not restored; a winsize jiggle redraws TUIs; `ReplayQueries` strips DSR, DA, XTWINOPS report, DECRQM, OSC colour and clipboard and DCS queries first, because the terminal would answer them into a shell that never asked), the exit status sent last (the client exits with it). Frames are `type u8, length u32, payload` (`HostFrame`); probe answers pids without attaching. Quit and updates leave hosts running (`Store.isTerminating` keeps client exits from hanging up); `Store.close` and idle unload send `hangUp`. `SavedTab.id` is the host key and `restoreOpenTabs` reattaches tabs whose host answers a probe before the locked, orphan and stale checks.

Hosted plain shells get Ghostty's zsh integration through `ZDOTDIR` and `GHOSTTY_ZSH_ZDOTDIR` (`Store.zshIntegrationEnvironment`), because libghostty injects it only when it launches the shell itself; without the prompt marks, resizing leaves duplicated prompts in the scrollback.

`Tab.isHosted` tabs don't count in `busySessionCount` or `Store.isIdle`. Orphaned hosts (no saved tab) aren't cleaned up.

Local Network privacy charges every process in a hosted session to the Berth that spawned the host and allows LAN connections only while that build's executable UUID matches the installed Berth, so after an update a surviving session gets "No route to host" until it is reopened; no code in the session can fix that. `berth-host new` takes the spawning build (`Store.build`, the main executable's `LC_UUID`) as a last argument and writes it to `<socket>.build`, removed when the host ends. `probeHosts` marks tabs whose record differs, or is missing (hosts from before the record), in `Store.staleTabIDs`. The toolbar then shows Reopen Session (or Reopen Terminal) for the selected tab and its stale session terminals, and File > Reopen Sessions Started Before Update reopens every stale tab (`StoreReopen`). A reopen hangs up the host, waits for it to go, and relaunches in the same tab id through `openSession(replacing:)` (Claude, Codex and Antigravity resume the same session) or `openShell` (a fresh shell in the tab's folder), so position, group, pin and title stay. It asks first when a session is mid-turn, has running background tasks or a terminal's shell has child processes, naming them. Reopen All leaves mid-turn sessions in `reopensAfterTurn` and reopens each when its turn ends.

### Agent control

Agent control (opt-in, Settings > Agent Control `controlEnabled`, off by default; #223): `ControlService` (owned by `Store`, started before tabs restore) runs a `ControlServer` on `~/Library/Application Support/<bundle id>/control/control.sock` (socket 0600, folder 0700, peer uid must equal ours, a path over 104 bytes is refused and shown in `failure`). The token is made once and saved in `control/token` (0600, `ControlEnvironment.persistentToken`), so it survives relaunches; switching control off deletes it. Tabs get `BERTH_SOCKET`, `BERTH_TAB_ID` (the full tab uuid) and `BERTH_TOKEN` through `Store.terminal(id:…)`, and hosted tabs reattached after a relaunch keep working. Only tabs that started before control was last switched off, or before the token was saved, are refused (the error says to open a new tab).

One JSON request line in, one response line out per connection (`ControlRequest`, `ControlResponse` in BerthCore; the server checks the token before the handler sees anything). The CLI is `berth-cli` (target `Packages/BerthCore/Sources/berth-cli`, embedded in `Contents/MacOS` like `berth-host`; the name avoids `Berth` on a case-insensitive volume) and Settings links `~/.local/bin/berth` to it. Parsing and output are `ControlCommand`.

- `ls [--json]`: every tab with an 8 hex id (any unique prefix resolves), kind, title, folder, session id, agent and status; `*` marks tabs the caller opened. A session's status is `LiveSession.controlState` (`working`, `idle`, `waiting:<reason>`), or `starting` until the tab has a live session and `exited` once it has none for 20 s.
- `open-terminal [--cwd] [--background] [-- cmd…]`: `Store.openShell` in the caller's folder; `--background` restores the previous selection. The command runs as `ControlExitStatus.wrapping`, which writes its status to `control/exits/<tab uuid>` before the tab ends.
- `open-session [--agent claude|codex|antigravity] [--cwd <dir>] [--background] [--json] [-- <prompt words>]` opens a session in the caller's folder or an existing folder you pass and returns its 8 hex tab id. It uses the existing checkout and the default agent unless specified. Enable the requested agent under its name in Settings > Agents. Text after `--` is the first prompt: agy takes it from its launch variable, Claude and Codex get it through `Store.deliver`, so it is submitted, never just pasted. `--background` keeps the current tab selected.
- `send <tab> <text>` to a session goes through `Store.submit`, the Conversation view's path (multi-line safe, queued while working where `sendsWhileWorking`, refused with the reason while the agent waits). A terminal tab, or `--no-enter`, gets the raw paste.
- `read <tab> [--last | --turns <n>] [--json]` (tabs the caller opened) prints the last reply or turns through `harness.readTranscript`, so it needs no session host. While the session waits it adds the pending question or approval (`readApproval`, or the open tool call for Claude); `--json` adds `state`, `turns` and `pending`.
- `wait <tab>` on a session polls `refreshLive` until the turn ends and returns `idle`, `waiting:<reason>` with the same pending text, or `exited`; `--timeout` fails non-zero. After a prompt was sent or opened with one, an `idle` reading only counts once the session was seen working, its transcript has a prompt newer than the send, or 20 s passed since the send or the first live reading (`pendingTurns`). A terminal tab keeps waiting for its command's exit status.
- `task ls [--json]` lists shown tasks with their members and open ungrouped sessions. `task new <name> [<session>...]` creates a task. `task add <task> [<session>...]` moves sessions into a task and clears their exclusions there. `task remove [<session>...]` removes sessions and excludes them from their previous task. Add and remove default to the calling session. `task rename <task> <name>` changes the name. Use a task id or unique case-insensitive name, and a session id or unique tab id prefix from `berth ls`.
- Both `open-session` and `open <path>` create independent sessions with ordinary task formation. The caller can still send to, read, wait on or close tabs it opened. While the caller sends to, reads, captures or waits on a session it opened (and for 60 s after, `ControlDrives`), `Store.controlledTabs` holds that tab and its sidebar status slot shows a `link` glyph in place of the working mark. A terminal opened by a session still uses that session as the parent.
- `open <path> [--background] [--json]` shows a folder to the user: it selects the Claude tab already in that folder (compared by `Tab.folder`), or opens one through `Store.openSession` with checkout `.main`, and returns the 8 hex id. Only a tab it opened is marked as the caller's. The path is made absolute by the CLI, must exist and be a folder; a file is refused. Opening a single file in Review's viewer is not offered: Review models exist only for the selected Claude tab with the panel shown, their documents are repo-relative and need `changes` loaded, so a file in a non-git folder has no viewer.
- `show-pr <number|url> [--repo <path>] [--json]` switches Review to Pull Requests, expands a GitHub pull request under Session pull requests and opens its first changed file in the caller’s Review panel. An owned terminal targets its parent session. A number uses the caller’s GitHub origin, falling back to the session’s origin. A URL such as `https://github.com/acme/api/pull/42` selects a clone by its GitHub origin. Use `--repo` to specify a clone. Review must be enabled in Settings. The files open as a read-only diff against the PR’s merge base and the checkout stays on its current branch.
- `review add <folder> [--base <ref>]`, `review remove <folder>` and `review folders` put another local work tree, such as a worktree on another branch, in the caller session's Review as its own group. `Store.updateReviewFolders` reads the Git changes of the folder (`ReviewGit.changes`, with `--base` as the preferred base, so a base that does not apply is refused), refuses the session's own work tree (compared by git dir), stores the root in `Store.addedReviewFolders` (`reviewAddedFolders`, behind `persistsTabs`) and `reviewRepositories(of:)` lists it after the detected repositories. The group is the same branch diff the session's own Changes shows: merge base with the default branch to HEAD, plus uncommitted. Every repository row and header except the session's own has Remove from Review (`Store.removeReviewFolder`, which also hides an auto-detected repository, `reviewHiddenRepositories`). Folders that no longer exist are dropped on the next prepare.
- `review mark <path>:<start>[-<end>] [--note <text>] ... [--json]` and `review marks clear` point at code in the caller session’s Review diff. `ControlReviewMarks.validate` runs in `ControlService.handle` before the app sees a request: up to 50 marks, relative paths without `..`, lines 1 to 1000000 on the new side, notes trimmed, stripped of control characters and capped at 500 characters. `Store.updateReviewMarks` (session must be the shown one, Review enabled) checks each path is a file inside the repo, appends the marks to `Store.reviewMarks` (in memory per session, replacing a mark with the same range), opens each file as a kept Review tab, then reveals the first mark without focusing anything. `ReviewTextView.marks` draws a very faint accent tint over the range and a `text.bubble` glyph in the gutter at its first line; hovering or clicking the glyph shows the note in the hover card. Marks survive tab switches and go on `marks clear`. `--base <ref>` (validated by `ControlReviewMarks.validate`, once, mark only) first calls `ReviewModel.setSince`, so the marks land on the diff since that ref; an unknown ref fails the call before any mark is placed (design/flows-review.md, Since). `--base last-review` is reserved for the viewer's latest submitted review on the session's PR.
- `send <tab> <text> [--no-enter]` and `close <tab>`: only tabs the caller opened (`openedBy`, in memory), so a session can't type into or close the user's terminals or other sessions.
- `wait <tab> [--timeout]`: until the exit file exists or the tab is gone; the CLI exits with that status.
- `capture <tab>`: any tab. libghostty-spm exposes no screen read on a live surface, so it reads the session host's scrollback ring through `HostFrame.dump` (a request that doesn't attach, so the tab's client isn't replaced) and strips escapes with `TerminalText.plain`; tabs not behind a host report capture as unsupported.
- When the caller sends to, captures or waits on a session tab it opened, the sidebar replaces the working dots with a link glyph for 60 seconds. A blocking wait keeps the glyph active throughout and starts the 60 seconds again when it ends. Needs-you takes precedence, and closing the child clears the state.

- `open-url <url|file> [--background] [--json]` opens an http or https page, or a local file (a `file://` URL or an absolute or relative path, resolved against the CLI's cwd, to a regular file or a folder with `index.html`), as a new tab in the caller's session browser (the Claude tab, or the parent of a terminal it opened) and switches that session to Browser mode unless `--background`.
- `berth browser tabs [--json]` lists the session browser tabs with 8 hex ids, titles, URLs and loading states. A leading `*` marks the active session tab.
- `berth browser screenshot [--tab <id>] [--out <path>] [--full-page] [--json]` writes a PNG via WebKit and prints the path. The CLI resolves relative paths against its working directory and uses a fresh temporary filename by default. Full-page captures are capped at 10000 points in height.
- `berth browser console [--tab <id>] [--since <n>] [--follow] [--json]` reads the tab’s last 500 console messages, uncaught errors, unhandled promise rejections and network failures. Sequence numbers are per tab and survive eviction. `--since` returns sequences greater than `n`, and `--follow` polls every 500 ms and prints one JSON object per line with `--json`.
- `berth browser url [--tab <id>] [--json]` prints the current URL.
- `berth browser reload [--tab <id>] [--json]` reloads the page.
- `berth browser navigate <url|file> [--tab <id>] [--json]` navigates to an http or https URL or a local file.
- `berth browser text [--tab <id>] [--json]` returns `document.body.innerText` with a truncation note at the 100000-character limit.
- `berth browser html [--tab <id>] [--selector <css>] [--json]` returns the formatted DOM for the document or the first matching element, with a truncation note at the 100000-character limit.
- `berth browser snapshot [--tab <id>] [--json]` returns an accessibility-style outline with roles, names, values, states and refs that stay stable for the life of the page, with a truncation note at the 100000-character limit.

- Browser approval (`BrowserAccess`, owned by `BrowserModel`, setting `agentBrowserControl`): before any `berth browser` or `open-url` command from a session, `ControlService.handle` calls `BrowserAccess.authorize` with the browser key (`BrowserModel.key(of:)`). `off` fails at once. A session denied this run fails with "Browser access was denied for this session". `allow` passes. `ask` queues one `AgentBrowserPrompt` alert per session as a nonmodal glass card centred over the window with a faint dim, whether or not the Browser pane is open, taking no focus and no Return or Esc shortcut (Allow for This Session or Deny), posts a notification when the app is inactive, and holds every command from that session until answered, failing after 2 minutes with a retry message and no decision. Decisions live in memory only, so they reset on relaunch. A tab an agent used shows an Agent badge; its menu, the tab context menu and the tab overview menu stop or restore access through `BrowserModel.setAgentAccess`.
- Local files load with `loadFileURL`, read access limited to the file's folder, and stay out of browser history and favicon lookups; the address field shows the path. `berth browser open [<url|file>] [--background] [--json]` shares the `open-url` path and can open a blank tab when the URL is omitted.
- Berth declares `http` and `https` (`CFBundleURLTypes`) and HTML documents (Viewer, rank Alternate) in `project.yml`, so it is listed under System Settings > Desktop & Dock > Default web browser and in Open With. `AppDelegate.application(_:open:)` calls `Store.openIncomingURL`: a new tab in the selected session's Browser pane (the last Claude tab when a shell is selected), or the New Session launcher with the URL held in `pendingIncomingURL` until `openSession` selects a session. Other schemes are ignored. Berth never sets itself as the default.
- `berth browser click <target>`, `fill <target> <text>`, `type <text>`, `press <key>`, `select <target> <value>` and `hover <target>` send DOM events. Fill replaces the current value, type enters text at the caret, and select looks up an option by value and then by label.
- `berth browser scroll (<target> | --to top|bottom | --by <px>)` scrolls an element into view or scrolls the page.
- `berth browser wait (<selector> | --text <text> | --url <substring> | --load | --ms <n>) [--timeout <seconds>]` polls about every 100 ms across navigations. The default timeout is 10 seconds. The timeout error names the condition.
- `berth browser back` and `berth browser forward` use the current tab’s history.
- `berth browser eval <js>` runs an async function body in the page world and prints the JSON serialization of its return value. It returns `null` for `undefined` and errors when serialization fails or the result exceeds 100000 characters.

Browser commands resolve the current Claude session the same way as `open-url` and only see tabs owned by that session. Pinned tabs and tabs owned by other sessions are excluded. `--tab <id>` accepts a unique id prefix within that session. By default commands use the selected session browser tab or fall back to the last session browser tab. The new commands accept `--json` and, except for `open`, `--tab <id>`. ControlService rechecks session ownership after asynchronous interaction steps.

Browser tabs reorder like Safari's: a `DragGesture` (4 pt) on a tab, pinned or session, moves it along the strip (clamped to the strip), neighbours slide aside with a snappy spring and release commits `BrowserModel.move`. There is no system drag, ghost image or drop indicator; SwiftUI can't start an AppKit drag session from a gesture, so moving a tab between pinned and session is Pin Tab and Unpin Tab in its menu. A drag that starts on the close button, the page actions or the address text while editing never drags, and a click still selects. Move Left and Move Right are in the tab menu and are VoiceOver actions. The strip does not auto-scroll while dragging (`BrowserTabReorder` in `BrowserViews.swift`).

Use **Lock to Page** in a pinned browser tab’s context menu to keep it on its current page. While the tab is on that page, links and typed addresses to other pages open in a new selected session tab, and Back or Forward can only visit variants of the locked page. The scheme, host, port and path must match. Scheme and host are case-insensitive, and query strings, fragments and a trailing slash are ignored. Initial loads and authentication redirects can continue in the pinned tab while it is away from the locked page. **Unlock** or unpinning clears the lock.

Targets are a snapshot ref such as `e12`, `text=<visible text>` (exact then partial, favoring interactive elements), or a CSS selector. Multiple matches use the first in document order and include a note. The interaction script shares the isolated `berth` WebKit world with snapshot refs and uses its native value setter for controlled inputs. Screenshots, text, HTML and snapshots wait up to 15 seconds for navigation to finish. Actions observe navigation for 300 ms, then wait up to 15 seconds for it to finish. The outcome includes the action, target, URL, title and whether the tab navigated.

- `berth sim devices|boot|shutdown|delete|screenshot|install|launch|openurl|appearance|log|snapshot|tap|type|swipe|button` drives the caller session's iOS simulator (`ControlServiceSimulator`; design/simulator-pane.md). The setting `simulatorEnabled` must be on, and `BrowserAccess(subject: .simulator)` asks once per session like the browser. A session acts on its own device only, and an agent boots only devices Berth created or the user picked. `boot` waits for `simctl bootstatus -b` (up to 180 s) and shows the pane only if the user is not typing elsewhere (`Store.canShowAgentSimulator`). `snapshot`, `tap`, `type`, `swipe` and `button` need AXe and run one AXe process per call, serialized per device. Agents use `berth sim` for every UI action and never raw `simctl` or `axe` for taps or typing.

Agents use `review mark` when the user asks where something changed and `show-pr` when the user asks to review or check out a PR in Berth. For a handoff, handover or new session the user will run, use `berth open-session --agent <agent> --cwd <dir> -- "<prompt>"` in the foreground. Include all context in the prompt and let the user take it from there. Use `delegate_task` for subagent work that reports back to the caller.

In the PR launcher, Option-Return and the Show in Review row menu apply to the selected session tab when Review is enabled. File ▸ Show Pull Request in Review… (⌥⌘R) and the plus button beside Session pull requests (in the Pull Requests scope) open a launcher where Return shows the highlighted PR. A pasted GitHub PR URL also works in that mode.

On launch, and when Agent control is switched on, `ControlInstall.refreshInstalled` rewrites a skill and SessionStart hook that Berth installed earlier when they differ from the bundled ones (atomic write, a backup of `settings.json` first), and adds the PreCompact hook beside an installed Berth SessionStart hook. It writes nothing else that is absent, and only a skill file named `berth` and a hook command starting with `ControlInstall.hookSignature`.

Settings > Agent Control installs on a click only: the symlink, `~/.claude/skills/berth/SKILL.md` (`ControlInstall.skill`) a SessionStart hook (`ControlInstall.hookCommand`, prints one line when `BERTH_TAB_ID` is set) and a PreCompact hook (`ControlInstall.compactHookCommand`, runs `berth compacting` and always exits 0, so it never blocks a compaction) merged into `~/.claude/settings.json` by `ControlInstall.settings(adding:)`: other keys kept, idempotent, unreadable or oddly shaped files refused, the old file copied to `settings.json.berth-backup`, and the sheet shows the added JSON first. `-snapshotControl` exercises it end to end.

Delegation: `berth mcp` is a stdio MCP server (`MCPServer`) that turns `berth_capabilities`, `delegate_task`, `delegate_status`, `delegate_wait`, `delegate_send`, `delegate_cancel` and `delegate_list` into `ControlRequest`s on the same socket; `ControlServiceDelegate.swift` handles them. Claude and Codex get it per launch while Agent control is on (`ControlService.mcpEnvironment` puts `BERTH_MCP_CONFIG` or `BERTH_MCP_COMMAND` in the tab, `LaunchOptions.berthMCP` adds the flags, attach launches get none), Antigravity through one global entry in `~/.gemini/config/mcp_config.json` that Settings > Agent Control writes on click. A delegate is a background session tab (`DelegateRecord`, keyed by tab id, in memory) with a `parentLink`, in the parent's task, whose prompt carries a `<berth_delegate>` block that `Handoff.message(in:)` strips. `settleAndWake` watches the live state for each turn. When the child settles, it queues a `<berth_delegate_result>` for `deliverWakes`. A child that is idle while its own background work runs (a shell or a background task) reads as working and sends nothing until that work ends; after `DelegatePolicy.backgroundWorkSeconds` (15 min) it settles anyway with a note. With Settings > Agent Control > Claude delegate results as channel events on (`claudeChannelsEnabled`, off by default), Claude parents get results as channel events, which Claude marks as not from the user: the parent's `berth mcp` declares `claude/channel` and long-polls `delegate-inbox` on the control socket, Berth answers with the queued results, and the server sends each as `notifications/claude/channel` (meta `delegate_id`, `status`). Claude delivers them between tool calls mid-turn, wakes an idle parent, and records them as channel records (design/claude-code-format.md). Claude loads a server that is not on its channel allowlist only with `--dangerously-load-development-channels server:berth`, so only tabs launched with the setting on get that flag and `BERTH_CHANNELS=1` (`ControlService.mcpEnvironment`), and without that variable `berth mcp` never polls. The flag asks for confirmation at every start; `Store.answerClaudeStart` answers it (it shows before the live session file exists, so no prompt is pasted into it). Claude evaluates no feature flags, so has no channels, while `DO_NOT_TRACK`, `DISABLE_TELEMETRY` or `CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC` is set; `berth mcp` inherits Claude's environment and then never polls, so its results take the fallback at once. The fallback, for Codex, Antigravity and Claude without channels (the setting off, or no feature flags), types the result with `Store.submit` once the parent is idle, or at once while it works when its harness takes messages mid-turn (`.sendsWhileWorking`), retrying on refusal; its note says Berth sent it and the user did not type it. A result handed to the channel with no transcript record after the parent has been idle 20 s also falls back. Codex and Antigravity have no non-user channel that reaches an idle TUI: Codex hooks add `additionalContext` and Antigravity's PreInvocation hook injects `SYSTEM_MESSAGE` steps, both only inside a running turn. A status or wait call that returns the result can satisfy delivery. The watcher stays active while the child is idle and sends a fresh result after a turn that starts on its own. A resumed child becomes active again and comes out of Done. Waiting for user input does not send a result. Needs Attention shows the top non-delegate parent with a waiting count. The waiting delegate still gets its own notification and Dock badge. Berth stores delegate session IDs beside the parent links so sidebar treatment survives a relaunch, and removes that identity when the parent link is dropped. `Store.close` drops the parent link and pending join of a session with no transcript. Codex and Antigravity delegates start without their folder-trust prompt through a per-launch override (`BERTH_CODEX_TRUST`, `BERTH_AGY_SETTINGS`) that never touches their saved settings. Claude has no launch option for it, so Berth answers "Trust this folder?" in a delegate's hidden terminal (`Store.answerClaudeStart`), and Claude remembers that answer for the folder. Worktree names end in the launch shell's pid, so delegates started in the same second get different worktrees. Limits (`DelegatePolicy`): 4 running children per parent, depth 2, one wait call at most 45 s. `delegate_task` accepts `permission: inherit` only: a plan-mode parent starts the child in plan (`--permission-mode plan`, `--mode plan`) and Codex is refused, otherwise the child starts in the harness default. A child's status stays working until its first prompt lands in its transcript (`DelegateRecord.hasLanded`), then Berth refreshes the live state before it can report the child idle. Once idle, the watcher reads cached live state and skips unchanged delegate fields. Claude gets `--mcp-config "$BERTH_MCP_CONFIG" --allowedTools "mcp__berth__*"` (plus the channel flag with the setting on) without `--strict-mcp-config`, so the user's own servers stay; Codex gets `-c mcp_servers.berth.command`, `args`, `env_vars` (`BERTH_TAB_ID`, `BERTH_SOCKET`, `BERTH_TOKEN`, because Codex filters MCP children's environment) and `default_tools_approval_mode="approve"`. Values travel in tab environment variables and the launch line only references them, so no path or JSON is interpolated into shell. Antigravity asks the user to approve each MCP call (its `mcp_config.json` drops `trust` and `alwaysAllow`). Without `BERTH_TAB_ID`, `BERTH_SOCKET` and `BERTH_TOKEN` the server answers only `initialize`, `tools/list` and `berth_capabilities` and refuses the other tools. The CLI path (`open-session --background, `wait`, `read`, `send`) still works for separate working sessions and terminals; the skill no longer describes it as delegation. The wake is a `<berth_delegate_result>` JSON block rendered as a result card or an agent-side caption in Conversation and as a `delegate-result` caption on the phone, never as the user's message; a child waiting on the user puts its parent in Needs Attention, and Stop or Unload on a parent reaches its running children (not ones the user took over).

Projects: the same server has `project_update_task` and `project_set_questions` for sessions in a Local Project (`ControlServiceProjects.swift`; validation and merging in `FolderProject`). `berth mcp` sends the `project` operation at every `tools/list` and lists the two only when Berth answers that the caller belongs to a project, so ordinary sessions never see them. Agents ask for the list once per launch, so Berth holds the answer while it restores tabs. `Store.projectMembership` matches the caller, then its ancestors (`delegationChain`: parent links of delegates and handoffs, or the pending claim of a child or parent without a session ID yet), against the project's `tabID` and `sessions`. A delegate may update tasks, and only the orchestrator may set questions. Berth refuses invalid input with a message that says what to fix and stores nothing. `Store.orchestrator(for:)` refuses to open without Agent Control, or for Antigravity without the `berth` entry in `mcp_config.json`.

Stop Delegate in the composer’s task list or Background Tasks pane interrupts the delegate, closes its tab and moves the session to Done. Closing or unloading a running delegate also moves it to Done. Both preserve its transcript and files and send the parent one `cancelled` result with the latest reply when available. Stop in the delegate’s read-only bar or Escape or Ctrl-C in its terminal interrupts the turn, sends a `cancelled` notice describing the interruption, and leaves the tab and watcher active. Earlier queued results go out first. An unexpected terminal exit reports that the tab closed. The parent’s `delegate_cancel` closes and archives the child without sending a wake, and stopping a parent suppresses interruption notices from its children.

Take Over ends the delegation without interrupting the turn. `ControlService.takeOver` cancels the watcher and releases the running slot and the parent's control of the tab, and adds the child to `Store.takenOverSessionIDs`. The child keeps its parent link or pending claim, its place in the shared task and its delegate identity, so it never becomes a separate session in the sidebar or Remote; it shows as a mark on the parent row instead (design/flows-sidebar.md). The parent gets a `takenOver` notice through the wake queue after any queued result. Status and list keep reporting the takeover, and send, wait and cancel refuse the old delegate ID.

With Keep Sessions Running, Berth stores delegate records and pending wakes together in `delegateJournal` behind `persistsTabs`. Hosted tabs reattach under their saved ids before Berth restores ownership, card state, pending claims and watchers. In-progress turns settle from their live state and transcripts, including turns that finished while Berth was closed. The save pairs each reported reply with any pending wake. A wake has a delivery id so Berth can recognize a recorded prompt after a restart during submission. A normal quit waits up to three seconds for an in-flight submission. A surviving parent gets one failure notice for a running delegate whose host is gone. A surviving delegate whose parent host is gone becomes independent, unless the user took it over. Departed delegates keep their sidebar identity, and taken-over sessions use ordinary tab restoration when their hosts are gone.

### Compacting

Claude Code reports a compaction as `busy` in `~/.claude/sessions/<pid>.json` and writes nothing to the transcript until the `compact_boundary` record at its end (40 to 60 s later), except that a typed `/compact` records its command entry at the start. `CompactionTracker` (BerthCore) turns two start signals into `LiveSession.isCompacting` for a busy session: the PreCompact hook (skipped by the hook itself when its stdin payload carries `agent_id`, which Claude Code sets only when the hook fires inside a subagent), whose `berth compacting` request reaches `Store.markCompacting` and records the transcript size, and a `<command-name>/compact` entry with no boundary or reply after it. It clears when a boundary or an assistant line appears after the recorded size (a main-session compaction writes no assistant line, so one means the mark came from an older hook that did not skip subagents), or when the session leaves `busy`. `activity` stays `.working`, so interrupt and stop logic is unchanged. Only displays read the flag: the sidebar `RowState.compacting` (the working dots tinted blue, as in the Remote list and Live Activity), the Conversation footer ("Compacting", no elapsed time), `RemoteSession.isCompacting` and the Live Activity row's `isCompacting`. Both wire fields are optional, so older apps ignore them. Without the hook, only a typed `/compact` shows it; an auto-compaction reads as Working.

### Idle unload

Idle unload (`IdleTabs.unloadable`, `Store.unloadIdleTabs`, in the 5 min poll): closes Claude tabs whose live session is `idle` with no `attachID` and untouched for longer than Settings > General `unloadIdleSessionsAfter` (Never, 1 h, 4 h default, 1 day). Touched is the latest of open time, last deselection, `lastActivity` and `statusUpdatedAt`. Spared: the selected tab, pinned sessions, the most recent Claude tab in `recentTabIDs` (⌘J's target), working, waiting, attached and dead ones. The row stays and resumes on click.

Relaunch restore skips Claude tabs whose `lastActivity` is already past the threshold (not the selected or a pinned one; an idle orphan is still ended), restored tabs have no open-time clock, and a status written within 30 s of the live file's `startedAt` (a resume) doesn't count as a change.

### File drops

File drops: AppKit picks a drag destination by registered types and ignores opacity, so `VisibleDropTerminalView` (the surfaces' platform view) unregisters its drag types while hidden; otherwise a hidden tab stacked above took the drop.

### Surfaces stay mounted

Keep every tab's `TerminalSurfaceView` mounted (opacity 0 + `isSurfaceVisible = false`); removing the view tears down the shell. `TerminalSplit` is an `NSSplitViewController` of `NSHostingController`s so surfaces are created once; Review's below-diff mode flips `isVertical` in place.

Owned shells mount in `PaneTerminals`, an overlay on the whole split, never inside the pane column: a collapsed `NSSplitViewItem` leaves the window, so a surface there gets no size and never starts its shell (a `--background` terminal would wait forever). A `TerminalSurfaceView` cannot move between hosting trees by SwiftUI make and dismantle alone, because a dismantle that removes the view from its new superview kills the shell. The one sanctioned move is a separate window: `Store.terminal` returns the tab's `attachedPlatformView` from `makePlatformView`, `SeparateWindow` holds that view strongly while it is between hierarchies, and the old tree unmounts before the new one mounts (also on close). A second surface on the same pty is a second shell.
