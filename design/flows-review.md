# Review mode: flows

Opt-in mode to review an agent's branch without leaving Berth, and to send line comments
back into the same Claude session. Strictly native (SwiftUI and TextKit, no web view).
## Model

- Opt-in: Settings > Review toggle, off by default (`@AppStorage` `reviewEnabled`). Off
  means nothing exists: no menu item, palette action, toolbar control or shortcut, and
  every `ReviewModel` is dropped.
- Review is a panel at the window edge the sessions sidebar doesn't use, plus a diff column
  beside the terminal on the panel's side (`design/review-panel.md`, layer 1). Panel
  visibility is window state (`Store.showsReviewPanel`, persisted behind `persistsTabs`), not a
  mode: selecting another tab or session keeps it and the panel follows the selected Claude
  tab; an unowned terminal tab shows "Select a Session" and an owned one shows its session. Harbor hides the panel and the diff. It
  is not a tab kind, so `Store.tabs` and `openTabs` persistence are untouched, and the
  terminal surfaces are never re-hosted (`-snapshotReviewSurfaces` proves it).
- Two compares, both from `ReviewGit.changes(in:)`: Uncommitted (HEAD to the working tree,
  untracked files included) and Committed (the merge base of the base and HEAD to HEAD). On
  the default branch, or with no base, there is no Committed compare. A path can be in both.
  Plus the repository's files (`ReviewGit.files(in:)`, `git ls-files --cached --others
  --exclude-standard`), each openable as a plain file.
- Configured base, first hit wins: `branch.<b>.gh-merge-base` (the key `gh` writes), then
  `@{upstream}` when it names a different branch; remote refs preferred. Default branch, first hit
  wins: `origin/HEAD`, `origin/main`, `origin/master`, `main`, `master`. Without a configured base
  it is the default branch; the current branch is the default branch when it is the configured base.
- Base candidates (`ReviewChanges.bases`, for stacked branches): local and `origin/` branches between
  the merge base with the default branch and HEAD (`git for-each-ref --merged=HEAD --contains=<merge
  base>`), without the current branch, its `origin/` twin and refs at HEAD or at the merge base; a
  local branch at the same commit as its `origin/` twin shows once, as the remote. Each carries its
  distance (`rev-list --count <ref>..HEAD`), `origin/` refs first, then local branches, each nearest first, and the default branch always comes last.
- Base, first hit wins (`ReviewChanges.baseReason`): the user's pick (`reviewBaseBranches`, per
  repository root and branch), the PR's base branch (`baseRefName`, as `origin/<name>` else `<name>`),
  the configured base when it isn't the default branch, each only while it shares history with HEAD,
  then the first candidate (the nearest `origin/` one, a local branch only when there is none), then the default branch. A pick that no longer resolves is removed.
  Everything below that says base uses this one: the Committed compare, ahead and behind, the
  commits, the branch total and Create Pull Request.
- A background `git fetch` of the configured base (the default branch without one) runs at most
  every 15 s per repository; other bases are compared as they are locally.
  A failure falls back to local refs and shows a warning icon in the header.
- State lives in a `ReviewModel` per session (`Store.reviewModels`, created when the panel
  shows the session): changes, branch status, file tree, open tabs, loaded contents, unsaved
  drafts and comments, so
  they survive switching sessions and hiding the panel. Closing the session's tab drops it. While any model has unsaved
  drafts, `Store.isIdle` is false (no update restart).

## Layout

- The toolbar’s `plus.forwardslash.minus` icon toggles Review when enabled.
- The panel header is a path bar: folder symbol and repository name, then the branch, base menu, Since
  menu, warnings, tree toggle and Refresh. Under it a pull request strip (state glyph, title, `#n`, state
  chip, review state, added and removed lines; opens the PR's page). A branch without a PR shows "No pull
  request", a Create button (Create Pull Request, own repository only) and the commits ahead of the base; the
  default branch shows no strip. Under the strip the scope bar (`ReviewScope.swift`) switches what the list shows, one scope at a time at
  full height: Changes (Uncommitted and Committed as two plain subheadings), Pull Requests (the linked
  issue, the branch PR or its empty state, Stack, Review Threads, then Session pull requests), Commits,
  Files and Edited by Session. Each segment is an icon with a count, and its tooltip and accessibility
  label carry the name. There are no section accordions. Commits and Files need the session's own repository;
  Edited by Session is hidden while another repository is drilled into, and a single PR drilled into shows only its changes, without the scope bar. The comments bar sits below the list.
- Scope: `Store.reviewScopes` (session id to scope, behind `persistsTabs`, docs/SETTINGS.md) remembers the
  pick. Unset, the list opens on Changes, else Edited by Session, else Pull Requests, whichever has items. ⌃1 to
  ⌃5 in the focused list switch scopes (⌘1 to ⌘9 stay session tabs, ⌃⌘1 to ⌃⌘4 stay Group By); the list stays
  focusable when a scope has no rows. Opening a file from Files (Reveal in Files), Show Pull Request in Review
  and the PR card's thread count switch to the scope that shows them. An empty scope shows a centred
  message. This replaced the Jump to Section menu and ⌥↓ and ⌥↑, which the bar makes redundant (⌥ with the
  arrows now steps files like plain arrows).
- All repos (a session outside a task with added folders): Changes holds one plain repository header per repository (own repository open, every
  other one collapsed to its header row with name, "N files", branch and pull request chips; remembered per
  root in `reviewRepositoryExpansion`, behind `persistsTabs`), each with its branch card, threads and
  change rows; a repository's own pull request card sits in its Changes section. A thread jump or opening a file in a collapsed repository expands it.
- Overview (signed off in `design/research/review-overview/`): a session in a task opens Review on the overview instead of the strip and scope bar. The header reads "Overview" with the tree toggle and Refresh. The task's issue comes first as a card (state chip, number, the sessions touching it, title) with its pull requests nested under a hairline: state glyph, title, then `#n`, the repository in the merged colour and the review state in its own colour (the repository only when the PRs span several), added and removed lines (`PullRequest.additions` and `deletions`, from the PR batch). Open PRs come first, then the newest merged or closed ones up to three rows, and the rest fold into one "N merged, N closed" row. "Other issues" lists the task's other issues the same way in primary-first order (task issue, then the PR's closing issues, typed, created, then any other closing issue of a session PR; `ReviewIssueSections.groups` in BerthCore, where a PR's `closingIssues` or the issue it was linked from is the only link), "Other pull requests" the PRs that close no issue, and "Repositories" one card with a row per repository (folder, name, head → base, added and removed lines against the base, chevron) and Add Folder. Clicking a repository drills into it. Clicking a PR drills into its checkout when its head is the checked-out branch, else into the PR alone, whose files load through `loadPullRequestFiles` (the Pull Requests path for PRs without a checkout); a PR drilled into alone hides the scope bar and shows only its changes, under a Committed header with the count. The pick is `ReviewRepoSelection` (root and PR number) in `Store.reviewRepoTabs`, in memory per task; unset is the overview. Drilled in, a back row "Overview" sits above the path bar. Typing in the filter on the overview lists matching changed files across every repository. Sessions without a task skip the overview.
- Repositories: a session's Review lists one row per repository, named after its main checkout (`ReviewRepository.name`, through `RepositoryRoot.resolve`, never the worktree folder). A worktree replaces the repository's detected row, and a task's or issue's PR whose head branch is checked out in a local worktree (`git worktree list`, cached in `Store.reviewWorktrees`) is shown from that worktree instead of the main checkout (`worktreeOnPullRequestBranch`). A manual choice wins. Right-click a row or header: Remove from Review (all but the session's own repository), Show Worktree (the repository's other worktrees), Check Out PR #n (`PullRequestCheckout`, for linked open PRs without a worktree) and Add Folder, which lists known worktrees and folders and ends in an open panel. The repo list's last row is Add Folder…, and the list stays up after the last extra is removed so the folder can be added back. Failures show an alert.
- Filter (`ReviewModel.fileFilter`, always shown under the bar): ⌘F in the focused list focuses the field, ↓
  returns to the list, Esc clears. It filters the current scope: changed files across repositories in Changes,
  titles and numbers in Pull Requests, subjects in Commits (History hides), paths with their folders opened
  in Files, and paths in Edited by Session, or shows "No matching" text.
- Subheadings show a count and have 8 pt above them. Headers stay plain list rows, not sticky. A flat
  change row shows the folder after the file name, so two files with the same name read apart; tree rows
  rely on indentation.
- Issue pull requests (`Store.issuePullRequestLinks`): every issue a session names (typed URL, a short ref verified as an issue, created issues, closing issues of its PRs; at most 3) lists the pull requests linked to it, open first, then merged, then closed, from one `gh api graphql` timeline query per issue (`IssuePullRequests`, the launcher's query; at most 12 kept). `Store.refreshIssueLinks` runs it from `refreshPullRequests`: serial, 6 per pass, again after 10 minutes (1 minute after a failure), a number that is a pull request or missing is remembered as not an issue. Results are kept in `issueLinks` (`IssueLinkMemory`, docs/SETTINGS.md), so a relaunch or a missing `gh` keeps them. The links join the `linked` batch for state, checks and review decision. In Pull Requests they show under the issue card as "Issue Pull Requests" (in a task, in the PR's issue group), cross-repo ones with their repository, and count in the scope bar and the task card; a PR in a repository without a local checkout still shows (its files need the checkout). Sessions also pick up PRs they work on by `gh pr view|diff|checkout|review|checks|comment N --repo X` or a PR URL in a Bash, REPL or WebFetch call (Claude), a `function_call` (Codex) or a `run_command` (Antigravity): `SessionSummary.referencedPullRequests`, listed under Session pull requests and ignored at 6 or more. Neither set enters `SessionSummary.pullRequests`, so the sweep rule and Review's repository stack are unchanged.
- Session pull requests keep open and draft ones on top. With more than five merged or closed
  ones, those group by the day they finished (Today, Yesterday, This Week, Older, collapse ids
  `pullRequests.<bucket>`, Older starts collapsed), five rows per group and a "N more" row. The
  selected or expanded pull request stays visible in a capped or collapsed group. The set per
  session survives restarts (`sessionPullRequests`, docs/SETTINGS.md). Unlink Pull Request
  (`Store.setUnlinked`, undoable) hides one from the session everywhere, also when it is found by
  branch, until `berth show-pr` shows it again.
- Uncommitted and Committed appear when they have files. Rows show a coloured status letter,
  a monospaced file name and nonzero line counts at the right edge. Click to open the compare.
  ⌘-click or use the hover Open File button to open the working-tree file. Deleted files only
  open the compare.
- Edited by Session (scope, count, follows the Changes tree
  or flat toggle, home-relative paths with `~`): the files the session wrote through Edit, Write,
  MultiEdit or NotebookEdit (`TranscriptEdits.existingFiles`, from the local transcript only,
  Claude sessions only, subagent lines skipped) that exist and that no loaded Uncommitted or
  Committed list shows by resolved absolute path across Review’s repositories, including local
  clones linked by pull requests from the session or its task members.
  It covers non-git folders, git-ignored files and files in repositories with nothing
  to diff. A file that no longer exists is dropped, not dimmed: it can't be opened. In a session
  whose folder isn't a git repository the panel shows this section instead of "No Git
  Repository". It is hidden while a task's single repository tab is picked. The transcript scan
  is incremental (`Store.refreshEditedRepositories` keeps the byte offset per session and parses
  only lines that mention a tool use of those tools), so `Store.editedFiles` follows every
  transcript change. A row opens the file read-only as plain content through the same
  `ReviewModel.open` and diff pane, in a per-session `ReviewModel` (`ReviewModel()`,
  `isSessionFiles`, key `Store.sessionFilesRoot`) whose paths are absolute minus the leading
  slash. There is no diff against HEAD: an unlisted file in a repository has none by
  construction (ignored, or equal to HEAD or the base). No comments or edits there; Remote is
  unchanged.
- Files shows the repository tree with folders first. A row opens its Uncommitted compare when
  available, otherwise the plain file. Reveal in Files switches to Files, expands the parent folders
  and scrolls to the row. While Files shows, it follows the working path.
- Commits shows the branch’s commits and a History disclosure for the graph. On the default
  branch, the graph appears directly and starts with 10 rows. On a feature branch, it shows
  through the merge base when that commit is in the loaded page and starts with 10 rows otherwise.
  Show More reveals up to 20 more rows and fetches another page when needed. Select a commit to
  show its changed files and preview the first diff. See `Sources/ReviewGraphView.swift`.
- Refreshing: the panel reloads its lists on its own when the repository changes on disk. While
  the panel shows a model (not while hidden or under Harbor; showing it again reloads), one
  FSEvents watcher in `Store` covers the repository root and the common git dir (`git rev-parse
  --git-dir --git-common-dir`). Inside the git dirs only the own git dir's `HEAD` and `index`,
  `packed-refs` and `refs/` (not `.lock`) count, so other worktrees' entries don't; in the working
  tree, paths under directories git reports as ignored (`ls-files --others --ignored --directory`,
  re-read before each reload, so a new `.build` costs one reload) don't. Review's own saves
  reload too, which updates the counts. The reload runs 500 ms after the last event and goes
  through `Store.refreshReview`, like Refresh: a transcript scan, `prepareReviewModel` (so a moved
  session is followed at once), then the shown model's `load()`. Loads are serialized, and
  requests made while one runs share one follow-up load. A reload keeps the current tab's
  contents until the new ones arrive and reloads them from disk (a draft still wins over the
  file), and other tabs reload when selected. A failed reload keeps the last lists and shows a
  warning by Refresh.
- Following the session: the model is per session and folder. When the session's folder
  changes (a scan after `/cd`, or Claude entering a worktree), the next `prepareReviewModel`
  replaces the model, which stops its language servers and drops its tabs and editors. While it
  has unsaved drafts or comments it stays, with "This session moved to <folder>. Save or undo
  your edits and send or delete your comments to follow it." under the header, and swaps once
  both are gone; the notice clears if the session moves back.
- The header's base menu lists candidates as "<ref> (N commits)", marks the PR base and
  checks the current selection. Picking a base saves it and reloads the list.
- Since: the header's clock menu next to the base lists the 15 latest commits (`ReviewGit.recentCommits`)
  and "Compare with…" (a commit, tag or branch). `ReviewModel.since` (memory only, per model) goes to
  `ReviewGit.changes(since:)`, which resolves it to a commit and takes its merge base with HEAD.
  That commit replaces the merge base of the base for the Committed compare, the total and the
  Commits section (`ReviewChanges.since`, shown as "since <short sha>" with a clear button). It works on
  the default branch too, where the plain view has no Committed compare. The base menu, ahead and
  behind and the PR still use the base. A ref that doesn't resolve, or shares no history with HEAD, is
  dropped on the next load and the typed one shows "Couldn’t find ...". `berth review mark --base <ref>`
  sets it before placing marks. The menu's first entry, "Since Your Last Review (<date>)", shows when the branch has a PR: one
  `gh api graphql` call (`PullRequestOwnReview`) returns the viewer and the last 100 submitted
  reviews, and the viewer's newest one gives its `commit.oid`. `ReviewGit.ensureCommit` fetches
  `refs/pull/<n>/head` when the commit is missing; if it still is (force push), the notice says so.
  `last-review` is a reserved `--base` word for the same lookup.
- Diff column (`ReviewDiffColumn`, the Changes pane of `PaneHost`, an `NSSplitViewController` item next to the terminal): open
  whenever the panel shows (or the session's Terminal pane does), collapsed only while both are hidden or Harbor is shown, so the
  terminal's width doesn't change as files open and close. With no tab (or a terminal tab
  selected) it shows "No File Open" in secondary text under an empty tab strip row, like Xcode's
  "No Editor"; nothing opens by itself. It opens 760 pt wide (also on the first layout), less to
  leave the terminal 360, never under 440, and window or panel resizes keep both within those
  minimums where they fit (`TerminalSplitController.fitDiff`, after layout: constraint minimums
  the window can't fit crash AppKit). When the split settles under 801 pt with the panel shown
  (300 ms after its last width change, so launch's transient widths don't count), the session
  sidebar collapses, and hiding the panel brings it back unless the user toggled it meanwhile
  (`ContentView.sidebarYieldsToDiff`, an overlay on the stored visibility, so nothing persisted
  changes).
- While the panel shows, the terminal pane has a 32 pt header row (the selected tab's title) as
  tall as the diff's tab strip, so the hairline under both crosses the diff | terminal divider,
  as in Xcode's split editor. The divider starts under the toolbar; a full-height one cut
  through the window title.
- Document tabs (`ReviewModel.tabs`, VS Code preview semantics): one strip row with back and forward, then the tab strip (`DocumentTabBar`), which hugs its tabs, shortens the longest titles when they don't fit and scrolls only once each tab is down to 80 pt, then the layout toggle and Save, all on the shared pill track. Tabs exist only for things you open: a file or diff, a commit's diff, a PR page, an issue page and a delegate or in-app handoff target (opened from its sidebar menu "Open in Side Tab" or `Store.reveal(.agent(id))`). The mode switcher (Changes, Files, Browser, Terminal, Tasks, Simulator) is not a tab and stays as it is. The bar stays mounted while the shown document changes kind, so switching never rebuilds it. Tabs whose file names collide show their shortest distinguishing parent folders after the name in secondary colour; the tooltip is the repo-relative path, plus (Committed) or (Uncommitted) for a compare. A child agent tab shows a dot while the session works (accent) or needs you (the theme's needs-you colour). A tab's context menu has Copy Path, Copy Relative Path, Reveal in Files (selects it, expands Files and its parent folders and scrolls to the row), Keep Tab (preview tabs), Close and Close Others; drag reorders (`ReviewModel.moveTab`) with the neighbours making room live, and middle-click closes. A click on a row (or a ⌘-clicked definition) opens a preview tab: at most one exists, and the next open replaces its document in place, dropping its forward history. A preview tab's title is italic; double-click or Keep Tab keeps it. A document already open in a tab selects that tab. Editing the file keeps it; opening from a kept tab then starts a new preview tab after it. Closing a tab selects its neighbour and, when it was the current tab, focuses the neighbour's right side; closing the last leaves "No File Open" and focuses the terminal. Refresh keeps each history entry still listed in its compare, turns one that isn't into the plain file while the file exists, else drops it; a tab whose current entry is dropped closes.
- A child agent tab shows the child's Conversation (a separate `ConversationModel` in `Store.sideConversationModels`, started when the tab is first shown and stopped when the tab closes, `Store.pruneSideConversations`); the pty stays mounted in the centre, so closing the tab never closes the session. Without Conversation (setting off, or a harness without it) the tab is a card with Show Terminal; with no tab open for the session it offers Resume Session.
- Open tabs persist per review model (`documentTabs`, docs/SETTINGS.md): files and diffs with their compare, PR and issue pages and child agents. A PR diff opened from a PR (a range compare) and the back and forward history are not stored.
- ⌘⇧[ and ⌘⇧] and ⌃⇥ move between the document tabs instead of the session tabs while focus is in the panel (the Changes or Files context, `Store.cycleShownTabs`); anywhere else they keep cycling session tabs, and in the Browser pane its own tabs. ⌘W closes the shown document tab only when focus is outside a terminal, as before.
- Go Back and Go Forward (⌘- and ⌘⇧-, ⌃- and ⌃⇧- too, View menu, palette and the tab strip's chevrons) walk one history per
  Review model across tabs and files, like VS Code's. An entry is a tab, a document and a caret position
  (`ReviewLocation`, `ReviewModel+Navigation.swift`). A new entry is recorded when a tab is selected or a file is
  opened, on a definition or reference jump, and when the caret lands 10 or more lines from the current entry
  (a click, the keyboard, Find, next and previous change and the minimap all end as caret moves). A smaller move,
  or any edit (typing, a paste), updates the current entry in place. A new entry after going back drops the
  forward entries (at most 100 are kept). Back selects the entry's tab, or reopens its document in the preview
  tab when the tab is closed (an entry whose file is gone is skipped), puts the caret on its line and column,
  scrolls it into view and focuses the editor; while it restores, caret moves in other documents and the
  editor's initial caret are ignored for up to a second. ⌘- and ⌘⇧- are routed past a focused Ghostty surface
  (whose font decrease they would be) only while a Review text view or the Review panel has focus and the
  history has somewhere to go, so a terminal keeps ⌘- otherwise. Files mode uses the same model, so the history
  covers its files too, but each repository's Review model (and the session-files model) has its own.
- A document is a path and a compare (`ReviewDocument`, `nil` for the plain file). Uncommitted
  compares and plain files are the working tree: they share the path's editor
  (`ReviewModel.editors`), undo history, draft and diagnostics, sync to the language servers,
  and a save or a load updates every loaded one of that path. A Committed compare is read only
  (HEAD on the right) with its own text view, no draft and no language server. A plain file is
  a single editable pane (identical sides shown unified); edits show against the file on disk
  until saved.
- A commit document is a path and a commit SHA. It shows a read-only diff against the first
  parent, with the short SHA in the tab and path bar. Commit diffs stay open through refresh and
  have no language-server features or inline comments.
- Diff: `ReviewDiffPane` gets the file's `ReviewContents`, a draft binding and `onComment`.
  Base on the left (read only), working tree on the right (editable unless deleted), in the
  Review style (Settings > Appearance > Review: colour scheme, One Dark by default, or Match
  Terminal; font family and size, default the terminal's; line height, default 1.3). The diff
  column uses the style's background and light or dark appearance; changes apply live. Filler rows
  keep unchanged lines side by side, changed lines are tinted full width (the style's removed tint left,
  added tint right) with changed words tinted stronger, and tree-sitter syntax colours.
  Scrolling either side (text, gutter, minimap or ruler) scrolls both, for added and deleted
  files too. Added and deleted files show the missing side as filler; a binary or too large
  side is a `ContentUnavailableView`.
- Images: a changed PNG, JPEG, GIF, WebP, HEIC, PDF or SVG with a compare shows `ReviewImageDiff`
  (`Sources/ReviewImageDiff.swift`) instead of the text diff: Old and New side by side (one pane
  for an added or deleted file), each with pixel size and file size, on a checkerboard, fitted to
  the column, nearest-neighbour scaling up to 256 px. Bytes come from `ReviewGit.imageSides`
  (base through git, working tree from disk, 25 MB cap). An SVG gets a Preview / Source switch in
  the path bar (default Preview; `ReviewModel.svgSourceDocuments`), Source being the text diff.
  Files mode renders SVG through `FilesImageView`.
- Layout: `@AppStorage` `reviewDiffLayout` is `auto` (default), `sideBySide` or `inline`. A
  toggle at the tab strip's trailing edge (`rectangle.split.2x1` "Show Side by Side"
  while unified, `rectangle` "Show Inline" while side by side, hidden for a plain file and for an
  added or deleted file, which are always unified) sets an
  explicit value; View ▸ Show Side by Side / Show Inline and the palette run the same
  (`AppAction.showSideBySide` / `.showInline`, only while the panel shows a compare with both sides). Nothing in
  the UI sets `auto` back. In `auto`, below 760 pt of diff column width the diff is unified,
  switching live on divider moves and window resizes (the top visible line stays put). Unified:
  only the right side shows, and each hunk's
  removed lines sit above its added lines in rows of their own, drawn from the base with its
  syntax colours, the removed tint and changed words, and numbered with the base's numbers in
  the removed colour. They are not part of the editable text, so they can't be selected, edited
  or found with ⌘F; editing, undo, save and the language servers see exactly the file. Minimap
  and ruler follow the unified rows.
- Right of the right side: a VS Code style minimap (80 pt, Settings > Appearance > Review
  toggle `reviewShowsMinimap`, default on): blocks per non-blank run in syntax colours, full-width
  green bands for added lines and red for removed rows from the aligned left side, the
  viewport as a translucent rectangle; click or drag scrolls. Then a 10 pt overview ruler,
  always shown: red (left lane) and green (right lane) marks by aligned row, a faint viewport
  band, click or drag to jump.
- Each side has a line number gutter. Clicking or dragging across numbers highlights those
  lines (number and text) and opens an inline comment box below the last one, spanning the
  text width, with the same space reserved on the other side so lines stay aligned: header
  "Line 33" / "Lines 31–33", a borderless field in the editor font ("Leave a comment",
  focused at once) and a × to delete. A comment is saved as you type: the first character
  creates it in the model (so Send includes it with nothing to press), every edit updates it,
  and a box left empty, or cleared, leaves no comment. ↩ or Esc ends the box, ⇧↩ inserts a
  newline, and clicking elsewhere does the same, leaving the card as typed. One box at a
  time; a new selection ends the open one first. The comment, not a separate draft, is what
  survives switching files. Right side numbers
  are used and unchanged lines on the left map to their right side numbers (the box opens on
  the right); changed lines on the left keep the base's numbers, the box opens on the left and
  the snippet's lines are prefixed with `-`. In the unified diff, a selection that starts on a
  removed line takes the base's lines like a selection on the left (unchanged lines included);
  any other selection takes the file's lines. Every box and card opens in the one side, below
  its last line's row.
- Added comments stay in the diff as compact cards (line label, text, pencil and × on hover) on their
  side, below their last line; switching between side by side and unified moves them, and an
  open box, with the rows. Deleting a card or the comment in the panel removes both.
- The pencil or a double-click on a card swaps it for the same box in its place, prefilled
  with the text. Edits save as you type (same id, lines, side, compare and order); clearing
  the text removes the comment when the box ends. It is the one box: a new selection or
  another edit ends it. Double-clicking a
  comment in the panel opens its document and starts the same edit.
- Edits on the right become the file's draft; 300 ms after the last edit the diff and
  highlighting are recomputed off the main thread. Save (⌘S) appears in the tab strip while
  there is a draft. Each file keeps its own undo history while Review's model lives (switching
  files and Refresh keep it); reloading a file whose text changed on disk clears it.
- Loading, no changes and errors (not a git repository, git failures) are
  `ContentUnavailableView`s in the panel; the last two offer Refresh.

## Keys

| Key | From | Result |
|---|---|---|
| ⇧⌘R, View ▸ Show / Hide Changes, palette, toolbar button | anywhere | Shows or hides the panel (showing leaves Harbor) |
| ⌘W, a tab's × | a tab is open, focus outside a terminal | Closes the current tab; closing the last leaves "No File Open" and focuses the terminal |
| View ▸ Show Side by Side / Show Inline, palette, the tab strip toggle | a compare of a file that is neither added nor deleted is shown | Sets `reviewDiffLayout` |
| View ▸ Show Claude Below Diff / Show Claude Beside Diff, palette | the panel shows | Sets `reviewTerminalBelow`: the split goes vertical, diff on top, terminal below, no strip above the terminal; 160 pt minimum each; the diff starts at 60% (`reviewTerminalBelowRatio`, written while dragging the divider) |
| ⌘S, Save in the tab strip | Review, the file has a draft | Saves it through `ReviewGit.save` |
| ⌘F | the diff | The focused side's find bar |
| ⌘-click | an identifier on the right side, language servers on | Goes to its definition |
| Send N Comments | the panel | See Comments |
| Create Pull Request… | the branch summary menu | See Create Pull Request |

The panel and the diff column are one unit with modes: a segmented icon control in
the toolbar, where the Review toggle sat, switches both. Changes (⇧⌘D) is the Review list and diff;
Terminal (⌘J) lists the session's terminals and shows one (design/flows-terminals.md); Files and
Browser stay hidden until built. Clicking the active mode hides both. The mode is remembered per
session in memory. ⇧⌘D (View ▸ Show Changes Pane, palette) and ⇧⌘R's Show Changes switch the
session back to Changes and show the panel; Hide Changes hides whichever mode shows.

The Review list belongs to Changes: in Terminal mode the sidebar lists terminals instead, and
opening a Review file another way (`berth show-pr`, a notification) switches back to Changes.

## Comments

- Added inline in the diff (see Layout), listed in the panel and shown as cards in the
  diff; both views read `ReviewModel.comments`. A comment keeps its document's compare
  (`ReviewComment.compare`) and shows only in that document's tab.
- A Committed comment's lines are HEAD's, which the working tree may have moved, so its block
  says so: `path:lines (as committed)`.
- Send N Comments pastes `ReviewComment.prompt` (one block per comment: path, line range,
  the snippet, the comment) into the session's claude prompt without submitting it, then
  focuses the terminal (the panel stays). Sent comments are cleared. If the agent is not running in the tab,
  nothing is pasted and the comments are kept.

## Pull request review threads

- Review Threads groups the pull request's threads by file and puts unresolved threads first
  within each group. The PR card's count switches to the scope and scrolls to the section. Picking a row opens
  the file and scrolls to its review line when available. Outdated threads open the file.
- Threads with a line also appear below that line in the diff. Original-side threads follow
  the removal rows, and resolved threads start collapsed. Reply opens an inline draft.
  Choosing Send Reply adds it to the user's pending GitHub review. Failures keep the draft.
- Add to Pull Request Review is available from a local line comment's context menu or its row
  in the comment list when a PR is loaded. Berth clears the local comment after GitHub accepts
  it. The user submits the pending review on GitHub.
- Send to Agent pastes the thread into the current session's prompt for the user to read and
  submit, using the same flow as Send N Comments.

## Pull requests and issues

- The issue card shows the first issue the branch PR closes, or the session's task issue. Every other issue (typed, created, other closing issues) follows as a one-line card under it, the same card the stacked view uses for issues without PRs.
  It shows state, repository and title. The cached GitHub preview adds the assignee and labels.
  Click to open the issue's page in a tab (`Store.reveal(.issue)`). The `...` menu and the context menu are the shared reveal menu: Open, Open on GitHub, Copy Link.
- The branch PR card shows its state, number, repository, title and head → base. The footer
  shows check counts, review decision and unresolved threads. Click the thread count to expand
  and scroll to Review Threads. Issue and PR cards show project status when available.
- With no PR, a short summary shows commits ahead of the comparison base and push status.
  The branch menu offers **Create Pull Request…** and **Add Existing Pull Request…**. The
  default branch shows a one-line uncommitted and upstream summary.
- Stack shows the open or draft parent PR above this branch, with open or draft children below.
  Stack and session PR rows show a combined check and review indicator and the comment count.
  Session PR chevrons expand the changed files. Click a file to see its read-only diff or
  ⌘-click to open the file.
- Click a PR card or row to open its page in a tab (`Store.reveal(.pullRequest)`), titled
  "#N title". The page is native (`ItemPageView`): header with Summary, Timeline, Files and Checks tabs, a
  comment composer, review verdicts and Merge, all through `gh`. Its Files tab opens the read-only
  PR #N diff tab, which starts at the first changed file; use the path bar to switch files. The
  always-visible `...` menu and the context menu are the shared reveal menu (Open, Open on GitHub,
  Copy Link) plus Show Diff in Review, Unlink Pull Request and, for editable project items, Move To Status. Opening the
  same page again focuses its existing tab, and the page uses the same preview, keep, history and
  close controls as a diff tab.
- Issue and PR tabs are titled "#N title" once the page has loaded (`Store.itemTitles`), "#N" before.
- A PR or issue revealed with no Review session shows in the centre (`ItemsCentre`, design/flows-sidebar.md).

## Create Pull Request

- Create Pull Request… pastes a prompt into the Claude session and focuses the terminal; with the Conversation shown it drafts the prompt in the composer instead.
  It includes the comparison base when it differs from the default branch. Press Return
  to submit it. The menu item requires a live Claude session.
- Berth picks up the new PR on its next branch lookup or when the panel is refreshed.

## Language servers

- Opt-in: Settings > Review > Language Servers "Enable language servers", off by
  default (`languageServersEnabled`). Language servers and the build scripts they run execute the
  repository's code. Off means no server process ever starts, and turning it off stops them.
- Servers are entries in Settings > Review > Language Servers (`languageServers`, a JSON string in
  UserDefaults, never read from a repository): name, command, arguments, languages (file extensions
  or language ids), root markers, optional settings (a JSON object answering the server's
  `workspace/configuration` requests by section and sent once as `didChangeConfiguration`), and
  whether the server gives diagnostics only or also definition and hover. Add, Edit… (a sheet; Remove for added entries, Restore Default for built-ins) and an
  enable switch per row. SourceKit-LSP (root marker `Package.swift`), rust-analyzer and
  typescript-language-server are built-in entries the user can edit or turn off; stored entries
  override them by id (`LanguageServerEntry.configured`).
- A command resolves from the server root's `node_modules/.bin`, then PATH, then known install
  folders; a script with a node shebang runs through a resolved `node`, since an app opened from
  Finder has no node on its PATH.
- One server per entry and root, owned by the session's `ReviewModel`: started when a file it
  serves is shown, stopped when the model is dropped or the entry changes. The root is the nearest
  folder above the file, up to the repository root, holding one of the entry's root markers; with
  markers and none found, no server starts; without markers, the repository root.
- Only the right side (working tree) talks to the server: its text is opened when shown and sent
  again 300 ms after the last edit, with the diff recompute. The left side is another revision.
- A server that advertises `diagnosticProvider` (ESLint's) is also asked with
  `textDocument/diagnostic` after each open and change. ESLint's server
  (`vscode-eslint-language-server --stdio` from vscode-langservers-extracted) needs settings, at
  least `{"validate": "on", "nodePath": null, "experimental": {}, "problems": {},
  "rulesCustomizations": []}`; without them it lints nothing.
- Diagnostics from every server serving a file are merged, each labelled by its `source` (else
  the entry's name). A squiggle under the range (errors in the closed colour, warnings in the needs-you
  colour, others dimmed) and a dot in the right gutter; hovering either shows the message and
  source as a tooltip. Diagnostics for other files are kept and show when that file opens.
- Hover: resting the pointer on an identifier for 500 ms shows the server's hover in a small card
  below it (code fences monospaced, the rest plain); moving off it, scrolling, typing or clicking
  dismisses it.
- ⌘-click: while ⌘ is held the identifier under the pointer gets a link underline and the
  pointing hand. A click goes to the definition: in the same file it scrolls there (both sides
  follow) and selects it; another file opens in the preview tab, its Uncommitted compare when it
  has one, its Committed compare when the jump came from a Committed diff and the file is only in that
  one, a PR copy's file as its PR diff when the PR changes it, else the plain file, then scrolls and selects once loaded;
  outside the repository (SDK headers) nothing happens.
- Definition and hover ask the file's servers that do more than diagnostics, in entry order, and
  take the first answer.
- A content-modified error or an empty answer just after start is retried once after 500 ms. A
  crashed server never takes Review down; the next file shown starts it again.

## Trust boundary

Saves go through `ReviewGit.save`: the path is resolved and must stay inside the
repository root (no `..`, `.git` or symlink escapes), or the write is refused. A save is
also refused when the file on disk changed since it was loaded.

## Later

A PR compare and per-prompt snapshots.
