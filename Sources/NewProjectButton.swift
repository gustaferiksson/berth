import BerthCore
import SwiftUI
import UniformTypeIdentifiers

struct NewProjectButton: View {
    @Environment(Store.self) private var store
    @State private var choosing = false
    @State private var agent = Store.defaultAgent
    @State private var elsewhere: (connection: MachineConnection, agent: RemoteLaunchAgent)?
    @State private var error: String?

    var body: some View {
        let machines = store.machines.connections.filter { $0.state == .connected && $0.changesProjects }
        Menu {
            if machines.isEmpty {
                localAgents
            } else {
                Menu("This Mac") { localAgents }
                ForEach(machines) { connection in
                    Menu(connection.machine.name) {
                        ForEach(connection.launchOptions?.agents ?? []) { choice in
                            Button("Use \(choice.name)…") { elsewhere = (connection, choice) }
                        }
                    }
                }
            }
        } label: {
            Label("New Project", systemImage: "plus")
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .help("New project")
        .fixedSize()
        .disabled(store.projectsUnreadable)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
            Task {
                do {
                    try await store.activate(.project(store.createProject(in: result.get().path, agent: agent).get()))
                } catch {
                    self.error = (error as? ProjectFailure)?.message ?? error.localizedDescription
                }
            }
        }
        .fileDialogMessage("\(agent.name) works in this folder and won’t ask whether you trust it.")
        .sheet(isPresented: Binding(get: { elsewhere != nil }, set: { if !$0 { elsewhere = nil } })) {
            if let elsewhere { MachineProjectSheet(connection: elsewhere.connection, agent: elsewhere.agent) }
        }
        .alert("Couldn’t open folder", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {} message: { Text(error ?? "") }
    }

    private var localAgents: some View {
        ForEach(Store.enabledAgents, id: \.self) { choice in
            Button("Use \(choice.name)…") {
                agent = choice
                choosing = true
            }
        }
    }
}
