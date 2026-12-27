# Simulator pane

An opt-in pane (`simulatorEnabled`, Settings > Simulator, off by default) that shows an iOS simulator beside the session, and `berth sim` commands that let the agent boot it, look at it and drive it. It needs Xcode (`xcrun simctl`). The bundled helper supplies the live view and pane input. AXe (`brew install axe`) handles agent input and provides a fallback for the pane. The AXe measurements below used an iPhone 17 on iOS 27.x with Xcode 27.2 on Apple silicon.

## What shipped

- Pane: `SimulatorPane` and `SimulatorSidebar` (device list, New Device, Boot, Shut Down) in the pane switcher (⇧⌘I), driven by `SimulatorModel` (one per `Store`). Pane modes are in design/flows-review.md.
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

- `SimulatorModel.showLive` starts the bundled `berth-simhelper` when the device is Booted and the pane and window are visible. Each device has at most one helper process. Changing sessions or devices, hiding the pane or window, shutting down the device, closing the tab or quitting stops the helper. Berth closes stdin, sends SIGTERM and uses SIGKILL after one second if needed. The helper exits on stdin EOF if Berth dies.
- `SimulatorHelperClient` looks up the helper's IOSurface over Mach when the helper reports `ready` or `surface`. `SimulatorFrameSink` assigns the IOSurface directly to the aspect-fit layer and reassigns it for damage at most once per display refresh. The view's display link pauses between updates. The ready notice supplies the screen size in points for input.
- If the helper exits or reports an error, the pane retries after one second. After the second failure it shows the reason and falls back to AXe when installed. Snapshot fixtures skip the helper. The dedicated latency probe in docs/SNAPSHOTS.md exercises the real helper with a window-less sink.
- The AXe path runs `stream-video` through `SimulatorStream`. It drops duplicate MJPEG frames and decodes the rest off the main thread into the same sink. If it exits or stalls for 15 seconds, Berth retries after 10 seconds, then switches to `simctl io screenshot` every two seconds. If both the helper and AXe are unavailable, the pane uses the screenshot loop and shows the AXe install banner.
- The `berth sim` control path, including `snapshot`, still uses AXe for accessibility and input.
- On a device with two screens the helper only shows the screen in use and AXe takes the input. See iPhone Duo.

## Pointer input

- Mouse down, drag and up map the aspect-fit screen to device points and enqueue touch commands immediately. Trackpad and wheel scrolling start a touch at the pointer, move it by the reported scroll deltas and clamp it to the displayed screen. The touch ends at the trackpad phase end or after 80 ms without a wheel event. The simulator handles any fling after release.
- With AXe, the pane sends a tap or swipe from mouse-up, with at most one input in flight. It uses the helper's cached point size when available or fetches it with `describe-ui`.
- The header's Device menu sends Home, Lock, Siri and (with the helper) Side Button, next to the actions in Hardware controls. Clicking the screen focuses it for ANSI keyboard input. Berth maps physical key codes to USB HID usages and routes Command shortcuts through its responder chain.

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
- Fallback when chrome, mask or profile can't be read, or before they load: a drawn black rounded body around the screen, clipped by the mask when there is one, else a corner radius of 12% of the width. Input maps through the screen view only, so the bezel takes no clicks. The fallback body has no hardware button artwork. The Device menu works with either frame style. The screenshot fallback uses `--mask=black` for the display cutouts.

## Hardware controls

`SimulatorModel.input` is the `SimulatorInputBackend` every button, key and action goes through (device-point touch phases, HID usage page and usage buttons, keys). `HelperInputBackend` is the default: with a running `berth-simhelper` it sends `SimulatorHelperProtocol` commands, otherwise it hands over to `AxeInputBackend`.

On the helper, the frame's power button (usage 12/48) is `button lock`, Home (12/64) `button home`, Siri (12/207) `button siri`, and every other consumer-page usage goes out as `hid <page> <usage> <down|up>`, which the helper encodes with `IndigoHIDMessageForHIDArbitrary`. A press is a real down and up, so holding the mouse holds the button. Measured on iOS 27.2: Home and Lock work, a 3 second power hold brings up Siri, and volume up and down (12/233, 12/234) show the volume HUD. Mute and the action button (page 11, usages 46 and 45) produced no response, so those two are drawn without interaction.

With AXe only Lock, Home and Siri work. Lock and Home use `axe button` and hold it with `--duration` when the press exceeds half a second. AXe's `side-button` produced no visible response, and `axe key` sends keyboard-page codes only, so volume stays disabled on that path. Keys are unsupported there.

Home (⇧⌘H), Lock (⌘L), Siri, Save Screenshot (⌘S) and Toggle Appearance are in View > Simulator, the header's Device menu (with a Side Button entry while the helper runs) and the command palette. The shortcuts are from memory of Simulator.app, which is absent from this Xcode install. The key monitor routes them when the Simulator pane has focus, so ⌘L still opens the Browser location field and ⌘S still saves edits in other panes. Toggle Appearance switches between Light and Dark. Screenshots use a black mask and save to `~/Desktop` as `Simulator Screenshot - <device name> - <yyyy-MM-dd> at <HH.mm.ss>.png`. Neither `simctl` nor AXe exposes a rotation command.

## iPhone Duo

- Xcode 27.2 ships an "iPhone Duo" device type (iPhone19,4, its own runtime `iOS-27-2-iPhone19-4`) with two integrated displays in `capabilities.plist`: screen 1 "primary" (1398x2034, chrome phone15) and screen 3 "primary-1" (2007x2853, native rotation 270, chrome phone14), plus TV out, CarPlay and a resizable scene (`com.apple.CoreSimulator.display.resizableScene`).
- `xcrun devicectl device info displays --device <udid> --json-output -` lists both with `active`, `primary` and `currentOrientation` in about 0.2 s, without AXe. `SimulatorDisplay` reads it. A regular iPhone reports one display and no `active`. The displays' `uniqueId` changes on every boot.
- Screenshots: `simctl io <udid> screenshot` refuses to choose between the two screens, so `writeScreenshot` retries with `--display=<id>` of the active one. The image is upright.
- Input needs AXe 2. AXe 1.8.0 exits before the guest takes a tap (upstream issue 71) and sends every touch to the outer screen (issue 74), and reports success both times, so `runAxe` refuses tap, type, swipe, button and hinge on two screens with AXe 1.
- Hinge: `axe hinge set open|closed` folds the device in 1 to 4 s, and the active display is right when it returns. `berth sim hinge open|closed` and Open and Closed in the pane's Device menu both go through `SimulatorModel.setHinge`. `simctl` and `devicectl` have no hinge command, and `XCUIDevice.hinge` reports setting the angle as unsupported.
- Live view: the helper runs with `--display <width> <height> <scale>`, shows that panel and opens no HID client. Indigo touches to target 0x32 do nothing on the Duo or make `backboardd` abort in `-[SimHIDVirtualService dispatchEvent:]`, which restarts the home screen. AXe's stream is no substitute: it shows the inner panel by default and drops to about one frame a second with `--screen-id`.
- The inner panel is mounted 90 degrees from how iOS draws on it. `SimulatorFrameSink.rotation` carries `currentOrientation` and `ScreenView` turns its screen layer.
- In the pane a click is sent on mouse-up and a drag becomes one swipe, and there is no keyboard input. The open device gets the drawn frame, because a rotated frame matches no chrome.
- A fold made outside Berth, for example in Device Hub, is not followed until the live view restarts.
- Powering a screen off with `simctl io <udid> screenConfig` is not a fold and crashed SpringBoard. `bootstatus` can end with "Data Migration Failed" on a new device that then works.
- To see an app at the unfolded size, launch it, then run `xcrun devicectl device appResize start --device <udid> --preferred-size 951x669` (669x951 upright) and capture with `simctl io <udid> screenshot --display=5`. Taps and keys don't reach that display.

## Quit

`SimulatorModel.shutDownBootedByBerth` runs from `applicationWillTerminate` before `ProcessAncestry.hangUpDescendants` (which would kill the shutdown children), never in snapshot mode. It stops the stream and runs `xcrun simctl shutdown` for each Berth-booted device at once, waiting 4 s in total and killing stragglers. The simulator is not a Berth descendant, so the hang-up does not reach it (design/app-lifecycle.md).

## Rejected

- Polling `simctl io screenshot` alone: 1.4 to 7 s per frame, no input. Kept only as the fallback.
- Linking CoreSimulator or SimulatorKit in process: private, breaks per Xcode, and needs the `disable-library-validation` entitlement.
- Hosting Simulator.app's window (needs Screen Recording, steals focus) and Xcode's own embedding (not callable).

## Unknown

- Memory and CPU of a long live view; frame rate was not measured over minutes.
- Whether the stream survives the device sleeping or Simulator.app being open on the same device.
- AXe's licence, so Berth does not bundle it.
- Pinch, multi-touch and non-ANSI keyboard layouts.

## Private API helper

- `berth-simhelper` runs beside Berth and loads CoreSimulator from `/Library/Developer/PrivateFrameworks` with `dlopen`.
- It resolves Xcode with `xcode-select -p` and loads SimulatorKit from its `SharedFrameworks`, with a fallback to the developer directory's `Library/PrivateFrameworks`.
- `SimServiceContext` uses `sharedServiceContextForDeveloperDir:error:` and `defaultDeviceSetWithError:` to find the Booted device by UDID.
- `SimulatorKit.SimDeviceLegacyHIDClient` uses `initWithDevice:error:` and `sendWithMessage:freeWhenDone:completionQueue:completion:` for Indigo touch, button and keyboard messages.
- The device's `io` and `updateIOPorts` expose display descriptors. The helper selects by native pixel size and uses `registerScreenCallbacksWithUUID:callbackQueue:frameCallback:surfacesChangedCallback:propertiesChangedCallback:` to track damage and surface replacement.
- The helper waits for a warm-up touch acknowledgement before reporting `ready`. Its Mach service hands out the cached IOSurface port, and a `surface` notice prompts the client to request it again.
- The Mach request is a bare header with a send-once reply right. The complex reply carries one IOSurface port descriptor with `COPY_SEND`.
- Every helper failure emits `error <reason>` and exits non-zero so Berth can fall back to AXe. An idle display can go without frame callbacks.

## Measured, AXe against the helper

Same iPhone 17 on iOS 27.2, Xcode 27.2, Apple silicon, Settings open, on a loaded Mac (load average 8 to 37), through `-snapshotSimulatorLatency` (docs/SNAPSHOTS.md). Three probe runs.

| | AXe (before) | berth-simhelper (after) |
|---|---|---|
| Tap, time the pane waits | 1.0 to 1.2 s warm, 15 s cold | 0.02 ms to hand the touch to the helper, HID ack 0.05 ms |
| Swipe | 2.0 to 2.2 s, drawn on mouse up | live: down, moves and up as the pointer moves |
| Drag, move to next damage notice | not available | median 3.8 to 4.5 ms |
| Drag, frame rate | stream of 10 fps, 4 to 10 unique | 62 to 101 damage notices/s, 43 to 60 layer updates/s (display link) |
| First touch on a fresh helper | n/a | 140 to 770 ms in the guest, removed by a warm-up touch before `ready` |
| Idle | stream process decoding at 10 fps | 5 damage notices in 5 s, Berth 0.007 s CPU, helper 0 to 0.01 s |
| During a 0.9 s drag | not measured | Berth 0.044 to 0.052 s CPU, helper 0.020 to 0.040 s |
| Helper start | n/a | 290 ms to ready |

- A quick tap on a Settings row shows its first change 400 to 500 ms after the touch, and a held touch shows the highlight after about 195 ms. Both are Settings and UIKit (the scroll view's touch delay and the pane push), not input latency: an appearance flip through `simctl` redraws within 30 to 70 ms in the same run.
- A hardened runtime helper loads CoreSimulator and SimulatorKit without `disable-library-validation`, because both are Apple signed.
- Not measured: displayed frames on screen (the probe counts layer updates on a window-less view), CPU over minutes.