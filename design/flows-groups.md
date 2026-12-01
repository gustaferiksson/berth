# Grouping, custom groups and new sessions: flows

Approved: sheets 7 (G1, G2, G4, G5, G6, L1), 8 (C1, C2, C3) and 9 (N1, N4, N5).

## Model

- A custom group is a name plus folder rules (`path`, `includeSubfolders`). Groups are
  ordered; order is priority. A session goes to the first custom group whose rule matches
  its folder (the resolved session folder, so `/cd` moves it), otherwise to the mode's
  automatic group.
- Sidebar order, one list with no collapsible section headers in the default Activity view: terminals and
  starting Claude tabs as plain rows, sessions and tasks that need you (a pin or group makes no difference),
  pinned sessions (marked by a pin glyph on the row), then the groups, then the summary rows Snoozed and Done.
  Each custom group (shown even when empty) keeps a slot, its index among all groups, clamped to the end
  when there are fewer groups; the mode's groups fill the other slots by recency. A group saved without a slot
  sits right after the custom group before it, so new groups land under the last one.
- Modes: Activity (the default; one newest-first group `flat`, 15 rows before Show More) and
  Repository (one group per git root; worktrees and subfolders merge into it, 5 rows before Show More).
- There is no Active section: live sessions stay in their group by recency and show their status dot. Reorders
  wait for the pointer to leave the sidebar.
- Headers exist only where a group needs a name or an action: custom groups and Repository's repositories. They
  are plain titles (no chevron, no count) that keep + on hover, the context menu and drag. Activity's list has none until a custom group exists, then it gets a Recent title so its rows don't read as the group above.
- Snoozed and Done are summary rows at the bottom ("Snoozed 3", "Done 43" and a chevron) that open the list in place
  (`snoozedExpanded`, `archivedExpanded`). Tasks stay the one expandable row.
- The extra row line shows the repository on every row (Settings > Sidebar, Extra row lines).
- Custom groups and the mode persist in UserDefaults; snapshots never write them. Custom groups
  cannot be turned off.
- Stored layout from before Activity and Repository (`SidebarLayoutMigration`, once, behind `sidebarLayoutVersion`):
  `project` and `repository` become Repository, `recent`, `flat` and unset become Activity; a `showsCustomGroups`
  of false collapses every custom group, then the key goes; `showsTriage` is deleted; `recent:*` and `task:*`
  entries leave `collapsedGroups`. Groups no longer collapse, so nothing reads `collapsedGroups` and its entries are ignored.

## Entry points

| Entry point | Pointer | Keyboard | Result |
|---|---|---|---|
| Switch mode | View ▸ Group By, palette | ⌃⌘1 (Activity), ⌃⌘2 (Repository), View ▸ Group By | Regroups at once; collapse state per group id |
| New Group… | File menu, palette, C2 ▸ Add to Group ▸ New Group from X… | menu bar | C3 sheet (empty, or prefilled with X's folder) |
| Edit Group… | Custom header context menu | none | C3 sheet for that group |
| Rename | Custom header context menu | ↩ commits, esc cancels | Inline field in the header |
| Move to a position | Drag a custom header onto another header (drops above it) or below the last group | none | Stores every custom group's slot; priority follows the new order |
| Move Up / Move Down | Custom header context menu (hidden at the ends of the sidebar) | none | Moves one position among all groups, same as a drag |
| Delete Group… | Custom header menu, C3 sheet | confirmation default is Cancel | Group removed; its sessions fall back to the mode; transcripts untouched |
| Add to Group ▸ | Project or repository header context menu | none | Adds that folder as a rule (no subfolders) |
| Copy Path, Reveal in Finder | Project or repository header context menu | none | Pasteboard, Finder |
| + on a header | Project, repository, single non-recursive custom group | none | Starts claude in that folder |
| + on a multi-folder custom group | Menu "Start in": known folders under its rules (recent first), Other Folder in X… | none | Starts claude there, or folder picker rooted at X |
| New Session in ▸ | Custom header context menu | none | Same items as the multi-folder + |
| New Session… | File menu | ⌘N | N1 launcher over the terminal area |
| Launcher | Click a row | type to filter, ↑↓ move, ↩ start, ⌘O Browse…, esc close | Starts claude in the folder |

## Launcher (N1)

- Empty query: the current folder (focused shell's or selected session's) first, then
  every known session folder, most recent first, with session count and age.
- Typing: fuzzy match on name, then path. A query that is an existing directory path
  (`/…` or `~/…`) is offered first even if no session ever ran there.
- Folders that no longer exist are left out. Clicking outside or esc closes and returns
  focus to the terminal.
- The prompt never touches a shell string: it reaches `claude` through an environment
  variable after `--`.

## Edge states

- No sessions and no groups: the existing "No Claude Sessions" placeholder; ⌘N still works.
- Custom group matching nothing: header with 0 and no rows; its + offers Other Folder in X….
- Custom group with no rules: cannot be saved (Save disabled).
- Folder deleted: its sessions still list; starting or resuming there shows a "Folder Not
  Found" alert instead of launching claude in the wrong place; launcher and Start in
  menus omit it.
- Session matching two custom groups: the higher group wins; the sheet preview counts
  only sessions this group would actually get.
- Done sessions (archived internally): archived first, so no custom group or mode shows them; Done stays
  at the bottom in every mode.
- Activity has the single group `flat`, titled Recent, without +.
- Not a git repo (Repository mode): the folder is its own root.
- Without `gh`: no PR tags.

## Implementation notes

Moved from CLAUDE.md.

### Archive (shown as Done)

A session stays archived while its last conversational record is no newer than its archive time; newer activity unarchives it, and ids without a listed transcript are pruned (`SessionArchive.split`, applied after the first scan). Marking an open session as done closes its tab and unpins it; the Done section (bottom, collapsed by default, `archivedExpanded`) resumes and unarchives on click.

### Pins

Pins: `pinnedSessions` (ordered ids) feeds a Pinned section (id `pinned`) above the groups; `SessionPins.split` takes pinned active sessions out of grouping and prunes unknown ids after the first scan. Pin / Unpin in the row menu; drag reorders (`PinDrag`, UTType `dev.gustaf.berth.pin`, `SessionPins.moving`).

### Grouping

Grouping (`design/flows-groups.md`): sidebar order in every mode is terminals, needs you, Pinned, the groups, then the Snoozed and Done summary rows. Custom groups (name + folder rules, path and subfolders; first match wins) sit among the mode's groups (Activity, `GroupingMode.flat`, is one newest-first group `flat`; Repository by git root) at `CustomGroup.slot` (`SessionGrouping.place`, top when unset); dragging a header (UTType `dev.gustaf.berth.group`) or Move Up/Down writes every custom group's slot (`SessionGrouping.moving`).

Archive and pins run before grouping. Unread is the blue dot and bold title on the row, not a section. Mark as Done is `Store.archive` (row menu, E in the sidebar list, multi-selection, palette). Snooze (`Store.snooze`, `SessionSnooze`, `snoozedSessions` behind `persistsTabs`, pruned after the first scan) hides a session behind the Snoozed summary row above Done, keeps its tab, unpins it, and wakes it as unread when its time passes or it enters waiting.

A group shows 5 sessions (15 for the flat group), then "Show N More" / "Show Less" (in-memory). Repository roots: walk up to `.git`; a `.git` file's `gitdir:` → `commondir` → its parent, resolved once per folder in the scan task and cached. Group ids: the git root path for Repository, `custom:<uuid>`, `flat`. Open Claude tabs without a transcript yet show with the terminals at the top.

### Needs you

`SessionGrouping.needingYou` (`Store.sidebarSources`, `SidebarLayout.attention`, id `Sidebar.attentionID` for Remote) floats every standalone session whose live status is waiting, and every task holding a waiting member, to the top of the list under the terminals, newest prompt first (a task by its newest waiting member). There is no header: the orange status dot already marks them. A failing PR never qualifies (the red mark stays on the PR tag and the hover card). Pinned sessions qualify too and leave the pinned block, and the rows leave the groups, so a row never appears twice. A floated task opens by itself (it holds a session that needs you). Mark as Done (menu, E) archives a session and removes it. Unread never qualifies, so selecting a row never moves it.

Terminals and starting Claude tabs (`SidebarLayout.tabIDs`) lead the list and follow in `Store.sidebarOrderedTabs` (⌘1-9, ⌃⇥) before the needs-you rows, pinned and the groups. A group shows at least 5 sessions (15 for the flat group) and every one up to the last that isn't idle or is the selected session (`SidebarLayout.Group.visibleLimit`), the rest behind Show N More. Terminal rows show their folder as a tooltip. A passed checks mark is hidden on the row's PR tag (failed and running stay; the hover card and Review show all).

### Unread and flags

Unread and flags (`Store.isUnread`, row menu, Flag / Unflag Current Session in the palette): a session is unread while `lastActivity` is newer than its `seenAt`, shown as a blue (palette 4) dot in the status slot, never while working or needs-you, nor for the selected tab while Berth is active. Deselecting a tab or Berth resigning active stamps it seen; ids first seen by a scan are seeded as seen now, so launch marks nothing unread. Flags are a set of ids (red palette 1 `flag.fill` left of the row time), kept through archive, pruned when the transcript is gone.
