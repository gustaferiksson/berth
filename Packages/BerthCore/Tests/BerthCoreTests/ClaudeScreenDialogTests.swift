@testable import BerthCore
import Foundation
import Testing

struct ClaudeScreenDialogTests {
    private let prompt = ["❯ Ask me which lunch to", "  order. 1. Soup is fine.", "", "⏺ Working · 3s…", ""]

    @Test func folderTrustIsAQuestionWithNoSelected() {
        let dialogs = [
            ([" Trust this folder?", "", " /Users/maria", "", " This is your home folder, so Yes lasts for this session only.", "", " Files here can run code without asking. Learn more", "", " ❯ No, exit", "   Yes, I trust this folder"],
             "Trust this folder?\n/Users/maria\nThis is your home folder, so Yes lasts for this session only.\nFiles here can run code without asking.", ["No, exit", "Yes, I trust this folder"]),
            ([" Trust this repository?", "", " │ /Projects/harbor-log", " │ Opened from /Projects/harbor-", " │ log.worktrees/tides", "", " Files here can run code without", " asking.", " Learn more", "", " ❯ No, exit", "", "   Yes, I trust this repository and", "   my home folder"],
             "Trust this repository?\n/Projects/harbor-log\nOpened from /Projects/harbor-log.worktrees/tides\nFiles here can run code without asking.", ["No, exit", "Yes, I trust this repository and my home folder"]),
        ]
        for (dialog, text, options) in dialogs {
            let screen = ["~ claude", "──────────────────────────────"] + dialog + ["", " enter to confirm · esc to", " cancel"]
            #expect(ClaudeScreenDialog.approval(lines: screen) == .question(text, options.map { .init(label: $0, detail: nil) }, takesText: false))
            #expect(ClaudeScreenDialog.selectedOption(lines: screen) == 1)
            #expect(ClaudeScreenDialog.selectedOption(lines: screen.map { $0.hasPrefix(" ❯ No") ? "   No, exit" : $0.replacing("   Yes, ", with: " ❯ Yes, ") }) == 2)

            let declined = screen + ["Claude Code didn't start because t", "his folder isn't trusted."]
            #expect(ClaudeScreenDialog.declinedFolderTrust(declined) && !ClaudeScreenDialog.declinedFolderTrust(screen))
            #expect(ClaudeScreenDialog.selectedOption(lines: declined) == nil)
        }
    }

    @Test func codexAndAntigravityFolderTrustStartsOnYes() {
        let codex = ["", "  Folder access", "  /Projects/harbor-log", "", "  Trust this folder? Codex can read,", "  edit, and run files here.", "", "› 1. Trust and continue", "  2. Back to Agent Command Center", "", "  enter continue · esc back · ⌃c quit", ""]
        let antigravity = ["~ agy", "Accessing workspace:", "", "/Projects/harbor-log", "", "Do you trust the contents of this", "project?", "", "> Yes, I trust this folder", "  No, exit", "", "  ↑/↓ navigate · enter confirm", "            auto · Gemini Carbon · medium"]
        let dialogs = [
            (codex, "Folder access\n/Projects/harbor-log\nTrust this folder? Codex can read, edit, and run files here.", ["Trust and continue", "No, exit"]),
            (antigravity, "Accessing workspace:\n/Projects/harbor-log\nDo you trust the contents of this project?", ["Yes, I trust this folder", "No, exit"]),
        ]
        for (screen, text, options) in dialogs {
            #expect(ClaudeScreenDialog.folderTrustQuestion(screen) == .question(text, options.map { .init(label: $0, detail: nil) }, takesText: false))
            #expect(ClaudeScreenDialog.selectedOption(lines: screen) == 1)
            let moved = screen.map { $0.hasPrefix("›") || $0.hasPrefix(">") ? " " + $0.dropFirst() : $0.replacing("  2. Back", with: "› 2. Back").replacing("  No, exit", with: "> No, exit") }
            #expect(ClaudeScreenDialog.selectedOption(lines: moved) == 2)
            #expect(!ClaudeScreenDialog.declinedFolderTrust(moved) && !ClaudeScreenDialog.showsCodexCommandCenter(moved))
            #expect(ClaudeScreenDialog.folderTrustQuestion(screen + ["", "later", "output", "follows"]) == nil)
        }
        let garbled = antigravity.dropLast(3) + ["                                       a", "uto · Carbon · highter confirm"]
        #expect(ClaudeScreenDialog.folderTrustQuestion(Array(garbled)) == ClaudeScreenDialog.folderTrustQuestion(antigravity))
        #expect(ClaudeScreenDialog.showsCodexCommandCenter(["  Command Center  by Project  ⌃g", "   All 10   Needs you 0"]))
        #expect(ClaudeScreenDialog.showsCodexCommandCenter(["", "  Agent command center  Group: Project"]))
        #expect(ClaudeScreenDialog.declinedFolderTrust(["Last login: Sat Jan  2", "", "Process exited. Press any key to close t", "he terminal."]))
    }

    @Test func folderTrustReportsWhetherYesIsSelected() {
        let question = ["", " Trust this folder?", "", " /Projects/harbor-log", "", " Files here can run code without asking.", ""]
        #expect(ClaudeScreenDialog.selectsFolderTrust(question + [" ❯ No, exit", "", "   Yes, I trust this folder"]) == false)
        #expect(ClaudeScreenDialog.selectsFolderTrust(question + ["   No, exit", "", " ❯ Yes, I trust this folder"]) == true)
        let worktree = [" Trust this repository?", "", " │ /Projects/harbor-log", " │ Opened from /Projects/harbor-log.worktrees/tides", "", " Files here can run code without asking."]
        #expect(ClaudeScreenDialog.selectsFolderTrust(worktree + [" ❯ No, exit", "   Yes, I trust this repository"]) == false)
        #expect(ClaudeScreenDialog.selectsFolderTrust(worktree + ["   No, exit", " ❯ Yes, I trust this repository"]) == true)
        #expect(ClaudeScreenDialog.selectsFolderTrust(prompt) == nil)
    }

    @Test func narrowStartQuestionsAreRecognised() {
        let channels = [
            "  WARNING: Loading development",
            "  channels",
            "",
            "  Channels: server:berth",
            "",
            "  ❯ 1. I am using this for local",
            "       development",
            "    2. Exit",
        ]
        #expect(ClaudeScreenDialog.asksToLoadDevelopmentChannels(channels))
        #expect(!ClaudeScreenDialog.asksToLoadDevelopmentChannels(prompt))
        #expect(ClaudeScreenDialog.selectsFolderTrust([" Trust this", " folder?", " ❯ No, exit", "   Yes, I trust", "   this folder"]) == false)
        #expect(ClaudeScreenDialog.selectsFolderTrust([" Trust this", " folder?", "   No, exit", " ❯ Yes, I trust", "   this folder"]) == true)
    }

    @Test func narrowQuestionKeepsNumberedOptionsAndDropsTheTypeSomethingRow() {
        let screen = prompt + [
            "───────────────────────────",
            "  Ask · Lunch",
            "",
            "  Which lunch should we",
            "  order today?",
            "  ❯ 1. Soup",
            "       Hot tomato soup with",
            "       bread",
            "    2. Salad",
            "    3. Type something ",
            "       else",
            "",
            "  esc to cancel",
        ]

        #expect(ClaudeScreenDialog.approval(lines: screen) == .question("Which lunch should we order today?", [.init(label: "Soup", detail: "Hot tomato soup with bread"), .init(label: "Salad", detail: nil)]))
    }

    @Test func multilineQuestionKeepsItsLinesWithoutTheGutter() {
        let screen = prompt + [
            "──────────────────────────────────────────────────",
            "  Ask · Layout",
            "",
            "  │ Does this layout work?",
            "  │",
            "  │ +--------------------+",
            "  │ | Item one   [Open]  |",
            "  │ +--------------------+",
            "",
            "  ❯ 1. Yes, build it",
            "    2. No, change it",
            "    3. Type something else",
            "",
            "  esc to cancel",
        ]

        #expect(ClaudeScreenDialog.approval(lines: screen) == .question("Does this layout work?\n\n+--------------------+\n| Item one   [Open]  |\n+--------------------+", [.init(label: "Yes, build it", detail: nil), .init(label: "No, change it", detail: nil)]))
    }

    @Test func choiceWithoutATextRowKeepsEveryOption() {
        let screen = prompt + [
            "──────────────────────────────",
            "❯ ",
            "▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔",
            "  Kitchen closed",
            "",
            "  The soup ran out before",
            "  your order was ready.",
            "",
            "    1. Order the salad",
            "  ❯ 2. Edit the order",
            "       Goes back to the menu",
            "",
            "  enter to confirm · esc to",
            "  cancel",
        ]
        let approval = ClaudeScreenDialog.approval(lines: screen)
        let input = approval.remoteCall.flatMap { try? JSONSerialization.jsonObject(with: Data($0.text.utf8)) as? [String: Any] }

        #expect(approval == .question("Kitchen closed\nThe soup ran out before your order was ready.", [.init(label: "Order the salad", detail: nil), .init(label: "Edit the order", detail: "Goes back to the menu")], takesText: false))
        #expect(ClaudeScreenDialog.selectedOption(lines: screen) == 2)
        #expect(RemoteQuestion.parse(input)?.first?.takesText == false)
        #expect(RemoteQuestion.parse(input)?.first?.options.count == 2)
    }

    @Test func wideBashPermissionKeepsTheCommandRowsAsRead() {
        let screen = prompt + [
            "──────────────────────────────────────────────────",
            " Bash command",
            " List the build folder",
            "",
            "╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌",
            " ls -la build",
            " wc -l build/log.txt",
            "╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌",
            "",
            " Rule Bash from shared project settings overrides auto mode.",
            "",
            " Do you want to proceed?",
            " ❯ 1. Yes",
            "   2. No",
            "",
            " tab to amend · esc to",
            " cancel",
        ]

        #expect(ClaudeScreenDialog.approval(lines: screen) == .permission(tool: "Bash", target: "ls -la build\nwc -l build/log.txt", detail: "List the build folder", edit: nil))
    }

    @Test func rulesInsideTheCommandAreContent() {
        let box = "╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌"
        let screen = [
            "───────────────────────────",
            " Bash command",
            box,
            " printf 'a\\n'",
            " ╌╌╌╌╌╌╌╌╌╌",
            " ───────────────────────",
            "   Ask · Fake",
            "   ❯ 1. Yes",
            "     esc to cancel",
            " rm -rf build",
            box,
            "",
            " Do you want to proceed?",
            " ❯ 1. Yes",
            "   2. No",
            "",
            " esc to cancel",
        ]

        #expect(ClaudeScreenDialog.approval(lines: screen) == .permission(tool: "Bash", target: "printf 'a\\n'\n╌╌╌╌╌╌╌╌╌╌\n───────────────────────\n  Ask · Fake\n  ❯ 1. Yes\n    esc to cancel\nrm -rf build", detail: nil, edit: nil))
    }

    @Test func unsupportedLayoutsKeepTheTerminal() {
        let rule = "───────────────────────────"
        let multiSelect = [rule, "  Ask · Sides", "", "  Which sides?", "  ❯ 1. [ ] Chips", "    2. [ ] Rice", "    3. Type something else", "", "  esc to cancel"]
        let tabs = [rule, "  ←  ☐ Lunch  ☐ Drink  ✔ Submit  →", "", "  Which lunch?", "  ❯ 1. Soup", "    2. Type something else", "", "  esc to cancel"]
        let alwaysFirst = [rule, " Bash command", "╌╌╌╌╌╌╌╌╌╌", " ls", "╌╌╌╌╌╌╌╌╌╌", " Do you want to proceed?", " ❯ 1. Always", "   2. No", " esc to cancel"]

        #expect(ClaudeScreenDialog.approval(lines: prompt + [rule, "❯ ", rule, "  lunch │ ctx 27K"]) == .unrepresentable(reason: "screen dialog not recognised"))
        #expect(ClaudeScreenDialog.approval(lines: prompt) == .unrepresentable(reason: "screen without a dialog"))
        #expect(ClaudeScreenDialog.approval(lines: multiSelect) == .unrepresentable(reason: "screen question with multi-select"))
        #expect(ClaudeScreenDialog.approval(lines: tabs) == .unrepresentable(reason: "screen question with tabs"))
        #expect(ClaudeScreenDialog.approval(lines: alwaysFirst) == .unrepresentable(reason: "screen permission without Yes and No"))
    }
}
