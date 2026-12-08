# 0007 One Harness descriptor per agent, with a capability set

## Context

Codex support (#229) added `SessionSummary.agent` and checks like `agent == .codex` in launch, idle unload, locking, the Conversation gate, the row glyph and the remote list. Each new agent would repeat those edits across views.

## Decision

`Harness` (BerthCore) is one value per agent. It contains identity (`name`, `asset`), `isOptIn`, `liveSource`, the launch command per `LaunchStart`, an optional `claim` for agents whose session id is only known after the tab runs, a live-status reader (`readLive`, returning the shared `LiveSession` records, with `liveSource` saying whether they come from processes outside Berth or from the tab itself), an optional transcript adapter into the shared turn model, and a `Capability` set (needsYou, approvals, permissionModes, modelEffortMenu, contextSize, pullRequestLinks, backgroundTasks, idleUnload, worktrees, remote, conversation, bashMode, sendsWhileWorking). `Agent.harness` finds the descriptor and the UI calls `supports(_:)`. Claude has every capability. Codex has conversation, contextSize, pullRequestLinks, needsYou, approvals, backgroundTasks, idleUnload, worktrees, remote and sendsWhileWorking. Antigravity has conversation, needsYou, approvals, idleUnload and remote. `Store.openSession(_ agent:)` is the one launch path.

`contextSize` means transcript usage context. The model catalog resolves a window and name only when the transcript lacks a window; summaries carrying a rollout window are excluded from the missing-model lookup and keep that window.

`sendsWhileWorking` means the harness accepts prompt input during a running turn. Harnesses using tab signals also need a usable waiting signal before Berth sends during that turn.

## Rejected alternatives

- A protocol with one class per agent: nothing owns state, so a struct of values and closures is enough.
- Moving session discovery behind the descriptor: `TranscriptIndex` and `CodexIndex` stay typed in `Store` (search, Review and the remote read Claude's index directly) with `Store.sessionIndex(for:)` exhaustively selecting their shared `SessionIndex` protocol (`root`, `url(ofSession:)`) for conversation readers.
- Keeping `Agent` checks where they are few: the point is that a new harness touches no views.

