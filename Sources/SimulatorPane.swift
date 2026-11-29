import AppKit
import BerthCore
import IOKit.hidsystem
import SwiftUI

struct SimulatorPane: View {
    let store: Store
    @Environment(\.ghosttyTheme) private var theme
    @State private var isScreenVisible = false
    @State private var hasFrame = false
    @State private var aspect: CGFloat?
    @State private var screenWidth = 0.0

    private struct LiveView: Hashable {
        let session: String?
        let udid: String?
        let isVisible: Bool
        let hasAXe: Bool
    }

    var body: some View {
        let model = store.simulator
        let session = store.sessionTab.map(BrowserModel.key(of:))
        let device = session.flatMap { model.selectedDevice(for: $0) }
        let state = device.map { model.state(of: $0) }
        VStack(alignment: .leading, spacing: 8) {
            SimulatorHeader(store: store, model: model, device: device, state: state, session: session)
            if let message = model.errorMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(2)
                    .textSelection(.enabled)
            }
            if !model.hasAXe, model.helperExecutable == nil || model.helperFailed {
                Text("Live view and input need AXe. Install it with \(Text("brew install axe").monospaced())")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            if let note = model.streamNote {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            card(model: model, device: device, state: state, session: session)
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            aspect = model.frames.aspect
            hasFrame = aspect != nil
        }
        .task { await model.refresh() }
        .task(id: store.showsDeviceFrame ? device?.deviceTypeID : nil) {
            guard let device else { return }

            await model.loadChrome(for: device)
        }
        .task(id: LiveView(session: session, udid: state == "Booted" ? device?.udid : nil, isVisible: isScreenVisible, hasAXe: model.hasAXe)) {
            guard isScreenVisible, state == "Booted", let udid = device?.udid else { return }

            await model.showLive(of: udid)
        }
        .onChange(of: device?.udid) {
            hasFrame = false
            aspect = nil
            model.frames.clear()
        }
    }

    private func card(model: SimulatorModel, device: SimulatorDevice?, state: String?, session: String?) -> some View {
        let background = theme.background ?? Color(nsColor: .textBackgroundColor)
        let hugsScreen = state == "Booted" && aspect != nil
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
            onKey: { model.key(usage: $0, direction: $1) }
        )
        return ZStack {
            if store.showsDeviceFrame, let aspect {
                SimulatorDeviceFrame(art: model.chrome(for: device, aspect: aspect), aspect: aspect) { screen }
                    .opacity(state == "Booted" ? 1 : 0)
            } else {
                screen
                    .aspectRatio(aspect ?? 0.5, contentMode: .fit)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { screenWidth = $0 }
                    .clipShape(.rect(cornerRadius: screenWidth * 0.12, style: .continuous))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .opacity(state == "Booted" ? 1 : 0)
            }
            if let device, let state, let session {
                switch state {
                case "Booted":
                    if !hasFrame { ProgressView() }

                case "Shutdown":
                    ContentUnavailableView {
                        Label(device.name, systemImage: AppAction.showSimulator.symbol)
                    } description: {
                        Text("Not running")
                    } actions: {
                        Button("Boot") { Task { await model.boot(udid: device.udid, for: session) } }
                            .buttonStyle(.borderedProminent)
                    }

                default:
                    ProgressView(state)
                }
            } else {
                ContentUnavailableView("No Simulator", systemImage: AppAction.showSimulator.symbol, description: Text("Pick a device in the sidebar, or create one with New Device."))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(hugsScreen ? Color.clear : background)
        .clipShape(.rect(cornerRadius: hugsScreen ? 0 : CardBorder.radius, style: .continuous))
        .overlay { if !hugsScreen { CardBorder() } }
        .transaction { $0.animation = nil }
    }
}

private struct SimulatorHeader: View {
    @Bindable var store: Store
    let model: SimulatorModel
    let device: SimulatorDevice?
    let state: String?
    let session: String?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                title
                Spacer(minLength: 8)
                controls
            }
            VStack(alignment: .leading, spacing: 6) {
                title
                controls
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 4)
        .frame(minHeight: 28)
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(device?.name ?? "Simulator")
                .font(.headline)
                .lineLimit(1)
            if let device, let state {
                Text("\(device.runtimeName) · \(state)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 8) {
            Button(AppAction.toggleDeviceFrame.title, systemImage: AppAction.toggleDeviceFrame.symbol) { store.showsDeviceFrame.toggle() }
                .foregroundStyle(store.showsDeviceFrame ? Color.accentColor : Color.primary)
                .frame(width: 22, height: 24)
                .accessibilityLabel(store.showsDeviceFrame ? "Hide Device Frame" : AppAction.toggleDeviceFrame.title)
                .help(AppAction.toggleDeviceFrame.title)
            if state == "Booted", let device, model.activeHelper(for: device.udid) != nil {
                Menu("Hardware Buttons", systemImage: "button.programmable") {
                    Button("Home") { model.press(button: .home) }
                    Button("Lock") { model.press(button: .lock) }
                    Button("Side Button") { model.press(button: .side) }
                    Button("Siri") { model.press(button: .siri) }
                }
                .menuIndicator(.hidden)
                .help("Hardware Buttons")
            }
            action
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
    }

    @ViewBuilder private var action: some View {
        if let device, let state, let session {
            if state == "Booted" {
                Button("Shut Down", systemImage: "stop.fill") { Task { await model.shutdown(udid: device.udid) } }
                    .frame(width: 22, height: 24)
                    .help("Shut Down")
            } else if state == "Shutdown" {
                Button("Boot", systemImage: "power") { Task { await model.boot(udid: device.udid, for: session) } }
                    .frame(width: 22, height: 24)
                    .help("Boot")
            }
        }
    }
}

private struct SimulatorScreen: NSViewRepresentable {
    let frames: SimulatorFrameSink
    @Binding var hasFrame: Bool
    @Binding var aspect: CGFloat?
    @Binding var isVisible: Bool
    let activeHelper: () -> SimulatorHelperClient?
    let onPointer: (CGPoint, CGPoint, CGSize) -> Void
    let onTouch: (SimulatorModel.TouchPhase, CGPoint, CGSize) -> CGPoint?
    let onKey: (UInt16, SimulatorHelperProtocol.Direction) -> Void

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
        let frames: SimulatorFrameSink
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
            layer?.contentsGravity = .resizeAspect
            layer?.magnificationFilter = .trilinear
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError("init(coder:) is not used")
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
                ]
            } else {
                releaseInput()
            }
            reportVisibility()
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
            layer?.contentsScale = window?.backingScaleFactor ?? 2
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
        view.onVisibilityChange = { visible in
            if isVisible != visible { isVisible = visible }
        }
        frames.attach(to: view) {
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
    }
}
