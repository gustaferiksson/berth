# Sidebar: implementation notes

Moved from CLAUDE.md. Grouping and ordering are in design/flows-groups.md, terminals in design/flows-terminals.md.

## The sidebar List

The sidebar is a `List` (`.sidebar` style) with the small system row size. `SidebarSection` shows rows when its expansion binding is on, with the List's built-in spacing above sections, a 20 pt minimum header height and a 2 pt bottom inset. The leading chevron opens and closes the section. A collapsed header shows its count at the trailing edge, aligned with session ages. Where a section has a plus button, it fades in over the count on hover. A ScrollView + LazyVStack attempt (#35) made expand/collapse worse on screen, so keep `List`. Offscreen snapshot timings don't reflect on-screen feel.

Hover-only controls (the terminal close button, the Done button, a shell's stop button, the browser tab close) stay mounted and toggle only `.opacity` and `.allowsHitTesting`, and `RowChrome` attaches `.onHover` after the close overlay so the button sits inside the row's one hover region. Inserting the control with `if isHovering` changes the row tree on every hover and the hover and control flickered while the pointer rested on the button; the `hover_inserted_control` lint rule flags it and `-snapshotSidebarHover` (docs/SNAPSHOTS.md) probes it.

Rows have a 28 pt minimum height and draw their own selection and hover fills with continuous 6 pt corners and a 1 pt vertical inset (`RowChrome`). Task members indent 10 pt, including the fill, with no guide line. Review's file rows also use `RowFill` with their own insets and corners. A `listRowBackground` over `List(selection:)` still drew the system highlight, so Review draws the fill from the current tab and handles ↑/↓/Return itself (`ReviewFileList.list`, `ReviewRowChrome`).

Rows lead with status. The trailing pull request pill shows the number and any running or failing checks and opens the PR's page on click (`Store.reveal`). A watch eye takes its place while a watch is shown. Needs Attention and Pinned show the project next to the age when it fits beside the full title. On hover, the Done button takes the place of the project and age while the pull request pill stays put. Settings > Appearance > Extra row lines shows the repository folder and branch in a small line above the title (keeping the age at that line’s trailing edge), the last activity in a dim line below it, or both. Last activity is the recap Claude Code writes as a `system` record with subtype `away_summary` when it is newer than the latest reply, otherwise the first sentence of the latest main-thread reply (the closing question when the reply ends in one), read from the transcript tail only; a waiting session shows what it waits for. Codex rows have none yet. Task and terminal rows stay on one line.

Don't `cmp` snapshots that use `-snapshotFakeStatus`: `WorkingDots` start at random offsets. Arrow keys are handled with `onKeyPress`: ↑/↓ switch straight to open tabs (terminals included, without touching selection history or leaving the sidebar) but only move a cursor onto history sessions (so scanning doesn't resume them), Return opens, ←/→ collapse and expand. A click runs `Store.activate`, which focuses the tab's surface. The Pin shortcut on a snoozed row also unsnoozes it.

## Multi-selection

Multi-selection (`Store.multiSelection`, in memory, ordered): ⌘-click toggles a row (the first one seeds it with the current row), ⇧-click and ⇧↑/⇧↓ select the range from the anchor over the sidebar's visible items (modifiers read from `NSEvent.modifierFlags` in the row's tap). Its rows get the selected fill instead of the current row. `activate`, plain ↑/↓ and Esc clear it; `archive`, `close` and the scan prune it. A row in it gets `MultiSelectionMenu` (counted titles, items that apply to none hidden), and the palette's Archive / Flag / Unflag Current Session act on it.

Batches loop over the single-row actions: Pin in sidebar order, the rest with the selected row last, so `close` falls back once.

## Glass

System glass on chrome only, never inside other glass; the terminal, conversation and diff stay opaque. Custom SwiftLint rules reject hand-rolled materials, bar backgrounds and colour literals.

The session sidebar column and the Review panel show untinted system glass in both positions. `glassSidebarTint` in `ContentView` hides the list background. The window behind it uses `GhosttyTheme.chrome`, the theme background mixed toward black (40% dark, 5% light), then 3% toward white. `ScrollPocketSeparatorRemover` clears the separator and preserves the edge effect. The detail column draws glass only when Window Background is set to Glass. That layer extends under the toolbar and scales past the window edges to clip the rim offscreen. `GlassCapsule` (`ReviewView.swift`) is the one 24 pt glass capsule (the tab pill's height, 22 pt buttons) for grouped icon buttons (the diff strip's back/forward, change arrows, layout/Save, the Changes tab's tree/Refresh).

The sidebar's footer is a `safeAreaBar(edge: .bottom)` (the list's own scroll edge effect blurs rows under it and the last row scrolls fully above it): `UsageBar` above the filter field (Settings > Sidebar > Usage `showsSessionUsageDivisions` divides the 5-hour bar and ring into hours and `showsWeeklyUsageDivisions` divides a window of two days or more into days, both off by default; every divider is the same 1 pt tick at 0.18 foreground opacity under the fill, in bars, rings and Stats; grid cells put each percentage before its bar under the column title, and ring chips caption each percentage with its window title), both glass in one `GlassEffectContainer` with 10 pt padding on every side; the field is 28 pt (NSSearchField's large size) with a magnifying glass. Reminders-style smart tiles (Needs You, Working, Unread, Flagged: tinted symbol circle and count, a 2x2 grid) top the sidebar and set the status filter; a second click clears it. The status filter (`Store.sidebarStatus`: All, Working, Needs You, Unread, Flagged, Background Shell, one entry per status dot; in memory, All at launch) counts non-archived sessions, keeps a task's matching members, shows terminals only under All, combines with the text filter in `Store.sidebarLayout` and is cleared with it by Esc (`-snapshotSidebarStatus <status>`).

Hovering a session row for 600 ms (at once while a card is already showing, which then follows the pointer from row to row and hides 250 ms after it leaves the rows) shows `HoverCardPanel` (`SessionHoverCard.swift`), a read-only, non-activating child `NSPanel` that ignores mouse events. The 300 pt glass card sits 4 pt beyond the visible list edge, with its top padding above the row so the title aligns with the row. `HoverCardPanel.frame` mirrors the placement for a right sidebar and clamps it to the screen. The card shows a headline, a secondary project · branch line with the harness when applicable, every PR (state dot, `#n` and title, checks, review and project status), the watch, folder, prompt and reply from the transcript tail, and a caption with the last prompt time and context. It hides on scroll, click or key. `-snapshotHover` also writes `<out>.hover-<sessionId>.png` through `ImageRenderer`, since the panel can't be captured offscreen.

Task rows get the same card (`TaskHoverTrigger` in `TaskHoverCard.swift`, same timing, placement and dismissal): the full task title, the linked issue with its state, one line per member session (status dot, title, age, repository · branch, and its first PR number with state), needs-you sessions first and at most 5 lines before "N more", and a caption with the session count and last activity. The task row has no `.help` tooltips, so nothing else shows over it; its count and issue chip keep accessibility labels.

The sidebar filter (`Store.sidebarFilter`, in memory, ⌥⌘F via `AppAction.filterSidebar`) is applied in `Store.sidebarLayout` (`SidebarFilter.swift`): every word must match a title, project, branch, `#PR` or `#issue` of a session, task or terminal (`localizedStandardContains`); empty groups hide, Show More and collapsed sections are ignored while set, Esc clears it then refocuses the terminal. Previous/Next Change (⌃⌥↑/⌃⌥↓ while a diff text view has focus, and the strip's chevrons) set `ReviewModel.changeStep`; `ReviewTextView.goToChange(by:)` steps through runs of changed or filler rows and wraps with a beep, compare documents only.

Real glass never renders offscreen.

## Sidebar position

Sidebar position (Settings > Sidebar, `sidebarPosition`): left is the `NavigationSplitView` sidebar; right is a SwiftUI `.inspector` with its own toolbar toggle (`showsTrailingSidebar`) and width (`trailingSidebarWidth`). `ScrollPocketSeparatorRemover` clears the separator AppKit draws on the inspector's scroll pocket. The `NavigationSplitView` sidebar column's toggle is the system's (trailing edge of the column, after the traffic lights when hidden), removed only when Review is off with `sidebarPosition` right, since that column then has nothing to show; the inspector's toggles are `.primaryAction` items; the PR capsule and ⌘J are separate glass capsules split by a fixed `ToolbarSpacer`.

For a selected Claude tab a session cluster follows (`SessionToolbar.swift`, in the detail column's toolbar with `.automatic` placement; only the panel toggle is `.primaryAction`): a terminal/conversation segmented control (with `conversationEnabled`), the session's PR tag (click opens), a Changes toggle showing `+N −N` (review totals, else `ReviewGit.changes` off main at most every 60 s) that replaces the panel button for Claude tabs, and an always-shown context button (ring and percent, popover with model and tokens); snapshot hooks `-snapshotReviewContext <tokens>`, `-snapshotReviewHidePanel YES`, `-snapshotReviewConversation YES`.

Snapshots can't show the system toggle's placement.

## Scrollers

Scrollers are overlay app-wide: `BerthApp.init` puts `AppleShowScrollBars = WhenScrolling` in the argument domain (volatile, nothing written), so scroll views are created overlay. Never restyle a SwiftUI List's scroll view afterwards: SwiftUI's `AppKitScrollView` observes the change and re-tiles inside its next update, and with Review's Files outline (then an `OutlineGroup`) expanded that re-entered a row's hosting view and aborted (AttributeGraph precondition in `value_set` from `ViewGraph.beginNextUpdate`) under the user's `Always` scrollers.

Review snapshot runs should pass `-languageServersEnabled NO` unless testing servers, or each waits 120 s for diagnostics.

## Working indicators

A `busy` session whose main agent is only waiting on background tasks (BerthCore `BackgroundWait`: the transcript ends on an unanswered Poll, Monitor, blocking TaskOutput, or a Bash or REPL call that is only a sleep or wait, while agents or shells run) shows a hollow ring (`WaitingDot`, `RowState.waitingOnTasks`) instead of the dots, and the Conversation status line reads "Waiting on 1 agent · 2 shells" with a static glyph in secondary colour. `Store.backgroundWaits` is scanned for busy Claude sessions on every `refreshLive`. The Working filter and tile still count these sessions, since the turn is open. Any other tool call or streamed text flips the row back to Working. Berth Remote still shows Working (follow-up).

Working indicators are three dots (`WorkingDots`), each a `TimelineView` stepping every 0.4 s from a random per-view offset so rows don't pulse in sync; they always animate. Green (palette 2) for `busy`. `shell` means idle with a background Bash task running (CLI 2.1.317: `idle && tasks.some(local_bash running)`; `!` commands never produce it), so a turn reports `busy` over it. `Store.backgroundShellIDs` keeps the session marked through busy and waiting until it reports plain idle or ends; the mark is a static 6pt dot in the row's leading status slot in `GhosttyTheme.shellAttached`, no working dots.

`shell` counts as idle for Harbor (not for update-when-idle), idle unload still spares it, and it never alerts. Otherwise, in the leading status slot (priority needs you, working, unread, background shell, then open), an open session shows a hollow 5 pt secondary-colour ring, so open, unread (bold title, blue dot) and unloaded (nothing) differ; every dot has a tooltip. A locked row (live elsewhere, no tab) gets a lock glyph beside its title.

Compacting isn't shown: the session file stays `busy`, and libghostty-spm's viewport text read is public only on `InMemoryTerminalSession`. Per-row repeating symbol effects cost ~13% CPU (Debug). A native-tabs experiment lives on branch `native-tabs`.

A live, idle PR watch shows an eye in the row and **Watching #N** (or **Watching PR** while the number is unknown) on the hover card. The row shows Claude’s usual working or needs-input state during a turn or approval. **Stop Watching** in the session menu submits `/ship stop` in its running Berth tab with the regular prompt safety checks. Active watches are kept loaded by the idle-unload timer.

## Harbor

Harbor (View ▸ Harbor, palette; `Store.isHarborShown`) replaces the terminal area: one pier per group with live or open sessions (Pinned first, at most 6 piers; per pier at most what fits before the open water, then "+N"), one side-view boat per session; working boats bob with a wake in the working colour, needs-you boats bob more under a flag in the needs-you colour, idle ones sit still, live sessions locked elsewhere are dimmed, and sessions finished in the last hour (not live, no tab) lie at anchor, faded, in the open water.

A click runs `Store.activate(.session)` (locks respected); hover shows a glass card with title and status. Esc (the focused Harbor view's `onExitCommand`, so keys never reach the hidden terminal) leaves it, as does selecting any tab or session. Everything static is one Canvas; each moving boat is a small `NSHostingView` whose layer carries repeating Core Animation translations, re-added only when a boat's motion changes. A `TimelineView` redrawing a Canvas cost ~13% CPU (Debug) at both 10 and 15 fps: each tick re-ran AppKit constraint and layout passes over the whole window.

The render-server animations measured 0.4% (Debug, over 10 s), against 0.4% for the terminal view.

## One seamless background

`WindowChrome` (an `NSViewRepresentable`) makes the title bar transparent and sets the window background to `GhosttyTheme.chrome` at zero transparency. SwiftUI's toolbar background modifiers alone left the title bar a shade off (#28282a vs #282c34).

Window Background in Settings > Appearance sets the fill behind the cards. Theme (default) uses the chrome colour at zero transparency and reveals the window backdrop when transparency is raised. Glass opts into the oversized system glass layer described above. Darker uses the cards' theme background colour at full opacity and fades to `1 - windowTransparency` when transparency is raised. Window Transparency continues to affect the backdrop behind the sidebars in every mode. The terminal, conversation and diff cards stay opaque.

## Segments: Sessions, Terminals, Issues, PRs

A segmented `Picker` (`SidebarSegmentPicker`) tops the sidebar, `Store.sidebarSegment` (`SidebarSegment`, stored as `sidebarSegment` behind `persistsTabs`). Sessions is the list above (Needs Attention, Active, Pinned, groups, Snoozed, Done). Terminals holds the shell tabs (the same `TabItem` rows, with a New Terminal button). The filter field belongs to those two. A small orange dot sits beside Sessions while another segment is shown and a session needs you. `Store.activate` switches back (shell tabs to Terminals, everything else to Sessions), so a notification or a launcher hit is never hidden behind a list.

Issues and PRs show saved queries and a Repositories section (`ItemScopeList`): PRs have Review Requested, Your Pull Requests, Assigned to You and Mentioned, Issues have Assigned to You, Created by You and Mentioned, then up to 12 repositories Berth knows from sessions (`Store.knownRepositories`). Each row shows its open count and "N open · M closed". Counts come from one aliased `gh api graphql` call (`ItemList.countArguments`).

Selecting a query puts `ItemsCentre` over the centre (an overlay on `PanedSplit`, so every terminal stays mounted): a list card (search, Newest/Oldest/Recently updated/Most commented, Open and Closed with counts, Author and Label menus built from the loaded page) beside the native page (`ItemPageView`) of the opened row. The same host shows a PR or issue revealed with no Review session, replacing the "Enable Review" alert and the launcher detour (`Store.showItem`). Rows are value structs (`ItemRow`, a small harness glyph only when a session names the item, resolved once per page by `Store.linkedAgents`), the list is a `List`, ↑ and ↓ move the cursor, Return opens it, a click opens it.

Data (`ItemListsModel`, BerthCore `ItemList`): one search request per page of 50 (`list`, plus `open` and `closed` counts in the same query), `after` cursor for the next page when the last row appears, nothing on the main thread. `ItemListCache` keeps pages and counts in `item-lists.json` next to `repo-status.json`: a stored page shows at once and is refetched when older than 2 minutes, on segment open and every 5 minutes while an item segment is shown; entries older than 7 days are pruned. Snapshots use fixtures and never run `gh`.

Remote and the iOS app still list sessions only. The new lists need a `RemoteProtocol` request for the saved queries and one list page (`ItemListScope`, `ListedItem` are already Codable and Sendable), built in a later layer.
