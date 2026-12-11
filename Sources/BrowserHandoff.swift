import BerthCore
import BerthUI
import Foundation
import os
import WebKit

private let handoffLog = Logger(subsystem: "dev.gustaf.berth", category: "browser-handoff")

extension BrowserModel {
    #if DEBUG
    private(set) static var snapshotReloads: [UUID] = []
    #endif

    func remoteTabs(in key: String) -> [RemoteBrowserTab] {
        tabs(in: key).compactMap { tab in
            guard let url = tab.url, RemoteBrowserHandoff.isPhoneReachable(url) else { return nil }

            return RemoteBrowserTab(id: tab.id.uuidString, title: tab.title, url: url.absoluteString)
        }
    }

    func applyPhoneCookies(_ cookies: [RemoteCookie], hosts: [String], tabID: String?, in key: String) async -> RemoteBrowserHandoff.Outcome {
        let outcome = RemoteBrowserHandoff.accepted(cookies, visitedHosts: hosts)
        let cookieStore = websiteDataStore.httpCookieStore
        for cookie in outcome.accepted.compactMap(Self.httpCookie) { await cookieStore.setCookie(cookie) }
        handoffLog.info("phone cookies in session \(key, privacy: .public): \(outcome.accepted.count) applied, \(outcome.refused) refused")

        let domains = outcome.accepted.map { $0.domain.lowercased().drop { $0 == "." }.description }
        let targets = tabs(in: key).filter { tab in
            if let tabID { return tab.id.uuidString == tabID }

            guard let host = tab.url?.host(percentEncoded: false)?.lowercased() else { return false }

            return domains.contains { host == $0 || host.hasSuffix("." + $0) }
        }
        for tab in targets where !outcome.accepted.isEmpty {
            #if DEBUG
            Self.snapshotReloads.append(tab.id)
            #endif
            tab.reload()
        }
        return outcome
    }

    private static func httpCookie(_ cookie: RemoteCookie) -> HTTPCookie? {
        var properties: [HTTPCookiePropertyKey: Any] = [.name: cookie.name, .value: cookie.value, .domain: cookie.domain, .path: cookie.path]
        if cookie.isSecure { properties[.secure] = "TRUE" }
        if cookie.isHTTPOnly { properties[HTTPCookiePropertyKey("HttpOnly")] = "TRUE" }
        if let expires = cookie.expires { properties[.expires] = Date(timeIntervalSince1970: expires) }
        if let sameSite = cookie.sameSite { properties[.sameSitePolicy] = sameSite }
        return HTTPCookie(properties: properties)
    }
}
