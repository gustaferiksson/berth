# Simulator pane

An opt-in pane (`simulatorEnabled`, Settings > Simulator, off by default) that shows an iOS simulator beside the session, and `berth sim` commands that let the agent boot it, look at it and drive it. Needs Xcode (`xcrun simctl`); AXe (`brew install axe`) adds the live view and all input. Measured on iPhone 17, iOS 27.x, Xcode 27.2, Apple silicon.

## What shipped

- Pane: `SimulatorPane` and `SimulatorSidebar` (device list, New Device, Boot, Shut Down) in the pane switcher (⇧⌘I), driven by `SimulatorModel` (one per `Store`). Pane modes are in docs/adr/0010.
- Agent path: `berth sim *` goes CLI, control socket, `ControlService.handle`, then `ControlServiceSimulator`. `BrowserAccess(subject: .simulator)` asks once per Claude session (setting `agentSimulatorControl`, separate from the browser's).
- Every command acts on the caller's session device only. The caller is the Claude tab or a terminal it opened, as for `berth browser`.
- Spawns use argument arrays and only udids that came from `simctl list`. `SimctlRunner` runs them off the main thread with a 30 s timeout; `AxeRunner` runs AXe.
- BerthCore holds the pure parts: `SimulatorCatalog` (device list, runtime and device type pair), `SimulatorOwnership`, `SimulatorInput` and `AXeCommand`, `SimulatorScreen.deviceTap`, `MJPEGFrames`, `AXeOutline`.

## Ownership policy

- An agent can boot a device only if Berth created it or the user picked it in the pane. `berth sim boot <name|udid>` resolves the name against simctl's list and refuses anything else, listing the devices it may use.
- `berth sim boot` without an argument boots the session's device, or creates "Berth <session>" (newest iOS runtime with an iPhone) when it has none.
- `shutdown` acts on the session's device. `delete` only on one Berth created for this session, after shutting it down. Nothing acts on "all".
- Berth records which devices it booted (they were Shutdown before). On quit it shuts those down, never deletes them.

## Running cap

Maximum running simulators in Settings > Simulator defaults to 2 and accepts 1 through 6. Every booted CoreSimulator device on the Mac counts. Each booted iPhone simulator holds about 2.2 GB (phys_footprint summed with `footprint` over the device's launchd_sim process tree, 202 processes, a few seconds after boot at the home screen; summed RSS reads 24 GB because the shared dyld cache is counted per process). The default of 2 therefore protects about 4.5 GB.

The pane, sidebar and `berth sim boot` check the cap before booting. The agent also checks before creating a device for boot. At the cap, the pane can offer to shut down the oldest device Berth booted that is still running. Raw `simctl` and other tools boot devices outside Berth and can exceed the cap.

Ownership is kept in memory for the current launch. Devices Berth booted in an earlier launch show as Started outside Berth. New Device creates a Shutdown device that holds no running simulator memory, so the cap applies when a device boots.

## AXe findings

- No reusable input session: `axe batch --stdin` reads to EOF. Each tap, type or swipe is one process, so `AxeRunner` runs one per device at a time, in order.
- Cold start: the first call takes 12 to 14 s, later calls 0.5 to 4.6 s. Right after boot or a cold start AXe can fail with "Timed out creating the simulator remote automation session"; `AxeRunner` retries once after 3 s.
- `stream-video`, `describe-ui` and taps work at the same time on one device.
- `describe-ui` returns the accessibility tree with frames in points; the root frame is the screen size (402x874 on this device), which maps pane clicks to device points. `berth sim snapshot` renders it as a flat outline with tap points, capped at 400 lines.
- Text goes through `axe type --stdin`, so a leading dash is never an option. Printable ASCII and newlines only. Settings' search field capitalised the first letter of typed text.
- `stream-video --format mjpeg --fps 10 --scale 0.5` delivers frames whose bytes repeat when the screen is idle. Measured over about 6 s while driving Settings: 125 to 198 frames received, 78 to 87 unique.

## Live view and fallback

- `SimulatorStream` runs one `stream-video` process per device and only while the Simulator pane is shown for that session, the device is Booted, AXe is present and the window is visible. Booting never starts it; the pane attaches once the device is booted.
- Frames pass through `MJPEGFrames`, a frame equal to the previous one is dropped, the rest decode off the main thread with ImageIO and reach `SimulatorFrameSink`, which sets the layer contents.
- It stops (SIGTERM, SIGKILL after 1 s) when the task is cancelled: pane hidden, window occluded, session switched, tab closed, device shut down or deleted. Quit stops it too.
- If the process exits, or no frame arrives for 15 s, the pane tries once more after 10 s, then falls back to a `simctl io screenshot` every 2 s and shows a one-line note. Without AXe the pane uses the same loop and a banner explains why input is off.
- Pointer input: a click taps and a drag swipes, at most one input in flight (extra clicks are dropped). The screen size comes from `describe-ui`, fetched once per booted device.

## Scale

Fit is the default. It sizes the screen and optional bezel to the pane. Point Accurate uses one Mac point per device point, with device points calculated by dividing device pixels by the display scale. Pixel Accurate divides device pixels by the Mac backing scale, giving one Mac backing pixel per device pixel. Physical Size divides device pixels by the device `hdpi` to get inches and multiplies by the Mac display's points per inch.

Device pixel dimensions, scale and `hdpi` come from the integrated display in `capabilities.plist` that matches the frame aspect. When the profile is unavailable, Point Accurate uses the point size from `describe-ui` with the frame's aspect and orientation. The Mac points per inch come from the window's `NSScreen` backing pixel width divided by its backing scale and the width in inches from `CGDisplayScreenSize`. A missing physical display size uses 110 points per inch. If the selected mode lacks the device measurements it needs, the pane uses Fit and the Scale control's help explains the fallback.

The three explicit sizes center the screen and bezel on each axis with room to spare and scroll on either axis that overflows. The mouse handler measures the screen view's own bounds at every scale and maps them to device points. The AXe stream restarts on a scale change. It requests `--scale 0.5` in Fit and `--scale 1` in the other modes. Pixel Accurate shows AXe's capture at full resolution up to what AXe delivers.

The header menu, View menu and palette offer all four modes. Physical Size uses ⌘1, Point Accurate ⌘2, Pixel Accurate ⌘3 and Fit ⌘4. The shortcuts are from memory of Simulator.app's Window menu. Simulator.app is absent from this Xcode install, so the menu was unavailable for verification. The key monitor handles these chords only when the Simulator pane is shown and its hosting view contains the first responder. The Browser retains its own pane-focused shortcuts, and ⌘1 through ⌘9 select session tabs elsewhere.

## Device frame

- `Store.showsDeviceFrame` (stored `simulatorShowsDeviceFrame` behind the `persistsTabs` gate, default on), toggled by the pane header button, View > Show Device Frame and the palette (`AppAction.toggleDeviceFrame`). Off is the plain rounded screen. No animation on toggle.
- The art is never bundled. `SimulatorModel.loadChrome` finds the device type's `bundlePath` from `simctl list devicetypes --json`, and `DeviceChromeLoader` (off the main thread) reads that bundle's `profile.plist` and `capabilities.plist`. Each integrated display in `capabilities.plist` names a `chromeIdentifier` and a `framebufferMaskIdentifier` (a PDF in the same Resources folder). The chrome bundle `<last identifier part>.devicechrome` is searched under `xcode-select -p`/Platforms/*/Library/Developer/DeviceKit/Chrome, then /Library/Developer/DeviceKit/Chrome (where Xcode 27.2 keeps them).
- `chrome.json` gives the bezel thickness (`images.sizing`). With a `composite` PDF (iPhones) the screen is the composite inset by the sizing. Without one (iPads) the bezel is nine-patched from the edge and corner PDFs around the display's point size. The body, mask and hardware buttons are rasterised once per device type. Buttons draw either behind the body or above the masked screen. `DeviceChromeLayout` in BerthCore holds the inset and fit math.
- A frame picks its display by aspect ratio (`DeviceDisplayProfile.matches`), which is how the iPhone Duo's two screens get different bezels. A rotated frame matches none and gets the drawn fallback.
- When chrome or profile art is unavailable, a drawn black rounded body surrounds the screen. The screen uses the display mask when available and a corner radius of 12% of the width otherwise. The screen capture carries the Dynamic Island as black pixels in the AXe stream and through `--mask=black` in the `simctl` fallback.

## Hardware controls

On a booted device, the frame's power button toggles the lock screen through `axe button lock`. Home works on frames that include it. Supported buttons use the chrome's rollover offsets and pressed artwork. AXe holds a button for the measured duration when the press exceeds half a second.

Volume, mute and action are drawn with AXe input disabled. On iOS 27.2, AXe's `side-button` produced no visible response. `axe key` sends only keyboard-page codes 0 through 255. Codes 128 and 129 produced no volume HUD, and the chrome inputs use other HID pages.

`SimulatorModel.input` is the replaceable `SimulatorInputBackend` for device-point touch phases, HID buttons and keys. A native helper plugs in at that interface. The AXe implementation turns touches into taps or swipes, queues button commands on the same per-device runner and leaves keys unsupported. Siri uses AXe's named `siri` button directly.

Home (⇧⌘H), Lock (⌘L), Siri, Save Screenshot (⌘S) and Toggle Appearance are in View > Simulator, the header's Device menu and the command palette. The shortcuts are from memory of Simulator.app, which is absent from this Xcode install. The key monitor routes the shortcuts when the Simulator pane has focus, so ⌘L still opens the Browser location field and ⌘S still saves edits in other panes. Toggle Appearance switches between Light and Dark. Screenshots use a black mask and save to `~/Desktop` as `Simulator Screenshot - <device name> - <yyyy-MM-dd> at <HH.mm.ss>.png`. Neither `simctl` nor AXe exposes a rotation command.

## iPhone Duo

- Xcode 27.2 ships an "iPhone Duo" device type (iPhone19,4, its own runtime `iOS-27-2-iPhone19-4`) with two integrated displays in `capabilities.plist`: screen 1 "primary" (1398x2034, chrome phone15) and screen 3 "primary-1" (2007x2853, native rotation 270, chrome phone14), plus TV out, CarPlay and a resizable scene (`com.apple.CoreSimulator.display.resizableScene`).
- `simctl io <udid> enumerate` lists both. `simctl io <udid> screenshot|recordVideo --display=primary|primary-1` captures either, and `simctl io <udid> screenConfig --display=<name|id> power on|off` accepted the power command for each screen; with screen 1 off, a screenshot without `--display` defaulted to screen 3. There is no fold, posture or hinge verb in `simctl` or its `io` help.
- After `screenConfig --display=primary power off`, a screenshot of screen 1 failed with "Timeout waiting for screen surfaces" while screen 3 still captured, so the power command reaches the display, but it is a screen power switch, not a fold or posture event the guest sees as one.
- Not verified: on two fresh devices of this type (iOS 27.2, 24B91016s) `bootstatus` ended with "Data Migration Failed" and every frame was black, so what the guest does when a screen powers down, and whether AXe follows the powered screen, is unknown. Simulator.app is not present in this Xcode install, so no menu was inspected. No `berth sim` command was added for this.

## Quit

`SimulatorModel.shutDownBootedByBerth` runs from `applicationWillTerminate` before `ProcessAncestry.hangUpDescendants` (which would kill the shutdown children), never in snapshot mode. It stops the stream and runs `xcrun simctl shutdown` for each Berth-booted device at once, waiting 4 s in total and killing stragglers. The simulator is not a Berth descendant, so the hang-up does not reach it (design/app-lifecycle.md).

## Rejected

- Polling `simctl io screenshot` alone: 1.4 to 7 s per frame, no input. Kept only as the fallback.
- Linking CoreSimulator or SimulatorKit in process: private, breaks per Xcode, and needs the `disable-library-validation` entitlement.
- Hosting Simulator.app's window (needs Screen Recording, steals focus) and Xcode's own embedding (not callable).
- A long-lived helper session (idb, a persistent AXe): AXe has none, and idb was not tried.

## Unknown

- Memory and CPU of a long live view; frame rate was not measured over minutes.
- Whether the stream survives the device sleeping or Simulator.app being open on the same device.
- AXe's licence, so Berth does not bundle it.
- Pinch, multi-touch, hardware keyboard routing and non-ASCII text.
- The pane's click mapping and live view were not exercised against a real device in an offscreen snapshot; the control probe covers the stream and every `berth sim` command.
