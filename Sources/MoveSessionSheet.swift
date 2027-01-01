import BerthCore
import SwiftUI

struct MoveSessionSheet: View {
    let pending: PendingMove
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var step: MoveStep?
    @State private var error: String?
    @State private var move: Task<Void, Never>?

    var body: some View {
        let session = store.sessionsByID[pending.sessionID]
        VStack(alignment: .leading, spacing: 14) {
            Text("Move “\(session?.title ?? "Session")” to \(pending.target.name)?")
                .font(.headline)
                .lineLimit(2)
            Text("The conversation goes along with its branch and uncommitted changes, and the old session is marked as done. Ignored files such as .env stay behind. Running servers and background tasks stop.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let step { progress(step, agent: session?.agent.name ?? "the agent") }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) {
                    move?.cancel()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .disabled(step == .opening)
                Button("Move", action: start)
                    .keyboardShortcut(.defaultAction)
                    .disabled(step != nil)
            }
        }
        .padding(20)
        .frame(width: 440)
        .interactiveDismissDisabled(step != nil)
    }

    private func progress(_ step: MoveStep, agent: String) -> some View {
        let (label, value): (String, Double?) = switch step {
        case .waiting: ("Waiting for \(agent) to finish…", nil)
        case .packing: ("Preparing…", nil)
        case let .sending(done): ("Copying…", done)
        case .opening: ("Opening on \(pending.target.name)…", nil)
        }
        return ProgressView(value: value) { Text(label).foregroundStyle(.secondary) }
            .progressViewStyle(.linear)
    }

    private func start() {
        error = nil
        step = .packing
        move = Task {
            do {
                _ = try await store.move(pending.sessionID, to: pending.target, selectsTab: true) { step = $0 }
                dismiss()
            } catch {
                self.error = MoveFailure.message(of: error)
            }
            step = nil
        }
    }
}

enum MoveFailure {
    static func message(of error: any Error) -> String {
        switch error {
        case let ReviewGitError.git(_, message): "Git couldn’t move the work. \(message)"
        case let failure as MachineConnection.UploadFailure: failure.message
        default: error.localizedDescription
        }
    }
}
