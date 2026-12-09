# Antigravity

Antigravity is the opt-in `Harness.antigravity` descriptor in BerthCore `Harness.swift` (docs/adr/0007). It uses `.tabSignals`, `AntigravityLive.sessions` and an `AntigravityLaunch` claim. Its capabilities are `.conversation`, `.needsYou`, `.approvals`, `.idleUnload`, `.remote`, `.sendsWhileWorking`, `.permissionModes`, `.attachments` (a pasted image path attaches as media) and `.bashMode` (`!` activates bash mode).

`AntigravityIndex` reads `~/.gemini/antigravity-cli/history.jsonl`, `annotations/<uuid>.pbtxt` and `brain/<uuid>/.system_generated/logs/transcript_full.jsonl`. The watcher refreshes the index on changes to history, annotations, brain or conversations. The live reader queries one SQLite table in read-only mode.

The sidebar lists each valid conversation UUID in history once, and only while `conversations/<uuid>.db` exists (checked by existence, never opened), because `agy conversations clean` removes the database but leaves `brain/<uuid>` and the history lines. A transcript or annotation is optional. The title comes from the annotation's `title`, then the `<USER_REQUEST>` in the first transcript `USER_INPUT`, then the earliest history entry that is not a slash command, then the oldest history entry. The newest history workspace supplies cwd. The oldest history timestamp supplies `startedAt`, in milliseconds since the epoch on disk. The latest non-command history timestamp supplies the last prompt time, falling back to `startedAt`. Last activity uses the transcript mtime when available.

New tabs run `/bin/zsh -ilc 'agy ${BERTH_PROMPT:+-i} ${BERTH_PROMPT:+"$BERTH_PROMPT"} || exec /bin/zsh -il'`. Opening prompts for new tabs reach `agy` through the `BERTH_PROMPT` environment variable and the `-i` flag. Resume and attach run `/bin/zsh -ilc 'agy --conversation "$BERTH_SESSION_ID" || exec /bin/zsh -il'`. A new tab claims the earliest unclaimed Antigravity session started at or after the tab opened in the same cwd after resolving symlinks.

Settings > General > Agents uses `antigravityEnabled` (off by default). `antigravitySessionIDs` keeps the listed ids while it is off so sidebar state survives. For snapshots, pass `-antigravityEnabled YES` with `CFFIXED_USER_HOME` pointing at a temp home containing the fixture under `.gemini/antigravity-cli`. The normal index reads it when fixture flags do not replace the scan.

## Conversation view

`AntigravityTranscript.read` streams complete JSONL lines from the transcript. `USER_INPUT` supplies the text inside `<USER_REQUEST>` and `PLANNER_RESPONSE` supplies replies and tool calls. Each call in a parallel batch pairs with the `GENERIC` result whose step index is the planner's step index plus the call's one-based position. The adapter shows reads, edits, writes, command output and web searches.

`Store.submit` pastes each line and sends Alt+Enter between lines (never one multiline paste, because a surface that has not seen mode 2004 turns every newline into Enter and agy submits only the first line), then Enter after 300 ms. agy queues messages sent during a turn itself (`.sendsWhileWorking`), so Berth sends them and keeps the pending bubble until the matching `USER_INPUT` is recorded, because the transcript has no queue record. Stop, and Esc or Ctrl+C typed in the terminal, record the time in `Store.interruptedAt`. `Store.refreshLive` passes that time to `LiveProbe.Tab.interruptedAt`, so an interrupted prompt reads idle until a newer transcript write, for both the database and the transcript heuristics.

A fresh tab has no session id, so Conversation delivers the first message to the tab (`Store.submit(_:files:toUnclaimedTab:)`) and keeps the pending bubble until the session is claimed and records it. A launch with an opening prompt uses the environment and flag described above. Antigravity can be a handoff source. Handoff targets need to accept delivery to a new tab before its first prompt, which Antigravity cannot do.

The view omits thinking rows. The index skips scanning transcripts for pull request tags. The slash command list stays empty because agy's files do not expose a command catalog.

Chrome: `Harness.antigravity.summaryContext` reads the model and `input_tokens + cache_read_tokens` of the last `PLANNER_RESPONSE` row (`AntigravityTranscript.lastContext`). agy never reports a window, so `AntigravityModels.window(for:)` maps the model family (`gemini` 1,000,000, `claude` 200,000, an assumption) and other models show tokens without a percentage. `Harness.modelSwitching` lists `agy models` (login shell, cached per launch in `Store.modelCatalogs`) and switches by submitting `/model <slug>` while idle; agy saves that as the default for new sessions too. Effort is part of the slug. agy records no mode on disk, so `Harness.modeTracking` starts at `auto` and `Store.cycleMode` advances `Store.trackedModes` on every Shift+Tab Berth sends, in the order probed from agy 1.5.27: auto, plan, default (no label in agy, shown as Ask), acceptEdits. It drifts when Shift+Tab is pressed in the terminal view, in another terminal, or after Berth restarts; resumed sessions are assumed to start in auto. New sessions pass the chosen model as `--model` (and `--effort` when set; the chip offers no effort picker, it is part of the slug), resumes pass neither. `Harness.launchModels` lists `agy models` for the chip and Settings. Handoff to agy opens the tab with the prompt in `BERTH_PROMPT` (`agy -i`) instead of pasting, since agy has no session id to paste to yet.

## Live status and approvals

Berth queries `steps` in `conversations/<uuid>.db` with a read-only SQLite connection while both the `-wal` and `-shm` files exist. Any status `9` means the tab is waiting, even if a later step has finished. The query selects the earliest status `9` by step index, or the newest step when there is no wait. `observesWaiting` is true only when the query returns a status. Status `3` means done. A crashed agy that leaves its sidecars behind can leave a stale waiting status.

When the tab is out of the waiting state, statuses `1` (pending), `2` (running) and `8` (generating) mean busy regardless of transcript age unless a Stop, Esc or Ctrl+C came after the last transcript write. The newest step at status `6` (canceled) means idle. For other statuses or when the database is unavailable, the tab is busy when the transcript changed in the last 300 seconds, the change is newer than any recorded Stop, and the last complete step leaves the turn open. A `PLANNER_RESPONSE` with nonempty content and no calls, a `GENERIC` cancellation, or a `GENERIC` error containing `user denied permission` ends the turn. `statusUpdatedAt` uses the transcript mtime or the tab's open time in milliseconds and adds the pending step index while waiting.

The approval reader uses the waiting step index to select the pending call. Without a waiting row it checks the transcript tail for the first unanswered call in the latest planner response. Command cards use `CommandLine` and `toolSummary`. File cards show the path and any available edit or new content.

In agy 1.5.26 the command dialog offers **1** to run, **2** to always allow for the conversation, **3** to persist the permission and **4** to cancel. The file create and edit dialogs outside the workspace offer **1** to allow, **2** to always allow non-workspace access and **3** to reject. Berth's Allow and Always Allow send **1** and **2** in both dialogs. Deny sends **Esc**, which cancels either dialog.

## Remote

Berth Remote lists enabled Antigravity sessions and streams their transcripts from the Mac's `brain` watcher. Open tabs accept prompts and Stop through the same Store paths as the Mac. The phone shows approval cards using the existing approval keys and activity payload, and waiting sessions use the shared push path. Starting a session from Remote passes a supplied opening prompt at launch so agy can create the session before the Mac returns its id.

## Search, stats, edited files and notices

Search, Stats and the Review edited scope read `transcript_full.jsonl` through the `Harness` closures. Search text is `USER_INPUT` prompts and `PLANNER_RESPONSE` content. Stats take `input_tokens`, `output_tokens` and `cache_read_tokens` of each `PLANNER_RESPONSE`. Edited files are the `Path` of `write_file` and `edit_file` calls. `SYSTEM_MESSAGE` steps become notice rows. Steps carry no image data and no compaction record, so Antigravity shows no images and no compaction row.

## Plan usage

With Show plan usage and Antigravity enabled, Berth runs `agy usage` through the login shell at most once every five minutes and terminates it after 20 seconds. It parses the TSV remaining percentages into used percentages for Session (five hours) and Week (seven days), treating epoch-zero resets as idle windows. The meter shows Gemini Models whenever reported and Claude and GPT models when it reports usage. A failed fetch keeps the previous reading, and readings over an hour old dim.

Antigravity plan usage is Mac-only.
