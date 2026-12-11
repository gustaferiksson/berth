import BerthCore
import Foundation
import SwiftUI

public struct ItemLabelChip: View {
    let label: ItemPreview.Label

    @Environment(\.ghosttyTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    public init(label: ItemPreview.Label) {
        self.label = label
    }

    public var body: some View {
        let rgb = RGB(hex: label.color)
        let surface = colorScheme == .dark ? 0.0 : 1.0
        let fill = rgb.map { rgb in
            RGB(red: rgb.red * 0.28 + surface * 0.72, green: rgb.green * 0.28 + surface * 0.72, blue: rgb.blue * 0.28 + surface * 0.72)
        }
        let foreground = fill.map { $0.luminance > 0.179 ? Color.black : .white } ?? theme.foreground
        Text(label.name)
            .font(.caption.weight(.medium))
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .foregroundStyle(foreground)
            .background(fill?.color ?? theme.foreground.opacity(0.08), in: .capsule)
            .overlay(Capsule().strokeBorder(rgb?.color.opacity(0.35) ?? .clear))
    }
}

public struct ItemPreviewAvatar: View {
    let login: String?
    var url: URL?
    let size: CGFloat

    @Environment(\.ghosttyTheme) private var theme

    public init(login: String?, url: URL? = nil, size: CGFloat) {
        self.login = login
        self.url = url
        self.size = size
    }

    public var body: some View {
        Group {
            if let url {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        initial
                    }
                }
            } else {
                initial
            }
        }
        .frame(width: size, height: size)
        .clipShape(.circle)
        .accessibilityHidden(true)
    }

    private var initial: some View {
        Text(login?.prefix(1).uppercased() ?? "?")
            .font(.system(size: size * 0.55, weight: .semibold))
            .foregroundStyle(theme.foreground)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(theme.foreground.opacity(0.10), in: .circle)
    }
}

public struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    var rowSpacing: CGFloat = 5

    public init(spacing: CGFloat = 6, rowSpacing: CGFloat = 5) {
        self.spacing = spacing
        self.rowSpacing = rowSpacing
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let frames = frames(for: subviews, width: proposal.width ?? .infinity)
        return CGSize(width: frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }

    public func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        for (view, frame) in zip(subviews, frames(for: subviews, width: bounds.width)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(for subviews: Subviews, width: CGFloat) -> [CGRect] {
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        return subviews.map { view in
            let ideal = view.sizeThatFits(.unspecified)
            let size = ideal.width > width ? view.sizeThatFits(ProposedViewSize(width: width, height: nil)) : ideal
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + rowSpacing
                rowHeight = 0
            }
            let frame = CGRect(origin: CGPoint(x: x, y: y), size: size)
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            return frame
        }
    }
}

public extension ItemChecks.Check.Outcome {
    func appearance(in theme: GhosttyTheme) -> (icon: String, label: String, color: Color) {
        switch self {
        case .passed: ("checkmark.circle.fill", "Passed", theme.working)
        case .failed: ("xmark.circle.fill", "Failed", theme.closed)
        case .running: ("clock", "Running", theme.needsYou)
        case .skipped: ("minus.circle", "Skipped", .secondary)
        }
    }
}

public extension ItemPreview.Reviewer.State {
    func appearance(in theme: GhosttyTheme) -> (icon: String, label: String, color: Color) {
        switch self {
        case .approved: ("checkmark.circle.fill", "Approved", theme.working)
        case .changesRequested: ("exclamationmark.circle.fill", "Changes requested", theme.needsYou)
        case .commented: ("text.bubble", "Commented", .secondary)
        case .requested: ("clock", "Review requested", .secondary)
        case .dismissed: ("minus.circle", "Dismissed", .secondary)
        }
    }
}
