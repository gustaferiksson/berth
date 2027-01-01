import SwiftUI

struct NewProjectSheet: View {
    let open: (UUID, RemoteClient) -> Void

    @Environment(RemoteMacs.self) private var macs
    @Environment(\.dismiss) private var dismiss
    @AppStorage("newSessionMac") private var macID = ""
    @State private var agentID: String?
    @State private var folder = ""
    @State private var isCreating = false
    @State private var error: String?

    var body: some View {
        let clients = macs.clients.filter(\.canChangeProjects)
        if let client = clients.first(where: { $0.mac.id == macID }) ?? clients.first(where: { $0 === macs.primary }) ?? clients.first ?? macs.primary {
            let agents = client.launchOptions?.agents ?? []
            let agent = agents.first { $0.id == agentID } ?? agents.first { $0.id == client.launchOptions?.defaultAgent } ?? agents.first
            NavigationStack {
                Form {
                    if clients.count > 1 {
                        Section {
                            Picker("Mac", selection: Binding { client.mac.id } set: { macID = $0 }) {
                                ForEach(clients, id: \.mac.id) { Text($0.mac.name).tag($0.mac.id) }
                            }
                        }
                    }
                    if agents.count > 1 {
                        Section("Agent") {
                            Picker("Agent", selection: Binding { agent?.id ?? "" } set: { agentID = $0 }) {
                                ForEach(agents) { Text($0.name).tag($0.id) }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                        }
                    }
                    Section {
                        TextField("Folder", text: $folder, prompt: Text("~/Repos"))
                            .monospaced()
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.done)
                    } header: {
                        Text("Folder")
                    } footer: {
                        Text("\(agent?.name ?? "The agent") works in this folder and won’t ask whether you trust it. It is often the parent of several repositories.")
                    }
                    if let error {
                        Section { Label(error, systemImage: "exclamationmark.triangle") }
                    }
                    Section("Suggested Folders") {
                        Picker("Suggested Folders", selection: $folder) {
                            ForEach(RemoteProjectFeature.suggestedFolders(from: client.folders), id: \.self) { folder in
                                VStack(alignment: .leading) {
                                    Text(URL(filePath: folder).lastPathComponent)
                                    Text(folder)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .monospaced()
                                .tag(folder)
                            }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    }
                }
                .navigationTitle("New Project")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                            .keyboardShortcut(.cancelAction)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(isCreating ? "Creating…" : "Create") {
                            if let agent { create(agent, on: client) }
                        }
                        .disabled(isCreating || agent == nil || !client.canChangeProjects || !["/", "~"].contains(folder.prefix(1)))
                    }
                }
                .onChange(of: client.canChangeProjects, initial: true) { client.loadLaunchOptions() }
                .onChange(of: client.mac.id) {
                    folder = ""
                    error = nil
                    client.loadLaunchOptions()
                }
            }
        }
    }

    private func create(_ agent: RemoteLaunchAgent, on client: RemoteClient) {
        let home = /^\/Users\/[^\/]+/
        let typed = folder.trimmingCharacters(in: .whitespaces)
        let existing = Set(client.projects.map(\.id))
        isCreating = true
        Task {
            error = await client.createProject(in: typed, agent: agent.id)
            isCreating = false
            guard error == nil else { return }

            dismiss()
            let created = client.projects.first { !existing.contains($0.id) } ?? client.projects.first { $0.folder?.replacing(home, with: "~") == typed.replacing(home, with: "~") }
            if let created { open(created.id, client) }
        }
    }
}
