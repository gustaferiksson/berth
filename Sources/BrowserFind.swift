import SwiftUI
import WebKit

struct BrowserFind {
    var query = ""
    var total: Int?
    var selected: Int?
    var focusRequests = 1
}

extension BrowserTab {
    func openFind() {
        find = find ?? BrowserFind()
        find?.focusRequests += 1
    }

    func setFindQuery(_ query: String) async {
        find?.query = query
        find?.selected = nil
        find?.total = nil
        guard let webView = loadedWebView else { return }
        guard !query.isEmpty else {
            _ = try? await webView.evaluateJavaScript("getSelection().removeAllRanges()")
            return
        }

        let script = "const needle = query.toLowerCase(); let count = 0; let index = 0; const text = (document.body?.innerText ?? '').toLowerCase(); while ((index = text.indexOf(needle, index)) !== -1) { count += 1; index += needle.length } return count"
        let total = await (try? webView.callAsyncJavaScript(script, arguments: ["query": query], contentWorld: .defaultClient) as? Int) ?? 0
        guard find?.query == query else { return }

        find?.total = total
        guard total > 0, await (try? webView.find(query, configuration: WKFindConfiguration()))?.matchFound == true else { return }

        find?.selected = 0
    }

    func stepFind(backwards: Bool) async {
        guard let webView = loadedWebView, let query = find?.query, !query.isEmpty, let total = find?.total, total > 0 else { return }

        let configuration = WKFindConfiguration()
        configuration.backwards = backwards
        configuration.wraps = true
        guard await (try? webView.find(query, configuration: configuration))?.matchFound == true else { return }

        let next = ((find?.selected ?? 0) + (backwards ? -1 : 1) + total) % total
        find?.selected = next
    }

    func closeFind() {
        guard find != nil else { return }

        find = nil
        guard let webView = loadedWebView else { return }

        webView.evaluateJavaScript("getSelection().removeAllRanges()", completionHandler: nil)
        webView.window?.makeFirstResponder(webView)
    }
}

struct BrowserFindBar: View {
    let tab: BrowserTab
    @State private var selection: TextSelection?
    @FocusState private var isFocused: Bool

    var body: some View {
        let query = Binding(get: { tab.find?.query ?? "" }, set: { value in Task { await tab.setFindQuery(value) } })
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Find", text: query, selection: $selection, prompt: Text("Find in Page"))
                .textFieldStyle(.plain)
                .frame(maxWidth: .infinity)
                .focused($isFocused)
                .onKeyPress(.return, phases: .down) { press in
                    Task { await tab.stepFind(backwards: press.modifiers.contains(.shift)) }
                    return .handled
                }
                .onExitCommand { tab.closeFind() }
            Text("9999 of 9999")
                .hidden()
                .overlay(alignment: .trailing) { Text(count) }
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .fixedSize()
            HStack(spacing: 2) {
                Button("Previous Match", systemImage: "chevron.up") { Task { await tab.stepFind(backwards: true) } }
                    .help("Previous Match (⇧⌘G)")
                Button("Next Match", systemImage: "chevron.down") { Task { await tab.stepFind(backwards: false) } }
                    .help("Next Match (⌘G)")
                Button("Done") { tab.closeFind() }
                    .help("Close (esc)")
            }
            .buttonStyle(.borderless)
            .labelStyle(.iconOnly)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.quaternary, in: .rect(cornerRadius: 8, style: .continuous))
        .onChange(of: tab.find?.focusRequests, initial: true) {
            isFocused = true
            let text = query.wrappedValue
            selection = TextSelection(range: text.startIndex..<text.endIndex)
        }
    }

    private var count: String {
        guard let find = tab.find, !find.query.isEmpty, let total = find.total else { return "" }

        if total == 0 { return "No results" }
        return find.selected.map { "\($0 + 1) of \(total)" } ?? "\(total) results"
    }
}
