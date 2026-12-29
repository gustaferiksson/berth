import AppKit
import BerthCore
import BerthUI
import IOKit.hidsystem
import SwiftUI

struct SimulatorPane: View {
    let store: Store
    @Environment(\.ghosttyTheme) private var theme
    @State private var isScreenVisible = false
    @State private var hasFrame = false
    // swiftlint:disable:next geometry_state - the device art aspect, not a measured size
    @State private var aspect: CGFloat?
    @State private var screenWidth = 0.0
    @State private var macDisplay = MacDisplay(screen: NSScreen.main)

    private struct LiveView: Hashable {
        let session: String?
        let udid: String?
        let isVisible: Bool
        let hasAXe: Bool
        let scale: SimulatorScale
        let display: Int?
    }

    private struct MacDisplay: Equatable {
        let pointsPerInch: CGFloat
        let backingScale: CGFloat

        init(screen: NSScreen?) {
            backingScale = screen?.backingScaleFactor ?? 1
            if let screen, let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                let millimeters = CGDisplayScreenSize(number.uint32Value)
                let pixels = screen.convertRectToBacking(screen.frame).width
                if millimeters.width > 0, millimeters.height > 0, pixels > 0 {
                    pointsPerInch = pixels / backingScale * 25.4 / millimeters.width
                    return
                }
            }
            pointsPerInch = 110
        }
    }

    var body: some View {
        let model = store.simulator
        let session = store.sessionTab.map(BrowserModel.key(of:))
        let device = session.flatMap { model.selectedDevice(for: $0) }
        let state = device.map { model.state(of: $0) }
        let chrome = model.chrome(for: device, aspect: aspect)
        let screenSize = scaledScreenSize(display: chrome?.display, screenPoints: device.flatMap { model.screenSizes[$0.udid] })
        let scaleHelp = store.simulatorScale != .fit && screenSize == nil ? "Scale uses Fit until display measurements are available" : "Scale"
        let refusal = model.capRefusal
        let error = model.errorMessage == refusal?.message ? nil : model.errorMessage
        let hasSeveralScreens = device.map { model.activeDisplays[$0.udid] != nil } ?? false
        let needsAXe = !model.hasAXe && (model.helperExecutable == nil || model.helperFailed || hasSeveralScreens)
        VStack(alignment: .leading, spacing: 0) {
            SimulatorHeader(store: store, model: model, device: device, state: state, session: session, scaleHelp: scaleHelp)
            if error != nil || model.screenshotMessage != nil || refusal != nil || needsAXe || model.streamNote != nil {
                VStack(alignment: .leading, spacing: 8) {
                    if let error {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .lineLimit(2)
                            .textSelection(.enabled)
                    }
                    if let message = model.screenshotMessage {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .textSelection(.enabled)
                    }
                    if let refusal {
                        Text(refusal.message)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                        HStack {
                            if let oldest = refusal.oldestBootedByBerth {
                                Button("Shut Down \(oldest.name)") {
                                    Task {
                                        guard model.capRefusal?.oldestBootedByBerth?.udid == oldest.udid,
                                              model.ownership.booted.contains(oldest.udid),
                                              model.transitions[oldest.udid] == nil
                                        else { return }

                                        await model.shutdown(udid: oldest.udid)
                                        model.clearCapRefusal()
                                    }
                                }
                                .disabled(model.transitions[oldest.udid] != nil)
                            }
                            Button("Dismiss") { model.clearCapRefusal() }
                        }
                        .controlSize(.small)
                    }
                    if needsAXe {
                        Text("Live view and input need AXe\(store.sessionTab?.remote.map { " on \($0.connection.machine.name)" } ?? ""). Install it with \(Text("brew install axe").monospaced())")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    if let note = model.streamNote {
                        Text(note)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
            card(model: model, device: device, state: state, session: session, chrome: chrome, screenSize: screenSize)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            aspect = model.frames.aspect
            hasFrame = aspect != nil
        }
        .task { await model.refresh() }
        .task(id: store.showsDeviceFrame || store.simulatorScale != .fit ? device?.deviceTypeID : nil) {
            guard let device else { return }

            await model.loadChrome(for: device)
        }
        .task(id: LiveView(session: session, udid: state == "Booted" ? device?.udid : nil, isVisible: isScreenVisible && model.isReachable, hasAXe: model.hasAXe, scale: store.simulatorScale, display: device.flatMap { model.activeDisplays[$0.udid]?.id })) {
            guard isScreenVisible, model.isReachable, state == "Booted", let udid = device?.udid else { return }

            await model.showLive(of: udid, scale: store.simulatorScale)
        }
        .onChange(of: device?.udid) {
            hasFrame = false
            aspect = nil
            model.frames.clear()
        }
    }

    private func scaledScreenSize(display: DeviceDisplayProfile?, screenPoints: CGSize?) -> CGSize? {
        guard store.simulatorScale != .fit, let aspect else { return nil }

        let points: CGSize
        if let display, display.points != .zero {
            points = display.points
        } else if let screenPoints {
            let width = (aspect < 1) == (screenPoints.width < screenPoints.height) ? screenPoints.width : screenPoints.height
            points = CGSize(width: width, height: width / aspect)
        } else {
            points = .zero
        }

        return store.simulatorScale.screenSize(pixels: display?.pixelSize ?? .zero, points: points, hdpi: display?.hdpi ?? 0, macPointsPerInch: macDisplay.pointsPerInch, backingScale: macDisplay.backingScale)
    }

    private func card(model: SimulatorModel, device: SimulatorDevice?, state: String?, session: String?, chrome: DeviceChromeArt?, screenSize: CGSize?) -> some View {
        let background = theme.background ?? Color(nsColor: .textBackgroundColor)
        let screen = SimulatorScreen(
            frames: model.frames,
            hasFrame: $hasFrame,
            aspect: $aspect,
            isVisible: $isScreenVisible,
            activeHelper: {
                guard state == "Booted", let udid = device?.udid else { return nil }

                return model.activeHelper(for: udid)
            },
            onPointer: { start, end, size in
                guard state == "Booted", let udid = device?.udid else { return }

                Task { await model.send(pointerFrom: start, to: end, in: size, device: udid) }
            },
            onTouch: { phase, point, size in
                guard let udid = device?.udid else { return nil }

                return model.touch(phase, at: point, in: size, device: udid)
            },
            onKey: { model.key(usage: $0, direction: $1) },
            onScreenChange: { screen in
                let display = MacDisplay(screen: screen ?? NSScreen.main)
                Task { if macDisplay != display { macDisplay = display } }
            }
        )
        let input = state == "Booted" && model.input.isAvailable ? model.input : nil
        let surface = screenSurface(screen, chrome: chrome, screenSize: screenSize, input: input, udid: device?.udid)
        return ZStack {
            if screenSize != nil {
                ScrollView([.horizontal, .vertical]) { surface }
                    .defaultScrollAnchor(.center, for: .alignment)
                    .opacity(state == "Booted" ? 1 : 0)
            } else {
                surface.opacity(state == "Booted" ? 1 : 0)
            }
            if let device, let state, let session {
                switch state {
                case "Booted":
                    if !hasFrame || !model.isReachable { ProgressView() }

                case "Shutdown":
                    ContentUnavailableView {
                        Label(device.name, systemImage: AppAction.showSimulator.symbol)
                    } description: {
                        Text("Not running")
                    } actions: {
                        Button("Boot") { Task { await model.boot(udid: device.udid, for: session) } }
                            .buttonStyle(.berthPrimary)
                    }

                default:
                    ProgressView(state)
                }
            } else {
                ContentUnavailableView("No Simulator", systemImage: AppAction.showSimulator.symbol, description: Text("Pick a device in the sidebar, or create one with New Device."))
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(background)
        .clipShape(.rect(cornerRadius: CardBorder.radius, style: .continuous))
        .overlay { CardBorder() }
        .transaction { $0.animation = nil }
    }

    @ViewBuilder
    private func screenSurface(_ screen: SimulatorScreen, chrome: DeviceChromeArt?, screenSize: CGSize?, input: (any SimulatorInputBackend)?, udid: String?) -> some View {
        if store.showsDeviceFrame, let aspect {
            SimulatorDeviceFrame(art: chrome, aspect: aspect, screenSize: screenSize, input: input, udid: udid) { screen }
        } else if let screenSize {
            screen
                .frame(width: screenSize.width, height: screenSize.height)
                .clipShape(.rect(cornerRadius: screenSize.width * 0.12, style: .continuous))
        } else {
            screen
                .aspectRatio(aspect ?? 0.5, contentMode: .fit)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { screenWidth = $0 }
                .clipShape(.rect(cornerRadius: screenWidth * 0.12, style: .continuous))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }
}

private struct SimulatorHeader: View {
    @Bindable var store: Store
    let model: SimulatorModel
    let device: SimulatorDevice?
    let state: String?
    let session: String?
    let scaleHelp: String

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                title
                    .frame(maxWidth: .infinity, alignment: .leading)
                controls
            }
        }
        .frame(height: BrowserHeader.controlSize + 4)
        .buttonStyle(.plain)
        .font(.callout)
        .padding(.horizontal, 8)
        .padding(.top, 6)
        .padding(.bottom, 8)
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(device?.name ?? "Simulator")
                .font(.headline)
                .lineLimit(1)
            if let device, let state {
                HStack(spacing: 6) {
                    Text(device.runtimeName)
                    Text(state).foregroundStyle(.tertiary)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 0) {
            Button { store.showsDeviceFrame.toggle() } label: {
                BrowserHeader.controlIcon(AppAction.toggleDeviceFrame.symbol)
            }
            .foregroundStyle(store.showsDeviceFrame ? Color.accentColor : Color.primary)
            .accessibilityLabel(store.showsDeviceFrame ? "Hide Device Frame" : AppAction.toggleDeviceFrame.title)
            .help(AppAction.toggleDeviceFrame.title)
            BrowserHeader.actionDivider
            Menu {
                Picker("Scale", selection: $store.simulatorScale) {
                    ForEach(SimulatorScale.allCases, id: \.self) { mode in
                        let action = AppAction.simulatorScale(mode)
                        Text(action.title)
                            .tag(mode)
                            .help(action.shortcutLabel ?? "")
                    }
                }
                .labelsHidden()
            } label: {
                BrowserHeader.controlIcon(AppAction.simulatorScale(.fit).symbol)
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Scale")
            .help(scaleHelp)
            BrowserHeader.actionDivider
            Menu {
                ForEach(AppAction.simulatorDeviceActions, id: \.self) { action in
                    action.simulatorMenuButton(store)
                }
                if model.hasActiveHelper {
                    Button("Side Button") { model.press(button: .side) }
                }
                if let device, let display = model.activeDisplays[device.udid] {
                    Picker("Hinge", selection: Binding {
                        display.hinge
                    } set: { hinge in
                        Task {
                            model.errorMessage = nil
                            if case let .failure(error) = await model.setHinge(hinge, of: device.udid) { model.errorMessage = error.message }
                        }
                    }) {
                        ForEach(SimulatorHinge.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                }
            } label: {
                BrowserHeader.controlIcon("ellipsis.circle")
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Device")
            .help("Device")
            .disabled(state != "Booted")
            action
        }
        .glassEffect(.regular.interactive(), in: .capsule)
        .fixedSize()
    }

    @ViewBuilder private var action: some View {
        if let device, let state, let session, state == "Booted" || state == "Shutdown" {
            BrowserHeader.actionDivider
            if state == "Booted" {
                Button { Task { await model.shutdown(udid: device.udid) } } label: {
                    BrowserHeader.controlIcon("stop.fill")
                }
                .accessibilityLabel("Shut Down")
                .help("Shut Down")
            } else {
                Button { Task { await model.boot(udid: device.udid, for: session) } } label: {
                    BrowserHeader.controlIcon("power")
                }
                .accessibilityLabel("Boot")
                .help("Boot")
            }
        }
    }
}

struct SimulatorScreen: NSViewRepresentable {
    let frames: SimulatorFrameSink
    @Binding var hasFrame: Bool
    @Binding var aspect: CGFloat?
    @Binding var isVisible: Bool
    let activeHelper: () -> SimulatorHelperClient?
    let onPointer: (CGPoint, CGPoint, CGSize) -> Void
    let onTouch: (SimulatorModel.TouchPhase, CGPoint, CGSize) -> CGPoint?
    let onKey: (UInt16, SimulatorHelperProtocol.Direction) -> Void
    let onScreenChange: (NSScreen?) -> Void

    final class ScreenView: NSView {
        private struct Drag {
            let helper: SimulatorHelperClient
            var point: CGPoint
        }

        var onVisibilityChange: (Bool) -> Void = { _ in }
        var activeHelper: () -> SimulatorHelperClient? = { nil }
        var onPointer: (CGPoint, CGPoint, CGSize) -> Void = { _, _, _ in }
        var onTouch: (SimulatorModel.TouchPhase, CGPoint, CGSize) -> CGPoint? = { _, _, _ in nil }
        var onKey: (UInt16, SimulatorHelperProtocol.Direction) -> Void = { _, _ in }
        var onScreenChange: (NSScreen?) -> Void = { _ in }
        let frames: SimulatorFrameSink
        let screenLayer = CALayer()
        private var pointerStart: CGPoint?
        private var pointerDrag: Drag?
        private var scrollDrag: Drag?
        private var scrollEnd: Task<Void, Never>?
        private weak var keyboardHelper: SimulatorHelperClient?
        private var pressedKeys: Set<UInt16> = []
        private var observers: [any NSObjectProtocol] = []

        init(frames: SimulatorFrameSink) {
            self.frames = frames
            super.init(frame: .zero)
            wantsLayer = true
            screenLayer.contentsGravity = .resizeAspect
            screenLayer.magnificationFilter = .trilinear
            layer?.addSublayer(screenLayer)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError("init(coder:) is not used")
        }

        override func layout() {
            super.layout()
            let isUpright = frames.rotation.isMultiple(of: 180)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            screenLayer.setAffineTransform(CGAffineTransform(rotationAngle: -CGFloat(frames.rotation) * .pi / 180))
            screenLayer.bounds.size = isUpright ? bounds.size : CGSize(width: bounds.height, height: bounds.width)
            screenLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
            CATransaction.commit()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            for observer in observers { NotificationCenter.default.removeObserver(observer) }
            observers.removeAll()
            if let window {
                observers = [
                    NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
                        MainActor.assumeIsolated { self?.reportVisibility() }
                    },
                    NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
                        MainActor.assumeIsolated { self?.releaseKeys() }
                    },
                    NotificationCenter.default.addObserver(forName: NSWindow.didChangeScreenNotification, object: window, queue: .main) { [weak self] _ in
                        MainActor.assumeIsolated { if let self { self.onScreenChange(self.window?.screen) } }
                    },
                ]
            } else {
                releaseInput()
            }
            reportVisibility()
            onScreenChange(window?.screen)
        }

        override var acceptsFirstResponder: Bool { true }

        override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            let point = viewPoint(of: event)
            guard let helper = activeHelper() else {
                pointerStart = point
                return
            }

            endScroll()
            window?.makeFirstResponder(self)
            if let point = onTouch(.began, point, bounds.size) {
                pointerDrag = Drag(helper: helper, point: point)
            }
        }

        override func mouseDragged(with event: NSEvent) {
            guard let drag = pointerDrag, drag.helper === activeHelper(),
                  let point = onTouch(.moved, viewPoint(of: event), bounds.size) else { return }

            pointerDrag?.point = point
        }

        override func mouseUp(with event: NSEvent) {
            let point = viewPoint(of: event)
            if let drag = pointerDrag {
                pointerDrag = nil
                if drag.helper === activeHelper() { _ = onTouch(.ended, point, bounds.size) }
                return
            }

            guard let start = pointerStart else { return }

            pointerStart = nil
            if activeHelper() == nil { onPointer(start, point, bounds.size) }
        }

        override func scrollWheel(with event: NSEvent) {
            guard let helper = activeHelper() else { return super.scrollWheel(with: event) }
            guard pointerDrag == nil, pointerStart == nil, event.momentumPhase.isEmpty else { return }

            let phase = event.phase
            if phase.contains(.began) || scrollDrag?.helper !== helper { endScroll() }
            if phase.contains(.cancelled) {
                endScroll()
                return
            }

            let delta = CGPoint(x: event.scrollingDeltaX, y: event.scrollingDeltaY)
            if scrollDrag == nil, phase.contains(.began) || delta != .zero && !phase.contains(.ended) {
                guard let point = onTouch(.began, viewPoint(of: event), bounds.size) else { return }

                scrollDrag = Drag(helper: helper, point: point)
            }
            if let drag = scrollDrag, delta != .zero {
                let scale: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 12
                let point = CGPoint(x: drag.point.x + delta.x * scale, y: drag.point.y + delta.y * scale)
                scrollDrag?.point = onTouch(.moved, point, bounds.size) ?? drag.point
            }

            if phase.contains(.ended) {
                endScroll()
            } else if phase.isEmpty, scrollDrag != nil {
                scrollEnd?.cancel()
                scrollEnd = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(80))
                    guard !Task.isCancelled else { return }

                    self?.endScroll()
                }
            }
        }

        private func endScroll() {
            scrollEnd?.cancel()
            scrollEnd = nil
            guard let drag = scrollDrag else { return }

            scrollDrag = nil
            if drag.helper === activeHelper() { _ = onTouch(.ended, drag.point, bounds.size) }
        }

        override func keyDown(with event: NSEvent) {
            guard !event.modifierFlags.contains(.command), let helper = activeHelper(),
                  let usage = SimulatorKeyUsage.usage(for: event.keyCode) else { return super.keyDown(with: event) }

            if keyboardHelper !== helper { pressedKeys.removeAll() }
            keyboardHelper = helper
            pressedKeys.insert(usage)
            onKey(usage, .down)
        }

        override func keyUp(with event: NSEvent) {
            if let helper = activeHelper(), keyboardHelper === helper,
               let usage = SimulatorKeyUsage.usage(for: event.keyCode), pressedKeys.remove(usage) != nil {
                onKey(usage, .up)
                if !event.modifierFlags.contains(.command) { return }
            }
            super.keyUp(with: event)
        }

        override func flagsChanged(with event: NSEvent) {
            guard let helper = activeHelper(), let usage = SimulatorKeyUsage.usage(for: event.keyCode) else { return super.flagsChanged(with: event) }

            if keyboardHelper !== helper { pressedKeys.removeAll() }
            keyboardHelper = helper
            let mask: UInt = switch usage {
            case 0xE0: UInt(NX_DEVICELCTLKEYMASK)
            case 0xE1: UInt(NX_DEVICELSHIFTKEYMASK)
            case 0xE2: UInt(NX_DEVICELALTKEYMASK)
            case 0xE3: UInt(NX_DEVICELCMDKEYMASK)
            case 0xE4: UInt(NX_DEVICERCTLKEYMASK)
            case 0xE5: UInt(NX_DEVICERSHIFTKEYMASK)
            case 0xE6: UInt(NX_DEVICERALTKEYMASK)
            case 0xE7: UInt(NX_DEVICERCMDKEYMASK)
            default: 0
            }
            if usage == 0x39 {
                onKey(usage, .down)
                onKey(usage, .up)
            } else if event.modifierFlags.rawValue & mask != 0 {
                if pressedKeys.insert(usage).inserted { onKey(usage, .down) }
            } else if pressedKeys.remove(usage) != nil {
                onKey(usage, .up)
            }
            super.flagsChanged(with: event)
        }

        override func resignFirstResponder() -> Bool {
            guard super.resignFirstResponder() else { return false }

            releaseKeys()
            return true
        }

        private func releaseKeys() {
            if let helper = keyboardHelper, helper === activeHelper() {
                for usage in pressedKeys { onKey(usage, .up) }
            }
            pressedKeys.removeAll()
            keyboardHelper = nil
        }

        func releaseInput() {
            releaseKeys()
            endScroll()
            if let drag = pointerDrag, drag.helper === activeHelper() {
                _ = onTouch(.ended, drag.point, bounds.size)
            }
            pointerDrag = nil
            pointerStart = nil
        }

        private func viewPoint(of event: NSEvent) -> CGPoint {
            let point = convert(event.locationInWindow, from: nil)
            return CGPoint(x: point.x, y: bounds.height - point.y)
        }

        override func viewDidChangeBackingProperties() {
            super.viewDidChangeBackingProperties()
            screenLayer.contentsScale = window?.backingScaleFactor ?? 2
            if let window { onScreenChange(window.screen) }
        }

        private func reportVisibility() {
            DispatchQueue.main.async { [weak self] in
                guard let self, frames.view === self else { return }

                onVisibilityChange(window?.occlusionState.contains(.visible) == true)
            }
        }
    }

    func makeNSView(context _: Context) -> ScreenView {
        let view = ScreenView(frames: frames)
        view.onScreenChange = onScreenChange
        view.onVisibilityChange = { visible in
            if isVisible != visible { isVisible = visible }
        }
        frames.attach(to: view, layer: view.screenLayer) {
            let ratio = frames.aspect
            if (ratio != nil) != hasFrame { hasFrame = ratio != nil }
            if let ratio, ratio != aspect { aspect = ratio }
        }
        return view
    }

    static func dismantleNSView(_ view: ScreenView, coordinator _: ()) {
        view.releaseInput()
        view.frames.detach(from: view)
    }

    func updateNSView(_ view: ScreenView, context _: Context) {
        view.activeHelper = activeHelper
        view.onPointer = onPointer
        view.onTouch = onTouch
        view.onKey = onKey
        view.onScreenChange = onScreenChange
    }
}
