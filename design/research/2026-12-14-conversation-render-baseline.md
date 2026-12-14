# Conversation render and hot path baseline, 2026-12-14

Where Berth stands against a 120 Hz budget (8.33 ms per frame, 0 Hz idle wakeups) on a 200-turn stress transcript and on the actions people repeat all day, what the time goes to, and the order of structural changes that close the gap. A full custom Metal renderer is not a goal: the plan keeps AppKit and SwiftUI and uses CoreText, layers and virtualization where they pay.

## Method

- Build: my own `PERF=1 ./build.sh` Release build (DEBUG hooks compiled in), launched by absolute path under `env -i PATH=/usr/bin:/bin` with a temp `CFFIXED_USER_HOME`. Offscreen snapshot window, nothing driven by hand.
- Runs: `scripts/perf.sh` with 5 runs per scenario; every number is the median of 5 with the range of the 5 in brackets. Each launch waits until the 1-minute load average is under 16 (`MAX_LOAD`) and logs `uptime` and the top processes next to its rows.
- Fixture: `-snapshotConversationStress` writes 200 invented turns (3.8 MB): prose with bold, links and inline code, a 50-line highlighted code block per turn (Swift, Python, TypeScript, Rust, Go, JSON) plus a 20-line block every third turn, a 5-row table, emoji and CJK paragraphs, 4 to 9 tool calls (Read, Edit with a diff, Bash, Grep, Glob), an agent card every 7th turn, a `delegate_task` card every 9th and an answered question every 10th. `render` keeps folds collapsed (the product default); `render-expanded` adds `-snapshotConversationExpanded YES`.
- Scroll: a main run-loop timer at 1/120 s moves the clip view along a momentum curve (16,000 pt/s fling, 0.998 decay per ms, a fresh fling at a quarter speed), top to bottom and back, after Show Earlier has loaded every turn. Each tick forces layout, display and a `CATransaction` flush, so one tick is one frame of main-thread work. A `CADisplayLink` counts display frames that arrived late.
- Wakeups: a run-loop observer counts main-thread wakeups; `TASK_POWER_INFO` gives process wakeups and CPU. Memory is `phys_footprint`.
- Attribution: the in-process main-thread sampler (1 ms, `-snapshotPerfSample`) over the 400 slowest frames of a pass, or over a whole step; symbols through `atos`; each sample is filed under the innermost frame that matches a category.
- Host: M3 Pro, 12 cores, 36 GB, macOS 27.2.1, Xcode 27.2, one external 60 Hz 5K display with the lid closed. Load average 2.3 to 16.2 during the 5-run campaign (median about 3.5). Also running: the installed Berth (115 to 134% CPU), VS Code, Chrome, WindowServer and other agents' builds.

Caveats: the numbers are main-thread commit time in an offscreen window; render server and GPU time are not in them, and the display is 60 Hz, so `displayFramesMissed` is the only number that a real panel would show directly. The 120 Hz pacing still says whether the main thread could keep up.

## Conversation view

| step | collapsed | expanded |
|---|---|---|
| open, first layout at the bottom (wall) | 325 ms (309 to 389) | 427 ms (416 to 490) |
| load every earlier turn (wall / main) | 1,241 / 165 ms | 1,401 / 703 ms |
| scroll, main per frame median | 6.2 ms (5.3 to 7.7) | 6.2 ms (5.6 to 6.6) |
| scroll, main per frame p95 | 23.1 ms (20.8 to 29.2) | 64.0 ms (44.7 to 75.4) |
| scroll, worst frame | 51.7 ms (40.2 to 64.3) | 179 ms (172 to 846) |
| frames over 8.33 ms | 1,023 of 3,389 (30%) | 2,395 of 7,432 (32%) |
| frames over 16.7 ms | 386 (11%) | 858 (12%) |
| frames delivered per second at 120 Hz pacing | 72 | 50 |
| 60 Hz display frames late | 566 of 2,068 (27%) | 1,032 of 4,865 (21%) |
| second pass p95 / worst | 23.3 / 42 ms | 108.6 / 236 ms |
| jump to the end (⌘↓), one frame | 96 ms (73 to 116) | 181 ms (150 to 186) |
| idle 20 s after scrolling, main wakeups/s | 3.5 | 3.1 |
| same, process wakeups/s and CPU | 14.1/s, 38 ms | 14.0/s, 26 ms |
| idle 20 s with the session streaming, main wakeups/s | 3.7 | 3.6 |
| footprint after scrolling | 575 MB | 995 MB |
| resize to 1000 / 850 / 1800 pt, first frame | 112 / 127 / 101 ms | 247 / 267 / 143 ms |
| resize, settled | 91 / 139 / 103 ms | 716 / 931 / 756 ms |

The median frame fits the budget; the tail is the problem. A third of frames miss 8.33 ms, and those are the frames where a row comes into view for the first time. The second expanded pass is worse than the first, not better: rows that LazyVStack dropped are built and measured again. Memory grows with what has been scrolled (575 MB and 995 MB against 265 MB at open) and stays there.

### Where the slow frames go

Expanded, first pass, 400 slowest frames (mean 118 ms), 30,988 samples:

| category | share | what it is |
|---|---|---|
| SwiftUI update and layout | 45% | `LazySubviewPlacements.placeSubviews` and `LazyHVStack.lengthAndSpacing` sizing every newly placed row (27% of samples); `ResolvedStyledText.TextLayoutManager.layout`, SwiftUI's own `Text` layout in tool rows, tables and labels (22%) |
| text layout (TextKit 2, CoreText) | 33% | `ConversationTextView.sizeThatFits` calling `measuredHeight`, which runs `ensureLayout` over the whole item (1,399 samples), `blocks()` (693), viewport layout |
| drawing and commit | 8% | `ConversationNSTextView.draw` (528), layer display |
| AppKit layout | 7% | `FrozenLayout.sizeThatFits` (357), hosting view layout |
| markdown and highlighting | 5% | `ConversationMarkdownCache.run` and `MarkdownAttributedString.render` (471) and synchronous `ConversationHighlighting.spans` (346) on rows built during the frame |

Collapsed, 400 slowest frames, 10,974 samples: SwiftUI 51%, text layout 28%, drawing 13%, markdown 5%, AppKit 3%. Same shape, smaller rows.

Top 5 costs, ranked by share of worst-frame time (expanded, so about 118 ms per worst frame):

1. LazyVStack placement and sizing of newly visible rows: about 32 ms per worst frame (27%).
2. SwiftUI `Text` layout inside rows: about 26 ms (22%).
3. Whole-item TextKit layout for height (`measuredHeight` plus `blocks()` plus viewport layout): about 39 ms (33%, of which the measured `measuredHeight` and `blocks()` alone are 7%).
4. Drawing and commit: about 9 ms (8%).
5. Markdown and highlighting on the main thread: about 6 ms (5%).

Highlighting is cached after the first visit; the remaining cost is building and measuring rows on demand, every time LazyVStack builds them.

## Other hot paths

Busy fixture (970 sessions, 20 repos, 10 opened conversation tabs, 13 tabs in all), 5 runs each.

| action | wall | main thread | body evals | what dominates (sampled) |
|---|---|---|---|---|
| select tab | 62 ms (28 to 66) | 89 ms | 18 | SwiftUI graph update 70%; `Store.activate` reruns `Store.sidebarLayout` and `SessionLists.body` |
| select session row | 59 ms (41 to 66) | 80 ms | 15 | same as select tab |
| switch shell to Claude tab | 141 ms (126 to 148) | 159 ms | 28 | SwiftUI 74%, conversation mount |
| select recent conversation tab | 78 ms | 92 ms | 30 | |
| switch sidebar segment | 113 ms (85 to 133) | 128 ms | 10 | SwiftUI 69%; `sidebarSegmentDidChange` recomputes `itemSessionIDs` and `itemKeys` (6%) |
| open pull request list | 36 ms | 42 ms | 4 | |
| launcher open, ⌘N, to focused field | 77 ms (41 to 79) | 81 ms | 4 | SwiftUI 78%; `launcherMode` on `Store` invalidates `WindowLayout` |
| command palette open, ⌘K | 93 ms (49 to 94) | 94 ms | 1 | SwiftUI 82%; `AppAction.isAvailable` for every action in the body (10%) |
| open Review diff (3,000-line file) | 980 ms (963 to 1,024) | 2,008 ms | 10 | `ReviewTextView.refresh` lays out every fragment (79%), `colorSyntax` over the whole file (24%) |
| Review diff scroll, main per frame | median 19.3 ms, p95 25.7, worst 54 | | 0 | every frame over 8.33 ms, 93% over 16.7; 37 frames delivered per second |
| toggle Review panel | 159 ms | 300 ms | 63 | |
| resize window to 1000 / 850 / 1800 pt | 79 / 204 / 56 ms | | 896 / 30 / 29 | 1000 pt rebuilds 261 `SessionItem` and 179 `SessionRow` bodies |
| idle 20 s, 13 tabs, sessions idle | | 63 ms | 14 | 4.2 main wakeups/s, 161 process wakeups/s, 143 ms process CPU, 211 MB |
| idle 20 s, 13 tabs, 8 sessions working | | 3,118 ms (2,779 to 3,837) | 895 | 185 main wakeups/s, 245 process wakeups/s, 15.2 s process CPU, 331 MB |

Review diff scroll, 5,261 samples in slow frames: `NSTextCheckingController considerTextCheckingForRange` 35% (it runs after every viewport layout although spell checking and replacement are off), TextKit line drawing 20%, custom drawing in `ReviewGutter`, `ReviewTextView.drawBackground`, the minimap, the overview ruler and indent guides 12%.

Idle with working sessions, sampled: 77% of busy main samples are display-cycle flushes (`ViewGraphRootValueUpdater.render` under `NSDisplayCycleFlush`) driven by `TimelineView(.animation)` working indicators (`ConversationWorking.swift`, `ConversationRows.swift` in BerthUI) that rerender the SwiftUI root at display rate; `Store.scan`, `applyGroups`, `refreshLive` and `formTasks` are 4 to 2% each. The 15.2 s of process CPU is mostly off the main thread and not attributed here (the sampler is main-thread only).

## Options for the transcript

**(a) Targeted fixes in today's architecture.** Cache item heights per width bucket so `sizeThatFits` never runs `ensureLayout`; prepare markdown, highlighting and layout off the main thread for rows a screen ahead; move `Text`-heavy rows (tables, tool rows) onto the text view. Estimate: collapsed p95 from 23 ms to about 13 ms, expanded p95 from 64 ms to about 30 ms, resize settled from 716 to 931 ms to under 150 ms. It does not reach 8.33 ms at p95, because LazyVStack still builds, sizes and drops SwiftUI rows on the scroll path (27% of worst-frame time) and its height estimates still move the content.

**(b) A virtualized CoreText transcript view.** One AppKit document view for the transcript. The model is a flat list of blocks (prose run, code block, table, tool row, card) with heights cached per width bucket and computed off the main thread with CoreText; only blocks in or near the viewport get a layer, recycled from a pool, and drawn once into its layer. Scrolling moves layers and adds the few that come into view. Selection keeps the `ConversationSelection` coordinator (docs/adr/0009) over block ranges; find, links and accessibility come from the block model. The rare interactive cards (delegate, question, agent) stay SwiftUI views hosted in their block. Estimate: 1 to 2 ms main per steady frame, under 4 ms p95 with layout prepared ahead, about 6 ms worst when a block arrives unprepared; open under 100 ms because only the visible blocks are laid out; resize settled under 50 ms visible, the rest off the main thread; memory bounded by the layer pool instead of growing with scroll distance.

(c) Metal with a glyph atlas is not a goal. The estimate for (b) already fits 8.33 ms with headroom, and (c) would mean rebuilding text selection, input methods, accessibility and system text rendering.

Recommendation: ship the cheap structural fixes from (a) across the app first, because most are one-file PRs, then build (b) behind a flag in layers and switch the default when it matches today's features.

## Ranked plan

Ranked by gain per PR; each line is one small PR, shipped in this order. The gains are estimates from the attribution above, and each PR proves its own with the matching `perf.sh` scenario.

1. **Working indicators on Core Animation.** Replace the `TimelineView(.animation)` indicators with a `CABasicAnimation` on a layer, which runs in the render server. Gain: about 2.2 s of main thread per 20 s idle with 8 working sessions (11% of a core), main wakeups from 185/s to about 10/s.
2. **Sample every thread when idle with working sessions.** Measurement only: extend the sampler to all threads for the `working-wakeups` scenario, to attribute the 15.2 s of process CPU per 20 s that is off the main thread.
3. **Review diff without text checking.** Stop `NSTextCheckingController` on the read-only diff views (to verify: `enabledTextCheckingTypes = 0` with data and link detection off). Gain: about 7 ms per scroll frame (35% of 19 ms).
4. **Review open lays out the viewport only.** `refresh` stops enumerating every layout fragment and `colorSyntax` colours visible fragments only (it already runs as a rendering-attributes validator). Gain: about 750 ms of the 980 ms open on a 3,000-line file.
5. **Conversation heights cached per width bucket.** `ConversationTextView.sizeThatFits` answers from a cache keyed by item, content version and width bucket. Gain: about 8 ms on worst expanded frames, resize settled from 716 to 931 ms to about 150 ms.
6. **Selection does not invalidate the sidebar.** Split the selected tab out of what `Store.sidebarLayout` and `SessionLists` read, and memoize `itemKeys` and `itemSessionIDs` per segment. Gain: 30 to 50 ms on select tab (89 ms), select row (80 ms) and segment switch (128 ms).
7. **Launcher and palette outside `WindowLayout`.** Keep `launcherMode` out of state that `WindowLayout` reads, and compute `AppAction` availability once per open. Gain: about 40 ms on ⌘N (81 ms) and ⌘K (94 ms).
8. **Review gutter and overlays in cached layers.** Draw the gutter, background bands, minimap, ruler and indent guides once per content change, not per scroll frame. Gain: about 2 ms per diff scroll frame (12%).
9. **Sidebar rows stable across widths.** Stop the 1000 pt breakpoint from rebuilding 261 `SessionItem` bodies. Gain: about 50 ms of the 79 ms at that width and part of the 204 ms at 850 pt.
10. **Prepare rows ahead off the main thread.** Markdown, highlighting and attributed strings for the next screen of turns on a background task. Gain: about 6 ms on worst frames (5%).
11. **Transcript block model (b, part 1).** Pure BerthCore: blocks, CoreText heights per width bucket, tests on invented fixtures. No UI change.
12. **Virtualized transcript view behind a flag (b, part 2).** Layer pool, scroll, drawing, with the same `render` and `render-expanded` scenarios. Gain: scroll p95 from 23 and 64 ms to under 4 ms, open from 325 and 427 ms to under 100 ms, jump to the end from 96 and 181 ms to under 10 ms, footprint after scrolling from 575 and 995 MB to near the open footprint.
13. **Selection, find and links on the block view (b, part 3).** `ConversationSelection` over block ranges, proved with `-snapshotConversationSelect`.
14. **Accessibility and hosted cards (b, part 4).** Rotor, VoiceOver text, delegate, question and agent cards in their blocks.
15. **Switch the default (b, part 5)** once 12 to 14 match today's features, and delete the LazyVStack transcript.

After step 10 the Conversation view lands near the (a) estimate; after step 15 every measured hot path except tab and segment switches is under one 120 Hz frame per scroll tick, and those are under 50 ms.

## Reproduce

```
PERF=1 ./build.sh
RUNS=5 MAX_LOAD=16 OUT=/abs/out ONLY=render,render-expanded,review-diff,quiet,segments,quiet-resize,quiet-wakeups,working-wakeups scripts/perf.sh
```

`-snapshotPerfSample /abs/dir/s` writes the sampler dumps; docs/SNAPSHOTS.md lists the flags.
