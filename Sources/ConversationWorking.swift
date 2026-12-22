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
    @Environment(\.font) private var font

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
                ConversationElapsed(since: since)
                    .foregroundStyle(theme.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func glyph(color: Color) -> some View {
        let isClaude = agent == .claude
        let frames = (isClaude ? Self.claudeFrames : Self.codexFrames).map { Text(verbatim: $0).font(font).foregroundStyle(color) }

        return FrameCycle(frames: frames, interval: isClaude ? 0.12 : 0.08, still: isClaude ? 4 : 0, isAnimating: !reduceMotion && isShown)
            .frame(width: 14)
            .accessibilityHidden(true)
    }

    private var waitingLabel: some View {
        Text(verbatim: wait?.title ?? "")
            .foregroundStyle(theme.secondary)
    }

    private var label: some View {
        Text(verbatim: workingLabel)
            .opacity(reduceMotion ? 1 : 0)
            .overlay {
                if !reduceMotion {
                    Breathing(period: 4, low: 0.75, isAnimating: isShown) {
                        Text(verbatim: workingLabel)
                            .font(font)
                            .foregroundStyle(theme.foreground)
                    }
                    .accessibilityHidden(true)
                }
            }
    }
}
