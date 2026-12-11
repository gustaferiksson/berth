import AppKit
import SwiftUI

public struct ConversationPickerRow {
    public let name: String
    public let detail: String
    public let symbol: String
    public var source: String?
    public let help: String
    public var matches: [Int] = []
    public var isDangerous = false

    public init(name: String, detail: String, symbol: String, source: String? = nil, help: String, matches: [Int] = [], isDangerous: Bool = false) {
        self.name = name
        self.detail = detail
        self.symbol = symbol
        self.source = source
        self.help = help
        self.matches = matches
        self.isDangerous = isDangerous
    }

    public var highlightedName: AttributedString {
        var title = AttributedString(name)
        for offset in matches {
            guard let range = Range(NSRange(location: offset, length: 1), in: title) else { continue }

            title[range].font = .system(size: 13, weight: .bold)
        }
        return title
    }
}

public struct ConversationPickerMenu<Element, ID: Hashable>: View {
    let items: [Element]
    let id: KeyPath<Element, ID>
    let selected: ID?
    let label: String
    let choose: (Element) -> Void
    let row: (Element) -> ConversationPickerRow

    public init(items: [Element], id: KeyPath<Element, ID>, selected: ID?, label: String, choose: @escaping (Element) -> Void, row: @escaping (Element) -> ConversationPickerRow) {
        self.items = items
        self.id = id
        self.selected = selected
        self.label = label
        self.choose = choose
        self.row = row
    }

    public var body: some View {
        let rowHeight = 24.0
        let inset = 6.0
        let panelRadius = 16.0
        let selected = selected ?? items.first?[keyPath: id]
        let shape = RoundedRectangle(cornerRadius: panelRadius)

        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(items, id: id) { item in
                        let content = row(item)
                        let isSelected = item[keyPath: id] == selected
                        Button {
                            choose(item)
                        } label: {
                            rowLabel(content, isSelected: isSelected)
                                .padding(.horizontal, 8)
                                .frame(height: rowHeight)
                                .background(isSelected ? Color(nsColor: .selectedContentBackgroundColor) : .clear, in: .rect(cornerRadius: panelRadius - inset))
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                        .accessibilityLabel(content.isDangerous ? "\(content.name), dangerous" : content.name)
                        .accessibilityHint(content.detail)
                        .help(content.help)
                    }
                }
                .padding(.horizontal, inset)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: rowHeight * Double(min(items.count, 8)))
            .onChange(of: selected, initial: true) {
                if let selected { scroll.scrollTo(selected) }
            }
        }
        .padding(.vertical, inset)
        .glassEffect(.regular, in: shape)
        .accessibilityLabel(label)
    }

    private func rowLabel(_ content: ConversationPickerRow, isSelected: Bool) -> some View {
        let foreground: Color = isSelected ? .white : content.isDangerous ? .red : .primary
        let secondary: Color = isSelected ? .white.opacity(0.8) : .secondary

        return HStack(spacing: 7) {
            Image(systemName: isSelected ? "return" : content.isDangerous ? "exclamationmark.triangle.fill" : content.symbol)
                .font(.system(size: 11, weight: .medium))
                .frame(width: 14)
                .foregroundStyle(content.isDangerous && !isSelected ? foreground : secondary)
                .accessibilityHidden(true)
            Text(content.highlightedName)
                .font(.system(size: 13, weight: content.matches.isEmpty ? .semibold : .regular))
                .foregroundStyle(foreground)
                .layoutPriority(1)
            if !content.detail.isEmpty {
                Text(verbatim: content.detail)
                    .font(.system(size: 12))
                    .foregroundStyle(secondary)
            }
            Spacer(minLength: 0)
            if let source = content.source {
                Text(verbatim: source)
                    .font(.system(size: 11))
                    .foregroundStyle(secondary)
            }
        }
        .lineLimit(1)
    }
}
