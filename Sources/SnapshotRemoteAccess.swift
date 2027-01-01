#if DEBUG
import AppKit
import BerthCore
import CryptoKit
import Foundation

extension Snapshot {
    private struct AccessScenario {
        let name: String
        let arguments: [String]
        let subject: RemoteAccessRequest.Subject
        let phoneAllows: Bool?
    }

    static func captureRemoteAccess(store: Store) async {
        guard ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil,
              UserDefaults.standard.bool(forKey: ControlService.enabledKey), let tool = ControlService.cliTool,
              let token = UserDefaults.standard.string(forKey: RemoteServer.tokenKey)
        else { fail("-snapshotRemoteAccess needs CFFIXED_USER_HOME, -controlEnabled YES, -snapshotRemote YES -remoteEnabled YES -remoteToken and the embedded berth-cli") }

        let watchdog = Task {
            try? await Task.sleep(for: .seconds(90))
            fail("the remote access probe timed out")
        }
        do {
            try await probeRemoteAccess(store: store, tool: tool, token: token)
        } catch {
            fail(error.localizedDescription)
        }
        watchdog.cancel()
        print("remote access probe passed")
        store.isTerminating = true
        ProcessAncestry.hangUpDescendants()
        exit(0)
    }

    private static func probeRemoteAccess(store: Store, tool: URL, token: String) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "berth-remote-access-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        store.control.update()
        let socket = URLSession.shared.webSocketTask(with: URL(string: "ws://127.0.0.1:\(RemoteServer.port)")!)
        socket.resume()

        func next() async throws -> RemoteServerMessage {
            guard case let .string(text) = try await socket.receive() else { fail("the remote server sent a binary frame") }

            return try JSONDecoder().decode(RemoteServerMessage.self, from: Data(text.utf8))
        }

        func send(_ message: RemoteClientMessage) async throws {
            try await socket.send(.string(String(decoding: JSONEncoder().encode(message), as: UTF8.self)))
        }

        func nextRequests() async throws -> [RemoteAccessRequest] {
            while true {
                if case let .accessRequests(requests) = try await next() { return requests }
            }
        }

        guard case let .challenge(nonce) = try await next() else { fail("the remote server should open with a challenge") }

        try await send(.auth(hmac: Data(HMAC<SHA256>.authenticationCode(for: nonce, using: SymmetricKey(data: Data(token.utf8))))))
        guard case let .sessions(_, _, features, _) = try await next(), features?.contains(RemoteAccessFeature.name) == true else { fail("the sessions message should advertise accessRequests") }

        try await send(.accessRequests)
        guard try await nextRequests().isEmpty else { fail("a phone that subscribes with nothing pending should get an empty list") }

        print("remote access PASS subscribed, nothing pending")
        let scenarios = [
            AccessScenario(name: "phone allows a browser request", arguments: ["browser", "tabs"], subject: .browser, phoneAllows: true),
            AccessScenario(name: "phone denies a browser request", arguments: ["browser", "tabs"], subject: .browser, phoneAllows: false),
            AccessScenario(name: "phone denies a simulator request", arguments: ["sim", "devices"], subject: .simulator, phoneAllows: false),
            AccessScenario(name: "Mac allows and the phone's request clears", arguments: ["browser", "tabs"], subject: .browser, phoneAllows: nil),
        ]
        for scenario in scenarios {
            let sessionID = UUID()
            let caller = UUID()
            store.openShell(cwd: folder.path, command: "exec cat", id: sessionID)
            store.tabs.replaceAll(store.tabs.map { tab in
                guard tab.id == sessionID else { return tab }

                return Tab(id: sessionID, kind: .claude, cwd: folder.path, sessionID: sessionID.uuidString, terminal: tab.terminal)
            })
            store.openShell(cwd: folder.path, command: "exec cat", id: caller, parent: sessionID)
            let environment = store.control.environment(for: caller)
            let cli = Task { await runControlCLI(tool, arguments: scenario.arguments, environment: environment) }

            let pending = try await nextRequests()
            guard pending.count == 1, let request = pending.first, request.subject == scenario.subject else { fail("\(scenario.name): the phone should be told about one \(scenario.subject) request, got \(pending)") }

            let access = scenario.subject == .browser ? store.browser.access : store.simulator.access
            guard access.requests.count == 1 else { fail("\(scenario.name): the Mac should show the same request") }

            print("remote access \(scenario.name): phone sees \(request.subject) request for \"\(request.title)\" in \(URL(filePath: request.folder).lastPathComponent)")
            try? await Task.sleep(for: .milliseconds(500))
            if let phoneAllows = scenario.phoneAllows {
                try await send(.accessDecision(id: request.id, isAllowed: phoneAllows))
            } else if let macRequest = access.requests.first {
                access.resolve(macRequest, with: .allowed)
            }

            guard try await nextRequests().isEmpty, access.requests.isEmpty else { fail("\(scenario.name): the answer should clear the request on both devices") }

            let result = await cli.value
            let expectsAllow = scenario.phoneAllows ?? true
            print("remote access \(scenario.name): CLI [\(result.status)] \(result.output)")
            guard expectsAllow ? result.status == 0 : result.status == 1 && result.output == "berth: " + access.subject.deniedMessage else { fail("\(scenario.name): the blocked CLI call should \(expectsAllow ? "run" : "be denied")") }

            print("remote access PASS \(scenario.name)")
        }
    }
}
#endif
