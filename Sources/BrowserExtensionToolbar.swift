import AppKit
import SwiftUI
import WebKit

struct BrowserExtensionActions: View {
    private static let inlineLimit = 3

    let browser: BrowserModel
    let tab: BrowserTab?
    @State private var anchor = PopupAnchor()

    var body: some View {
        let actions = browser.extensions.actions(for: tab)
        if !actions.isEmpty {
            HStack(spacing: 0) {
                if actions.count > Self.inlineLimit {
                    Menu {
                        ForEach(actions, id: \.entry.id) { item in
                            Button(item.action.label) { perform(item.entry) }
                                .disabled(!item.action.isEnabled)
                        }
                    } label: {
                        BrowserHeader.controlIcon("puzzlepiece.extension")
                    }
                    .menuStyle(.button)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .background(PopupAnchorView(anchor: anchor))
                    .accessibilityLabel("Extensions")
                    .help("Extensions")
                } else {
                    ForEach(Array(actions.enumerated()), id: \.element.entry.id) { index, item in
                        if index > 0 { BrowserHeader.actionDivider }
                        Button { perform(item.entry) } label: { icon(item.action) }
                            .background(PopupAnchorView(anchor: anchor))
                            .disabled(!item.action.isEnabled)
                            .accessibilityLabel(item.action.label)
                            .help(browser.extensions.errors[item.entry.id] ?? item.action.label)
                    }
                }
            }
            .glassEffect(.regular.interactive(), in: .capsule)
            .fixedSize()
        }
    }

    private func perform(_ entry: BrowserExtensionEntry) {
        guard let context = browser.extensions.contexts[entry.id] else { return }

        browser.extensions.performAction(context, for: tab, anchoredTo: anchor.view)
    }

    private func icon(_ action: WKWebExtension.Action) -> some View {
        Group {
            if let image = action.icon(for: CGSize(width: 18, height: 18)) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 18, height: 18)
                    .accessibilityHidden(true)
            } else {
                Image(systemName: "puzzlepiece.extension")
                    .font(.system(size: 13, weight: .medium))
                    .accessibilityHidden(true)
            }
        }
        .frame(width: BrowserHeader.controlSize, height: BrowserHeader.controlSize)
        .overlay(alignment: .topTrailing) {
            if !action.badgeText.isEmpty {
                Text(action.badgeText)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 4)
                    .background(.red, in: .capsule)
                    .offset(x: -1, y: 3)
            }
        }
        .contentShape(.rect)
    }
}

final class PopupAnchor {
    weak var view: NSView?
}

private struct PopupAnchorView: NSViewRepresentable {
    let anchor: PopupAnchor

    func makeNSView(context _: Context) -> NSView {
        let view = NSView()
        anchor.view = view
        return view
    }

    func updateNSView(_ view: NSView, context _: Context) {
        anchor.view = view
    }
}
