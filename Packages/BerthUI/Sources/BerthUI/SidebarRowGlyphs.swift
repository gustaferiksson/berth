import BerthCore
import SwiftUI

public extension EnvironmentValues {
    @Entry var showsRowActions = false
}

public enum SidebarRowLayout {
    public static let horizontalInset = 16.0
    public static let titleLineHeight = 16.0
    public static let extraLineHeight = 14.0
    public static let verticalPadding = 8.0
    public static let lineGap = 1.0
    public static let twoLineHeight = titleLineHeight + lineGap + extraLineHeight + verticalPadding * 2
    public static let childHeight = 28.0
    public static let oneLineHeight = 28.0
}

public struct HarnessGlyph: View {
    let harness: Harness

    public init(harness: Harness) {
        self.harness = harness
    }

    public var body: some View {
        Image(harness.asset)
            .resizable()
            .scaledToFit()
            .frame(width: 12, height: 12)
            .foregroundStyle(.secondary)
            .help(harness.name)
            .accessibilityLabel(harness.name)
    }
}

public struct ShowMoreRow: View {
    let isExpanded: Bool
    let hiddenCount: Int
    let toggle: () -> Void

    public init(isExpanded: Bool, hiddenCount: Int, toggle: @escaping () -> Void) {
        self.isExpanded = isExpanded
        self.hiddenCount = hiddenCount
        self.toggle = toggle
    }

    public var body: some View {
        Button(isExpanded ? "Show less" : "\(hiddenCount) more", action: toggle)
            .buttonStyle(.plain)
            .font(.callout)
            .foregroundStyle(.tertiary)
            .lineLimit(1)
            .padding(.leading, 20)
            .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
            .listRowSeparator(.hidden)
    }
}

public struct WaitingChildrenBadge: View {
    let count: Int
    let color: Color

    public init(count: Int, color: Color) {
        self.count = count
        self.color = color
    }

    public var body: some View {
        HStack(spacing: 2) {
            Image(systemName: "bubble.left.and.exclamationmark.bubble.right.fill")
                .font(.system(size: 9))
            Text(count, format: .number)
                .font(.caption2.monospacedDigit())
        }
        .foregroundStyle(color)
        .padding(.horizontal, 5)
        .padding(.vertical, 1)
        .background(color.opacity(0.15), in: .capsule)
        .fixedSize()
        .help("\(count) of its agents waiting for you")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(count) of its agents waiting for you")
    }
}

public struct RowGlyph: View {
    let symbol: String
    let title: String
    var color = Color.secondary

    public init(symbol: String, title: String, color: Color = .secondary) {
        self.symbol = symbol
        self.title = title
        self.color = color
    }

    public var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 9))
            .foregroundStyle(color)
            .fixedSize()
            .help(title)
            .accessibilityLabel(title)
    }
}

public struct RowActionButton: View {
    let title: String
    let symbol: String
    let action: () -> Void

    public init(title: String, symbol: String, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .labelStyle(.iconOnly)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 14, height: 16)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .help(title)
    }
}
