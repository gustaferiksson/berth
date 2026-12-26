import SwiftUI
import WebKit

struct BrowserSignIn: Identifiable, Equatable {
    let id = UUID()
    let sessionID: String
    let tabID: String?
    let url: URL
    let title: String
}

struct BrowserSignInSheet: View {
    let signIn: BrowserSignIn

    @Environment(RemoteClient.self) private var client
    @Environment(\.dismiss) private var dismiss
    @State private var page: PhoneBrowserPage

    init(signIn: BrowserSignIn) {
        self.signIn = signIn
        _page = State(initialValue: PhoneBrowserPage(url: signIn.url))
    }

    var body: some View {
        NavigationStack {
            PhoneWebView(page: page)
                .ignoresSafeArea(edges: .bottom)
                .overlay(alignment: .top) {
                    if page.isLoading {
                        ProgressView(value: page.progress)
                            .progressViewStyle(.linear)
                            .accessibilityLabel("Loading")
                    }
                }
                .safeAreaInset(edge: .bottom) {
                    Text("Localhost and private network pages can’t open on this device.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                        .padding(.vertical, 6)
                        .glassEffect(.regular, in: .capsule)
                        .padding(.horizontal)
                }
                .navigationTitle(page.title.isEmpty ? page.host : page.title)
                .navigationSubtitle(page.title.isEmpty ? "" : page.host)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            Task {
                                let handoff = await page.cookiesToSend()
                                if !handoff.cookies.isEmpty { client.sendCookies(handoff.cookies, hosts: handoff.hosts, from: signIn) }
                                dismiss()
                            }
                        }
                    }
                    ToolbarItemGroup(placement: .bottomBar) {
                        Button("Back", systemImage: "chevron.backward") { page.webView.goBack() }
                            .disabled(!page.canGoBack)
                        Button("Forward", systemImage: "chevron.forward") { page.webView.goForward() }
                            .disabled(!page.canGoForward)
                    }
                }
        }
        .interactiveDismissDisabled()
    }
}

@Observable
final class PhoneBrowserPage: NSObject, WKNavigationDelegate {
    let webView: WKWebView
    private(set) var title = ""
    private(set) var host: String
    private(set) var isLoading = false
    private(set) var progress = 0.0
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    @ObservationIgnored private var visitedHosts: Set<String>
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []

    init(url: URL) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.allowsInlineMediaPlayback = true
        webView = WKWebView(frame: .zero, configuration: configuration)
        webView.allowsBackForwardNavigationGestures = true
        let host = url.host(percentEncoded: false) ?? ""
        self.host = host
        visitedHosts = [host.lowercased()]
        super.init()
        webView.navigationDelegate = self
        observations = [
            webView.observe(\.title, options: [.initial, .new]) { [weak self] view, _ in MainActor.assumeIsolated { self?.title = view.title ?? "" } },
            webView.observe(\.estimatedProgress, options: [.initial, .new]) { [weak self] view, _ in MainActor.assumeIsolated { self?.progress = view.estimatedProgress } },
            webView.observe(\.isLoading, options: [.initial, .new]) { [weak self] view, _ in MainActor.assumeIsolated { self?.isLoading = view.isLoading } },
            webView.observe(\.canGoBack, options: [.initial, .new]) { [weak self] view, _ in MainActor.assumeIsolated { self?.canGoBack = view.canGoBack } },
            webView.observe(\.canGoForward, options: [.initial, .new]) { [weak self] view, _ in MainActor.assumeIsolated { self?.canGoForward = view.canGoForward } },
            webView.observe(\.url, options: [.new]) { [weak self] view, _ in MainActor.assumeIsolated { self?.visit(view.url) } },
        ]
        webView.load(URLRequest(url: url))
    }

    private func visit(_ url: URL?) {
        guard let host = url?.host(percentEncoded: false)?.lowercased(), !host.isEmpty else { return }

        self.host = host
        visitedHosts.insert(host)
    }

    func webView(_ webView: WKWebView, didReceiveServerRedirectForProvisionalNavigation _: WKNavigation?) {
        visit(webView.url)
    }

    func cookiesToSend() async -> (cookies: [RemoteCookie], hosts: [String]) {
        let hosts = visitedHosts
        let cookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies().compactMap { cookie -> RemoteCookie? in
            let domain = cookie.domain.lowercased().drop { $0 == "." }
            guard hosts.contains(where: { $0 == domain || $0.hasSuffix("." + domain) }) else { return nil }

            return RemoteCookie(name: cookie.name, value: cookie.value, domain: cookie.domain, path: cookie.path, expires: cookie.expiresDate?.timeIntervalSince1970, isSecure: cookie.isSecure, isHTTPOnly: cookie.isHTTPOnly, sameSite: cookie.sameSitePolicy?.rawValue)
        }
        return (cookies, hosts.sorted())
    }
}

private struct PhoneWebView: UIViewRepresentable {
    let page: PhoneBrowserPage

    func makeUIView(context _: Context) -> WKWebView { page.webView }

    func updateUIView(_: WKWebView, context _: Context) {}
}
