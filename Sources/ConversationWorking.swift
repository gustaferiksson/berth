import BerthCore
import BerthUI
import SwiftUI

struct ConversationWorking: View {
    let agent: Agent
    let since: Date?

    @Environment(\.ghosttyTheme) private var theme
    @Environment(\.conversationWorkingLabel) private var workingLabel
    @Environment(\.conversationBackgroundWait) private var wait
    @Environment(\.conversationIsCompacting) private var isCompacting
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.conversationIsShown) private var isShown

    private static let claudeFrames = ["·", "✢", "✳", "✶", "✻", "✽", "✻", "✶", "✳", "✢"]
    private static let codexFrames = ["⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"]

    var body: some View {
        HStack(spacing: 8) {
            if isCompacting {
                Image(systemName: "rectangle.compress.vertical")
                    .foregroundStyle(theme.working.opacity(0.8))
                    .frame(width: 14)
                    .accessibilityHidden(true)
                Text(verbatim: "Compacting")
                    .foregroundStyle(theme.secondary)
            } else if wait == nil {
                glyph(color: agent == .claude ? Color.orange.mix(with: .brown, by: theme.isDark ? 0.4 : 0.55) : theme.secondary)
                label
            } else {
                glyph(color: .primary)
                waitingLabel
            }
            if !isCompacting, let since = wait?.since ?? since {
                Text(verbatim: "·")
                ConversationElapsed(since: since)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func glyph(color: Color) -> some View {
        let isClaude = agent == .claude
        let frames = isClaude ? Self.claudeFrames : Self.codexFrames
        let interval = isClaude ? 0.12 : 0.08

        return TimelineView(.animation(minimumInterval: interval, paused: reduceMotion || !isShown)) { timeline in
            let frame = reduceMotion ? (isClaude ? 4 : 0) : Int(timeline.date.timeIntervalSinceReferenceDate / interval) % frames.count

            ZStack {
                ForEach(frames.indices, id: \.self) { index in
                    Text(verbatim: frames[index])
                        .opacity(index == frame ? 1 : 0)
                }
            }
            .foregroundStyle(color)
            .frame(width: 14)
        }
        .accessibilityHidden(true)
    }

    private var waitingLabel: some View {
        Text(verbatim: wait?.title ?? "")
            .foregroundStyle(theme.secondary)
    }

    private var label: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || !isShown)) { timeline in
            let sweep = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2) / 2

            Text(verbatim: workingLabel)
                .overlay {
                    if !reduceMotion {
                        Text(verbatim: workingLabel)
                            .foregroundStyle(theme.foreground)
                            .mask {
                                let center = sweep * 1.6 - 0.3

                                LinearGradient(stops: [.init(color: .clear, location: center - 0.3), .init(color: .white, location: center), .init(color: .clear, location: center + 0.3)], startPoint: .leading, endPoint: .trailing)
                            }
                    }
                }
        }
    }
}
