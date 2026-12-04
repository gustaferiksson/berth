import BerthCore
import Foundation
import Testing

struct RemoteBrowserHandoffTests {
    private func cookie(_ name: String = "sid", value: String = "abc", domain: String = ".acme.test", path: String = "/", expires: Double? = nil) -> RemoteCookie {
        RemoteCookie(name: name, value: value, domain: domain, path: path, expires: expires, isSecure: true, isHTTPOnly: true, sameSite: nil)
    }

    @Test func keepsCookiesForVisitedHostsAndTheirParentDomains() {
        let outcome = RemoteBrowserHandoff.accepted([cookie(), cookie("a", domain: "login.acme.test")], visitedHosts: ["login.acme.test"])

        #expect(outcome.accepted.count == 2)
        #expect(outcome.refused == 0)
    }

    @Test func refusesDomainsTheSheetNeverVisited() {
        let outcome = RemoteBrowserHandoff.accepted([cookie(domain: "bank.test"), cookie(domain: "other.acme.test"), cookie(domain: "evilacme.test")], visitedHosts: ["login.acme.test"])

        #expect(outcome.accepted.isEmpty)
        #expect(outcome.refused == 3)
    }

    @Test func refusesLoopbackLocalAndIPHosts() {
        let hosts = ["localhost", "app.localhost", "127.0.0.1", "192.168.1.5", "::1", "printer.local", "intranet", "com"]
        let outcome = RemoteBrowserHandoff.accepted(hosts.map { cookie(domain: $0) }, visitedHosts: hosts)

        #expect(outcome.accepted.isEmpty)
    }

    @Test func refusesMalformedCookiesAndExpiredOnes() {
        let now = Date(timeIntervalSince1970: 1000)
        let bad = [cookie(""), cookie("a;b"), cookie("a=b"), cookie(value: "x;y"), cookie(value: "x\ny"), cookie(path: "x"), cookie(expires: 999)]
        let good = cookie(expires: 2000)

        let outcome = RemoteBrowserHandoff.accepted(bad + [good], visitedHosts: ["acme.test"], now: now)

        #expect(outcome.accepted == [good])
        #expect(outcome.refused == bad.count)
    }

    @Test func refusesOversizedValuesAndWholePayloadsOverTheCaps() {
        let huge = cookie(value: String(repeating: "a", count: RemoteBrowserHandoff.maxValueBytes + 1))
        #expect(RemoteBrowserHandoff.accepted([huge], visitedHosts: ["acme.test"]).accepted.isEmpty)

        let many = (0 ... RemoteBrowserHandoff.maxCookies).map { cookie("c\($0)") }
        let outcome = RemoteBrowserHandoff.accepted(many, visitedHosts: ["acme.test"])
        #expect(outcome.accepted.isEmpty)
        #expect(outcome.refused == many.count)
    }

    @Test func ignoresVisitedHostsBeyondTheCapAndNonPublicOnes() {
        let outcome = RemoteBrowserHandoff.accepted([cookie(domain: "late.test")], visitedHosts: (0 ..< RemoteBrowserHandoff.maxHosts).map { "h\($0).test" } + ["late.test"])
        #expect(outcome.accepted.isEmpty)

        #expect(RemoteBrowserHandoff.accepted([cookie(domain: "acme.test")], visitedHosts: ["10.0.0.1"]).accepted.isEmpty)
    }

    @Test func hidesTabsThePhoneCannotOpen() throws {
        let urls = ["https://acme.test/login": true, "http://localhost:3000": false, "http://127.0.0.1:8080": false, "http://192.168.1.20/x": false, "http://10.1.2.3": false, "http://[::1]:3000": false, "https://8.8.8.8/": true, "file:///tmp/a.html": false, "http://nas.local/": false]
        for (text, expected) in urls {
            #expect(RemoteBrowserHandoff.isPhoneReachable(try #require(URL(string: text))) == expected, "\(text)")
        }
    }

    @Test func messagesRoundTrip() throws {
        let sent = RemoteClientMessage.browserCookies(sessionID: "s1", tabID: "t1", hosts: ["acme.test"], cookies: [cookie()])
        guard case let .browserCookies(sessionID, tabID, hosts, cookies) = try JSONDecoder().decode(RemoteClientMessage.self, from: JSONEncoder().encode(sent)) else { throw CancellationError() }

        #expect(sessionID == "s1")
        #expect(tabID == "t1")
        #expect(hosts == ["acme.test"])
        #expect(cookies == [cookie()])
    }
}
