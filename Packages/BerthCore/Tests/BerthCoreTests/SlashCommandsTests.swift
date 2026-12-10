import BerthCore
import Foundation
import Testing

struct SlashCommandsTests {
    @Test func loadsAntigravityAndCodexSkillsFromAgentsFolders() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "slash-skills-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }

        let project = home.appending(path: "ledger")
        let fixture = [
            ".agents/skills/shared/SKILL.md": "---\ndescription: Home skill\n---\nBody",
            ".codex/skills/audit/SKILL.md": "---\ndescription: Audit it\n---\nBody",
            "ledger/.agents/skills/deploy/SKILL.md": "---\ndescription: Deploy it\n---\nBody",
        ]
        try FileManager.default.createDirectory(at: project.appending(path: ".git"), withIntermediateDirectories: true)
        for (relativePath, contents) in fixture {
            let file = home.appending(path: relativePath)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try contents.write(to: file, atomically: true, encoding: .utf8)
        }
        let agy = SlashCommand.load(home: home, folder: project, harness: .antigravity)
        #expect(agy.map(\.name).suffix(2) == ["/deploy", "/shared"])
        #expect(agy.first { $0.name == "/deploy" }?.source == "project")
        let codex = SlashCommand.load(home: home, folder: project, harness: .codex).map(\.name)
        #expect(codex.contains("/audit") && codex.contains("/shared"))
    }

    @Test func loadsCommandsForEachHarnessFromFixtureHomeAndProject() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "slash-commands-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }

        let project = home.appending(path: "ledger")
        let cwd = project.appending(path: "tools")
        let plugin = home.appending(path: ".claude/plugins/cache/ledger-kit")
        let fixture = [
            ".claude/commands/shared.md": "User command",
            ".claude/commands/nested/check-ledger.md": "---\ndisable-model-invocation: true\n---\n\nCheck the ledger.\nMore detail.",
            ".claude/commands/model.md": "Cannot replace a built-in",
            ".claude/skills/private/SKILL.md": "---\nuser-invocable: false\n---\nHidden skill",
            ".claude/skills/ledger/SKILL.md": "---\nname: reconcile\ndescription: |\n  Reconcile\n  balances.\n---\nBody",
            ".claude/settings.json": #"{"enabledPlugins":{"ledger-kit@fixture":true}}"#,
            ".claude/plugins/installed_plugins.json": #"{"version":2,"plugins":{"ledger-kit@fixture":[{"scope":"user","installPath":"\#(plugin.path)"}]}}"#,
            ".claude/plugins/cache/ledger-kit/commands/balance.md": "---\ndescription: 'Calculate the balance.'\nargument-hint: <month>\n---\nBody",
            ".claude/plugins/cache/ledger-kit/skills/export/SKILL.md": "Export the ledger.",
            ".claude/plugins/cache/ledger-kit/skills/private/SKILL.md": "---\nuser-invocable: false\n---\nHidden plugin skill",
            ".codex/prompts/balance.md": "---\ndescription: Prepare a balance report.\n---\nBody",
            ".codex/prompts/format.md": "\nFormat the report.\nMore detail.",
            "ledger/.claude/commands/shared.md": "Project command",
            "ledger/.claude/commands/check-ledger.md": "Root command",
            "ledger/tools/.claude/commands/check-ledger.md": "Working folder command",
        ]
        try FileManager.default.createDirectory(at: project.appending(path: ".git"), withIntermediateDirectories: true)
        for (relativePath, contents) in fixture {
            let file = home.appending(path: relativePath)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try contents.write(to: file, atomically: true, encoding: .utf8)
        }

        let claude = SlashCommand.load(home: home, folder: cwd, harness: .claude)
        let builtIns = SlashCommand.claudeBuiltIns.map(\.name)
        #expect(claude.map(\.name) == builtIns.sorted() + ["/check-ledger", "/shared", "/reconcile", "/ledger-kit:balance", "/ledger-kit:export"])
        #expect(["/cd", "/resume", "/login", "/permissions", "/btw", "/tui"].allSatisfy(builtIns.contains))
        #expect(SlashCommand.claudeBuiltIns.contains { $0.name == "/reload-skills" })
        #expect(claude.filter(\.requiresArguments).map(\.name) == ["/add-dir", "/cd"])
        #expect(claude.first { $0.name == "/compact" }?.argumentHint == "[instructions]")
        #expect(claude.suffix(5).map(\.source) == ["project", "project", "user", "ledger-kit", "ledger-kit"])
        #expect(claude.suffix(5).map(\.summary) == ["Working folder command", "Project command", "Reconcile balances.", "Calculate the balance.", "Export the ledger."])
        #expect(claude.first { $0.name == "/ledger-kit:balance" }?.argumentHint == "<month>")
        #expect(SlashCommand.load(home: home, folder: nil, harness: .claude).first { $0.name == "/check-ledger" }?.summary == "Check the ledger.")

        let codex = SlashCommand.load(home: home, folder: cwd, harness: .codex)
        #expect(codex.map(\.name) == SlashCommand.codexBuiltIns.map(\.name).sorted() + ["/prompts:balance", "/prompts:format"])
        #expect(codex.filter(\.requiresArguments).map(\.name) == ["/cd"])
        #expect(codex.suffix(2).map(\.summary) == ["Prepare a balance report.", "Format the report."])
    }

    @Test func honoursPluginSettingsAndSkillOverrides() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "slash-settings-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }

        let cache = home.appending(path: ".claude/plugins/cache")
        let installs = ["on", "off", "promoted", "demoted", "unlisted", "versioned-list"].map { name in
            "\"\(name)-kit@fixture\":[{\"scope\":\"user\",\"installPath\":\"\(cache.path)/\(name)-kit/1\"}]"
        } + [#""versioned-kit@fixture":[{"scope":"user","installPath":"\#(cache.path)/versioned-kit/1"},{"scope":"project","projectPath":"\#(home.path)/ledger","installPath":"\#(cache.path)/versioned-kit/2"}]"#]
        var fixture = [
            ".claude/settings.json": #"{"enabledPlugins":{"on-kit@fixture":true,"off-kit@fixture":false,"promoted-kit@fixture":false,"demoted-kit@fixture":true,"versioned-kit@fixture":true,"versioned-list-kit@fixture":["1.0"]},"skillOverrides":{"on-kit:hidden":"off","on-kit:listed":"user-invocable-only","mine":"off"}}"#,
            ".claude/plugins/installed_plugins.json": "{\"version\":2,\"plugins\":{\(installs.joined(separator: ","))}}",
            "ledger/.claude/settings.json": #"{"enabledPlugins":{"promoted-kit@fixture":true},"skillOverrides":{"on-kit:project-hidden":"off"}}"#,
            "ledger/.claude/settings.local.json": #"{"enabledPlugins":{"demoted-kit@fixture":false}}"#,
            ".claude/skills/mine/SKILL.md": "Switched off by override",
            ".claude/skills/kept/SKILL.md": "Kept",
            ".claude/plugins/cache/versioned-kit/1/skills/old/SKILL.md": "Old version",
            ".claude/plugins/cache/versioned-kit/2/skills/new/SKILL.md": "New version",
        ]
        for name in ["hidden", "listed", "project-hidden", "model-off", "private"] {
            let frontmatter = switch name {
            case "model-off": "---\ndisable-model-invocation: true\n---\n"
            case "private": "---\nuser-invocable: false\n---\n"
            default: ""
            }
            fixture[".claude/plugins/cache/on-kit/1/skills/\(name)/SKILL.md"] = frontmatter + name
        }
        for name in ["off", "promoted", "demoted", "unlisted", "versioned-list"] {
            fixture[".claude/plugins/cache/\(name)-kit/1/skills/\(name)-skill/SKILL.md"] = name
        }
        for (relativePath, contents) in fixture {
            let file = home.appending(path: relativePath)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try contents.write(to: file, atomically: true, encoding: .utf8)
        }

        let folder = home.appending(path: "ledger")
        let builtIns = Set(SlashCommand.claudeBuiltIns.map(\.name))
        let names = SlashCommand.load(home: home, folder: folder, harness: .claude).map(\.name).filter { !builtIns.contains($0) }
        #expect(names == [
            "/kept", "/on-kit:listed", "/on-kit:model-off",
            "/promoted-kit:promoted-skill", "/versioned-kit:new",
        ])

        let subfolder = home.appending(path: "ledger/tools")
        let fromSubfolder = SlashCommand.load(home: home, folder: subfolder, harness: .claude).map(\.name).filter { !builtIns.contains($0) }
        #expect(fromSubfolder == [
            "/kept", "/demoted-kit:demoted-skill", "/on-kit:listed", "/on-kit:model-off", "/on-kit:project-hidden",
            "/versioned-kit:new",
        ])

        let elsewhere = SlashCommand.load(home: home, folder: nil, harness: .claude).map(\.name).filter { !builtIns.contains($0) }
        #expect(elsewhere == [
            "/kept", "/demoted-kit:demoted-skill", "/on-kit:listed", "/on-kit:model-off", "/on-kit:project-hidden",
            "/versioned-kit:old",
        ])
    }

    @Test func ranksPrefixMatchesBeforeFuzzyMatches() {
        let commands = SlashCommand.builtIns(for: .claude)
        #expect(SlashCommand.matching("/", in: commands) == commands)
        #expect(SlashCommand.matching("/co", in: commands).prefix(7).map(\.name) == ["/code-review", "/color", "/compact", "/config", "/context", "/copy", "/cost"])
        #expect(SlashCommand.matching("/re", in: commands).prefix(8).map(\.name) == ["/recap", "/release-notes", "/reload-plugins", "/reload-skills", "/rename", "/resume", "/review", "/rewind"])
        #expect(SlashCommand.matching("/mdl", in: commands).map(\.name) == ["/model"])
        #expect(SlashCommand.matching("/zz", in: commands).isEmpty)
    }

    @Test func commandsThatOpenADialogAreRecognisedByTheirArguments() {
        let commands = SlashCommand.claudeBuiltIns

        #expect(SlashCommand.opensDialog("/model", in: commands)?.name == "/model")
        #expect(SlashCommand.opensDialog("  /MODEL ", in: commands)?.name == "/model")
        #expect(SlashCommand.opensDialog("/model opus", in: commands) == nil)
        #expect(SlashCommand.opensDialog("/permissions", in: commands)?.name == "/permissions")
        #expect(SlashCommand.opensDialog("/permissions allow", in: commands)?.name == "/permissions")
        #expect(SlashCommand.opensDialog("/resume", in: commands)?.name == "/resume")
        #expect(SlashCommand.opensDialog("/resume 4f2a", in: commands) == nil)
        #expect(SlashCommand.opensDialog("/compact", in: commands) == nil)
        #expect(SlashCommand.opensDialog("/cd ../other", in: commands) == nil)
        #expect(SlashCommand.opensDialog("hello /model", in: commands) == nil)
        #expect(SlashCommand.opensDialog("/model", in: SlashCommand.codexBuiltIns)?.name == "/model")
        #expect(SlashCommand.opensDialog("/model", in: SlashCommand.antigravityBuiltIns)?.name == "/model")
    }
}
