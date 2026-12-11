import SwiftUI

public struct BerthButtonStyle: ButtonStyle {
    public enum Prominence {
        case standard
        case primary(tint: Color?)
    }

    let prominence: Prominence

    public func makeBody(configuration: Configuration) -> some View {
        BerthButtonBody(label: configuration.label, isPressed: configuration.isPressed, prominence: prominence)
    }
}

public extension ButtonStyle where Self == BerthButtonStyle {
    static var berth: BerthButtonStyle { BerthButtonStyle(prominence: .standard) }
    static var berthPrimary: BerthButtonStyle { BerthButtonStyle(prominence: .primary(tint: nil)) }

    static func berthPrimary(tint: Color) -> BerthButtonStyle { BerthButtonStyle(prominence: .primary(tint: tint)) }
}

private struct BerthButtonBody: View {
    let label: ButtonStyleConfiguration.Label
    let isPressed: Bool
    let prominence: BerthButtonStyle.Prominence
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var controlSize
    @State private var isHovering = false

    var body: some View {
        let height: CGFloat = switch controlSize {
        case .mini: 18
        case .small: 22
        case .large, .extraLarge: 32
        default: 28
        }
        let lift = isPressed ? 0.08 : isHovering && isEnabled ? 0.04 : 0
        label
            .fontWeight(isPrimary ? .semibold : .medium)
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(foreground)
            .padding(.horizontal, height * 0.45)
            .frame(minHeight: height)
            .background(fill(lift: lift), in: .capsule)
            .contentShape(.capsule)
            .opacity(isEnabled ? 1 : 0.45)
            .scaleEffect(isPressed ? 0.97 : 1)
            .animation(.spring(duration: 0.25, bounce: 0.4), value: isPressed)
            .animation(.easeOut(duration: 0.12), value: isHovering)
            .onHover { isHovering = $0 }
    }

    private var isPrimary: Bool {
        if case .primary = prominence { return true }
        return false
    }

    private var foreground: Color {
        guard case let .primary(tint) = prominence else { return .primary }

        return tint == nil ? Color(nsColor: .textBackgroundColor) : .white
    }

    private func fill(lift: Double) -> Color {
        switch prominence {
        case .standard: Color.primary.opacity(0.08 + lift)
        case let .primary(tint?): tint.opacity(0.8 - lift * 2)
        case .primary(nil): Color.primary.opacity(0.9 - lift * 2)
        }
    }
}
