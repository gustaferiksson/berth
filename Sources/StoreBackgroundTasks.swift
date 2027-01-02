import BerthCore
import Foundation
import Observation

enum SubagentStopMode: Equatable {
    case subagent, monitor, turn
}

extension SubagentStopMode {
    var title: String {
        if self == .subagent { return "Stop Subagent" }
        return self == .monitor ? "Stop Monitor" : "Stop Turn"
    }
}

struct BackgroundTaskSource: Equatable {
    let tabID: Tab.ID
    let reader: SessionReader
}

@Observable
final class BackgroundTaskModel {
    private(set) var source: BackgroundTaskSource?
    private(set) var tasks: [SessionBackgroundTask] = []
    var stoppedIDs: Set<String> = []
    @ObservationIgnored private(set) var isObserving = false
    @ObservationIgnored private var activity = TranscriptActivity(keepsTaskHistory: true)

    func observe(_ source: BackgroundTaskSource, store: Store) async {
        if self.source != source {
            self.source = source
            tasks = []
            activity = TranscriptActivity(keepsTaskHistory: true)
        }
        isObserving = true
        defer { isObserving = false }
        // swiftlint:disable:next polling_loop - a background shell exiting writes nothing to watch; this runs only while tasks are on screen
        while !Task.isCancelled {
            let read = await source.reader.tasks(live: store.liveBySession[source.reader.sessionID], after: activity)
            guard !Task.isCancelled else { return }

            if let read {
                activity = read.activity
                if tasks != read.tasks { tasks = read.tasks }
            }
            try? await Task.sleep(for: .seconds(1))
        }
    }
}

extension Store {
    var backgroundTaskSource: BackgroundTaskSource? {
        guard !isHarborShown, let tab = sessionTab, let sessionID = tab.sessionID else { return nil }

        #if DEBUG
        if let fixture = backgroundTaskFixture, fixture.tabID == tab.id { return fixture }
        #endif

        return reader(ofSession: sessionID, agent: tab.agent).map { BackgroundTaskSource(tabID: tab.id, reader: $0) }
    }

    var backgroundTasks: [SessionBackgroundTask] {
        guard let tab = sessionTab else { return [] }

        let source = backgroundTaskSource
        let history = (source != nil && backgroundTaskModel.source == source ? backgroundTaskModel.tasks : []).map { task in
            guard task.status == .running, backgroundTaskModel.stoppedIDs.contains(task.id) else { return task }

            var stopped = task
            stopped.status = .stopped
            return stopped
        }
        let live = (conversationModels[tab.id]?.tasks ?? []).filter { task in
            !history.contains { $0.id == task.id || $0.toolUseID == task.id }
        }.map(SessionBackgroundTask.init)
        return history + live + runningTerminalTasks(of: tab.id) + finishedTerminalTasks[tab.id, default: []]
    }

    var tasksForPane: [SessionBackgroundTask] {
        guard let parent = sessionTab?.id else { return [] }

        return backgroundTasks + delegateStates.compactMap { id, state in
            guard state.parentTab == parent else { return nil }

            return SessionBackgroundTask(id: id.uuidString, kind: .agent, title: state.title, started: state.startedAt, status: state.status.isRunning ? .running : .finished)
        }
    }

    func taskDelegate(for task: SessionBackgroundTask) -> (id: Tab.ID, state: DelegateState)? {
        guard task.kind == .agent, let id = UUID(uuidString: task.id),
              let state = delegateStates[id], state.parentTab == sessionTab?.id else { return nil }

        return (id, state)
    }

    func runningTerminalTasks(of sessionTabID: Tab.ID) -> [SessionBackgroundTask] {
        tabs.compactMap { owned in
            guard owned.parentTabID == sessionTabID, let title = owned.taskTitle else { return nil }

            return SessionBackgroundTask(id: owned.id.uuidString, kind: .terminal, title: title, started: owned.opened)
        }
    }

    func canStop(_ task: SessionBackgroundTask) -> Bool {
        guard let sessionID = sessionTab?.sessionID else { return false }

        return canStop(task, in: sessionID)
    }

    func canStop(_ task: SessionBackgroundTask, in sessionID: String) -> Bool {
        task.kind == .shell && task.status == .running && task.outputFile != nil && liveBySession[sessionID] != nil
    }

    func stopBackgroundTask(_ id: String) {
        let matches = backgroundTasks.filter { $0.id == id || $0.toolUseID == id }
        guard let task = matches.first(where: { $0.outputFile != nil }) ?? matches.first, let sessionID = sessionTab?.sessionID else { return }

        Task { await stopShell(task, in: sessionID) }
    }

    @discardableResult
    func stopShell(_ task: SessionBackgroundTask, in sessionID: String) async -> Bool {
        guard canStop(task, in: sessionID), let output = task.outputFile, let live = liveBySession[sessionID],
              let reader = reader(ofSession: sessionID, agent: sessionsByID[sessionID]?.agent ?? .claude)
        else { return false }

        let stopped = await reader.stopTask(writing: output, live: live)
        if stopped { backgroundTaskModel.stoppedIDs.insert(task.id) }
        return stopped
    }

    func backgroundTasks(ofSession sessionID: String) async -> [SessionBackgroundTask] {
        let tab = tab(forSession: sessionID)
        let terminalTasks = tab.map { runningTerminalTasks(of: $0.id) } ?? []
        let agent = tab?.agent ?? sessionsByID[sessionID]?.agent ?? .claude
        let index = sessionIndex(for: agent)
        guard let url = index.url(ofSession: sessionID) else { return terminalTasks }

        if let read = agent.harness.readTasks {
            let root = index.root
            let tasks = await Task.detached { read(root, url) }.value
            return terminalTasks + tasks.map(SessionBackgroundTask.init)
        }
        if sessionTab?.sessionID == sessionID, backgroundTaskModel.isObserving, backgroundTaskModel.source == backgroundTaskSource { return backgroundTasks }

        let live = liveBySession[sessionID]
        let claudePID = live?.pid
        let tasks = await Task.detached {
            var activity = TranscriptActivity(keepsTaskHistory: true)
            activity.read(url)
            return activity.backgroundTasks(of: live, in: url, isProcessGone: { output in claudePID.map { ProcessAncestry.isOutputGone(output, under: $0) } ?? false })
        }.value
        return terminalTasks + tasks
    }

    func backgroundTask(matching id: String) -> SessionBackgroundTask? {
        backgroundTasks.first { $0.id == id || $0.toolUseID == id }
    }

    func subagentStop(for task: SessionBackgroundTask) -> SubagentStopMode? {
        guard let sessionID = sessionTab?.sessionID else { return nil }

        return subagentStop(for: task, in: sessionID, among: backgroundTasks)
    }

    func subagentStop(for task: SessionBackgroundTask, in sessionID: String, among tasks: [SessionBackgroundTask]) -> SubagentStopMode? {
        guard task.kind == .agent || task.kind == .monitor, task.status == .running, tab(forSession: sessionID) != nil,
              let live = liveBySession[sessionID], live.status != "waiting" else { return nil }

        let canDrive = SubagentStop.isSupported(version: live.version) && SubagentStop.keys(stopping: task, among: tasks) != nil
        if canDrive, live.status == "idle" { return task.kind == .monitor ? .monitor : .subagent }
        guard task.kind == .agent else { return nil }

        return live.status == "busy" && (task.runsInForeground || !canDrive) ? .turn : nil
    }

    func stopSubagent(_ task: SessionBackgroundTask) {
        switch subagentStop(for: task) {
        case .subagent, .monitor:
            guard let sessionID = sessionTab?.sessionID else { return }

            Task {
                let outcome = await stopSubagentThroughTasksDialog(task, in: sessionID, among: backgroundTasks) { [self] in backgroundTask(matching: task.id)?.status != .running }
                if case let .refused(message) = outcome { subagentStopFailure = message }
            }

        case .turn:
            confirmingTurnStop = task

        case nil:
            break
        }
    }

    func stopTurn() {
        confirmingTurnStop = nil
        guard let sessionID = sessionTab?.sessionID, case let .refused(message) = interrupt(sessionID) else { return }

        subagentStopFailure = message
    }

    func selectedBackgroundTask(in tasks: [SessionBackgroundTask]) -> SessionBackgroundTask? {
        let selected = sessionTab.flatMap { selectedBackgroundTaskIDs[$0.id] }
        if let selected, let task = tasks.first(where: { selected == $0.id || selected == $0.toolUseID }) { return task }
        guard sessionProject == nil else { return nil }

        let groups = BackgroundTaskGroups(tasks)
        return groups.running.first ?? groups.finished.first
    }

    var sessionProject: ListedProject? {
        localProjectsEnabled ? sessionTab.flatMap(project(ofTab:)) : nil
    }

    var showsPaneColumn: Bool {
        guard let shownPane, sessionProject != nil else { return shownPane != nil }

        return switch shownPane {
        case .tasks: selectedBackgroundTask(in: tasksForPane) != nil
        case .changes: primaryReviewModel?.changes != nil || reviewModel?.selectedDocument != nil
        default: true
        }
    }

    var projectsWithFirstTask: [UUID: Tab.ID] {
        guard localProjectsEnabled else { return [:] }

        let projects = listedProjects.filter { !projectsWithShownTasks.contains($0.id) && !tasks(of: $0).isEmpty }
        return Dictionary(uniqueKeysWithValues: projects.compactMap { project in tab(of: project).map { (project.id, $0.id) } })
    }

    func showFirstTasks() {
        let tabs = projectsWithFirstTask
        guard !tabs.isEmpty else { return }

        projectsWithShownTasks.formUnion(tabs.keys)
        for tab in tabs.values where sessionPanes[tab] == nil { sessionPanes[tab] = .tasks }
    }

    func showTasksPane(selecting taskID: String? = nil) {
        guard let session = sessionTab else { return }

        let selected = taskID ?? selectedBackgroundTask(in: tasksForPane)?.id
        launcherMode = nil
        isHarborShown = false
        leaveTerminalPane(of: session)
        selectedBackgroundTaskIDs[session.id] = selected
        sessionPanes[session.id] = .tasks
    }
}
