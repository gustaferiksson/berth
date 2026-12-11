# 0013 Document tabs use AppKit's private tab bar

Superseded by 0015.

## Context

Review's document tabs (files, diffs, commits, PR and issue pages, and now child agents) were a hand-built SwiftUI strip. The flow overhaul wants tabs that look native, "exactly those Ghostty uses". Those are `NSTabBar`, the private view AppKit builds for window tabs and Ghostty places in its titlebar. No public API shows that bar outside a window's tab group.

## Decision

`DocumentTabBar` is the one view the rest of the app uses: items, selection, select, close, move and a per-tab menu. Underneath it embeds a real `NSTabBar` and `NSTabBarItem` (`NativeTabBar.swift`), created from their class names, with a coordinator as the `NSTabBarDelegate` (13 required callbacks, tear-off and pinning refused, no add button because tabs only exist for things you open). Items are added one at a time, and only once the bar is in a window; a child's status dot is an accessory view.

AppKit can change this class between releases, so three guards keep a rename from taking the app down:

- `NativeTabBarSupport.isSupported` checks, once, that both classes exist, every selector Berth sends exists on them, the `NSTabBarDelegate` protocol exists and every method it requires is implemented by the coordinator. Anything missing selects the fallback.
- Every call into the bar runs through `BerthExceptionCatcher` (`ObjCExceptionCatcher.m`, the app target's only Objective-C, wired by `SWIFT_OBJC_BRIDGING_HEADER`), because Swift cannot catch an `NSException` and unwinding through Swift frames is undefined.
- A caught exception logs once (`tab-bar` category) and flips `DocumentTabBar` to `FallbackTabStrip`, a public-API SwiftUI strip with the same metrics (capsule track, selected capsule, hover close, separators that hide next to the selection, dot, drag to reorder). `-snapshotTabBarFallback YES` forces it in Debug.

The bar takes its appearance from the column's colour scheme (the column follows the terminal theme, not the system), and stays mounted while the shown document changes kind, so switching never rebuilds it.

## Rejected alternatives

- Only the SwiftUI strip: the cheap, safe option, but never exactly the Ghostty look, and it drifts with each macOS release.
- Real window tabs (`NSWindow.tabbingMode`) for document tabs: one window per document, and the tabs sit in the titlebar, not the document column.
- A titlebar accessory that borrows the window's tab bar like Ghostty: ties the tabs to the window tab group, while these tabs are per session.

## Known limits

- The bar is not made for a column: it has no italic for preview tabs (the tooltip says so, the Keep Tab menu item replaces double-click) and no icons (the offscreen capture placed them badly, Ghostty has none).
- A snapshot window is never key, so the native bar renders in its inactive tint offscreen; how it looks in a key window is unverified.
- The bar follows `ReviewModel.tabs` of the active repository's model, so a PR or child tab opened while another repository is active lives in that model's set.
