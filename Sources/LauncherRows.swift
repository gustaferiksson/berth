import AppKit
import BerthCore
import BerthUI
import Foundation
import GhosttyTerminal
import SwiftUI

enum LauncherGlyph: ExpressibleByStringLiteral {
    case symbol(String)
    case octicon(Octicon)

    init(stringLiteral value: String) {
        self = .symbol(value)
    }

    @ViewBuilder
    func image(octiconSize: CGFloat = 14) -> some View {
        switch self {
        case let .symbol(name): Image(systemName: name)
        case let .octicon(octicon): OcticonImage(octicon, size: octiconSize)
        }
    }
}

struct LauncherPanel<SearchField: View, Results: View, Footer: View>: View {
    let searchGlyph: LauncherGlyph?
    @ViewBuilder let searchField: SearchField
    @ViewBuilder let results: Results
    @ViewBuilder let footer: Footer

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                if let searchGlyph {
                    searchGlyph.image(octiconSize: 18)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 24)
                        .accessibilityHidden(true)
                }
                searchField
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            results
            Divider()
            footer
        }
        .frame(maxWidth: 680)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
        .padding(.horizontal, 24)
    }
}

struct LauncherResultList<Rows: View>: View {
    @Binding var contentHeight: Double
    let maxHeight: Double
    @ViewBuilder let rows: Rows

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                rows
            }
            .padding(8)
            .id("launcherResultsTop")
            .onGeometryChange(for: Double.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .frame(height: min(max(contentHeight, 64), maxHeight))
        .scrollBounceBehavior(.basedOnSize)
        .probeLauncherScrollOffset()
    }
}

extension ScrollViewProxy {
    func scrollToLauncherRow(_ index: Int, startsSection: Bool) {
        if startsSection {
            scrollTo(index == 0 ? "launcherResultsTop" : "header\(index)", anchor: .top)
        } else {
            scrollTo(index)
        }
    }
}

extension View {
    @ViewBuilder
    func probeLauncherScrollOffset() -> some View {
        #if DEBUG
        if Snapshot.launcherKeys != nil {
            onScrollGeometryChange(for: Double.self) { Double($0.contentOffset.y + $0.contentInsets.top) } action: { _, offset in
                Snapshot.launcherScrollOffset = offset
            }
            .onAppear { Snapshot.launcherScrollOffset = 0 }
        } else {
            self
        }
        #else
        self
        #endif
    }
}

struct LauncherRowFrame<Trailing: View>: View {
    let symbol: LauncherGlyph
    let tint: Color
    let title: String
    let secondary: [String]
    let isHighlighted: Bool
    let monospacedSecondary: Bool
    let snippets: [AttributedString]
    let minHeight: CGFloat
    let trailing: Trailing

    @Environment(\.ghosttyTheme) private var theme

    init(symbol: LauncherGlyph, tint: Color, title: String, secondary: [String] = [], isHighlighted: Bool = false, monospacedSecondary: Bool = false, snippets: [AttributedString] = [], minHeight: CGFloat = 40, @ViewBuilder trailing: () -> Trailing) {
        self.symbol = symbol
        self.tint = tint
        self.title = title
        self.secondary = secondary
        self.isHighlighted = isHighlighted
        self.monospacedSecondary = monospacedSecondary
        self.snippets = snippets
        self.minHeight = minHeight
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 10) {
            symbol.image()
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 24)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                if !secondary.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(Array(secondary.enumerated()), id: \.offset) { index, part in
                            Text(verbatim: part)
                                .foregroundStyle(index == 0 ? .secondary : .tertiary)
                        }
                    }
                    .font(monospacedSecondary ? .caption.monospaced() : .caption)
                    .lineLimit(1)
                    .truncationMode(monospacedSecondary ? .middle : .tail)
                }

                ForEach(Array(snippets.enumerated()), id: \.offset) { _, snippet in
                    Text(snippet)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            trailing
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, minHeight: minHeight)
        .background(isHighlighted ? theme.foreground.opacity(0.10) : .clear, in: .rect(cornerRadius: 8))
        .contentShape(.rect)
        .transaction { $0.animation = nil }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isHighlighted ? .isSelected : [])
    }
}

struct LauncherSectionHeader: View {
    let title: String
    let count: Int?

    init(_ title: String, count: Int? = nil) {
        self.title = title
        self.count = count
    }

    var body: some View {
        HStack {
            Text(verbatim: title)
            Spacer()
            if let count {
                Text(verbatim: String(count))
                    .monospacedDigit()
            }
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .padding(.top, 6)
        .padding(.bottom, 4)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

struct LauncherBadge: View {
    let text: String
    let symbol: LauncherGlyph?
    let tint: Color?

    @Environment(\.ghosttyTheme) private var theme

    init(_ text: String, symbol: LauncherGlyph? = nil, tint: Color? = nil) {
        self.text = text
        self.symbol = symbol
        self.tint = tint
    }

    var body: some View {
        HStack(spacing: 4) {
            if let symbol {
                symbol.image()
                    .imageScale(.small)
                    .accessibilityHidden(true)
            }
            Text(verbatim: text)
                .lineLimit(1)
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(tint ?? Color.secondary)
        .padding(.horizontal, 7)
        .frame(height: 20)
        .background(tint?.opacity(0.16) ?? theme.foreground.opacity(0.09), in: .capsule)
        .accessibilityElement(children: .combine)
    }
}

struct LauncherRowDetail: View {
    let text: String
    let symbol: LauncherGlyph?
    let tint: Color?

    init(_ text: String, symbol: LauncherGlyph? = nil, tint: Color? = nil) {
        self.text = text
        self.symbol = symbol
        self.tint = tint
    }

    var body: some View {
        HStack(spacing: 4) {
            if let symbol {
                symbol.image(octiconSize: 11)
                    .imageScale(.small)
                    .accessibilityHidden(true)
            }
            Text(verbatim: text)
                .lineLimit(1)
        }
        .font(.caption)
        .foregroundStyle(tint ?? Color.secondary)
        .accessibilityElement(children: .combine)
    }
}

struct LauncherScopePicker<Scope: Hashable>: View {
    let scopes: [(mode: Scope, title: String)]
    let selection: Scope
    let previousSelection: Scope?
    let select: (Scope) -> Void

    @Environment(\.ghosttyTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var pill
    @State private var displayedSelection: Scope?

    var body: some View {
        HStack(spacing: 0) {
            ForEach(scopes, id: \.mode) { scope, title in
                Button { select(scope) } label: {
                    Text(verbatim: title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(scope == selection ? Color.primary : Color.secondary)
                        .padding(.horizontal, 12)
                        .frame(height: 26)
                        .background {
                            if scope == (displayedSelection ?? (reduceMotion ? nil : previousSelection) ?? selection) {
                                Capsule()
                                    .fill(theme.foreground.opacity(0.14))
                                    .matchedGeometryEffect(id: "selection", in: pill)
                            }
                        }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .focusable(false)
                .accessibilityAddTraits(scope == selection ? .isSelected : [])
            }
        }
        .padding(3)
        .background(theme.foreground.opacity(0.07), in: .capsule)
        .help("Switch launcher scope (⇥)")
        .task(id: selection) {
            await Task.yield()
            guard !Task.isCancelled else { return }

            withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                displayedSelection = selection
            }
        }
    }
}

struct LauncherCommandFooter: View {
    static let horizontalInset: CGFloat = 20

    let scopeGlyph: LauncherGlyph
    let title: String?
    let primaryTitle: String?
    let primaryAction: (isEnabled: Bool, perform: () -> Void)?
    let itemActions: (anchor: NSView, show: () -> Void)?

    @Environment(\.ghosttyTheme) private var theme

    init(scopeGlyph: LauncherGlyph, title: String?, primaryTitle: String?, primaryAction: (isEnabled: Bool, perform: () -> Void)? = nil, itemActions: (anchor: NSView, show: () -> Void)? = nil) {
        self.scopeGlyph = scopeGlyph
        self.title = title
        self.primaryTitle = primaryTitle
        self.primaryAction = primaryAction
        self.itemActions = itemActions
    }

    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 6) {
                scopeGlyph.image(octiconSize: 13)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                if let title {
                    Text(verbatim: title)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if primaryTitle != nil || itemActions != nil {
                HStack(spacing: 14) {
                    if let primaryTitle {
                        let label = LauncherShortcutLabel(title: primaryTitle, keys: ["↩"])
                        if let primaryAction {
                            Button(action: primaryAction.perform) { label }
                                .focusable(false)
                                .disabled(!primaryAction.isEnabled)
                        } else {
                            label
                        }
                    }
                    if let itemActions {
                        Button(action: itemActions.show) {
                            LauncherShortcutLabel(title: "Actions", keys: ["⌘", "K"])
                        }
                        .focusable(false)
                        .background(LauncherMenuAnchor(view: itemActions.anchor))
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(theme.foreground.opacity(0.09), in: .capsule)
                .layoutPriority(1)
            }
        }
        .padding(.horizontal, Self.horizontalInset)
        .frame(height: 42)
    }
}

private struct LauncherShortcutLabel: View {
    private static let symbols = ["↩": "return", "⌘": "command", "⇧": "shift", "⌥": "option", "⌃": "control"]

    let title: String
    let keys: [String]

    var body: some View {
        HStack(spacing: 8) {
            Text(verbatim: title)
                .font(.caption)
                .lineLimit(1)
                .truncationMode(.middle)
            HStack(spacing: 4) {
                ForEach(keys, id: \.self) { key in
                    Group {
                        if let symbol = Self.symbols[key] {
                            Image(systemName: symbol)
                        } else {
                            Text(verbatim: key)
                        }
                    }
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .frame(minWidth: 16, minHeight: 16)
                    .overlay {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(.tertiary, lineWidth: 1)
                    }
                }
            }
            .accessibilityHidden(true)
        }
        .layoutPriority(1)
        .accessibilityElement(children: .combine)
    }
}

struct LauncherKeyHint: View {
    let key: String
    let label: String

    init(_ key: String, _ label: String) {
        self.key = key
        self.label = label
    }

    var body: some View {
        HStack(spacing: 5) {
            LauncherKeycap(key: key)

            Text(verbatim: label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .layoutPriority(1)
        }
        .layoutPriority(1)
        .accessibilityElement(children: .combine)
    }
}

struct LauncherKeycap: View {
    let key: String

    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        Text(verbatim: key)
            .font(.caption.monospaced().weight(.medium))
            .foregroundStyle(.primary)
            .padding(.horizontal, 5)
            .frame(minWidth: 21, minHeight: 19)
            .background(theme.foreground.opacity(0.12), in: .rect(cornerRadius: 5))
            .fixedSize()
    }
}

struct LauncherAction {
    let title: String
    let symbol: String
    var key: String?
    var isEnabled = true
    let perform: () -> Void
}

private final class LauncherMenuHandler: NSObject {
    let perform: () -> Void

    init(_ perform: @escaping () -> Void) { self.perform = perform }

    @objc func fire() { perform() }
}

extension LauncherAction {
    static func menu(_ actions: [LauncherAction]) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for action in actions {
            let symbols: [Character: NSEvent.ModifierFlags] = ["⌘": .command, "⌥": .option, "⇧": .shift, "⌃": .control]
            let shortcut = action.key ?? ""
            let modifiers = shortcut.reduce(into: NSEvent.ModifierFlags()) { $0.formUnion(symbols[$1] ?? []) }
            let key = shortcut.last.map { symbols[$0] == nil ? ($0 == "↩" ? "\r" : $0.lowercased()) : "" } ?? ""
            let handler = LauncherMenuHandler(action.perform)
            let item = NSMenuItem(title: action.title, action: #selector(LauncherMenuHandler.fire), keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            item.target = handler
            item.representedObject = handler
            item.image = NSImage(systemSymbolName: action.symbol, accessibilityDescription: nil)
            item.isEnabled = action.isEnabled
            menu.addItem(item)
        }
        let close = NSMenuItem(title: "Close", action: nil, keyEquivalent: "k")
        close.isHidden = true
        close.allowsKeyEquivalentWhenHidden = true
        menu.addItem(close)
        return menu
    }
}

#if DEBUG
extension NSMenu {
    var snapshotSummary: String {
        let symbols: [(NSEvent.ModifierFlags, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        return items.filter { !$0.isHidden }.map { item in
            let modifiers = symbols.filter { item.keyEquivalentModifierMask.contains($0.0) }.map(\.1).joined()
            let key = item.keyEquivalent == "\r" ? "↩" : item.keyEquivalent.uppercased()
            return "\(item.title)\(key.isEmpty ? "" : " \(modifiers)\(key)")\(item.isEnabled ? "" : " (disabled)")"
        }.joined(separator: " | ")
    }
}
#endif

struct LauncherMenuAnchor: NSViewRepresentable {
    let view: NSView

    func makeNSView(context _: Context) -> NSView { view }

    func updateNSView(_: NSView, context _: Context) {}
}

struct LauncherMessage: View {
    let symbol: LauncherGlyph
    let title: String
    let detail: String?
    let isLoading: Bool

    init(symbol: LauncherGlyph, title: String, detail: String? = nil, isLoading: Bool = false) {
        self.symbol = symbol
        self.title = title
        self.detail = detail
        self.isLoading = isLoading
    }

    var body: some View {
        VStack(spacing: 6) {
            Group {
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    symbol.image()
                        .font(.system(size: 28))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(height: 34)
            .accessibilityHidden(true)

            Text(verbatim: title)
                .font(.headline)

            if let detail {
                Text(verbatim: detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, minHeight: 140)
        .accessibilityElement(children: .combine)
    }
}
