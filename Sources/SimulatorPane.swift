import AppKit
import BerthCore
import SwiftUI

struct SimulatorPane: View {
    let store: Store
    @Environment(\.ghosttyTheme) private var theme
    @State private var isScreenVisible = false
    @State private var hasFrame = false

    private struct ScreenshotLoop: Hashable {
        let udid: String?
        let isVisible: Bool
    }

    var body: some View {
        let model = store.simulator
        let session = store.sessionTab.map(BrowserModel.key(of:))
        let device = session.flatMap { model.selectedDevice(for: $0) }
        let state = device.map { model.state(of: $0) }
        VStack(alignment: .leading, spacing: 8) {
            SimulatorHeader(model: model, device: device, state: state, session: session)
            if let message = model.errorMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(2)
                    .textSelection(.enabled)
            }
            if !model.hasAXe {
                Text("Live view and input need AXe. Install it with \(Text("brew install axe").monospaced())")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            card(model: model, device: device, state: state, session: session)
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { hasFrame = model.frames.latest != nil }
        .task { await model.refresh() }
        .task(id: ScreenshotLoop(udid: state == "Booted" ? device?.udid : nil, isVisible: isScreenVisible)) {
            guard isScreenVisible, state == "Booted", let udid = device?.udid else { return }

            while !Task.isCancelled {
                await model.captureScreenshot(of: udid)
                try? await Task.sleep(for: .seconds(2))
            }
        }
        .onChange(of: device?.udid) {
            hasFrame = false
            model.frames.clear()
        }
    }

    private func card(model: SimulatorModel, device: SimulatorDevice?, state: String?, session: String?) -> some View {
        let background = theme.background ?? Color(nsColor: .textBackgroundColor)
        return ZStack {
            SimulatorScreen(frames: model.frames, hasFrame: $hasFrame, isVisible: $isScreenVisible)
                .opacity(state == "Booted" ? 1 : 0)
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
        .background(background)
        .clipShape(.rect(cornerRadius: CardBorder.radius, style: .continuous))
        .overlay { CardBorder() }
    }
}

private struct SimulatorHeader: View {
    let model: SimulatorModel
    let device: SimulatorDevice?
    let state: String?
    let session: String?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                title
                Spacer(minLength: 8)
                action
            }
            VStack(alignment: .leading, spacing: 6) {
                title
                action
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

    @ViewBuilder private var action: some View {
        if let device, let state, let session {
            if state == "Booted" {
                Button("Shut Down") { Task { await model.shutdown(udid: device.udid) } }
            } else if state == "Shutdown" {
                Button("Boot") { Task { await model.boot(udid: device.udid, for: session) } }
            }
        } else if let session {
            Button("New Device") { Task { await model.createDevice(for: session) } }
        }
    }
}

private struct SimulatorScreen: NSViewRepresentable {
    let frames: SimulatorFrameSink
    @Binding var hasFrame: Bool
    @Binding var isVisible: Bool

    final class ScreenView: NSView {
        var onVisibilityChange: (Bool) -> Void = { _ in }
        private var occlusionObserver: (any NSObjectProtocol)?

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
            occlusionObserver = window.map { window in
                NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.reportVisibility() }
                }
            }
            reportVisibility()
        }

        override func viewDidChangeBackingProperties() {
            super.viewDidChangeBackingProperties()
            layer?.contentsScale = window?.backingScaleFactor ?? 2
        }

        private func reportVisibility() {
            onVisibilityChange(window?.occlusionState.contains(.visible) == true)
        }
    }

    func makeNSView(context _: Context) -> ScreenView {
        let view = ScreenView()
        view.layer?.contents = frames.latest
        view.onVisibilityChange = { visible in
            if isVisible != visible { isVisible = visible }
        }
        frames.onFrame = { [weak view] image in
            view?.layer?.contents = image
            if (image != nil) != hasFrame { hasFrame = image != nil }
        }
        return view
    }

    func updateNSView(_: ScreenView, context _: Context) {}
}
