import SwiftUI

public struct WorkingDots: View {
    let label: String
    var tint: Color?
    @Environment(\.ghosttyTheme) private var theme
    @State private var offset = Double.random(in: 0..<1.2)

    public init(label: String, tint: Color? = nil) {
        self.label = label
        self.tint = tint
    }

    public var body: some View {
        TimelineView(.periodic(from: Date(timeIntervalSinceReferenceDate: offset), by: 0.4)) { context in
            let phase = Int((context.date.timeIntervalSinceReferenceDate - offset) / 0.4) % 3
            HStack(spacing: 2) {
                ForEach(0..<3) { index in
                    Circle()
                        .fill((tint ?? theme.working).opacity(index == phase ? 1 : 0.35))
                        .frame(width: 4, height: 4)
                }
            }
        }
        .help(label)
        .accessibilityLabel(label)
    }
}

public struct WaitingDot: View {
    @Environment(\.ghosttyTheme) private var theme

    public init() {}

    public var body: some View {
        Circle()
            .strokeBorder(theme.working.opacity(0.7), lineWidth: 1.25)
            .frame(width: 6, height: 6)
            .help("Waiting on background tasks")
            .accessibilityLabel("Waiting on background tasks")
    }
}
