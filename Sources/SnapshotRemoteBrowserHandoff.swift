#if DEBUG
import AppKit
import BerthCore
import CryptoKit
import Foundation
import WebKit

extension Snapshot {
    static func captureRemoteBrowserHandoff(store: Store) async {
        guard ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil, let token = UserDefaults.standard.string(forKey: RemoteServer.tokenKey)
        else { fail("-snapshotRemoteBrowserHandoff needs CFFIXED_USER_HOME, -snapshotRemote YES -remoteEnabled YES -remoteToken and -snapshotRemotePort") }

        let watchdog = Task {
            try? await Task.sleep(for: .seconds(60))
            fail("the browser handoff probe timed out")
        }
        do {
            try await probeBrowserHandoff(store: store, token: token)
        } catch {
            fail(error.localizedDescription)
        }
        watchdog.cancel()
        print("remote browser handoff probe passed")
        store.isTerminating = true
        ProcessAncestry.hangUpDescendants()
        exit(0)
    }

    private static func probeBrowserHandoff(store: Store, token: String) async throws {
        let sessionID = UUID()
        store.openShell(cwd: NSTemporaryDirectory(), command: "exec cat", id: sessionID)
        store.tabs.replaceAll(store.tabs.map { tab in
            guard tab.id == sessionID else { return tab }

            return Tab(id: sessionID, kind: .claude, cwd: tab.cwd, sessionID: sessionID.uuidString, terminal: tab.terminal)
        })
        let key = sessionID.uuidString
        store.browser.open(URL(string: "https://login.acme.test/signin")!, in: key)
        store.browser.open(URL(string: "http://localhost:3000/")!, in: key)

        let socket = URLSession.shared.webSocketTask(with: URL(string: "ws://127.0.0.1:\(RemoteServer.port)")!)
        socket.resume()

        func next() async throws -> RemoteServerMessage {
            guard case let .string(text) = try await socket.receive() else { fail("the remote server sent a binary frame") }

            return try JSONDecoder().decode(RemoteServerMessage.self, from: Data(text.utf8))
        }

        func send(_ message: RemoteClientMessage) async throws {
            try await socket.send(.string(String(decoding: JSONEncoder().encode(message), as: UTF8.self)))
        }

        guard case let .challenge(nonce) = try await next() else { fail("the remote server should open with a challenge") }

        try await send(.auth(hmac: Data(HMAC<SHA256>.authenticationCode(for: nonce, using: SymmetricKey(data: Data(token.utf8))))))
        guard case let .sessions(_, _, features, _) = try await next(), features?.contains(RemoteBrowserHandoffFeature.name) == true else { fail("the sessions message should advertise browserHandoff") }

        try await send(.browserTabs(sessionID: key))
        var tabs: [RemoteBrowserTab] = []
        while tabs.isEmpty, case let message = try await next() {
            if case let .browserTabs(_, listed) = message { tabs = listed }
        }
        guard tabs.map(\.url) == ["https://login.acme.test/signin"] else { fail("the phone should see only the reachable tab, got \(tabs.map(\.url))") }

        print("remote browser handoff PASS phone sees \(tabs.count) tab, localhost hidden")

        let cookieStore = store.browser.websiteDataStore.httpCookieStore
        func signedInNames() async -> [String] {
            await cookieStore.allCookies().filter { $0.domain.hasSuffix("acme.test") || $0.domain.hasSuffix("bank.test") }.map { "\($0.name)@\($0.domain)" }.sorted()
        }
        let before = await signedInNames()
        guard before.isEmpty else { fail("the Mac store should start without the fixture cookies, got \(before)") }

        print("remote browser handoff before: Mac store has \(before.count) fixture cookies, \(BrowserModel.snapshotReloads.count) reloads")
        let expires = Date.now.addingTimeInterval(3600).timeIntervalSince1970
        let cookies = [
            RemoteCookie(name: "sid", value: "fixture-session", domain: ".acme.test", path: "/", expires: expires, isSecure: true, isHTTPOnly: true, sameSite: nil),
            RemoteCookie(name: "stolen", value: "x", domain: "bank.test", path: "/", expires: expires, isSecure: true, isHTTPOnly: true, sameSite: nil),
            RemoteCookie(name: "local", value: "x", domain: "localhost", path: "/", expires: expires, isSecure: false, isHTTPOnly: false, sameSite: nil),
        ]
        try await send(.browserCookies(sessionID: key, tabID: tabs[0].id, hosts: ["login.acme.test"], cookies: cookies))
        var result: (applied: Int, refused: Int)?
        while result == nil, case let message = try await next() {
            if case let .browserCookiesApplied(_, applied, refused) = message { result = (applied, refused) }
        }
        guard result?.applied == 1, result?.refused == 2 else { fail("the Mac should apply 1 cookie and refuse 2, got \(String(describing: result))") }

        let after = await signedInNames()
        guard after == ["sid@.acme.test"] else { fail("the Mac store should hold only the visited-domain cookie, got \(after)") }
        guard BrowserModel.snapshotReloads.map(\.uuidString) == [tabs[0].id] else { fail("the Mac should reload the handed-off tab, reloaded \(BrowserModel.snapshotReloads)") }

        print("remote browser handoff PASS Mac store now has \(after), refused \(result?.refused ?? 0), reloaded the tab")
    }
}
#endif
