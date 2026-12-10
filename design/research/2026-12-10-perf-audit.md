# Performance audit, 2026-12-10

Measured on the Debug build (Debug is several times slower than Release, so read the ratios, not the milliseconds). Fixtures are invented: 21 git repositories with local bare remotes and a stand-in `gh` (`-snapshotRepoStatus`, docs/SNAPSHOTS.md), and 1028 sessions across 30 repositories (`-snapshotBusySidebar YES -snapshotBusySessions 1000`). Each fixed row has before and after numbers. Not measured: Conversation with a heavy transcript (needs a fixture home with a `.claude` directory) and xctrace (`sample` gave the call tree instead). No main-thread hitch over 100 ms showed up in any step; the longest main-thread stall in the first 250 ms after an action was 10 ms and the longest single step cost 96 ms of main-thread CPU (select tab).

## Ranked

| # | Cost | Cause | Fix | Status |
|---|------|-------|-----|--------|
| 1 | One file event in one repo reloaded all 21 repos: 520 git launches in 5 s (116 in a second run), 4.6 s of work | `Store.refreshReview()` ran a session scan, `git worktree list` per root and a full load of every model for every watcher event, and one shared debounce task meant a second repo's event cancelled the first's | `Store.refreshReview(inRoot:)` loads only the models of the changed root, with one debounce per root (Store.swift `watchReview`) | fixed, 71 git launches |
| 2 | Opening Review on 21 repos: 952 git and 33 gh launches, 9.7 s; the same again after every relaunch | Every extra repo was loaded and looked up eagerly, then a second pass reloaded 13 of them once the pull request base arrived; a gh call per repo, serially (`ReviewView.prepare`, now `Store.prepareReviewRepositories`) | Persisted summaries and lookups (`RepoStatusCache`); only expanded or never seen repos load; pull request lookups batched; the PR base is known before the first load | fixed: cold 952 git, 4 gh, 5.7 s; relaunch 57 git, 1 gh, 0.3 s |
| 3 | `git fetch` of the base on every load, 21 per open or refresh, 16 in a 5 s edit burst | `FetchThrottle` interval was 15 s (ReviewGit.swift) | 300 s, reset by the Refresh button | fixed |
| 4 | gh per tick: one process per repository, every branch of every session refetched every 5 minutes, merged pull requests included | `PullRequestStatus.fetch` and `Store.refreshPullRequests` with an in-memory one minute throttle | One query per batch of 8 repositories of an owner, a lifetime per state (4 minutes open, 6 hours merged or closed) persisted, only stale entries fetched: 21 gh per tick before, 3 after the lifetime, 0 inside it | fixed |
| 5 | `Store.refresh`: 52 ms median main-thread CPU per transcript change at 1028 sessions; 70 percent of it in `formTasks` | `taskSession` recomputed `relatedPullRequests`, `namedIssues` and `ownPullRequests` for every session on every refresh (Store.swift formTasks, StoreIssuePullRequests.swift) | Memoised per session until the session or the repository, pull request or issue link inputs change (StoreTaskSession.swift): 42 ms | fixed, partly |
| 6 | The remaining 42 ms of `Store.refresh` | `applyGroups` runs about 15 whole-array `!=` comparisons of `[SessionSummary]` and rebuilds dictionaries per call (Store.swift applyGroups), and `formTasks` calls it again after `scan` | `formTasks` already calls `applyGroups` once per refresh (about 10 ms of the 42, spread over 11 steps of 0.3 to 2.5 ms, no single hotspot). Dropped the dictionaries it rebuilt without need (`sessionsByID`, the live rank, the previous groups, the per-agent id sets, the per-tab cwd lookup): 45.0 to 41.6 ms median over 1028 sessions | fixed, partly |
| 7 | 51 ms median, 96 ms max main-thread CPU per tab switch at 1028 sessions; 5 hidden surface frame changes over 36 switches (the doc's own target is 0) | Sampled: 75 percent of the cost is independent of the session count (39 ms with 28 sessions, 51 ms with 1028) and sits in SwiftUI and AppKit layout (`NSHostingView.layout`, `ViewGraph.updateOutputs`); Berth frames are under 1 percent. The hidden frame changes come from the terminal area measuring 708 pt tall for one layout pass of some switches and 688 pt after, so `FrozenWhenHidden` freezes the transient size. Freezing only the size seen while shown made it worse (hidden changes 2 to 16 over 12 steps), so it stays as it was | open, traced |
| 8 | 28 git launches to load one repo (3 config, 7 rev-parse, 3 rev-list, 2 merge-base, 4 ls-files...) | `ReviewGit.changes` plus `branchStatus` read one fact per process | One `for-each-ref` (current branch, its upstream and merge ref, `origin/HEAD`, the default branch names) replaces the symbolic-ref, upstream rev-parse, merge config and ref verification launches; the untracked list and the default branch merge-base are shared by every step of one load (ReviewRefSnapshot.swift, ReviewGit.swift): 27 to 15 git launches per repository, 21 repositories 567 to 315 launches, 3.5 s to 2.1 s | fixed |
| 9 | Every `pullRequests`, `linkedPullRequests` or `repositories` change calls `prepareReviewModel()`, and `formTasks` calls it again | Store.swift didSet blocks | `Store.requestReviewModelPreparation()` coalesces the didSet and `formTasks` calls into one pass on the next main actor turn. In the 1028 session probe with the panel open only `formTasks` calls it (1.2 per refresh, 14 us each), so the saving shows on refreshes that change pull requests and repositories together, not in the median | fixed |
| 10 | 21 `git worktree list` launches per session open and per Refresh | `loadReviewWorktrees`, `reloadReviewWorktrees` (StoreReviewFolders.swift) | `WorktreeListCache`: the list is kept per root until the modification times of `.git/HEAD`, `.git/worktrees` and each linked worktree HEAD and gitdir change (stat calls instead of FSEvents, so no watcher to start); Refresh button 21 to 0 `git worktree` launches, 6.0 s to 3.4 s together with row 8 | fixed |
| 11 | 2 `git config` launches per repository per launch, duplicated while the first lookup was running | `RepositoryRoot.gitHubRepositories`; `resolvePullRequests` raced itself | Duplicate lookups removed (40 to 20 launches); parse `.git/config` instead of launching | partly fixed |
| 12 | Idle: 1028 sessions use 168 MB resident and about 1.5 percent of a core | Not traced | None needed now | note |

## Review repo list, before and after

Fixture: 21 repositories, branch with an unpushed commit, 0 to 3 uncommitted files, a pull request on 13 of them. Counts are `ProcessLaunches`, cross-checked against the stub's own log (33 gh before, 6 after for the whole run).

| Phase | Before | After |
|-------|--------|-------|
| Setup (resolve repositories, list worktrees) | 61 git | 41 git |
| Open Review, no cache | 588 git, 20 gh, 6.2 s; second pass 364 git, 13 gh, 3.5 s | 952 git in one pass, 4 gh, 5.7 s |
| Open Review after relaunch | same as above, nothing persisted | 57 git, 1 gh, 0.3 s (own repo and one expanded extra load, 19 rows from the cache) |
| Switch away and back | 0 git, 13 gh | 0 git, 1 gh (the stand-in returns no pull request detail, so the expanded repo retries it) |
| Refresh button | 601 git, 4.6 s | 622 git cold (every repo is loaded), 78 git after relaunch (collapsed repos stay cached), 1.4 s |
| One file edited in one repo, 5 s | 520 git (116 in another run) | 71 git |
| Idle 330 s (covers the 300 s poll) | 145 git (follow-on file events), 0 gh | 0 git, 0 gh |
| Poll tick, 20 branches | one gh per repository (21) | 0 inside the lifetime, 3 after it |

The probe has no sessions, so the idle phase cannot show the sidebar's gh poll; the poll tick rows call the same lookup path directly.

## Sidebar at 1028 sessions (Debug)

| Step | Median |
|------|--------|
| `Store.refresh` tick, before | 52.1 ms |
| `Store.refresh` tick, after | 41.9 ms |
| `refreshLive` tick | 1.6 to 1.9 ms |
| `sidebarLayout` plus `sidebarOrderedTabs` | 5.7 ms |
| Row pass over all sessions | 13 ms |
| Idle step | 0.1 ms |
| Select tab | 51 ms, max 96 ms |

## Polling paths found

- `Store.start`: a 300 s loop for pull requests, inboxes, projects, clones, idle tabs and usage (now cheap because lookups carry a lifetime), a 2 s loop for tab signals (only with tab-signal tabs) and a 2 s loop for hosted shell directories (returns at once without hosted tabs).
- `StoreBackgroundTasks`: a 1 s loop only while a session has background tasks.
- No timer reads git status. Review's only periodic work was the watcher callback above.

## Round 2 numbers (Debug, same fixtures)

| Phase | Before | After |
|-------|--------|-------|
| Open Review, 21 repositories, no cache | 567 git, 3.5 s | 315 git, 2.1 s |
| Refresh button, 21 repositories | 588 git (21 worktree), 6.0 s | 315 git (0 worktree), 3.4 s |
| One file edited in one repository, 5 s | 69 git | 57 git (42 of them are the watcher setting up) |
| `Store.refresh` tick, 1028 sessions | 45.0 ms | 41.6 ms |
| Select tab, 1028 sessions | 53.4 ms median, 92.4 max | 52.2 ms median, 84.1 max (noise) |

## Conversation with a heavy transcript

Fixture: `-snapshotConversationHeavy 440`, 440 turns and 6.3 MB on disk (about 5,000 entries at 5 to 15 tool calls per turn, long replies and code blocks, three prompt images). `TranscriptTail` loads a byte window, so the model holds 17 turns and 391 entries however long the file is. `-snapshotPerfSteps typing` is new: it types 75 characters into the composer and times each insert plus a display flush.

| Step | 3 turns, 36 KB | 440 turns, 6.3 MB |
|------|----------------|-------------------|
| Cold open, main thread CPU | 174 ms | 181 ms |
| Cold open, wall | 184 ms | 279 ms |
| Reopen from the terminal, main thread CPU | 58 ms | 58 to 63 ms |
| Typing, median per character (max) | 10.5 ms (17.8) | 12.2 ms (23.1) |
| Live append: prompt, reply, tool call | not run | 27, 26 to 44, 95 ms wall |
| Scroll sweep, median step | not run | 15 ms, one 40 to 170 ms step on the return to the bottom |

Nothing scales with the file. The 105 ms of extra cold wall time is `TranscriptTail.read` (113 ms off the main thread, of which the 90 prompt thumbnails take 27 ms). Open, reopen and typing cost the same with 3 turns as with 440, so they are SwiftUI and AppKit mounting (Berth frames are text measuring and markdown re-rendering, about 2 ms of a reopen). No change was made here: there is no transcript-driven cause to fix, and the fixed costs need a Release trace to be told apart from Debug overhead.
