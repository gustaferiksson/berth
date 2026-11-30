# Browser extensions

Opt-in (`browserExtensionsEnabled`, Settings > Browser > Extensions). Berth uses WebKit's web extension API (`WKWebExtension`, `WKWebExtensionContext`, `WKWebExtensionController`, macOS 15.4+).

## Pieces

- `BrowserExtensions` (`Sources/BrowserExtensions.swift`) owns the one controller. `BrowserModel.configuration()` assigns it to every tab's web view configuration. The controller is persistent (data under Application Support) only when `persistsTabs` allows, otherwise non-persistent.
- Sources: an unpacked folder or a zip (`WKWebExtension(resourceBaseURL:)`) and Safari web extension `.appex` bundles found in `/Applications/*.app/Contents/PlugIns` (`WKWebExtension(appExtensionBundle:)`).
- `BrowserExtensionTabs.swift`: `BrowserTab` is a `WKWebExtensionTab`, one `BrowserExtensionWindow` per session key is a `WKWebExtensionWindow`. `updateWindows` diffs tab positions and active tabs after every `BrowserModel` change and reports open, close, move, select and activate to the controller. Tab URL, title, loading and pinned changes go through `change(_:for:)`.
- `BrowserExtensionDelegate.swift`: new tab and window (both map to a tab in the focused session), options page (a tab), action popup (the action's `NSPopover` anchored to the header button), native messaging (refused until it is implemented).
- `BrowserExtensionPermissions.swift`: a native alert for permissions, URLs and match patterns. Grants are saved and restored on load.
- `BrowserExtensionToolbar.swift`: one header button per loaded action with icon and badge, a menu beyond three.

## What WebKit supplies

Content scripts, action popups, storage, scripting, tabs, webNavigation, alarms, commands and declarativeNetRequest run inside WebKit. Berth supplies the tab and window model, popup presentation, permission prompts and the extension list.

## Limits

- File URLs report no access status, so content scripts do not run on `file:` pages.
- declarativeNetRequest rulesets compile asynchronously. uBlock Origin Lite blocked a request only after about 25 s in the offscreen snapshot.
- Content script console output is not part of the tab's captured console.
- There are no private windows and no separate extension windows.
