# 0012 Delegation is a Berth MCP server over the control socket

## Context

Delegating to another session used to mean the agent ran `berth open-session`, `wait`, `read`, `send` and `close` itself, knew their syntax from the skill, and polled. Nothing pushed the result back, nothing capped the fan-out, and Codex and Antigravity only knew the skill text. ADR 0008 (not in this repository) is the control socket these calls still use.

## Decision

`berth mcp` is a stdio MCP server inside `berth-cli` (`MCPServer`, newline-delimited JSON-RPC). It holds no state: each tool call becomes one `ControlRequest` to the existing socket, with identity from `BERTH_TAB_ID`, `BERTH_SOCKET` and `BERTH_TOKEN` like every `berth` call. Without them it answers `initialize`, `tools/list` and `berth_capabilities` (that it is outside Berth) and refuses the delegate tools, so a global registration is harmless in a terminal Berth did not start.

Tools: `berth_capabilities`, `delegate_task`, `delegate_status`, `delegate_wait`, `delegate_send`, `delegate_cancel`, `delegate_list`. One result shape for every harness: `delegateId` (the child tab id prefix), `status` (starting, working, waiting, idle, failed, cancelled), `summary` (the child's last reply, 4000 characters at most) and `pendingQuestion` when waiting.

The app side is `ControlServiceDelegate.swift`. A delegate is a real session tab opened in the background (`openSession(selectsTab: false)`), linked with `linkChildTab` so it carries a `parentLink`, nests under the parent row and joins the parent's task. Its prompt is wrapped in a `<berth_delegate>` block telling it to do the work itself; `Handoff.message(in:)` strips that block, so titles and Conversation bubbles show the real prompt. Isolation `worktree` reuses the existing worktree launch.

Results are pushed. When a child settles to idle (or fails), Berth queues a `<berth_delegate>` message per parent and sends it with `Store.submit` only while the parent is idle, holding it while the parent is working or waiting and retrying when `submit` refuses. A child waiting on the user gets no wake; it surfaces in Needs Attention, as an orange dot on its document tab and as an orange count badge on its parent's row (`Store.waitingChildCount`). The wake is a `<berth_delegate_result>` block holding the `ControlDelegate` JSON; `Handoff.message(in:)` strips it and Conversation draws it as a result card (`ConversationDelegateResultCard`), while Remote shows `DelegatePolicy.readable` text. Stop on a parent (`Store.interrupt`) interrupts its running children (`Store.stopChildren`) and suppresses their wakes, and unloading a parent with running children asks once (`UnloadConfirmSheet`) and closes them with it. A `delegate_wait` or `delegate_status` that already returned the settled result suppresses the wake; a timed-out wait does not, and never cancels the child. One wait call is capped at 45 s. `delegate_cancel` interrupts then closes the tab through `Store.interrupt` and `Store.close`, and `Store.close` drops the parent link and pending task join of a session that never wrote a transcript, so a child closed before doing anything leaves no row.

A delegate with no session yet is `waiting`, not `starting` for ever: Codex writes no rollout before its first message, so a folder it has not trusted (read from `config.toml` projects, `CodexTrust`) holds the tab on its trust screen with no claim. `DelegatePolicy.unstarted` reports waiting with a question after 3 s on a trust screen, or 30 s of silence for any harness, and `ControlServiceDelegate.status(of:)` uses it while the tab has no session id. `delegate_task` makes `Store.deliver` wait 30 minutes for Codex's Ready title instead of 60 s, so a trust screen answered later still gets the prompt submitted, with the draft as the fallback when the wait expires. A delegate child is never a top-level sidebar row: `Store.delegateStates` (`DelegateState`, observable, not persisted, dropped in `Store.close`) keeps it out of `unlistedClaudeTabs` until the claim nests it under its parent, supplies its title before it has one, and feeds the parent's waiting badge through `Store.waitingChildCount`.

Limits live in `DelegatePolicy` (pure, unit tested): 4 running children per parent, where running means starting, working or waiting, and depth 2, meaning a session that is itself two delegation levels below a user session cannot delegate again.

Permission: `delegate_task` accepts only `permission: inherit`. Modes are not comparable across harnesses (Antigravity's auto is not Claude's auto), so the one clamp that is sound is for plan: a parent in plan mode (read from the Conversation model or `Store.trackedMode`) starts its delegate in plan (`--permission-mode plan` for Claude, `--mode plan` for Antigravity), and Codex, which has no plan launch flag, is refused. Otherwise the delegate starts in its harness's default mode, where sensitive actions ask the user in Berth. An unknown parent mode is treated as no clamp.

## Wiring

Claude and Codex get the server per launch, only while Agent control is on (`ControlService.mcpEnvironment` is empty otherwise), so a user who never opted in sees no change and nothing global is written. Values travel in tab environment variables (`BERTH_MCP_CONFIG`, `BERTH_MCP_COMMAND`) and the launch line only references them, so no path or JSON is interpolated into shell. Claude: `--mcp-config "$BERTH_MCP_CONFIG" --allowedTools "mcp__berth__*"`, without `--strict-mcp-config` so the user's own servers stay. Codex: `-c mcp_servers.berth.command`, `args`, `env_vars` (`BERTH_TAB_ID`, `BERTH_SOCKET`, `BERTH_TOKEN`, because Codex filters the environment of MCP children) and `default_tools_approval_mode="approve"`. `attach` launches get neither.

Antigravity has no launch-time MCP option, so Settings > Agent Control writes one global entry into `~/.gemini/config/mcp_config.json` on click, next to its skill and hook, keeping other entries and a backup. The entry's command is the bundled `berth-cli`; Berth rewrites it at launch if the app moved.

## Known limits

- Antigravity asks the user to approve each call to an MCP tool ("McpTool" tool confirmation), and its `mcp_config.json` schema drops `trust` and `alwaysAllow`, so an Antigravity parent's first `delegate_task` waits for a click or an Always Allow. Claude (`--allowedTools`) and Codex (`default_tools_approval_mode`) do not ask.
- How `--mcp-config` interacts with a user-scope server also named `berth` is unverified.
- The 4-child cap counts delegates in memory, so it resets when Berth relaunches. The depth cap reads `parentLinks` (`Store.delegationDepth`), which persist, and concurrent `delegate_task` calls reserve their slot before awaiting (`ControlService.startingChildren`), so two calls cannot both pass the cap.

## Rejected alternatives

- HTTP like T3 Code: needs a localhost listener and a per-session header, and Berth listens only for Remote.
- `claude mcp add` and `codex mcp add` globally: writes to user config without a click per session and cannot carry the tab id.
- Blocking by default like Claude's Task tool: bounded by each harness's MCP tool-call timeout. Async plus a wake with an optional capped wait covers both.
- The CLI path (`open-session --background`, `wait`, `read`, `send`, `close`) stays: the skill still uses it for a separate working session and for terminals, and the snapshot probes drive it. Only the skill's "Delegating to a sub-session" steps are gone, and the `openedBy` rule stays because those commands still need it.
