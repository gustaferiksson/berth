import BerthCore
import Foundation
import Network

/// One TCP connection on this Mac, paired with one on the other Mac.
final class TunnelStream {
    // Six busy page connections at this size add about 20 ms to a terminal key on a 100 Mbit link.
    private static let window = 64 << 10

    private let id: UInt32
    private let tcp: NWConnection
    private let send: (TunnelFrame) -> Void
    private let onClose: () -> Void
    private var credit = TunnelStream.window
    private var isReading = false
    private var hasReadAll = false
    private var hasWrittenAll = false
    private var isClosed = false

    init(id: UInt32, tcp: NWConnection, send: @escaping (TunnelFrame) -> Void, onClose: @escaping () -> Void) {
        self.id = id
        self.tcp = tcp
        self.send = send
        self.onClose = onClose
    }

    func pump() {
        guard credit > 0, !isReading, !hasReadAll, !isClosed else { return }

        isReading = true
        tcp.receive(minimumIncompleteLength: 1, maximumLength: credit) { [self] data, _, isComplete, error in
            MainActor.assumeIsolated {
                isReading = false
                guard !isClosed else { return }

                if let data, !data.isEmpty {
                    credit -= data.count
                    send(.data(id, data))
                }
                guard error == nil else { return close() }
                guard isComplete else { return pump() }

                hasReadAll = true
                send(.end(id))
                if hasWrittenAll { close(tellsPeer: false) }
            }
        }
    }

    func receive(_ frame: TunnelFrame) {
        switch frame {
        case let .data(_, bytes):
            tcp.send(content: bytes, completion: .contentProcessed { [self] error in
                MainActor.assumeIsolated {
                    guard !isClosed else { return }
                    guard error == nil else { return close() }

                    send(.credit(id, UInt32(bytes.count)))
                }
            })

        case let .credit(_, count):
            credit = min(credit + Int(count), Self.window)
            pump()

        case .end:
            tcp.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [self] _ in
                MainActor.assumeIsolated {
                    hasWrittenAll = true
                    if hasReadAll { close(tellsPeer: false) }
                }
            })

        case .close: close(tellsPeer: false)

        case .open, .opened: return
        }
    }

    func close(tellsPeer: Bool = true) {
        guard !isClosed else { return }

        isClosed = true
        if tellsPeer { send(.close(id)) }
        tcp.cancel()
        onClose()
    }
}

/// The end on the Mac that runs the session. It only ever dials localhost.
final class TunnelExit {
    private static let maxStreams = 256

    private let send: (TunnelFrame) -> Void
    private var streams: [UInt32: TunnelStream] = [:]

    init(send: @escaping (TunnelFrame) -> Void) {
        self.send = send
    }

    func receive(_ frame: TunnelFrame) {
        guard case let .open(id, port) = frame else {
            streams[frame.stream]?.receive(frame)
            return
        }
        guard streams[id] == nil, streams.count < Self.maxStreams, let port = NWEndpoint.Port(rawValue: port) else { return send(.close(id)) }

        // By name, because Vite and Node listen on ::1 only.
        let tcp = NWConnection(host: "localhost", port: port, using: .tcp)
        let stream = TunnelStream(id: id, tcp: tcp, send: send) { [weak self] in self?.streams[id] = nil }
        streams[id] = stream
        tcp.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                switch state {
                case .ready:
                    self?.send(.opened(id))
                    stream.pump()

                // A refused connection waits for a network change instead of failing.
                case .waiting, .failed: stream.close()

                default: return
                }
            }
        }
        tcp.start(queue: .main)
    }

    func stop() {
        for stream in streams.values { stream.close(tellsPeer: false) }
    }
}

/// The end on the Mac that shows the page: a SOCKS5 server on loopback that only this app can use. macOS asks the user for a password when an HTTP proxy wants one, never for SOCKS5.
final class TunnelEntry {
    private enum Refusal: Error { case notAllowed, unsupported }

    let host: String
    private(set) var proxy: ProxyConfiguration?
    var isConnected = false {
        didSet { if !isConnected { closeAll() } }
    }

    private let username = UUID().uuidString
    private let password = UUID().uuidString
    private let send: (TunnelFrame) -> Void
    private var listener: NWListener?
    private(set) var streams: [UInt32: TunnelStream] = [:]
    private var opening: [UInt32: CheckedContinuation<Bool, Never>] = [:]
    private var lastID: UInt32 = 0

    init(host: String, send: @escaping (TunnelFrame) -> Void) {
        self.host = host
        self.send = send
    }

    /// The port and credentials stay the same until the app quits, so WebKit never holds stale ones.
    func start() async {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        guard listener == nil, let listener = try? NWListener(using: parameters) else { return }

        self.listener = listener
        listener.newConnectionHandler = { [weak self] tcp in
            MainActor.assumeIsolated {
                tcp.start(queue: .main)
                Task { await self?.accept(tcp) }
            }
        }
        let port = await withCheckedContinuation { continuation in
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    listener.stateUpdateHandler = nil
                    continuation.resume(returning: listener.port)

                case .failed, .waiting, .cancelled:
                    listener.stateUpdateHandler = nil
                    continuation.resume(returning: nil)

                default: return
                }
            }
            listener.start(queue: .main)
        }
        guard let port else {
            listener.cancel()
            self.listener = nil
            return
        }

        var proxy = ProxyConfiguration(socksv5Proxy: .hostPort(host: "127.0.0.1", port: port))
        proxy.applyCredential(username: username, password: password)
        proxy.matchDomains = [host]
        proxy.allowFailover = false
        self.proxy = proxy
    }

    func stop() {
        listener?.cancel()
        isConnected = false
    }

    func receive(_ frame: TunnelFrame) {
        switch frame {
        case let .opened(id): opening.removeValue(forKey: id)?.resume(returning: true)
        case let .close(id) where opening[id] != nil: opening.removeValue(forKey: id)?.resume(returning: false)
        default: streams[frame.stream]?.receive(frame)
        }
    }

    private func closeAll() {
        for stream in streams.values { stream.close(tellsPeer: false) }
        let waiting = opening.values
        opening = [:]
        for waiter in waiting { waiter.resume(returning: false) }
    }

    private func accept(_ tcp: NWConnection) async {
        let deadline = Task {
            guard await (try? Task.sleep(for: .seconds(10))) != nil else { return }

            tcp.cancel()
        }
        let requested = try? await handshake(tcp)
        deadline.cancel()
        guard let port = requested else { return tcp.cancel() }

        let reply = { (code: UInt8) in Data([5, code, 0, 1, 0, 0, 0, 0, 0, 0]) }
        guard isConnected, let stream = await open(port, for: tcp) else {
            tcp.send(content: reply(5), completion: .contentProcessed { _ in tcp.cancel() })
            return
        }

        tcp.send(content: reply(0), completion: .idempotent)
        stream.pump()
    }

    private func open(_ port: UInt16, for tcp: NWConnection) async -> TunnelStream? {
        lastID += 1
        let id = lastID
        let stream = TunnelStream(id: id, tcp: tcp, send: send) { [weak self] in self?.streams[id] = nil }
        streams[id] = stream
        let isOpen = await withCheckedContinuation { continuation in
            opening[id] = continuation
            send(.open(id, port: port))
        }
        guard isOpen else {
            streams[id] = nil
            return nil
        }

        return stream
    }

    // Closing instead of refusing a method or password leaves the system nothing to ask the user about.
    private func handshake(_ tcp: NWConnection) async throws -> UInt16 {
        let greeting = try await read(2, from: tcp)
        let methods = try await read(Int(greeting[1]), from: tcp)
        guard greeting[0] == 5, methods.contains(2) else { throw Refusal.notAllowed }

        tcp.send(content: Data([5, 2]), completion: .idempotent)
        let name = try await read(Int(read(2, from: tcp)[1]), from: tcp)
        let secret = try await read(Int(read(1, from: tcp)[0]), from: tcp)
        guard name == Array(username.utf8), secret == Array(password.utf8) else { throw Refusal.notAllowed }

        tcp.send(content: Data([1, 0]), completion: .idempotent)
        let request = try await read(4, from: tcp)
        // WebKit sends names, never addresses, for a host it matched by domain.
        guard request[1] == 1, request[3] == 3 else { throw Refusal.unsupported }

        let target = try await String(decoding: read(Int(read(1, from: tcp)[0]), from: tcp), as: UTF8.self).lowercased()
        guard target == host || target.hasSuffix("." + host) else { throw Refusal.notAllowed }

        return try await read(2, from: tcp).reduce(0) { $0 << 8 | UInt16($1) }
    }

    private func read(_ count: Int, from tcp: NWConnection) async throws -> [UInt8] {
        guard count > 0 else { return [] }

        return try await withCheckedThrowingContinuation { continuation in
            tcp.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, error in
                guard let data, data.count == count else { return continuation.resume(throwing: error ?? .posix(.ECONNRESET)) }

                continuation.resume(returning: Array(data))
            }
        }
    }
}
