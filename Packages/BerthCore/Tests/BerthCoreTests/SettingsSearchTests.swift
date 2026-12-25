@testable import BerthCore
import Foundation
import Testing

struct SettingsSearchTests {
    private func ids(_ query: String) -> [SettingID] {
        SettingsSearch.results(for: query).map(\.entry.id)
    }

    @Test func fontFindsTheFontSettingsFirst() {
        let results = ids("font")
        #expect(Set(results.prefix(2)) == [.reviewFontFamily, .conversationBodyFont])
        #expect(results.contains(.terminalOverrides))
    }

    @Test func singleWordsFindTheirSetting() {
        #expect(ids("transparency").first == .windowTransparency)
        #expect(ids("codex").first == .codexEnabled)
        #expect(SettingsSearch.groups(for: "codex").first?.page.trail == "Agents › Codex")
        #expect(ids("remote phone").first == .remoteEnabled)
        #expect(ids("language server").first == .languageServersEnabled)
    }

    @Test func githubTokenLandsOnTheGitHubPage() {
        #expect(SettingsSearch.results(for: "github token").first?.page.id == .github)
    }

    @Test func wordOrderAndCaseDoNotMatter() {
        #expect(ids("server language") == ids("language server"))
        #expect(ids("LANGUAGE Server") == ids("language server"))
    }

    @Test func aPrefixFindsTheSetting() {
        #expect(ids("transp").first == .windowTransparency)
    }

    @Test func wordsMatchInsideDescriptions() {
        #expect(ids("cookies").contains(.browserKeepsWebsiteData))
    }

    @Test func emptyAndNonsenseQueriesFindNothing() {
        #expect(ids("").isEmpty)
        #expect(ids("   ").isEmpty)
        #expect(ids("zqxwv").isEmpty)
        #expect(ids("font zqxwv").isEmpty)
    }

    @Test func groupsFollowTheirBestHit() {
        let groups = SettingsSearch.groups(for: "font")
        let best = groups.map { group in group.hits.map(\.score).max() ?? 0 }
        #expect(best == best.sorted(by: >))
        #expect(Set(groups.map(\.page.id)).count == groups.count)
        #expect(groups.flatMap(\.hits).count == ids("font").count)
        #expect(groups.allSatisfy { group in group.hits.allSatisfy { $0.page.id == group.page.id } })
    }

    @Test func everySettingIsFoundByItsTitle() {
        for location in SettingsIndex.locations {
            #expect(ids(location.entry.title).contains(location.entry.id), "\(location.entry.id) not found by \"\(location.entry.title)\"")
        }
    }

    @Test func everySettingIsDeclaredOnce() {
        let declared = SettingsIndex.locations.map(\.entry.id)
        #expect(declared.count == Set(declared).count)
        #expect(Set(declared) == Set(SettingID.allCases))
        #expect(SettingsIndex.pages.map(\.id) == SettingsPageID.allCases)
    }

    @Test func gatesPointAtAnotherSettingOnTheSamePageOrItsParent() {
        for location in SettingsIndex.locations {
            guard let gate = location.entry.gate else { continue }

            #expect(gate != location.entry.id)
            #expect([location.page.id, location.page.parent].contains(SettingsIndex.location(of: gate).page.id), "\(location.entry.id) gates on an unrelated page")
        }
    }

    @Test func subpagesSitOneLevelUnderACategoryNamedInTheirID() {
        let legacy: [SettingsPageID] = [.general, .appearance, .sidebar, .terminal, .conversation, .review, .github, .browser, .simulator, .remote, .about]
        #expect(legacy.allSatisfy { SettingsIndex.page($0).group != nil })
        for page in SettingsIndex.pages {
            guard let parent = page.parent else { continue }

            #expect(SettingsIndex.page(parent).group != nil, "\(page.id) sits under another sub-page")
            #expect(page.id.rawValue.hasPrefix(parent.rawValue + "."), "\(page.id) isn't named after \(parent)")
        }
        #expect(SettingsIndex.sidebarGroups.joined().map(\.id) == SettingsIndex.pages.filter { $0.parent == nil }.map(\.id))
    }
}

struct SettingsDocsTests {
    private static let notPreferences = [
        "reviewTerminalBelowRatio": "written by dragging Review's divider",
        "reviewBaseBranches": "written by Review's base picker",
        "berth.layoutAudit": "developer flag read at launch",
        "conversationNativeTranscript": "developer flag until the AppKit transcript becomes the default",
    ]

    private static func documentedKeys() throws -> Set<String> {
        let docs = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../docs/SETTINGS.md").standardizedFileURL
        let text = try String(contentsOf: docs, encoding: .utf8)
        let table = text.components(separatedBy: "\n## Settings\n").dropFirst().first?.components(separatedBy: "\n## ").first ?? ""
        let keys = table.split(separator: "\n").compactMap { line -> String? in
            guard line.hasPrefix("| `") else { return nil }

            return line.dropFirst(3).split(separator: "`").first.map(String.init)
        }
        return Set(keys)
    }

    @Test func everyDocumentedKeyHasASettingsRow() throws {
        let documented = try Self.documentedKeys()
        let indexed = Set(SettingsIndex.locations.compactMap(\.entry.key))
        #expect(!documented.isEmpty)
        let undocumentedRows = documented.subtracting(indexed).subtracting(Self.notPreferences.keys).sorted()
        #expect(undocumentedRows.isEmpty, "documented keys without a Settings row: \(undocumentedRows)")
        #expect(Set(Self.notPreferences.keys).isSubset(of: documented))
    }

    @Test func everyIndexedKeyIsDocumented() throws {
        let documented = try Self.documentedKeys()
        let indexed = Set(SettingsIndex.locations.compactMap(\.entry.key))
        let undocumented = indexed.subtracting(documented).sorted()
        #expect(undocumented.isEmpty, "Settings keys missing from docs/SETTINGS.md: \(undocumented)")
    }
}
