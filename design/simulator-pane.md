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
- Pointer input: a click taps and a drag swipes, at most one input in flight (extra clicks are dropped). The screen size comes from `describe-ui`, fetched once per booted device. No keyboard handling in the pane.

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
