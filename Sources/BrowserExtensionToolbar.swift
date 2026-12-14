import AppKit
import BerthCore
import SwiftUI
import WebKit

struct BrowserExtensionActions: View {
    let browser: BrowserModel
    let tab: BrowserTab?
    @Environment(\.openSettings) private var openSettings
    @State private var anchor = PopupAnchor()
    @State private var isMenuOpen = false

    var body: some View {
        let actions = browser.extensions.actions(for: tab)
        if !actions.isEmpty {
            HStack(spacing: 0) {
                ForEach(actions, id: \.entry.id) { item in
                    if item.entry.isPinned == true {
                        PinnedExtensionButton(browser: browser, tab: tab, entry: item.entry, manage: manage)
                        BrowserHeader.actionDivider
                    }
                }
                Button { isMenuOpen.toggle() } label: { BrowserHeader.controlIcon("puzzlepiece.extension") }
                    .background(PopupAnchorView(anchor: anchor))
                    .popover(isPresented: $isMenuOpen, arrowEdge: .bottom) {
                        BrowserExtensionMenu(browser: browser, tab: tab) { entry in
                            isMenuOpen = false
                            browser.extensions.perform(entry, for: tab, anchoredTo: anchor.view)
                        }
                    }
                    .accessibilityLabel("Extensions")
                    .help("Extensions")
            }
            .glassEffect(.regular.interactive(), in: .capsule)
            .fixedSize()
        }
    }

    private func manage() {
        UserDefaults.standard.set(SettingsTab.extensions.rawValue, forKey: "settingsTab")
        openSettings()
    }
}

private struct PinnedExtensionButton: View {
    let browser: BrowserModel
    let tab: BrowserTab?
    let entry: BrowserExtensionEntry
    let manage: () -> Void
    @State private var anchor = PopupAnchor()

    var body: some View {
        if let action = browser.extensions.actions(for: tab).first(where: { $0.entry.id == entry.id })?.action {
            Button { browser.extensions.perform(entry, for: tab, anchoredTo: anchor.view) } label: { BrowserExtensionIcon(image: action.icon(for: CGSize(width: 18, height: 18)), badge: action.badgeText) }
                .background(PopupAnchorView(anchor: anchor))
                .disabled(!action.isEnabled)
                .accessibilityLabel(action.label)
                .help(browser.extensions.errors[entry.id] ?? action.label)
                .contextMenu {
                    Button("Unpin") { browser.extensions.setPinned(false, for: entry.id) }
                    Button("Manage Extensions", action: manage)
                }
        }
    }
}

struct BrowserExtensionMenu: View {
    let browser: BrowserModel
    let tab: BrowserTab?
    let select: (BrowserExtensionEntry) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(browser.extensions.actions(for: tab), id: \.entry.id) { item in
                let isPinned = item.entry.isPinned == true
                HStack(spacing: 4) {
                    Button { select(item.entry) } label: {
                        HStack(spacing: 8) {
                            BrowserExtensionIcon(image: item.action.icon(for: CGSize(width: 18, height: 18)), badge: item.action.badgeText, size: 24)
                            Text(item.entry.name)
                            Spacer(minLength: 16)
                        }
                        .contentShape(.rect)
                    }
                    .disabled(!item.action.isEnabled)

                    Button { browser.extensions.setPinned(!isPinned, for: item.entry.id) } label: {
                        Image(systemName: isPinned ? "pin.slash" : "pin")
                            .frame(width: 24, height: 24)
                            .contentShape(.rect)
                            .accessibilityHidden(true)
                    }
                    .accessibilityLabel(isPinned ? "Unpin from Toolbar" : "Pin to Toolbar")
                    .help(isPinned ? "Unpin from Toolbar" : "Pin to Toolbar")
                }
            }
        }
        .buttonStyle(.plain)
        .padding(10)
        .frame(minWidth: 240)
    }
}

struct BrowserExtensionIcon: View {
    let image: NSImage?
    let badge: String
    var size = BrowserHeader.controlSize

    var body: some View {
        Group {
            if let image {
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
        .frame(width: size, height: size)
        .overlay(alignment: .topTrailing) {
            if !badge.isEmpty {
                Text(badge)
                    .font(.system(size: 9, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize()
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
