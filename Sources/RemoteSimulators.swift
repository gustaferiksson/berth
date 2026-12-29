import BerthCore
import Foundation
import Network

final class RemoteSimulators {
    private struct Key: Hashable {
        let client: ObjectIdentifier
        let stream: UInt32
    }

    private struct Screen {
        let helper: SimulatorHelperClient
        let encoder: SimulatorVideoEncoder
        let task: Task<Void, Never>
    }

    private unowned let store: Store
    private var screens: [Key: Screen] = [:]

    private var model: SimulatorModel { store.localSimulator }

    init(store: Store) {
        self.store = store
    }

    func handle(_ message: MacClientMessage, from client: NWConnection) {
        switch message {
        case let .simulatorAction(id, action):
            Task { await send(Self.encoded(.simulatorResult(id: id, result: perform(action))), to: client) }

        case let .simulatorOpen(stream, udid):
            open(udid, as: Key(client: ObjectIdentifier(client), stream: stream), for: client)

        case let .simulatorShown(stream, sequence):
            screens[Key(client: ObjectIdentifier(client), stream: stream)]?.encoder.acknowledge(sequence)

        case let .simulatorInput(stream, line):
            guard let command = SimulatorHelperProtocol.Command(line: line) else { return }

            screens[Key(client: ObjectIdentifier(client), stream: stream)]?.helper.send(command)

        case let .simulatorClose(stream):
            close(Key(client: ObjectIdentifier(client), stream: stream))

        default:
            return
        }
    }

    func closeAll(of client: ObjectIdentifier? = nil) {
        for key in screens.keys where client == nil || key.client == client { close(key) }
    }

    private func close(_ key: Key) {
        guard let screen = screens.removeValue(forKey: key) else { return }

        screen.task.cancel()
        screen.encoder.stop()
        screen.helper.stop()
    }

    private func open(_ udid: String, as key: Key, for client: NWConnection) {
        close(key)
        let end: @MainActor @Sendable (String) -> Void = { [weak self] reason in
            guard let self, screens[key] != nil else { return }

            close(key)
            send(.simulatorEnded(stream: key.stream, reason: reason), to: client)
        }
        guard let executable = model.helperExecutable, model.devices.contains(where: { $0.udid == udid && $0.isBooted }) else {
            return send(.simulatorEnded(stream: key.stream, reason: "The simulator is not running on that Mac"), to: client)
        }

        let helper = SimulatorHelperClient()
        let encoder = SimulatorVideoEncoder(stream: key.stream) { frame in
            let context = NWConnection.ContentContext(identifier: "frame", metadata: [NWProtocolWebSocket.Metadata(opcode: .binary)])
            client.send(content: frame.message, contentContext: context, isComplete: true, completion: .idempotent)
        } fail: { reason in
            Task { @MainActor in end(reason) }
        }
        let task = Task {
            await model.loadActiveDisplay(of: udid)
            let reason = await helper.run(executable: executable, udid: udid, display: model.activeDisplays[udid]) { event in
                switch event {
                case let .ready(points, scale, surface, _):
                    send(.simulatorReady(stream: key.stream, width: points.width, height: points.height, scale: scale), to: client)
                    encoder.show(surface)

                case let .surface(surface): encoder.show(surface)

                case .frame: encoder.damage()

                case .ended: break
                }
            }
            if let reason { end(reason) }
        }
        screens[key] = Screen(helper: helper, encoder: encoder, task: task)
    }

    private func perform(_ action: RemoteSimulatorAction) async -> RemoteSimulatorResult {
        guard model.hasSimctl else { return RemoteSimulatorResult(error: "Xcode’s simctl isn’t available on that Mac.") }

        if let udid = action.udid, !model.devices.contains(where: { $0.udid == udid }) { return RemoteSimulatorResult(error: "That simulator no longer exists.") }
        if let session = action.session, store.sessionsByID[session] == nil, !store.tabs.contains(where: { BrowserModel.key(of: $0) == session }) { return RemoteSimulatorResult(error: "That session is no longer on that Mac.") }

        switch action {
        case .refresh:
            return await RemoteSimulatorResult(error: model.refresh()?.message)

        case let .create(session):
            return await RemoteSimulatorResult(output: model.createDevice(for: session) ?? "", error: model.errorMessage)

        case let .boot(udid, session):
            return await RemoteSimulatorResult(model.boot(udid: udid, for: session))

        case let .shutDown(udid):
            await model.shutdown(udid: udid)
            return RemoteSimulatorResult(error: model.errorMessage)

        case let .delete(udid, session):
            model.errorMessage = nil
            await model.delete(udid: udid, for: session)
            return RemoteSimulatorResult(error: model.errorMessage)

        case let .pick(udid, session):
            model.pick(udid: udid, for: session)
            return RemoteSimulatorResult()

        case let .hinge(udid, hinge):
            return await RemoteSimulatorResult(model.setHinge(hinge, of: udid))

        case let .toggleAppearance(udid):
            await model.toggleAppearance(of: udid)
            return RemoteSimulatorResult(error: model.errorMessage)

        case let .axe(udid, arguments):
            // AXe can also write files, so only the words the pane uses get through.
            let words: Set = ["tap", "swipe", "button", "describe-ui", "-x", "-y", "--start-x", "--start-y", "--end-x", "--end-y", "--duration", "--udid", "home", "lock", "siri", udid]
            guard arguments.allSatisfy({ words.contains($0) || Double($0) != nil }) else { return RemoteSimulatorResult(error: "That input isn’t supported.") }

            return await RemoteSimulatorResult(model.runAxe(udid: udid, arguments: arguments))

        case let .screenshot(udid):
            return await screenshot(of: udid)

        case let .chrome(typeID):
            return await RemoteSimulatorResult(files: model.chromeFiles(for: typeID))

        case .dismissCapRefusal:
            model.clearCapRefusal()
            return RemoteSimulatorResult()
        }
    }

    private func screenshot(of udid: String) async -> RemoteSimulatorResult {
        let file = URL.temporaryDirectory.appending(path: "berth-simulator-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: file) }

        if case let .failure(error) = await model.writeScreenshot(of: udid, to: file.path, mask: "black") { return RemoteSimulatorResult(error: error.message) }

        let image = await Task.detached { try? Data(contentsOf: file) }.value
        return RemoteSimulatorResult(error: image == nil ? "Could not read the screenshot" : nil, files: image.map { [RemoteSimulatorResult.screenshotFile: $0] } ?? [:])
    }

    @concurrent private nonisolated static func encoded(_ message: MacServerMessage) async -> Data? {
        try? JSONEncoder().encode(RemoteServerMessage.mac(message))
    }

    private func send(_ message: MacServerMessage, to client: NWConnection) {
        send(try? JSONEncoder().encode(RemoteServerMessage.mac(message)), to: client)
    }

    private func send(_ data: Data?, to client: NWConnection) {
        guard let data else { return }

        let context = NWConnection.ContentContext(identifier: "message", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)])
        client.send(content: data, contentContext: context, isComplete: true, completion: .idempotent)
    }
}
