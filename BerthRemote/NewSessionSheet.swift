import SwiftUI

enum NewSessionPurpose {
    case session, project
    case firstMessage(ListedProject)
}

struct NewSessionSheet: View {
    var purpose = NewSessionPurpose.session

    @Environment(RemoteMacs.self) private var macs
    @AppStorage("newSessionMac") private var macID = ""

    var body: some View {
        let clients = switch purpose {
        case .session: macs.clients.filter(\.canStartSession)
        case .project: macs.clients.filter(\.canChangeProjects)
        case let .firstMessage(project): [project.client]
        }
        if let client = clients.first(where: { $0.mac.id == macID }) ?? clients.first(where: { $0 === macs.primary }) ?? clients.first ?? macs.primary {
            NewSessionView(purpose: purpose, macs: clients.map(\.mac), macID: Binding { client.mac.id } set: { macID = $0 })
                .environment(client)
        }
    }
}

private struct NewSessionView: View {
    let purpose: NewSessionPurpose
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

    private var project: RemoteProject? {
        if case let .firstMessage(listed) = purpose { listed.project } else { nil }
    }

    private var isSession: Bool {
        if case .session = purpose { true } else { false }
    }

    private var folders: [String] {
        switch purpose {
        case .session: client.folders
        case .project: RemoteProjectFeature.suggestedFolders(from: client.folders.filter { !Self.isTemporary($0) })
        case let .firstMessage(listed): [listed.project.folder ?? listed.project.name]
        }
    }

    private var needsPrompt: Bool { project != nil || agent?.needsPrompt == true }

    private var agent: RemoteLaunchAgent? {
        guard let options = client.launchOptions else { return nil }

        if let project { return options.agents.first { $0.id == project.agent } }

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
        isSession && agent?.worktreeFolders.contains(folder) == true
    }

    var body: some View {
        NavigationStack {
            sessionForm
                .disabled(isSending)
                .navigationTitle(project?.name ?? (isSession ? "New Session" : "New Project"))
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
                            Button(isSession || project != nil ? "Start" : "Create", action: start)
                                .disabled(folder.isEmpty || needsPrompt && prompt.allSatisfy(\.isWhitespace))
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
            if project == nil, let options = client.launchOptions, options.agents.count > 1 {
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
            if isSession, let agent, let models = agent.models, !models.isEmpty {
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
            if project == nil {
                Picker("Folder", selection: $folder) {
                    ForEach(folders, id: \.self) { folderLabel($0).tag($0) }
                }
                .pickerStyle(.navigationLink)
            } else {
                LabeledContent("Folder") { folderLabel(folder) }
            }
            if offersWorktree {
                Section {
                    Toggle("Worktree", isOn: $usesWorktree)
                } footer: {
                    Text("A worktree gets its own branch. Turn it off to work in the main checkout.")
                }
            }
            if isSession || needsPrompt {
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

    private func folderLabel(_ folder: String) -> some View {
        VStack(alignment: .leading) {
            Text(URL(filePath: folder).lastPathComponent)
            Text(folder)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .monospaced()
    }

    private func start() {
        guard isSession else {
            isSending = true
            Task {
                failure = await startProject()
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

    private func startProject() async -> String? {
        let known = Set(client.projects.map(\.id))
        if project == nil {
            guard let agent else { return "Reconnect to \(client.mac.name) and try again." }

            if let failure = await client.askAboutProject({ .createProject(request: $0, folder: folder, agent: agent.id) }) { return failure }
        }
        guard let started = project ?? client.projects.first(where: { !known.contains($0.id) }) ?? client.projects.first(where: { $0.folder == folder }) else { return nil }

        if needsPrompt, let failure = await client.askAboutProject({ .projectPrompt(project: started.id, request: $0, text: prompt) }) { return failure }

        allMacs.startingProject = started.id
        return nil
    }

    private static func isTemporary(_ folder: String) -> Bool {
        let parts = folder.split(separator: "/")
        return ["tmp", "private", "var"].contains(parts.first) || parts.contains { $0.hasPrefix(".") || $0.hasSuffix(".worktrees") || ["build", "node_modules", "DerivedData"].contains($0) }
    }
}
