# Antigravity

Antigravity is the opt-in `Harness.antigravity` descriptor in BerthCore `Harness.swift` (docs/adr/0007). It uses `.tabSignals`, `AntigravityLive.sessions` and an `AntigravityLaunch` claim. It has no capabilities. The transcript tail supplies a busy or idle signal for open tabs, but without a needs-you signal `.idleUnload` would unload a tab parked on an approval and lose the prompt. The other capabilities need adapters or signals that Berth does not have for this harness.

`AntigravityIndex` reads `~/.gemini/antigravity-cli/history.jsonl`, `annotations/<uuid>.pbtxt` and `brain/<uuid>/.system_generated/logs/transcript_full.jsonl`. Berth never edits these files or reads Antigravity's SQLite databases. The watcher refreshes the index on changes to history, annotations or brain.

The sidebar lists each valid conversation UUID in history once. A transcript or annotation is optional. The title comes from the annotation's `title`, then the `<USER_REQUEST>` in the first transcript `USER_INPUT`, then the earliest history entry that is not a slash command, then the oldest history entry. The newest history workspace supplies cwd. The oldest history timestamp supplies `startedAt`, in milliseconds since the epoch on disk. The latest non-command history timestamp supplies the last prompt time, falling back to `startedAt`. Last activity uses the transcript mtime when available.

New tabs run `/bin/zsh -ilc 'agy || exec /bin/zsh -il'`. Resume and attach run `/bin/zsh -ilc 'agy --conversation "$BERTH_SESSION_ID" || exec /bin/zsh -il'`. A new tab claims the earliest unclaimed Antigravity session started at or after the tab opened in the same cwd after resolving symlinks.

An open tab with a session id is busy when its transcript was modified in the last 300 seconds unless the last complete decoded step is a `PLANNER_RESPONSE` with nonempty content and no tool calls. That step ends the turn. A stale or missing transcript reads idle. `statusUpdatedAt` uses the transcript mtime or the tab's open time. `observesWaiting` is false. A session parked on an approval prompt has no approval signal and reads idle after 300 seconds, which is why idle unload stays off for it.

Settings > General > Agents uses `antigravityEnabled` (off by default). `antigravitySessionIDs` keeps the listed ids while it is off so sidebar state survives. For snapshots, pass `-antigravityEnabled YES` with `CFFIXED_USER_HOME` pointing at a temp home containing the fixture under `.gemini/antigravity-cli`. The normal index reads it when fixture flags do not replace the scan.

Unverified: terminal title, approval prompts and keys, shell steps, parallel tool calls, subagents, model ids from `agy models` and plan usage from `agy usage`.
