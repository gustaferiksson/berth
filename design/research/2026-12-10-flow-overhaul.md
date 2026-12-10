# Flow overhaul: right side, sidebar, native PRs and issues, delegate_task

Research only, 2026-12-10. No code changed. Triggered by a day of using T3 Code. Line numbers are from this worktree (main at 44ab8776). Items marked (unverified) were not confirmed in code or docs.

## 0. Verdict

- The confusion is structural: the same object (PR, issue, commit, task) does a different thing per surface, and three navigation levels stack on the right (mode, Review scope, diff tab). 18 concrete inconsistencies are listed in C4.
- Fix it with one rule: any reference to an object, anywhere, opens that object's tab on the right. Everything else (GitHub, copy link, start session) is a menu item with the same label everywhere.
- T3 gives the shape: per-thread right panel with typed tabs (diff, files, browser, terminal, PR, issue, child thread), PR and issue as full native views with actions, children as real threads hidden from the main list, delegate_task as an MCP tool.
- Berth has no MCP server today (the 4 Swift files mentioning MCP are transcript and slash-command parsing: Conversation.swift, TranscriptCreatedIssues.swift, SlashCommands.swift, SnapshotConversation.swift). Delegation is CLI text in a skill (`ControlInstall.swift:66-76`). A `berth mcp` stdio server on the existing socket replaces it for all three harnesses.

## A. T3 Code (cloned read-only, shallow, pingdotgg/t3code at 1871d4f0, 2026-12-10; line cites drift)

### A1. delegate_task and siblings

| Topic | T3 behaviour | Source |
|---|---|---|
| Exposure | One HTTP MCP server `t3-code`, per-session bearer header, injected by each harness adapter. Claude: `mcpServers["t3-code"]`, allow `mcp__t3-code__*`. Codex: `mcp_servers.t3-code` plus `t3-code-direct` carrying only `t3_thread_wait` and `delegate_task` so Codex calls them outside Code Mode. ACP-style harnesses get a `tool_search` + `tool_call` proxy or a stdio bridge. | `packages/provider-core/src/server/mcpSession.ts`, `apps/server/src/orchestration-v2/Adapters/ClaudeAdapterV2.ts:3025-3095`, `CodexAdapterV2.ts:1746-1833` |
| Tools | `orchestrator_capabilities` (must be called once per thread before the first delegate), `delegate_task`, `task_status`, `task_cancel`, `t3_thread_list/read/send/wait/interrupt/force_stop/update`, `create_threads` ("not delegation"), `t3_thread_launch`, schedule and secret tools. | `apps/server/src/mcp/toolkits/orchestrator/tools.ts` |
| delegate_task input | `task` (only required field, child sees no parent history), `target {providerInstanceId, driverKind, model, options, environmentId, projectId}`, `title`, `role` (implementation, research, review, design, test, general), `isolation` shared or worktree (worktree starts from parent HEAD, uncommitted edits left out), `mode` async (default) or wait, `timeoutMs` (wait only, capped 45 s, timeout does not cancel), `runtimeMode` and `interactionMode` (inherit by default), `clientRequestId` (idempotent retry). No `cwd`. | `packages/contracts/src/orchestratorMcp.ts:118-223` |
| Result | `taskId`, `childThreadId`, `link`, `status` (queued, starting, running, waiting, completed, failed, cancelled, interrupted), `workState`, `summary`, `hasPendingQuestion`, `pendingApproval`, `next` hint ("completion wakes this thread, do not poll"). | `orchestratorMcp.ts:244-285` |
| Background and wake | Async returns at once; the server queues a wake run on the parent carrying the child's result (`completionWake: always`; `settled_only` for wait). A timed-out wait is upgraded to `always`. Codex needs an extra continuation started by the adapter. A child blocked on a question or approval gets no wake; it is surfaced instead. Agents are told never to poll. | `OrchestratorMcpService.ts:3289-3292`, `:2283-2335`, `Orchestrator.ts:795`, `:2261-2458`, `CodexAdapterV2.ts:7862` |
| Cancellation | `task_cancel {taskId, reason}` cascades to the task's own delegates and PR watches. Stop on the parent also stops its children. A parent cannot be archived while tasks are active. | docs/user/subagents.md |
| Depth | No cap (depth 5 is telemetry only). The prompt tells children to do the work themselves. | `telemetry/ProviderDimensions.ts:134`, `orchestrationInstructions.ts` |
| Permissions | Child runtime mode is never broader than the parent's (`runtime_mode_escalation_denied`); an inherited mode the target lacks steps down. Child approvals bubble to the parent as a card. | `delegatedTaskModes.ts`, `ChildThreadApprovals.tsx` |
| Native vs delegate | Provider-native subagents (Claude Agent, Codex spawn_agent) stay read-only in the UI. Prompt steers to native for same provider, to delegate_task for another provider, a worktree or specific settings. | docs/user/subagents.md |

### A2. Child threads in the UI

| Topic | T3 |
|---|---|
| Model | A child is a real thread: `lineage {parentThreadId, relationshipToParent: fork or subagent, rootThreadId}`; subagent and side-chat threads are hidden from thread lists (`orchestrationV2.ts:243-260`). Delegates are interactive (own composer); native children are read-only. |
| Parent timeline | A subagent card per task inside the parent's messages (`MessagesTimeline.tsx:1953`). |
| Agents panel | Right-panel tab: rows with status, elapsed, result preview, Stop, Open in main view (`ThreadSubagentsPanel.tsx`). |
| Opening a child | Click opens a `thread:<id>` tab in the right panel; Cmd-click or middle-click opens in the main view; a setting changes the default. |
| Approvals | A pending child approval or question is announced in the parent (`ChildThreadApprovals.tsx`, `usePendingThreadRequests.ts`). |

### A3. Right panel

Per thread (`rightPanelStore.ts:186`, persisted). Tab kinds: `diff` (sources: turn changes, uncommitted, changes, commits), `files`, `file` (preview italic or kept, like VS Code), `preview` (browser), `device` (simulator), `terminal`, `pull-request`, `pull-requests`, `issue`, `subagents`, `thread`, `linked-thread`, `workflow-run`. Actions: close, close others, close to right, drag reorder, maximize, reopen closed, and `openProactive` (guarded so it never fights the user). Tabs open from links, tools, the picker, or proactively when a turn finishes (setting).

### A4. Sidebar

Thread sections: Pinned, Active, Working, Snoozed, Settled (paged). Optional project groups. Rows show status, model, PR, project, and only what differs within a group. Pull Requests and Issues are separate pages reached from a utility row, not sidebar groups; linked items appear in a thread's details card. So the Terminals / Sessions / Issues / PRs grouping is not copied from T3, it is a Berth design (D3).

### A5. PRs and issues (native)

- PR detail panel with tabs Summary, Guide (beta), Timeline, Code. Opens as a page and as a right-panel tab beside a thread (`PullRequestDetailPanel.tsx:302-306`).
- Actions gated by `canPerformPullRequestAction`: merge (method, auto-merge, blocked reasons, inline confirm), review verdicts incl. approve with draft line comments held locally until submit, comment, reactions, resolve threads, edit, labels, reviewers, ready for review, close, revert, checks popover, mark files viewed (synced), "Work on PR" (worktree thread).
- Agents can read, comment, merge PRs through tools and watch a PR (server polls every 2 minutes, wakes the thread).
- Issue panel: browse, filter, comment, edit, label, transition; many trackers. "Link to this thread".
- Selected lines in a diff or file become an inline comment chip in the composer, sent to the agent with the next message.

## A6. T3 screenshots (reference from the user, not to copy pixel for pixel)

| Area | Observed |
|---|---|
| Vocabulary | A thread is one conversation with one agent (belongs to a project, runs in a folder: root, worktree or scratch). A task is a job delegated to another agent; its work goes into a child thread the parent tracks. Berth should adopt the same words: session = thread, delegate = task. |
| Left sidebar | One flat list of threads. Row: project badge (2-letter coloured initials and project name, or "No project"), age, title, machine name, linked issue and PR chips (icon and number), agent glyph at the end. Footer: "Settled 242" (archive), then an icon bar: settings, Pull requests, Issues, stats, refresh. Issues and PRs are full pages from that bar with a Back button. Hovering an issue chip shows a card. So T3 does not group by kind in the list; Berth's Issues and PRs sections (D3) go further, and T3's page-from-footer-bar is the cheaper alternative (decision E15). |
| Issues page | Centre list with search, Sort, Filters, Views, All, refresh, grouped by source; rows: state icon, number, title, author, owner/repo, assignee, age. Selecting opens a native detail on the right: repo link, title, project Status dropdown, copy link, refresh, editable Labels and Assignees, rendered Description, reaction, Linked pull requests ("Closes this issue"), Activity timeline, "Leave a comment" composer at the bottom. |
| PR page | List grouped ("Authored 25") with check status icon, line counts, labels, age. Detail: Merge (primary) and Check out (dropdown showing `gh pr checkout N`), base <- head with warning, "N files +a -b", tabs Summary, Timeline, Code; Reviewers (add), Labels, rendered Description, Checks (expand), Comments (filter, newest first, reactions, open on host), comment button; expand-to-full and dock controls. |
| Thread view | The right panel is tabbed: a child-thread tab (robot icon), an issue tab, a PR tab, and "+"; controls to expand, toggle the bottom panel and the right panel. An agent links an issue to a thread with a tool ("link an issue to a thread so it appears beside it") and it opens as a tab beside the conversation. |
| Delegation | The agent calls delegate_task. Inline in the parent conversation a child card appears: agent icon with running dot, child title, "Running", elapsed, chevron to open. Above the composer a status line: "Waiting, <child title> 9.1s, Details, Stop". The parent waits without polling, is notified when the child finishes, reviews and reports. The brief is self-contained. Child works in the same checkout by default, or in a worktree. Model and effort can be passed; no silent fallback if unavailable. A separate `t3_thread_launch` starts a top-level thread only when the user asks. Other thread operations agents have: read, send, wait, interrupt, change settings, hand off to another machine. |

Implications folded into the proposal: (1) the PR and Issue tabs get the detail layout above (editable labels, assignees, project status, comment composer pinned at the bottom, Merge primary with Check out dropdown); (2) an agent-callable `link_issue` and `link_pr` MCP tool opens the object as a tab beside the session (add to D5 tools as `berth_link`); (3) the parent gets the inline child card and the "Waiting on <child>, Details, Stop" line above the composer in Conversation (D5 render); (4) no silent model fallback in `delegate_task`: if the requested harness or model is unavailable the call fails with the capabilities list; (5) Issue and PR chips on session rows get hover cards for issues too (fixes C4 #4).

## B. Claude Code desktop (web docs, partly summarised by the fetch tool)

Sources: code.claude.com/docs/en/desktop, /desktop-quickstart, /sub-agents.

| Topic | Finding |
|---|---|
| Panes | Chat, diff, browser, terminal, file, plan, tasks, subagent, plus iOS Simulator on macOS. Drag a pane by tab or handle, drag edges to resize, Cmd+\ closes the focused pane, panes pop out and dock back. Terminal, Browser, Simulator and side chat minimise. |
| Session rail | Column of cards beside chat: Environment, Changes (`+12 -1` and the PR with CI status), running tasks, Context. Click the counts to open the diff. |
| Sidebar | Sessions per project, Group and sort menu (values not documented), Archived tab, auto-archive after PR merge or close, split view and new window per session. No Issues or PR sections documented. |
| PRs | PR and CI show in the Changes card. Menu beside the PR title: Auto-fix (fix failing checks and new review comments) and Merge when ready (GitHub auto-merge, squash). Needs `gh`. Per-check layout not documented. |
| Diff comments | Hover a line, `+`, type, Enter; Cmd+Enter submits all. They go to Claude in the session, not to GitHub. `/code-review` gives a findings card with walk-through. |
| Subagents | Background tasks pane lists subagents, shells and workflows; click shows output or stops it. Inline transcript layout not documented. |

Takeaway: Claude desktop keeps PR as a status chip on the session (no native PR page); T3 makes PR a first-class page. Berth wants T3's depth with Claude desktop's "comments go to the agent" default.

## C. Berth today (audited from code)

### C1. Right side structure

Three stacked navigation levels today:

1. Mode (`PaneHost.swift:5`, `ModeSwitcher`): Changes, Files, Browser, Terminal, Tasks, Simulator. Each mode swaps the sidebar and the diff column together (docs/adr/0010-pane-host.md). Clicking the active mode hides the panel (`Store.selectPane`, `Store.swift:1529`).
2. Review scope inside Changes: Changes, PRs, Commits, Files, Edited (`ReviewScope.swift`).
3. Diff tabs in the column: preview and kept tabs, PR diff tabs, PR details tabs, commit tabs (`ReviewView.swift:1994`, `ReviewModel.swift:405`).

The Files mode (`FilesPanel.swift`) and the Files scope of Review both show a repo tree. Browser mode uses `ReviewPanel` as its sidebar content.

### C2. Object by surface matrix (what a click does)

Abbreviations: Dt = diff tab, HC = hover card, L = Launcher.

| Object | Left sidebar | Right panel | Other | Remote |
|---|---|---|---|---|
| Session | Click activates (`Sidebar.swift:1113`, `Store.activate` `Store.swift:1249`). Menu: New Terminal, Unload, Pin, Read/Unread, Flag, Done, Snooze, Remove from Task, Stop Watching, Copy ID (`:862-922`). Multi-select batch Pin, Flag, Done, New Task. | Panel follows the selected Claude tab; "Edited" scope lists files it wrote. | HC read-only (`SessionHoverCard.swift`). L hit resumes (`Launcher.swift:672`). | Show, pin, read, archive, interrupt, flag, snooze, prompt. |
| Terminal | Section with plus; hover close X; menu Close Terminal. | Terminal mode lists the session's owned shells. | none | none |
| Task | Click toggles the card, selects nothing (`Sidebar.swift:1113`). Menu: Rename, Done, Delete (`:1230`). | Task card as first row of Changes; members activate the session. | HC read-only (`TaskHoverCard.swift`). Link Issue and Merge not built. | Groups per task. |
| Issue | `#n` chip, opens GitHub (`Sidebar.swift:1256`). | Cards under PRs scope; click opens GitHub (`ReviewExtraIssues.swift:29`); menu Open on GitHub, Copy Link. No detail view. | L: click opens a detail with Start Issue Session (`Launcher.swift:648`). HC only on PR pills. | Inbox item. |
| PR | Pill opens GitHub (`Sidebar.swift:1432`). Row click selects the session. Only the first PR tag shown, "+N more" in a tooltip (`SidebarRows.swift:157,279`). | Card or row click opens read-only Dt (`ReviewPullRequests.swift:294`); Cmd-click opens GitHub; menu: Show Details, Open on GitHub, Show Diff, Move To Status, Copy Link. Repo menu: Check Out PR. | L click starts or resumes a session (`Launcher.swift:615`, `Store.openPullRequest` `Store.swift:929`). HC has Open in Berth. | View: detail, files, diff, commits. |
| Repo | Folder group menu (`Sidebar.swift:663`). | Repo header menu: Add Folder, Remove, Show Worktree, Check Out PR (`ReviewView.swift:515`). | L folder row starts a session. | Start session. |
| Branch or worktree | Extra row lines. | Base menu, Since menu, Show Worktree. | L checkout choice. | main or worktree. |
| Commit | none | Branch card rows: display only (`ReviewRepositories.swift:688`). History graph rows open a read-only diff (`ReviewGraphView.swift:73`). No menu. Blame hover can open `github.com/.../commit` (`ReviewTextView.swift:385`). | none | PR commits list only. |
| Changed file | none | Click opens compare (preview), double-click keeps, Cmd-click opens working file, hover Open File, menu Open File, Delete (`ReviewView.swift:1338-1452`). | none | View only. |
| File (any) | none | Files scope or Files mode; menu reveal, open default app, copy path, delete (`FilesPanel.swift:213-223`). | none | none |
| Edited file | none | Edited scope: read-only plain file, no diff, no comments, no menu. | none | `editedFile` view. |
| Conversation rows (all objects) | n/a | n/a | Links go through `openLink(url, from: .conversation)` (`ConversationView.swift:163`) with its own setting; menus are copy only (`ConversationContent.swift:132,460,709,962,1105`); a Task-tool subagent row opens an inline transcript (`ConversationSubagentAction.swift:15-60`); no PR or issue chip opens a tab. | n/a |

### C3. Where comments go and what is editable

| Document | Editable | Comment destination |
|---|---|---|
| Uncommitted compare, plain working file | Yes | Local note; Send N Comments pastes into the agent prompt without submitting (`ReviewView.swift:1079,1276`). |
| Committed compare | Only when the file has no uncommitted change (`ReviewModel.swift:625-630`) | Same, tagged "as committed". |
| Commit and range diffs | No | Local notes still allowed, sent to agent. |
| PR tab | No (every PR tab read-only) | Local note can be sent to the PR's pending review when a PR is loaded and the diff is not historical (`ReviewView.swift:1745-1749`); thread Reply goes to the pending review (`ReviewModel.sendReply` :533); Send to Agent pastes the thread. Berth never submits the review. |
| Edited file | No | none |

No approve, request-changes, submit-review, merge, issue comment or close action exists anywhere in the code (per the audit).

### C4. Inconsistencies that explain "sometimes I can, sometimes I cannot"

| # | Cause | Detail |
|---|---|---|
| 1 | Same click, three meanings | PR click: Review opens diff (Cmd-click GitHub, `ReviewPullRequests.swift:294`); sidebar pill always GitHub (`Sidebar.swift:1430`); Launcher starts a session, Show in Review only in the menu (`Launcher.swift:612-619`). |
| 2 | Issue has no home | Click always leaves for GitHub in sidebar, Review and cards (`ReviewPullRequests.swift:11-19`, `ReviewExtraIssues.swift:29`, `Sidebar.swift:1256`); PRs have a details tab (`ReviewModel.swift:405`). |
| 3 | Launcher differs | An issue click in L opens a detail (`Launcher.swift:648`) that no other surface has. |
| 4 | Hover card is the only door | Rich card on PR pills only; issue pills and cards have none (`Sidebar.swift:1244`, `ReviewExtraIssues.swift:15`). |
| 5 | Actions behind the card | Start Issue Session, Resume Session, Open in New Worktree only on the card or in L (`ItemPreviewPanel.swift:421-440`); Review's PR menu and issue cards have none (`ReviewPullRequests.swift:428`). |
| 6 | Hover-gated menu | PR row menu button hit-tests only while hovered (`ReviewPullRequests.swift:259-300`, `:340-356`). |
| 7 | Pill that is sometimes text | `opensOnGitHub: false` turns the pill into plain text in Review and PR details (`ReviewPullRequests.swift:99`, `ReviewPullRequestDetails.swift:18`); a link in sidebar and Launcher (`Sidebar.swift:1418-1436`, `ReviewView.swift:1580-1600`). |
| 8 | Hidden PRs | A session with several PRs shows one tag; the rest only in a tooltip (`SidebarRows.swift:157,279`). |
| 9 | Task is a dead end | Click only toggles; PR tag leaves for GitHub; rename, done, delete are menu only; no task detail (`Sidebar.swift:1113,1230`). |
| 10 | Commit rows inert | No click, menu or copy SHA (`ReviewRepositories.swift:688-711`); only blame hover and History graph open commits. |
| 11 | Read-only by diff type, unexplained | Uncommitted editable, Committed conditionally, PR, commit and range never (`ReviewModel.swift:625-630`). |
| 12 | Two comment destinations, one box | Same gutter comment goes to agent or PR review depending on diff type and loaded PR; real PR threads are hidden on historical diffs; Reply disabled while writing (`ReviewView.swift:1715,1745-1749`, `ReviewDiffPane.swift:713-735`, `:662`). |
| 13 | Thread vs note capabilities | Local notes: edit and delete. GitHub thread cards: Reply and Send to Agent only, no resolve (`ReviewThreadCard.swift:303-305`, `ReviewDiffPane.swift:473,737-760`). |
| 14 | Related items always leave | "Closes", "Closed by", linked issue in PR details open GitHub even when the PR is in Review (`ItemPreviewView.swift:316-325`, `ReviewPullRequestDetails.swift:66`). |
| 15 | Link setting forks every link | `githubLinksOpenInBerth` (default off, `Browser.swift:603`) decides Berth Browser pane vs `NSWorkspace.open` for every `openURL` (`Store.swift:1588-1602`, `ContentView.swift:183,664`, `PaneHost.swift:47`). Conversation links use a second setting (`ConversationView.swift:163`). |
| 16 | Modifier-only paths | Cmd-click means GitHub in PR rows (`ReviewPullRequests.swift:293`), working file in change rows, double-click means keep (`ReviewView.swift:1341,1347`). None shown in UI. |
| 17 | Duplicate navigation | Files tree exists in Files mode and in Review's Files scope; In code `SessionPanel` maps Browser to `ReviewPanel` (`PaneHost.swift:87-91`) but ADR 0010 says Browser hides the mode sidebar, so treat that as dead or latent. |
| 18 | Remote is view-only | Remote requests are `pullRequest`, `pullRequestFiles`, `pullRequestDiff`, `pullRequestCommits`, `changes`, `changeDiff`, `editedFile` (`RemoteProtocol.swift:966-975`); none comments, approves or checks out. |

External exits to github.com today: PR and issue buttons (`Sidebar.swift:1256,1430`, `ReviewPullRequests.swift:19,67,294,433`, `ReviewExtraIssues.swift:29,61`, `ReviewPullRequestDetails.swift:28,66`, `ReviewRepositories.swift:908`), Launcher (`Launcher.swift:1134-1140`), hover card (`ItemPreviewPanel.swift:421-429`), blame hover, Browser pane link clicks (`Browser.swift:354`).

### C5. Delegation today

| Piece | Where |
|---|---|
| CLI ops | `open-session`, `send`, `capture`, `close`, `wait`, `read`, `show-pr` (`ControlProtocol.swift:5`, `ControlCommand.swift`); CLI is 47 lines (`berth-cli/main.swift`). |
| Skill text | "Delegating to a sub-session", five steps (open-session, wait, read, send, close) in `ControlInstall.swift:66-76`; the agent must poll with `wait` and `read` itself. |
| Server | `ControlService.swift:66-152` dispatch, `open` at 170-207, `wait` 488, `waitForTurn` 569, `read` 555. `send`, `read`, `close` only on tabs the caller opened (`:142`). |
| Linking | `StoreAgentTasks.swift:10-70`: `linkChildTab`, `setParentLink`, child joins parent's task (made if missing), `refreshControlDrives` shows the controlled glyph. |
| Native subagents | `ConversationSubagentView.swift:88` shows a Task-tool transcript inline; no tab or session of its own. |
| Gaps vs T3 | No result push (agent polls), no cancel cascade, no permission clamp, no capabilities tool, agent must know CLI syntax, no worktree option on delegation, nothing native for Codex or agy beyond reading the skill. |

Not audited: `StoreIssuePullRequests`, `StoreSessionPullRequests`, `ReviewModel+Navigation`. `docs/adr/0008` is referenced by CLAUDE.md but is not in `docs/adr/`.

## D. Proposal

### D1. One object model and the "current context" rule

| Object | Identity | Left sidebar | Right-side tab it opens |
|---|---|---|---|
| Session (and child) | session id (+ parent id) | Sessions row, children nested | Changes (home tab of the session) |
| Terminal | tab id | Terminals row | Terminal |
| Task | task id | Sessions group row (issue or PR anchored) | Task overview tab (members, PRs, issue) |
| Issue | repo + number | Issues row | Issue tab |
| PR | repo + number | PRs row | PR tab |
| Commit | repo + sha | none (opened from branch, PR, History) | Commit tab (diff) |
| File, edited file | repo + path | none | File or diff tab |
| Branch or worktree | repo + branch | attribute of a session or PR, never a row | Changes (branch card) |
| Repo | root | grouping attribute | none |

Rules (the whole contract):

1. Open. Any pill, chip, card, row, hover-card link, Launcher result and Conversation link for an object runs one function, `Store.reveal(object)`, which opens or focuses that object's tab on the right. No surface decides on its own.
2. Menu. Every object has one context menu with the same items in the same order everywhere: Open, Start or Resume Session, Open on GitHub, Copy Link (plus type-specific ones). No hover-gated menu buttons; a visible `...` on the selected or hovered row stays hit-testable.
3. Cmd-click and double-click only mean "keep this tab" (VS Code semantics, already used for diff tabs). Cmd-click never means "leave the app".
4. GitHub in the browser is only the menu item Open on GitHub. Delete the `githubLinksOpenInBerth` fork: github.com links in Conversation and Browser resolve to an object tab when the URL parses (PR, issue, commit, file), else to the Browser pane.
5. Current context: selection in the left sidebar decides what the right side holds. A session shows that session's tab set. A PR or issue with no session shows its own tab in a window-level set. A terminal shows its own set (Terminal only).
6. Comments: one composer everywhere with a visible destination chip: To agent (paste into the current session's prompt) or To GitHub review (pending review). Default To agent in Changes, To GitHub review inside a PR tab with a loaded PR.
7. Read-only is always labelled: a header badge `PR #n at <sha>, read-only` with Open Working Copy when the branch is checked out in the session. No silent read-only.
8. Capabilities by object (same everywhere):

| Capability | Session | Terminal | Task | Issue | PR | Commit | File |
|---|---|---|---|---|---|---|---|
| Open tab | yes | yes | yes | yes | yes | yes | yes |
| Start or resume session | resume | n/a | open newest | start | start on branch | n/a | n/a |
| Diff | via Changes | n/a | n/a | n/a | Files tab | yes | yes |
| Comment | agent | n/a | n/a | GitHub | agent or GitHub | agent | agent |
| Approve, request changes, merge | n/a | n/a | n/a | n/a | yes (confirm) | n/a | n/a |
| Language features | working tree only | n/a | n/a | n/a | only when checked out | no | working tree only |
| Mark, pin, snooze, done | yes | close | done | n/a | n/a | n/a | n/a |
| Stop | yes | yes | n/a | n/a | stop watch | n/a | n/a |

### D2. Tab-based right side

| Aspect | Proposal |
|---|---|
| Strip | One tab strip replaces the mode switcher, Review scopes and the diff-tab strip. |
| Fixed tabs (first, not closable) | Changes (uncommitted, committed, commits, branch card, edited-by-session as a section for non-git sessions), Files. |
| Openable tabs | File or diff (preview italic, kept on double-click, as today), Commit, PR #n, Issue #n, Browser (one tab, its internal page tabs per ADR 0011 stay), Terminal (the session's owned shells), Simulator, Tasks (background shells), Agents (children, D5). Tasks and Agents appear only when there is something to show (Claude desktop does the same). |
| What opens a tab | Rule 1, `berth show-pr` and MCP tools, and later an opt-in proactive open when a turn finishes (T3). Never while the user is typing in the panel. |
| Closing | Drag to reorder, close, close others, close to right, reopen closed (T3). Fixed tabs cannot close. "Kept" replaces pinning. |
| Scope | Per selected context (session, or window set for PR, issue, terminal). Persisted behind `persistsTabs` as a list of tabs per context id. Today's `ReviewModel` per session already holds tabs, so that is the seed. |
| Layout | Single column with the strip on top; Changes tab shows the file list, opening a file switches to a diff tab. A "Show list" toggle keeps today's list + document two-column layout when the pane is wide (document needs 440 pt, design/review-panel.md). |
| Toolbar | One toggle shows or hides the panel (`showsReviewPanel`); mode segments disappear. Shortcuts for Changes, Files, Browser, Terminal stay and focus or open the tab. |

Supersedes in part: docs/adr/0010 (modes switch sidebar and column together), docs/adr/0011 (Browser keeps its own Safari-style header with pinned and session tabs; in the strip Browser is ONE tab that keeps that header inside, never a second strip nested in the first), the layout section of design/review-panel.md. Terminal surfaces stay mounted outside the strip (ADR 0002 and 0010: owned shells float over the split); the Terminal tab is a frame the floating surfaces align to, as the Terminal pane does today.

### D3. Left sidebar: Terminals / Sessions / Issues / PRs

| Section | Contents | Ordering | Notes |
|---|---|---|---|
| Needs Attention | Sessions (and children) in `waiting`; later PRs that need you (changes requested, failing checks on your PR, review requested) | by wait time | Stays on top and cross-kind. A child waiting shows on its own row and as a badge on its parent. |
| Terminals | Unowned shells (today's section) | creation order | Owned shells stay in the session's Terminal tab. |
| Sessions | Everything in the sidebar today: Active, Pinned, groups, Snoozed, Done, tasks. Children nested under their parent, collapsed once done. | as today (design/flows-groups.md) | Group By modes unchanged. Tasks remain, issue or PR anchored plus user-made (D6 on agent tasks). |
| Issues | Issues assigned to you or linked to a task or session; state dot, repo, project status | recently updated | Data from the Launcher and `ItemPreview` GraphQL (existing `gh` call). Collapsed by default. |
| PRs | Your open PRs, review requested, and PRs linked to sessions; state, checks, review decision | review requested first, then by update | One row per PR, so the "+N more in a tooltip" problem (C4 #8) disappears. |

This answers "not always sessions and terminals on top": Issues and PRs are first-class sections, the filter segment shows one kind alone, and Terminals and Needs Attention are capped (5 rows, Show More) so Sessions no longer pushes the rest off screen.

Selecting an Issue or PR row opens its tab in the window set; the centre keeps the last session. Start Session (and Resume when one is linked) sits in the row menu and on the tab header. A session row keeps its PR pill: click selects the session, the pill opens the PR tab (rule 1). A segmented filter at the top (All, Sessions, Issues, PRs) reuses the status-filter mechanism (`Store.sidebarStatus`) so one kind can be viewed alone without losing sections. Uniform row height rule applies (all sidebar rows keep one height, reserving empty lines).

### D4. Native PR and issue views (all through `gh`)

PR tab (replaces the PRs scope, `ReviewPullRequestDetails` and the Dt PR tab):

| Sub-tab | Content | Data |
|---|---|---|
| Summary | State, title, base <- head, description (Markdown), linked issues (open as tabs), reviewers and decision, labels, project status, check list with per-check status, merge state and blockers | `gh pr view --json`, existing `ItemPreview` GraphQL |
| Timeline | Comments, reviews, commits, state events | GraphQL `timelineItems` |
| Files | Changed files list, read-only diff, line comments (To GitHub review chip), existing thread cards with Reply, Resolve, Send to Agent; viewed marks | existing `ReviewPullRequestCopies`, add `resolveReviewThread` |
| Checks | Failing check summary and logs, re-run (later) | `gh pr checks`, `gh run view` |

Actions (header menu, confirm where they change GitHub): Comment, Review (Approve, Request Changes, Comment) with pending review submit, Merge (squash, merge, rebase, auto-merge), Ready for review, Close, Check Out (existing), Start Session on PR (existing `Store.openPullRequest`), Open on GitHub. Commands: `gh pr review`, `gh pr merge`, `gh pr comment`, `gh pr ready`, `gh api graphql` for submit and resolve. Agents never get merge through MCP.

Issue tab: title, state, description, labels, assignees, project status, comments, linked PRs (open as tabs); actions Comment, Close, Reopen, Start Session, Link to Task. `gh issue view --json`, `gh issue comment`, `gh issue close`. Markdown rendering exists (`ReviewMarkdownView.swift`).

### D5. delegate_task: a Berth MCP server

| Aspect | Proposal |
|---|---|
| Transport | `berth mcp`: stdio MCP server, a subcommand of the existing `berth-cli`, speaking the existing Unix socket (ADR 0008). Identity comes from `BERTH_TAB_ID` and the per-launch token, as for every `berth` call. stdio is the common denominator across Claude, Codex and agy; no port, no OAuth. T3's HTTP injection would need a localhost listener plus a per-session header; Berth only listens for Remote today. |
| Registration | Same pattern as the skill: installed only on click in Settings > General > Agent control. Claude `claude mcp add --scope user berth -- berth mcp`, Codex `codex mcp add berth -- berth mcp` (both syntaxes unverified), agy (unverified: find its MCP config before building). Codex and others may not forward `BERTH_TAB_ID` to MCP children, so use the config's env forwarding list (unverified). Fallback if a harness cannot: bake the tab id into the launch line (Berth already builds it: `ClaudeLaunch`, `CodexLaunch`, `AntigravityLaunch`). |
| Tools | `berth_capabilities` (enabled harnesses, models via `Harness.launchModels`, permission modes, worktree support), `delegate_task`, `delegate_status`, `delegate_wait` (until settled, capped per call), `delegate_send` (follow-up), `delegate_cancel`, `delegate_list`, `berth_link` (open an issue or PR as a tab beside the session). Names avoid collision with Berth's Task. Browser, simulator, terminal, review and show-pr stay in the CLI skill; later they can become MCP tools the same way (T3 does `preview_*`). |
| delegate_task args | `prompt` (required; child sees nothing else), `harness` (claude, codex, antigravity; default same as parent), `model`, `effort`, `title`, `isolation` shared or worktree (reuse `startsInWorktree` and `wt`), `cwd` (optional; T3 has none), `permission` inherit by default and never broader than the parent (T3's clamp, using `Harness.permissionModes`), `mode` async (default) or wait with `timeoutSec` (timeout does not cancel). |
| Result | `delegateId` (the child tab id), `status` (starting, working, waiting, idle, failed, cancelled), `summary` (child's last assistant message from `Harness.readTranscript`, bounded), `pendingQuestion` when waiting. Same shape for all harnesses. |
| Wake | On child settle (idle or waiting), Berth queues a message to the parent: a `<berth_delegate_result>` block (stripped from the bubble like `<berth_handoff>`, `Handoff.message(in:)`), delivered with `Store.submit` when the parent is idle and held while it is busy or waiting (prompts are refused while `waiting`, design/remote.md). Needs a per-harness check that a submitted prompt starts a turn: handoff proves paste works for Claude and Codex, agy uses the Alt+Enter paste path (design/antigravity.md). Tool result tells the parent not to poll. A child waiting on the user gets no wake; it surfaces in Needs Attention. |
| Cancel | `delegate_cancel` interrupts then closes the child tab (existing Store stop and close paths); Stop on the parent cascades to its running children (new). Closing a parent asks about running children. |
| Limits | T3 has no depth cap; Berth must cap since each child is a live pty kept mounted (ADR 0002). Proposal: 4 running children per parent, depth 2, child prompt prefix says do the work yourself (decision E7). |
| Children render | Real session tabs with `parentLink` (exists: `StoreAgentTasks.swift`), nested under the parent row; Agents tab on the parent's right side (rows: harness icon, title, status, elapsed, result preview, Open, Stop); a result card in the parent's Conversation (extends `ConversationSubagentView`); children still join the parent's task. Opening a child selects its tab in the centre (the pty lives there); Cmd-click opens its Conversation in a right-side tab. |
| Native subagents | Stay as is (Claude Task tool, read-only inline view). Rule copied from T3: native for same harness and short work, delegate_task for another harness, a worktree, or independent long work. |
| Replaces | Skill section "Delegating to a sub-session" (`ControlInstall.swift:66-76`) and the CLI path `open-session --background`, `wait`, `read`, `send`, `close` for delegation. The `openedBy` ownership rule (`ControlService.swift:142`) moves to the MCP layer. The `-snapshotHandoffLive delegate:` probes move to MCP. |
| Harness parity | Works for Claude, Codex and agy by construction (stdio MCP). Remote shows children rows and the Agents list read-only; iOS ships with the Mac change (Mac changes to things Remote shows go to the iOS app too). |

### D6. What gets removed or folded

| Remove or fold | Why | Replaced by |
|---|---|---|
| Mode switcher (Changes, Files, Browser, Terminal, Tasks, Simulator) | Three nav levels | Tab strip (D2) |
| Review scopes PRs, Edited, Files | Duplicates; PRs are objects, not scopes | PRs section and PR tab; Edited as a Changes section; Files tab only |
| `githubLinksOpenInBerth` and the `openURL` fork | Cause 15 | Rule 4 |
| `opensOnGitHub: false` plain pills | Cause 7 | Pills always open the PR tab |
| Cmd-click-leaves-app on PR rows | Cause 16 | Menu item |
| Hover-gated PR menu button | Cause 6 | Always hit-testable `...` |
| Hover card as the only home for Start Session, Open in New Worktree | Cause 5 | Object menu and tab header; hover card stays a read-only preview |
| Skill delegation section and the CLI `wait`/`read` delegation path | Replaced | MCP (D5) |
| `berth task` agent-created tasks (origin `agent`, `agentEdited`) | Children now come from parent links; agent task editing is a second grouping system. Read `ControlServiceTasks.swift` before deciding | Parent-link grouping |
| Task row click-only-toggle | Cause 9 | Task overview tab on Return or double-click, chevron toggles |
| Launcher's own issue detail view | Cause 3 | Issue tab (the Launcher opens the tab) |

Not removed: Conversation view, handoff (design/handoff.md, still the way to move one session across harnesses), Remote, Harbor, Simulator, language servers, Review marks.

### D7. Build order (each layer ships alone)

| Layer | Scope | Removes | Proves |
|---|---|---|---|
| 0 | Interaction contract in the current UI: `Store.reveal(object)` and the shared object menu; PR pill opens the PR details tab; issue opens a details tab (reusing preview data); commit rows open a commit diff; visible `...` menus; read-only badge; comment destination chip | `opensOnGitHub:false`, Cmd-click-to-GitHub, hover-gated menu | Snapshot matrix of every surface by object (extend `-snapshotPullRequests`, `-snapshotIssueLinks`) |
| 1 | Native PR and issue tabs, actions through `gh` (comment, approve, request changes, merge with confirm, issue comment, close) | external opens by default, `githubLinksOpenInBerth` | Real `gh` against a throwaway repo, never work repos |
| 2 | Berth MCP server: `berth mcp`, capabilities, delegate_task async and wait, status, cancel, list; wake via `Store.submit`; parent-link render stays as today | skill delegation text | `-snapshotHandoffLive delegate:` pairs over all three harnesses, plus cancel and wake |
| 3 | Tab strip: fold modes, scopes and diff tabs into one strip, per-context persistence; Agents tab | mode switcher, PRs, Edited and Files scopes | `-snapshotReviewSurfaces` (terminals survive), tab persistence round trip |
| 4 | Left sidebar sections Issues and PRs, Needs Attention across kinds, nested children, task overview tab | Launcher issue detail, task toggle-only click | `-snapshotRowHeights`, multi-select, keyboard walk |
| 5 | Child polish: approvals bubble to the parent card, result cards in Conversation, Stop cascade, concurrency cap; Remote and iOS parity for PR, issue and children views | `openedBy` special cases | Remote snapshot, iOS build |
| 6 | Clean-up PR: dead code, ADR 0010 and 0011 superseded, docs (flows-review, flows-sidebar, flows-tasks, SETTINGS) and a new ADR for the object contract | all leftovers | lint and tests |

Layers 1 and 2 are independent tracks. If one goes first after layer 0, take 2: the delegation gap is the largest functional hole and needs no UI.

## E. Decisions

| # | Question | Options | Recommendation |
|---|---|---|---|
| 1 | Right-side tab scope | (a) per session plus window set for PR, issue, terminal (b) one global strip | (a), matches T3 and today's per-session `ReviewModel`. |
| 2 | Keep list + document two columns? | (a) single column, list is the Changes tab (b) keep two columns (c) single column with a "Show list" toggle when wide | (c). |
| 3 | Left sidebar shape | (a) four sections in one list (b) segmented switcher showing one kind at a time (c) sections plus a filter segment | (c). |
| 4 | Centre when a PR or issue with no session is selected | (a) keep last session (b) empty state with Start Session (c) PR or issue content in the centre | (b) when no session exists, else (a). |
| 5 | Tasks vs children | (a) keep tasks (issue or PR anchored) and nest children under parents (b) drop tasks, children only | (a); revisit after layer 4. |
| 6 | Agent-created tasks (`berth task`) | (a) delete (b) keep | (a), after reading `ControlServiceTasks.swift`. |
| 7 | Child cap | (a) none like T3 (b) 4 running per parent, depth 2 | (b); each child is a live pty. |
| 8 | MCP wiring | (a) global `mcp add` of stdio `berth mcp` (in a session without `BERTH_TAB_ID` it answers only `berth_capabilities` and refuses delegate calls) (b) per-launch injection on the launch line Berth already builds (T3 does this, tab id baked in, nothing global to install) (c) HTTP like T3 | (b) where the harness supports a launch-time MCP flag, (a) as fallback; verify Codex and agy flags and env forwarding first. |
| 14 | delegate_task blocking | (a) async plus wake (T3 default) (b) blocking by default like Claude's Task tool (c) async default, `mode: wait` available | (c). Blocking is bounded by each harness's MCP tool-call timeout (T3 caps `wait` at 45 s per call and sets a 65 min server timeout for Claude); a timed-out wait must not cancel the child and must fall back to the wake. Wake delivery needs the parent idle, so the busy-parent hold in D5 is the main risk. |
| 9 | Merge from the agent | (a) human button only (b) MCP tool too | (a). |
| 10 | Proactive tab opening (T3 does it) | (a) off (b) opt-in setting | (b), later. |
| 11 | Open child default | (a) centre tab (b) right tab like T3 | (a), the pty is a centre object; Cmd-click gives the right tab. |
| 12 | GitHub link handling | (a) always native when parsable, else Browser pane (b) keep a setting | (a). |
| 15 | Issues and PRs as sidebar sections or as pages from a footer bar like T3 | (a) sections (b) pages via footer icons, Back button (c) sections for linked items only, pages for the full lists | (c) is cheapest and keeps linked items visible; (a) if the user wants always-visible lists. Mock before layer 4. |
| 13 | Layer order | (a) 0,1,2,3,4,5,6 (b) 0,2,1,3,4,5,6 | (b). |

### Answers (2026-12-10, from the decision page)

| Question | Answer | What it changes |
|---|---|---|
| Tab scope (1) | Per session | As recommended. A PR or issue opened with no session gets a window-level set. |
| List and document (2) | Keep two columns | Overrides (c). The change list stays beside the document; no single-column mode. |
| Opening a child (11) | Right tab, like T3 | Overrides (a). The parent stays in the centre and the child opens as a right-side tab. The child's terminal must stay mounted (ADR 0002), so the right tab hosts the child's Conversation or terminal without tearing the pty down. |
| Removals (D6) | Delete all, or list them for a pick | Nothing is deleted until the user has seen the list (sent 2026-12-10). Keep the issue card behaviour the user likes: an issue gathers its folders (worktrees) and PRs under it. Whatever replaces the launcher issue view and task rows must keep that. Each removal is listed in its layer's PR so the user can veto one. |
| Sidebar (3, 15) | Linked in the sidebar, full lists as pages | (c) of decision 15: sections show the issues and PRs sessions touch; a footer bar opens full Issues and PRs pages. |
| PR or issue with no session (4) | Start-session prompt | As recommended. |
| Tasks vs children (5) | Keep both | As recommended; revisit after layer 4. |
| Blocking (14) | Continue, wake on finish, waiting optional | As recommended (c). |
| Order (13) | delegate_task first | Layer 2 ships before layer 1 (the user's answer) and also before layer 0 (orchestrator's call: the layers are independent and layer 2 needs no UI). Layer 0 is the one click rule: a click on any PR, issue, commit or session opens it inside Berth, commit rows open their diff, `...` menus are always clickable, Cmd-click no longer leaves for GitHub. |


Not asked, decided as recommended: 6 (delete agent-created `berth task` editing), 7 (4 running children per parent, depth 2), 8 (per-launch MCP injection, global fallback), 9 (merge is a human button only), 10 (proactive tabs later, opt-in), 12 (GitHub links always native when parsable).

Out of scope here: the performance pass (separate audit; flow work does not touch it), design mocks for D2 and D3 (run the mock skill before layers 3 and 4, per the "build only after sign-off" note), and the unverified items above (harness MCP registration commands, agy MCP config, env forwarding to MCP children).
