import AppKit
import BerthCore
import UserNotifications

enum NeedsYouAlerts {
    static let notifiesKey = "notifiesWhenSessionNeedsYou"
    private static let logsInsteadOfPosting = Snapshot.output != nil
    private static var authorization: Task<Bool, Never>?
    private static let settleTime = Duration.seconds(3)
    private static var busy: Set<String>?
    private static var projectQuestions: [UUID: [String]] = [:]
    private static var askedThisTurn: Set<String> = []

    static func update(entered: [LiveSession], live: [LiveSession], inBerth: Set<String>, needsYouCount: Int, store: Store) {
        let badge = needsYouCount == 0 ? nil : "\(needsYouCount)"
        if let tile = NSApp?.dockTile, tile.badgeLabel != badge { tile.badgeLabel = badge }
        if logsInsteadOfPosting { print("badge: \(NSApp.dockTile.badgeLabel ?? "nil")") }
        store.remote.push.syncActivities()
        let turns = NeedsYou.finished(previousBusy: busy, live: live, inBerth: inBerth)
        busy = turns.busy
        for session in entered { alert(.needsYou, for: session, store: store) }

        var asked: [(project: UUID, question: String)] = []
        for project in store.localProjectsEnabled ? store.listedProjects : [] {
            let questions = openQuestions(of: project, store: store)
            let known = projectQuestions.updateValue(questions, forKey: project.id)
            guard let known, let question = questions.first(where: { !known.contains($0) }) else { continue }

            asked.append((project.id, question))
        }
        guard !turns.finished.isEmpty || !asked.isEmpty else { return }

        Task {
            // A reply reaches the session's summary a little after its live status changes.
            try? await Task.sleep(for: settleTime)
            let projects = store.localProjectsEnabled ? store.listedProjects : []
            for (id, question) in asked {
                guard let project = projects.first(where: { $0.id == id }), openQuestions(of: project, store: store).contains(question) else { continue }

                if let session = project.sessionID { askedThisTurn.insert(session) }
                alert(question, in: project, store: store)
            }
            for finished in turns.finished {
                let session = store.liveBySession[finished.sessionId] ?? finished
                guard askedThisTurn.remove(session.sessionId) == nil, session.status != "busy", session.status != "waiting", session.turnError == nil else { continue }

                alert(session.question == nil ? .finished : .question, for: session, store: store)
            }
        }
    }

    /// What the orchestrator put on the project's list, without what its own session alerts about.
    private static func openQuestions(of project: ListedProject, store: Store) -> [String] {
        let live = project.sessionID.flatMap { store.liveBySession[$0] }
        return store.questions(of: project).filter { ![live?.turnError, live?.waitingFor, live?.question].contains($0) }
    }

    private static func isShown(_ sessionID: String, store: Store) -> Bool {
        NSApp?.isActive == true && store.tabs.contains { BrowserModel.key(of: $0) == sessionID && ($0.id == store.selectedTabID && store.selectedProject == nil || store.separateWindows[$0.id] != nil) }
    }

    private static func alert(_ alert: PushAlert, for session: LiveSession, store: Store) {
        guard !isShown(session.sessionId, store: store) else { return }

        let summary = store.sessionsByID[session.sessionId]
        let project = URL(filePath: summary?.checkout ?? session.cwd).lastPathComponent
        let harness = (store.tab(forSession: session.sessionId)?.agent ?? summary?.agent ?? .claude).harness
        if harness.supports(.remote), !MachinePath.isElsewhere(session.cwd) { store.remote.push.notify(alert, sessionID: session.sessionId, title: summary?.title ?? project) }
        guard alert != .finished else { return }

        let content = UNMutableNotificationContent()
        content.title = summary?.title ?? project
        content.subtitle = summary == nil ? alert.body : "\(alert.body) in \(project)"
        content.body = session.waitingFor.map { LiveLine.request($0) } ?? session.needsYouReason ?? ""
        content.userInfo = ["sessionID": session.sessionId]
        notify(content, id: session.sessionId)
    }

    private static func alert(_ question: String, in project: ListedProject, store: Store) {
        guard NSApp?.isActive != true || store.selectedProject != project.id else { return }

        if case let .here(here) = project, here.agent.harness.supports(.remote), let session = here.sessions.last {
            store.remote.push.notify(.question, sessionID: session, title: here.name)
        }
        let content = UNMutableNotificationContent()
        content.title = project.name
        content.subtitle = PushAlert.question.body
        content.body = question
        content.userInfo = ["projectID": project.id.uuidString]
        notify(content, id: project.id.uuidString)
    }

    private static func notify(_ content: UNMutableNotificationContent, id: String) {
        guard !BerthServer.isThisProcess, UserDefaults.standard.object(forKey: notifiesKey) == nil || UserDefaults.standard.bool(forKey: notifiesKey) else { return }

        content.body = String(content.body.prefix(200))
        if logsInsteadOfPosting { return print("would notify \(id): \(content.title) | \(content.subtitle) | \(content.body)") }

        post(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    static func post(_ request: UNNotificationRequest) {
        let authorization = authorization ?? Task { await (try? UNUserNotificationCenter.current().requestAuthorization(options: [.alert])) ?? false }
        Self.authorization = authorization
        Task {
            guard await authorization.value else { return }

            try? await UNUserNotificationCenter.current().add(request)
        }
    }
}

extension AppDelegate: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_: UNUserNotificationCenter, willPresent _: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }

    nonisolated func userNotificationCenter(_: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let userInfo = response.notification.request.content.userInfo
        await show(session: userInfo["sessionID"] as? String, project: (userInfo["projectID"] as? String).flatMap(UUID.init(uuidString:)))
    }

    private func show(session: String?, project: UUID?) async {
        guard session != nil || project != nil else { return }

        NSApp.activate()
        NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }?.makeKeyAndOrderFront(nil)
        await store.waitForScan()
        if let session { store.reveal(.session(session)) } else if let project { store.select(project: project) }
    }
}
