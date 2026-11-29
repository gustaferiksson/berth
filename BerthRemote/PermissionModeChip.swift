import SwiftUI

struct PermissionModeChip: View {
    let mode: String
    let modes: [String]?
    let isEnabled: Bool
    let isWaiting: Bool
    let explainWaiting: () -> Void
    let cycle: () -> Void
    let select: (String) -> Void

    @State private var changes = 0

    var body: some View {
        let style = Style.of(mode)
        let label = Label(style.title, systemImage: style.symbol)
            .font(.subheadline)
            .foregroundStyle(style.color)
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(height: ComposerLayout.controlSize)
            .background(style.color.opacity(0.14), in: .capsule)
            .frame(minWidth: ComposerLayout.hitSize)
            .padding(.trailing, ComposerLayout.hitPadding)
            .frame(height: ComposerLayout.hitSize)
            .contentShape(.rect)

        Group {
            if isWaiting {
                Button(action: explainWaiting) {
                    label
                }
                .opacity(0.4)
                .accessibilityHint("Explains why the mode can’t change yet")
            } else if let modes {
                Menu {
                    Picker("Permission mode", selection: Binding { mode } set: { picked in
                        guard picked != mode else { return }

                        changes += 1
                        select(picked)
                    }) {
                        ForEach(modes, id: \.self) { Label(Style.of($0).title, systemImage: Style.of($0).symbol).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } label: {
                    label
                }
                .menuIndicator(.hidden)
                .accessibilityHint("Opens the list of modes")
            } else {
                Button {
                    changes += 1
                    cycle()
                } label: {
                    label
                }
                .accessibilityHint("Switches to the next mode")
            }
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .sensoryFeedback(.selection, trigger: changes)
        .accessibilityLabel("Permission mode, \(style.title)")
    }
}

private struct Style {
    let title: String
    let symbol: String
    let color: Color

    private static let known = [
        "auto": Self(title: "Auto", symbol: "chevron.forward.2", color: .orange),
        "plan": Self(title: "Plan", symbol: "pause", color: .teal),
        "acceptEdits": Self(title: "Accept edits", symbol: "chevron.forward.2", color: .green),
        "bypassPermissions": Self(title: "Bypass", symbol: "exclamationmark.shield", color: .red),
        "dontAsk": Self(title: "Don’t ask", symbol: "chevron.forward.2", color: .secondary),
    ]

    static func of(_ mode: String) -> Self {
        known[mode] ?? Self(title: "Ask", symbol: "checkmark.shield", color: .secondary)
    }
}
