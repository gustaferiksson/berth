# Grouping, custom groups and new sessions: flows

Approved: sheets 7 (G1, G2, G4, G5, G6, L1), 8 (C1, C2, C3) and 9 (N1, N4, N5).

## Model

- Custom groups are available in Activity and Repository; Activity calls them projects and never makes one by
  itself. A custom group is a name plus
  folder rules (`path`, `includeSubfolders`). Groups are
  ordered; order is priority. A session goes to the first custom group whose rule matches
  its folder (the resolved session folder, so `/cd` moves it), otherwise to the mode's
  automatic group.
- Sidebar order: each custom group (shown even when empty) keeps a slot, its index among
  all groups, clamped to the end when there are fewer groups; the mode's groups fill the
  other slots by recency, then Done. A group saved without a slot sits right after
  the custom group before it, so new groups land under the last one. Activity ignores slots: its custom groups
  come first, in stored order, above the day buckets.
- In the optional Tasks mode, tasks and loose sessions share one headerless list, newest `lastPrompt`
  first, using each task's newest member. Open Claude tabs without a transcript appear in the list too.
  Live sessions stay in place unless they are waiting, in which case they move to Needs Attention,
  including sessions in tasks. The Active section is hidden. The list shows 40 entries before Show More,
  counting each task or loose session as one entry.
- Activity is the default. Each custom group is a project section (a folder symbol before the name, the count
  always shown, 5 rows before Show More); every other session, in a git repository or not, falls into Today,
  This Week and Older by `lastPrompt` below them, newest first, with 15 rows each before Show More.
  Repository uses one group per git root, merging worktrees and subfolders, and gives a folder outside any
  repository its own group, with 5 rows before Show More.
- Activity and Repository put live sessions and open Claude tabs without a transcript in Active,
  between Needs Attention and Pinned. A task with a live member sits in Active.
  Reorders wait for the pointer to leave the sidebar.
- History rows (the custom group, repository and day sections, Snoozed and Done) are one-line 28 pt rows with the title in
  primary colour; Settings > Sidebar > Second Line (`SidebarSecondLine`) adds a second line with any mix of project, branch
  and last activity, which makes them 47 pt.
- Activity and Tasks use 47 pt session rows in Active, Needs Attention, Pinned and the Tasks list.
  The title comes first. The second line shows the folder or differing details; any row PR is a glyph on the first line.
  Terminal, open-tab and Repository session rows use the same two lines as task rows (a Repository row's second line: repository, branch unless main, last activity).
- Custom groups and the mode persist in UserDefaults. Snapshots never write them.
- Sidebar layout version 3 switches stored Tasks to Activity once when upgrading from version 2.
  Upgrades from before version 1 still remove `showsCustomGroups` and `showsTriage`, clear obsolete
  collapse entries, and collapse custom groups if they were previously hidden.

## Entry points

| Entry point | Pointer | Keyboard | Result |
|---|---|---|---|
| Switch mode | View ▸ Group By, palette | ⌃⌘1 (Tasks), ⌃⌘2 (Activity), ⌃⌘3 (Repository) | Regroups at once |
| New Group… | File menu, palette, C2 ▸ Add to Group ▸ New Group from X… | menu bar | C3 sheet (empty, or prefilled with X's folder) |
| Edit Group… | Custom header context menu | none | C3 sheet for that group |
| Rename | Custom header context menu | ↩ commits, esc cancels | Inline field in the header |
| Move to a position | Drag a custom header onto another header (drops above it) or below the last group | none | Stores every custom group's slot; priority follows the new order |
| Move Up / Move Down | Custom header context menu (hidden at the ends of the sidebar) | none | Moves one position among all groups, same as a drag |
| Delete Group… | Custom header menu, C3 sheet | confirmation default is Cancel | Group removed; its sessions fall back to the mode; transcripts untouched |
| Add to Group ▸ | Repository header context menu | none | Adds that folder as a rule (no subfolders) |
| Copy Path, Reveal in Finder | Repository header context menu | none | Pasteboard, Finder |
| + on a header | Repository, single non-recursive custom group | none | Starts claude in that folder |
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

- No sessions and no groups: the existing "No Sessions" placeholder; ⌘N still works.
- Custom group matching nothing: header with 0 and no rows; its + offers Other Folder in X….
- Custom group with no rules: cannot be saved (Save disabled).
- Folder deleted: its sessions still list; starting or resuming there shows a "Folder Not
  Found" alert instead of launching claude in the wrong place; launcher and Start in
  menus omit it.
- Session matching two custom groups: the higher group wins; the sheet preview counts
  only sessions this group would actually get.
- Done sessions (archived internally): archived first, so no custom group or mode shows them; Done stays
  at the bottom in every mode.
- Activity's day buckets (empty ones are hidden) have no +; its custom groups keep theirs.
- Not a git repo (Repository mode): the folder is its own root.
- Without `gh`: no PR tags.

## Implementation notes

Moved from CLAUDE.md.

### Archive (shown as Done)

A session stays archived while its last conversational record is no newer than its archive time; newer activity unarchives it, and ids without a listed transcript are pruned (`SessionArchive.split`, applied after the first scan). Marking an open session as done closes its tab and unpins it; the Done section (bottom, collapsed by default, `archivedExpanded`) resumes and unarchives on click.

### Pins

Pins: `pinnedSessions` (ordered ids) feeds a Pinned section (id `pinned`) above the groups; `SessionPins.split` takes pinned active sessions out of grouping and prunes unknown ids after the first scan. Pin / Unpin in the row menu; drag reorders (`PinDrag`, UTType `dev.gustaf.berth.pin`, `SessionPins.moving`).

### Grouping

Sidebar order is Terminals, Needs Attention, Active (Activity and Repository), Pinned, the groups, Snoozed, Done. Activity (`GroupingMode.flat`) is the default. Tasks mode uses one group with id `tasks`. `SessionTask.taskEntries` mixes tasks and loose sessions by recency, and driven task members follow their parent. The Group By shortcuts follow `GroupingMode.allCases` (Tasks, Activity, Repository).

Custom groups sit among the Repository groups at `CustomGroup.slot` (`SessionGrouping.place`); in Activity they precede the day buckets in stored order, and Move Down stops at the last one. The first matching folder rule wins. Dragging a header (UTType `dev.gustaf.berth.group`) or using Move Up/Down writes every custom group's slot (`SessionGrouping.moving`).

Archive and pins run before grouping. Unread is the blue badge and bold title on the row, not a section. Mark as Done is `Store.archive` (row menu, E in the sidebar list, multi-selection, palette). Snooze (`Store.snooze`, `SessionSnooze`, `snoozedSessions` behind `persistsTabs`, pruned after the first scan) hides a session into a collapsed Snoozed section above Archived, keeps its tab, unpins it, and wakes it as unread when its time passes or it enters waiting.

Activity sorts a session into the first custom group that matches its folder, otherwise into a day bucket, and Yesterday folds into This Week (`SessionGrouping.kind`). Activity day groups show 15 entries before Show More. Repository and custom groups show 5. The Tasks list shows 40 entries before Show More. Repository roots are resolved from `.git` once per folder in the scan task and cached. Section ids include the git root path, `custom:<uuid>`, `recent:<bucket>`, and `active`. Sections start expanded and `collapsedGroups` lists the collapsed ones.

In Activity and Repository, `Store.sidebarActive` takes live sessions out of Pinned and the groups, and includes open Claude tabs without a transcript. Active counts in Collapse/Expand All and in the ⌘1–9 / ⌃⇥ order. In Tasks, `Store.sidebarActive` is nil and `Store.sidebarGroups` carries the tabs without transcripts.

### Needs Attention

Needs Attention (`SidebarLayout.attentionIDs`, id `Sidebar.attentionID`) sits below Terminals and shows waiting sessions newest first. In Tasks it includes waiting task members. They leave the task's displayed members, while the full task still determines recency, heading repositories and shared PRs. Tasks with no remaining members are hidden. In Activity and Repository, waiting task members stay under their task. Standalone waiting sessions leave Pinned, Active and the groups. Mark as Done (menu, E) archives the session and removes it from Needs Attention. The header uses `theme.needsYou`.

It counts in Collapse/Expand All and follows the terminals in `Store.sidebarOrderedTabs` (⌘1-9, ⌃⇥). Active shows at least 5 sessions and every one up to the last that isn't idle or has an open tab (`SidebarLayout.Group.visibleLimit`), the rest behind Show N More; a group left empty by Needs Attention is dropped. Terminal rows show their folder as a tooltip. A passed checks mark is hidden on the row's PR tag (failed and running stay; the hover card and Review show all).

### Unread and flags

Unread and flags (`Store.isUnread`, row menu, Flag / Unflag Current Session in the palette): a session is unread while `lastOutput` is newer than its `seenAt`. `lastOutput` is the last agent output (Claude's last non-sidechain assistant record, Codex's last agent message, agy's last planner response or turn-ending step), so compaction, summaries, titles and file snapshots never mark a session unread. Unread shows as a blue (palette 4) badge on the status avatar, never while working or needs-you, nor for the selected tab while Berth is active. Deselecting a tab or Berth resigning active stamps it seen; ids first seen by a scan are seeded as seen now, so launch marks nothing unread. Flags are a set of ids (red palette 1 `flag.fill` left of the row time), kept through archive, pruned when the transcript is gone.
