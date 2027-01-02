import AppKit
import BerthCore
import BerthUI
import CryptoKit
import Foundation
import Network
import Observation
import os

nonisolated let remoteLog = Logger(subsystem: "dev.gustaf.berth", category: "remote")

@Observable
final class RemoteServer {
    static let enabledKey = "remoteEnabled"
    static let tokenKey = "remoteToken"

    #if DEBUG
    static let port = UInt16(UserDefaults.standard.string(forKey: "snapshotRemotePort") ?? "") ?? 7878
    #else
    static let port: UInt16 = 7878
    #endif

    private var items: RemoteItemHandler {
        let store = store
        return RemoteItemHandler(
            repositories: { await MainActor.run { store.knownRepositories } },
            list: { query, cursor in await Task.detached { PullRequestStatus.itemList(query, after: cursor) }.value },
            page: { repository, number in await Task.detached { PullRequestStatus.page(repository: repository, number: number, includesProjects: false) }.value },
            perform: { arguments in
                await Task.detached {
                    guard case let .failure(failure) = PullRequestStatus.perform(arguments) else { return nil }

                    return failure.message
                }.value
            }
        )
    }

    private struct Client {
        let connection: NWConnection
        let nonce: Data
        var isAuthenticated = false
        var sessionID: String?
        var transcript: URL?
        var end: Int?
        var queue: [String] = []
        var activity = TranscriptActivity(scope: .sinceLastCompaction)
        var agentLogs: [String: AgentLog] = [:]
        var sentActivity: RemoteActivity?
        var sentErrorIDs: Set<String> = []
        var delegateCalls = DelegateCalls()
        var readingSessionID: String?
        var isReadingEarlier = false
        var needsRead = false
        var searchQuery: String?
        var wantsPlanUsage = false
        var wantsCodexUsage = false
        var wantsAntigravityUsage = false
        var wantsAccess = false
        var wantsSimulators = false
        var lastSimulators: RemoteSimulatorState?
        var library: [String: SessionSummary]?
        var lastLibrary: RemoteLibrary?
        var isSendingLibrary = false
        var marksReceived = 0
        var watchesTranscripts = false
        var watchesProgress = false
        var lastProgress: SessionProgress?
        var browserSession: String?
        var browserTabs: Data?
        var wantsSessionUpdates = false
        var wantsMoveMacs = false
        var sentSessions: (groups: [RemoteGroup], folders: [String], features: [String]?, projects: [RemoteProject]?)?
    }

    private struct Upload {
        let file: URL
        let owner: ObjectIdentifier
        var size = 0
        var isComplete = false
    }

    static let uploadsDirectory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appending(path: "\(Bundle.main.bundleIdentifier ?? "dev.gustaf.berth")/RemoteUploads")

    private(set) var failure: String?
    private var usageFeatures: [String] = []
    private var moveMacs: [RemoteMoveMac] = []
    private var isPushConfigured = false
    private var sharesTerminals = false
    @ObservationIgnored let push: RemotePush
    @ObservationIgnored private let terminals: RemoteTerminals
    @ObservationIgnored private let simulators: RemoteSimulators
    @ObservationIgnored private let sessions: RemoteSessions
    @ObservationIgnored private let calls: RemoteCalls
    @ObservationIgnored private unowned let store: Store
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var watcher: FileWatcher?
    @ObservationIgnored private var clients: [ObjectIdentifier: Client] = [:]
    @ObservationIgnored private var isObservingSessions = false
    @ObservationIgnored private var lastPlanUsage: PlanUsage?
    @ObservationIgnored private var lastCodexUsage: CodexUsage?
    @ObservationIgnored private var lastAntigravityUsage: AntigravityUsage?
    @ObservationIgnored private var lastAccess: Data?
    @ObservationIgnored private var libraryObservation = 0
    @ObservationIgnored private var simulatorObservation = 0
    @ObservationIgnored private var progressObservation = 0
    @ObservationIgnored private var announcedAccess: Set<String> = []
    @ObservationIgnored private var defaultsObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var token = ""
    @ObservationIgnored private var uploads: [String: Upload] = [:]
    @ObservationIgnored private var reviewChanges: [String: ReviewChanges] = [:]
    @ObservationIgnored private let imageCache = NSCache<NSString, NSData>()
    @ObservationIgnored private var imageLines: [String: [String: Range<Int>]] = [:]
    @ObservationIgnored private var activities: [URL: (activity: TranscriptActivity, logs: [String: AgentLog])] = [:]
    @ObservationIgnored private var imageLoads: [String: Task<Data?, Never>] = [:]
    @ObservationIgnored private var pullRequestLoads: [String: (task: Task<(detail: PullRequestDetail, preview: ItemPreview?)?, Never>, date: Date)] = [:]
    @ObservationIgnored private var pullRequestSources: [String: PullRequestSource] = [:]

    private struct PullRequestSource {
        let root: String
        let base: String
        let head: String
        let files: [ReviewFile]
    }

    init(store: Store) {
        self.store = store
        push = RemotePush(store: store)
        terminals = RemoteTerminals(store: store)
        simulators = RemoteSimulators(store: store)
        sessions = RemoteSessions(store: store)
        calls = RemoteCalls(store: store)
        imageCache.totalCostLimit = 64 << 20
    }

    static func makeToken() -> String {
        Data((0..<24).map { _ in UInt8.random(in: .min ... .max) }).base64EncodedString()
    }

    func isViewed(_ tab: Tab.ID) -> Bool {
        terminals.isViewed(tab)
    }

    func update() {
        let token = UserDefaults.standard.string(forKey: Self.tokenKey) ?? ""
        guard UserDefaults.standard.bool(forKey: Self.enabledKey), !token.isEmpty else { return stop() }

        if token != self.token {
            for client in clients.values { client.connection.cancel() }
            if !self.token.isEmpty { push.forgetDevices() }
            self.token = token
        }
        guard listener == nil else { return }

        let websocket = NWProtocolWebSocket.Options()
        websocket.autoReplyPing = true
        websocket.maximumMessageSize = RemoteLibrary.maxMessageBytes
        websocket.setClientRequestHandler(.main) { _, headers in
            NWProtocolWebSocket.Response(status: headers.contains { $0.name.caseInsensitiveCompare("Origin") == .orderedSame } ? .reject : .accept, subprotocol: nil)
        }
        let parameters = NWParameters.tcp
        parameters.defaultProtocolStack.applicationProtocols.insert(websocket, at: 0)
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: Self.port)!)
        let listener: NWListener
        do {
            listener = try NWListener(using: parameters)
        } catch {
            failure = "Couldn’t listen on port \(Self.port): \(error)"
            return updateLater()
        }

        listener.newConnectionHandler = { [weak self] connection in
            MainActor.assumeIsolated { self?.accept(connection) }
        }
        listener.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                switch state {
                case .ready:
                    self?.failure = nil

                case let .failed(error), let .waiting(error):
                    print("remote: listener failed: \(error)")
                    self?.stop()
                    self?.failure = "Couldn’t listen on port \(Self.port): \(error)"
                    self?.updateLater()

                default:
                    break
                }
            }
        }
        listener.start(queue: .main)
        self.listener = listener
        let paths = [
            Store.claudeDirectory.appending(path: "projects"),
            Store.codexDirectory.appending(path: "sessions"),
            Store.antigravityDirectory.appending(path: "brain"),
        ]
        watcher = FileWatcher(paths: paths.map(\.path), latency: 0.3) { [weak self] paths in
            guard let self else { return }

            streamTranscripts()
            for client in clients.values where sharesTerminals && client.watchesTranscripts { terminals.send(.transcriptsChanged(paths: paths), to: client.connection) }
        }
        defaultsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: UserDefaults.standard, queue: nil) { [weak self] _ in
            Task { @MainActor in self?.updateOptionalFeatures() }
        }
        updateOptionalFeatures()
        observeSessions()
        observeUsage()
        observeMoveMacs()
        observeAccess()
        observeBrowserTabs()
        observeScreenApprovals()
        observeLibrary()
    }

    private func updateLater() {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            self?.update()
        }
    }

    private func stop() {
        terminals.leaveAll()
        simulators.closeAll()
        sessions.forget()
        calls.leaveAll()
        listener?.cancel()
        listener = nil
        watcher = nil
        if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
        defaultsObserver = nil
        lastPlanUsage = nil
        lastCodexUsage = nil
        lastAntigravityUsage = nil
        failure = nil
        for client in clients.values { client.connection.cancel() }
        clients = [:]
    }

    private func accept(_ connection: NWConnection) {
        guard clients.values.count(where: { !$0.isAuthenticated }) < 4 else { return connection.cancel() }

        let id = ObjectIdentifier(connection)
        let nonce = Data((0..<32).map { _ in UInt8.random(in: .min ... .max) })
        clients[id] = Client(connection: connection, nonce: nonce)
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                if case .failed = state { connection.cancel() }
                if case .cancelled = state {
                    self?.clients[id] = nil
                    self?.terminals.leaveAll(of: id)
                    self?.calls.leaveAll(of: id)
                    self?.simulators.closeAll(of: id)
                    for (upload, entry) in self?.uploads ?? [:] where entry.owner == id && !entry.isComplete { self?.discardUpload(upload) }
                }
            }
        }
        connection.start(queue: .main)
        send(try? JSONEncoder().encode(RemoteServerMessage.challenge(nonce: nonce)), to: connection)
        receive(on: connection)
        Task {
            try? await Task.sleep(for: .seconds(10))
            if clients[id]?.isAuthenticated == false { connection.cancel() }
        }
    }

    private func receive(on connection: NWConnection) {
        connection.receiveMessage { [weak self] data, context, _, error in
            // Pings arrive here too, even though autoReplyPing answers them.
            let opcode = (context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata)?.opcode
            MainActor.assumeIsolated {
                guard let self, error == nil, let data, !data.isEmpty, self.clients[ObjectIdentifier(connection)] != nil else { return connection.cancel() }

                if opcode == .binary, self.clients[ObjectIdentifier(connection)]?.isAuthenticated == true, let frame = TunnelFrame(data) {
                    self.terminals.receive(frame, from: connection)
                } else if opcode != .ping, opcode != .pong {
                    self.handle(data, from: connection)
                }
                self.receive(on: connection)
            }
        }
    }

    // swiftlint:disable:next cyclomatic_complexity
    private func handle(_ data: Data, from connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        guard let client = clients[id] else { return connection.cancel() }
        guard client.isAuthenticated else {
            guard !token.isEmpty, data.count <= 256,
                  case let .auth(hmac)? = try? JSONDecoder().decode(RemoteClientMessage.self, from: data),
                  HMAC<SHA256>.isValidAuthenticationCode(hmac, authenticating: client.nonce, using: SymmetricKey(data: Data(token.utf8)))
            else {
                let metadata = NWProtocolWebSocket.Metadata(opcode: .close)
                metadata.closeCode = .protocolCode(.policyViolation)
                return connection.send(content: nil, contentContext: NWConnection.ContentContext(identifier: "close", metadata: [metadata]), isComplete: true, completion: .contentProcessed { _ in connection.cancel() })
            }

            clients[id]?.isAuthenticated = true
            let began = ContinuousClock.now
            sendSessions(sessionsMessage, to: id)
            remoteLog.info("sessions list for new client built in \(Int((ContinuousClock.now - began) / .milliseconds(1))) ms")
            if !isObservingSessions { observeSessions() }
            Task { await loadModelCatalogs(thenSessionsTo: id) }
            return
        }
        guard let message = try? JSONDecoder().decode(RemoteClientMessage.self, from: data) else { return connection.cancel() }

        switch message {
        case .auth:
            return

        case let .subscribe(sessionID):
            remoteLog.info("subscribe received for \(sessionID, privacy: .public)")
            clients[id]?.sessionID = sessionID
            clients[id]?.transcript = nil
            clients[id]?.end = nil
            Task { await streamTranscript(to: id) }

        case let .projectPrompt(project, request, text):
            Task { await send(try? JSONEncoder().encode(RemoteServerMessage.projectResult(request: request, error: submit(text, toProject: project))), to: connection) }

        case let .createProject(request, folder, agent):
            Task { await finishProject(request, error: createProject(in: folder, agent: agent), for: connection) }

        case let .openProject(request, project):
            Task { await finishProject(request, error: openProject(project), for: connection) }

        case let .removeProject(request, project):
            Task {
                let project = store.localProjectsEnabled ? store.folderProjects.first { $0.id == project } : nil
                let error = if let project { await store.remove(.here(project)) } else { "Project unavailable." }
                finishProject(request, error: error, for: connection)
            }

        case let .prompt(sessionID, text, attachments):
            Task { await submit(text, attachments: attachments ?? [], in: sessionID, from: connection) }

        case let .key(sessionID, key, waitingFor, waitingSince):
            press(key, in: sessionID, answering: waitingFor, since: waitingSince, from: connection)

        case let .answerText(sessionID, text, waitingFor, waitingSince):
            guard case let .refused(message) = store.pasteAnswer(text, in: sessionID, answering: waitingFor, since: waitingSince) else { return }

            send(try? JSONEncoder().encode(RemoteServerMessage.notice(message: message)), to: connection)

        case let .files(sessionID, query):
            Task { await sendFiles(matching: query, of: sessionID, to: connection) }

        case let .earlier(sessionID, before):
            Task { await sendEarlier(before: before, of: sessionID, to: id) }

        case let .permissionMode(sessionID, target):
            Task { await setPermissionMode(target, in: sessionID, from: connection) }

        case let .setting(sessionID, setting, current):
            Task { await change(setting, from: current, in: sessionID, from: connection) }

        case let .newSession(folder, prompt):
            Task { await startSession(RemoteSessionStart(folder: folder, prompt: prompt), from: connection) }

        case let .startSession(start):
            Task { await startSession(start, from: connection) }

        case .inbox:
            Task { await sendInbox(to: connection) }

        case .itemScopes, .itemList, .itemPage, .itemAction:
            let items = items
            Task { await send(items.respond(to: message).flatMap { try? JSONEncoder().encode($0) }, to: connection) }

        case let .startItem(kind, repository, number):
            Task { await startItem(kind, repository: repository, number: number, from: connection) }

        case .launchOptions:
            send(try? JSONEncoder().encode(RemoteServerMessage.launchOptions(launchOptions)), to: connection)
            Task {
                for agent in remoteAgents { await store.loadLaunchModels(agent) }
                send(try? JSONEncoder().encode(RemoteServerMessage.launchOptions(launchOptions)), to: connection)
            }

        case let .session(sessionID, action):
            perform(action, on: sessionID, from: connection)

        case .refresh:
            store.refresh()
            store.refreshPullRequests()
            clients[id]?.sentSessions = nil
            sendSessions(sessionsMessage, to: id)

        case let .upload(uploadID, name, offset, chunk, isLast):
            receiveUpload(uploadID, name: name, offset: offset, chunk: chunk, isLast: isLast, from: connection)

        case let .pullRequest(sessionID, number):
            Task { await sendPullRequest(of: sessionID, number: number, to: connection) }

        case let .pullRequestFiles(sessionID, number, offset):
            Task { await sendPullRequestFiles(of: sessionID, number: number, offset: offset, to: connection) }

        case let .pullRequestDiff(sessionID, number, path):
            Task { await sendPullRequestDiff(of: path, number: number, in: sessionID, to: connection) }

        case let .pullRequestCommits(sessionID, number):
            Task { await sendPullRequestCommits(of: sessionID, number: number, to: connection) }

        case let .unlinkPullRequest(sessionID, url):
            guard let link = PullRequestLink.parse(url.absoluteString) else { return }

            store.setUnlinked(true, link, of: [sessionID], undoManager: nil)

        case let .editedFile(sessionID, path):
            Task { await sendEditedFile(path, in: sessionID, to: connection) }

        case let .toolOutput(sessionID, toolID):
            Task { await sendToolOutput(toolID, in: sessionID, to: connection) }

        case let .search(query):
            Task { await search(query, for: id) }

        case let .changes(sessionID):
            Task { await sendChanges(of: sessionID, to: connection) }

        case .usage:
            clients[id]?.wantsPlanUsage = true
            Task {
                await store.refreshPlanUsage()
                send(try? JSONEncoder().encode(RemoteServerMessage.usage(store.planUsage)), to: connection)
            }

        case .codexUsage:
            clients[id]?.wantsCodexUsage = true
            Task {
                await store.refreshCodexUsage()
                send(try? JSONEncoder().encode(RemoteServerMessage.codexUsage(store.codexUsage)), to: connection)
            }

        case .antigravityUsage:
            guard usageFeatures.contains(RemoteAntigravityUsageFeature.name) else { return }

            clients[id]?.wantsAntigravityUsage = true
            Task {
                await store.refreshAntigravityUsage()
                guard usageFeatures.contains(RemoteAntigravityUsageFeature.name) else { return }

                send(try? JSONEncoder().encode(RemoteServerMessage.antigravityUsage(store.antigravityUsage)), to: connection)
            }

        case let .changeDiff(sessionID, path, isCommitted):
            Task { await sendChangeDiff(of: path, isCommitted: isCommitted, in: sessionID, to: connection) }

        case let .taskDetail(sessionID, taskID):
            Task { await sendTaskDetail(taskID, in: sessionID, to: id) }

        case let .image(sessionID, imageID, variant):
            Task { await sendImage(imageID, variant: variant, in: sessionID, to: connection) }

        case let .pushToken(token, isSandbox):
            push.register(token: token, isSandbox: isSandbox)

        case let .liveActivityStartToken(token, isSandbox, isStandby):
            push.registerStartToken(token, isSandbox: isSandbox, isStandby: isStandby == true)

        case let .liveActivityUpdateToken(token, isSandbox):
            push.registerUpdateToken(token, isSandbox: isSandbox)

        case .liveActivityEnded:
            push.endActivity()

        case let .pushPreferences(token, muted):
            push.setMuted(muted, for: token)

        case .accessRequests:
            clients[id]?.wantsAccess = true
            send(try? JSONEncoder().encode(RemoteServerMessage.accessRequests(accessRequests.map(\.remote))), to: connection)

        case let .browserTabs(sessionID):
            clients[id]?.browserSession = sessionID
            clients[id]?.browserTabs = nil
            sendBrowserTabs()

        case let .browserCookies(sessionID, tabID, hosts, cookies):
            Task {
                let outcome = await store.browser.applyPhoneCookies(cookies, hosts: hosts, tabID: tabID, in: sessionID)
                send(try? JSONEncoder().encode(RemoteServerMessage.browserCookiesApplied(sessionID: sessionID, applied: outcome.accepted.count, refused: outcome.refused)), to: connection)
            }

        case let .accessDecision(requestID, isAllowed):
            guard let pending = accessRequests.first(where: { $0.remote.id == requestID }) else { return }

            pending.access.resolve(pending.request, with: isAllowed ? .allowed : .denied)

        case let .blocked(sessionID, reason, date):
            recordBlocked(reason, in: sessionID, at: date)

        case .sessionUpdates:
            clients[id]?.wantsSessionUpdates = true

        case .moveMacs:
            clients[id]?.wantsMoveMacs = true
            send(try? JSONEncoder().encode(RemoteServerMessage.moveMacs(moveMacs)), to: connection)

        case let .moveSession(sessionID, machine):
            Task { await move(sessionID, to: MoveTarget(machine: machine), from: connection) }

        case let .mac(message):
            guard RemoteTerminals.isShared else { return }

            switch message {
            case .library:
                clients[id]?.library = [:]
                clients[id]?.lastLibrary = nil
                observeLibrary()

            case let .session(callID, sessionID, call):
                Task { await send(sessions.answer(call, id: callID, of: sessionID), to: connection) }

            case let .watchTranscripts(isOn):
                clients[id]?.watchesTranscripts = isOn

            case .watchProgress:
                clients[id]?.watchesProgress = true
                observeProgress()

            case .request, .watch, .unwatch:
                calls.handle(message, from: connection)

            case .simulatorWatch:
                clients[id]?.wantsSimulators = true
                clients[id]?.lastSimulators = nil
                Task {
                    await store.localSimulator.detect()
                    // Without Xcode, xcrun asks to install the developer tools.
                    if store.localSimulator.hasSimctl { await store.localSimulator.refresh() }
                    observeSimulators()
                }

            case .simulatorAction, .simulatorOpen, .simulatorShown, .simulatorInput, .simulatorClose:
                simulators.handle(message, from: connection)

            case let .liveActivityClaim(claim):
                if let newer = push.standBy(for: claim) { send(try? JSONEncoder().encode(RemoteServerMessage.mac(.liveActivityTokens(newer))), to: connection) }

            case .marks:
                clients[id]?.marksReceived += 1
                terminals.handle(message, from: connection)

            default:
                terminals.handle(message, from: connection)
            }

        case let .commands(sessionID):
            Task { await sendCommands(of: sessionID, to: connection) }

        case let .subagentTranscript(sessionID, taskID):
            Task { await sendSubagentTranscript(taskID, in: sessionID, to: id) }

        case let .stopTask(sessionID, taskID):
            Task { await stopTask(taskID, in: sessionID, from: id) }
        }
    }

    private func stopTask(_ taskID: String, in sessionID: String, from id: ObjectIdentifier) async {
        guard let connection = clients[id]?.connection, clients[id]?.sessionID == sessionID else { return }

        let notify = { (message: String) in self.send(try? JSONEncoder().encode(RemoteServerMessage.notice(message: message)), to: connection) }
        if let session = store.tab(forSession: sessionID), let terminal = store.runningTerminalTasks(of: session.id).first(where: { $0.id == taskID }), let terminalID = UUID(uuidString: terminal.id) {
            store.close(terminalID, stopsTask: true)
            return
        }
        let agent = store.sessionsByID[sessionID]?.agent ?? store.tab(forSession: sessionID)?.agent ?? .claude
        guard agent.harness.usesTranscriptActivity else { return notify("Tasks can’t be stopped from here for \(agent.harness.name) sessions") }

        let tasks = await store.backgroundTasks(ofSession: sessionID)
        guard let task = tasks.first(where: { ($0.id == taskID || $0.toolUseID == taskID) && $0.status == .running }) else { return notify("That task already finished") }

        if task.kind == .shell {
            guard await store.stopShell(task, in: sessionID) else { return notify("Berth can’t identify this shell’s process, so it wasn’t stopped") }

            return
        }
        switch store.subagentStop(for: task, in: sessionID, among: tasks) {
        case .subagent, .monitor:
            let isStopped = { self.clients[id]?.sentActivity?.tasks.contains { $0.id == task.id || $0.toolUseID == task.id } != true }
            guard case let .refused(message) = await store.stopSubagentThroughTasksDialog(task, in: sessionID, among: tasks, isStopped: isStopped) else { return }

            notify(message)

        case .turn:
            notify("The agent is working, so this can’t be stopped on its own. Interrupt the session to stop the whole turn.")

        case nil:
            notify("This \(task.kind == .monitor ? "monitor" : "subagent") can’t be stopped from here right now")
        }
    }

    private func sendCommands(of sessionID: String, to connection: NWConnection) async {
        let session = store.sessionsByID[sessionID]
        let tab = store.tab(forSession: sessionID)
        guard let folder = session?.cwd ?? tab?.cwd, let harness = (session?.agent ?? tab?.agent)?.harness, harness.supports(.remote) else { return }

        let data = await Task.detached {
            let home = FileManager.default.homeDirectoryForCurrentUser
            let commands = SlashCommand.load(home: home, folder: URL(filePath: folder, directoryHint: .isDirectory), harness: harness)
            let reply = RemoteServerMessage.commands(sessionID: sessionID, commands: commands.map { RemoteSlashCommand($0) })
            return try? JSONEncoder().encode(reply)
        }.value
        send(data, to: connection)
    }

    private func sendFiles(matching query: String, of sessionID: String, to connection: NWConnection) async {
        guard let folder = store.sessionsByID[sessionID]?.cwd ?? store.tab(forSession: sessionID)?.cwd else { return }

        let files = await FileCompletion.list(in: folder)
        let paths = await Task.detached { FileCompletion.matching(query, in: files, limit: RemoteFileMentionsFeature.limit) }.value
        send(try? JSONEncoder().encode(RemoteServerMessage.files(sessionID: sessionID, query: query, paths: paths)), to: connection)
    }

    private func sendEarlier(before: Int, of sessionID: String, to id: ObjectIdentifier) async {
        guard let client = clients[id], client.sessionID == sessionID, !client.isReadingEarlier else { return }

        let agent = store.sessionsByID[sessionID]?.agent ?? store.tab(forSession: sessionID)?.agent ?? .claude
        guard let url = client.transcript, before > 0, let readEarlier = agent.harness.readEarlier else {
            return send(try? JSONEncoder().encode(RemoteServerMessage.earlier(sessionID: sessionID, before: before, entries: [], start: before)), to: client.connection)
        }

        let folder = store.sessionsByID[sessionID]?.cwd ?? store.tab(forSession: sessionID)?.cwd
        clients[id]?.isReadingEarlier = true
        let chunk = await Task.detached {
            readEarlier(url, before, RemoteHistoryFeature.maxBytes).map { chunk in
                var chunk = chunk
                chunk.entries = chunk.entries.map { entry in folder.map { FileMentions.resolve(entry, folder: $0) } ?? entry }
                return chunk
            }
        }.value
        clients[id]?.isReadingEarlier = false
        guard let current = clients[id], current.sessionID == sessionID, current.transcript == url else { return }
        guard let chunk else {
            send(try? JSONEncoder().encode(RemoteServerMessage.notice(message: "Couldn’t read earlier messages")), to: current.connection)
            send(try? JSONEncoder().encode(RemoteServerMessage.earlier(sessionID: sessionID, before: before, entries: [], start: before)), to: current.connection)
            return
        }

        imageLines[sessionID] = (imageLines[sessionID] ?? [:]).merging(chunk.imageLines) { $1 }
        var calls = current.delegateCalls
        calls.record(chunk.entries)
        clients[id]?.delegateCalls = calls
        send(try? JSONEncoder().encode(RemoteServerMessage.earlier(sessionID: sessionID, before: before, entries: chunk.entries.readingDelegateResults(calls: calls, card: delegateCardText), start: chunk.start > 0 ? chunk.start : nil)), to: current.connection, as: "earlier \(sessionID)")
    }

    private func delegateCardText(_ delegate: ControlDelegate) -> String {
        guard let state = store.delegateStates.values.first(where: { $0.delegateID == delegate.delegateId }) else {
            let harness = Agent(rawValue: delegate.harness)?.harness.name ?? delegate.harness
            return DelegatePolicy.readableCard(title: delegate.title ?? "Delegated task", harness: harness, model: nil, status: delegate.status.isRunning ? nil : delegate.status, minutes: nil, pendingQuestion: delegate.pendingQuestion, latestReply: delegate.summary)
        }

        let minutes = Int((state.settledAt ?? .now).timeIntervalSince(state.startedAt) / 60)
        return DelegatePolicy.readableCard(title: state.title, harness: state.agent.harness.name, model: state.model, status: state.status, minutes: minutes, pendingQuestion: state.pendingQuestion, latestReply: state.latestReply)
    }

    private func sendImage(_ imageID: String, variant: RemoteImageVariant, in sessionID: String, to connection: NWConnection) async {
        let reply = { (data: Data?) in self.send(try? JSONEncoder().encode(RemoteServerMessage.image(sessionID: sessionID, id: imageID, variant: variant, data: data)), to: connection) }
        let agent = store.sessionsByID[sessionID]?.agent ?? store.tab(forSession: sessionID)?.agent ?? .claude
        guard let url = store.sessionIndex(for: agent).url(ofSession: sessionID) else { return reply(nil) }

        let readImage = agent.harness.readImage

        let key = "\(sessionID)/\(imageID)/\(variant.rawValue)" as NSString
        if let cached = imageCache.object(forKey: key) { return reply(cached as Data) }

        let line = imageLines[sessionID]?[imageID]
        let load = imageLoads[key as String] ?? Task.detached { readImage(imageID, variant, url, line) }
        imageLoads[key as String] = load
        let data = await load.value
        imageLoads[key as String] = nil
        if let data { imageCache.setObject(data as NSData, forKey: key, cost: data.count) }
        reply(data)
    }

    private func search(_ query: String, for id: ObjectIdentifier) async {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= RemoteSearchFeature.minimumQueryLength, clients[id] != nil else { return }

        clients[id]?.searchQuery = query
        if store.searchIndexTask == nil { store.updateSearchIndex() }

        while true {
            let index = store.searchIndex
            let sessions = store.activeSessions + store.archivedSessions
            let isIndexing = store.searchIndexing != nil || store.searchIndexVersion == 0
            let found = await Task.detached { index.search(query, in: sessions) }.value
            guard let client = clients[id], client.searchQuery == query else { return }

            let hits = found.map { hit in
                RemoteSearchHit(id: hit.id, title: hit.session.title, folder: hit.session.checkout, lastActivity: hit.session.lastActivity, snippets: hit.snippets.map { snippet in
                    RemoteSnippet(text: snippet.text, highlights: snippet.highlights.map { range in
                        let nsRange = NSRange(range, in: snippet.text)
                        return nsRange.location..<nsRange.location + nsRange.length
                    })
                })
            }
            send(try? JSONEncoder().encode(RemoteServerMessage.searchResults(query: query, hits: hits, isIndexing: isIndexing)), to: client.connection)
            guard isIndexing else { return }

            try? await Task.sleep(for: .seconds(1))
        }
    }

    private func sendChanges(of sessionID: String, to connection: NWConnection) async {
        let began = ContinuousClock.now
        remoteLog.info("changes received for \(sessionID, privacy: .public)")
        let reply = { (changes: RemoteChanges?) in
            remoteLog.info("changes for \(sessionID, privacy: .public) ready in \(Int((ContinuousClock.now - began) / .milliseconds(1))) ms")
            self.send(try? JSONEncoder().encode(RemoteServerMessage.changes(sessionID: sessionID, changes: changes)), to: connection, as: "changes \(sessionID)")
        }
        if let shown = store.reviewModels[sessionID]?.changes, shown.since == nil {
            reviewChanges[sessionID] = shown
            return reply(remoteChanges(shown, sessionID: sessionID))
        }

        let folder: String?
        if let cwd = store.tab(forSession: sessionID)?.cwd {
            folder = cwd
        } else if let session = store.sessionsByID[sessionID] {
            let cwd = session.cwd
            let checkout = session.checkout
            folder = await Task.detached { assertingOffMain { FileManager.default.fileExists(atPath: cwd) } ? cwd : checkout }.value
        } else {
            folder = nil
        }
        guard let folder else { return reply(nil) }

        let picks = UserDefaults.standard.dictionary(forKey: ReviewModel.baseBranchesKey) as? [String: [String: String]] ?? [:]
        let pullRequest = store.pullRequestTarget(forSession: sessionID)?.pullRequest
        let loaded = await Task.detached {
            try? await ReviewGit.changes(in: folder) { root, branch in (picks[root]?[branch], pullRequest?.headRefName == branch ? pullRequest?.baseRefName : nil) }
        }.value
        guard let loaded else { return reply(nil) }

        reviewChanges[sessionID] = loaded
        reply(remoteChanges(loaded, sessionID: sessionID))
    }

    private func remoteChanges(_ changes: ReviewChanges, sessionID: String) -> RemoteChanges {
        let root = URL(filePath: changes.root).resolvingSymlinksInPath().path
        let listed = Set((changes.uncommitted + changes.committed).map { root + "/" + $0.path })
        let edited = (store.editedFiles[sessionID] ?? []).filter { !listed.contains($0) }.prefix(RemoteChangesFeature.maxFiles).map { path in
            RemoteChangedFile(path: path, oldPath: nil, status: ReviewFile.Status.modified.rawValue, additions: nil, deletions: nil)
        }
        let pullRequests = (store.sessionsByID[sessionID].map { store.pullRequests(of: $0) } ?? []).map { found in
            RemoteSessionPullRequest(repository: found.repository, number: found.number, title: found.pullRequest.title, state: found.state.rawValue, url: found.pullRequest.url, checks: found.pullRequest.checks?.rawValue, reviewDecision: found.pullRequest.reviewDecision?.rawValue)
        }
        return RemoteChanges(changes, edited: edited, pullRequests: pullRequests)
    }

    private func sendToolOutput(_ toolID: String, in sessionID: String, to connection: NWConnection) async {
        let reply = { (output: RemoteToolOutput?) in self.send(try? JSONEncoder().encode(RemoteServerMessage.toolOutput(sessionID: sessionID, toolID: toolID, output: output)), to: connection) }
        let agent = store.sessionsByID[sessionID]?.agent ?? store.tab(forSession: sessionID)?.agent ?? .claude
        guard let url = store.sessionIndex(for: agent).url(ofSession: sessionID) else { return reply(nil) }

        let read = agent.harness.readToolOutput
        let limit = RemoteToolOutputFeature.maxFieldCharacters
        let output = await Task.detached { read(toolID, url) }.value
        reply(output.map { RemoteToolOutput(text: $0.text.map { String($0.prefix(limit)) }, oldText: $0.oldText.map { String($0.prefix(limit)) }, newText: $0.newText.map { String($0.prefix(limit)) }) })
    }

    private func sendEditedFile(_ path: String, in sessionID: String, to connection: NWConnection) async {
        let reply = { (diff: RemoteFileDiff?) in self.send(try? JSONEncoder().encode(RemoteServerMessage.editedFile(sessionID: sessionID, path: path, diff: diff)), to: connection) }
        guard store.editedFiles[sessionID]?.contains(path) == true else { return reply(nil) }

        let text = await Task.detached { try? ReviewGit.plainText(at: URL(filePath: path)) }.value
        reply(text.map { RemoteFileDiff(fileContents: $0) })
    }

    private func sendChangeDiff(of path: String, isCommitted: Bool, in sessionID: String, to connection: NWConnection) async {
        let reply = { (diff: RemoteFileDiff?) in self.send(try? JSONEncoder().encode(RemoteServerMessage.changeDiff(sessionID: sessionID, path: path, isCommitted: isCommitted, diff: diff)), to: connection) }
        guard let changes = reviewChanges[sessionID], let file = (isCommitted ? changes.committed : changes.uncommitted).first(where: { $0.path == path }) else { return reply(nil) }

        let contents = await Task.detached { try? await ReviewGit.contents(of: file, compare: isCommitted ? .committed : .uncommitted, in: changes) }.value
        reply(contents.map { RemoteFileDiff($0) })
    }

    private func pullRequestTarget(of sessionID: String, number: Int?) -> (repository: String, pullRequest: PullRequest)? {
        guard let number else { return store.pullRequestTarget(forSession: sessionID) }
        guard let session = store.sessionsByID[sessionID], let found = store.pullRequests(of: session).first(where: { $0.number == number }) else { return nil }

        return (found.repository, found.pullRequest)
    }

    private func pullRequestSource(of sessionID: String, number: Int?, reload: Bool = false) async -> PullRequestSource? {
        guard let target = pullRequestTarget(of: sessionID, number: number), let session = store.sessionsByID[sessionID],
              let root = store.localCheckout(of: target.repository, near: session.cwd) ?? store.repositoryRoots[session.checkout]
        else { return nil }

        let key = "\(sessionID)#\(target.pullRequest.number)"
        if !reload, let cached = pullRequestSources[key] { return cached }

        let loaded = await Task.detached { [repository = target.repository, number = target.pullRequest.number, base = target.pullRequest.baseRefName] in
            try? await ReviewGit.pullRequestFiles(number: number, repository: repository, base: base, in: root)
        }.value
        guard let loaded else { return nil }

        let source = PullRequestSource(root: root, base: loaded.base, head: loaded.head, files: loaded.files)
        pullRequestSources[key] = source
        return source
    }

    private func sendPullRequestFiles(of sessionID: String, number: Int?, offset: Int, to connection: NWConnection) async {
        let source = await pullRequestSource(of: sessionID, number: number, reload: offset == 0)
        let page = source.map { source -> RemotePullRequestFiles in
            let start = min(max(offset, 0), source.files.count)
            let files = source.files[start...].prefix(RemotePullRequestDiffFeature.pageSize).map { file in
                RemoteChangedFile(path: file.path, oldPath: file.oldPath, status: file.status == .untracked ? ReviewFile.Status.added.rawValue : file.status.rawValue, additions: file.additions, deletions: file.deletions)
            }
            return RemotePullRequestFiles(files: files, offset: start, total: source.files.count)
        }
        send(try? JSONEncoder().encode(RemoteServerMessage.pullRequestFiles(sessionID: sessionID, number: number, page: page)), to: connection)
    }

    private func sendPullRequestDiff(of path: String, number: Int?, in sessionID: String, to connection: NWConnection) async {
        let reply = { (diff: RemoteFileDiff?) in self.send(try? JSONEncoder().encode(RemoteServerMessage.pullRequestDiff(sessionID: sessionID, number: number, path: path, diff: diff)), to: connection) }
        guard let source = await pullRequestSource(of: sessionID, number: number), let file = source.files.first(where: { $0.path == path }) else { return reply(nil) }

        let contents = await Task.detached { try? await ReviewGit.contents(of: file, base: source.base, head: source.head, in: source.root) }.value
        reply(contents.map { RemoteFileDiff($0) })
    }

    private func sendPullRequestCommits(of sessionID: String, number: Int?, to connection: NWConnection) async {
        let reply = { (commits: [RemotePullRequestCommit]?) in self.send(try? JSONEncoder().encode(RemoteServerMessage.pullRequestCommits(sessionID: sessionID, number: number, commits: commits)), to: connection) }
        guard let source = await pullRequestSource(of: sessionID, number: number) else { return reply(nil) }

        let commits = await Task.detached { try? await ReviewGit.commits(from: source.base, to: source.head, limit: RemotePullRequestDiffFeature.maxCommits, in: source.root) }.value
        reply(commits.map { $0.map { RemotePullRequestCommit(sha: $0.sha, subject: $0.subject, date: $0.date) } })
    }

    private func sendPullRequest(of sessionID: String, number requested: Int?, to connection: NWConnection) async {
        let reply = { (detail: RemotePullRequestDetail?) in self.send(try? JSONEncoder().encode(RemoteServerMessage.pullRequest(sessionID: sessionID, number: requested, detail: detail)), to: connection) }
        guard let target = pullRequestTarget(of: sessionID, number: requested) else { return reply(nil) }

        let key = "\(target.repository)#\(target.pullRequest.number)"
        let cached = pullRequestLoads[key].flatMap { Date.now.timeIntervalSince($0.date) < 60 ? $0 : nil }
        let isSnapshot = Snapshot.output != nil
        let fixture = Snapshot.fixturePullRequestDetail
        let load = cached ?? (task: Task.detached { [repository = target.repository, number = target.pullRequest.number] in
            if isSnapshot { return fixture.map { ($0, nil) } }

            async let preview = Task.detached { PullRequestStatus.preview(repository: repository, number: number) }.value
            guard let detail = PullRequestStatus.detail(repository: repository, number: number) else { return nil }

            return await (detail, preview)
        }, date: Date.now)
        pullRequestLoads[key] = load
        guard let (detail, preview) = await load.task.value else {
            if pullRequestLoads[key]?.date == load.date { pullRequestLoads[key] = nil }
            return reply(nil)
        }

        let pullRequest = target.pullRequest
        reply(RemotePullRequestDetail(
            number: pullRequest.number,
            title: pullRequest.title,
            state: pullRequest.state.rawValue,
            url: pullRequest.url,
            repository: target.repository,
            head: detail.headRefName,
            base: pullRequest.baseRefName,
            checks: detail.checks?.state.rawValue,
            checksPassed: detail.checks?.passed,
            checksFailed: detail.checks?.failed,
            checksRunning: detail.checks?.running,
            reviewDecision: detail.reviewDecision,
            unresolvedThreads: detail.unresolvedThreads,
            additions: detail.additions,
            deletions: detail.deletions,
            changedFiles: detail.changedFiles,
            commits: detail.commits,
            author: preview?.author?.login,
            createdAt: preview?.createdAt,
            body: preview.map { String($0.body.prefix(RemotePullRequestDiffFeature.maxBodyCharacters)) },
            reviewers: preview?.reviewers.map { RemotePullRequestReviewer(login: $0.login, state: $0.state.rawValue) },
            checkItems: preview?.checks.map { $0.items.prefix(100).map(Self.remoteCheck) }
        ))
    }

    private static func remoteCheck(_ check: ItemChecks.Check) -> RemotePullRequestCheck {
        let outcome = switch check.outcome {
        case .passed: "passed"
        case .failed: "failed"
        case .running: "running"
        case .skipped: "skipped"
        }
        return RemotePullRequestCheck(name: check.name, outcome: outcome, seconds: check.duration)
    }

    private func sendTaskDetail(_ taskID: String, in sessionID: String, to id: ObjectIdentifier) async {
        guard let client = clients[id], client.sessionID == sessionID, let transcript = client.transcript else { return }

        let agent = store.sessionsByID[sessionID]?.agent ?? store.tab(forSession: sessionID)?.agent ?? .claude
        let harness = agent.harness
        let root = store.sessionIndex(for: agent).root
        let output = client.activity.outputFile(of: taskID)
        var log = client.agentLogs[taskID]
        let detail = await Task.detached {
            if harness.readTasks != nil,
               let agent = harness.locateSubagent(root, transcript, taskID, nil),
               let chunk = harness.readSubagentTranscript(agent.url, nil, []) {
                let calls = chunk.entries.filter { $0.kind == .toolUse }.suffix(20).map { entry in
                    RemoteToolCall(name: entry.name ?? "Tool", summary: ToolCall(use: entry, result: nil).subject, date: entry.date)
                }
                return RemoteTaskDetail(calls: calls, reply: chunk.entries.last { $0.kind == .reply }?.text)
            }
            if let output { return RemoteTaskDetail(output: TaskOutput.tail(output)) }
            guard log != nil else { return RemoteTaskDetail() }

            log?.read(transcript.deletingPathExtension().appending(path: "subagents/agent-\(taskID).jsonl"))
            return RemoteTaskDetail(calls: log?.calls, reply: log?.reply)
        }.value
        guard let connection = clients[id]?.connection else { return }

        send(try? JSONEncoder().encode(RemoteServerMessage.taskDetail(sessionID: sessionID, taskID: taskID, detail: detail)), to: connection)
    }

    private func sendSubagentTranscript(_ taskID: String, in sessionID: String, to id: ObjectIdentifier) async {
        guard let client = clients[id], client.sessionID == sessionID, let transcript = client.transcript else { return }

        let session = store.sessionsByID[sessionID]
        let tab = store.tab(forSession: sessionID)
        let folder = session?.cwd ?? tab?.cwd
        let agent = session?.agent ?? tab?.agent ?? .claude
        let harness = agent.harness
        let root = store.sessionIndex(for: agent).root
        let entries = await Task.detached { () -> [RemoteEntry]? in
            guard let subagent = harness.locateSubagent(root, transcript, taskID, nil),
                  let chunk = harness.readSubagentTranscript(subagent.url, nil, [])
            else { return nil }

            return RemoteSubagentTranscriptFeature.fitting(chunk.entries).map { entry in
                var entry = folder.map { FileMentions.resolve(entry, folder: $0) } ?? entry
                entry.imageRefs = nil
                return entry
            }
        }.value
        guard let connection = clients[id]?.connection else { return }

        send(try? JSONEncoder().encode(RemoteServerMessage.subagentTranscript(sessionID: sessionID, taskID: taskID, entries: entries)), to: connection)
    }

    private func receiveUpload(_ uploadID: String, name: String, offset: Int, chunk: Data, isLast: Bool, from connection: NWConnection) {
        let fail = { (message: String) in self.send(try? JSONEncoder().encode(RemoteServerMessage.uploaded(id: uploadID, error: message, path: nil)), to: connection) }
        guard let id = UUID(uuidString: uploadID)?.uuidString else { return fail("The upload had an invalid id") }

        if offset == 0, uploads[id] == nil {
            guard uploads.values.count(where: { !$0.isComplete }) < 8 else { return fail("Too many uploads at once") }

            let safe = String(name.split(separator: "/").last ?? "").replacing(/[^A-Za-z0-9._-]/, with: "-").drop { $0 == "." || $0 == "-" }
            let cleaned = URL(filePath: safe.isEmpty ? "file" : String(safe))
            let stem = cleaned.deletingPathExtension().lastPathComponent.prefix(90)
            let file = Self.uploadsDirectory.appending(path: id).appending(path: "\(stem)\(cleaned.pathExtension.isEmpty ? "" : ".\(cleaned.pathExtension.prefix(10))")")
            guard (try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)) != nil,
                  FileManager.default.createFile(atPath: file.path, contents: nil)
            else { return fail("Berth couldn’t save the file") }

            uploads[id] = Upload(file: file, owner: ObjectIdentifier(connection))
        }

        let maxBytes = clients[ObjectIdentifier(connection)]?.library == nil ? RemoteUpload.maxBytes : RemoteUpload.maxBytesFromMac
        guard let upload = uploads[id], !upload.isComplete, offset == upload.size, upload.size + chunk.count <= maxBytes else {
            discardUpload(id)
            return fail("The upload failed or is over \(maxBytes >> 20) MB")
        }

        do {
            let handle = try FileHandle(forWritingTo: upload.file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: chunk)
        } catch {
            discardUpload(id)
            return fail("Berth couldn’t save the file")
        }

        uploads[id]?.size += chunk.count
        uploads[id]?.isComplete = isLast
        guard isLast else { return }

        send(try? JSONEncoder().encode(RemoteServerMessage.uploaded(id: uploadID, error: nil, path: upload.file.path)), to: connection)
    }

    private func discardUpload(_ id: String) {
        guard let upload = uploads.removeValue(forKey: id) else { return }

        try? FileManager.default.removeItem(at: upload.file.deletingLastPathComponent())
    }

    private func updateOptionalFeatures() {
        guard listener != nil else { return }

        let showsUsage = UserDefaults.standard.bool(forKey: PlanUsageFetch.enabledKey)
        let features = (showsUsage ? [RemoteUsageFeature.name] : [])
            + (store.readsCodexUsage ? [RemoteCodexUsageFeature.name] : [])
            + (showsUsage && store.isAntigravityEnabled ? [RemoteAntigravityUsageFeature.name] : [])
        if features != usageFeatures { usageFeatures = features }
        if push.isConfigured != isPushConfigured { isPushConfigured = push.isConfigured }
        guard RemoteTerminals.isShared != sharesTerminals else { return }

        sharesTerminals.toggle()
        if !sharesTerminals {
            terminals.leaveAll()
            calls.leaveAll()
            simulators.closeAll()
        }
    }

    private func line(of session: SessionSummary, live: LiveSession?, waitingChildren: Int) -> String? {
        let state = store.rowState(of: live)
        if case .needsYou = state {} else if waitingChildren > 0 { return waitingChildrenText(waitingChildren) }
        return state.flatMap { liveText(state: $0, line: store.liveLines[session.id], wait: store.backgroundWaits[session.id], recap: session.recap) }
    }

    var sessionsMessage: RemoteServerMessage {
        let layout = store.sidebarLayout(filter: "", status: .all)
        let open = Set(store.tabs.compactMap(\.sessionID))
        let pinned = Set(store.pinnedSessions.map(\.id))
        let flagged = store.flaggedIDs
        let tabs = Dictionary(store.tabs.map { ($0.id, $0) }) { first, _ in first }
        func sessions(_ ids: [String]) -> [RemoteSession] {
            ids.compactMap { id in
                guard let session = store.sessionsByID[id], session.agent.harness.supports(.remote), !MachinePath.isElsewhere(session.cwd) else { return nil }

                let live = store.liveBySession[id]
                let waiting = store.waitingChildCount(of: id, waitingDelegates: layout.waitingDelegateCounts[.session(id), default: 0])
                return RemoteSession(
                    id: id,
                    title: session.title,
                    folder: session.checkout,
                    branch: session.branch,
                    lastActivity: session.lastActivity,
                    status: live?.status,
                    waitingFor: live?.waitingFor,
                    waitingSince: live?.status == "waiting" ? live?.statusUpdatedAt : nil,
                    isOpen: open.contains(id),
                    isLocked: !store.isRestoringTabs && store.isLockedElsewhere(live) && !open.contains(id),
                    lastPrompt: session.lastPrompt,
                    pullRequest: store.pullRequest(for: session).map { RemotePullRequest(number: $0.number, state: $0.state.rawValue, url: $0.url, checks: $0.checks?.rawValue) },
                    isUnread: store.isUnread(session),
                    turnStartedAt: store.turnStarts[id],
                    agent: RemoteAgent(harness: session.agent.harness, models: store.modelCatalogs[session.agent]),
                    pullRequestWatch: store.pullRequestWatch(for: id),
                    isPinned: pinned.contains(id),
                    isFlagged: flagged.contains(id),
                    isCompacting: live?.isCompacting == true ? true : nil,
                    parentID: store.handoffLinks[id] != nil ? store.parentLinks[id] : nil,
                    waitingChildren: waiting > 0 ? waiting : nil,
                    turnError: live?.turnError,
                    question: live?.question,
                    line: line(of: session, live: live, waitingChildren: waiting)
                )
            }
        }
        func sections(_ group: SidebarLayout.Group) -> [RemoteGroup] {
            let starting = group.tabIDs.compactMap { tabID -> RemoteSession? in
                guard let tab = tabs[tabID], tab.kind == .claude, tab.remote == nil, tab.agent.harness.supports(.remote),
                      case let id = BrowserModel.key(of: tab), store.sessionsByID[id] == nil else { return nil }

                let live = store.liveBySession[id]
                guard tab.sessionID != nil || live != nil else { return nil }

                return RemoteSession(id: id, title: store.handoffLinks[id]?.title ?? "New Session", folder: tab.cwd, branch: nil, lastActivity: tab.opened, status: live?.status, waitingFor: live?.waitingFor, waitingSince: live?.status == "waiting" ? live?.statusUpdatedAt : nil, isOpen: true, isLocked: false, agent: RemoteAgent(harness: tab.agent.harness, models: store.modelCatalogs[tab.agent]), pullRequestWatch: store.pullRequestWatch(for: id), isPinned: pinned.contains(id), isCompacting: live?.isCompacting == true ? true : nil, turnError: live?.turnError, question: live?.question)
            }
            if group.source.kind == .tasks {
                let titles = Dictionary(store.sessionTasks.map { ($0.id, $0.title) }) { first, _ in first }
                let tasks = group.entries.compactMap { entry -> RemoteGroup? in
                    guard case let .task(id, memberIDs, _) = entry, let title = titles[id] else { return nil }

                    return RemoteGroup(id: id, title: title, sessions: sessions(memberIDs))
                }
                let loose = group.entries.compactMap { entry -> String? in
                    guard case let .session(id) = entry else { return nil }

                    return id
                }
                return tasks + [RemoteGroup(id: "sessions", title: "Sessions", sessions: starting + sessions(loose))]
            }

            let entries = group.entries.map { entry in
                switch entry {
                case let .session(id): sessions([id])
                case let .task(_, memberIDs, _): sessions(memberIDs)
                }
            }
            let allSessions = starting + entries.flatMap(\.self)
            let visibleCount = starting.count + entries.prefix(group.visibleLimit).reduce(0) { $0 + $1.count }
            return [RemoteGroup(id: group.id, title: group.source.title, sessions: allSessions, visibleCount: visibleCount < allSessions.count ? visibleCount : nil)]
        }
        let active = layout.active.map(sections) ?? []
        let pinnedGroup = RemoteGroup(id: Sidebar.pinnedID, title: "Pinned", sessions: sessions(layout.pinnedIDs))
        let hidden = [
            RemoteGroup(id: RemoteTriageFeature.snoozedGroupID, title: "Snoozed", sessions: sessions(layout.snoozedIDs), isCollapsed: true),
            RemoteGroup(id: RemoteTriageFeature.doneGroupID, title: "Done", sessions: sessions(layout.archivedIDs), isCollapsed: true),
        ]
        let groups = active + [pinnedGroup] + layout.groups.flatMap(sections) + hidden
        return .sessions(groups: groups.filter { !$0.sessions.isEmpty }, folders: store.knownFolders.map(\.path).filter { !MachinePath.isElsewhere($0) }.prefix(30).map(\.self), features: [RemoteUpload.feature, RemotePullRequestFeature.name, RemoteSearchFeature.name, RemoteChangesFeature.name, RemotePullRequestDiffFeature.name, RemotePullRequestUnlinkFeature.name, RemoteSessionScopesFeature.name, RemoteTaskDetail.feature, RemoteSubagentTranscriptFeature.name, RemoteImagesFeature.name, RemoteSessionSettingsFeature.name, RemoteSlashCommand.feature, RemoteTaskStopFeature.name, RemoteTriageFeature.name, RemoteQuestionsFeature.name, RemotePermissionModeFeature.name, RemotePermissionModeFeature.menuName, RemoteLaunchOptions.feature, RemoteInbox.feature, RemoteItemFeature.name, RemoteLiveActivityFeature.name, RemoteAccessFeature.name, RemoteBrowserHandoffFeature.name, RemoteBlockedFeature.name, RemoteQuestionTextFeature.name, RemoteFileMentionsFeature.name, RemoteToolOutputFeature.name, RemoteHistoryFeature.name, RemoteSessionUpdate.feature, RemoteMoveMac.feature] + (store.localProjectsEnabled ? [RemoteProjectFeature.name, RemoteProjectFeature.openName] : []) + usageFeatures + (sharesTerminals ? [RemoteLibrary.feature, SessionCall.feature, MachineCall.feature, SessionMove.feature, TunnelFrame.feature, RemoteSimulatorState.feature] : []) + (isPushConfigured ? [RemotePushFeature.name, RemotePushPreferencesFeature.name, RemoteLiveActivityFeature.standbyName] : []), projects: store.remoteProjects)
    }

    #if DEBUG
    func exportSessionSections(to output: URL) throws {
        guard case let .sessions(groups, _, _, _) = sessionsMessage else { return }

        try JSONEncoder().encode(groups).write(to: output, options: .atomic)
    }
    #endif

    private func observeSessions() {
        isObservingSessions = false
        guard listener != nil, clients.values.contains(where: \.isAuthenticated) else { return }

        isObservingSessions = true
        let began = ContinuousClock.now
        let message = withObservationTracking {
            sessionsMessage
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeSessions() }
        }
        for (id, client) in clients where client.isAuthenticated { sendSessions(message, to: id) }
        remoteLog.info("sessions list checked in \(Int((ContinuousClock.now - began) / .milliseconds(1))) ms on the main actor, \(self.clients.count) clients")
        streamTranscripts()
    }

    private func sendSessions(_ message: RemoteServerMessage, to id: ObjectIdentifier) {
        guard let client = clients[id], case let .sessions(groups, folders, features, projects) = message else { return }

        if let sent = client.sentSessions, sent == (groups, folders, features, projects) { return }

        clients[id]?.sentSessions = (groups, folders, features, projects)
        guard client.wantsSessionUpdates, let sent = client.sentSessions, sent.features == features, sent.projects == projects else { return send(try? JSONEncoder().encode(message), to: client.connection, as: "sessions list") }

        let update = RemoteServerMessage.sessionUpdate(RemoteSessionUpdate(from: sent.groups, to: groups), folders: folders == sent.folders ? nil : folders)
        send(try? JSONEncoder().encode(update), to: client.connection, as: "sessions update")
    }

    private func observeUsage() {
        guard listener != nil else { return }

        let (planUsage, codexUsage, antigravityUsage) = withObservationTracking {
            (store.planUsage, store.codexUsage, store.antigravityUsage)
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeUsage() }
        }
        let features = usageFeatures
        if planUsage != lastPlanUsage {
            lastPlanUsage = planUsage
            if features.contains(RemoteUsageFeature.name) {
                let data = try? JSONEncoder().encode(RemoteServerMessage.usage(planUsage))
                for client in clients.values where client.isAuthenticated && client.wantsPlanUsage { send(data, to: client.connection) }
            }
        }
        if codexUsage != lastCodexUsage {
            lastCodexUsage = codexUsage
            if features.contains(RemoteCodexUsageFeature.name) {
                let data = try? JSONEncoder().encode(RemoteServerMessage.codexUsage(codexUsage))
                for client in clients.values where client.isAuthenticated && client.wantsCodexUsage { send(data, to: client.connection) }
            }
        }
        if antigravityUsage != lastAntigravityUsage {
            lastAntigravityUsage = antigravityUsage
            if features.contains(RemoteAntigravityUsageFeature.name) {
                let data = try? JSONEncoder().encode(RemoteServerMessage.antigravityUsage(antigravityUsage))
                for client in clients.values where client.isAuthenticated && client.wantsAntigravityUsage { send(data, to: client.connection) }
            }
        }
    }

    private var accessRequests: [(access: BrowserAccess, request: BrowserAccess.Request, remote: RemoteAccessRequest)] {
        [store.browser.access, store.localSimulator.access].flatMap { access in
            access.requests.filter { !MachinePath.isElsewhere($0.folder) }.map { request in
                (access, request, RemoteAccessRequest(id: request.id.uuidString, subject: access.subject == .browser ? .browser : .simulator, title: request.title, folder: request.folder, url: request.url, sessionID: request.session?.id ?? request.key))
            }
        }
    }

    private func observeAccess() {
        guard listener != nil else { return }

        let pending = withObservationTracking {
            accessRequests
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeAccess() }
        }
        let data = try? JSONEncoder().encode(RemoteServerMessage.accessRequests(pending.map(\.remote)))
        guard data != lastAccess else { return }

        lastAccess = data
        for client in clients.values where client.isAuthenticated && client.wantsAccess { send(data, to: client.connection) }
        for item in pending where !announcedAccess.contains(item.remote.id) {
            push.notify(item.access.subject == .browser ? .browserAccess : .simulatorAccess, sessionID: item.request.session?.id ?? item.request.key, title: item.request.title)
        }
        announcedAccess = Set(pending.map(\.remote.id))
    }

    private func observeLibrary() {
        guard listener != nil, sharesTerminals, clients.values.contains(where: { $0.library != nil }) else { return }

        libraryObservation += 1
        let observation = libraryObservation
        for (id, client) in clients {
            // One at a time, so a sleeping Mac doesn't pile them up.
            guard let known = client.library, !client.isSendingLibrary else { continue }

            let library = withObservationTracking {
                terminals.library(after: known, marksReceived: client.marksReceived)
            } onChange: { [weak self] in
                Task { @MainActor in if self?.libraryObservation == observation { self?.observeLibrary() } }
            }
            guard let library, library != client.lastLibrary else { continue }

            let listed = Set(library.sessionIDs)
            clients[id]?.library = known.filter { listed.contains($0.key) }.merging(library.changed.map { ($0.id, $0) }) { $1 }
            clients[id]?.lastLibrary = library
            clients[id]?.isSendingLibrary = true
            terminals.send(.library(library), to: client.connection) { [weak self] in
                self?.clients[id]?.isSendingLibrary = false
                self?.observeLibrary()
            }
        }
    }

    private func observeSimulators() {
        guard listener != nil, sharesTerminals, clients.values.contains(where: \.wantsSimulators) else { return }

        simulatorObservation += 1
        let observation = simulatorObservation
        let state = withObservationTracking {
            store.localSimulator.remoteState
        } onChange: { [weak self] in
            Task { @MainActor in if self?.simulatorObservation == observation { self?.observeSimulators() } }
        }
        let data = try? JSONEncoder().encode(RemoteServerMessage.mac(.simulatorState(state)))
        for (id, client) in clients where client.wantsSimulators && client.lastSimulators != state {
            clients[id]?.lastSimulators = state
            send(data, to: client.connection)
        }
    }

    private func observeProgress() {
        guard listener != nil, sharesTerminals, clients.values.contains(where: \.watchesProgress) else { return }

        progressObservation += 1
        let observation = progressObservation
        let progress = withObservationTracking {
            terminals.progress
        } onChange: { [weak self] in
            Task { @MainActor in if self?.progressObservation == observation { self?.observeProgress() } }
        }
        for (id, client) in clients where client.watchesProgress && client.lastProgress != progress {
            clients[id]?.lastProgress = progress
            terminals.send(.progress(progress), to: client.connection)
        }
    }

    private func recordBlocked(_ reason: String, in sessionID: String?, at date: Date) {
        let live = sessionID.flatMap { store.liveBySession[$0] }
        let agent = sessionID.flatMap { store.tab(forSession: $0)?.agent ?? store.sessionsByID[$0]?.agent }
        let dialog = if let live, case let .unrepresentable(reason)? = store.screenApproval(for: live) { ", \(reason)" } else { "" }
        let waiting = live?.status == "waiting" && date.timeIntervalSinceNow > -10 ? " [waitingFor \(live?.waitingFor ?? "none")\(dialog)]" : ""
        let text = reason.prefix(RemoteBlockedFeature.maxLength).replacing("\n", with: " ")
        let line = "\(date.ISO8601Format()) \(sessionID ?? "-") \(agent?.name ?? "-") \(text)\(waiting)"
        if Snapshot.output != nil { return print("would record blocked: \(line)") }

        let folder = URL.libraryDirectory.appending(path: "Logs/Berth")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let stream = OutputStream(url: folder.appending(path: "remote-blocked.log"), append: true) else { return }

        stream.open()
        defer { stream.close() }
        let data = Data((line + "\n").utf8)
        _ = data.withUnsafeBytes { bytes in bytes.bindMemory(to: UInt8.self).baseAddress.map { stream.write($0, maxLength: data.count) } }
    }

    private func observeScreenApprovals() {
        guard listener != nil else { return }

        withObservationTracking {
            _ = store.screenApprovals
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.streamTranscripts()
                self?.observeScreenApprovals()
            }
        }
    }

    private func observeBrowserTabs() {
        guard listener != nil else { return }

        withObservationTracking {
            for tabs in store.browser.sessionTabs.values { for tab in tabs { _ = (tab.url, tab.title) } }
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.sendBrowserTabs()
                self?.observeBrowserTabs()
            }
        }
    }

    private func sendBrowserTabs() {
        for (id, client) in clients where client.isAuthenticated {
            guard let session = client.browserSession,
                  let data = try? JSONEncoder().encode(RemoteServerMessage.browserTabs(sessionID: session, tabs: store.browser.remoteTabs(in: session))),
                  data != client.browserTabs else { continue }

            clients[id]?.browserTabs = data
            send(data, to: client.connection)
        }
    }

    private func streamTranscripts() {
        for id in clients.keys { Task { await streamTranscript(to: id) } }
    }

    private func streamTranscript(to id: ObjectIdentifier) async {
        guard let client = clients[id], let sessionID = client.sessionID else { return }

        if let claimed = store.tabs.first(where: { $0.id.uuidString == sessionID })?.sessionID {
            clients[id]?.sessionID = nil
            return send(try? JSONEncoder().encode(RemoteServerMessage.opened(sessionID: claimed)), to: client.connection)
        }
        guard client.readingSessionID != sessionID else {
            clients[id]?.needsRead = true
            return
        }

        let session = store.sessionsByID[sessionID]
        let tab = store.tab(forSession: sessionID)
        let folder = session?.cwd ?? tab?.cwd
        let agent = session?.agent ?? tab?.agent ?? .claude
        let harness = agent.harness
        let index = store.sessionIndex(for: agent)
        guard let readTranscript = harness.readTranscript, let url = index.url(ofSession: sessionID) else {
            let activity = approval(of: sessionID).map { RemoteActivity(tasks: [], context: nil, approval: $0) }
            if client.end == nil || activity != client.sentActivity { send(try? JSONEncoder().encode(RemoteServerMessage.transcript(sessionID: sessionID, entries: [], isContinuation: false, queued: [], dequeued: nil, activity: activity, earlierStart: nil)), to: client.connection) }
            clients[id]?.end = 0
            clients[id]?.sentActivity = activity
            return
        }

        let began = ContinuousClock.now
        let root = index.root
        let after = url == client.transcript ? client.end : nil
        clients[id]?.readingSessionID = sessionID
        clients[id]?.needsRead = false
        let queue = client.queue
        let live = store.liveBySession[sessionID]
        if harness.readApproval == nil, let live { store.readScreenApproval(for: live) }
        let catalogDirectory = Store.claudeDirectory.appending(path: "cache/model-catalog")
        let modeCycle = store.permissionModeCycle
        let trackedMode = tab.flatMap { store.trackedMode(of: $0.id) }
        let trackedCycle = tab.flatMap { store.modeTracking(of: $0.id)?.cycle }
        let previous = url == client.transcript ? client.activity : activities[url]?.activity ?? TranscriptActivity(scope: .sinceLastCompaction)
        let previousLogs = url == client.transcript ? client.agentLogs : activities[url]?.logs ?? [:]
        let defersActivity = harness.usesTranscriptActivity && url != client.transcript && activities[url] == nil
        let (chunk, activity, logs, transcriptReport) = await Task.detached { () -> (TranscriptTail.Chunk?, TranscriptActivity, [String: AgentLog], RemoteActivity?) in
            let read = harness.usesTranscriptActivity ? { (url: URL, offset: Int?, queue: [String]) in TranscriptTail.read(url, after: offset, queue: queue, includesCompaction: true) } : readTranscript
            let chunk = read(url, after, queue).map { chunk in
                guard let folder else { return chunk }

                var chunk = chunk
                chunk.entries = chunk.entries.map { FileMentions.resolve($0, folder: folder) }
                return chunk
            }
            guard !defersActivity else { return (chunk, previous, previousLogs, nil) }
            guard harness.usesTranscriptActivity else {
                let context = session.flatMap { harness.summaryContext?($0) }
                let tasks = harness.supports(.backgroundTasks) ? harness.readTasks?(root, url) ?? [] : []
                let approval = live.flatMap { session -> RemoteApproval? in
                    guard session.status == "waiting", session.waitingFor != WaitingReason.startQuestion, let call = harness.readApproval?(url)?.remoteCall else { return nil }

                    return RemoteApproval(call: call, waitingSince: session.statusUpdatedAt)
                }
                return (chunk, previous, previousLogs, RemoteActivity(tasks: tasks, context: context, approval: approval, permissionMode: trackedMode, permissionModes: trackedMode.flatMap { trackedCycle?.reachable(from: $0) }))
            }

            let result = TranscriptActivity.report(url, previous: previous, logs: previousLogs, live: live, catalogDirectory: catalogDirectory, modeCycle: modeCycle)
            return (chunk, result.activity, result.logs, result.report)
        }.value
        guard let current = clients[id] else { return }

        let dialog = approval(of: sessionID)
        let report = transcriptReport?.adding(tab.map { store.runningTerminalTasks(of: $0.id).map(RemoteTask.init(terminal:)) } ?? [], approval: dialog)
        let readMilliseconds = Int((ContinuousClock.now - began) / .milliseconds(1))
        if let chunk {
            remoteLog.info("transcript \(sessionID, privacy: .public) read in \(readMilliseconds) ms, scanned \(chunk.end - chunk.start) bytes of \(chunk.end), \(chunk.entries.count) entries, \(chunk.isContinuation ? "continuation" : "cold", privacy: .public)")
        }
        if current.readingSessionID == sessionID { clients[id]?.readingSessionID = nil }
        if report != nil { activities[url] = (activity, logs) }
        guard current.sessionID == sessionID else { return }

        if let chunk, current.sessionID == sessionID, current.transcript == client.transcript, current.end == client.end {
            clients[id]?.transcript = url
            clients[id]?.end = chunk.end
            clients[id]?.queue = chunk.queue
            imageLines[sessionID] = (chunk.isContinuation ? imageLines[sessionID] ?? [:] : [:]).merging(chunk.imageLines) { $1 }
            clients[id]?.activity = activity
            clients[id]?.agentLogs = logs
            if let report {
                clients[id]?.sentActivity = report
            }
            let isError = { (entry: RemoteEntry) in entry.isError && entry.kind == .reply }
            let entries = chunk.isContinuation ? chunk.entries.filter { !isError($0) || !current.sentErrorIDs.contains($0.id) } : chunk.entries
            clients[id]?.sentErrorIDs = (chunk.isContinuation ? current.sentErrorIDs : []).union(entries.filter(isError).map(\.id))
            var calls = chunk.isContinuation ? current.delegateCalls : DelegateCalls()
            calls.record(entries)
            clients[id]?.delegateCalls = calls
            if !chunk.isContinuation || !entries.isEmpty || chunk.queue != current.queue || report != nil && report != current.sentActivity {
                send(try? JSONEncoder().encode(RemoteServerMessage.transcript(sessionID: sessionID, entries: entries.readingDelegateResults(calls: calls, card: delegateCardText), isContinuation: chunk.isContinuation, queued: chunk.queuedPrompts, dequeued: chunk.dequeuedPrompts, activity: report, earlierStart: chunk.isContinuation || chunk.start == 0 ? nil : chunk.start)), to: current.connection, as: "transcript \(sessionID)")
            }
        }
        if current.needsRead || chunk != nil && report == nil { await streamTranscript(to: id) }
    }

    private func approval(of sessionID: String) -> RemoteApproval? {
        guard let live = store.liveBySession[sessionID], let call = store.screenApproval(for: live)?.remoteCall else { return nil }

        return RemoteApproval(call: call, waitingSince: live.statusUpdatedAt)
    }

    private func submit(_ text: String, attachments: [String], in sessionID: String, from connection: NWConnection) async {
        let harness = (store.sessionsByID[sessionID]?.agent ?? store.tab(forSession: sessionID)?.agent ?? .claude).harness
        guard attachments.isEmpty || harness.supports(.attachments) else { return send(try? JSONEncoder().encode(RemoteServerMessage.notice(message: "Attachments aren’t available for \(harness.name) sessions")), to: connection) }

        let files = attachments.compactMap { UUID(uuidString: $0).flatMap { uploads[$0.uuidString] }.flatMap { $0.isComplete ? $0.file : nil } }
        guard files.count == attachments.count else { return send(try? JSONEncoder().encode(RemoteServerMessage.notice(message: "An attachment didn’t finish uploading, so the message wasn’t sent")), to: connection) }
        guard case let .refused(message) = await store.submit(text, files: files, to: sessionID) else {
            if let tab = store.tab(forSession: sessionID) { store.suspendForDialog(afterSending: text, in: tab.id) }
            return
        }

        send(try? JSONEncoder().encode(RemoteServerMessage.notice(message: message)), to: connection)
    }

    private func loadModelCatalogs(thenSessionsTo id: ObjectIdentifier) async {
        let missing = Harness.all.filter { $0.modelSwitching != nil && store.modelCatalogs[$0.agent] == nil }
        for harness in missing { await store.loadModelCatalog(for: harness.agent) }
        guard missing.contains(where: { store.modelCatalogs[$0.agent] != nil }) else { return }

        sendSessions(sessionsMessage, to: id)
    }

    private func change(_ setting: RemoteSessionSetting, from current: RemoteSessionSetting, in sessionID: String, from connection: NWConnection) async {
        let harness = (store.sessionsByID[sessionID]?.agent ?? store.tab(forSession: sessionID)?.agent ?? .claude).harness
        if case let .modelSlug(slug) = setting {
            guard harness.modelSwitching != nil else { return send(try? JSONEncoder().encode(RemoteServerMessage.notice(message: "Model changes aren’t available for \(harness.name) sessions")), to: connection) }
            guard case let .refused(message) = await store.switchModel(slug, in: sessionID) else { return streamTranscripts() }

            return send(try? JSONEncoder().encode(RemoteServerMessage.notice(message: message)), to: connection)
        }
        guard harness.supports(.modelEffortMenu) else { return send(try? JSONEncoder().encode(RemoteServerMessage.notice(message: "Model and effort changes aren’t available for \(harness.name) sessions")), to: connection) }
        guard case let .refused(message) = await store.change(setting, from: current, in: sessionID) else { return }

        send(try? JSONEncoder().encode(RemoteServerMessage.notice(message: message)), to: connection)
    }

    private func press(_ key: RemoteKey, in sessionID: String, answering waitingFor: String?, since waitingSince: Double?, from connection: NWConnection) {
        let harness = (store.tab(forSession: sessionID)?.agent ?? store.sessionsByID[sessionID]?.agent ?? .claude).harness
        guard harness.supports(.remote) else { return send(try? JSONEncoder().encode(RemoteServerMessage.notice(message: "Answer \(harness.name) on your Mac")), to: connection) }

        let isModeChange = key == .shiftTab && waitingFor == nil
        guard harness.supports(isModeChange ? .permissionModes : .approvals) else { return send(try? JSONEncoder().encode(RemoteServerMessage.notice(message: isModeChange ? "\(harness.name) has no permission modes to switch" : "Answer \(harness.name) on your Mac")), to: connection) }
        guard case let .refused(message) = store.press(key, in: sessionID, answering: waitingFor, since: waitingSince) else {
            if isModeChange, harness.modeTracking != nil { streamTranscripts() }
            return
        }

        send(try? JSONEncoder().encode(RemoteServerMessage.notice(message: message)), to: connection)
    }

    private func setPermissionMode(_ target: String, in sessionID: String, from connection: NWConnection) async {
        let harness = (store.sessionsByID[sessionID]?.agent ?? store.tab(forSession: sessionID)?.agent ?? .claude).harness
        guard harness.supports(.permissionModes) else { return send(try? JSONEncoder().encode(RemoteServerMessage.notice(message: "\(harness.name) has no permission modes to switch")), to: connection) }

        let reportedMode = clients.values.first { $0.sessionID == sessionID }?.activity.permissionMode
        let outcome = await store.setMode(sessionID, to: target, reportedMode: reportedMode)
        remoteLog.info("permissionMode \(sessionID, privacy: .public) to \(target, privacy: .public), reported \(reportedMode ?? "none", privacy: .public), \(String(describing: outcome), privacy: .public)")
        guard case let .refused(message) = outcome else {
            if harness.modeTracking != nil { streamTranscripts() }
            return
        }

        send(try? JSONEncoder().encode(RemoteServerMessage.notice(message: message)), to: connection)
    }

    private func perform(_ action: RemoteSessionAction, on sessionID: String, from connection: NWConnection) {
        switch action {
        case .show:
            store.activate(.session(sessionID))
            NSApp?.activate()

        case .pin:
            store.pin(sessionID)

        case .unpin:
            store.unpin(sessionID)

        case .markRead:
            store.markRead(sessionID)

        case .markUnread:
            store.markUnread(sessionID)

        case .archive:
            guard !["busy", "waiting"].contains(store.liveBySession[sessionID]?.status) else {
                let harness = (store.sessionsByID[sessionID]?.agent ?? store.tab(forSession: sessionID)?.agent ?? .claude).harness
                return send(try? JSONEncoder().encode(RemoteServerMessage.notice(message: "\(harness.name) is working or waiting for an answer, so the session wasn’t marked as done")), to: connection)
            }

            store.archive(sessionID)

        case .dismissQuestion:
            store.dismissQuestion(sessionID)

        case .flag:
            store.flag(sessionID)

        case .unflag:
            store.unflag(sessionID)

        case .unarchive:
            store.unarchive(sessionID)

        case .snoozeOneHour:
            store.snooze(sessionID, .until(.now.addingTimeInterval(3600)))

        case .snoozeTomorrow:
            store.snooze(sessionID, .until(SessionSnooze.tomorrowMorning(after: .now)))

        case .snoozeUntilNeedsYou:
            store.snooze(sessionID, .needsYou)

        case .unsnooze:
            store.unsnooze(sessionID)

        case .interrupt:
            guard case let .refused(message) = store.interrupt(sessionID) else { return }

            send(try? JSONEncoder().encode(RemoteServerMessage.notice(message: message)), to: connection)
        }
    }

    private func move(_ sessionID: String, to target: MoveTarget, from connection: NWConnection) async {
        let reply: RemoteServerMessage
        do {
            reply = try await .sessionMoved(from: sessionID, to: store.move(sessionID, to: target, selectsTab: false), error: nil)
        } catch {
            reply = .sessionMoved(from: sessionID, to: nil, error: MoveFailure.message(of: error))
        }
        send(try? JSONEncoder().encode(reply), to: connection)
    }

    private func observeMoveMacs() {
        guard listener != nil else { return }

        moveMacs = withObservationTracking {
            store.machines.connections.filter(\.takesMoves).map { RemoteMoveMac(name: $0.machine.name, host: $0.machine.url.host()) }
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeMoveMacs() }
        }
        for client in clients.values where client.wantsMoveMacs { send(try? JSONEncoder().encode(RemoteServerMessage.moveMacs(moveMacs)), to: client.connection) }
    }

    private var remoteAgents: [Agent] {
        Agent.allCases.filter { Store.isEnabled($0) && $0.harness.supports(.remote) }
    }

    private var defaultRemoteAgent: Agent {
        let preferred = Store.defaultAgent
        let agents = remoteAgents
        return agents.contains(preferred) ? preferred : agents.first ?? preferred
    }

    private var launchOptions: RemoteLaunchOptions {
        let folders = store.knownFolders.prefix(30).map(\.path)
        let agents = remoteAgents.map { agent in
            let defaults = LaunchChoice(agent: agent)
            let models = store.launchModels[agent]?.map { RemoteLaunchModel(slug: $0.slug, title: $0.title, efforts: $0.efforts) }
            return RemoteLaunchAgent(id: agent.rawValue, name: agent.name, asset: agent.harness.asset, worktreeFolders: folders.filter { Store.canStartInWorktree(agent, in: $0) }, models: models, defaultModel: defaults.model.isEmpty ? nil : defaults.model, defaultEffort: defaults.effort.isEmpty ? nil : defaults.effort, needsPrompt: agent.harness.claimsNewSession)
        }
        return RemoteLaunchOptions(agents: agents, defaultAgent: defaultRemoteAgent.rawValue, startsInWorktree: UserDefaults.standard.bool(forKey: GeneralSettings.worktreeKey))
    }

    private var inboxMessage: RemoteInbox {
        let pullRequests = store.inbox.map { inbox in
            PullRequestInbox.rank("", in: inbox, now: .now).pullRequests.map { pullRequest in
                RemoteInboxItem(kind: .pullRequest, repository: pullRequest.repository, number: pullRequest.number, title: pullRequest.title, group: pullRequest.role.title, isOpenable: store.opening(of: PullRequestLink(repository: pullRequest.repository, number: pullRequest.number), near: NSHomeDirectory()).isOpenable, updatedAt: pullRequest.updatedAt, author: pullRequest.author, branch: pullRequest.branch, isDraft: pullRequest.isDraft, checks: pullRequest.checks?.rawValue)
            }
        }
        let issues = store.issueInbox.map { inbox in
            IssueInbox.rank("", in: inbox, now: .now).issues.map { issue in
                RemoteInboxItem(kind: .issue, repository: issue.repository, number: issue.number, title: issue.title, group: issue.role.title, isOpenable: issue.openPullRequestCount > 0 || store.localCheckout(of: issue.repository, near: NSHomeDirectory()) != nil, updatedAt: issue.updatedAt, author: issue.author)
            }
        }
        return RemoteInbox(pullRequests: pullRequests, issues: issues)
    }

    private func sendInbox(to connection: NWConnection) async {
        store.refreshInbox()
        store.refreshIssueInbox()
        for _ in 0..<40 where (store.inbox == nil && store.isInboxLoading) || (store.issueInbox == nil && store.isIssueInboxLoading) {
            try? await Task.sleep(for: .milliseconds(200))
        }
        send(try? JSONEncoder().encode(RemoteServerMessage.inbox(inboxMessage)), to: connection)
    }

    private func startItem(_ kind: RemoteInboxItem.Kind, repository: String, number: Int, from connection: NWConnection) async {
        let notice = await kind == .pullRequest ? startPullRequest(repository: repository, number: number) : startIssue(repository: repository, number: number)
        guard let notice else { return }

        send(try? JSONEncoder().encode(RemoteServerMessage.notice(message: notice)), to: connection)
    }

    private func startPullRequest(repository: String, number: Int) -> String? {
        guard let pullRequest = store.inbox?.first(where: { $0.repository == repository && $0.number == number }) else { return "That pull request is no longer in your list" }

        let link = PullRequestLink(repository: pullRequest.repository, number: pullRequest.number)
        let opening = store.opening(of: link, near: NSHomeDirectory())
        guard opening.isOpenable else { return "No local checkout of \(repository)" }

        return store.openPullRequest(link, url: pullRequest.url, opening: opening) ? nil : "Couldn’t open the pull request"
    }

    private func startIssue(repository: String, number: Int) async -> String? {
        guard let issue = store.issueInbox?.first(where: { $0.repository == repository && $0.number == number }), let reference = IssueReference.parse(issue.id) else { return "That issue is no longer in your list" }

        let result = await Task.detached { PullRequestStatus.linkedPullRequests(issue: reference) }.value
        guard case let .success(linked) = result else { return "Couldn’t look up the issue with the GitHub CLI (gh)" }
        guard !linked.isEmpty else {
            guard store.localCheckout(of: repository, near: NSHomeDirectory()) != nil else { return "No local checkout of \(repository)" }

            store.startIssueSession(repository: repository, number: number, url: issue.url, title: issue.title)
            return nil
        }

        let openable = linked.filter { store.opening(of: $0.link, near: NSHomeDirectory()).isOpenable }
        guard !openable.isEmpty else { return "No local checkout of \(repository)" }

        var selectsTab = true
        for pullRequest in openable where store.openPullRequest(pullRequest.link, url: pullRequest.url, opening: store.opening(of: pullRequest.link, near: NSHomeDirectory()), selectsTab: selectsTab) {
            selectsTab = false
        }
        return selectsTab ? "Couldn’t open the linked pull requests" : nil
    }

    private func createProject(in folder: String, agent name: String) async -> String? {
        guard store.localProjectsEnabled else { return "Projects are turned off in Berth on that Mac." }
        guard let agent = remoteAgents.first(where: { $0.rawValue == name }) else { return "That agent is turned off in Berth on that Mac." }

        let path = (folder as NSString).expandingTildeInPath
        guard RemoteTerminals.isShared || RemoteProjectFeature.suggestedFolders(from: store.knownFolders.map(\.path)).contains(path) else { return "Choose a suggested folder, or turn on “\(SettingsIndex.entry(.remoteTerminals).title)” in Berth’s Remote settings on that Mac." }

        switch await store.createProject(in: path, agent: agent) {
        case let .success(id): return await openProject(id)
        case let .failure(failure): return failure.message
        }
    }

    private func openProject(_ id: FolderProject.ID) async -> String? {
        do throws(ProjectFailure) {
            _ = try await store.orchestrator(for: id)
            return nil
        } catch {
            return error.message
        }
    }

    /// An iPhone with an older Berth has its own composer for a project.
    private func submit(_ text: String, toProject id: FolderProject.ID) async -> String? {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text.utf8.count <= 64_000, !text.contains("\0") else { return "Send a nonempty message under 64 KB." }

        do throws(ProjectFailure) {
            let tab = try await store.orchestrator(for: id)
            guard case let .refused(reason) = await store.sendWhenReady(text, to: tab.id, waiting: 15) else { return nil }

            return reason
        } catch {
            return error.message
        }
    }

    // The client looks up the project it changed when the result arrives, so the list goes first.
    private func finishProject(_ request: UUID, error: String?, for connection: NWConnection) {
        sendSessions(sessionsMessage, to: ObjectIdentifier(connection))
        send(try? JSONEncoder().encode(RemoteServerMessage.projectResult(request: request, error: error)), to: connection)
    }

    private func startSession(_ start: RemoteSessionStart, from connection: NWConnection) async {
        let folder = (start.folder as NSString).expandingTildeInPath
        let folderExists = await Task.detached { assertingOffMain { FileManager.default.fileExists(atPath: folder) } }.value
        guard RemoteTerminals.isShared || store.knownFolders.contains(where: { $0.path == folder }), folderExists else { return send(try? JSONEncoder().encode(RemoteServerMessage.notice(message: "Unknown folder")), to: connection) }

        let agent = start.agent.map { Agent(rawValue: $0) } ?? defaultRemoteAgent
        guard let agent, Store.isEnabled(agent), agent.harness.supports(.remote) else { return send(try? JSONEncoder().encode(RemoteServerMessage.notice(message: "Unknown agent")), to: connection) }

        let sendsOnLaunch = agent.harness.launchPromptVariable != nil
        let startsOnFirstMessage = agent.harness.claimsNewSession
        guard !startsOnFirstMessage || !start.prompt.allSatisfy(\.isWhitespace) else { return send(try? JSONEncoder().encode(RemoteServerMessage.notice(message: "\(agent.name) needs an opening prompt, so it wasn’t started")), to: connection) }

        let checkout: NewSessionCheckout = switch start.checkout {
        case .main: .main
        case .worktree: .worktree
        case nil: .preferred
        }
        let launchPrompt = sendsOnLaunch ? start.prompt : nil
        let options = start.model == nil && start.effort == nil ? nil : LaunchOptions(model: start.model, effort: start.effort)
        guard let tabID = store.openSession(agent, cwd: folder, checkout: checkout, pasting: launchPrompt, options: options) else { return send(try? JSONEncoder().encode(RemoteServerMessage.notice(message: "The folder is missing")), to: connection) }

        if startsOnFirstMessage, !sendsOnLaunch { Task { await store.deliver(start.prompt, to: tabID) } }
        let deadline = Date.now + (sendsOnLaunch ? 10 : 70)
        while let tab = store.tabs.first(where: { $0.id == tabID }), tab.sessionID == nil, store.liveBySession[tabID.uuidString] == nil, Date.now < deadline { try? await Task.sleep(for: .milliseconds(200)) }
        guard let tab = store.tabs.first(where: { $0.id == tabID }), case let sessionID = BrowserModel.key(of: tab), tab.sessionID != nil || store.liveBySession[sessionID] != nil else { return send(try? JSONEncoder().encode(RemoteServerMessage.notice(message: "\(agent.name) hasn’t started the session yet. It may be waiting for an answer on your Mac.")), to: connection) }

        send(try? JSONEncoder().encode(RemoteServerMessage.opened(sessionID: sessionID)), to: connection)
        guard !startsOnFirstMessage else { return }
        guard start.prompt.isEmpty else { return await submit(start.prompt, attachments: [], in: sessionID, from: connection) }

        for _ in 0..<50 where store.liveBySession[sessionID] == nil { try? await Task.sleep(for: .milliseconds(200)) }
        guard store.liveBySession[sessionID] == nil, store.tab(forSession: sessionID) != nil else { return }

        send(try? JSONEncoder().encode(RemoteServerMessage.notice(message: "\(agent.name) hasn’t started the session yet. It may be waiting for an answer on your Mac.")), to: connection)
    }

    private func send(_ data: Data?, to connection: NWConnection, as label: String? = nil) {
        guard let data else { return }

        let context = NWConnection.ContentContext(identifier: "message", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)])
        guard let label else { return connection.send(content: data, contentContext: context, isComplete: true, completion: .idempotent) }

        let began = ContinuousClock.now
        connection.send(content: data, contentContext: context, isComplete: true, completion: .contentProcessed { error in
            remoteLog.info("\(label, privacy: .public) sent, \(data.count) bytes in \(Int((ContinuousClock.now - began) / .milliseconds(1))) ms\(error == nil ? "" : ", failed", privacy: .public)")
        })
    }
}

private extension RemoteAgent {
    init(harness: Harness, models: [HarnessModel]?) {
        let supportsSettings = harness.supports(.modelEffortMenu)
        self.init(name: harness.name, asset: harness.asset, canChangeSettings: supportsSettings, canAttach: harness.supports(.attachments), canRunBash: harness.supports(.bashMode), canAnswerWithText: harness.supports(.questionText), approvalKeys: harness.readApproval == nil ? nil : harness.approvalKeys, models: harness.modelSwitching == nil ? nil : models?.map { RemoteModelOption(slug: $0.slug, title: $0.title) })
    }
}
