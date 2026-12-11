import BerthCore
import BerthUI
import SwiftUI

struct ConversationDelegateResultCard: View {
    let result: ControlDelegate

    @Environment(\.ghosttyTheme) private var theme
    @Environment(Store.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Circle()
                    .fill(tint)
                    .frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: result.title ?? "Delegated task")
                        .font(.headline)
                        .lineLimit(2)
                    Text(verbatim: "\(harnessName) \(result.status.rawValue)")
                        .font(.caption)
                        .foregroundStyle(theme.secondary)
                }
                Spacer(minLength: 0)
            }
            if let summary = result.summary {
                Text(verbatim: summary)
                    .font(.callout)
                    .lineLimit(8)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let session = store.sessionID(ofDelegate: result.delegateId) {
                Button("Open Agent", systemImage: "arrow.up.right.square") { store.reveal(.agent(session)) }
                    .buttonStyle(.link)
                    .font(.caption)
            }
        }
        .padding(12)
        .frame(maxWidth: theme.messageWidth, alignment: .leading)
        .background(theme.foreground.opacity(0.06), in: .rect(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }

    private var harnessName: String {
        Agent(rawValue: result.harness)?.harness.name ?? result.harness
    }

    private var tint: Color {
        switch result.status {
        case .idle: theme.secondary
        case .failed, .cancelled: theme.closed
        case .waiting: theme.needsYou
        case .starting, .working: theme.unread
        }
    }
}
