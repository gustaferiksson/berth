import BerthCore
import CryptoKit
import Foundation
import os

private let machineLog = Logger(subsystem: Bundle.main.bundleIdentifier ?? "dev.gustaf.berth", category: "machines")

@Observable
final class MachineConnection: Identifiable {
    enum State: Equatable {
        case connecting, connected, unreachable
        case refused(String)
    }

    struct UploadFailure: Error {
        let message: String
    }

    private struct Watch {
        let paths: [String]
        let latency: TimeInterval
        let onChange: ([String]) -> Void
    }

    private static let retryDelays = [1, 2, 3, 5, 10, 20, 30]
    // Escaped slashes can double base64, past what the server takes in one message.
    private nonisolated static let encoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return encoder
    }()

    let machine: Machine
    private(set) var state = State.connecting
    private(set) var home: String?
    private(set) var takesCalls = false
    @ObservationIgnored var sessions: [String: SessionSummary] = [:]
    @ObservationIgnored var live: [LiveSession] = []
    @ObservationIgnored private(set) var roots: [String: String] = [:]
    @ObservationIgnored private(set) var repositories: [String: String] = [:]
    @ObservationIgnored private(set) var tabs: [RemoteTab] = []
    @ObservationIgnored var marks: [String: SessionMarks] = [:]
    @ObservationIgnored private let token: () async -> String?
    @ObservationIgnored private let onLibrary: (RemoteLibrary, MachineConnection) -> Void
    @ObservationIgnored private var unconfirmedMarks: [String: SessionMarks] = [:]
    @ObservationIgnored private var marksSent = 0
    @ObservationIgnored private var surfaces: [String: RemoteSurface] = [:]
    @ObservationIgnored private var uploads: [String: CheckedContinuation<String, any Error>] = [:]
    @ObservationIgnored private var calls: [String: CheckedContinuation<Data, any Error>] = [:]
    @ObservationIgnored private var replies: [String: Data] = [:]
    @ObservationIgnored private var watches: [String: Watch] = [:]
    @ObservationIgnored private var socket: URLSessionWebSocketTask?
    @ObservationIgnored private var retry: Task<Void, Never>?
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var lastPong = ContinuousClock.now
    @ObservationIgnored private var hasAskedForLibrary = false
    @ObservationIgnored private var hasLibrary = false
    @ObservationIgnored private var endedTabs: Set<UUID> = []

    var id: Machine.ID { machine.id }

    init(machine: Machine, token: @escaping () async -> String?, onLibrary: @escaping (RemoteLibrary, MachineConnection) -> Void) {
        self.machine = machine
        self.token = token
        self.onLibrary = onLibrary
    }

    func connect() {
        retry?.cancel()
        socket?.cancel(with: .goingAway, reason: nil)
        failPending()
        state = .connecting
        let socket = URLSession.shared.webSocketTask(with: machine.url)
        socket.maximumMessageSize = 64 << 20
        self.socket = socket
        hasAskedForLibrary = false
        hasLibrary = false
        socket.resume()
        Task { await run(socket) }
        Task { await watch(socket) }
    }

    func disconnect() {
        retry?.cancel()
        let open = socket
        socket = nil
        open?.cancel(with: .goingAway, reason: nil)
        failPending()
    }

    func reconnectIfNeeded() {
        if case .unreachable = state { connect() }
    }

    func add(_ surface: RemoteSurface) {
        surfaces[surface.id] = surface
    }

    /// True once this connection's first library is in, which shows what still runs there.
    var isReady: Bool { state == .connected && hasLibrary }

    /// Marks set here win over the ones in libraries that left the other Mac before it had them.
    func share(_ marks: SessionMarks, of sessionID: String) {
        self.marks[sessionID] = marks
        unconfirmedMarks[sessionID] = marks
        guard state == .connected else { return }

        marksSent += 1
        send(.marks(sessionID: sessionID, marks: marks))
    }

    func remove(_ surface: RemoteSurface) {
        if surfaces[surface.id] === surface { surfaces[surface.id] = nil }
    }

    /// Ends a tab on the other Mac. Lists sent before it got there still hold the tab, so they are not believed.
    func end(_ surface: RemoteSurface) {
        guard state == .connected else { return }

        let tab = surface.tabID ?? UUID(uuidString: surface.id)
        send(.terminalClose(id: surface.id, endsTab: false))
        send(.terminalClose(id: tab?.uuidString ?? surface.id, endsTab: true))
        if let tab { endedTabs.insert(tab) }
    }

    func send(_ message: MacClientMessage) {
        guard let socket, state == .connected, let data = try? Self.encoder.encode(RemoteClientMessage.mac(message)) else { return }

        socket.send(.string(String(decoding: data, as: UTF8.self))) { _ in }
    }

    /// Copies a file to the other Mac and returns the path it got there.
    func upload(_ file: URL) async throws -> String {
        guard let socket, state == .connected else { throw UploadFailure(message: "\(machine.name) is not connected.") }

        let id = UUID().uuidString
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let size = try Int(handle.seekToEnd())
        try handle.seek(toOffset: 0)
        for offset in stride(from: 0, to: max(size, 1), by: RemoteUpload.chunkBytes) {
            let chunk = try await Task.detached { try handle.read(upToCount: RemoteUpload.chunkBytes) ?? Data() }.value
            let isLast = offset + chunk.count >= size
            let message = try Self.encoder.encode(RemoteClientMessage.upload(id: id, name: file.lastPathComponent, offset: offset, chunk: chunk, isLast: isLast))
            guard !isLast else {
                return try await withCheckedThrowingContinuation { continuation in
                    uploads[id] = continuation
                    socket.send(.string(String(decoding: message, as: UTF8.self))) { _ in }
                }
            }

            try await socket.send(.string(String(decoding: message, as: UTF8.self)))
        }
        throw UploadFailure(message: "\(file.lastPathComponent) could not be read.")
    }

    func perform(_ call: MachineCall) async throws -> Data {
        guard let socket, state == .connected else { throw ReviewGitError.elsewhere(message: "\(machine.name) is not connected.") }
        guard takesCalls else { throw ReviewGitError.elsewhere(message: "Update Berth on \(machine.name) to see its changes and files here.") }

        let id = UUID().uuidString
        let messages = try await Self.messages(for: call, id: id)
        for message in messages.dropLast() {
            guard await (try? socket.send(.string(message))) != nil else { throw connectionLost }
        }
        guard self.socket === socket, state == .connected, let last = messages.last else { throw connectionLost }

        return try await withCheckedThrowingContinuation { continuation in
            calls[id] = continuation
            socket.send(.string(last)) { _ in }
        }
    }

    private var connectionLost: ReviewGitError { .elsewhere(message: "The connection to \(machine.name) was lost.") }

    @concurrent private nonisolated static func messages(for call: MachineCall, id: String) async throws -> [String] {
        let data = try JSONEncoder().encode(call)
        guard data.count <= MachineCall.maxBytes else { throw ReviewGitError.elsewhere(message: "That is too much to send at once.") }

        return try stride(from: 0, to: data.count, by: MachineCall.chunkBytes).map { start in
            let end = min(start + MachineCall.chunkBytes, data.count)
            return try String(decoding: encoder.encode(RemoteClientMessage.mac(.request(id: id, chunk: data.subdata(in: start..<end), isLast: end == data.count))), as: UTF8.self)
        }
    }

    /// Reports changes until `unwatch`, and once after every reconnect because changes were missed.
    func watch(_ paths: [String], as id: String, latency: TimeInterval, onChange: @escaping ([String]) -> Void) {
        watches[id] = Watch(paths: paths, latency: latency, onChange: onChange)
        if takesCalls { send(.watch(id: id, paths: paths.map(MachinePath.unwrapped), latency: latency)) }
    }

    func unwatch(_ id: String) {
        watches[id] = nil
        if takesCalls { send(.unwatch(id: id)) }
    }

    private func run(_ socket: URLSessionWebSocketTask) async {
        do {
            while true {
                guard case let .string(text) = try await socket.receive() else { continue }

                let message = try await Self.decoded(text)
                guard self.socket === socket else { return }
                guard case let .challenge(nonce) = message else {
                    apply(message)
                    continue
                }
                guard let token = await token() else {
                    disconnect()
                    state = .refused("The key for \(machine.name) is missing. Remove it in Settings and add it again.")
                    return
                }

                let hmac = Data(HMAC<SHA256>.authenticationCode(for: nonce, using: SymmetricKey(data: Data(token.utf8))))
                try await socket.send(.string(String(decoding: JSONEncoder().encode(RemoteClientMessage.auth(hmac: hmac)), as: UTF8.self)))
            }
        } catch {
            guard self.socket === socket else { return }

            machineLog.notice("closed, code \(socket.closeCode.rawValue), \(error.localizedDescription, privacy: .public)")
            disconnect()
            guard socket.closeCode != .policyViolation else {
                state = .refused("\(machine.name) no longer accepts this link. Copy a new one there and add it again.")
                return
            }

            state = .unreachable
            let delay = Self.retryDelays[min(failures, Self.retryDelays.count - 1)]
            failures += 1
            retry = Task {
                guard await (try? Task.sleep(for: .seconds(delay))) != nil else { return }

                connect()
            }
        }
    }

    // A Mac that sleeps or loses its network never closes the socket. Only an unanswered ping shows it.
    private func watch(_ socket: URLSessionWebSocketTask) async {
        while self.socket === socket {
            let sent = ContinuousClock.now
            socket.sendPing { [weak self] error in
                guard error == nil else { return }

                Task { @MainActor in self?.lastPong = .now }
            }
            try? await Task.sleep(for: .seconds(12))
            if self.socket === socket, lastPong < sent { socket.cancel(with: .abnormalClosure, reason: nil) }
        }
    }

    @concurrent private nonisolated static func decoded(_ text: String) async throws -> RemoteServerMessage {
        try JSONDecoder().decode(RemoteServerMessage.self, from: Data(text.utf8))
    }

    private func apply(_ message: RemoteServerMessage) {
        switch message {
        case let .sessions(_, _, features):
            guard features?.contains(RemoteLibrary.feature) == true else {
                hasAskedForLibrary = false
                failPending()
                state = .refused("Turn on “\(SettingsIndex.entry(.remoteTerminals).title)” in Berth’s Remote settings on \(machine.name).")
                return
            }
            guard !hasAskedForLibrary else { return }

            hasAskedForLibrary = true
            failures = 0
            takesCalls = features?.contains(MachineCall.feature) == true
            state = .connected
            send(.library)
            marksSent = 0
            for (id, marks) in unconfirmedMarks { share(marks, of: id) }
            guard takesCalls else { return }

            for (id, watch) in watches {
                send(.watch(id: id, paths: watch.paths.map(MachinePath.unwrapped), latency: watch.latency))
                watch.onChange(watch.paths)
            }

        case let .mac(.library(library)):
            let isFirst = !hasLibrary
            hasLibrary = true
            onLibrary(library.located(on: machine.name), self)
            if isFirst { for surface in surfaces.values { surface.reopen() } }

        case let .mac(.terminalOutput(id, data)):
            surfaces[id]?.receive(data)

        case let .mac(.terminalEnded(id, reason)):
            surfaces[id]?.ended(reason)

        case let .mac(.reply(id, chunk, isLast, failure)):
            guard let call = calls[id] else { return }

            replies[id, default: Data()].append(chunk)
            guard isLast else { return }

            calls[id] = nil
            let data = replies.removeValue(forKey: id) ?? Data()
            if let failure { call.resume(throwing: failure) } else { call.resume(returning: data) }

        case let .mac(.changed(id, paths)):
            watches[id]?.onChange(paths.map { MachinePath.wrapped($0, on: machine.name) })

        case let .uploaded(id, error, path):
            let upload = uploads.removeValue(forKey: id)
            if let path { upload?.resume(returning: path) } else { upload?.resume(throwing: UploadFailure(message: error ?? "The file could not be copied.")) }

        default:
            return
        }
    }

    func take(_ library: RemoteLibrary) {
        let listed = Set(library.sessionIDs)
        sessions = sessions.filter { listed.contains($0.key) }.merging(library.changed.map { ($0.id, $0) }) { $1 }
        live = library.live
        roots = library.roots
        repositories = library.repositories
        tabs = library.tabs.filter { !endedTabs.contains($0.id) }
        if library.marksReceived >= marksSent { unconfirmedMarks = [:] }
        marks = library.marks.merging(unconfirmedMarks.filter { listed.contains($0.key) }) { $1 }
        if home != library.home { home = library.home }
    }

    private func failPending() {
        let waiting = uploads.values
        let asked = calls.values
        uploads = [:]
        calls = [:]
        replies = [:]
        takesCalls = false
        for upload in waiting { upload.resume(throwing: UploadFailure(message: "The connection to \(machine.name) was lost.")) }
        for call in asked { call.resume(throwing: connectionLost) }
    }
}
