import Foundation
import WebKit

extension BrowserModel {
    func connection(to machine: Machine.ID) -> MachineConnection? {
        store.machines.connections.first { $0.id == machine }
    }

    /// False while that Mac's pages can't load. Without its proxy the page would come from this Mac's own servers.
    func openTunnel(to machine: Machine.ID, for view: WKWebView) -> Bool {
        guard let connection = connection(to: machine), connection.tunnel.isConnected, connection.tunnel.proxy != nil else { return false }

        let proxies = store.machines.connections.compactMap(\.tunnel.proxy)
        let dataStore = view.configuration.websiteDataStore
        if dataStore.proxyConfigurations.map(\.matchDomains) != proxies.map(\.matchDomains) { dataStore.proxyConfigurations = proxies }
        if let redirects = connection.redirects { view.configuration.userContentController.add(redirects) }
        return true
    }

    func reloadFailedPages(on machine: Machine.ID) {
        for tab in pinned + sessionTabs.values.flatMap(\.self) where tab.elsewhere?.machine == machine && tab.isTunnelled && tab.loadError != nil { tab.reload() }
    }

    func leave(_ machine: Machine.ID) {
        for tab in pinned + sessionTabs.values.flatMap(\.self) where tab.elsewhere?.machine == machine && tab.isTunnelled { tab.leaveMachine() }
        WKContentRuleListStore.default().removeContentRuleList(forIdentifier: LoopbackRewrite(machine: machine).host) { _ in }
    }

    func dataURL(of link: URL, in webView: WKWebView) async -> URL? {
        let script = """
        const response = await fetch(address);
        if (!response.ok) return null;
        const content = await response.blob();
        return await new Promise(resolve => {
          const reader = new FileReader();
          reader.onloadend = () => resolve(reader.result);
          reader.readAsDataURL(content);
        });
        """
        let result = try? await webView.callAsyncJavaScript(script, arguments: ["address": link.absoluteString], in: nil, contentWorld: .defaultClient)
        return (result as? String).flatMap { URL(string: $0) }
    }
}
