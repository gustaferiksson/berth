import AppKit
import BerthCore
import BerthUI
import GhosttyTerminal
import SwiftUI

struct BackgroundTaskSidebar: View {
    let store: Store
    @Environment(\.ghosttyTheme) private var theme
    @State private var showsRunning = true
    @State private var showsFinished = true

    var body: some View {
        let tasks = store.tasksForPane
        let groups = BackgroundTaskGroups(tasks)
        let project = store.sessionProject
        let selection = Binding(get: { store.selectedBackgroundTask(in: tasks)?.id }, set: { id in
            if let tab = store.sessionTab, id != nil || project != nil { store.selectedBackgroundTaskIDs[tab.id] = id }
        })
        List(selection: selection) {
            if let project {
                ProjectTaskSections(questions: store.questions(of: project), tasks: store.tasks(of: project))
            }
            if !groups.running.isEmpty {
                SidebarSection(title: "Running", help: "Show or hide running tasks", count: groups.running.count, isExpanded: $showsRunning) {
                    rows(groups.running, selected: selection.wrappedValue)
                }
            }
            if !groups.finished.isEmpty {
                SidebarSection(title: "Finished", help: "Show or hide finished tasks", count: groups.finished.count, isExpanded: $showsFinished) {
                    rows(groups.finished, selected: selection.wrappedValue)
                }
            }
        }
        .listStyle(.sidebar)
        .overlay {
            if let project, tasks.isEmpty, store.tasks(of: project).isEmpty, store.questions(of: project).isEmpty {
                ContentUnavailableView("No Tasks", systemImage: AppAction.showTasksPane.symbol, description: Text("The work in \(project.name) appears here."))
            }
        }
        .accessibilityLabel(project == nil ? "Background Tasks" : "Tasks")
    }

    private func rows(_ tasks: [SessionBackgroundTask], selected: String?) -> some View {
        ForEach(tasks) { task in
            BackgroundTaskRow(store: store, task: task, isSelected: task.id == selected)
                .listRowSeparator(.hidden)
                .tag(task.id)
        }
    }
}

private struct ProjectTaskSections: View {
    let questions: [String]
    let tasks: [ProjectTask]
    @Environment(\.ghosttyTheme) private var theme
    @State private var showsQuestions = true
    @State private var showsOpen = true
    @State private var showsCompleted = false

    var body: some View {
        let open = tasks.filter { $0.state != .done }
        let completed = tasks.filter { $0.state == .done }
        if !questions.isEmpty {
            SidebarSection(title: "Needs You", help: "Show or hide open questions", count: questions.count, tint: theme.needsYou, isExpanded: $showsQuestions) {
                ForEach(questions, id: \.self) { question in
                    HStack(alignment: .top, spacing: 9) {
                        TaskTile(symbol: "questionmark", tint: theme.needsYou)
                        Text(verbatim: question)
                            .font(.subheadline)
                            .foregroundStyle(theme.foreground)
                            .lineLimit(nil)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                            .frame(minHeight: 25)
                    }
                    .padding(.vertical, 5)
                    .listRowSeparator(.hidden)
                    .selectionDisabled()
                }
            }
        }
        if !open.isEmpty {
            SidebarSection(title: "Tasks", help: "Show or hide open tasks", count: open.count, isExpanded: $showsOpen) { rows(open) }
        }
        if !completed.isEmpty {
            SidebarSection(title: "Completed", help: "Show or hide completed tasks", count: completed.count, isExpanded: $showsCompleted) { rows(completed) }
        }
    }

    private func rows(_ tasks: [ProjectTask]) -> some View {
        ForEach(tasks) { task in
            ProjectTaskRow(task: task)
                .listRowSeparator(.hidden)
                .selectionDisabled()
        }
    }
}

private struct ProjectTaskRow: View {
    let task: ProjectTask
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        let (symbol, status, tint): (String, String, Color) = switch task.state {
        case .todo: ("circle", "To Do", .secondary)
        case .doing: ("circle.dotted", "In Progress", theme.working)
        case .blocked: ("pause", "Blocked", theme.needsYou)
        case .done: ("checkmark", "Completed", .secondary)
        }
        HStack(alignment: .top, spacing: 9) {
            TaskTile(symbol: symbol, tint: tint)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: task.title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(theme.foreground)
                    .lineLimit(3)
                Text(status)
                    .font(.caption)
                    .foregroundStyle(theme.secondary)
                ForEach(task.pullRequests ?? [], id: \.url) { ProjectPullRequestRow(pullRequest: $0) }
            }
        }
        .padding(.vertical, 5)
    }
}

private struct ProjectPullRequestRow: View {
    let pullRequest: RemotePullRequest
    @Environment(Store.self) private var store

    var body: some View {
        if let link = PullRequestLink.parse(pullRequest.url.absoluteString) {
            let reported = PullRequestState(rawValue: pullRequest.state).map { state in
                PullRequest(number: link.number, url: pullRequest.url, title: "", state: state, checks: pullRequest.checks.flatMap(PullRequestChecks.State.init(rawValue:)))
            }
            HStack(spacing: 6) {
                if let known = store.linkedPullRequests[link] ?? reported {
                    PullRequestTag(pullRequest: known)
                } else {
                    Button("#\(String(link.number))") { store.reveal(.pullRequest(link)) }
                        .buttonStyle(.plain)
                        .font(.caption.monospaced())
                }
                Text(link.repository.split(separator: "/").last ?? "")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

private struct TaskTile: View {
    let symbol: String
    var tint = Color.secondary

    var body: some View {
        Image(systemName: symbol)
            .font(.callout.weight(.medium))
            .foregroundStyle(tint)
            .frame(width: 25, height: 25)
            .background(.primary.opacity(0.07), in: .rect(cornerRadius: 6))
            .accessibilityHidden(true)
    }
}

private struct BackgroundTaskRow: View {
    let store: Store
    let task: SessionBackgroundTask
    let isSelected: Bool

    @Environment(\.ghosttyTheme) private var theme
    @State private var isHovering = false

    var body: some View {
        let isShell = task.kind == .shell && task.status == .running
        let delegate = store.taskDelegate(for: task)
        let canStop = isShell && store.canStop(task)
        let stop: (title: String, perform: () -> Void)? = if let delegate, task.status == .running {
            ("Stop Delegate", { store.stopDelegate(delegate.id) })
        } else if delegate == nil, let mode = store.subagentStop(for: task) {
            (mode.title, { store.stopSubagent(task) })
        } else {
            nil
        }
        let showsStop = isShell && canStop && (isHovering || isSelected)
        HStack(spacing: 9) {
            TaskTile(symbol: task.symbol)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: task.title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(theme.foreground)
                    .lineLimit(2)
                TaskStatusLine(task: task, delegate: delegate?.state)
            }
            Spacer(minLength: 4)
            if delegate?.state.status == .waiting {
                Text("Waiting")
                    .font(.caption)
                    .foregroundStyle(theme.needsYou)
                    .fixedSize()
            } else if task.status == .running {
                ZStack {
                    if isShell, canStop {
                        Button("Stop Shell", systemImage: "stop.fill") { store.stopBackgroundTask(task.id) }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .help("Stop Shell")
                            .opacity(showsStop ? 1 : 0)
                            .allowsHitTesting(showsStop)
                            .accessibilityHidden(!showsStop)
                    }
                    TaskWorkingIndicator()
                        .opacity(showsStop ? 0 : 1)
                }
            }
            if let stop {
                Button(stop.title, systemImage: "stop.fill", action: stop.perform)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help(stop.title)
            }
        }
        .padding(.vertical, 5)
        .onHover { isHovering = $0 }
        .accessibilityElement(children: isShell || stop != nil ? .contain : .combine)
        .contextMenu {
            if canStop { Button("Stop Shell", systemImage: "stop.fill") { store.stopBackgroundTask(task.id) } }
            if let stop { Button(stop.title, systemImage: "stop.fill", action: stop.perform) }
        }
    }
}

struct BackgroundTaskPane: View {
    let store: Store
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        Group {
            if let task = store.selectedBackgroundTask(in: store.tasksForPane) {
                BackgroundTaskDetail(store: store, task: task)
                    .id(task.id)
            } else {
                ContentUnavailableView("No Background Tasks", systemImage: AppAction.showTasksPane.symbol, description: Text("Agents, shells and terminals working in the background for this session appear here."))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(theme.foreground)
        .background(theme.background ?? Color(nsColor: .textBackgroundColor))
        .overlay { CardBorder() }
    }
}

private struct BackgroundTaskDetail: View {
    let store: Store
    let task: SessionBackgroundTask
    @Environment(\.ghosttyTheme) private var theme
    @State private var fileOutput: String?
    @State private var agent: ConversationSubagentModel?
    @State private var showsTranscript = false

    private var delegate: (id: Tab.ID, state: DelegateState)? { store.taskDelegate(for: task) }

    private var terminalID: Tab.ID? {
        guard task.kind == .terminal, task.status == .running, let id = UUID(uuidString: task.id), let parent = store.sessionTab?.id,
              store.tabs.contains(where: { $0.id == id && $0.parentTabID == parent }) else { return nil }

        return id
    }

    private var output: String {
        if let fileOutput, !fileOutput.isEmpty { return fileOutput }
        if task.kind != .agent { return task.result ?? "" }

        let replies = agent?.turns.flatMap(\.parts).compactMap { part -> String? in
            if case let .reply(entry) = part { return entry.text }
            return nil
        }.joined(separator: "\n\n")
        let prompt = task.prompt ?? agent?.turns.first?.prompt?.text
        return [prompt, replies.flatMap { $0.isEmpty ? nil : $0 } ?? task.result]
            .compactMap(\.self)
            .joined(separator: "\n\n")
    }

    var body: some View {
        let output = output
        VStack(spacing: 0) {
            header(output: output)
            Hairline(axis: .horizontal)
            Group {
                if let delegate {
                    let tab = store.tabs.first { $0.id == delegate.id }
                    if let tab, let session = tab.sessionID {
                        ChildAgentTabView(sessionID: session)
                            .id(session)
                            .task {
                                guard store.isConversationEnabled, tab.agent.harness.supports(.conversation) else { return }

                                store.startSideConversation(for: tab)
                            }
                            .onDisappear { store.pruneSideConversations() }
                    } else {
                        let waiting = tab != nil && delegate.state.status.isRunning
                        ContentUnavailableView(
                            waiting ? "Waiting for Session" : "Session Unavailable",
                            systemImage: task.symbol,
                            description: (delegate.state.pendingQuestion ?? delegate.state.latestReply).map { Text(verbatim: $0) }
                        )
                        .textSelection(.enabled)
                    }
                } else if showsTranscript, let agent {
                    ConversationSubagentTranscript(model: agent, isFinished: task.status != .running)
                        .conversationTypography()
                        .environment(\.conversationFolder, store.sessionTab?.folder ?? "")
                } else if task.kind == .terminal {
                    ContentUnavailableView(
                        terminalID == nil ? "Terminal Closed" : "Output in Terminal",
                        systemImage: task.symbol,
                        description: terminalID == nil ? nil : Text("Open this terminal to see its live output.")
                    )
                } else if output.isEmpty {
                    ContentUnavailableView(task.status == .running ? "Waiting for Output" : "No Output Available", systemImage: "text.alignleft")
                } else {
                    ScrollView {
                        Text(verbatim: output)
                            .font(Font(theme.font))
                            .lineSpacing(3)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 14)
                    }
                    .modifier(FollowsLatestOutput())
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: task) { if delegate == nil { await loadOutput() } }
        .onDisappear { agent?.stop() }
    }

    private func header(output: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: task.symbol)
                .foregroundStyle(theme.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: task.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .help(task.title)
                TaskStatusLine(task: task, delegate: delegate?.state, showsRunningLabel: true)
            }
            Spacer(minLength: 4)
            if let delegate {
                action("Open Session", symbol: "arrow.up.right") { store.openDelegate(delegate.id) }
                    .disabled(!store.tabs.contains { $0.id == delegate.id })
            } else {
                if let terminalID {
                    action("Stop Terminal", symbol: "stop.fill") { store.close(terminalID, stopsTask: true) }
                    action("Open Terminal", symbol: "arrow.up.right") { store.activate(.tab(terminalID)) }
                }
                if store.canStop(task) {
                    action("Stop Shell", symbol: "stop.fill") { store.stopBackgroundTask(task.id) }
                }
                if let stop = store.subagentStop(for: task) {
                    action(stop.title, symbol: "stop.fill") { store.stopSubagent(task) }
                }
                if agent != nil {
                    action(showsTranscript ? "Show Text Output" : "Open Transcript", symbol: showsTranscript ? "text.alignleft" : "doc.text") {
                        showsTranscript.toggle()
                    }
                }
                if let terminalID, let terminal = store.tabs.first(where: { $0.id == terminalID })?.terminal {
                    action("Copy Output", symbol: "document.on.document") {
                        guard terminal.performBindingAction("select_all") else { return }

                        terminal.performBindingAction("copy_to_clipboard")
                        terminal.performBindingAction("clear_selection")
                    }
                } else if task.kind != .terminal {
                    action("Copy Output", symbol: "document.on.document") { copyToPasteboard(output) }
                        .disabled(output.isEmpty)
                }
            }
            if store.sessionProject != nil {
                action("Close", symbol: "xmark") {
                    if let tab = store.sessionTab { store.selectedBackgroundTaskIDs[tab.id] = nil }
                }
            }
        }
        .font(.caption)
        .padding(.horizontal, 12)
        .frame(height: 42)
        .background(theme.foreground.opacity(0.035))
    }

    private func action(_ title: String, symbol: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Image(systemName: symbol)
                .frame(width: 24, height: 24)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(title)
        .help(title)
    }

    private func loadOutput() async {
        let file = task.outputFile
        let source = store.backgroundTaskSource
        let agentID = task.agentID
        let toolUseID = task.toolUseID
        repeat {
            let needsTranscript = task.kind == .agent && agent == nil
            let output: String? = if let file { await source?.reader.taskOutput(file) } else { nil }
            let subagent = needsTranscript ? await source?.reader.subagent(agentID: agentID, toolUseID: toolUseID) : nil
            guard !Task.isCancelled else { return }

            if fileOutput != output { fileOutput = output }
            if let subagent, let source {
                let model = ConversationSubagentModel(subagent: subagent, reader: source.reader)
                model.start()
                agent = model
            }
            guard task.status == .running, file != nil || needsTranscript && agent == nil else { return }

            try? await Task.sleep(for: .milliseconds(600))
            // swiftlint:disable:next polling_loop - tails a running task only while the Tasks pane shows it
        } while !Task.isCancelled
    }
}

private struct TaskWorkingIndicator: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        Group {
            if reduceMotion {
                Circle().fill().frame(width: 6, height: 6)
            } else {
                ConversationSpinner(color: theme.working)
                    .scaleEffect(0.7)
            }
        }
        .frame(width: 14, height: 14)
        .foregroundStyle(theme.working)
        .accessibilityHidden(true)
    }
}

private struct TaskStatusLine: View {
    let task: SessionBackgroundTask
    let delegate: DelegateState?
    var showsRunningLabel = false
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        Group {
            let name = delegate?.agent.harness.name ?? task.kindName
            if task.status == .running {
                TimelineView(.periodic(from: .now, by: 1)) { timeline in
                    let elapsed = task.elapsed(at: timeline.date).formatted(elapsedFormat)
                    let label = delegate?.status.label ?? "Running"
                    HStack(spacing: 6) {
                        Text(verbatim: name)
                        if showsRunningLabel { Text(verbatim: label) }
                        Text(verbatim: elapsed).foregroundStyle(theme.secondary)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(name), \(label) for \(elapsed)")
                }
            } else {
                HStack(spacing: 6) {
                    Text(verbatim: name)
                    Text(delegate?.status.label ?? task.status.title).foregroundStyle(theme.secondary)
                }
            }
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(theme.foreground.opacity(0.75))
        .lineLimit(1)
    }
}

struct FollowsLatestOutput: ViewModifier {
    @State private var position = ScrollPosition(edge: .bottom)
    // swiftlint:disable:next transcript_edge_state - a modifier body; flipping it never re-evaluates the content
    @State private var isAtBottom = true

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .onScrollGeometryChange(for: ConversationScrollState.self) { geometry in
                ConversationScrollState(height: geometry.contentSize.height, isAtBottom: geometry.visibleRect.maxY >= geometry.contentSize.height - 12)
            } action: { old, new in
                // swiftlint:disable:next pinned_scroll_request - only the initial offset is anchored, so growing output needs the request
                if old.height != new.height, isAtBottom { position.scrollTo(edge: .bottom) } else { isAtBottom = new.isAtBottom }
            }
    }
}

private extension SessionBackgroundTask {
    var symbol: String {
        switch kind {
        case .shell: "terminal"
        case .agent: "person.2"
        case .terminal: "apple.terminal"
        case .monitor: "eye"
        }
    }

    var kindName: String {
        switch kind {
        case .shell: "Background shell"
        case .agent: "Subagent"
        case .terminal: "Terminal"
        case .monitor: "Monitor"
        }
    }
}

private extension SessionBackgroundTask.Status {
    var title: String {
        switch self {
        case .running: "Running"
        case .completed: "Completed"
        case .failed: "Failed"
        case .stopped: "Stopped"
        case .finished: "Finished"
        case let .exit(code): "Exit \(code)"
        }
    }
}
