import BerthCore
import SwiftUI

public extension View {
    func itemBox(_ theme: GhosttyTheme) -> some View {
        background(theme.background ?? Color(nsColor: .textBackgroundColor))
            .clipShape(.rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.foreground.opacity(0.15)))
    }
}

public struct ItemChecksList: View {
    let checks: [ItemChecks.Check]
    @Environment(\.ghosttyTheme) private var theme

    public init(checks: [ItemChecks.Check]) {
        self.checks = checks
    }

    public var body: some View {
        let sorted = checks.sorted { ($0.outcome == .failed ? 0 : $0.outcome == .running ? 1 : 2) < ($1.outcome == .failed ? 0 : $1.outcome == .running ? 1 : 2) }
        VStack(spacing: 0) {
            if sorted.isEmpty {
                Text("No checks")
                    .foregroundStyle(.secondary)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(sorted.enumerated(), id: \.offset) { index, check in
                let appearance = check.outcome.appearance(in: theme)
                HStack(spacing: 8) {
                    Image(systemName: appearance.icon)
                        .foregroundStyle(appearance.color)
                        .accessibilityHidden(true)
                    Text(check.name).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(check.duration.map { Duration.seconds($0).formatted(.units(allowed: [.minutes, .seconds], width: .narrow)) } ?? appearance.label)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .font(.callout)
                .padding(.horizontal, 12)
                .frame(minHeight: 32)
                .overlay(alignment: .bottom) { if index < sorted.count - 1 { Divider() } }
            }
        }
        .itemBox(theme)
    }
}

public struct TimelineBadge: View {
    var symbol: String?
    var octicon: Octicon?
    var fill: Color?
    @Environment(\.ghosttyTheme) private var theme

    public init(symbol: String? = nil, octicon: Octicon? = nil, fill: Color? = nil) {
        self.symbol = symbol
        self.octicon = octicon
        self.fill = fill
    }

    public var body: some View {
        ZStack {
            Circle().fill(fill ?? theme.foreground.opacity(0.1))
            if let octicon {
                OcticonImage(octicon, size: 12)
            } else if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .semibold))
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(fill == nil || fill == .secondary ? Color.secondary : .white)
        .frame(width: 22, height: 22)
        .background(Circle().fill(theme.background ?? Color(nsColor: .textBackgroundColor)))
    }
}

public extension ItemPreview.Related {
    var key: String { "\(repository.lowercased())#\(number)" }
}
