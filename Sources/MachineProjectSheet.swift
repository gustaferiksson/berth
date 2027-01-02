import BerthCore
import SwiftUI

/// Asks for the folder of a new project on another Mac, where no file panel can reach.
struct MachineProjectSheet: View {
    let connection: MachineConnection
    let agent: RemoteLaunchAgent
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var folder = ""
    @State private var isCreating = false
    @State private var error: String?

    var body: some View {
        let known = store.launcherFolders.filter { MachinePath.split($0.path)?.machine == connection.machine.name }.map { MachinePath.unwrapped($0.path) }
        let suggestions = RemoteProjectFeature.suggestedFolders(from: known)
        let matches = suggestions.contains(folder) ? suggestions : suggestions.filter { FuzzyMatch.score(path, name: URL(filePath: $0).lastPathComponent, path: $0) != nil }
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("New Project on \(connection.machine.name)").font(.headline)
                Text("\(agent.name) works in this folder and won’t ask whether you trust it. It is often the parent of several repositories.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            TextField("Folder", text: $folder, prompt: Text("~/Repos"))
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
            List(matches, id: \.self, selection: Binding(get: { folder }, set: { folder = $0 ?? folder })) { match in
                VStack(alignment: .leading, spacing: 2) {
                    Text(URL(filePath: match).lastPathComponent)
                    Text(MachinePath.abbreviated(MachinePath.wrapped(match, on: connection.machine.name)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .truncationMode(.middle)
            }
            .listStyle(.bordered)
            .frame(height: 220)
            if let error { Text(error).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isCreating ? "Creating…" : "Create", action: create)
                    .keyboardShortcut(.defaultAction)
                    .disabled(isCreating || !path.hasPrefix("/"))
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    private var path: String {
        let typed = folder.trimmingCharacters(in: .whitespaces)
        guard typed.hasPrefix("~"), let home = connection.home else { return typed }

        return MachinePath.unwrapped(home) + typed.dropFirst()
    }

    private func create() {
        let existing = Set(connection.projects.map(\.id))
        isCreating = true
        Task {
            error = await connection.askAboutProject { .createProject(request: $0, folder: path, agent: agent.id) }
            isCreating = false
            guard error == nil else { return }

            if let project = connection.projects.first(where: { !existing.contains($0.id) }) ?? connection.projects.first(where: { $0.folder == path }) { store.activate(.project(project.id)) }
            dismiss()
        }
    }
}
