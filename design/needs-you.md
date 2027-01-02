# Needs you

Which requests that stop a session ("waiting" live status) Berth can answer in the app. In-app means a card with working keys in Conversation and Berth Remote for Claude, Codex and Antigravity. Terminal fallback means the tab switches to, or stays in, the terminal, or a notice says to answer there. Not detected means no waiting status is produced. Cells marked unprobed were not driven against the real CLI.

| Request | Claude | Codex | Antigravity |
|---|---|---|---|
| Shell command | in-app | in-app (verified 0.174) | in-app (verified 1.5.26) |
| File edit or write | in-app | in-app (apply_patch, verified 0.174) | in-app (outside-workspace create and edit prompts, verified 1.5.26) |
| MCP tool | in-app (generic permission, raw arguments) | terminal fallback (no decoder, unprobed) | terminal fallback (unprobed) |
| Web fetch or network | in-app (WebFetch) | in-app (it is the command dialog with an escalation justification, verified 0.174) | terminal fallback (unprobed) |
| Plan approval | in-app (ExitPlanMode with a plan under 64 KB) | terminal fallback (unprobed) | terminal fallback (unprobed) |
| Single-choice question | in-app | in-app (request_user_input, Plan mode only; the TUI's extra None of the above row is not shown) | not detected (unprobed) |
| Multi-question or multi-select | in-app | terminal fallback (one question only) | not detected (unprobed) |
| Free-text answer (Other) | terminal fallback (card sends option digits only) | terminal fallback | not detected (unprobed) |
| Elicitation | terminal fallback if a waiting status is reported, else not detected (unprobed) | not detected without an Action Required title (unprobed) | not detected (unprobed) |
| Subagent or tool permission | in-app (top-level Task, Agent, Skill); sidechain calls terminal fallback | terminal fallback (unprobed) | not detected (unprobed) |
| waitingFor other than permission prompt, or input needed for a tool other than AskUserQuestion and ExitPlanMode | terminal fallback | n/a | n/a |
| Question or permission inside a Code Mode script | in-app for a single-select question and a permission with a boxed target and Yes/No rows (read off the hidden terminal, `ClaudeScreenDialog`); multi-select, question tabs and other dialogs fall back. The script already has its dispatched result and its inner calls are written when it ends, so there is no open call | n/a | n/a |
| Trust folder | in-app. Claude writes no session record until it is answered, so `Store.answerStart` reads the dialog off the terminal (`ClaudeScreenDialog`) and adds a waiting record with the reason `WaitingReason.startQuestion`. Everything that waits for Claude to start checks `Store.hasStarted`. No or Escape ends Claude and closes the tab | in-app, the same way. A new tab has no session ID yet, so the record carries the tab's ID (`BrowserModel.key(of:)`) until the session is claimed, and the server then sends the phone `opened` with the real one. No leads to Codex's Command Center, so Berth closes the tab | in-app, as Codex. No exits agy and Berth closes the tab |
| Login, hooks, rate limits | not detected without a live waiting record | not detected without an Action Required title | not detected |
| Codex approvals_reviewer auto_review | n/a | no dialog, no waiting status | n/a |

## Questions in a reply

An agent often ends its turn with a question instead of a dialog, and its live status is then plain idle. `SessionRecap.question` looks for a sentence ending in `?` in the last paragraph of the last reply, outside code and not followed by a closing quote. It becomes `LiveSession.question` while the session is idle or only runs a background shell, until the next prompt: Claude through `SessionSummary.question`, Codex through the rollout's `last_agent_message`, Antigravity through its last step. Delegates never have one, because their last message goes to the session that started them.

- The row's badge and the notification say which kind it is: an exclamation mark and "Needs you" while the agent is stopped, a question mark and "Asked a question" here (`RowState.needsYou(_:isQuestion:)`, `PushAlert.question`, muted on the phone together with `needsYou`).
- The session counts for the needs-you ring, the Dock badge, the filters, the widget and Remote like a waiting one, and idle unload spares it. Sending stays allowed, so it is not `waiting`.
- It alerts once, when the turn ends, in place of Finished (`NeedsYouAlerts`). A question found at launch or after a reconnect never alerts. Another Mac can miss the alert of a turn that takes a second or two, because it never sees the session working. The phone's push comes from the Mac that runs it.
- Dismiss Question (row menu, a project's row menu, multi-selection, palette, phone) hides a question that needs no answer. `Store.dismissedQuestions` keeps its text until the session works again, and it reaches other Macs with the session's marks.
- A request without a question mark, or one followed by another paragraph, is missed.

## Project questions

`project_set_questions` alerts on the phone and the Mac when it adds a question, also while the orchestrator still works. That turn then ends without an alert of its own. Every Mac that lists the project posts its own notification, and only the project's own Mac pushes to the phone. A question is answered in the orchestrator's session, and stays until the orchestrator replaces its list.

## Remaining paths to the terminal for a representable Claude request

- No live session record for the tab 10 s after it opened (resume, /clear, delayed session file): `ConversationFallback.startGrace`.
- The pending tool call is not in the transcript 4 s after the view first saw the wait (the grace used to start at the CLI's own timestamp): `ConversationFallback.detailGrace`.
- A plan or question input over 64 KB (`TranscriptTail.maxApprovalInputBytes`; the cap used to be 4000 characters and cut any longer plan).
- The open call is not the last call of the last turn (parallel calls, a later reply, compaction): `Conversation.openCall`.
- Once suspended, a tab only returns while the live status is not waiting.

## Where

- Resolution and fallback: `Packages/BerthCore/Sources/BerthCore/ConversationApproval.swift`, `ClaudeScreenDialog.swift` (Code Mode dialogs from the screen, `Sources/TerminalScreen.swift`), `Sources/ConversationView.swift`, `Sources/ConversationApprovalCard.swift`.
- Claude questions: `Packages/BerthCore/Sources/BerthCore/RemoteQuestions.swift`. Codex: `CodexApproval.swift`, `CodexLive.swift`, design/codex.md. Antigravity: `AntigravityApproval.swift`, `AntigravityLive.swift`, design/antigravity.md.
- Keys per harness: `Harness.approvalKeys`, `Store.press` in `Sources/StoreInput.swift`.
- Remote: `Sources/RemoteServer.swift` (approvals need `.remote` and a transcript adapter).
