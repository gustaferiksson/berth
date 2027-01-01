import BerthCore
import BerthUI
import SwiftUI

struct HandoffDirection: View {
    let source: Harness
    let target: Harness

    var body: some View {
        HStack(spacing: 5) {
            harness(source)
            Image(systemName: "arrow.right")
                .imageScale(.small)
                .accessibilityHidden(true)
            harness(target)
        }
        .font(.caption)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(source.name) to \(target.name)")
    }

    private func harness(_ harness: Harness) -> some View {
        HStack(spacing: 4) {
            Image(harness.asset)
                .resizable()
                .scaledToFit()
                .frame(width: 12, height: 12)
                .accessibilityHidden(true)
            Text(harness.name)
        }
    }
}

struct HandoffPendingRow: View {
    let source: Harness
    let target: Harness
    @Binding var launch: LaunchChoice
    let store: Store
    let connection: MachineConnection?
    let warning: String?
    let handOffAnyway: () -> Void
    let cancel: () -> Void

    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "arrow.left.arrow.right")
                .foregroundStyle(theme.secondary)
                .padding(.top, 2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text("Context handoff pending")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(theme.foreground)
                HStack(spacing: 8) {
                    HandoffDirection(source: source, target: target)
                        .foregroundStyle(theme.secondary)
                    LaunchChip(choice: $launch, agents: [target.agent], store: store, connection: connection)
                        .foregroundStyle(theme.foreground)
                }
                if let warning {
                    Text(warning)
                        .font(.caption)
                        .foregroundStyle(theme.foreground)
                    Button("Hand Off Anyway", action: handOffAnyway)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                } else {
                    Text("Your next message starts \(target.name) here")
                        .font(.caption)
                        .foregroundStyle(theme.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Button("Cancel Handoff", systemImage: "xmark", action: cancel)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .foregroundStyle(theme.secondary)
                .help("Cancel the handoff")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        // swiftlint:disable:next glass_in_content - floating handoff overlay above the composer
        .glassEffect(.regular.tint((theme.background ?? Color(nsColor: .textBackgroundColor)).opacity(0.85)), in: .rect(cornerRadius: 16))
        .accessibilityElement(children: .contain)
    }
}

struct HandoffDivider: View {
    let link: HandoffLink
    let target: Harness
    let openSource: () -> Void

    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 12) {
                line
                Label("Context handoff", systemImage: "arrow.left.arrow.right")
                    .font(.caption.weight(.medium))
                    .fixedSize()
                line
            }
            HandoffDirection(source: link.source.harness, target: target)
            Button("Open source conversation", action: openSource)
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(Color.accentColor)
                .pointerStyle(.link)
        }
        .foregroundStyle(theme.secondary)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
    }

    private var line: some View {
        Rectangle()
            .fill(theme.secondary.opacity(0.3))
            .frame(height: 1)
    }
}
