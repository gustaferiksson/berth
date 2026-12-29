import AppKit
import BerthCore
import BerthUI
import os
import SwiftUI
import UniformTypeIdentifiers
import WebKit

nonisolated let browserFocusLog = Logger(subsystem: "dev.gustaf.berth", category: "browser-focus")

struct BrowserPane: View {
    let store: Store
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        let browser = store.browser
        let tab = browser.shownTab
        let background = theme.background ?? Color(nsColor: .textBackgroundColor)
        VStack(spacing: 0) {
            BrowserHeader(browser: browser, tab: tab)
            if let tab, tab.find != nil {
                BrowserFindBar(tab: tab)
                    .padding(.bottom, 6)
            }
            Group {
                if let tab, tab.url != nil {
                    BrowserWebView(tab: tab, scrollerStyle: browser.scrollerStyle)
                        .allowsHitTesting(tab.loadError == nil)
                        .accessibilityHidden(tab.loadError != nil)
                } else {
                    ContentUnavailableView {
                        Label("New Tab", systemImage: "globe")
                    } description: {
                        Text("Type an address, or words to search with \(BrowserSearch(rawValue: UserDefaults.standard.string(forKey: BrowserModel.searchKey) ?? "")?.title ?? BrowserSearch.duckDuckGo.title)")
                    } actions: {
                        VStack { BrowserRemotePages(browser: browser) }
                    }
                }
            }
            .clipShape(.rect(cornerRadius: CardBorder.radius - 1, style: .continuous))
            .padding(1)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                if size.width > 0, size.height > 0 { browser.lastPaneSize = size }
            }
            .background(background)
            .overlay {
                if let tab, let error = tab.loadError {
                    BrowserLoadErrorView(error: error, reload: tab.reload)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(background)
                }
            }
            .clipShape(.rect(cornerRadius: CardBorder.radius, style: .continuous))
            .overlay { CardBorder() }
        }
        .overlayPreferenceValue(BrowserSuggestionAnchor.self) { suggestion in
            if let suggestion {
                // swiftlint:disable:next geometry_reader
                GeometryReader { proxy in
                    let field = proxy[suggestion.bounds]
                    let width = min(max(field.width, 320), proxy.size.width - 16)
                    let leading = max(8, min(field.minX, proxy.size.width - width - 8))
                    suggestion.list
                        .frame(width: width)
                        .fixedSize(horizontal: false, vertical: true)
                        .offset(x: leading, y: field.maxY + 5)
                }
            }
        }
        .sheet(isPresented: Bindable(browser).showsHistory) {
            BrowserHistoryView(browser: browser)
        }
    }
}

private struct BrowserLoadErrorView: View {
    let error: BrowserLoadError
    let reload: @MainActor () -> Void

    var body: some View {
        ContentUnavailableView {
            Label {
                Text(error.title)
            } icon: {
                Image(systemName: error.symbol)
                    .accessibilityHidden(true)
            }
        } description: {
            Text(error.explanation)
        } actions: {
            Button("Reload", action: reload)
                .buttonStyle(.berthPrimary)
            Button("Copy Link") { copyToPasteboard(error.url.absoluteString) }
                .buttonStyle(.berth)
        }
    }
}

struct BrowserHeader: View {
    static let controlSize: CGFloat = 32
    private static let wideSpacing: CGFloat = 8
    private static let compactSpacing: CGFloat = 6
    private static let compactThreshold: CGFloat = 640

    let browser: BrowserModel
    let tab: BrowserTab?
    // swiftlint:disable:next geometry_state - the bar width picks compact mode; the pane no longer resizes during column animations
    @State private var width: CGFloat = 0
    // swiftlint:disable:next geometry_state - sizes the selected pinned tab; the pane no longer resizes during column animations
    @State private var pinnedViewportWidth: CGFloat = 0
    @State private var editingTabID: UUID?
    @State private var pinnedDrag: BrowserTabDrag?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let pinned = browser.pinned
        let sessionTabs = browser.sessionKey.map(browser.tabs) ?? []
        let selectedSession = sessionTabs.first { $0 === tab }
        let selectedPinned = pinned.first { $0 === tab }
        let isCompact = width < Self.compactThreshold
        let spacing = isCompact ? Self.compactSpacing : Self.wideSpacing
        let pinnedWidth = min(
            CGFloat(pinned.count) * (Self.controlSize + spacing) - spacing,
            max(Self.controlSize, width * 0.25)
        )

        GlassEffectContainer(spacing: spacing) {
            HStack(spacing: spacing) {
                if !isCompact { navigationControls }
                if !pinned.isEmpty || !sessionTabs.isEmpty {
                    HStack(spacing: spacing) {
                        if !pinned.isEmpty {
                            if selectedPinned == nil {
                                pinnedTabs(pinned, spacing: spacing)
                                    .frame(width: pinnedWidth)
                            } else {
                                expandedPinnedTabs(pinned, spacing: spacing, isCompact: isCompact)
                            }
                        }
                        if !sessionTabs.isEmpty {
                            BrowserSessionTabs(browser: browser, tabs: sessionTabs, selection: selectedSession, showsCapsule: tab != nil, isCompact: isCompact, editingTabID: $editingTabID, select: select)
                        }
                    }
                }
                if selectedSession == nil, selectedPinned == nil {
                    BrowserAddressField(browser: browser, tab: tab, isMerged: false, isCompact: isCompact)
                        .frame(minWidth: 0, idealWidth: 200, maxWidth: .infinity)
                        .frame(height: Self.controlSize)
                }
                if sessionTabs.isEmpty, selectedPinned != nil { Spacer(minLength: 0) }
                trailingActions(tabs: pinned + sessionTabs)
                BrowserExtensionActions(browser: browser, tab: tab)
                BrowserDownloadsButton(browser: browser)
                    .fixedSize()
            }
            .frame(maxWidth: .infinity)
        }
        .frame(height: Self.controlSize + 4)
        .buttonStyle(.plain)
        .font(.callout)
        .padding(.horizontal, spacing)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private func expandedPinnedTabs(_ pinned: [BrowserTab], spacing: CGFloat, isCompact: Bool) -> some View {
        let circlesWidth = CGFloat(pinned.count - 1) * (Self.controlSize + spacing)
        let activeWidth = min(BrowserSessionTabs.maximumTabWidth, max(BrowserSessionTabs.minimumActiveWidth, pinnedViewportWidth - circlesWidth))
        let selection = pinned.first { $0 === tab }?.id
        let reorder = BrowserTabReorder(browser: browser, tabs: pinned, widths: pinned.map { $0 === tab ? activeWidth : Self.controlSize }, spacing: spacing, animation: reduceMotion ? nil : .snappy(duration: 0.2), drag: $pinnedDrag)
        return ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: spacing) {
                    ForEach(pinned.enumerated(), id: \.element.id) { index, pinnedTab in
                        let isSelected = pinnedTab === tab
                        BrowserHeaderTab(browser: browser, tab: pinnedTab, isPinned: true, isSelected: isSelected, isCompact: isCompact, reorder: reorder.actions(for: pinnedTab, at: index), editingTabID: $editingTabID) { select(pinnedTab) }
                            .frame(width: isSelected ? activeWidth : Self.controlSize)
                            .reordered(reorder, at: index)
                            .id(pinnedTab.id)
                    }
                }
                .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: pinned.map(\.id))
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
            .frame(minWidth: BrowserSessionTabs.minimumActiveWidth, maxWidth: circlesWidth + BrowserSessionTabs.maximumTabWidth)
            .frame(height: Self.controlSize)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { pinnedViewportWidth = $0 }
            .onChange(of: selection, initial: true) {
                if let selection { proxy.scrollTo(selection, anchor: .center) }
            }
        }
    }

    private func pinnedTabs(_ pinned: [BrowserTab], spacing: CGFloat) -> some View {
        let selection = pinned.first { $0 === tab }?.id
        let reorder = BrowserTabReorder(browser: browser, tabs: pinned, widths: pinned.map { _ in Self.controlSize }, spacing: spacing, animation: reduceMotion ? nil : .snappy(duration: 0.2), drag: $pinnedDrag)
        return ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: spacing) {
                    ForEach(pinned.enumerated(), id: \.element.id) { index, pinnedTab in
                        BrowserHeaderTab(browser: browser, tab: pinnedTab, isPinned: true, isSelected: pinnedTab === tab, reorder: reorder.actions(for: pinnedTab, at: index), editingTabID: $editingTabID) { select(pinnedTab) }
                            .reordered(reorder, at: index)
                            .id(pinnedTab.id)
                    }
                }
                .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: pinned.map(\.id))
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
            .frame(height: Self.controlSize)
            .onChange(of: selection, initial: true) {
                if let selection { proxy.scrollTo(selection) }
            }
        }
    }

    private var navigationControls: some View {
        HStack(spacing: 0) {
            iconButton("Back", symbol: "chevron.backward") { browser.perform(.browserBack) }
                .disabled(tab?.canGoBack != true)
                .help("Back (⌘[)")
                .contextMenu {
                    if let tab { navigationHistory(tab.backHistory.reversed(), in: tab) }
                }
            Self.actionDivider
            iconButton("Forward", symbol: "chevron.forward") { browser.perform(.browserForward) }
                .disabled(tab?.canGoForward != true)
                .help("Forward (⌘])")
                .contextMenu {
                    if let tab { navigationHistory(tab.forwardHistory, in: tab) }
                }
        }
        .glassEffect(.regular.interactive(), in: .capsule)
        .fixedSize()
    }

    private func navigationHistory(_ items: some RandomAccessCollection<WKBackForwardListItem>, in tab: BrowserTab) -> some View {
        ForEach(items.prefix(20), id: \.self) { item in
            let url = tab.original(item.url)
            Button(item.title.flatMap { $0.isEmpty ? nil : $0 } ?? url.host(percentEncoded: false) ?? url.absoluteString) {
                tab.loadedWebView?.go(to: item)
            }
            .help(url.absoluteString)
        }
    }

    private func trailingActions(tabs: [BrowserTab]) -> some View {
        HStack(spacing: 0) {
            shareMenu
            Self.actionDivider
            iconButton("New Tab", symbol: "plus") {
                if let key = browser.sessionKey { browser.open(nil, in: key) }
            }
            .disabled(browser.sessionKey == nil)
            .help("New Tab (⌘T)")
            Self.actionDivider
            overviewMenu(tabs: tabs)
        }
        .glassEffect(.regular.interactive(), in: .capsule)
        .fixedSize()
    }

    static var actionDivider: some View {
        Hairline(axis: .vertical)
            .frame(height: 18)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var shareMenu: some View {
        Menu {
            if let tab, let url = tab.url {
                ShareLink(item: url).help("Share this page")
                BrowserLinkActions(browser: browser, tab: tab, url: url)
            }
        } label: {
            Self.controlIcon("square.and.arrow.up")
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Share")
        .disabled(tab?.url == nil)
        .help("Share or open in your default browser")
    }

    private func overviewMenu(tabs: [BrowserTab]) -> some View {
        Menu {
            ForEach(tabs) { tab in
                Button { select(tab) } label: {
                    Label {
                        Text(tab.displayTitle)
                    } icon: {
                        if let favicon = tab.favicon {
                            Image(nsImage: favicon)
                        } else {
                            Image(systemName: "globe")
                        }
                    }
                }
                .help(tab.displayTitle)
            }
            BrowserRemotePages(browser: browser)
            if let key = browser.sessionKey {
                BrowserAgentAccessButton(browser: browser, key: key)
            }
        } label: {
            Self.controlIcon("square.on.square")
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Tab Overview")
        .disabled(tabs.isEmpty && browser.remotePages.isEmpty)
        .help("Show all tabs")
    }

    private func iconButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Self.controlIcon(symbol) }
            .accessibilityLabel(title)
    }

    static func controlIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .medium))
            .frame(width: controlSize, height: controlSize)
            .contentShape(.rect)
            .accessibilityHidden(true)
    }

    private func select(_ target: BrowserTab) {
        guard let key = browser.sessionKey else { return }

        if target === tab {
            if let webView = target.loadedWebView { webView.window?.makeFirstResponder(webView) }
        } else {
            target.needsPageFocus = target.url != nil
            browser.select(target, in: key)
        }
    }
}

private struct BrowserSessionTabs: View {
    private static let minimumTabWidth: CGFloat = 52
    static let minimumActiveWidth: CGFloat = 120
    static let maximumTabWidth: CGFloat = 220
    private static let minimumTitleWidth: CGFloat = 120
    private static let editingChipWidth: CGFloat = 30
    private static let minimumEditingWidth: CGFloat = 280
    private static let capsuleInset: CGFloat = 3
    private static let fadeWidth: CGFloat = 16

    let browser: BrowserModel
    let tabs: [BrowserTab]
    let selection: BrowserTab?
    let showsCapsule: Bool
    let isCompact: Bool
    @Binding var editingTabID: UUID?
    let select: (BrowserTab) -> Void
    @State private var stripWidth = 0.0
    // swiftlint:disable:next geometry_state - set when a tab closes so the strip keeps its widths under the pointer
    @State private var frozenTabWidth: CGFloat?
    @State private var hasTrailingOverflow = false
    @State private var hoveredTabID: UUID?
    @State private var drag: BrowserTabDrag?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        Color.clear
            .frame(minWidth: (selection == nil ? Self.minimumTabWidth : Self.minimumActiveWidth) + 2 * Self.capsuleInset, maxWidth: .infinity, alignment: .leading)
            .frame(height: BrowserHeader.controlSize + 4)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { stripWidth = $0 }
            .onHover { if !$0 { frozenTabWidth = nil } }
            .onChange(of: tabs.count) { old, new in
                guard new < old, !isEditing, selection != nil else {
                    frozenTabWidth = nil
                    return
                }

                frozenTabWidth = widths(width: max(0, stripWidth - 2 * Self.capsuleInset), count: old).inactive
            }
            .animation(frozenTabWidth == nil ? .easeInOut(duration: 0.16) : nil, value: tabs.count)
            .overlay {
                tabStrip(width: max(0, stripWidth - 2 * Self.capsuleInset))
            }
            .clipShape(.capsule)
            .background {
                if showsCapsule {
                    Capsule().fill(theme.foreground.opacity(0.10))
                }
            }
    }

    private var isEditing: Bool {
        selection != nil && editingTabID == selection?.id
    }

    private func widths(width: CGFloat, count: Int) -> (active: CGFloat, inactive: CGFloat) {
        guard selection != nil else { return (0, min(Self.maximumTabWidth, max(Self.minimumTabWidth, width / CGFloat(max(1, count))))) }

        if isEditing { return (width - CGFloat(editingChips(width: width).count) * Self.editingChipWidth, Self.editingChipWidth) }

        let inactiveCount = CGFloat(count - 1)
        if let frozenTabWidth { return (frozenTabWidth, frozenTabWidth) }

        let equal = width / CGFloat(count)
        let active = min(Self.maximumTabWidth, max(Self.minimumActiveWidth, equal))
        let inactive = min(Self.maximumTabWidth, max(Self.minimumTabWidth, (width - active) / max(1, inactiveCount)))
        return (active, inactive)
    }

    private func editingChips(width: CGFloat) -> Set<Int> {
        guard let selectedIndex = tabs.firstIndex(where: { $0 === selection }) else { return [] }

        let others = tabs.indices.filter { $0 != selectedIndex }
        let fitting = Int((width - Self.minimumEditingWidth) / Self.editingChipWidth)
        let count = min(others.count, max(2, fitting))
        let nearest = others.sorted { (abs($0 - selectedIndex), $0) < (abs($1 - selectedIndex), $1) }
        return Set(nearest.prefix(count))
    }

    private func tabStrip(width: CGFloat) -> some View {
        let selectedID = selection?.id
        let (activeWidth, inactiveWidth) = widths(width: width, count: tabs.count)
        let editingChips = isEditing ? editingChips(width: width) : []
        let isHovered = { (tab: BrowserTab) in hoveredTabID == tab.id || Snapshot.forcedHover.contains(tab.displayTitle) }
        let slotWidths = tabs.enumerated().map { index, tab in
            tab === selection ? activeWidth : isEditing && !editingChips.contains(index) ? 0 : inactiveWidth
        }
        let reorder = BrowserTabReorder(browser: browser, tabs: tabs, widths: slotWidths, spacing: 0, animation: reduceMotion ? nil : .snappy(duration: 0.2), drag: $drag)
        return ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(tabs.enumerated(), id: \.element.id) { index, tab in
                        let isSelected = tab === selection
                        let isCollapsed = isEditing && !isSelected && !editingChips.contains(index)
                        BrowserHeaderTab(browser: browser, tab: tab, isPinned: false, isSelected: isSelected, isCompact: isCompact, showsTitle: inactiveWidth >= Self.minimumTitleWidth, showsAgentBadge: slotWidths[index] >= Self.minimumTabWidth, reorder: isEditing ? nil : reorder.actions(for: tab, at: index), onHoverChange: { hovering in hoveredTabID = hovering ? tab.id : (hoveredTabID == tab.id ? nil : hoveredTabID) }, editingTabID: $editingTabID, select: { select(tab) })
                            .frame(width: slotWidths[index])
                            .clipped()
                            .overlay(alignment: .leading) {
                                if !isCollapsed, index > 0 {
                                    let previous = tabs[index - 1]
                                    let isVisible = !isSelected && previous !== selection && !isHovered(tab) && !isHovered(previous)
                                    Hairline(axis: .vertical)
                                        .frame(height: 20)
                                        .opacity(isVisible ? 1 : 0)
                                        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: isVisible)
                                        .allowsHitTesting(false)
                                }
                            }
                            .opacity(isCollapsed ? 0 : 1)
                            .allowsHitTesting(!isCollapsed)
                            .accessibilityHidden(isCollapsed)
                            .reordered(reorder, at: index)
                            .id(tab.id)
                    }
                }
                .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: tabs.map(\.id))
                .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: isEditing)
            }
            .scrollIndicators(.hidden)
            .frame(width: width, height: BrowserHeader.controlSize - 2)
            .clipped()
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.visibleRect.maxX < geometry.contentSize.width - 1
            } action: { _, hasOverflow in
                hasTrailingOverflow = hasOverflow
            }
            .mask {
                if hasTrailingOverflow {
                    HStack(spacing: 0) {
                        Rectangle()
                        LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: Self.fadeWidth)
                    }
                } else {
                    Rectangle()
                }
            }
            .onChange(of: selectedID, initial: true) {
                if let selectedID { proxy.scrollTo(selectedID, anchor: .center) }
            }
            .onChange(of: width) {
                if let selectedID { proxy.scrollTo(selectedID, anchor: .center) }
            }
            .onChange(of: isEditing) {
                if let selectedID { proxy.scrollTo(selectedID, anchor: .center) }
            }
            .padding(Self.capsuleInset)
        }
    }
}

private struct BrowserAgentAccessButton: View {
    let browser: BrowserModel
    let key: String

    var body: some View {
        switch browser.access.decisions[key] {
        case .denied:
            Button("Allow Agent Access") { browser.setAgentAccess(.allowed, for: key) }

        case .allowed:
            Button("Stop Agent Access") { browser.setAgentAccess(.denied, for: key) }

        case nil:
            if browser.tabs(in: key).contains(where: \.isDrivenByAgent) {
                Button("Stop Agent Access") { browser.setAgentAccess(.denied, for: key) }
            }
        }
    }
}

private struct BrowserAgentBadge: View {
    static let width: CGFloat = 22

    let browser: BrowserModel
    let key: String

    var body: some View {
        Menu {
            BrowserAgentAccessButton(browser: browser, key: key)
        } label: {
            Image(systemName: "sparkles")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.tint)
                .frame(width: Self.width, height: 18)
                .background(.tint.opacity(0.2), in: .capsule)
                .accessibilityLabel("Agent")
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("An agent can control this tab. Click to stop agent access.")
    }
}

private struct BrowserCloseButton: View {
    let browser: BrowserModel
    let tab: BrowserTab

    var body: some View {
        if let key = browser.sessionKey {
            Button { browser.close(tab, in: key) } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 14, height: 14)
                    .contentShape(.circle)
            }
            .foregroundStyle(.secondary)
            .accessibilityLabel("Close Tab")
            .help("Close Tab")
            .padding(.leading, 8)
        }
    }
}

// The tab's window frame, read only by its drag gesture, so a moving header doesn't re-run the body.
private final class TabFrame {
    var value = CGRect.zero
}

private struct BrowserHeaderTab: View {
    let browser: BrowserModel
    let tab: BrowserTab
    let isPinned: Bool
    let isSelected: Bool
    var isCompact = false
    var showsTitle = true
    var showsAgentBadge = true
    var reorder: BrowserTabReorderActions?
    var onHoverChange: (Bool) -> Void = { _ in }
    @Binding var editingTabID: UUID?
    let select: () -> Void
    @State private var isHovering = false
    @State private var frame = TabFrame()
    @State private var dragStartsOnControl: Bool?
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        Group {
            if isPinned, !isSelected {
                pinnedButton
            } else if isPinned {
                BrowserAddressField(browser: browser, tab: tab, isMerged: true, isCompact: isCompact, onEditingChange: reportEditing)
                    .frame(height: BrowserHeader.controlSize)
            } else if isSelected {
                BrowserAddressField(browser: browser, tab: tab, isMerged: true, isCompact: isCompact, showsClose: true, onEditingChange: reportEditing)
                    .frame(height: BrowserHeader.controlSize - 2)
            } else {
                sessionButton
                    .onHover { hovering in
                        isHovering = hovering
                        onHoverChange(hovering)
                    }
            }
        }
        .help(tab.displayTitle)
        .onGeometryChange(for: CGRect.self) { proxy in proxy.frame(in: .global) } action: { newFrame in
            frame.value = newFrame
            Snapshot.recordTabFrame(newFrame, for: tab.displayTitle)
        }
        .highPriorityGesture(
            DragGesture(minimumDistance: 4, coordinateSpace: .global)
                .onChanged(dragChanged)
                .onEnded(dragEnded),
            including: reorder == nil || editingTabID == tab.id ? .none : .all
        )
        .accessibilityActions {
            if reorder?.canMoveLeft == true { Button("Move Left") { reorder?.move(-1) } }
            if reorder?.canMoveRight == true { Button("Move Right") { reorder?.move(1) } }
        }
        .contextMenu {
            if let key = browser.sessionKey {
                if isPinned {
                    Button("Unpin Tab") { browser.unpin(tab, into: key) }
                    if tab.isLocked {
                        Button("Unlock") { browser.unlock(tab) }
                    } else {
                        Button("Lock to Page") { browser.lock(tab) }
                            .disabled(tab.url == nil)
                    }
                } else {
                    Button("Pin Tab") { browser.pin(tab) }
                }
                if let url = tab.url { BrowserLinkActions(browser: browser, tab: tab, url: url) }
                BrowserAgentAccessButton(browser: browser, key: key)
                if let reorder {
                    Divider()
                    Button("Move Left") { reorder.move(-1) }
                        .disabled(!reorder.canMoveLeft)
                    Button("Move Right") { reorder.move(1) }
                        .disabled(!reorder.canMoveRight)
                }
                Divider()
                Button("Close Tab") { browser.close(tab, in: key) }
            }
        }
    }

    @ViewBuilder private var lockMarker: some View {
        if tab.isLocked {
            Image(systemName: "lock.fill")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(theme.foreground)
                .accessibilityLabel("Locked to page")
        }
    }

    private var pinnedButton: some View {
        Button(action: select) {
            BrowserFavicon(tab: tab, fallback: tab.displayTitle.first.map(String.init))
                .frame(width: BrowserHeader.controlSize, height: BrowserHeader.controlSize)
                .overlay(alignment: .bottomTrailing) { lockMarker.padding(6) }
                .contentShape(.circle)
        }
        .accessibilityLabel(tab.displayTitle)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .background {
            if isSelected {
                Circle()
                    .fill(theme.foreground.opacity(0.18))
                    .strokeBorder(theme.foreground.opacity(0.22), lineWidth: 0.5)
                    .padding(3)
            }
        }
        .glassEffect(.regular.interactive(), in: .circle)
    }

    private var isHovered: Bool {
        isHovering || Snapshot.forcedHover.contains(tab.displayTitle)
    }

    private var sessionButton: some View {
        Button(action: select) {
            HStack(spacing: 5) {
                BrowserFavicon(tab: tab, fallback: nil)
                    .onGeometryChange(for: CGRect.self) { proxy in proxy.frame(in: .global) } action: { Snapshot.recordFaviconFrame($0, for: tab.displayTitle) }
                if showsTitle {
                    Text(tab.displayTitle)
                        .lineLimit(1)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, showsTitle ? BrowserAddressField.contentInset(for: tab) : 0)
            .padding(.trailing, !showsTitle && showsAgentBadge && tab.isDrivenByAgent ? BrowserAgentBadge.width + 4 : 0)
            .frame(maxWidth: .infinity)
            .frame(height: BrowserHeader.controlSize - 2)
            .background(theme.foreground.opacity(isHovered ? 0.10 : 0), in: .capsule)
            .contentShape(.capsule)
        }
        .font(.system(size: 13, weight: .medium))
        .accessibilityLabel(tab.displayTitle)
        .overlay(alignment: .leading) {
            if showsTitle {
                BrowserCloseButton(browser: browser, tab: tab)
                    .opacity(isHovered ? 1 : 0)
                    .allowsHitTesting(isHovered)
                    .accessibilityHidden(!isHovered)
            }
        }
        .overlay(alignment: .trailing) {
            if showsAgentBadge, tab.isDrivenByAgent, let key = browser.sessionKey { BrowserAgentBadge(browser: browser, key: key).padding(.trailing, 4) }
        }
    }

    private func dragChanged(_ value: DragGesture.Value) {
        let startsOnControl = dragStartsOnControl ?? {
            let start = value.startLocation.x - frame.value.minX
            let hasClose = !isPinned && (isSelected || showsTitle)
            return (hasClose && start < 30) || (isSelected && start > frame.value.width - 64)
        }()
        dragStartsOnControl = startsOnControl
        guard !startsOnControl else { return }

        reorder?.drag(tab, value.translation.width)
    }

    private func dragEnded(_ value: DragGesture.Value) {
        defer { dragStartsOnControl = nil }
        guard dragStartsOnControl == false else { return }

        reorder?.end(tab, value.translation.width)
    }

    private func reportEditing(_ isEditing: Bool) {
        if isEditing {
            editingTabID = tab.id
        } else if editingTabID == tab.id {
            editingTabID = nil
        }
    }
}

private struct BrowserTabDrag: Equatable {
    let id: UUID
    var translation: CGFloat
}

private struct BrowserTabReorderActions {
    let drag: (BrowserTab, CGFloat) -> Void
    let end: (BrowserTab, CGFloat) -> Void
    let move: (Int) -> Void
    let canMoveLeft: Bool
    let canMoveRight: Bool
}

private struct BrowserTabReorder {
    let browser: BrowserModel
    let tabs: [BrowserTab]
    let widths: [CGFloat]
    let spacing: CGFloat
    let animation: Animation?
    @Binding var drag: BrowserTabDrag?

    private func origin(of index: Int) -> CGFloat {
        widths[..<index].reduce(0) { $0 + $1 + spacing }
    }

    private func maximumTranslation(at index: Int) -> CGFloat {
        widths.reduce(0) { $0 + $1 + spacing } - spacing - origin(of: index) - widths[index]
    }

    private func clamped(_ translation: CGFloat, at index: Int) -> CGFloat {
        min(max(translation, -origin(of: index)), maximumTranslation(at: index))
    }

    private func destination(of index: Int, translation: CGFloat) -> Int {
        if translation <= -origin(of: index) { return 0 }
        if translation >= maximumTranslation(at: index) { return tabs.count - 1 }

        let center = origin(of: index) + widths[index] / 2 + translation
        return tabs.indices.count { $0 != index && origin(of: $0) + widths[$0] / 2 < center }
    }

    func offset(at index: Int) -> CGFloat {
        guard let drag, let from = tabs.firstIndex(where: { $0.id == drag.id }) else { return 0 }

        let translation = clamped(drag.translation, at: from)
        if index == from { return translation }

        let to = destination(of: from, translation: translation)
        let slot = widths[from] + spacing
        if index > from, index <= to { return -slot }
        if index < from, index >= to { return slot }

        return 0
    }

    func isDragged(at index: Int) -> Bool {
        drag?.id == tabs[index].id
    }

    func actions(for tab: BrowserTab, at index: Int) -> BrowserTabReorderActions {
        BrowserTabReorderActions(
            drag: { dragged, translation in drag = BrowserTabDrag(id: dragged.id, translation: translation) },
            end: { dropped, translation in
                let target = destination(of: index, translation: clamped(translation, at: index))
                withAnimation(animation) {
                    if target != index { move(dropped, to: target) }
                    drag = nil
                }
            },
            move: { move(tab, to: index + $0) },
            canMoveLeft: index > 0,
            canMoveRight: index < tabs.count - 1
        )
    }

    private func move(_ tab: BrowserTab, to target: Int) {
        guard let key = browser.sessionKey, let index = tabs.firstIndex(where: { $0 === tab }), tabs.indices.contains(target) else { return }

        browser.move(tab, beside: tabs[target], edge: target > index ? .trailing : .leading, in: key)
    }
}

private extension View {
    func reordered(_ reorder: BrowserTabReorder, at index: Int) -> some View {
        let offset = reorder.offset(at: index)
        return self
            .offset(x: offset)
            .zIndex(reorder.isDragged(at: index) ? 1 : 0)
            .animation(reorder.isDragged(at: index) ? nil : reorder.animation, value: offset)
    }
}

private struct BrowserAddressField: View {
    private static let placeholder = "Search or enter address"

    private struct AddressEdit: Equatable {
        let text: String
        let selection: TextSelection?
    }

    static func contentInset(for tab: BrowserTab?) -> CGFloat {
        (tab?.url != nil ? 38 : 24) + (tab?.isDrivenByAgent == true ? BrowserAgentBadge.width + 3 : 0)
    }

    let browser: BrowserModel
    let tab: BrowserTab?
    let isMerged: Bool
    let isCompact: Bool
    var showsClose = false
    var onEditingChange: (Bool) -> Void = { _ in }
    @State private var address = ""
    @State private var isEditing = false
    @State private var selection: TextSelection?
    @State private var suggestions: [BrowserSuggestions.Item] = []
    @State private var highlightedSuggestion: Int?
    @State private var inlineCompletion: (text: String, selection: TextSelection)?
    @State private var isHovering = false
    @State private var responderObservation: NSKeyValueObservation?
    @Environment(\.ghosttyTheme) private var theme
    @FocusState private var isFocused: Bool
    @AppStorage(BrowserModel.searchKey) private var search = BrowserSearch.duckDuckGo
    @AppStorage(BrowserModel.developerToolsKey) private var developerTools = true

    var body: some View {
        let showsPageActions = (isMerged || isCompact) && tab?.url != nil
        let showsAgentBadge = isMerged && tab?.isDrivenByAgent == true && browser.sessionKey != nil
        let accessoryWidth: CGFloat = (showsPageActions ? 38 : 24) + (showsAgentBadge ? BrowserAgentBadge.width + 3 : 0)
        ZStack {
            HStack(spacing: 5) {
                addressIcon
                TextField(Self.placeholder, text: $address, selection: $selection)
                    .textFieldStyle(.plain)
                    .textContentType(.URL)
                    .focused($isFocused)
                    .onSubmit { go() }
                    .background { BrowserArrowKeys(isActive: isEditing && !suggestions.isEmpty) { moveHighlight(by: $0) } }
                    .onKeyPress(.tab, phases: .down) { press in
                        guard press.modifiers.isEmpty else { return .ignored }

                        if let inlineCompletion, address == inlineCompletion.text, selection?.indices == inlineCompletion.selection.indices {
                            self.inlineCompletion = nil
                            selection = TextSelection(insertionPoint: address.endIndex)
                            return .handled
                        }
                        return moveHighlight(by: 1)
                    }
                    .onExitCommand {
                        if !suggestions.isEmpty {
                            suggestions = []
                            highlightedSuggestion = nil
                            return
                        }
                        finishEditing("escape")
                        if let webView = tab?.loadedWebView { webView.window?.makeFirstResponder(webView) }
                    }
            }
            .padding(.leading, showsClose ? 30 : 9)
            .padding(.trailing, accessoryWidth + 6)
            .opacity(isEditing ? 1 : 0)
            .allowsHitTesting(isEditing)
            .accessibilityHidden(!isEditing)

            if !isEditing {
                Button { beginEditing("click") } label: {
                    HStack(spacing: 5) {
                        addressIcon
                            .onGeometryChange(for: CGRect.self) { proxy in proxy.frame(in: .global) } action: { if let tab { Snapshot.recordFaviconFrame($0, for: tab.displayTitle) } }
                        Text(displayAddress)
                            .lineLimit(1)
                    }
                    .padding(.leading, isMerged ? Self.contentInset(for: tab) : accessoryWidth)
                    .padding(.trailing, isMerged ? Self.contentInset(for: tab) : accessoryWidth)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(.rect)
                }
                .accessibilityHint("Edit address")
                .accessibilityAddTraits(isMerged ? .isSelected : [])
                .help("Edit address (⌘L)")
            }
        }
        .font(.system(size: 13, weight: .medium))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .trailing) {
            HStack(spacing: 3) {
                if showsAgentBadge, let key = browser.sessionKey { BrowserAgentBadge(browser: browser, key: key) }
                if showsPageActions, let url = tab?.url {
                    Menu {
                        if isCompact {
                            if tab?.canGoBack == true {
                                Button("Back", systemImage: "chevron.backward") { browser.perform(.browserBack) }
                                    .help("Back (⌘[)")
                            }
                            if tab?.canGoForward == true {
                                Button("Forward", systemImage: "chevron.forward") { browser.perform(.browserForward) }
                                    .help("Forward (⌘])")
                            }
                            if tab?.canGoBack == true || tab?.canGoForward == true { Divider() }
                        }
                        ShareLink(item: url).help("Share this page")
                        if let tab { BrowserLinkActions(browser: browser, tab: tab, url: url) }
                        Button("History", systemImage: AppAction.showBrowserHistory.symbol) { browser.perform(.showBrowserHistory) }
                        if developerTools, tab?.canShowInspector == true {
                            let action = AppAction.showWebInspector
                            Button(action.title, systemImage: action.symbol) { browser.perform(action) }
                        }
                    } label: {
                        Image(systemName: "line.3.horizontal.decrease")
                            .font(.system(size: 11, weight: .medium))
                            .frame(width: 14, height: 22)
                            .contentShape(.rect)
                            .accessibilityHidden(true)
                    }
                    .menuStyle(.button)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel("Page Actions")
                    .help("Page Actions")
                }
                reloadButton
                    .labelStyle(.iconOnly)
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(.secondary)
            .padding(.trailing, 5)
        }
        .background {
            if isMerged {
                Capsule()
                    .fill(theme.foreground.opacity(0.05))
                    .strokeBorder(theme.foreground.opacity(0.14), lineWidth: 0.5)
            }
            if let tab, tab.isLoading {
                BrowserLoadProgress(progress: tab.progress, opacity: 0.2)
            }
        }
        .overlay(alignment: .leading) {
            if showsClose, let tab {
                let isShown = isHovering || Snapshot.forcedHover.contains(tab.displayTitle)
                BrowserCloseButton(browser: browser, tab: tab)
                    .opacity(isShown ? 1 : 0)
                    .allowsHitTesting(isShown)
                    .accessibilityHidden(!isShown)
            }
        }
        .glassEffect(.regular.interactive(), in: .capsule)
        .anchorPreference(key: BrowserSuggestionAnchor.self, value: .bounds) { bounds in
            guard isEditing, !suggestions.isEmpty else { return nil }

            let list = BrowserSuggestionList(items: suggestions, highlight: highlightedSuggestion) { go($0) }
            return BrowserSuggestionAnchor.Presentation(bounds: bounds, list: list)
        }
        .onChange(of: AddressEdit(text: address, selection: selection), updateSuggestions)
        .onHover { isHovering = $0 }
        .onChange(of: tab?.id, initial: true) {
            finishEditing("tab-change")
            if let tab, tab.url == nil, tab.focusesBlankAddress { beginEditing("tab-change") }
        }
        .onChange(of: browser.addressFocusRequests) {
            if isEditing { selectAddress() } else { beginEditing("focus-request") }
        }
        .onChange(of: isEditing) {
            browserFocusLog.info("isEditing \(isEditing, privacy: .public) tab \(tab?.id.uuidString ?? "none", privacy: .public)")
            if !isEditing {
                suggestions = []
                highlightedSuggestion = nil
                inlineCompletion = nil
            }
            onEditingChange(isEditing)
        }
        .onAppear {
            browserFocusLog.info("appear tab \(tab?.id.uuidString ?? "none", privacy: .public)")
            responderObservation = (NSApp.keyWindow ?? NSApp.mainWindow)?.observe(\.firstResponder, options: [.old, .new]) { _, change in
                let old = change.oldValue.flatMap(\.self).map { String(describing: type(of: $0)) } ?? "nil"
                let new = change.newValue.flatMap(\.self).map { String(describing: type(of: $0)) } ?? "nil"
                browserFocusLog.info("first responder \(old, privacy: .public) to \(new, privacy: .public)")
            }
        }
        .onDisappear {
            browserFocusLog.info("disappear tab \(tab?.id.uuidString ?? "none", privacy: .public)")
            responderObservation = nil
            onEditingChange(false)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            browserFocusLog.info("window became key tab \(tab?.id.uuidString ?? "none", privacy: .public)")
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            browserFocusLog.info("window resigned key tab \(tab?.id.uuidString ?? "none", privacy: .public)")
        }
        .onChange(of: isFocused) {
            browserFocusLog.info("isFocused \(isFocused, privacy: .public) tab \(tab?.id.uuidString ?? "none", privacy: .public)")
            if isFocused { selectAddress() } else { isEditing = false }
        }
    }

    @ViewBuilder private var addressIcon: some View {
        if isMerged, let tab, tab.url != nil {
            BrowserFavicon(tab: tab, fallback: nil)
                .overlay(alignment: .bottomTrailing) {
                    if tab.isLocked {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 7, weight: .bold))
                            .foregroundStyle(theme.foreground)
                            .offset(x: 3, y: 3)
                            .accessibilityLabel("Locked to page")
                    }
                }
        } else if tab?.url == nil || tab?.url?.scheme == "https" {
            Image(systemName: tab?.url == nil ? "magnifyingglass" : "lock.fill")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
    }

    private var displayAddress: String {
        guard let tab, let url = tab.url else { return Self.placeholder }

        if isMerged { return tab.displayTitle }
        if url.isFileURL { return (url.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath }
        if let scheme = url.scheme, ["https", "http"].contains(scheme) {
            return String(url.absoluteString.dropFirst(scheme.count + 3))
        }
        return url.absoluteString
    }

    private var reloadButton: some View {
        Button {
            if tab?.isLoading == true { tab?.loadedWebView?.stopLoading() } else { tab?.reload() }
        } label: {
            Label(tab?.isLoading == true ? "Stop" : "Reload", systemImage: tab?.isLoading == true ? "xmark" : "arrow.clockwise")
                .frame(width: 16, height: 22)
                .contentShape(.rect)
        }
        .disabled(tab?.url == nil)
        .help(tab?.isLoading == true ? "Stop" : "Reload (⌘R)")
    }

    private func beginEditing(_ reason: String) {
        guard !isEditing else { return }

        browserFocusLog.info("begin editing \(reason, privacy: .public) tab \(tab?.id.uuidString ?? "none", privacy: .public)")
        address = tab?.url?.absoluteString ?? ""
        isEditing = true
        Task {
            guard NSApp.keyWindow != nil else { return }

            isFocused = true
        }
    }

    private func selectAddress() {
        selection = TextSelection(range: address.startIndex..<address.endIndex)
    }

    private func finishEditing(_ reason: String) {
        browserFocusLog.info("finish editing \(reason, privacy: .public) tab \(tab?.id.uuidString ?? "none", privacy: .public)")
        isFocused = false
        isEditing = false
    }

    private func updateSuggestions(from previous: AddressEdit, to current: AddressEdit) {
        guard isEditing, previous.text != current.text, current.text != inlineCompletion?.text else { return }

        inlineCompletion = nil
        highlightedSuggestion = nil
        guard !current.text.isEmpty, current.text != tab?.url?.absoluteString else {
            suggestions = []
            return
        }

        let openTabs = (browser.pinned + (browser.sessionKey.map(browser.tabs) ?? [])).compactMap { tab in
            tab.url.map { BrowserSuggestions.OpenTab(id: tab.id.uuidString, url: $0, title: tab.displayTitle) }
        }
        let result = BrowserSuggestions.suggestions(for: current.text, history: browser.history, openTabs: openTabs, searchTitle: search.title, searchTemplate: search.template)
        suggestions = result.items
        guard let completion = result.completion else { return }

        var previousLength = previous.text.count
        if case let .selection(range) = previous.selection?.indices,
           let start = range.lowerBound.samePosition(in: previous.text), let end = range.upperBound.samePosition(in: previous.text) {
            previousLength -= previous.text.distance(from: start, to: end)
        }
        let length = current.text.count
        guard length > previousLength, length < completion.count else { return }

        let suffixStart = completion.index(completion.startIndex, offsetBy: length)
        let suffix = TextSelection(range: suffixStart..<completion.endIndex)
        inlineCompletion = (completion, suffix)
        address = completion
        selection = suffix
    }

    private func moveHighlight(by offset: Int) -> KeyPress.Result {
        guard isEditing, !suggestions.isEmpty else { return .ignored }

        let current = highlightedSuggestion ?? (offset > 0 ? -1 : suggestions.count)
        highlightedSuggestion = min(max(current + offset, 0), suggestions.count - 1)
        return .handled
    }

    private func go(_ picked: BrowserSuggestions.Item? = nil) {
        guard let key = browser.sessionKey else { return }

        let suggestion = picked ?? highlightedSuggestion.flatMap { suggestions.indices.contains($0) ? suggestions[$0] : nil }
        if case let .openTab(id) = suggestion?.kind {
            guard let target = (browser.pinned + browser.tabs(in: key)).first(where: { $0.id.uuidString == id }) else { return }

            browser.select(target, in: key)
        } else {
            guard let url = suggestion?.url ?? WebAddress.resolve(address, searchTemplate: search.template) else { return }

            if let tab { tab.load(url) } else { browser.open(url, in: key) }
        }
        finishEditing("submit")
        guard let target = browser.selectedTab(in: key) else { return }

        if let webView = target.loadedWebView, let window = webView.window {
            window.makeFirstResponder(webView)
        } else {
            target.needsPageFocus = true
        }
    }
}

private struct BrowserLoadProgress: View {
    let progress: Double
    let opacity: Double

    var body: some View {
        Rectangle()
            .fill(Color.accentColor.opacity(opacity))
            .scaleEffect(x: max(progress, 0.05), anchor: .leading)
            .clipShape(.capsule)
            .animation(.easeOut(duration: 0.2), value: progress)
            .allowsHitTesting(false)
    }
}

private struct BrowserFavicon: View {
    let tab: BrowserTab
    let fallback: String?

    var body: some View {
        Group {
            if let favicon = tab.favicon {
                Image(nsImage: favicon)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
            } else if let fallback {
                Text(fallback.uppercased())
                    .font(.caption.weight(.semibold))
            } else {
                Image(systemName: "globe")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 16, height: 16)
        .accessibilityHidden(true)
    }
}

private struct BrowserLinkActions: View {
    let browser: BrowserModel
    let tab: BrowserTab
    let url: URL

    var body: some View {
        Button("Open in Default Browser") { browser.openOutside(url) }
            .disabled(tab.isTunnelled)
            .help(tab.isTunnelled ? "Only Berth can open this page, because its server runs on another Mac" : "Open in Default Browser")
        Button("Copy Link") { copyToPasteboard(url.absoluteString) }
            .help("Copy Link")
    }
}

private struct BrowserDownloadsButton: View {
    let browser: BrowserModel

    var body: some View {
        if let last = browser.downloads.last {
            let active = browser.downloads.filter { !$0.isFinished && !$0.failed }
            Button {
                if let destination = last.destination, last.isFinished { NSWorkspace.shared.activateFileViewerSelecting([destination]) }
            } label: {
                ZStack {
                    if active.isEmpty {
                        Image(systemName: last.failed ? "exclamationmark.arrow.circlepath" : "arrow.down.circle")
                    } else {
                        ProgressView(value: active.map(\.fraction).reduce(0, +) / Double(active.count))
                            .progressViewStyle(.circular)
                            .controlSize(.mini)
                    }
                }
                .frame(width: BrowserHeader.controlSize, height: BrowserHeader.controlSize)
                .contentShape(.circle)
            }
            .glassEffect(.regular.interactive(), in: .circle)
            .help(last.failed ? "\(last.name) didn’t download" : last.isFinished ? "Show \(last.name) in Finder" : "Downloading \(last.name) to Downloads")
            .accessibilityLabel("Downloads")
        }
    }
}

private struct BrowserWebView: NSViewRepresentable {
    let tab: BrowserTab
    let scrollerStyle: SystemScrollerStyle
    @AppStorage(BrowserModel.appearanceKey) private var appearance = BrowserAppearance.auto

    func makeNSView(context _: Context) -> NSView {
        let container = Container()
        container.scrollerStyle = scrollerStyle
        return container
    }

    func updateNSView(_ container: NSView, context _: Context) {
        let webView = tab.webView
        webView.appearance = appearance.appearance
        guard webView.superview !== container else { return }

        container.subviews.forEach { $0.removeFromSuperview() }
        webView.frame = container.bounds
        webView.autoresizingMask = [.width, .height]
        container.addSubview(webView)
        if tab.needsPageFocus {
            tab.needsPageFocus = false
            DispatchQueue.main.async { [weak webView] in
                guard let webView, webView.superview === container else { return }

                webView.window?.makeFirstResponder(webView)
            }
        }
    }

    private final class Container: NSView {
        var scrollerStyle: SystemScrollerStyle?

        override func layout() {
            super.layout()
            subviews.first?.frame = CGRect(x: 0, y: 0, width: bounds.width.rounded(.up), height: bounds.height.rounded(.up))
        }

        @available(macOS 27.0, *) override var cornerConfiguration: NSViewCornerConfiguration? {
            guard scrollerStyle?.isLegacy == false else { return nil }

            return .uniformCorners(radius: .fixed(CardBorder.radius - 1))
        }
    }
}
