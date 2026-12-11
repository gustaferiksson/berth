#if DEBUG
import AppKit
import BerthCore

extension Snapshot {
    static let persistsDocumentTabs: Bool = {
        guard UserDefaults.standard.bool(forKey: "snapshotDocumentTabsPersist") else { return false }
        guard ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil, Bundle.main.bundleIdentifier != "dev.gustaf.berth" else {
            FileHandle.standardError.write(Data("snapshot: -snapshotDocumentTabsPersist needs CFFIXED_USER_HOME and a copy of Berth.app with another bundle identifier, because CFFIXED_USER_HOME does not move UserDefaults\n".utf8))
            exit(1)
        }

        return true
    }()

    static func tabSummary(of model: ReviewModel) -> String {
        let names = model.tabs.map { tab -> String in
            let document = tab.document
            if let agent = document.agent { return "agent \(agent)" }
            if let subagent = document.subagent { return "subagent \(subagent.id)" }
            if let issue = document.issue { return "issue #\(issue.number)" }
            if document.pullRequestTab == .details { return "PR #\(document.pullRequestNumber ?? 0)" }

            return "\(document.path) \(String(describing: document.compare))"
        }
        return "\(names.joined(separator: " | ")), selected \(model.tabs.firstIndex { $0.id == model.selectedTabID }.map(String.init) ?? "none")"
    }

    static func probeDocumentTabsRestored(model: ReviewModel, save: (String) -> Void) async {
        try? await Task.sleep(for: .seconds(2))
        print("document tabs restored \(tabSummary(of: model))")
        save(".restored.png")
    }

    static func openDocumentTabs(_ paths: [String], model: ReviewModel, save: (String) -> Void) async {
        for path in paths {
            model.open(model.workingDocument(path))
            for tab in model.tabs { model.keep(tab.id) }
        }
        try? await Task.sleep(for: .seconds(1))
        print("document tabs open \(model.tabs.count)")
        save(".open.png")
    }

    static func probeDocumentTabs(store: Store, model: ReviewModel, window: NSWindow, save: (String) -> Void) async {
        let settle = { try? await Task.sleep(for: .seconds(1)) }
        let keepAll = { for tab in model.tabs { model.keep(tab.id) } }
        store.reveal(.pullRequest(PullRequestLink(repository: "acme/billing", number: 1445)))
        keepAll()
        store.reveal(.issue(IssueRef(repository: "acme/billing", number: 377)))
        keepAll()
        if let sha = model.status?.commits.first?.sha {
            store.reveal(.commit(sha, model: model))
            await settle()
            keepAll()
        }
        for child in ["b4", "c2"] { store.reveal(.agent(child)) }
        model.open(model.workingDocument("README.md"))
        keepAll()
        await settle()
        print("document tabs \(model.tabs.count): \(model.tabs.map { $0.document.path.isEmpty ? ($0.document.issue != nil ? "issue" : "pr") : $0.document.path }.joined(separator: ", "))")
        save(".tabs.png")
        guard let agent = model.tabs.first(where: { $0.document.agent == "b4" }) else { return print("document tabs FAIL no agent tab") }

        if UserDefaults.standard.bool(forKey: "snapshotPerf") { await measurePerformance(window: window, store: store, requestedSteps: ["tabs"]) }
        model.showTab(agent.id)
        try? await Task.sleep(for: .seconds(4))
        print("document tabs select agent \(model.selectedTabID == agent.id ? "PASS" : "FAIL"), side conversation \(store.sideConversationModels.count)")
        save(".agent.png")
        let first = model.tabs[0].id
        model.moveTab(first, to: model.tabs.count - 1)
        print("document tabs move \(model.tabs.last?.id == first ? "PASS" : "FAIL")")
        let before = model.selectedTabID
        model.cycleTab(by: 1)
        model.cycleTab(by: -1)
        print("document tabs cycle \(model.selectedTabID == before ? "PASS" : "FAIL")")
        store.closeDiff(tab: agent.id)
        print("document tabs close agent \(model.tabs.contains { $0.id == agent.id } ? "FAIL" : "PASS"), side conversation \(store.sideConversationModels.count)")
        model.showTab(model.tabs[1].id)
        print("document tabs final \(tabSummary(of: model))")
        UserDefaults.standard.synchronize()
    }
}
#endif
