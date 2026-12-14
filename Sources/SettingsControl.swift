import BerthCore
import SwiftUI

@Observable
final class ControlInstaller {
    static let cliLink = URL.homeDirectory.appending(path: ".local/bin/berth")

    static func skillFile(for agent: Agent) -> URL {
        configDirectory(for: agent).appending(path: "skills/berth/SKILL.md")
    }

    static func hooksFile(for agent: Agent) -> URL {
        configDirectory(for: agent).appending(path: agent == .claude ? "settings.json" : "hooks.json")
    }

    static var antigravityMCPFile: URL {
        configDirectory(for: .antigravity).appending(path: "mcp_config.json")
    }

    static func refreshAntigravityMCP() {
        // swiftlint:disable:next blocking_io - tiny agent config file, read on the Settings page or a user-clicked install
        guard let tool = ControlService.cliTool?.path, let existing = try? Data(contentsOf: antigravityMCPFile), let command = ControlInstall.mcpCommand(in: existing), command != tool else { return }

        try? ControlInstall.mcpConfig(adding: existing, command: tool).write(to: antigravityMCPFile, options: .atomic)
    }

    private static func configDirectory(for agent: Agent) -> URL {
        switch agent {
        case .claude: Store.claudeDirectory
        case .codex: Store.codexDirectory
        case .antigravity: Store.antigravityDirectory.deletingLastPathComponent().appending(path: "config")
        }
    }

    private(set) var isCLIInstalled = FileManager.default.destinationOfSymbolicLinkOrNil(ControlInstaller.cliLink) == ControlService.cliTool?.path
    private(set) var installedAgents: Set<Agent> = []
    var failure: String?

    init() {
        installedAgents = Set(Agent.allCases.filter(Self.isInstalled))
    }

    func installCLI() {
        guard let tool = ControlService.cliTool, FileManager.default.isExecutableFile(atPath: tool.path) else { return failure = "This build of Berth has no berth-cli tool" }

        let link = Self.cliLink
        do {
            try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
            if FileManager.default.destinationOfSymbolicLinkOrNil(link) != nil { try FileManager.default.removeItem(at: link) }
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: tool)
            isCLIInstalled = true
            failure = nil
        } catch {
            failure = "Couldn’t link \(link.path): \(error.localizedDescription)"
        }
    }

    var isSkillInstalled: Bool {
        Store.enabledAgents.allSatisfy(installedAgents.contains)
    }

    private static func isInstalled(_ agent: Agent) -> Bool {
        // swiftlint:disable:next blocking_io - tiny agent config file, read on the Settings page or a user-clicked install
        FileManager.default.fileExists(atPath: skillFile(for: agent).path) && ControlInstall.hasHook(in: try? Data(contentsOf: hooksFile(for: agent)), agent: agent)
            // swiftlint:disable:next blocking_io - tiny agent config file, read on the Settings page or a user-clicked install
            && (agent != .antigravity || ControlInstall.mcpCommand(in: try? Data(contentsOf: antigravityMCPFile)) != nil)
    }

    func installSkill() {
        failure = nil
        for agent in Store.enabledAgents {
            do {
                try install(agent)
                installedAgents.insert(agent)
            } catch let error as ControlInstall.SettingsError {
                failure = "\(agent.name): \(error.message)"
            } catch {
                failure = "\(agent.name): \(error.localizedDescription)"
            }
        }
    }

    private func install(_ agent: Agent) throws {
        let skillFile = Self.skillFile(for: agent)
        let hooksFile = Self.hooksFile(for: agent)
        // swiftlint:disable:next blocking_io - tiny agent config file, read on the Settings page or a user-clicked install
        let existing = try? Data(contentsOf: hooksFile)
        let merged = try ControlInstall.settings(adding: existing, agent: agent)
        try FileManager.default.createDirectory(at: skillFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(ControlInstall.skill.utf8).write(to: skillFile, options: .atomic)
        if agent == .antigravity { try installAntigravityMCP() }
        guard merged != existing else { return }

        if existing != nil {
            let backup = hooksFile.appendingPathExtension("berth-backup")
            try? FileManager.default.removeItem(at: backup)
            try FileManager.default.copyItem(at: hooksFile, to: backup)
        }
        try merged.write(to: hooksFile, options: .atomic)
    }
}

private extension ControlInstaller {
    func installAntigravityMCP() throws {
        guard let tool = ControlService.cliTool?.path else { throw ControlInstall.SettingsError(message: "This build of Berth has no berth-cli tool") }

        let file = Self.antigravityMCPFile
        // swiftlint:disable:next blocking_io - tiny agent config file, read on the Settings page or a user-clicked install
        let existing = try? Data(contentsOf: file)
        let merged = try ControlInstall.mcpConfig(adding: existing, command: tool)
        guard merged != existing else { return }

        if existing != nil {
            let backup = file.appendingPathExtension("berth-backup")
            try? FileManager.default.removeItem(at: backup)
            try FileManager.default.copyItem(at: file, to: backup)
        }
        try merged.write(to: file, options: .atomic)
    }
}

private extension FileManager {
    func destinationOfSymbolicLinkOrNil(_ url: URL) -> String? {
        try? destinationOfSymbolicLink(atPath: url.path)
    }
}

struct AgentControlSettings: View {
    @Environment(Store.self) private var store
    @AppStorage(ControlService.enabledKey) private var isControlEnabled = false
    @State private var control = ControlInstaller()
    @State private var showsSkillSheet = false

    var body: some View {
        SettingsForm(page: .control, footers: control.failure.map { [.controlEnabled: Text($0).foregroundStyle(.red)] } ?? [:]) { id in
            if id == .controlEnabled {
                Toggle(isOn: $isControlEnabled) { SettingLabel(id) }
                    .onChange(of: isControlEnabled) { store.control.update() }
                    .settingRow(id, key: ControlService.enabledKey)
            } else if id == .installBerthCommand {
                LabeledContent {
                    Button(control.isCLIInstalled ? "Reinstall" : "Install") { control.installCLI() }
                } label: {
                    Text(SettingsIndex.entry(id).title)
                    Text(control.isCLIInstalled ? "Linked at ~/.local/bin/berth." : SettingsIndex.entry(id).detail)
                }
                .disabled(!isControlEnabled)
                .settingRow(id)
            } else if id == .installAgentSkill {
                LabeledContent {
                    Button(control.isSkillInstalled ? "Reinstall…" : "Install…") { showsSkillSheet = true }
                } label: {
                    SettingLabel(id)
                }
                .disabled(!isControlEnabled)
                .settingRow(id)
            }
        }
        .sheet(isPresented: $showsSkillSheet) { ControlSkillSheet(installer: control) }
    }
}

struct ControlSkillSheet: View {
    let installer: ControlInstaller
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Install the skill and hook")
                .font(.headline)
            Text("Nothing is written until you click Install. For each enabled agent Berth will write the skill and add the hook to its hooks file, keeping the rest of the file and a backup beside it.")
            // swiftlint:disable:next eager_stack_foreach_in_scrollview - at most the three agents
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Store.enabledAgents, id: \.self) { agent in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(agent.name).font(.subheadline.bold())
                            Text("Writes \(ControlInstaller.skillFile(for: agent).path(percentEncoded: false))")
                            Text("Adds the hook to \(ControlInstaller.hooksFile(for: agent).path(percentEncoded: false))")
                            Text(ControlInstall.hookPreview(for: agent))
                                .font(.system(.caption, design: .monospaced))
                                .textSelection(.enabled)
                            if agent == .antigravity {
                                Text("Adds the berth MCP server to \(ControlInstaller.antigravityMCPFile.path(percentEncoded: false)), so delegate_task works from Antigravity. Claude and Codex get it on each launch from Berth instead.")
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(height: 220)
            if let failure = installer.failure {
                Text(failure).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Install") {
                    installer.installSkill()
                    if installer.failure == nil { dismiss() }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
    }
}
