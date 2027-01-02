import BerthCore
import SwiftUI

struct LaunchChoice: Equatable {
    var agent: Agent
    var model: String
    var effort: String

    init(agent: Agent = Store.defaultAgent, on connection: MachineConnection? = nil) {
        let there = connection?.launchOptions?.agents.first { $0.id == agent.rawValue }
        self.agent = agent
        model = (connection == nil ? UserDefaults.standard.string(forKey: "launchModel.\(agent.rawValue)") : there?.defaultModel) ?? ""
        effort = (connection == nil ? UserDefaults.standard.string(forKey: "launchEffort.\(agent.rawValue)") : there?.defaultEffort) ?? ""
    }

    var options: LaunchOptions {
        LaunchOptions(model: model.isEmpty ? nil : model, effort: effort.isEmpty ? nil : effort)
    }

    func efforts(in models: [LaunchModel]) -> [String] {
        models.first { $0.slug == model }?.efforts ?? models.flatMap(\.efforts).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
    }

    mutating func settle(with models: [LaunchModel]) {
        if !model.isEmpty, !models.isEmpty, !models.contains(where: { $0.slug == model }) { model = "" }
        if !effort.isEmpty, !efforts(in: models).contains(effort) { effort = "" }
    }
}

struct LaunchChip: View {
    @Binding var choice: LaunchChoice
    let agents: [Agent]
    let store: Store
    var connection: MachineConnection?
    var choosesModel = true

    private var models: [LaunchModel] { store.launchModels(of: choice.agent, on: connection) }

    private var modelTitle: String {
        models.first { $0.slug == choice.model }?.title ?? (choice.model.isEmpty ? "Default" : choice.model)
    }

    var body: some View {
        Menu {
            LaunchChoiceMenu(choice: $choice, agents: agents, models: models, connection: connection, choosesModel: choosesModel)
        } label: {
            HStack(spacing: 5) {
                Image(choice.agent.harness.asset)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 12, height: 12)
                    .accessibilityHidden(true)
                if agents.count > 1 { Text(choice.agent.name) }
                if choosesModel {
                    Text(verbatim: modelTitle)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if !choice.effort.isEmpty {
                        Text(verbatim: choice.effort.capitalized)
                            .foregroundStyle(.tertiary)
                    }
                }
                Image(systemName: "chevron.up.chevron.down")
                    .imageScale(.small)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .font(.caption.weight(.medium))
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(.primary.opacity(0.09), in: .capsule)
            .contentShape(.capsule)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .fixedSize()
        .focusable(false)
        .help(choosesModel ? "Agent and model for the new session" : "Agent for the new project")
        .accessibilityLabel(choosesModel ? "Agent and model" : "Agent")
        .accessibilityValue(choosesModel ? "\(choice.agent.name), \(modelTitle)\(choice.effort.isEmpty ? "" : ", \(choice.effort) effort")" : choice.agent.name)
        .task(id: choice.agent) {
            guard connection == nil, choosesModel else { return }

            await store.loadLaunchModels(choice.agent)
            choice.settle(with: store.launchModels[choice.agent] ?? [])
        }
    }
}

struct LaunchChoiceMenu: View {
    @Binding var choice: LaunchChoice
    let agents: [Agent]
    let models: [LaunchModel]
    let connection: MachineConnection?
    let choosesModel: Bool

    var body: some View {
        if agents.count > 1 {
            Picker("Agent", selection: Binding(get: { choice.agent }, set: { choice = LaunchChoice(agent: $0, on: connection) })) {
                ForEach(agents, id: \.self) { Text($0.name).tag($0) }
            }
            .pickerStyle(.inline)
        }
        if choosesModel {
            if agents.count > 1 { Divider() }
            Picker("Model", selection: $choice.model) {
                Text("Default").tag("")
                ForEach(models, id: \.slug) { Text($0.title).tag($0.slug) }
            }
            .pickerStyle(.inline)
            if models.isEmpty {
                Text("\(choice.agent.name) didn’t list its models, so it starts with its default")
            } else if choice.efforts(in: models).isEmpty {
                Text("Reasoning effort is part of each \(choice.agent.name) model")
            } else {
                Divider()
                Picker("Reasoning effort", selection: $choice.effort) {
                    Text("Default").tag("")
                    ForEach(choice.efforts(in: models), id: \.self) { Text($0.capitalized).tag($0) }
                }
                .pickerStyle(.inline)
            }
        }
    }
}

struct NewSessionWithMenu: View {
    let store: Store
    let folder: String

    var body: some View {
        let connection = store.machines.connection(for: folder)
        Menu("New Session With") {
            ForEach(store.launchAgents(on: connection), id: \.self) { agent in
                let models = store.launchModels(of: agent, on: connection)
                Menu(agent.name) {
                    Button("Default Model") { store.openSession(agent, cwd: folder) }
                    if !models.isEmpty { Divider() }
                    ForEach(models, id: \.slug) { model in
                        Button(model.title) { store.openSession(agent, cwd: folder, options: LaunchOptions(model: model.slug)) }
                    }
                }
            }
        }
    }
}
