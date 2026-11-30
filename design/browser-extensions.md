# Browser extensions

Opt-in (`browserExtensionsEnabled`, Settings > Browser > Extensions). Berth uses WebKit's web extension API (`WKWebExtension`, `WKWebExtensionContext`, `WKWebExtensionController`, macOS 15.4+).

## Pieces

- `BrowserExtensions` (`Sources/BrowserExtensions.swift`) owns the one controller. `BrowserModel.configuration()` assigns it to every tab's web view configuration. The controller is persistent (data under Application Support) only when `persistsTabs` allows, otherwise non-persistent.
- Sources: an unpacked folder or a zip (`WKWebExtension(resourceBaseURL:)`) and Safari web extension `.appex` bundles found in `/Applications/*.app/Contents/PlugIns` (`WKWebExtension(appExtensionBundle:)`).
- `BrowserExtensionTabs.swift`: `BrowserTab` is a `WKWebExtensionTab`, one `BrowserExtensionWindow` per session key is a `WKWebExtensionWindow`. `updateWindows` diffs tab positions and active tabs after every `BrowserModel` change and reports open, close, move, select and activate to the controller. A placeholder window (empty key) stands in while no session has a window, so `windows.get`, `getLastFocused` and `getCurrent` resolve before the first tab opens or while the pane is hidden; `focusedWindow` falls back to the first window. Tab URL, title, loading and pinned changes go through `change(_:for:)`.
- `BrowserExtensionDelegate.swift`: new tab and window (both map to a tab in the focused session), options page (a tab), action popup (the action's `NSPopover` anchored to the header button), native messaging (see below).
- `BrowserExtensionPermissions.swift`: a native alert for permissions, URLs and match patterns. Grants are saved and restored on load.
- `BrowserExtensionToolbar.swift`: one header button per loaded action with icon and badge, a menu beyond three.

## Native messaging

- Safari `.appex` extensions: WebKit routes `sendNativeMessage` and `connectNative` to the app extension's own handler when the controller delegate does not implement the two methods. `BrowserExtensions.responds(to:)` therefore reports them only while a folder or zip extension is loaded (WebKit asks on every call). With a folder or zip extension loaded, Safari extensions lose the default routing.
- Folder and zip extensions: `BrowserNativeMessaging.swift` finds `<name>.json` in `NativeMessagingHosts` under Berth's Application Support folder, then Chrome, Chromium, Brave, Edge, Arc, Vivaldi and Mozilla, and speaks the Chrome protocol (native-endian UInt32 length, JSON, over stdin and stdout; the origin `chrome-extension://<id>/` is argument 1). `allowed_origins` is not checked. A one-time message launches the host, sends and waits for one reply. `connectNative` keeps the process until either side disconnects.
- A host that exits before replying sets the extension's error line in Settings. For 1Password hosts it adds "Add Berth in 1Password, Settings, Browser, then restart Berth."

## What WebKit supplies

Content scripts, action popups, storage, scripting, tabs, webNavigation, alarms, commands and declarativeNetRequest run inside WebKit. Berth supplies the tab and window model, popup presentation, permission prompts and the extension list.

## Limits

- File URLs report no access status, so content scripts do not run on `file:` pages.
- declarativeNetRequest rulesets compile asynchronously. uBlock Origin Lite blocked a request only after about 25 s in the offscreen snapshot.
- Content script console output is not part of the tab's captured console.
- There are no private windows and no separate extension windows.
