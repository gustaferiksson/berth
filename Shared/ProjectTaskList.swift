#if os(macOS)
import BerthCore
#endif
import SwiftUI

struct ProjectTaskList: View {
    let tasks: [ProjectTask]
    var decisions: [String] = []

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
                }
                ForEach(open) { task in
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(task.title)
                            Text(task.state == .doing ? "In Progress" : task.state == .blocked ? "Blocked" : "To Do")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: task.state == .doing ? "circle.dotted" : task.state == .blocked ? "pause.circle" : "circle")
                    }
                    .padding(.vertical, 4)
                }
            }
            if !done.isEmpty {
                Section("Completed (\(done.count))") {
                    ForEach(done) { task in
                        Label(task.title, systemImage: "checkmark.circle")
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 4)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
    }
}
