import SwiftUI

enum PillPressEffect {
    case scale
    case glassLens
}

struct PillPicker<Value: Hashable, Label: View>: View {
    let title: String
    let values: [Value]
    @Binding var selection: Value
    var pressEffect = PillPressEffect.scale
    var segmentPadding: CGFloat = 9
    @ViewBuilder let label: (Value, Bool) -> Label
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.controlSize) private var controlSize
    @State private var pressed: Value?
    @Namespace private var segments

    var body: some View {
        let isCompact = controlSize == .mini || controlSize == .small
        let target = pressed ?? selection
        PillRow(maxGrowth: 10) {
            ForEach(values, id: \.self) { segment($0, height: controlSize == .mini ? 16 : isCompact ? 20 : 29) }
        }
        .padding(isCompact ? 2 : 3)
        .background {
            thumb(isLens: pressed != nil)
                .matchedGeometryEffect(id: target, in: segments, isSource: false)
                .allowsHitTesting(false)
        }
        .background {
            Capsule().fill(Color.primary.opacity(colorScheme == .dark ? 0.1 : 0.07))
        }
        .animation(spring, value: target)
        .animation(spring, value: pressed != nil)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private var spring: Animation {
        reduceMotion ? .easeInOut(duration: 0.15) : .spring(duration: 0.38, bounce: 0.22)
    }

    private func thumb(isLens: Bool) -> some View {
        ZStack {
            Capsule()
                .fill(colorScheme == .dark ? Color.white.opacity(0.3) : Color.white)
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.35 : 0.14), radius: 2, y: 1)
                .opacity(isLens ? 0 : 1)
            if isLens {
                Color.clear
                    .glassEffect(.clear, in: .capsule)
                    .transition(.opacity)
            }
        }
        .scaleEffect(x: isLens ? 1.1 : 1, y: isLens ? 1.22 : 1)
    }

    private func segment(_ value: Value, height: CGFloat) -> some View {
        let isSelected = value == selection
        return Button {
            selection = value
        } label: {
            label(value, isSelected)
                .lineLimit(1)
                .foregroundStyle(.primary)
                .padding(.horizontal, segmentPadding)
                .frame(maxWidth: .infinity, minHeight: height)
                .contentShape(.capsule)
        }
        .buttonStyle(PillPressStyle(scales: pressEffect == .scale) { isPressed in
            guard pressEffect == .glassLens, !reduceMotion else { return }

            if isPressed {
                pressed = value
            } else if pressed == value {
                pressed = nil
            }
        })
        .matchedGeometryEffect(id: value, in: segments)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct PillSegmentLabel: View {
    var symbol: String?
    var title: String?
    var count: String?
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 5) {
            if let symbol {
                Image(systemName: symbol)
                    .fontWeight(isSelected ? .semibold : .regular)
                    .accessibilityHidden(true)
            }
            if let title {
                ZStack {
                    Text(title).fontWeight(.semibold).hidden()
                    Text(title).fontWeight(isSelected ? .semibold : .regular)
                }
            }
            if let count {
                Text(verbatim: count)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct PillRow: Layout {
    let maxGrowth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let natural = sizes.reduce(0) { $0 + $1.width }
        let width = proposal.width.map { min($0, natural + maxGrowth * CGFloat(subviews.count)) } ?? natural
        return CGSize(width: width, height: sizes.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        let widths = subviews.map { $0.sizeThatFits(.unspecified).width }
        let share = (bounds.width - widths.reduce(0, +)) / CGFloat(max(subviews.count, 1))
        var originX = bounds.minX
        for (subview, natural) in zip(subviews, widths) {
            let segmentWidth = max(0, natural + share)
            subview.place(at: CGPoint(x: originX, y: bounds.minY), proposal: ProposedViewSize(width: segmentWidth, height: bounds.height))
            originX += segmentWidth
        }
    }
}

private struct PillPressStyle: ButtonStyle {
    let scales: Bool
    let onPressChange: (Bool) -> Void

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(scales && configuration.isPressed ? 0.97 : 1)
            .animation(.spring(duration: 0.25, bounce: 0.4), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, isPressed in onPressChange(isPressed) }
    }
}
