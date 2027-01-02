@testable import BerthCore
import Foundation
import Testing

struct FolderProjectTests {
    private func project() throws -> FolderProject {
        var project = FolderProject(folder: "/repos/shop", agent: .claude)
        try project.updateTask(ControlProjectTask(key: "api", status: "doing", title: "Update billing API", pullRequests: ["https://github.com/acme/billing/pull/42"]))
        try project.setQuestions(["Deploy today?"])
        return project
    }

    @Test func projectsSavedByVersion483StillDecode() throws {
        let saved = #"[{"id":"6F1C2B52-6C0F-4B5E-9E0B-1D7C1B0A4E11","folder":"/repos/shop","agent":"codex","tabID":"0B8C9D52-2C7E-4C55-8E37-9F2A7B1C3D44","sessions":["first","second"]},{"id":"A3D5E1F0-7B7A-4B0D-8C7B-5E2F1A9C6B22","folder":"/repos/studio","agent":"claude","sessions":[]}]"#
        let projects = try JSONDecoder().decode([FolderProject].self, from: Data(saved.utf8))

        #expect(projects.map(\.id.uuidString) == ["6F1C2B52-6C0F-4B5E-9E0B-1D7C1B0A4E11", "A3D5E1F0-7B7A-4B0D-8C7B-5E2F1A9C6B22"])
        #expect(projects.map(\.folder) == ["/repos/shop", "/repos/studio"])
        #expect(projects.map(\.agent) == [.codex, .claude])
        #expect(projects.map(\.tabID?.uuidString) == ["0B8C9D52-2C7E-4C55-8E37-9F2A7B1C3D44", nil])
        #expect(projects.map(\.sessions) == [["first", "second"], []])
        #expect(projects.allSatisfy { $0.tasks.isEmpty && $0.decisions.isEmpty })
    }

    @Test func tasksAndQuestionsSurviveARelaunch() throws {
        let project = try project()
        let restored = try JSONDecoder().decode(FolderProject.self, from: JSONEncoder().encode(project))

        #expect(restored == project)
        #expect(restored.tasks.map(\.id) == ["api"])
        #expect(restored.decisions == ["Deploy today?"])
    }

    @Test func omittedFieldsKeepTheirValue() throws {
        var project = try project()
        try project.updateTask(ControlProjectTask(key: "web", status: "todo", title: "Verify export"))
        try project.updateTask(ControlProjectTask(key: "api", status: "done"))
        try project.updateTask(ControlProjectTask(key: "web", title: "Verify web export"))

        #expect(project.tasks.map(\.id) == ["api", "web"])
        #expect(project.tasks.map(\.state) == [.done, .todo])
        #expect(project.tasks.map(\.title) == ["Update billing API", "Verify web export"])
        #expect(project.tasks.map { $0.pullRequests?.map(\.number) } == [[42], nil])
    }

    @Test func pullRequestsAddUpWithoutDuplicates() throws {
        var project = try project()
        try project.updateTask(ControlProjectTask(key: "api", pullRequests: [
            "https://www.github.com/Acme/Billing/pull/42?w=1",
            "https://github.com/acme/web/pull/7#discussion",
            "https://github.com/acme/web/pull/7",
        ]))

        #expect(project.tasks.first?.pullRequests?.map(\.url.absoluteString) == ["https://github.com/acme/billing/pull/42", "https://github.com/acme/web/pull/7"])
    }

    private static let refusedUpdates = [
        (ControlProjectTask(key: "", status: "todo", title: "x"), "key"),
        (ControlProjectTask(key: "billing api", status: "todo", title: "x"), "key"),
        (ControlProjectTask(key: String(repeating: "k", count: 65), status: "todo", title: "x"), "key"),
        (ControlProjectTask(key: "web", title: "No status"), "status"),
        (ControlProjectTask(key: "web", status: "started", title: "x"), "todo, doing, blocked or done"),
        (ControlProjectTask(key: "api", status: "Done"), "todo, doing, blocked or done"),
        (ControlProjectTask(key: "web", status: "todo"), "title"),
        (ControlProjectTask(key: "api", title: " \n"), "title"),
        (ControlProjectTask(key: "api", title: String(repeating: "t", count: 301)), "300"),
        (ControlProjectTask(key: "api", status: "done", pullRequests: ["https://github.com/acme/web/pull/7", "https://github.com/acme/web/issues/8"]), "https://github.com/acme/web/issues/8"),
        (ControlProjectTask(key: "api", pullRequests: ["#42"]), "#42"),
    ]

    @Test(arguments: refusedUpdates) func refusedUpdatesSayWhatToFixAndStoreNothing(update: ControlProjectTask, hint: String) throws {
        let before = try project()
        var project = before
        let refusal = #expect(throws: ProjectRefusal.self) { try project.updateTask(update) }

        #expect(refusal?.message.contains(hint) == true)
        #expect(project == before)
    }

    @Test func limitsAreInclusive() throws {
        var project = try project()
        try project.updateTask(ControlProjectTask(key: String(repeating: "k", count: 64), status: "blocked", title: String(repeating: "t", count: 300)))
        try project.setQuestions([String(repeating: "q", count: 1000)])

        #expect(project.tasks.count == 2)
        #expect(project.decisions.first?.count == 1000)
    }

    @Test func questionsReplaceTheListAndAnEmptyListClearsIt() throws {
        var project = try project()
        try project.setQuestions(["Keep the old endpoint?", "Who reviews?"])
        #expect(project.decisions == ["Keep the old endpoint?", "Who reviews?"])

        for refused in [["Fine?", String(repeating: "q", count: 1001)], ["Fine?", "  "]] {
            #expect(throws: ProjectRefusal.self) { try project.setQuestions(refused) }
        }
        #expect(project.decisions == ["Keep the old endpoint?", "Who reviews?"])

        try project.setQuestions([])
        #expect(project.decisions.isEmpty)
    }

    @Test func theOrchestratorHearsOnceAboutEachPullRequestResult() throws {
        let sent = Date(timeIntervalSince1970: 1000)
        var project = try project()
        func news(_ state: PullRequestState, _ checks: PullRequestChecks.State?, _ head: String) -> [String] {
            let news = project.pullRequestNews { _ in (state, checks, head) }
            project.markSent(news, at: sent)
            let arrived = RemoteEntry(id: "1", kind: .toolResult, text: "acme/billing#42 \(news.first?.event ?? "")", name: "notice", command: "pull-request", date: sent + 1)
            #expect(project.pullRequestNews(receivedIn: [arrived]) { _ in (state, checks, head) }.isEmpty)
            return news.map(\.event)
        }

        #expect(news(.open, .running, "a").isEmpty)
        #expect(news(.open, .failed, "a") == ["checks failed"])
        #expect(news(.open, .failed, "a").isEmpty)
        #expect(news(.open, .failed, "b") == ["checks failed"])
        #expect(news(.open, .passed, "c") == ["checks passed"])
        #expect(news(.merged, .passed, "c") == ["merged"])
        #expect(news(.merged, .passed, "c").isEmpty)
        #expect(try JSONDecoder().decode(FolderProject.self, from: JSONEncoder().encode(project)) == project)

        try project.updateTask(ControlProjectTask(key: "api", pullRequests: ["https://github.com/acme/billing/pull/43"]))
        #expect(news(.merged, .passed, "c").isEmpty)

        try project.updateTask(ControlProjectTask(key: "api", status: "done", pullRequests: ["https://github.com/acme/billing/pull/44"]))
        #expect(news(.open, .failed, "d").isEmpty)
    }

    @Test func newsCountsAsToldOnlyOnceTheTranscriptShowsIt() throws {
        let sent = Date(timeIntervalSince1970: 1000)
        let status = { (_: PullRequestLink) in (state: PullRequestState.open, checks: PullRequestChecks.State?.some(.failed), head: String?.some("a")) }
        func entry(_ text: String, at date: Date) -> RemoteEntry { RemoteEntry(id: "1", kind: .toolResult, text: text, name: "notice", command: "pull-request", date: date) }
        var project = try project()

        let news = project.pullRequestNews(status)
        #expect(news.map(\.event) == ["checks failed"])
        #expect(news.allSatisfy { !project.hasSent($0) })

        project.markSent(news, at: sent)
        project = try JSONDecoder().decode(FolderProject.self, from: JSONEncoder().encode(project))
        #expect(project.pullRequestNews { _ in nil }.isEmpty)
        #expect(project.pullRequestNews(receivedIn: [entry("acme/billing#42 checks failed", at: sent - 1), entry("bigacme/billing#42 checks failed", at: sent + 1)], status) == news)
        #expect(news.allSatisfy { project.hasSent($0) && !project.hasSent($0, since: sent + 1) })

        #expect(project.pullRequestNews(receivedIn: [entry("acme/web#7 merged, acme/billing#42 checks failed", at: sent + 1)], status).isEmpty)
        #expect(project.pullRequestNews(status).isEmpty)
    }

    @Test(arguments: Agent.allCases) func instructionsFitInsideTheAntigravityHooksJSON(agent: Agent) {
        #expect(!FolderProject(folder: "/repos/shop", agent: agent).instructions.contains { "\"\\\n\r\t".contains($0) })
    }
}
