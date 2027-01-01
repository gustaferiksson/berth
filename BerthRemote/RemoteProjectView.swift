import SwiftUI

struct RemoteProjectSection: View {
    @Environment(RemoteMacs.self) private var macs
    let choose: (RemoteClient, UUID) -> Void

    var body: some View {
        ForEach(macs.clients, id: \.mac.id) { client in
            if !client.projects.isEmpty {
                Section(macs.clients.count > 1 ? "Projects on \(client.mac.name)" : "Projects") {
                    ForEach(client.projects) { project in
                        Button {
                            choose(client, project.id)
                        } label: {
                            Label {
                                VStack(alignment: .leading) {
                                    Text(project.name)
                                    if !project.decisions.isEmpty {
                                        Text("Needs You").font(.subheadline).foregroundStyle(.secondary)
                                    }
                                }
                            } icon: {
                                Image(systemName: project.decisions.isEmpty ? "folder" : "questionmark.bubble")
                            }
                        }
                    }
                }
            }
        }
    }
}

struct RemoteProjectView: View {
    let client: RemoteClient
    let id: UUID
    let open: (String) -> Void

    var body: some View {
        if let project = client.projects.first(where: { $0.id == id }) {
            let sending = client.pendingProjects[id] != nil
            let draft = Binding(get: { client.projectDrafts[id] ?? "" }, set: { client.projectDrafts[id] = $0 })
            ProjectTaskList(tasks: project.tasks, decisions: project.decisions)
                .navigationTitle(project.name)
                .toolbar {
                    if let session = project.sessionID {
                        Button("Open Session", systemImage: "text.bubble") { open(session) }
                    }
                }
                .safeAreaBar(edge: .bottom) {
                    VStack(alignment: .leading) {
                        if client.state != .connected {
                            Text("Mac offline").foregroundStyle(.secondary)
                        }
                        if let error = client.projectErrors[id] { Text(error) }
                        HStack(alignment: .bottom) {
                            TextField("Message orchestrator", text: draft, axis: .vertical)
                                .lineLimit(1...6)
                                .textFieldStyle(.roundedBorder)
                                .disabled(sending)
                            Button(sending ? "Sending…" : "Send") { client.sendProjectDraft(id) }
                                .disabled(sending || client.state != .connected || project.waiting || draft.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                    .padding()
                }
        } else {
            ContentUnavailableView("Project Unavailable", systemImage: "folder")
        }
    }
}
