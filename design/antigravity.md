# Antigravity

Antigravity is the opt-in `Harness.antigravity` descriptor in BerthCore `Harness.swift` (docs/adr/0007). It uses `.tabSignals`, `AntigravityLive.sessions` and an `AntigravityLaunch` claim, with `.needsYou`, `.approvals` and `.idleUnload`.

`AntigravityIndex` reads `~/.gemini/antigravity-cli/history.jsonl`, `annotations/<uuid>.pbtxt` and `brain/<uuid>/.system_generated/logs/transcript_full.jsonl`. The watcher refreshes the index on changes to history, annotations or brain. The live reader queries one SQLite table in read-only mode.

The sidebar lists each valid conversation UUID in history once. A transcript or annotation is optional. The title comes from the annotation's `title`, then the `<USER_REQUEST>` in the first transcript `USER_INPUT`, then the earliest history entry that is not a slash command, then the oldest history entry. The newest history workspace supplies cwd. The oldest history timestamp supplies `startedAt`, in milliseconds since the epoch on disk. The latest non-command history timestamp supplies the last prompt time, falling back to `startedAt`. Last activity uses the transcript mtime when available.

New tabs run `/bin/zsh -ilc 'agy ${BERTH_PROMPT:+-i} ${BERTH_PROMPT:+"$BERTH_PROMPT"} || exec /bin/zsh -il'`. Opening prompts for new tabs reach `agy` through the `BERTH_PROMPT` environment variable and the `-i` flag. Resume and attach run `/bin/zsh -ilc 'agy --conversation "$BERTH_SESSION_ID" || exec /bin/zsh -il'`. A new tab claims the earliest unclaimed Antigravity session started at or after the tab opened in the same cwd after resolving symlinks.

An open tab is waiting while the database reports an approval. Otherwise it is busy if its transcript changed in the last 300 seconds and the last complete step leaves the turn open. A `PLANNER_RESPONSE` with nonempty content and no calls, a `GENERIC` cancellation, or a `GENERIC` error containing `user denied permission` ends the turn. A stale or missing transcript reads idle. `statusUpdatedAt` uses the transcript mtime or the tab's open time.

Settings > General > Agents uses `antigravityEnabled` (off by default). `antigravitySessionIDs` keeps the listed ids while it is off so sidebar state survives. For snapshots, pass `-antigravityEnabled YES` with `CFFIXED_USER_HOME` pointing at a temp home containing the fixture under `.gemini/antigravity-cli`. The normal index reads it when fixture flags do not replace the scan.

Parallel tool calls, subagents and model ids from `agy models` remain unverified.

Berth reads the newest `steps.status` by index in `conversations/<uuid>.db` with a read-only SQLite connection, only while the `-wal` and `-shm` files exist (agy running), so it never creates a file and a stopped agy reads as not waiting. A crashed agy that leaves the sidecars behind can leave a stale waiting status. `observesWaiting` is true only when the query returns a status. Status `9` means a permission prompt and prevents idle unload. Status `3` means done.

The verified TUI keys are **1** allow, **2** always allow the command prefix for this conversation, **4** deny (status `7`), and **Esc** interrupt (status `6`). The approval reader matches tool calls to `GENERIC` results in transcript order and uses `CommandLine` and `toolSummary` for shell calls. File edit prompts remain unverified. Approvals are answered in the terminal. Antigravity has no Conversation transcript adapter and neither Conversation nor Remote shows an approval card.

## Plan usage

With Show plan usage and Antigravity enabled, Berth runs `agy usage` through the login shell at most once every five minutes and terminates it after 20 seconds. It parses the TSV remaining percentages into used percentages for Session (five hours) and Week (seven days), treating epoch-zero resets as idle windows. The meter shows Gemini Models whenever reported and Claude and GPT models when it reports usage. A failed fetch keeps the previous reading, and readings over an hour old dim.
