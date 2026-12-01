# Harness handoff

Continue a session in the other enabled harness (Claude to Codex or back), modelled on T3 Code's context handoff. Needs two enabled harnesses and the Conversation view.

Trigger: the model chip menu in the Conversation view (Handoff section, "Continue in Codex" / "Continue in Claude"; Codex's read-only chip becomes a menu when a target exists), the session tab's sidebar context menu, and the command palette (`AppAction.continueIn(agent)`). `Store.handoffTargets(from:)` is the one gate: a session tab with a session id, Conversation enabled, another enabled harness that supports `.conversation`.

Pending: `Store.pendingHandoffs` (tab id to target, in memory) shows `HandoffPendingRow` above the composer with both harness logos and a cancel button. Nothing else changes until the next send.

Send: `ConversationModel.send` routes a plain message (not `/` or `!`) to `Store.sendHandoff`. It refuses, keeping the draft and showing a notice, while the source is busy or waiting or has background tasks. Otherwise it reads the source transcript through `Harness.readTranscript`, builds the prompt with BerthCore `Handoff`, opens a new session of the target in the source tab's folder (`openSession`, `.main` checkout, never a new worktree), selects it and sends. A Codex tab without a claimed session id is sent as soon as its title reads Ready (bracketed paste, then Enter); every other tab goes through `Store.submit`. If delivery fails, the prompt is left in the new tab's draft. Images and attachments are not carried, and the prompt says so.

Context: not a model-written summary. `Handoff.context` takes the parsed turns of either harness and keeps the first user message and the latest user and assistant messages, then fills newest first with user and assistant text, failed command output, plans and changed file paths, up to 64 KB (about 16k tokens, `Handoff.budgetBytes`), each item cut at 6 KB. The header names the source harness, session id and transcript path, and a list of what was left out (at most 40 lines) lets the target read the rest itself. The transcript is read through the same tail window as the Conversation view (at least 50 entries and 5 prompts), so earlier turns are listed as not read. The block sits between `<berth_handoff>` tags before the user's message; `Handoff.message(in:)` strips it from prompt bubbles and from the session title.

Link: `Store.handoffLinks` (new session id to `HandoffLink` with the source agent and session id), stored as the `handoffLinks` JSON string in UserDefaults behind `persistsTabs`. A Codex tab gets its link when the rollout is claimed (`Store.handoffClaims`). The new conversation starts with `HandoffDivider` (Context handoff, "Claude to Codex" with logos, Open source conversation) and its sidebar row shows "Continued from Claude", both selecting the source session, which stays open.

Handing back is the same action from the new session and sends the full bounded history again. Sending only what changed since the last handoff is not built.

Unverified against the real CLIs: Codex's Ready title arriving before the first message, and how Claude Code and Codex display a 64 KB paste.

Snapshots: `-snapshotHandoff pending|divider|send:<message>|sendWithoutPending:<message>` (docs/SNAPSHOTS.md).
