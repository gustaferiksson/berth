import BerthCore
import CryptoKit
import Foundation
import os
import WebKit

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
    private(set) var agents: [Agent]?
    private(set) var launchOptions: RemoteLaunchOptions?
    var modelCatalogs: [Agent: [HarnessModel]] = [:]
    @ObservationIgnored var permissionModeCycle: PermissionModeCycle?
    private(set) var sharesFiles = false
    private(set) var takesMoves = false
    private(set) var sharesSimulators = false
    private(set) var pages: [RemotePage] = []
    private(set) var projects: [RemoteProject] = []
    private(set) var changesProjects = false
    private(set) var opensProjects = false
    @ObservationIgnored var sessions: [String: SessionSummary] = [:]
    @ObservationIgnored var live: [LiveSession] = []
    @ObservationIgnored private(set) var roots: [String: String] = [:]
    @ObservationIgnored private(set) var repositories: [String: String] = [:]
    @ObservationIgnored private(set) var tabs: [RemoteTab] = []
    @ObservationIgnored var marks: [String: SessionMarks] = [:]
    @ObservationIgnored private(set) lazy var tunnel = TunnelEntry(host: LoopbackRewrite(machine: machine.id).host) { [weak self] in self?.socket?.send(.data($0.encoded)) { _ in } }
    @ObservationIgnored private(set) var redirects: WKContentRuleList?
    @ObservationIgnored var onTunnel: () -> Void = {}
    @ObservationIgnored var onAccessRequests: ([RemoteAccessRequest]) -> Void = { _ in }
    @ObservationIgnored private(set) var codexUsage: CodexUsage?
    @ObservationIgnored var onCodexUsage: () -> Void = {}
    @ObservationIgnored var onLost: () -> Void = {}
    @ObservationIgnored private var standsByForLiveActivity = false
    @ObservationIgnored var liveActivityClaim: () -> LiveActivityTokens? = { nil }
    @ObservationIgnored var onLiveActivityTokens: (LiveActivityTokens) -> Void = { _ in }
    @ObservationIgnored private(set) var progress = SessionProgress()
    @ObservationIgnored private let token: () async -> String?
    @ObservationIgnored private let onLibrary: (RemoteLibrary, MachineConnection) -> Void
    @ObservationIgnored private let onProgress: () -> Void
    @ObservationIgnored private var unconfirmedMarks: [String: SessionMarks] = [:]
    @ObservationIgnored private var marksSent = 0
    @ObservationIgnored private var surfaces: [String: RemoteSurface] = [:]
    @ObservationIgnored private var uploads: [String: CheckedContinuation<String, any Error>] = [:]
    @ObservationIgnored private(set) var answersCalls = false
    @ObservationIgnored private var projectRequests: [UUID: CheckedContinuation<String?, Never>] = [:]
    @ObservationIgnored private var calls: [UUID: CheckedContinuation<Data?, Never>] = [:]
    @ObservationIgnored private var parts: [UUID: Data] = [:]
    @ObservationIgnored private var watches: [UUID: Watch] = [:]
    @ObservationIgnored private var transcriptWatches: [UUID: ([String]) -> Void] = [:]
    @ObservationIgnored private var socket: URLSessionWebSocketTask?
    @ObservationIgnored private var retry: Task<Void, Never>?
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var lastPong = ContinuousClock.now
    @ObservationIgnored private var hasAskedForLibrary = false
    @ObservationIgnored private var hasLibrary = false
    @ObservationIgnored private var endedTabs: Set<UUID> = []
    @ObservationIgnored private(set) lazy var simulator = SimulatorModel(connection: self)
    @ObservationIgnored var onSimulatorBoot: (_ session: String) -> Void = { _ in }
    @ObservationIgnored private var screens: [UInt32: SimulatorHelperClient] = [:]
    @ObservationIgnored private var lastScreen: UInt32 = 0
    @ObservationIgnored private var simulatorRequests: [UUID: CheckedContinuation<RemoteSimulatorResult, Never>] = [:]

    var id: Machine.ID { machine.id }

    init(machine: Machine, token: @escaping () async -> String?, onLibrary: @escaping (RemoteLibrary, MachineConnection) -> Void, onProgress: @escaping () -> Void) {
        self.machine = machine
        self.token = token
        self.onLibrary = onLibrary
        self.onProgress = onProgress
    }

    func connect() {
        retry?.cancel()
        socket?.cancel(with: .goingAway, reason: nil)
        dropOpenWork()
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
        dropOpenWork()
        state = .unreachable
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
        send(RemoteClientMessage.mac(message))
    }

    func send(_ message: RemoteClientMessage) {
        guard let socket, state == .connected, let data = try? Self.encoder.encode(message) else { return }

        socket.send(.string(String(decoding: data, as: UTF8.self))) { _ in }
    }

    /// Nil when there is nothing there, when the connection is lost, and when that Mac's Berth is too old to answer.
    func ask<Answer: Decodable & Sendable>(_ call: SessionCall, of sessionID: String) async -> Answer? {
        guard let socket, state == .connected, answersCalls else { return nil }

        let id = UUID()
        guard let message = try? Self.encoder.encode(RemoteClientMessage.mac(.session(id: id, sessionID: sessionID, call: call))), message.count <= RemoteLibrary.maxMessageBytes else { return nil }

        let answer = await withCheckedContinuation { continuation in
            calls[id] = continuation
            socket.send(.string(String(decoding: message, as: UTF8.self))) { _ in }
        }
        guard let answer else { return nil }

        return await Self.decoded(answer)
    }

    /// Returns why the other Mac didn't do it.
    func askAboutProject(_ message: (_ request: UUID) -> RemoteClientMessage) async -> String? {
        guard let socket, state == .connected else { return "\(machine.name) is not connected." }

        let id = UUID()
        guard let message = try? Self.encoder.encode(message(id)), message.count <= RemoteLibrary.maxMessageBytes else { return "That is too much to send at once." }

        return await withCheckedContinuation { continuation in
            projectRequests[id] = continuation
            socket.send(.string(String(decoding: message, as: UTF8.self))) { _ in }
            Task {
                try? await Task.sleep(for: .seconds(45))
                projectRequests.removeValue(forKey: id)?.resume(returning: "\(machine.name) didn’t answer. Check the project there before you try again.")
            }
        }
    }

    /// Calls back with the transcripts that change there, and with none after a reconnect, when any may have.
    func watchTranscripts(_ id: UUID, onChange: (([String]) -> Void)?) {
        let wasWatching = !transcriptWatches.isEmpty
        transcriptWatches[id] = onChange
        if answersCalls, wasWatching == transcriptWatches.isEmpty { send(.watchTranscripts(!wasWatching)) }
    }

    /// Copies a file to the other Mac and returns the path it got there.
    func upload(_ file: URL, onProgress: (Double) -> Void = { _ in }) async throws -> String {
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
            try Task.checkCancellation()
            onProgress(Double(offset + chunk.count) / Double(size))
        }
        throw UploadFailure(message: "\(file.lastPathComponent) could not be read.")
    }

    func perform(_ call: MachineCall) async throws -> Data {
        guard let socket, state == .connected else { throw ReviewGitError.elsewhere(message: "\(machine.name) is not connected.") }
        guard sharesFiles else { throw ReviewGitError.elsewhere(message: "Update Berth on \(machine.name) to see its changes and files here.") }

        let id = UUID()
        let messages = try await Self.messages(for: call, id: id)
        for message in messages.dropLast() {
            guard await (try? socket.send(.string(message))) != nil else { throw connectionLost }
        }
        guard self.socket === socket, state == .connected, let last = messages.last else { throw connectionLost }

        let answer = await withCheckedContinuation { continuation in
            calls[id] = continuation
            socket.send(.string(last)) { _ in }
        }
        var data = parts.removeValue(forKey: id) ?? Data()
        guard let answer else { throw (try? JSONDecoder().decode(ReviewGitError.self, from: data)) ?? connectionLost }

        data.append(answer)
        return data
    }

    private var connectionLost: ReviewGitError { .elsewhere(message: "The connection to \(machine.name) was lost.") }

    @concurrent private nonisolated static func messages(for call: MachineCall, id: UUID) async throws -> [String] {
        let data = try JSONEncoder().encode(call)
        guard data.count <= MachineCall.maxBytes else { throw ReviewGitError.elsewhere(message: "That is too much to send at once.") }

        return try stride(from: 0, to: data.count, by: MachineCall.chunkBytes).map { start in
            let end = min(start + MachineCall.chunkBytes, data.count)
            return try String(decoding: encoder.encode(RemoteClientMessage.mac(.request(id: id, chunk: data.subdata(in: start..<end), isLast: end == data.count))), as: UTF8.self)
        }
    }

    /// Reports changes until `unwatch`, and once after every reconnect because changes were missed.
    func watch(_ paths: [String], as id: UUID, latency: TimeInterval, onChange: @escaping ([String]) -> Void) {
        watches[id] = Watch(paths: paths, latency: latency, onChange: onChange)
        if sharesFiles { send(.watch(id: id, paths: paths.map(MachinePath.unwrapped), latency: latency)) }
    }

    func unwatch(_ id: UUID) {
        watches[id] = nil
        if sharesFiles { send(.unwatch(id: id)) }
    }

    func watchSimulators() {
        guard sharesSimulators, UserDefaults.standard.bool(forKey: SimulatorSettings.enabledKey) else { return }

        send(.simulatorWatch)
    }

    func openScreen(of udid: String, for client: SimulatorHelperClient) -> UInt32? {
        guard sharesSimulators else { return nil }

        lastScreen += 1
        screens[lastScreen] = client
        send(.simulatorOpen(stream: lastScreen, udid: udid))
        return lastScreen
    }

    func closeScreen(_ stream: UInt32) {
        guard screens.removeValue(forKey: stream) != nil else { return }

        send(.simulatorClose(stream: stream))
    }

    func simulator(_ action: RemoteSimulatorAction) async -> RemoteSimulatorResult {
        guard sharesSimulators else { return RemoteSimulatorResult(error: "\(machine.name) is not connected.") }

        let id = UUID()
        return await withCheckedContinuation { continuation in
            simulatorRequests[id] = continuation
            send(.simulatorAction(id: id, action: action))
        }
    }

    private func endSimulators() {
        let open = screens.values
        let waiting = simulatorRequests.values
        sharesSimulators = false
        screens = [:]
        simulatorRequests = [:]
        for client in open { client.end("The connection to \(machine.name) was lost") }
        for request in waiting { request.resume(returning: RemoteSimulatorResult(error: "The connection to \(machine.name) was lost.")) }
    }

    private func run(_ socket: URLSessionWebSocketTask) async {
        do {
            while true {
                let received = try await socket.receive()
                if case let .data(data) = received, self.socket === socket {
                    if let frame = TunnelFrame(data) { tunnel.receive(frame) } else if let frame = SimulatorVideoFrame(message: data) { screens[frame.stream]?.receive(frame) }
                }
                guard case let .string(text) = received else { continue }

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
            if state == .connected, standsByForLiveActivity, let claim = liveActivityClaim() { send(.liveActivityClaim(claim)) }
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

    @concurrent private nonisolated static func decoded<Answer: Decodable & Sendable>(_ data: Data) async -> Answer? {
        try? JSONDecoder().decode(Answer.self, from: data)
    }

    func apply(_ message: RemoteServerMessage) {
        switch message {
        case let .sessions(_, _, features, projects):
            guard features?.contains(RemoteLibrary.feature) == true else {
                hasAskedForLibrary = false
                hasLibrary = false
                dropOpenWork()
                state = .refused("Turn on “\(SettingsIndex.entry(.remoteTerminals).title)” in Berth’s Remote settings on \(machine.name).")
                return
            }

            if self.projects != projects ?? [] { self.projects = projects ?? [] }
            let changesProjects = features?.contains(RemoteProjectFeature.name) == true
            if self.changesProjects != changesProjects { self.changesProjects = changesProjects }
            opensProjects = features?.contains(RemoteProjectFeature.openName) == true
            standsByForLiveActivity = features?.contains(RemoteLiveActivityFeature.standbyName) == true
            guard !hasAskedForLibrary else { return }

            hasAskedForLibrary = true
            failures = 0
            sharesFiles = features?.contains(MachineCall.feature) == true
            takesMoves = features?.contains(SessionMove.feature) == true
            state = .connected
            answersCalls = features?.contains(SessionCall.feature) == true
            send(.library)
            if answersCalls { send(.watchProgress) }
            if answersCalls, !transcriptWatches.isEmpty {
                send(.watchTranscripts(true))
                for onChange in transcriptWatches.values { onChange([]) }
            }
            marksSent = 0
            for (id, marks) in unconfirmedMarks { share(marks, of: id) }
            if sharesFiles {
                for (id, watch) in watches {
                    send(.watch(id: id, paths: watch.paths.map(MachinePath.unwrapped), latency: watch.latency))
                    watch.onChange(watch.paths)
                }
            }
            sharesSimulators = features?.contains(RemoteSimulatorState.feature) == true
            watchSimulators()
            if features?.contains(RemoteAccessFeature.name) == true { send(RemoteClientMessage.accessRequests) }
            if features?.contains(RemoteSessionUpdate.feature) == true { send(RemoteClientMessage.sessionUpdates) }
            if features?.contains(RemoteCodexUsageFeature.name) == true { send(RemoteClientMessage.codexUsage) }
            if features?.contains(RemoteLaunchOptions.feature) == true { send(RemoteClientMessage.launchOptions) }
            guard features?.contains(TunnelFrame.feature) == true else { return }

            tunnel.isConnected = true
            Task { await openTunnel() }

        case let .mac(.library(library)):
            let isFirst = !hasLibrary
            hasLibrary = true
            onLibrary(library.located(on: machine.name), self)
            if isFirst { for surface in surfaces.values { surface.reopen() } }

        case let .mac(.terminalOutput(id, data)):
            surfaces[id]?.receive(data)

        case let .mac(.terminalEnded(id, reason)):
            surfaces[id]?.ended(reason)

        case let .mac(.part(id, data)):
            guard calls[id] != nil else { return }

            parts[id, default: Data()].append(data)

        case let .projectResult(request, error):
            projectRequests.removeValue(forKey: request)?.resume(returning: error)

        case let .accessRequests(requests) where state == .connected:
            onAccessRequests(requests)

        case let .launchOptions(options):
            launchOptions = options

        case let .codexUsage(usage):
            codexUsage = usage
            onCodexUsage()

        case let .mac(.liveActivityTokens(tokens)):
            onLiveActivityTokens(tokens)

        case let .mac(.answer(id, value)):
            calls.removeValue(forKey: id)?.resume(returning: value)

        case let .mac(.transcriptsChanged(paths)):
            for onChange in transcriptWatches.values { onChange(paths) }

        case let .mac(.progress(progress)):
            self.progress = progress
            onProgress()

        case let .mac(.changed(id, paths)):
            watches[id]?.onChange(paths.map { MachinePath.wrapped($0, on: machine.name) })

        case let .mac(.simulatorState(state)):
            for session in simulator.mirror(state) { onSimulatorBoot(session) }

        case let .mac(.simulatorResult(id, result)):
            simulatorRequests.removeValue(forKey: id)?.resume(returning: result)

        case let .mac(.simulatorReady(stream, width, height, scale)):
            screens[stream]?.receive(points: CGSize(width: width, height: height), scale: scale)

        case let .mac(.simulatorEnded(stream, reason)):
            screens[stream]?.end(reason)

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
        if agents != library.agents { agents = library.agents }
        let pages = (library.pages ?? []).prefix(RemotePage.maxCount).filter { listed.contains($0.sessionID) && $0.link != nil }
        if self.pages != pages { self.pages = pages }
    }

    private func openTunnel() async {
        if redirects == nil { redirects = await LoopbackRewrite(machine: machine.id).redirects() }
        await tunnel.start()
        onTunnel()
    }

    private func dropOpenWork() {
        endSimulators()
        tunnel.isConnected = false
        onAccessRequests([])
        let waiting = (uploads: uploads.values, calls: calls.values, projects: projectRequests.values)
        uploads = [:]
        calls = [:]
        projectRequests = [:]
        sharesFiles = false
        takesMoves = false
        for upload in waiting.uploads { upload.resume(throwing: UploadFailure(message: "The connection to \(machine.name) was lost.")) }
        for call in waiting.calls { call.resume(returning: nil) }
        for request in waiting.projects { request.resume(returning: "The connection to \(machine.name) was lost. Check the project there before you try again.") }
        guard !live.isEmpty else { return }

        live = []
        progress = SessionProgress()
        onLost()
    }
}
