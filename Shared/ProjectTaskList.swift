#if os(macOS)
import BerthCore
#endif
import SwiftUI

struct ProjectTaskList<PullRequestRow: View>: View {
    let tasks: [ProjectTask]
    var decisions: [String] = []
    @ViewBuilder let pullRequestRow: (RemotePullRequest) -> PullRequestRow

    var body: some View {
        let open = tasks.filter { $0.state != .done }
        let done = tasks.filter { $0.state == .done }
        List {
            if !decisions.isEmpty {
                Section("Needs You") {
                    ForEach(decisions.indices, id: \.self) { index in Text(decisions[index]).textSelection(.enabled) }
                }
            }
            Section("Tasks") {
                if tasks.isEmpty {
                    Text("Tasks appear here as the orchestrator reports them.")
                        .foregroundStyle(.secondary)
                } else if open.isEmpty {
                    Label("All tasks complete", systemImage: "checkmark.circle")
                        .foregroundStyle(.secondary)
                }
                ForEach(open) { row($0) }
            }
            if !done.isEmpty {
                Section("Completed (\(done.count))") {
                    ForEach(done) { row($0) }
                }
            }
        }
        .scrollContentBackground(.hidden)
    }

    private func row(_ task: ProjectTask) -> some View {
        let (symbol, status, tint): (String, String?, Color) = switch task.state {
        case .todo: ("circle", "To Do", .secondary)
        case .doing: ("circle.dotted", "In Progress", .green)
        case .blocked: ("pause.circle", "Blocked", .orange)
        case .done: ("checkmark.circle", nil, .secondary)
        }
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(task.title)
                    .foregroundStyle(task.state == .done ? .secondary : .primary)
                if let status {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(task.pullRequests ?? [], id: \.url) { pullRequestRow($0) }
            }
        }
        .padding(.vertical, 4)
        #if os(macOS)
        .listRowSeparator(.hidden)
        #endif
    }
}
