import BerthCore
import Combine
import Foundation
import GhosttyTerminal
import Network

protocol TerminalInput: AnyObject {
    var isReady: Bool { get }
    var visibleLines: [String]? { get }

    @discardableResult
    func paste(text: String) -> Bool
    @discardableResult
    func sendKey(_ press: TerminalKeyPress) -> Bool
}

extension TerminalViewState: TerminalInput {
    var isReady: Bool { surface != nil }
}

final class HostTerminal: TerminalInput {
    private static let size: (cols: UInt16, rows: UInt16) = (120, 40)

    private(set) var visibleLines: [String]?
    private let title = CurrentValueSubject<String, Never>("")
    private let socketPath: String
    private let onClose: (Tab.CloseCause) -> Void
    private var connection: NWConnection?

    init(socketPath: String, command: String, folder: String, environment: [String: String], onClose: @escaping (Tab.CloseCause) -> Void) {
        self.socketPath = socketPath
        self.onClose = onClose
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", command]
        process.currentDirectoryURL = URL(filePath: folder)
        process.standardOutput = FileHandle.nullDevice
        process.environment = ProcessInfo.processInfo.environment
            .merging(["TERM": "xterm-256color", "COLORTERM": "truecolor", "TERM_PROGRAM": "ghostty"]) { $1 }
            .merging(environment) { $1 }
        process.terminationHandler = { [weak self] process in
            let hasStarted = process.terminationStatus == 0
            Task { @MainActor in hasStarted ? self?.connect() : self?.onClose(.terminalExit) }
        }
        do { try process.run() } catch {
            Task { onClose(.terminalExit) }
        }
    }

    isolated deinit {
        connection?.cancel()
    }

    var isReady: Bool { visibleLines != nil }
    var titles: AnyPublisher<String, Never> { title.eraseToAnyPublisher() }

    func paste(text: String) -> Bool {
        send(.paste(text))
    }

    func sendKey(_ press: TerminalKeyPress) -> Bool {
        // TerminalKey lists Ghostty's keys in order, and Ghostty numbers them from 1
        guard let index = TerminalKey.allCases.firstIndex(of: press.key) else { return false }

        return send(.key(HostKey(code: UInt16(index + 1), modifiers: UInt16(press.modifiers.rawValue), unshifted: press.unshiftedCodepoint, text: press.text ?? "")))
    }

    private func send(_ frame: HostFrame) -> Bool {
        guard isReady, let connection else { return false }

        connection.send(content: Data(frame.encoded()), completion: .idempotent)
        return true
    }

    private func connect() {
        let connection = NWConnection(to: .unix(path: socketPath), using: .tcp)
        self.connection = connection
        connection.start(queue: .main)
        connection.send(content: Data(HostFrame.watch(cols: Self.size.cols, rows: Self.size.rows).encoded()), completion: .idempotent)
        receive(on: connection, decoder: HostFrameDecoder(), isWatching: false)
    }

    private func receive(on connection: NWConnection, decoder: HostFrameDecoder, isWatching: Bool) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, _, _ in
            MainActor.assumeIsolated {
                guard let self else { return }

                var decoder = decoder
                guard let data, !data.isEmpty, let frames = try? decoder.decode(Array(data)) else {
                    Task { await self.lost(wasWatching: isWatching) }
                    return
                }

                for frame in frames {
                    if case .exit = frame { return self.onClose(.terminalExit) }
                    guard case let .screen(title, lines) = frame else { continue }

                    self.visibleLines = lines
                    self.title.send(title)
                }
                self.receive(on: connection, decoder: decoder, isWatching: true)
            }
        }
    }

    private func lost(wasWatching: Bool) async {
        connection?.cancel()
        visibleLines = nil
        let isRunning = await Task.detached { [socketPath] in SessionHost.probe(socketPath: socketPath) != nil }.value
        guard isRunning else { return onClose(.terminalExit) }
        guard wasWatching else { return onClose(.hostTooOld) }

        try? await Task.sleep(for: .seconds(1))
        connect()
    }
}
