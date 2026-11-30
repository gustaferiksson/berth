# Browser extensions

Opt-in (`browserExtensionsEnabled`, Settings > Browser > Extensions). Berth uses WebKit's web extension API (`WKWebExtension`, `WKWebExtensionContext`, `WKWebExtensionController`, macOS 15.4+).

## Pieces

- `BrowserExtensions` (`Sources/BrowserExtensions.swift`) owns the one controller. `BrowserModel.configuration()` assigns it to every tab's web view configuration. The controller is persistent (data under Application Support) only when `persistsTabs` allows, otherwise non-persistent.
- Sources: an unpacked folder, a zip or a Chrome `.crx` (`WKWebExtension(resourceBaseURL:)`) and Safari web extension `.appex` bundles found in `/Applications/*.app/Contents/PlugIns` (`WKWebExtension(appExtensionBundle:)`).
- `BrowserExtensionTabs.swift`: `BrowserTab` is a `WKWebExtensionTab`, one `BrowserExtensionWindow` per session key is a `WKWebExtensionWindow`. `updateWindows` diffs tab positions and active tabs after every `BrowserModel` change and reports open, close, move, select and activate to the controller. Tab URL, title, loading and pinned changes go through `change(_:for:)`.
- `BrowserExtensionDelegate.swift`: new tab and window (both map to a tab in the focused session), options page (a tab), action popup (the action's `NSPopover` anchored to the header button), native messaging (see below).
- `BrowserExtensionPermissions.swift`: a native alert for permissions, URLs and match patterns. Grants are saved and restored on load.
- `BrowserExtensionToolbar.swift`: one header button per loaded action with icon and badge, a menu beyond three.

## Native messaging

- Safari `.appex` extensions: WebKit routes `sendNativeMessage` and `connectNative` to the app extension's own handler when the controller delegate does not implement the two methods. `BrowserExtensions.responds(to:)` therefore reports them only while a folder or zip extension is loaded (WebKit asks on every call). With a folder or zip extension loaded, Safari extensions lose the default routing.
- Folder, zip and `.crx` extensions: `BrowserNativeMessaging.swift` finds `<name>.json` in `NativeMessagingHosts` under Berth's Application Support folder, then Chrome, Chromium, Brave, Edge, Arc, Vivaldi and Mozilla (user directories), then `/Library/Google/Chrome` and `/Library/Application Support/Chromium`, and speaks the Chrome protocol (native-endian UInt32 length, JSON, over stdin and stdout; the origin `chrome-extension://<id>/` is the only argument, as Chrome passes it on macOS). Host stderr is kept (last 2000 bytes) and shown in the error line. A one-time message launches the host, sends and waits for one reply. `connectNative` keeps the process until either side disconnects.
- A host that exits before replying sets the extension's error line in Settings. For 1Password hosts it adds "Add Berth in 1Password, Settings, Browser, then restart Berth."

## Chrome extension IDs

- `ChromeExtension` (BerthCore) reads a CRX2 or CRX3 file, takes the public key whose SHA-256 prefix equals the header's signed `crx_id` (CRX3 headers carry several keys, so the first is wrong), and maps the first 32 hex digits to a-p. The package is the zip after the header, saved under `extension-packages/<id>.zip` in Berth's Application Support folder and loaded as a zip. A folder with a manifest `key` gets the same ID.
- The ID is stored as `BrowserExtensionEntry.chromeID`. Native hosts get `chrome-extension://<id>/` and are refused unless `allowed_origins` lists it. Extensions without an ID keep the random per-install origin and no check.
- 1Password: the Chrome extension (ID `aeblfdkhhhdcdjpifhhbdiojplfjncoa`, listed in the host's `allowed_origins`) now starts and calls the host with its real origin. The host answers `BrowserVerificationFailed` / `UnknownBrowser` and exits 1 until Berth is added under 1Password Settings, Browser, Add Browser (Berth must be in Applications and code signed), then Berth restarts.

## Chrome compatibility shims

- `Resources/chrome-shims.js` defines what WebKit lacks and never overrides what it has: `notifications`, `privacy`, `management`, `storage.managed` and `webNavigation.onCreatedNavigationTarget`. `chrome` and `browser` both get them.
- Extension pages (popup, options) get the script as a document-start user script on the controller's web view configuration. Service workers cannot take user scripts, so `BrowserExtensionShims.stage` loads a staged copy (`Caches/<bundle id>/extension-staging/<entry id>`, rebuilt on every load, removed on unload): the script is added and the manifest's `service_worker` points to a wrapper that imports it first (module workers) or calls `importScripts` (classic), `background.scripts` gets it prepended. The user's folder and the stored package stay untouched. Safari `.appex` extensions are not staged.
- WebKit rebuilds a namespace such as `chrome.webNavigation` shortly after the worker starts, which drops added members, so `storage` and `webNavigation` are extended through an accessor on `chrome` that wraps whatever WebKit assigns.
- `notifications.create` posts through `sendNativeMessage` to the reserved name `dev.gustaf.berth.notifications`, which the delegate answers with a user notification (needs the `nativeMessaging` permission, otherwise nothing is shown). `onClicked` and `onClosed` never fire. `privacy` settings read `false`, `not_controllable` and refuse writes; `management` knows only the extension itself; `webNavigation.onCreatedNavigationTarget` never fires.

## What WebKit supplies

Content scripts, action popups, storage, scripting, tabs, webNavigation, alarms, commands and declarativeNetRequest run inside WebKit. Berth supplies the tab and window model, popup presentation, permission prompts and the extension list.

## Limits

- File URLs report no access status, so content scripts do not run on `file:` pages.
- declarativeNetRequest rulesets compile asynchronously. uBlock Origin Lite blocked a request only after about 25 s in the offscreen snapshot.
- Content script console output is not part of the tab's captured console.
- There are no private windows and no separate extension windows.
