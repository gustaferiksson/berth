# Berth re-render audit (origin/main a8539650, read-only)

Static reading of origin/main at a8539650 (Show Review's document tabs in AppKit's native tab bar, #874). Nothing was built or run. Every count or millisecond below is static inference unless it is quoted from design/research/2026-12-10-perf-audit.md (the prior Debug audit, cited as "prior audit").

## Verdict

The hypothesis holds, with one qualification. Most of the lag comes from three mechanisms. Their order differs per symptom:

1. **Observation fan-out (the main cause).** The busiest data lives in a few whole-collection properties on Store: conversationDrafts, liveBySession, sessionsByID, activeSessions, tabs, seenAt, selectedTabID. Big views read those collections whole in their body: ContentView, ConversationView, every sidebar row, the main menu. So one keystroke, one status flip in any session or one scan tick re-evaluates views that have nothing to do with the change.
2. **Synchronous main-thread work in setters and actions.** Examples: selectedTabID didSet, activate() calling refreshLive(), UserDefaults and JSON writes in didSet, FileManager calls in the Launcher.
3. **Layout during animated width changes.** This affects the sidebar toggles. Text measurement is cached per exact width, so each animation frame re-measures every visible reply.

Session switching is 1 plus 2. The sidebar toggles are probably mostly 3; the per-frame claims behind that (#8, #12) are unverified.

**Typing, reconciled with the prior audit.** The prior audit measured 10.5 ms per character with 3 turns and 12.2 ms with 440 turns (Debug, insert plus a display flush), and concluded there was no transcript-driven cause. That fits this audit: #1 is not transcript-driven. Every keystroke writes Store state that the whole ConversationView, its bottom bar, the composer and the status bar read, whatever the transcript size. The flat result says nothing about per-turn row cost, because the heavy fixture realizes about as many rows as the small one (17 loaded turns, lazy stack). So #2 is mainly a scroll and stream cost, and its share of typing is unverified. Unverified as well: how the roughly 10 ms splits between this Store-driven SwiftUI pass and the AppKit insert plus flush, which stays after any fix. The 10x target depends on that split. Measurement step 0 below separates the two with a control that already exists.

### What Observation actually does here (verified)

I verified this by expanding the macro with the installed toolchain (Apple Swift 6.4.2; xcrun swiftc -dump-macro-expansions on a scratch file).

- A plain `set` skips notification when the old and new values are equal, but only for Equatable types (the generated `shouldNotifyObservers` overloads). Non-Equatable types always notify. Classes are compared by identity.
- `_modify` always notifies, with no equality check. That covers subscript writes, `+=`, `insert`, `append` and `x[i].field = ...`.
- So the many `if x != y { x = y }` guards in Store are redundant for notification on Equatable properties. Keep them: they still skip the didSet side effects (UserDefaults writes, syncConversations, saveOpenTabs), because the macro's equal-value path still assigns the stored value. The paths that really leak are subscript and in-place writes, plus these non-Equatable stored types:
  - `tabs`: `UniqueList<Tab>`, and `Tab` is not Equatable (Store.swift:13).
  - `conversationDrafts`: values are `ConversationDraft`, not Equatable (ConversationModel.swift:7). It is written through a subscript anyway.
  - `terminalSearch: TerminalSearch?` (TerminalFindBar.swift:4).
  - `conversationFind: ConversationFind?` (ConversationSelection.swift:275).
  - `conversationModels`, `sideConversationModels`, `reviewModels`: dictionaries of classes, so not Equatable.
  - `searchIndexing`: a tuple.
  - `AppUpdater.pendingRestart` and `staged`: tuples.
  - `ConversationModel.turns: [Turn]`: Turn is not Equatable (BerthCore Conversation.swift:298).

## Top 15 causes, ranked by likely impact

The symptom key is T (typing in the composer), S (switching sessions), L (scrolling a live conversation), N (Cmd-N launcher), R (right sidebar open/switch) and B (left sidebar open/close).

| # | Cause | Evidence | Symptoms | Fix |
|---|---|---|---|---|
| 1 | Every keystroke writes Store.conversationDrafts through a subscript, which always notifies. The draft is read in ConversationView.body, so the whole transcript view re-evaluates per character. | ConversationModel.swift:193-196 (draft get/set), :224-229 (setText). Read during body at ConversationView.swift:297 (`keyboard()` is called from body at :64), :1025 (ConversationBottomBar.bar), ConversationComposer.swift:32. Store.swift:160. | T (primary), L | Take the per-keystroke text out of observed Store state. Keep it in the text view or an `@ObservationIgnored` field on a per-tab `ComposerState`, and publish only derived, equality-guarded values (`isEmpty`, `isShellPrefix`, `lineCount` or `isExpanded`). Write it back to the Store dictionary on send, blur, tab switch or a 500 ms debounce. ConversationView must not read draft text at all. |
| 2 | Each ConversationView body pass rebuilds every realized turn row. Rows get a new closure (`reviewChanges`), a non-Equatable `Turn` and the whole `details` dictionary. The body also creates fresh closure-carrying environment values, which invalidate every reader in the subtree. | ConversationView.swift:168-237 (transcript: PendingPrompts.placingShells, Turn.liveScript, ForEach over all turns), :186-197 (ConversationTurnView args incl. closure :195), :154, :160, :163-164 (new OpenAgentConversation, ConversationToolOutput, OpenURLAction, PromptImageLoader per pass). Readers: ConversationContent.swift:650 (toolOutput), :1069 (promptImageLoader), ConversationSubagentAction.swift:25 (openAgentConversation), ConversationTextView.swift:16 (openURL). Each realized reply re-hashes its full text in ConversationMarkdownCache.Key (ConversationContent.swift:532-556). ConversationTextView.updateNSView calls selection.register for every text view on every pass (ConversationTextView.swift:25-36, ConversationSelection.swift:88-94). `.onChange(of: model.turns.map(\.id))` maps every turn id per pass (ConversationView.swift:383). | L (T unverified) | Make turn rows Equatable leaves: pass a stable `TurnModel` (see #10) or an Equatable `TurnRowInput` and apply `.equatable()`. Hoist the closures to stored `let`s created once per model, for example `ConversationModel.toolOutputAction`, and do the same for `Store.linkOpeningAction` (Store.swift:1568-1573 builds a new OpenURLAction on every read). |
| 3 | Sidebar rows read whole Store dictionaries. Any status flip, scan tick, session switch or app focus change re-evaluates every realized row. | SessionItem.body, Sidebar.swift:779-810: sessionsByID, tab(forSession:) (tabsBySessionID, observed), liveBySession, isLockedElsewhere (orphaned/hostedSessionIDs, Store.swift:1285), taskSuggestions, pullRequests(of:), task(containing:), controlledTabs, isUnread (seenAt, isAppActive, tabs, selectedTabID, liveBySession; Store.swift:2255-2260), flaggedIDs, singleSessionTasksBySessionID, handoffLinks, lockedSessionID, parentLinks :828, sessionTasksByID :836. SessionRow :67 (rowState reads backgroundWaits, StoreBackgroundWait.swift:13-15). RowChrome :1117-1121 (multiSelection, sidebarCursor, tabs, selectedTabID). TaskRow, SidebarRows.swift:231-234. Prior audit: 13 ms for a row pass over 1028 sessions. | S, L (1 Hz while agents stream), app focus | Give each row its own `@Observable SessionRowModel`, kept in a dictionary by id and owned by a SidebarModel. Recompute it in applyGroups and refreshLive with per-field equality-guarded writes, so a status flip touches one row. Derive selection per row (`isSelected`) instead of reading tabs and selectedTabID in every row. |
| 4 | About a 1 Hz Store-wide cascade while any agent streams. The projects FSEvents watcher (1 s latency) runs scan, then formTasks, applyGroups, refreshLive and more. SessionSummary.lastActivity and context change with every transcript record, so activeSessions, sessionsByID, groups and sessionTasks are reassigned every tick. | Store.swift:600-607 (watcher), :1028-1102 (scan then main-thread apply: summaries, tabs[i].cwd :1090, formTasks :1095, refreshLive :1096, refreshPullRequestWatches, resolvePullRequests, refreshLocalClones, refreshEditedRepositories), :666-735 (applyGroups), :737-750 (formTasks). Prior audit: Store.refresh about 42 ms main-thread CPU per transcript change at 1028 sessions (Debug). | L, T jitter, S | Apply summaries incrementally. Diff by id and update only changed entries of a stable `sessionsByID` (per-key writes, or per-session observable objects), and keep stored arrays only for ordering. Move `lastActivity` and `context` (fast-changing) out of the structs that order the sidebar. |
| 5 | Tab and session switch do synchronous work and wide writes in selectedTabID.didSet and activate(). | Store.swift:118-131 (didSet: seenAt[old] = .now (modify, invalidates every row, and seenAt.didSet writes the whole dict to UserDefaults :352-354), endTerminalSearch (terminalSearch = nil; TerminalSearch is not Equatable, so it always notifies; :1956-1959), refreshEditedRepositories, browser.extensions, saveOpenTabs (JSON-encodes all tabs into UserDefaults, :2358-2363), prepareReviewModel, syncConversations (conversationModels writes, :1412-1431)). activate(), :1235-1283: refreshLive() on main for every session click :1253 (reads every live file, ProcessAncestry.facts per pid :1154), focusSelected leads to conversationFocusRequests += 1 (modify; read in ConversationView body via onChange(of:) at ConversationView.swift:330). Prior audit: select tab 51 ms median, 96 ms max; 75 percent in NSHostingView.layout and ViewGraph.updateOutputs. | S | Guard the writes: `if terminalSearch != nil`, and only mark seen when the value really moves. Debounce persistence: saveOpenTabs and seenAt to UserDefaults at most once per 2 s, off the didSet path. Drop refreshLive() from activate, or read just the clicked session's file. Make per-row selection derived (#3), so a switch invalidates two rows instead of all. |
| 6 | The main menu (Commands) reads hot state, so the menu bar tree is rebuilt on tab switches, tabs mutations, launcherMode, pane switches and review changes. | BerthApp.swift:50-155: shownPane, isAvailable(in:) for about 30 actions (AppAction.swift:454-535 reads sessionTab, tabs, selectedTabID, focusedTerminal, launcherMode, reviewModel, reviewModels, activeReviewRoots, browser.shownTab, simulator), title(in:) (AppAction.swift:695-707), ChangesMenuItem (BerthApp.swift:182-200). Cost per rebuild unverified. | S, N, R | Drive Commands from `@FocusedValue` (SwiftUI's idiom) or one Equatable `MenuState` the Store recomputes once per change, so the Commands builder reads a single equality-guarded property. |
| 7 | Release only: a 0.5 Hz invalidation of the whole ContentView, forever. The AppUpdater idle timer sets `pendingRestart = nil` every 2 s. The property is a tuple optional (not Equatable), so the setter always notifies, and ContentView reads it in body. Debug snapshot runs never see this. | AppUpdater.swift:62-64 (2 s timer), :185-188 (`self.pendingRestart = nil`), :33 (tuple type), :45-51 (isSelfUpdatable is false in DEBUG). Read at ContentView.swift:78 and :90. | Background jank in every symptom (Release) | One line: `if pendingRestart != nil { pendingRestart = nil }`, or make it an Equatable struct. Same for `staged`. |
| 8 | ContentView, the root, reads many unrelated properties in one body, including a per-frame @State write while the inspector animates. | ContentView.swift:36-46 (tabs, selectedTabID, backgroundTaskSource (computed, StoreBackgroundTasks.swift:57-68), theme, sessionReviewModels, primaryReviewModel, selectedSessionID, inbox), :71, :84-90, :106-113 (sessionTitle(of:) reads activeSessions and handoffLinks, Store.swift:1204-1208, so every scan tick re-runs ContentView), :131-141 toolbar (SessionToolbar.swift:16-21 reads sessionsByID), :170-186 launcher overlay, :188 new OpenURLAction, :260-289 alerts. measuredSessionPanel writes `paneSidebarWidth` through DispatchQueue.main.async on each 1 pt width change (:312-314), so ContentView likely re-runs once per 1 pt step while the right panel animates (unverified: whether the inspector reports intermediate widths during its animation; check with the `panel` step and the render counter). | R, B, S, N, L | Split ContentView into leaf views, each reading its own slice: WindowTitle (per-tab title from a tab model), ToolbarHost, AlertsHost, LauncherOverlay, Banners. Feed the mode gap with a rounded width set once at animation end, or keep it local to the toolbar item. |
| 9 | Live status fan-out. Any change in any session's status file replaces the whole liveBySession dictionary, and also triggers applyGroups and a transcript re-read of the shown conversation. | Store.swift:1128-1179 (refreshLive; :1141-1147 replaces the dict, refreshConversations :1145, applyGroups :1146). Triggers: sessions watcher (1 s, :600-605), a 2 s tab-signal poll whenever a Codex or agy tab exists (:631-637), activate :1253, close (+2 s, :2311-2316), unloadIdleTabs, decline loop calling refreshLive every 100 ms up to 50 times (ConversationModel.swift:393-396). Readers in body: ConversationView.swift:47, SessionStatusBar.swift:18, ConversationModel.blocksSending (ConversationModel.swift:183-189, read by the composer at ConversationComposer.swift:47), SessionItem, TaskRow, Harbor, sidebarLayout. | L, T, S | Per-session `@Observable LiveEntry` objects in a stable dictionary, mutated in place only for the sessions whose JSON changed. Views read `store.live(for: id)` and so depend on one session. |
| 10 | Streaming propagation. Each transcript chunk reassigns `turns` whole (always notifies) and `lastChange = .now`. A second main-actor pass then writes tasks, scripts and context. The Store's own watcher triggers model.refresh() again. | ConversationModel.swift:729-766 (two main-actor phases: apply(chunk) :733, then :751-763), :789-825 (`turns = earlierTurns + tailTurns` :816, :868; `lastChange` :821), :769-787. Duplicate reads: Store.swift:1066 (scan calls refreshConversations) and :1145, plus the model's own watcher (ConversationModel.swift:577-583, 0.3 s). Prior audit: live append 27, 26 to 44 and 95 ms wall. | L | Use per-turn `@Observable TurnModel` objects with stable identity, appended only. Only the open last turn mutates, so only its row re-renders. Write both phases in one main-actor transaction. Drop refreshConversations from scan while the model has its own watcher. |
| 11 | High-rate timelines while working. The leaves themselves are correct, but the 30 to 120 fps ones force continuous commits. The elapsed-seconds status row sits inside the LazyVStack, so its width changes can re-place the stack. | ConversationWorking.swift:62 (30 fps label with gradient mask), :46 (8 to 12 fps glyph), ConversationContent.swift:1011 (ConversationSpinner, TimelineView(.animation) uncapped, used per running fold :720-721), :63 (1 Hz elapsed), :840 (0.6 s), :994 (1 s), WorkingDots.swift:10 (0.4 s), ConversationView.swift:219-231 (status row inside the LazyVStack), :1042 (5 s). | L | Spinner and sweep as Core Animation (a `CABasicAnimation` layer or `.symbolEffect`), which costs no body evaluations. Cap anything SwiftUI-driven to 10 to 15 fps. Give the elapsed text a fixed width (monospacedDigit plus a fixed frame), or move the status row out of the LazyVStack. |
| 12 | Layout during column animations (mechanism 3, not re-render). Text heights are cached per exact width, so each animation frame runs full TextKit layout for every realized reply and prompt. | ConversationTextView.swift:233-265 (`fitted` and `fits` keyed by width; `ensureLayout(for: documentRange)` on miss), ConversationComposerField.swift:73-89 (composer measure). Sidebar toggle animates NavigationSplitView and inspector widths (ContentView.swift:51, :144). Unverified: that the detail width actually takes intermediate values per frame; check with the `sidebar` and `panel` steps plus the `layout` phase counter (ConversationTextView.swift:230). | B, R | Freeze conversation content width during a column animation (like FrozenWhenHidden, ContentView.swift:678-695) and relayout once when it settles. Or quantise the measuring width (for example to 8 pt) so the cache hits. |
| 13 | The Sidebar body recomputes the whole sidebarLayout. That registers a dependency on nearly every session collection, and it changes on every session switch because selection is baked in. | Sidebar.swift:85 calls Store.sidebarLayout (SidebarFilter.swift:85-169: sidebarSources :63-83, sidebarGroups/sidebarActive (Store.swift:1984-2010), `sessionTasks.first(where:)` per entry :110 (O(tasks x entries)), `selected` baked into activeIDs and lastInUse :101, :122, :132). Prior audit: 5.7 ms for sidebarLayout plus sidebarOrderedTabs at 1028 sessions. SidebarList is Equatable on layout (Sidebar.swift:186, :237), which limits List diffing but not the computation. | S, L | Compute SidebarLayout in the Store (or SidebarModel) once per applyGroups, refreshLive or filter change, and store it as an Equatable stored property so the setter's equality guard applies. Keep selection out of it. Index sessionTasks by id. |
| 14 | Cmd-N. Setting launcherMode invalidates ContentView, Commands and all isAvailable readers. Launcher.onAppear groups every session and stats every folder synchronously, and its body fuzzy-matches all folders on every pass. | AppAction newSession sets launcherMode, read at ContentView.swift:170 and BerthApp.swift:50-155. Launcher.swift:330-354 (onAppear writes launcherLaunch and launcherActionsShown; knownFolders (Store.swift:815-819, grouping plus sort over active and archived sessions); `FileManager.default.fileExists` per folder on main :352), :741-752 (`matches`: FuzzyMatch over all folders, a sort and a fileExists of the typed path, per body pass), :129-169 (projectSections recomputed 3 to 4 times per pass in projects mode). ContentView.swift:182 (`.id(mode)`). | N | Keep a ready folder list in the Store, refreshed after scan with existence checked off main. Cache `matches` per query in @State. Host the launcher overlay in its own view so opening it does not re-run ContentView. |
| 15 | Right sidebar (Review) per-pass work and pane-switch writes. | ReviewView.swift:709-726 (changesList: ReviewFileTree.compactNodes over all changed files plus four `.id`s per pass), :78 (`number.formatted()` inside `.task(id:)` per pass), :32 (ReviewPanel `.id(ObjectIdentifier(model))`, rebuilt on every session switch with the panel open), :1694 and :1803-1807 (FileManager.attributesOfItem in body for image diffs). Pane switch: `sessionPanes[id] = ...` (a modify, so every reader of sessionPanes, shownPane, sessionPane re-runs; Store.swift:1536, :2453, :1583). | R | Cache the folder-path list in ReviewModel and recompute it when `changes` or the tree mode changes. Keep the tree-mode `.id` (CLAUDE.md requires it), but compute it once. Move the modification date into ReviewModel when the image document loads. |

Smaller items, not ranked:
- The keyDown monitor builds the responder ancestor array and calls `characters(byApplyingModifiers:)` on every key (BerthApp.swift:288-289, :343). This is well under 1 ms (unverified).
- `ConversationComposer` measures the whole draft with `NSString.size(withAttributes:)` per pass (ConversationComposer.swift:39). `ComposerTextView.draftText` walks the whole storage twice per keystroke (ConversationComposerField.swift:226, :155, :337-351).
- In DEBUG only, `.onChange(of: visibleTranscriptRows.count)` (ConversationView.swift:284) makes ConversationView.body depend on the row-visibility set that TranscriptRowVisibility writes during scrolling (Shared/TranscriptBlankRecovery.swift:51-69). Every row that enters or leaves view while scrolling re-runs the whole body in Debug. This inflates Debug scroll numbers, not Release.

## 1. Observation fan-out: what changes often, and who reads it

### Write rates (static; "while streaming" means any Claude session in any folder is writing its transcript)

| Property (Store unless noted) | Written by | Rate | Notifies when unchanged? |
|---|---|---|---|
| conversationDrafts | ConversationModel.draft setter (ConversationModel.swift:195) | every keystroke | yes (subscript modify) |
| summaries, activeSessions, sessionsByID, groups, sessionTasks, liveSessions, pinnedSessions | scan, applyGroups (Store.swift:1071, :689-734) | up to 1 Hz while streaming (watcher latency 1 s, :600) | guarded by != (but the values do change: lastActivity, context) |
| liveBySession, turnStarts, backgroundShellIDs, orphanedSessionIDs, hostedSessionIDs | refreshLive (:1141-1160) | each sessions-dir event (1 s latency), 2 s with Codex or agy tabs (:631-637), each activate, close, decline loop | guarded |
| backgroundWaits | refreshBackgroundWaits (StoreBackgroundWait.swift:34) | each refreshLive with working sessions | guarded |
| tabs (whole) | tabs[i].cwd in scan (:1090), refreshHostedDirectories every 2 s when a cwd moved (StoreHosts.swift:57), tabs[i].sessionID (:1076, :1174), append and remove | per event; the 2 s poll only writes on change | yes for any in-place write (modify, and Tab is not Equatable) |
| selectedTabID | activate, selectFocusedSurface, SelectsOnFocus (PaneHost.swift:287) | per switch | guarded (UUID?) |
| seenAt | selectedTabID.didSet (:121), isAppActive.didSet (:376), applyGroups (:679, :701) | per switch, per app deactivate, per scan when new sessions appear | yes for subscript writes |
| isAppActive | ContentView.swift:193, :205 | per app focus change | guarded, but it does change |
| conversationFocusRequests, launcherFocusRequests, sidebarFilterFocusRequests | `+= 1` (Store.swift:1393 etc.) | per focus request (every switch) | yes (modify) |
| terminalSearch | endTerminalSearch (:1958) on every tab switch | per switch | yes (non-Equatable) |
| sessionPanes | pane switches (:1536, :1583, :2453) | per pane action | yes (modify) |
| AppUpdater.pendingRestart | idle timer (AppUpdater.swift:62, :187) | every 2 s, Release only | yes (tuple) |
| ConversationModel.turns, lastChange | apply (ConversationModel.swift:816, :821, :868) | per transcript chunk (0.3 s watcher) | yes (Turn is not Equatable; Date always differs) |
| ConversationModel.transcriptTasks, runningScripts, processShells, shellTasks, foreground | apply(result), 2 s polls (ConversationModel.swift:585-598) | per chunk, every 2 s | guarded |

### Big views and what their body reads (body-time reads only)

- **ContentView.body** (ContentView.swift:34-290): tabs, selectedTabID (:36); backgroundTaskSource (:37); theme (:40-41); sessionReviewModels, primaryReviewModel (:42-43); selectedSessionID (:44); inbox (:45); sidebarSegment (:71, :106); updater.pendingRestart (:78, :90); preparingPullRequests (:84-89); itemLists.query (:107); sessionTitle(of:), which reads activeSessions and handoffLinks (:109); isHarborShown; showsSessionToolbar; shownPane (sessionPanes, showsReviewPanel, isHarborShown, tabs, selectedTabID); launcherMode (:170); launcherQuery (ignored); linkOpeningAction (:188, a new value each pass); editingGroup, deletingGroup and every failure property (:259-289). The toolbar content (SessionToolbar.swift:16-21) adds sessionsByID, selectedStatusBarIsReachable and canShowConversation. Unverified: whether ToolbarContent reads attach to ContentView's dependencies. I assume they do.
- **TerminalArea.body** (ContentView.swift:633-671): tabs, mainTabID, isHarborShown, conversationModels, terminalSearch, isSearchingPaneTerminal, theme, linkOpeningAction. It creates ConversationView with a fresh non-Equatable `tab` value on every pass.
- **ConversationView.body**, including keyboard(), transcript() and findable() called from it: liveBySession (:47), turnStarts (:51), model.turns, queued, pending, hasLoaded, runningScripts, earlierStart, isLoadingEarlier, openSubagent, workingLabel, advisorModel, foreground, tasks and details (ignored, but passed by value); handoffLinks (:178); backgroundTasks (:162, computed over tabs, conversationModels, backgroundTaskModel, finishedTerminalTasks); conversationFind (:375-385); conversationFocusRequests (:330); model.draft, which is conversationDrafts (:297); visibleTranscriptRows.count in DEBUG (:284); model.pillTasks, which reads tabs (:239).
- **ConversationBottomBar** (:988-1077): model.pillTasks (tabs), model.draft (:1025), pendingHandoffs (:1055, :1076), handoffLaunch.
- **ConversationComposer** (ConversationComposer.swift:31-187): model.draft, isSending, notice, externalWrites, blocksSending (tabs, liveBySession), slashPicker and filePicker state.
- **SessionStatusBar** (SessionStatusBar.swift:16-77): model.context (tabs, sessionsByID, reportedContext; ConversationModel.swift:123-129), liveBySession, shownPermissionMode (trackedModes), pullRequestWatch, handoffTargets(from:).
- **Sidebar** (Sidebar.swift:78-125): sidebarSegment, sidebarLayout (all session collections, see #13), selection (:89), lockedSessionID, archivedSessions.last, sidebarCursor. Rows: see #3.
- **BerthApp commands**: see #6.

`@Environment(Store.self)` appears 80 times in 40 non-snapshot files. Injecting the environment is not the problem with @Observable, since only reads register. The problem is reading whole collections and computed properties that fan out across many stored properties. The worst fan-out computed properties are `sidebarLayout`, `backgroundTasks`, `shownPane`, `sessionTab`/`mainTabID` (linear scans of tabs), `isUnread`, `ConversationModel.context`, `blocksSending`, `AppAction.isAvailable` and `focusedTerminal`. focusedTerminal also reads NSApp.keyWindow, which is not observable, so it can go stale.

## 2. Whole-collection invalidation and identity

- `liveBySession` is replaced whole (Store.swift:1143). Every reader of any key re-runs.
- `sessionsByID` is rebuilt whole when either split changes (Store.swift:692-693), and `activeSessions` and `groups` are whole arrays. With lastActivity and context changing per record, these change every scan tick while streaming.
- `tabs` is a `UniqueList<Tab>`. Tab is not Equatable, and every in-place write notifies. The didSet then rebuilds `tabsBySessionID`, which is observed and assigned whole (Store.swift:106-112). So `tab(forSession:)` readers (every row) re-run on any tab change, including a cwd change from the 2 s hosted poll.
- `seenAt` subscript writes invalidate every `isUnread` reader (all rows, and sidebarLayout through activeIDs). Each write also re-encodes the whole dictionary to UserDefaults (Store.swift:352-354).
- `ConversationModel.turns` is replaced whole per chunk (ConversationModel.swift:814-816). Whether Turn.continuing reuses earlier turns internally is inferred from its name; I did not read it.
- Turn ids are stable strings, so the ForEach diff is fine. The cost is re-evaluating every realized row because inputs are non-Equatable and include closures.
- SidebarList ids are stable (SidebarItem). Good.
- ReviewFileList chains four `.id` modifiers (ReviewView.swift:723-726); the outermost wins. When the tree-mode folder list changes, the whole list is rebuilt. That is intended per CLAUDE.md.

## 3. Work in body

- ConversationView.transcript: PendingPrompts.placingShells, PendingPrompts.unqueued, Turn.liveScript, `placed.rest.filter` twice, a queued enumeration (ConversationView.swift:169-218); `model.turns.map(\.id)` in onChange (:383).
- ConversationTurnView: parts filter per turn (:507-516); fold labels with `formatted(elapsedFormat)` (:571).
- ConversationMarkdown: a cache lookup keyed by the full reply text, a Hashable struct with the text, fonts and colors (ConversationContent.swift:532-556), hashed per realized reply per pass. ConversationPrompt: PromptMentions.resolve and an attributed build per pass (ConversationContent.swift:100-123), unverified whether cached.
- Composer: `NSString.size(withAttributes:)` of the whole draft (ConversationComposer.swift:39); measurement.height (cached by key) (:44).
- Sidebar: sidebarLayout (SidebarFilter.swift:87-169), including `localizedStandardContains` when filtering; per row: pullRequests(of:), currentPullRequests, pullRequestWatch (StoreSessionPullRequests.swift:5-53), TaskRowDetail, a metadata `joined` string (SidebarRows.swift:69); age(since:) per row.
- Launcher: knownFolders plus fileExists per folder (Launcher.swift:348-353); matches (:741-752).
- Review: changeFolders (ReviewView.swift:711-715), changeOrder (:716), FileManager.attributesOfItem (:1806).
- ContentView: backgroundTaskSource does a session index URL lookup per pass (StoreBackgroundTasks.swift:64-65); ModeSwitcher init filters modes per pass (PaneHost.swift:101-111).
- Unverified: whether `.contextMenu` builders run eagerly. ReviewChangeRow calls FileManager.fileExists inside one (ReviewView.swift:1445), and SessionItemMenu reads store inside one (Sidebar.swift:821-823, :873-942).

## 4. Environment, bindings, ids, feedback loops

- Fresh closure environment values per ConversationView pass (ConversationView.swift:154, :160, :163, :164), per ContentView pass (:188) and per TerminalArea and PaneHost pass (ContentView.swift:669, PaneHost.swift:47). Every `@Environment(\.openURL)` reader, including every ConversationTextView (ConversationTextView.swift:16), is invalidated.
- `.id` churn: ContentView.swift:182 `.id(mode)` (rebuilds the launcher per scope); ReviewView.swift:32 (per review model); ConversationView.swift:281 `.id(scrollEpoch)` (the blank-recovery rebuild, rare); ConversationView.swift:149 (subagent).
- onChange and task loops that write back to the Store:
  - ConversationView.swift:65-70 calls suspendConversation, which writes conversationSuspended; its didSet runs syncConversations.
  - :307 writes isConversationTranscriptFocused.
  - :393-397 writes conversationFind.total and selected after the find bar writes the query. That is two passes per find step.
  - Sidebar.swift:89-90 resets sidebarCursor on selection change.
  - ReviewView.swift:70-75 writes reviewRepoTabs and runs prepareReviewModel.
  - ContentView.swift:240-251 resets isStatsRequested and isSettingsRequested.
  - ConversationComposer.swift:157 and :167 write conversationSlashCommands and conversationFiles. Both are ignored, so these are fine.
- Per-frame @State writes during animation: ContentView.swift:312-314 (paneSidebarWidth, which ContentView reads); :61-63 and :151-153 only while the user drags. SplitWidthSettled is isolated correctly (:382-397).
- Glass: the composer uses GlassEffectContainer plus two glassEffects (ConversationComposer.swift:51, :59, :134). The status bar pills (ConversationView.swift:762-823) and the sidebar footer and filter (Sidebar.swift:117, :179) are glass too. All are re-laid out on each composer pass. Unverified whether the cost is significant.
- AnyView: 0 uses outside Snapshot files. GeometryReader: 2 (Harbor.swift:58, BrowserViews.swift:57), neither on a hot path. Neither is a cause here.
- `withAnimation` and `.animation(value:)` on large trees: ContentView.swift:89-90 animates the whole detail column on preparingPullRequests and pendingRestart changes. Combined with #7, every 2 s ContentView reruns with an animation transaction in scope, although the value is unchanged, so nothing animates.

## 5. Timers, loops and watchers

| Source | Interval | Writes per tick |
|---|---|---|
| FileWatcher ~/.claude/sessions (Store.swift:600-605) | 1 s latency | refreshLive: liveBySession and friends when changed; reads all files and sysctl per pid on main (:1154) |
| FileWatcher ~/.claude/projects (:600-607) | 1 s latency | full scan and apply (#4) |
| tabSignalPolling (:630-637) | 2 s, only with tab-signal tabs | refreshLive |
| hostedDirectoryPolling (:638-643) | 2 s | tabs[i].cwd when a hosted shell's cwd changed (StoreHosts.swift:45-59); socket probe off main |
| pullRequestPolling (:615-629) | 300 s | PRs, inboxes, item lists, projects, clones, unloadIdleTabs, usage |
| AppUpdater idleTimer (AppUpdater.swift:62) | 2 s, Release | pendingRestart = nil, which always notifies (#7) |
| ConversationModel watcher (ConversationModel.swift:577) | 0.3 s latency | turns, lastChange, tasks (#10) |
| ConversationModel shellPolling and foregroundPolling (:585-598) | 2 s | shellTasks and foreground, guarded |
| BackgroundTaskModel.observe (StoreBackgroundTasks.swift:40-52) | 1 s while a task source exists | tasks, guarded |
| ConversationBottomBar branch loop (ConversationView.swift:1009-1017) | 20 s | @State branch; runs `git` through ReviewGit.branchSummary |
| ConversationView status task (:71-77) | on each statusUpdatedAt, then 4.5 s and 5.5 s | @State now, which re-runs the whole ConversationView body three times per status change |
| TimelineViews | 30 fps, about 10 fps, uncapped, 1 s, 0.6 s, 0.4 s, 5 s, 1 min | leaf only (see #11) |
| reviewWatchers and repositoryWatcher (Store.swift:1884-1929) | 0.5 s latency, 0.5 s debounce | refreshReview for that root |
| themeWatcher (:609-613) | 0.5 s | theme (rare) |

The other `Task.sleep` sites from the grep are one-shot delays (debounces, retries, grace periods) or loops I did not read: RemoteServer.swift:190 and :527, SimulatorModel.swift:540-689, SimulatorStream.swift:51, ItemsCentre.swift:99 and :200.

## 6. Conversation view in detail

- **Per streamed chunk** (ConversationModel.swift:729-766, :789-825):
  - Phase 1 writes hasLoaded, isTurnOpen, queued (guarded), `turns` (always notifies) and `lastChange` (always differs), plus pending through reconcilePending.
  - Phase 2, after a detached TranscriptActivity.report, writes rolloutApproval, transcriptTasks, processShells, runningScripts and reportedContext (guarded).
  - The result is up to two ConversationView body passes per chunk. Each rebuilds every realized ConversationTurnView (closure input, non-Equatable Turn and details), which rebuilds ConversationPartView and every ConversationToolRow and ConversationReply under it. ConversationTextView.show() short-circuits on identity or equality (ConversationTextView.swift:210-216), so TextKit only re-lays out the reply whose text changed. The SwiftUI body work and the cache key hashing still run for all of them.
- **Extra refreshes:**
  - Store scan calls refreshConversations (Store.swift:1066).
  - refreshLive calls refreshConversations whenever any session's status changed (:1145).
  - ConversationView's `.onChange(of: live?.status) { model.refresh() }` (ConversationView.swift:90) adds one more.
  - These are deduplicated only while a read is in flight (ConversationModel.swift:688-691).
- **ConversationExpansion.keys** is read by every ConversationMarkdown and ConversationPrompt (ConversationContent.swift:90, :472, :477, :123). Toggling one fold re-runs every realized reply's body, and each run builds a new Key over `expanded`. It is filtered to that item's keys before rendering (:551), but the body still re-runs.
- **Scroll:** onScrollGeometryChange computes ConversationScrollState per frame (ConversationView.swift:258-275), which is cheap. TranscriptBlankRecovery writes @State geometry per frame (Shared/TranscriptBlankRecovery.swift:26), but its body does not read it. In DEBUG the visible-row dependency re-runs ConversationView per row change (see the smaller items). Prior audit: scroll sweep 15 ms median step, with one 40 to 170 ms step on the return to the bottom.

## Structural fix plan (in order: small diffs that remove the most invalidations first)

1. **One-liners first.**
   - `pendingRestart` and `staged` guards (#7).
   - `if terminalSearch != nil` in endTerminalSearch (#5).
   - Cache `linkOpeningAction` and the conversation closures as stored lets (#2).
   - Remove the DEBUG `visibleTranscriptRows.count` onChange, or read the count inside a leaf modifier (smaller items).
2. **Composer owns its text (#1).**
   - Add a per-tab `ComposerState` (@Observable). It holds `@ObservationIgnored var text` plus observed `isEmpty`, `isShellPrefix` and `isExpanded`, set only when they change.
   - ConversationView and ConversationBottomBar read only `isEmpty` and `isShellPrefix`.
   - Persist to `store.conversationDrafts` on send, blur, tab switch or debounce.
   - Expected effect (unverified): per keystroke, no SwiftUI body runs outside the composer, and the composer itself only re-runs on wrap or empty transitions.
3. **Per-entity observables instead of whole collections (#3, #9, #4).**
   - Use `SessionEntry` (summary, live, unread, flags, row presentation) as one @Observable per session id, held in a dictionary whose key set changes only when sessions appear or disappear.
   - applyGroups and refreshLive mutate entries in place with equality guards.
   - Ordering arrays (groups, sessionTasks, SidebarLayout) hold ids only, so they change only when order changes.
   - This is the "split Store" step done by entity rather than by feature: Store keeps ownership and actions, the entries carry the fast-changing state.
4. **Domain models for the rest.**
   - Extract `SelectionModel` (selectedTabID, mainTabID, sessionTab cached as stored values, multiSelection, sidebarCursor).
   - Extract `LauncherModel` (launcherMode, query, launch choice, role, focus requests).
   - Extract `PaneModel` (sessionPanes, showsReviewPanel, isHarborShown, a cached shownPane).
   - Views read only the model they need. ContentView becomes a shell of leaf views (#8). Commands read a single `MenuState` or `@FocusedValue`s (#6).
5. **Conversation turns as stable objects (#10, #2).**
   - Use `TurnModel` per turn; only the open turn mutates. ConversationTurnView becomes Equatable on (TurnModel identity, isCurrent, waitingFor) and receives no closures.
   - Merge the two apply phases into one main-actor write.
   - Remove duplicate refreshConversations calls.
6. **Move derived data out of body.**
   - Store SidebarLayout (#13), the launcher folder list (#14) and Review changeFolders (#15).
   - Coalesce persistence: saveOpenTabs, seenAt, tasks and flaggedIDs to UserDefaults through one 1 to 2 s debounced writer, off the didSet path (#5).
7. **Animation and layout (#11, #12).** Make the spinner and sweep Core Animation driven, give the elapsed text a fixed width, and freeze conversation width during column animations.

## How to measure before and after (Debug snapshot)

**Step 0, available today with no code change.** Run the `typing` step twice: once as is, and once with `-snapshotComposerEchoDelay 5000`. The flag defers `model.setText` (ConversationComposer.swift:247-258), so no Store write happens during the 75 characters (the step lasts about 2 s). The difference between the two medians is the cost of #1's fan-out. What remains is the AppKit insert plus flush floor, which no observation fix removes. This tells you whether 10x is reachable before anything is built.

Existing hooks to build on:
- ConversationPerfCounters (Sources/ConversationPerfCounters.swift).
- `-snapshotPerf YES` steps `typing` (SnapshotPerf.swift:477-500), `select`, `sidebar`, `panel`, `resize`, `scroll`, `switch`, `stream`, `refresh,live,layout,rows` (docs/SNAPSHOTS.md:215-219, :389-393).
- `-snapshotPerfAttachDelay` for attaching a profiler.

1. **Body counter (DEBUG only), same shape as ConversationPerfCounters.**
   - Add `enum RenderCounter { static func tick(_ name: StaticString) }` with `nonisolated(unsafe) static var counts: [String: Int]` and `drain() -> String`. The body of `tick` is empty outside `#if DEBUG`.
   - Add `let _ = RenderCounter.tick("ConversationView")` as the first line of body in these views: ContentView, TerminalArea, Sidebar, SidebarList, SessionItem, SessionRow, RowChrome (modifier body), TaskRow, ConversationView, ConversationTurnView, ConversationReply, ConversationBottomBar, ConversationComposer, SessionStatusBar, PaneHost, SessionPanel, ReviewFileList, Launcher.
   - Also add one inside BerthApp's `.commands` builder (`Commands`), counted as "Commands".
2. **Store write counter (DEBUG only).**
   - Add `StoreChurnProbe`, which re-arms `withObservationTracking({ _ = store[keyPath: kp] }, onChange: { count[kp] += 1; rearm })` for each key path of interest.
   - Key paths: \.tabs, \.selectedTabID, \.liveBySession, \.sessionsByID, \.activeSessions, \.groups, \.sessionTasks, \.seenAt, \.conversationDrafts, \.terminalSearch, \.sessionPanes, \.launcherMode, \.turnStarts, \.backgroundWaits, \.isAppActive, \.updater.pendingRestart. Add ConversationModel \.turns and \.lastChange.
   - This counts notifications, including the equal-value `_modify` ones, which is exactly what invalidates views.
3. **Print per step.** At each SnapshotPerf step boundary, print two lines:
   - `perf renders <step>: ConversationView 75, ConversationTurnView 1275, SessionItem 0, Commands 0, ...`
   - `perf writes <step>: conversationDrafts 75, ...`
4. **New steps:**
   - `launcher`: set launcherMode to .newSession, flush, set it to nil, n rounds.
   - `paneSwitch`: selectPane over changes, files, terminal, tasks.
   - `liveTick`: toggle the fake status of a session that is not shown, through `fakeLiveSessions` plus refreshLive. ConversationView renders must be 0.
   - `idle`: 10 s with nothing.
   - `streamOther`: append to a different session's transcript and run refresh. The shown ConversationView must not re-render.
5. **Pass targets to assert in the step output (PASS/FAIL like the other steps):**
   - typing: ConversationView 0, ConversationTurnView 0, SessionItem 0, Commands 0 per character.
   - select: SessionItem at most 2, ContentView at most 1, Commands at most 1.
   - liveTick (unrelated session): ConversationView 0, SessionItem 1.
   - idle: 0 everywhere.
   - Release stand-in for #7: run with `SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG` on a Release configuration (SNAPSHOTS.md:215), or add a `-snapshotUpdaterTimer YES` flag that starts the idle timer in Debug.
6. **Attribution.** Add `-snapshotPrintChanges ConversationView,SessionItem`, which gates `let _ = Self._printChanges()` in those bodies (DEBUG). With @Observable it prints "@dependencies changed" versus "@self changed", which separates parent-input churn from Store reads.
7. **Profiler.** `xcrun xctrace list templates` on this Mac lists "SwiftUI", "Animation Hitches" and "Time Profiler". Use `-snapshotPerfAttachDelay 5` and `xcrun xctrace record --template SwiftUI --attach <pid>`: the View Body and Cause and Effect lanes show which property triggered each update. Use "Animation Hitches" for the scroll and sidebar toggle steps.
8. **Caveat.** The `typing` step times insertText plus a display flush in the same run-loop turn (SnapshotPerf.swift:491-494). Unverified whether SwiftUI's observation-driven update always lands inside that flush, or in the following 20 ms sleep. The render counter catches the work either way.

## Unverified or assumed

- Not read: Sidebar.swift 330-760 beyond RowChrome, ReviewView.swift ReviewDiffColumn 1620-1800 beyond the lines cited, ConversationContent.swift ConversationToolRow 640-805, BerthCore `Turn.continuing`, RemoteServer and SimulatorModel loops.
- How the prior audit's 10 to 12 ms per character splits between the SwiftUI fan-out pass and the AppKit insert plus flush.

- All costs, rates and render counts are inferred from code. Measured numbers are quoted only from design/research/2026-12-10-perf-audit.md (Debug).
- Whether `Sidebar`'s custom `==` (Sidebar.swift:76) is honoured without `.equatable()` at ContentView.swift:58 and :146. The code comment says it is.
- Whether ToolbarContent and Commands bodies register their reads on the enclosing view (I assume they do), and how expensive a Commands rebuild is.
- Whether `.contextMenu` builders run during body.
- Whether didSet bodies run on an equal-value `set`. With the expanded macro, the equal path still assigns `_x`, so property observers declared on the stored property most likely still run. Not checked in a build.
- Whether SwiftUI compares the non-Equatable `[SessionBackgroundTask]` and closure environment values by bytes. Closures always differ either way.
- The size of glass re-layout cost per composer pass.
