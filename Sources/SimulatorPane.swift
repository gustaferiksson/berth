import AppKit
import BerthCore
import CoreGraphics
import SwiftUI

struct SimulatorPane: View {
    let store: Store
    @Environment(\.ghosttyTheme) private var theme
    @State private var isScreenVisible = false
    @State private var hasFrame = false
    @State private var aspect: CGFloat?
    @State private var screenWidth = 0.0
    @State private var macDisplay = MacDisplay(screen: NSScreen.main)
    @FocusState private var isScreenFocused: Bool

    private struct LiveView: Hashable {
        let udid: String?
        let isVisible: Bool
        let hasAXe: Bool
        let scale: SimulatorScale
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
        VStack(alignment: .leading, spacing: 8) {
            SimulatorHeader(store: store, model: model, device: device, state: state, session: session, scaleHelp: scaleHelp)
            if let message = model.errorMessage, message != model.capRefusal?.message {
                Text(message)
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
            if let refusal = model.capRefusal {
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
            if !model.hasAXe {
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
            card(model: model, device: device, state: state, session: session, chrome: chrome, screenSize: screenSize)
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            hasFrame = model.frames.latest != nil
            aspect = model.frames.latest.map { CGFloat($0.width) / CGFloat($0.height) }
        }
        .task { await model.refresh() }
        .task(id: store.showsDeviceFrame || store.simulatorScale != .fit ? device?.deviceTypeID : nil) {
            guard let device else { return }

            await model.loadChrome(for: device)
        }
        .task(id: LiveView(udid: state == "Booted" ? device?.udid : nil, isVisible: isScreenVisible, hasAXe: model.hasAXe, scale: store.simulatorScale)) {
            guard isScreenVisible, state == "Booted", let udid = device?.udid else { return }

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
        let hugsScreen = state == "Booted" && aspect != nil
        let screen = SimulatorScreen(frames: model.frames, hasFrame: $hasFrame, aspect: $aspect, isVisible: $isScreenVisible) { start, end, size in
            guard state == "Booted", let udid = device?.udid else { return }

            model.send(pointerFrom: start, to: end, in: size, device: udid)
        } onFocus: {
            isScreenFocused = true
        } onScreenChange: { screen in
            let display = MacDisplay(screen: screen ?? NSScreen.main)
            Task { if macDisplay != display { macDisplay = display } }
        }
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
        .focusable(state == "Booted")
        .focused($isScreenFocused)
        .focusEffectDisabled()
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
                Label("Scale", systemImage: AppAction.simulatorScale(.fit).symbol)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 22, height: 24)
            .help(scaleHelp)
            Menu {
                ForEach(AppAction.simulatorDeviceActions, id: \.self) { action in
                    action.simulatorMenuButton(store)
                }
            } label: {
                Label("Device", systemImage: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 22, height: 24)
            .help("Device")
            .disabled(state != "Booted")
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

struct SimulatorScreen: NSViewRepresentable {
    let frames: SimulatorFrameSink
    @Binding var hasFrame: Bool
    @Binding var aspect: CGFloat?
    @Binding var isVisible: Bool
    let onPointer: (CGPoint, CGPoint, CGSize) -> Void
    let onFocus: () -> Void
    let onScreenChange: (NSScreen?) -> Void

    final class ScreenView: NSView {
        var onVisibilityChange: (Bool) -> Void = { _ in }
        var onPointer: (CGPoint, CGPoint, CGSize) -> Void = { _, _, _ in }
        var onFocus: () -> Void = {}
        var onScreenChange: (NSScreen?) -> Void = { _ in }
        private var pointerStart: CGPoint?
        private var windowObservers: [any NSObjectProtocol] = []

        override init(frame: NSRect) {
            super.init(frame: frame)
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
            let notifications = NotificationCenter.default
            for observer in windowObservers { notifications.removeObserver(observer) }
            windowObservers.removeAll()
            guard let window else { return }

            windowObservers.append(notifications.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reportVisibility() }
            })
            windowObservers.append(notifications.addObserver(forName: NSWindow.didChangeScreenNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self { self.onScreenChange(self.window?.screen) } }
            })
            reportVisibility()
            onScreenChange(window.screen)
        }

        override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            pointerStart = viewPoint(of: event)
            onFocus()
        }

        override func mouseUp(with event: NSEvent) {
            guard let start = pointerStart else { return }

            pointerStart = nil
            onPointer(start, viewPoint(of: event), bounds.size)
        }

        private func viewPoint(of event: NSEvent) -> CGPoint {
            let point = convert(event.locationInWindow, from: nil)
            return CGPoint(x: point.x, y: bounds.height - point.y)
        }

        override func viewDidChangeBackingProperties() {
            super.viewDidChangeBackingProperties()
            layer?.contentsScale = window?.backingScaleFactor ?? 2
            if let window { onScreenChange(window.screen) }
        }

        private func reportVisibility() {
            onVisibilityChange(window?.occlusionState.contains(.visible) == true)
        }
    }

    func makeNSView(context _: Context) -> ScreenView {
        let view = ScreenView()
        view.layer?.contents = frames.latest
        view.onPointer = onPointer
        view.onFocus = onFocus
        view.onScreenChange = onScreenChange
        view.onVisibilityChange = { visible in
            if isVisible != visible { isVisible = visible }
        }
        frames.onFrame = { [weak view] image in
            view?.layer?.contents = image
            if (image != nil) != hasFrame { hasFrame = image != nil }
            let ratio = image.map { CGFloat($0.width) / CGFloat($0.height) }
            if ratio != aspect, ratio != nil { aspect = ratio }
        }
        return view
    }

    func updateNSView(_ view: ScreenView, context _: Context) {
        view.onPointer = onPointer
    }
}
