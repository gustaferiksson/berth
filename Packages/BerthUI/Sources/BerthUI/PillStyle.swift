import SwiftUI

public enum PillStyle {
    public static let spring = Animation.spring(duration: 0.38, bounce: 0.22)
    public static let reducedMotion = Animation.easeInOut(duration: 0.15)
    public static let compactInset = 2.0
    public static let compactHeight = 20.0
}

public struct PillTrack: View {
    @Environment(\.colorScheme) private var colorScheme

    public init() {}

    public var body: some View {
        Capsule().fill(Color.primary.opacity(colorScheme == .dark ? 0.1 : 0.07))
    }
}

public struct PillThumb: View {
    @Environment(\.colorScheme) private var colorScheme

    public init() {}

    public var body: some View {
        Capsule()
            .fill(colorScheme == .dark ? Color.white.opacity(0.3) : Color.white)
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.35 : 0.14), radius: 2, y: 1)
    }
}

public struct PillButtonGroup<Content: View>: View {
    @ViewBuilder let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        HStack(spacing: 0, content: { content })
            .labelStyle(.iconOnly)
            .buttonStyle(PillButtonStyle())
            .font(.caption)
            .padding(PillStyle.compactInset)
            .background { PillTrack() }
    }
}

public struct PillButtonStyle: ButtonStyle {
    var width = 24.0
    var height = PillStyle.compactHeight

    public init(width: Double = 24.0, height: Double = PillStyle.compactHeight) {
        self.width = width
        self.height = height
    }

    public func makeBody(configuration: Configuration) -> some View {
        PillButtonLabel(configuration: configuration, width: width, height: height)
    }
}

private struct PillButtonLabel: View {
    let configuration: ButtonStyleConfiguration
    let width: Double
    let height: Double
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        configuration.label
            .frame(width: width, height: height)
            .background {
                Capsule()
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.16 : 0.08))
                    .opacity(isEnabled && (isHovered || configuration.isPressed) ? 1 : 0)
            }
            .contentShape(.capsule)
            .opacity(isEnabled ? 1 : 0.4)
            .onHover { isHovered = $0 }
            .animation(.spring(duration: 0.2), value: isHovered)
    }
}
