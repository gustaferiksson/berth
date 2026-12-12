# Performance baseline, 2026-12-11

The measuring harness and the numbers it gives on current main (d10be6d9 plus the harness). No fixes are in this change. Every later performance PR cites a row of the table below before and after.

## How it is measured

`scripts/perf.sh` builds `PERF=1 ./build.sh` (Release `-O`, DEBUG snapshot hooks, no debug dylib, ad-hoc signed, output in `.build-perf`) and runs each scenario 3 times in a fresh process under `env -i` with a fresh empty home. The table gives the median over those launches and the range in brackets. Flags and row format: docs/SNAPSHOTS.md (Performance).

Why an optimised build: Debug is `-Onone` and wraps every view in AnyView, which inflates body time several times and distorts which views are expensive. The snapshot hooks only exist under DEBUG, so the perf build is Release flags with the DEBUG condition switched on. Timing in this build is the shipping code path; the counters are no-ops in a normal Release.

Fixture (one process): 20 repositories, 1000 sessions over Claude, Codex and Antigravity, a 400-turn Claude transcript (5.7 MB, the Conversation view windows it to the last 18 turns), 10 extra terminal tabs (13 tabs in all with the setup ones) and, in the `working` scenarios, 8 sessions streaming: 7 open tabs get a fresh `lastActivity`, context size and busy status every second through `Store.refresh()`, and the open Conversation gets a transcript record every second. The `quiet` scenarios use the same data with nothing changing.

Columns: wall ms is the action until the display flush; main thread ms is thread CPU time until the action settled (400 to 600 ms after it, so animations are included for toggles); longest stall is the longest single main-thread run seen; body evals are instrumented view bodies per action (`PerfCounters.body`, one line in each hot view); Store notifications are `@Observable` change callbacks per action by stored property, coalesced per main-actor turn.

Host: Apple M3 Pro, 12 cores, 36 GB, macOS 27.2.1, Xcode 27.2.

## Baseline

| scenario | step | wall ms | main thread ms | longest stall ms | body evals | Store notifications | top views | top properties |
|---|---|---|---|---|---|---|---|---|
| document-tabs | switch document tab to agent | 37 (34.8 to 42.4) | 37 (34.7 to 42.4) |  | 11 (11 to 11) | 0 (0 to 0) | ConversationBottomBar 2, ConversationComposer 2, ConversationStatusBar 2, ConversationView 2 |  |
| document-tabs | switch document tab to commit | 22.5 (22.1 to 23.2) | 22.4 (22 to 23) |  | 2 (2 to 2) | 0 (0 to 0) | ReviewDiffColumn 1, ReviewFileList 1 |  |
| document-tabs | switch document tab to issue | 38.3 (37.9 to 39.5) | 38.2 (37.8 to 39.5) |  | 3 (3 to 3) | 1 (0 to 1) | ReviewDiffColumn 2, ReviewFileList 1 |  |
| document-tabs | switch document tab to pull request | 23.2 (22.9 to 24.3) | 23.2 (22.9 to 24.3) |  | 2 (2 to 2) | 0 (0 to 0) | ReviewDiffColumn 1, ReviewFileList 1 |  |
| panes | right sidebar switch mode | 47 (45.3 to 49) | 55.4 (55.1 to 58.1) |  | 12.4 (12.2 to 12.5) | 4 (4 to 4) | ContentView 1.5, PanedSplit 1, PaneHost 1, ReviewDiffColumn 1 | sessionPanes 1, reviewModels 0.8, selectedTabID 0.5, terminalSearch 0.5 |
| quiet | conversation scroll | 15 (14.5 to 16.1) | 14.6 (14.2 to 15.8) |  | 7.1 (7 to 7.1) | 0 (0 to 0) | ConversationTurnView 3.1, ConversationBottomBar 0.9, ConversationComposer 0.9, ConversationStatusBar 0.9 |  |
| quiet | launcher open to focused field | 58.1 (56.6 to 59.6) | 61.3 (59.9 to 64.3) |  | 3.6 (3 to 4.1) | 1 (1 to 1) | Launcher 2, ContentView 1, ConversationTurnView 0.2, ConversationBottomBar 0.1 | launcherMode 1 |
| quiet | select session row | 44.8 (43.9 to 45.3) | 59.3 (58.2 to 59.7) | 8.5 (8.2 to 8.6) | 26.2 (26 to 26.2) | 3.6 (3.6 to 3.6) | SessionItem 14, ReviewFileList 3.6, ContentView 1.8, ConversationButton 0.9 | reviewModels 0.9, seenAt 0.9, selectedTabID 0.9, terminalSearch 0.9 |
| quiet | select tab | 44.4 (43.3 to 44.4) | 60 (59 to 61.9) | 8.8 (8.5 to 8.8) | 30 (29.9 to 30) | 4.2 (4.2 to 4.2) | SessionItem 13.6, ReviewFileList 3, ContentView 1.8, PanedSplit 1 | selectedTabID 1, terminalSearch 1, reviewModels 0.8, seenAt 0.8 |
| quiet | toggle Review panel | 154.1 (133.3 to 159.2) | 467.1 (455.3 to 493.3) | 77.9 (75.3 to 79.5) | 137.4 (133.1 to 140.3) | 1.5 (1.5 to 1.5) | ConversationTurnView 42.5, ConversationBottomBar 18.5, ConversationComposer 18.5, ConversationStatusBar 18.5 | showsReviewPanel 1, reviewModels 0.5 |
| quiet | toggle session sidebar | 5.7 (4.7 to 6.2) | 439.7 (430.6 to 493.5) | 206.6 (205.4 to 215.5) | 102.7 (98.7 to 114.2) | 0 (0 to 0) | ConversationTurnView 39.8, ConversationComposer 12.2, ConversationBottomBar 11.7, ConversationStatusBar 11.7 |  |
| quiet | unrelated session status flip | 67.4 (63.1 to 68.7) | 69.3 (68.7 to 78.9) |  | 46.9 (46.5 to 46.9) | 2 (2 to 2) | SessionItem 19, SessionRow 18.9, ConversationBottomBar 1, ConversationComposer 1 | liveBySession 1, turnStarts 1, liveSessions 0 |
| quiet-idle | idle | 0.2 (0.2 to 0.2) | 3.8 (3.6 to 4.2) | 5.1 (5.1 to 5.2) | 0 (0 to 0) | 0 (0 to 0) |  |  |
| segments | open pull request list | 31.8 (30.3 to 32.3) | 35.7 (34 to 35.8) | 5.1 (5.1 to 5.1) | 5.7 (5.7 to 5.7) | 0 (0 to 0) | ItemScopeRow 2.6, ContentView 1, ItemScopeList 1, SessionRow 0.6 |  |
| segments | switch sidebar segment | 90.1 (89.7 to 92.1) | 102.9 (94.9 to 104.5) | 7.2 (7 to 7.5) | 28.3 (28.3 to 28.4) | 1 (1 to 1) | ItemScopeRow 7.8, SessionRow 6.6, SessionItem 6.3, TabItem 1.5 | sidebarSegment 1 |
| typing | typing | 11.7 (10.2 to 12.3) | 13.4 (13 to 13.7) |  | 11.4 (11.3 to 11.8) | 1 (1 to 1) | ConversationBottomBar 2.4, ConversationComposer 2.4, ConversationStatusBar 2.4, ConversationView 2.4 | conversationDrafts 1 |
| typing-store-echo-delayed | typing with the Store echo delayed 5000 ms | 9.3 (9.3 to 9.3) | 10.3 (10.1 to 10.3) |  | 0 (0 to 0) | 0 (0 to 0) |  |  |
| working | live conversation scroll while streaming | 15.8 (15.4 to 16.5) | 15.3 (15.2 to 16) |  | 6.9 (6.9 to 7) | 0 (0 to 0) | ConversationTurnView 2.5, ConversationBottomBar 0.8, ConversationComposer 0.8, ConversationStatusBar 0.8 | activeSessions 0, groups 0, liveBySession 0, liveSessions 0 |
| working | select session row | 30.9 (29.9 to 39.1) | 111.8 (101.4 to 112.9) | 11.2 (11.1 to 11.5) | 66.7 (64.8 to 70.5) | 8.5 (8.4 to 9.1) | SessionItem 25.2, SessionRow 22.3, ReviewFileList 4.3, ContentView 3.1 | reviewModels 1.5, seenAt 0.9, selectedTabID 0.9, terminalSearch 0.9 |
| working | select tab | 39.2 (27.4 to 41.1) | 115.1 (112 to 116.2) | 13.7 (13.4 to 14.6) | 75.5 (75.1 to 81.8) | 9.8 (9.7 to 9.8) | SessionItem 23, SessionRow 22, ReviewFileList 3.5, ConversationPartView 2.9 | reviewModels 1.4, selectedTabID 1, terminalSearch 1, seenAt 0.9 |
| working | unrelated session status flip | 41.8 (40.5 to 47.6) | 117.7 (113.8 to 120.5) |  | 70.9 (69.9 to 71.1) | 5.5 (5.5 to 5.5) | SessionItem 27.7, SessionRow 26, ConversationTurnView 2, ConversationBottomBar 1.6 | liveBySession 1, turnStarts 1, activeSessions 0.5, groups 0.5 |
| working-idle | idle with streaming sessions | 60143.8 (60006 to 60882.1) | 16488.7 (14962.9 to 16547.3) |  | 4625 (4558 to 4836) | 464 (464 to 472) | SessionRow 922, SessionItem 885, ConversationPartView 544, ConversationTurnView 345 | activeSessions 58, groups 58, liveBySession 58, liveSessions 58 |
| working-typing | typing | 5.9 (5.3 to 6) | 8.7 (7.8 to 8.9) |  | 15.4 (15.2 to 16.3) | 1 (1 to 1) | ConversationBottomBar 2.8, ConversationComposer 2.8, ConversationStatusBar 2.8, ConversationView 2.8 | conversationDrafts 1, activeSessions 0, groups 0, liveBySession 0 |

`typing` is per keystroke over 75 key events sent through `NSWindow.sendEvent`, each followed by a display flush, so the numbers include the flush the harness forces. `typing-store-echo-delayed` delays the Store write of each keystroke by 5 s (`-snapshotComposerEchoDelay 5000`): with it the Store, and everything that reads it, stays out of the loop.

## Reading the table

- Typing costs 13.4 ms a keystroke and the Store echo is not the main cost: with the echo delayed it is still 10.3 ms and 0 body evaluations, so about 10 ms is AppKit text layout plus the forced display flush. The echo adds about 3 ms and 11 body evaluations (ConversationView, ConversationComposer, ConversationBottomBar and ConversationStatusBar about 2.4 each).
- Session switch is 60 ms of main thread with nothing streaming and 112 to 115 ms with streaming, with 26 to 75 body evaluations; SessionItem and SessionRow account for most of them, so the sidebar re-evaluates rows on a selection change.
- An unrelated session's status flip costs 69 ms (quiet) to 118 ms (streaming) and about 47 to 71 body evaluations, 19 to 28 of them SessionItem.
- The left sidebar toggle is 5.7 ms to the first flush but 440 ms of main thread over the settle window and one 207 ms stall; the Review panel toggle is 467 ms with a 78 ms stall and 137 body evaluations (ConversationTurnView 42, the bottom bar views 18 each). Both re-evaluate the whole Conversation for a layout change.
- Idle with nothing streaming is clean (0 body evaluations). With 8 streaming sessions the main thread is busy 27 percent of the time (16.5 s of 60 s), 4625 body evaluations and 464 Store notifications, 58 each for activeSessions, groups, liveBySession and liveSessions: one refresh a second invalidates the sidebar every time.
- The sidebar segment switch (#873) is 103 ms. The document tab switches (#874, measured in a separate Review fixture) are 22 to 38 ms.

## Targets

| step | baseline main thread | target |
|---|---|---|
| typing, per keystroke | 13.4 ms quiet, 8.7 ms with 8 streaming sessions | 1.5 ms or less |
| session switch (select tab, select session row) | 60 ms quiet, 112 to 115 ms streaming | 8 ms or less |
| launcher, Cmd-N to focused field | 61 ms | 16 ms or less |
| left sidebar toggle | 440 ms over the settle window, longest stall 207 ms | one frame (8.3 ms at 120 Hz) of main-thread work per frame |
| right sidebar toggle (Review panel) | 467 ms over the settle window, longest stall 78 ms | one frame of main-thread work per frame |
| right sidebar mode switch | 55 ms | one frame of main-thread work per frame |
| idle, 60 s with 8 streaming sessions | 16.5 s main thread, 4625 body evaluations | near zero body evaluations when nothing visible changes |
| idle, 60 s with nothing streaming | 3.8 ms main thread, 0 body evaluations | stays at zero |

## Step 0, checking the harness

Measured on 558c64db with the fixture window at 1800 by 1100 pt. At the old 1100 pt width the conversation column was about 240 pt and the composer wrapped every 20 characters, so the rows here and below differ from the baseline table.

- The 400-turn transcript is laid out: the scroll step evaluates ConversationTurnView 3.1 to 3.2 times per action, and the window saved after the steps shows the last turns and the composer.
- Working typing is cheaper than quiet typing because of core placement, not less work. Time Profiler samples carry the core they ran on: the streaming latency run had 5901 of 6363 main-thread samples on performance cores, quiet typing 46 to 65 percent, and typing with the echo delayed 799 of 804 on efficiency cores. A process that streams stays busy enough to be kept on performance cores, so the same keystroke costs less CPU time there. Compare typing only within one scenario.
- The 10.3 ms with the echo delayed is neither the forced flush nor text layout. Main thread per keystroke, quiet:

| variant | main thread ms | wall ms |
|---|---|---|
| composer, forced flush (the table's row) | 13.8 | 12.5 |
| composer, no forced flush | 10.7 | 1.0 |
| composer, echo delayed, no flush | 9.8 | 2.7 |
| bare NSTextView in a window of its own, no flush | 5.7 | 2.9 |
| bare TextKit 2 text view in the composer's SwiftUI slot, no flush | 9.5 | 2.6 |
| the same with TextKit 1 | 3.1 | 1.7 |

  The trace names the cause. A TextKit 2 NSTextView swaps its viewport fragment subviews on every insert, `-[_NSConstraintBasedLayoutHostingView constraintsDidChangeInEngine:]` reaches `AppKitPlatformViewHost._layoutMetricsInvalidatedForHostedView`, and SwiftUI lays out the whole window again (`NSHostingView.layout` and `ViewGraphRootValueUpdater.render` hold most samples). TextKit 1 has no fragment views, so the host is never invalidated.
- Keystroke latency (the `keylatency` step: a key every 40 ms posted from a background queue, from the event timestamp to the next Core Animation commit) is p50 18.2, p95 24.4, max 38.1 ms quiet and p50 15.5, p95 45.5, max 113 ms with 8 sessions streaming.

## Composer

The draft moved out of Store into a per-tab `ComposerDraft` whose text is not observed (only emptiness, the `!` prefix, attached files and external writes are), the composer uses TextKit 1, the bottom bar height lives in an observable read only by the modifiers that pad by it, and the composer body runs again only when its shape (expanded, field width and height) changes. A keystroke evaluates no SwiftUI body now. Before is a build of 558c64db, after is 572a33de, both by `scripts/perf.sh` on this host with 3 launches; medians:

| scenario | step | wall ms | wall p95 / max ms | main thread ms | body evals |
|---|---|---|---|---|---|
| typing | typing | 12.7 → 2.9 | 15.2 / 23.1 → 5.3 / 28.6 | 13.6 → 3.6 | 11 → 0.1 |
| typing-store-echo-delayed | typing with the Store echo delayed 5000 ms | 9 → 3.2 | 11.2 / 18.2 → 4.8 / 18.8 | 9.7 → 3.5 | 0 → 0 |
| working-typing | typing | 6.6 → 1 | 11.8 / 17.6 → 4 / 16.1 | 10.1 → 5.3 | 12.8 → 1.5 |
| keylatency | keystroke to commit latency, key every 40 ms | 18.2 → 8.5 | 24.4 / 38.1 → 15.1 / 39 | 15.3 → 7.3 | 6.9 → 0 |
| working-keylatency | keystroke to commit latency, key every 40 ms | 15.5 → 11.7 | 45.5 / 113.3 → 29.6 / 77.6 | 14.4 → 10.4 | 8.5 → 2 |
| working-idle | idle with streaming sessions | 60032.5 → 60295.3 | 60032.5 / 60032.5 → 60295.3 / 60295.3 | 16056.6 → 15780.2 | 3953 → 3957 |

The main thread time of every other row moved less than 6.5 percent either way. One wall median moved more: `working` select tab, 32.4 to 41.7 ms, because each launch lands near 31 or near 42 ms in both builds (body evaluations split the same way, 75 or 81). Typing is still 3.6 ms against the 1.5 ms target. The keystroke p95 under streaming (29.6 ms) is now set by the streaming refresh, which still takes 15.8 s of 60 s of main thread.

## Streaming idle

A Time Profiler trace of 20 s of streaming idle put about 85 percent of the main thread in per-frame SwiftUI work (render, window layout and the constraint pass), not in `Store.refresh` (5 percent). Freezing each time-driven view in turn over 20 s: all running took 4621 ms, the working glyph frozen 1477 ms, everything frozen 889 ms. The glyph beside "Working" swapped its Text every 120 ms, a layout change that relaid out the whole Conversation each tick. It now stacks every frame and switches them by opacity, which changes only the display list. The 30 Hz shimmer, the agent spinner and the sidebar dots together cost about 19 ms a second after that.

Two smaller changes ride along: `prepareRepositoryModels` no longer writes `reviewModels[filesKey] = nil` when the key is absent (a subscript write always notifies, once per refresh), and `AppUpdater` and `endTerminalSearch` skip their writes when there is nothing to clear. The streaming simulation also keeps every summary field but `lastActivity` and the context now; it used to reset `lastPrompt` and drop branches and links, which made task formation rerun every second. That harness change is in the "before" build here (8cc87d68), so the rows compare like with like; after is 26575d5a, 3 launches each:

| scenario | step | wall ms | wall p95 / max ms | main thread ms | body evals |
|---|---|---|---|---|---|
| working-idle | idle with streaming sessions | 60203.3 → 60070.3 | 60203.3 / 60203.3 → 60070.3 / 60070.3 | 15408.4 → 3394.1 | 3968 → 2568 |
| working-keylatency | keystroke to commit latency, key every 40 ms | 11.9 → 12.1 | 20.8 / 68.7 → 22.1 / 51.5 | 10 → 10.4 | 1.9 → 1.8 |
| working | select tab | 36.8 → 39.9 | 218.6 / 223.4 → 201.2 / 221.8 | 98.3 → 95.9 | 72.1 → 69.9 |
| working | select session row | 31 → 29.8 | 68.1 / 76.6 → 61.1 / 66 | 94.9 → 90.9 | 70.5 → 67.6 |
| working | unrelated session status flip | 43.2 → 42.2 | 55.4 / 58.9 → 55 / 59.4 | 105.7 → 105.5 | 73.3 → 71.6 |
| quiet-idle | idle | 0.2 → 0.2 | 0.2 / 0.2 → 0.2 / 0.2 | 3.9 → 3.4 | 0 → 0 |

Every other row moved less than 6.5 percent of main thread either way. Keystroke latency under streaming did not move. A trace of that step on 26575d5a shows a mixed tail: each refresh is about 8 ms of Store work followed by 30 to 50 ms of SwiftUI update for the sidebar, a transcript record is about 70 ms with a third of it Markdown rendering on the main thread, and whole-window layout passes of 40 to 65 ms carry no app frames at all.

## Recipe, xctrace

The SwiftUI template does not record here. It attaches and runs, but the saved trace has no SwiftUI data ("Trace file had no SwiftUI data"), so use Time Profiler plus Hangs.

1. `PERF=1 ./build.sh`.
2. Start the fixture with a profiler delay, under `env -i PATH=/usr/bin:/bin CFFIXED_USER_HOME=<fresh home with .claude>`: the flags of the perf fixture (docs/SNAPSHOTS.md) plus `-snapshotPerfSteps typing -snapshotPerfAttachDelay 25`. The app prints `perf waiting 25.0 s for a profiler to attach to pid <pid>` and pauses before the step.
3. In another shell: `xcrun xctrace record --template 'Time Profiler' --instrument 'Hangs' --attach <pid> --time-limit 45s --output typing.trace --no-prompt`. The recording ends when the app exits.
4. `xcrun xctrace export --input typing.trace --xpath '/trace-toc/run[@number="1"]/data/table[@schema="time-profile"]' --output tp.xml`, then aggregate main-thread samples by frame (each row is a 1 ms sample; later rows reference the thread and frames by id).

`-snapshotPerfAttachDelay` and the `ps` lookup need the app's own pid: find it with `ps -axww -o pid,args | grep Berth`, since `pgrep -f` does not see the long command line.

## One trace, typing

A Time Profiler recording of the typing step (quiet fixture, 75 keystrokes). 1196 main-thread samples (about 1.2 s, 16 ms a keystroke, a little above the 13.4 ms of the table because sampling and the forced flush add overhead) fall in the step. By inclusive samples:

| share | what |
|---|---|
| 751 of 1196 | the harness's own forced display flush (`Snapshot.flushDisplay`), which runs the real layout and render a frame would |
| 779 | `ViewGraphRootValueUpdater.render`, the SwiftUI update pass that pass triggers |
| 681 | AttributeGraph updates (`AG::Graph::UpdateStack::update`) |
| 393 | Core Animation commit |
| 168 | NSTextView work, 103 of it text layout |
| 154 | Conversation views (`ConversationView.body` 62, `ConversationComposer.body` 23, turn rows and bottom bars the rest) |
| 90 | `ComposerTextView.keyDown`, 85 of it `insertText` |
| 45 | Observation (`Store.conversationDrafts.modify` and the registrar) |

So a keystroke re-runs the SwiftUI update for the whole Conversation (ConversationView alone evaluates 2.4 times), not only the composer. That is where the 1.5 ms target has to come from.

## Tab and segment switches, 2026-12-11

Three builds on the `quiet` fixture, `select` and `segments` steps, 5 interleaved runs each, medians: main (ca28a31c, the harness on main), the segment switch PR, and the segment switch plus selection narrowing. The machine was not quiet: other agents were building and running their own perf builds, Teams and the installed Berth were running, and the load average went from 5.9 to 4.3 during the runs.

| step | main thread ms, main / segment PR / both | wall ms | wall p95 ms | longest stall ms | hitches >12 ms per step | body evals | toolbar item set changes of 36 (24 for segments) |
|---|---|---|---|---|---|---|---|
| select tab | 70.1 / 57.2 / 38.4 | 45.3 / 21.4 | 176.9 / 109.2 | 11.4 / 6.8 | 24.0 / 11.0 | 30.7 / 16.1 | 9 / 0 |
| select session row | 63.5 / 55.2 / 35.4 | 44.6 / 23.6 | 78.9 / 36.5 | 10.8 / 6.5 | 9.0 / 1.0 | 26.1 / 11.0 | 0 / 0 |
| switch shell to Claude tab | 258.0 / 171.6 / 212.7 | 174.9 / 127.6 | 188.1 / 155.4 | 11.6 / 10.6 | 5.0 / 8.0 | 85.3 / 39.8 | 36 / 0 |
| switch sidebar segment | 202.4 / 135.0 / 219.8 | 140.7 / 95.2 | 161.3 / 159.5 | 12.2 / 7.7 | 12.0 / 1.0 | 38.9 / 19.5 | 12 / 0 |

- What moved for sure: body evaluations halve, toolbar item set changes go to 0, the longest stall and hitch counts drop on every step but the shell to Claude switch, and session rows no longer re-render on a tab switch, a session row click or a shell to Claude switch (`SessionRow` 28 evaluations to 0).
- Main thread milliseconds move with the machine's load from round to round. A rerun of the segment switch alone (segment PR against both PRs, interleaved 5 times) measured 305 and 304 ms, so the selection PR does not slow it down. An earlier round, before a display change and an earlier toolbar fix, measured the segment switch at 330 / 287 / 172 ms.
- The slide target is not met at 120 Hz. Per switch the longest stall is 8 to 13 ms. The first entry into Issues after launch stalls 17 to 22 ms (its list and the item centre mount), and later entries stall 9 to 15 ms.
- Opening a pull request list measured 12 ms on main, 18 to 21 ms on the segment PR alone and 13 to 23 ms with both, across three rounds.
- The numbers come from running the `select` and `segments` steps of `scripts/perf.sh`'s fixture directly, not from `perf.sh` itself.
- The rest is layout: `NSHostingView.layout` is 55 to 58% of busy main-thread samples on a tab switch, and the shell to Claude switch is mostly the conversation's own rebuild (`ConversationNSTextView.measuredHeight`). The 8 ms target is not met.
- `sidebarSegmentDidChange` (item list activation, linking and the count refresh, whose fetches are already detached) is about 1% of the segment switch samples, so it stays on the main thread.

## Recent conversations kept mounted, 2026-12-12

The Conversation views of the last four shown tabs stay mounted under the shown one (`Store.recentConversationModels`), hidden with opacity 0, frozen at their last size and with their timelines, live reads, focus and drop types off. Before is main (efdd0e5f) plus the `recent` step, after is this change; 5 interleaved launches each of `ONLY=quiet,working scripts/perf.sh`, medians. The machine was not quiet: load average 2.3 to 4.4, the installed Berth, Claude Code sessions and Teams (174% CPU before one launch) were running.

| scenario | step | main thread ms | wall ms | longest stall ms | body evals |
|---|---|---|---|---|---|
| quiet | select tab | 72.8 → 74.3 | 53.2 → 51.6 | 8.2 → 8.0 | 18.5 → 17.1 |
| quiet | select session row | 67.6 → 68.8 | 53.4 → 53.2 | 6.4 → 7.0 | 13.7 → 13.7 |
| quiet | switch shell to Claude tab | 180.2 → 134.8 | 162.8 → 118.8 | 9.3 → 9.6 | 42.7 → 27 |
| quiet | select recent conversation tab | 132.2 → 78.6 | 112.6 → 68.6 | 12.1 → 9.4 | 44.5 → 29.3 |
| quiet | toggle conversation | 169.5 → 192.4 | 46.6 → 39.3 | 7.2 → 6.7 | 9 → 8.6 |
| working | select tab | 81.2 → 83.6 | 28.7 → 27.6 | 11.5 → 10.0 | 47.2 → 38.7 |
| working | select session row | 73.3 → 73.7 | 25.1 → 25.9 | 7.5 → 7.7 | 38 → 37.3 |
| working | switch shell to Claude tab | 807.7 → 228.9 | 326.9 → 86.3 | 189.7 → 12.1 | 354 → 61.7 |
| working | select recent conversation tab | 585.3 → 249.3 | 196.4 → 57.7 | 92.8 → 18.8 | 229.9 → 65.4 |
| working | idle 20 s after visiting four conversation tabs | 10010 → 6699 | | | 889 → 820 |

Memory after visiting four conversation tabs, footprint / resident MB: quiet 466 / 709 → 362 / 462, working 588 / 787 → 384 / 545. Keeping four views alive costs less than rebuilding them on every switch; why the rebuilds leave more memory behind was not traced.

- The win is the switch back to a recently shown conversation: no transcript layout, so the streaming stall drops from 190 ms to 12 ms. Plain tab and session row switches do not change.
- Toggling the conversation off and on costs about 20 ms more main thread in `quiet` (wall is lower); the hidden view now stays mounted and updates once when shown.
- Hidden views must not observe `Store.liveBySession`, `backgroundTasks` or `conversationFind`: each refresh rewrites them, and a hidden reader re-evaluates its whole subtree. The view keeps the last live session it saw while shown.
- AppKit's key view loop ignores opacity, so hidden composers and hidden terminal surfaces leave it (`canBecomeKeyView`); otherwise the window's first key view lands on a hidden tab and `SelectsOnFocus` switches to it.

## Unverified or soft

- One host, one run of 3 launches per scenario. The ranges are small, but there is no run on another machine.
- The `working` typing is lower than the `quiet` typing because streaming keeps the process on performance cores (Step 0). The core split comes from Time Profiler samples, not from a run pinned to one core type.
- The TextKit 1 composer was checked in snapshots (growth line by line, scrolling at the 8-line cap, paste, slash picker placement, an image tag with text typed after it). Marked text from an input method and accepting a shell completion were not exercised (the fake completion popup opened on neither build).
- Main-thread time for toggles includes the 400 to 600 ms settle window, so it is an upper bound on the work of the transition, not a frame budget. Hitch counts per frame come from the Animation Hitches template, which is not run here.
- Document tab rows come from a separate fixture (a small repo with Review documents), not from the 1000-session fixture.
- The idle scenario's 60 s run is one per launch; streaming sessions are simulated by rewriting live status and transcript, not by real agents.
- The SwiftUI instrument gave no data, so the per-view update causes in this document come from the body counters and Time Profiler.
