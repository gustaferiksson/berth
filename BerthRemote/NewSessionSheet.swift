import SwiftUI

struct NewSessionSheet: View {
    var createsProject = false

    @Environment(RemoteMacs.self) private var macs
    @AppStorage("newSessionMac") private var macID = ""

    var body: some View {
        let clients = macs.clients.filter(createsProject ? \.canChangeProjects : \.canStartSession)
        if let client = clients.first(where: { $0.mac.id == macID }) ?? clients.first(where: { $0 === macs.primary }) ?? clients.first ?? macs.primary {
            NewSessionView(createsProject: createsProject, macs: clients.map(\.mac), macID: Binding { client.mac.id } set: { macID = $0 })
                .environment(client)
        }
    }
}

private struct NewSessionView: View {
    let createsProject: Bool
    let macs: [RemoteMac]
    @Binding var macID: RemoteMac.ID

    @Environment(RemoteClient.self) private var client
    @Environment(RemoteMacs.self) private var allMacs
    @Environment(\.dismiss) private var dismiss
    @State private var folder = ""
    @State private var prompt = ""
    @State private var agentID: String?
    @State private var modelChoice: [String: String] = [:]
    @State private var effortChoice: [String: String] = [:]
    @State private var usesWorktree = false
    @State private var isSending = false
    @State private var failure: String?

    private var folders: [String] {
        createsProject ? RemoteProjectFeature.suggestedFolders(from: client.folders) : client.folders
    }

    private var agent: RemoteLaunchAgent? {
        guard let options = client.launchOptions else { return nil }

        return options.agents.first { $0.id == agentID } ?? options.agents.first { $0.id == options.defaultAgent } ?? options.agents.first
    }

    private var model: String {
        guard let agent else { return "" }

        return modelChoice[agent.id] ?? agent.defaultModel ?? ""
    }

    private var efforts: [String] {
        guard let models = agent?.models else { return [] }

        return models.first { $0.slug == model }?.efforts ?? models.flatMap(\.efforts).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
    }

    private var effort: String {
        guard let agent, let chosen = effortChoice[agent.id] ?? agent.defaultEffort, efforts.contains(chosen) else { return "" }

        return chosen
    }

    private var offersWorktree: Bool {
        !createsProject && agent?.worktreeFolders.contains(folder) == true
    }

    var body: some View {
        NavigationStack {
            sessionForm
                .disabled(isSending)
                .navigationTitle(createsProject ? "New Project" : "New Session")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                            .keyboardShortcut(.cancelAction)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        if isSending {
                            ProgressView()
                        } else {
                            Button(createsProject ? "Create" : "Start", action: start)
                                .disabled(folder.isEmpty || !createsProject && agent?.needsPrompt == true && prompt.allSatisfy(\.isWhitespace))
                        }
                    }
                }
                .onChange(of: macID, initial: true) { client.loadLaunchOptions() }
                .onChange(of: folders, initial: true) {
                    if !folders.contains(folder) { folder = folders.first ?? "" }
                }
                .onChange(of: client.launchOptions, initial: true) {
                    usesWorktree = client.launchOptions?.startsInWorktree ?? false
                }
        }
    }

    private var sessionForm: some View {
        Form {
            if macs.count > 1 {
                Section {
                    Picker("Mac", selection: $macID) {
                        ForEach(macs) { Text($0.name).tag($0.id) }
                    }
                }
            }
            if let options = client.launchOptions, options.agents.count > 1 {
                Section {
                    Picker("Agent", selection: Binding(get: { agent?.id ?? "" }, set: { agentID = $0 })) {
                        ForEach(options.agents) { Text($0.name).tag($0.id) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                } header: {
                    Text("Agent")
                }
            }
            if !createsProject, let agent, let models = agent.models, !models.isEmpty {
                Section {
                    Picker("Model", selection: Binding(get: { model }, set: { modelChoice[agent.id] = $0 })) {
                        Text("Default").tag("")
                        ForEach(models) { Text($0.title).tag($0.slug) }
                    }
                    if !efforts.isEmpty {
                        Picker("Effort", selection: Binding(get: { effort }, set: { effortChoice[agent.id] = $0 })) {
                            Text("Default").tag("")
                            ForEach(efforts, id: \.self) { Text($0.capitalized).tag($0) }
                        }
                    }
                } footer: {
                    Text("Starts from the defaults set on your Mac. Changes apply to this session only.")
                }
            }
            Picker("Folder", selection: $folder) {
                ForEach(folders, id: \.self) { folder in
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
            .pickerStyle(.navigationLink)
            if offersWorktree {
                Section {
                    Toggle("Worktree", isOn: $usesWorktree)
                } footer: {
                    Text("A worktree gets its own branch. Turn it off to work in the main checkout.")
                }
            }
            if !createsProject {
                Section {
                    TextField("What should \(agent?.name ?? "Claude") do?", text: $prompt, axis: .vertical)
                        .lineLimit(3...8)
                } footer: {
                    if let agent, agent.needsPrompt == true { Text("\(agent.name) starts with your first message.") }
                }
            }
            if let failure {
                Section { Label(failure, systemImage: "exclamationmark.triangle") }
            }
        }
    }

    private func start() {
        guard !createsProject else {
            isSending = true
            Task {
                failure = await createProject()
                isSending = false
                if failure == nil { dismiss() }
            }
            return
        }
        guard let agent else {
            client.send(.newSession(folder: folder, prompt: prompt))
            return dismiss()
        }

        let checkout: RemoteCheckout? = offersWorktree ? (usesWorktree ? .worktree : .main) : nil
        client.send(.startSession(RemoteSessionStart(folder: folder, prompt: prompt, agent: agent.id, checkout: checkout, model: model.isEmpty ? nil : model, effort: effort.isEmpty ? nil : effort)))
        dismiss()
    }

    private func createProject() async -> String? {
        guard let agent else { return "Reconnect to \(client.mac.name) and try again." }

        let known = Set(client.projects.map(\.id))
        if let failure = await client.askAboutProject({ .createProject(request: $0, folder: folder, agent: agent.id) }) { return failure }

        let created = client.projects.first { !known.contains($0.id) } ?? client.projects.first { $0.folder == folder }
        allMacs.openedSessionID = created.map { $0.sessionID ?? $0.id.uuidString }
        return nil
    }
}
