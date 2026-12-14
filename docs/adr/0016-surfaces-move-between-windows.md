# 0016 A tab's surface moves between windows

Amends 0002.

## Context

Double-clicking a session or terminal row opens it in its own floating window. 0002 keeps every surface mounted because a new `TerminalSurfaceView` starts a new shell; the separate window has to show the same shell, scrollback and Conversation, never a relaunch or a second copy.

## Decision

The tab moves; nothing is recreated. libghostty-spm keeps a surface in its `TerminalView` and frees it only when that view deallocates, and `viewDidMoveToWindow` keeps an existing surface, so reparenting the view keeps the shell.

- `Store.terminal` sets `makePlatformView` to return the tab's `attachedPlatformView` when it has one, so the representable in the new window adopts the existing view instead of building one.
- `SeparateWindow` (`SeparateWindows.swift`) holds that view strongly while it is between hierarchies: the main window drops the tab from `TerminalArea` before the separate window mounts it, and on close the window unmounts before `TerminalArea` mounts it again.
- `Store.separateWindows` (tab id to window) is the one record of which tabs are out. `TabPresentation`, `syncConversations`, unread, Needs Attention and idle unload treat a tab in a separate window as shown, so it keeps its Conversation model, counts as viewed and is never unloaded.
- Selection follows the key window: the separate window becoming key selects its tab (and Review, the find bar and every `AppAction` act on it), and the main window becoming key returns to the tab it showed before, unless its session column (Review, Files, Terminal) is open: then it keeps the moved session, so its Changes stay put while you click in them. When the moved tab is selected in the main window, the main window shows a placeholder with Show Window. Opening the launcher from the separate window brings the main window forward.
- Closing the window moves the tab back; it never closes the session. Closing the main window closes the separate windows the same way, and closing the tab unmounts and closes its window (the bridged toolbar would otherwise keep the window, and with it the view, alive).

## Rejected alternatives

- A second `TerminalSurfaceView` attached to the same pty: libghostty owns the pty per surface, so this means a second shell.
- Real window tabs (`NSWindow.tabbingMode`) around the main window: tabs share one window and one SwiftUI scene, so a tab cannot float or sit on another Space by itself.
- A SwiftUI `WindowGroup` per tab: the scene builds its own view tree, so the representable in it would still need the reuse above, and scene restoration would reopen windows behind `persistsTabs`'s back.

## Known limits

- Review's Changes panel stays in the main window rather than moving into the separate one.
- The snapshot probe moves the tab through `Store.openInSeparateWindow` and the `AppAction`; SwiftUI's List does not deliver synthetic double-clicks offscreen, so the double-click itself is checked by hand.
