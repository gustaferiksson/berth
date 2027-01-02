import BerthCore
import BerthUI
import SwiftUI
import UniformTypeIdentifiers

struct ProjectSidebar: View {
    @Environment(Store.self) private var store
    @State private var removing: ListedProject?
    @State private var removalError: String?
    @State private var expanded = true

    var body: some View {
        let projects = store.listedProjects
        SidebarSection(isExpanded: $expanded) {
            ForEach(projects) { project in
                ProjectSidebarRow(project: project)
                    .contextMenu {
                        if let id = project.sessionID, let question = store.liveBySession[id]?.question, store.questions(of: project).contains(question) {
                            Button("Dismiss Question") { store.dismissQuestion(id) }
                        }
                        Button("Remove Project…", role: .destructive) { removing = project }
                            .disabled(store.sendingProjects.contains(project.id) || project.connection.map { $0.state != .connected || !$0.changesProjects } == true)
                    }
            }
            if projects.isEmpty {
                NewProjectButton()
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .frame(height: SidebarRowLayout.oneLineHeight)
                    .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 0))
                    .listRowSeparator(.hidden)
            }
        } header: { expansion in
            SidebarSectionHeader(title: "Projects", help: "Projects", count: projects.count, isExpanded: expansion) {
                NewProjectButton()
                    .labelStyle(.iconOnly)
                    .buttonStyle(HeaderButtonStyle())
            }
        }
        .confirmationDialog("Remove this project from Berth?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { project in
            Button("Remove Project", role: .destructive) {
                Task { removalError = await store.remove(project) }
            }
        } message: { project in
            Text("The folder and \(project.agentName) session will stay on \(project.connection?.machine.name ?? "this Mac").")
        }
        .alert("Couldn’t Remove Project", isPresented: Binding(get: { removalError != nil }, set: { if !$0 { removalError = nil } })) {} message: { Text(removalError ?? "") }
    }
}

private struct ProjectSidebarRow: View {
    let project: ListedProject
    @Environment(Store.self) private var store
    @Environment(\.ghosttyTheme) private var theme
    @State private var isHovering = false
    private static let listInset = 8.0

    var body: some View {
        let status = project.sessionID.flatMap { store.rowState(of: .session($0)).status }
        let question = store.questions(of: project).first
        let needsInput = store.needsInput(project)
        let state: RowState? = if case .needsYou = status { status } else { needsInput ? .needsYou(question, isQuestion: question != nil) : status }
        let tasks = store.tasks(of: project)
        let isSelected = store.selectedProject == project.id
        let isOpen = if case let .here(project) = project { store.tabs.contains { $0.id == project.tabID } } else { project.sessionID.flatMap(store.tab(forSession:)) != nil }
        let isAway = project.connection.map { $0.state != .connected } == true
        VStack(alignment: .leading, spacing: SidebarRowLayout.lineGap) {
            HStack(spacing: 6) {
                StatusSlot(mark: .symbol("folder"), state: state, isUnread: false, isOpen: isOpen, breathingPhase: breathingPhase(for: "\(project.id)"))
                Text(project.name)
                    .font(.body)
                    .foregroundStyle(Color.primary)
                if let connection = project.connection {
                    Spacer(minLength: 0)
                    RowGlyph(symbol: "desktopcomputer", title: "On \(connection.machine.name)")
                }
            }
            .frame(height: SidebarRowLayout.titleLineHeight)
            Text(isAway ? "Not connected" : needsInput ? question ?? "Needs You" : tasks.isEmpty ? project.agentName : "\(tasks.count { $0.state == .done }) of \(tasks.count) tasks done")
                .font(needsInput ? .subheadline : .caption)
                .foregroundStyle(needsInput ? theme.needsYou : Color.secondary)
                .padding(.leading, StatusSlot.width + 6)
                .frame(height: SidebarRowLayout.extraLineHeight)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: SidebarRowLayout.twoLineHeight)
        .padding(.horizontal, SidebarRowLayout.horizontalInset)
        .background {
            RowFill(opacity: isSelected ? 0.18 : isHovering ? 0.06 : 0, color: isSelected ? .accentColor : .primary, cornerRadius: 6, verticalInset: 1)
                // swiftlint:disable:next negative_padding - a fill with no controls, reaching the list edge like the session rows
                .padding(.leading, -Self.listInset)
        }
        .contentShape(.rect)
        .onTapGesture(perform: select)
        // swiftlint:disable:next negative_padding - widens the row's hit area to the list edges like the session rows
        .padding(.horizontal, -SidebarRowLayout.horizontalInset)
        .onHover { isHovering = $0 }
        .help(project.folder)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, select)
        .listRowInsets(EdgeInsets(top: 0, leading: Self.listInset, bottom: 0, trailing: 0))
        .listRowSeparator(.hidden)
    }

    private func select() {
        store.select(project: project.id)
    }
}

private struct ProjectPullRequestRow: View {
    let pullRequest: RemotePullRequest
    @Environment(Store.self) private var store

    var body: some View {
        if let link = PullRequestLink.parse(pullRequest.url.absoluteString) {
            HStack(spacing: 6) {
                let reported = PullRequestState(rawValue: pullRequest.state).map { state in
                    PullRequest(number: link.number, url: pullRequest.url, title: "", state: state, checks: pullRequest.checks.flatMap(PullRequestChecks.State.init(rawValue:)))
                }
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

private struct NewProjectButton: View {
    @Environment(Store.self) private var store
    @State private var choosing = false
    @State private var agent = Store.defaultAgent
    @State private var elsewhere: (connection: MachineConnection, agent: RemoteLaunchAgent)?
    @State private var error: String?

    var body: some View {
        let machines = store.machines.connections.filter { $0.state == .connected && $0.changesProjects }
        Menu {
            if machines.isEmpty {
                localAgents
            } else {
                Menu("This Mac") { localAgents }
                ForEach(machines) { connection in
                    Menu(connection.machine.name) {
                        ForEach(connection.launchOptions?.agents ?? []) { choice in
                            Button("Use \(choice.name)…") { elsewhere = (connection, choice) }
                        }
                    }
                }
            }
        } label: {
            Label("New Project", systemImage: "plus")
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .help("New project")
        .fixedSize()
        .disabled(store.projectsUnreadable)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
            Task {
                do {
                    store.selectedProject = try await store.createProject(in: result.get().path, agent: agent).get()
                } catch {
                    self.error = (error as? ProjectFailure)?.message ?? error.localizedDescription
                }
            }
        }
        .fileDialogMessage("\(agent.name) works in this folder and won’t ask whether you trust it.")
        .sheet(isPresented: Binding(get: { elsewhere != nil }, set: { if !$0 { elsewhere = nil } })) {
            if let elsewhere { MachineProjectSheet(connection: elsewhere.connection, agent: elsewhere.agent) }
        }
        .alert("Couldn’t open folder", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {} message: { Text(error ?? "") }
    }

    private var localAgents: some View {
        ForEach(Store.enabledAgents, id: \.self) { choice in
            Button("Use \(choice.name)…") {
                agent = choice
                choosing = true
            }
        }
    }
}

struct ProjectCentre: View {
    @Environment(Store.self) private var store
    @State private var showsTasks = true

    var body: some View {
        if store.projectsUnreadable {
            ContentUnavailableView("Couldn’t Read Saved Projects", systemImage: "exclamationmark.triangle")
        } else if let project = store.listedProjects.first(where: { $0.id == store.selectedProject }) {
            HStack(spacing: 8) {
                ItemCard { ProjectBriefing(project: project, showsTasks: $showsTasks).id(project.id) }
                if showsTasks {
                    ItemCard { ProjectTaskList(tasks: store.tasks(of: project)) { ProjectPullRequestRow(pullRequest: $0) } }
                        .frame(width: 250)
                }
            }
        } else {
            ContentUnavailableView {
                Label("Projects", systemImage: "folder")
            } description: {
                Text("Choose a folder containing one or more repositories. One orchestrator coordinates the work and brings decisions here.")
            } actions: {
                NewProjectButton()
            }
        }
    }
}

private struct ProjectBriefing: View {
    let project: ListedProject
    @Binding var showsTasks: Bool
    @Environment(Store.self) private var store
    @State private var showsLog = false
    @FocusState private var isFocused: Bool

    var body: some View {
        let isHere = project.connection == nil
        let live = project.sessionID.flatMap { store.liveBySession[$0] }
        let waiting = if case let .elsewhere(project, _) = project { project.waiting } else { live?.status == "waiting" }
        let questions = store.questions(of: project)
        let isAway = project.connection.map { $0.state != .connected } == true
        let sending = store.sendingProjects.contains(project.id)
        let draft = Binding(get: { store.projectDrafts[project.id] ?? "" }, set: { store.projectDrafts[project.id] = $0 })
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(project.name).font(.title2.bold())
                    Text(project.folder).foregroundStyle(.secondary).truncationMode(.middle)
                }
                .lineLimit(1)
                Spacer()
                ViewThatFits(in: .horizontal) {
                    actions
                    actions.labelStyle(.iconOnly)
                }
                Button(showsTasks ? "Hide Tasks" : "Show Tasks", systemImage: "sidebar.right") { showsTasks.toggle() }
                    .labelStyle(.iconOnly)
                    .help(showsTasks ? "Hide Tasks" : "Show Tasks")
            }
            Divider()
            if showsLog, case let .here(project) = project {
                ProjectHistory(project: project)
            } else if let connection = project.connection, isAway {
                let reason = if case let .refused(reason) = connection.state { reason } else { "Check that it is awake, on Tailscale and has Berth open." }
                ContentUnavailableView("\(connection.machine.name) Isn’t Connected", systemImage: "desktopcomputer", description: Text(reason)).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if store.needsInput(project) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("Needs You").font(.headline)
                        if isHere, let error = live?.turnError { Text(error) }
                        if isHere, waiting { Label(live?.waitingFor ?? "Answer in \(project.agentName)", systemImage: "terminal") }
                        ForEach(questions.indices, id: \.self) { index in
                            Text(questions[index]).font(.title3).textSelection(.enabled)
                        }
                        if waiting { Text("Open \(project.agentName) to respond.").foregroundStyle(.secondary) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else if isHere, let session = project.sessionID, store.projectLogs[session] == nil {
                ContentUnavailableView("Waiting for Transcript", systemImage: "clock", description: Text("Open \(project.agentName) to check for setup prompts or a missing session.")).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView("Nothing Needs You", systemImage: "tray", description: Text(live?.status == "busy" ? "\(project.agentName) is working." : "Send work below. Decisions will appear here.")).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if let error = store.projectErrors[project.id] { Text(error).foregroundStyle(.secondary) }
            HStack(alignment: .bottom) {
                TextField("Message \(project.agentName)…", text: draft, axis: .vertical)
                    .lineLimit(1...8)
                    .textFieldStyle(.roundedBorder)
                    .focused($isFocused)
                    .task {
                        guard await (try? Task.sleep(for: .milliseconds(50))) != nil, store.launcherMode == nil else { return }

                        isFocused = true
                    }
                    .disabled(sending)
                Button(sending ? "Sending…" : "Send") {
                    let text = draft.wrappedValue
                    Task {
                        let error = await store.send(text, to: project)
                        store.projectErrors[project.id] = error
                        if error == nil, draft.wrappedValue == text { draft.wrappedValue = "" }
                    }
                }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(sending || waiting || isAway || draft.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .controlSize(.large)
        }
        .padding(24)
    }

    private var actions: some View {
        HStack {
            Button("Open \(project.agentName)", systemImage: "terminal") { store.open(project) }
                .help("Open \(project.agentName)")
                .disabled(project.connection != nil && project.sessionID == nil)
            if project.connection == nil {
                Button(showsLog ? "Briefing" : "Work Log", systemImage: showsLog ? "tray" : "clock.arrow.circlepath") { showsLog.toggle() }
                    .help(showsLog ? "Briefing" : "Work Log")
            }
        }
    }
}

private struct ProjectHistory: View {
    let project: FolderProject
    @Environment(Store.self) private var store

    var body: some View {
        let sessions = project.sessions.reversed()
        List {
            ForEach(sessions, id: \.self) { session in
                if let log = store.projectLogs[session] {
                    let entries = log.entries.reversed()
                    ForEach(entries) { entry in
                        let source = switch entry.kind {
                        case .prompt: "You"
                        case .reply: project.agent.name
                        case .toolUse: entry.name ?? "Tool"
                        case .toolResult: entry.isError ? "Tool failed" : "Delegate"
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(source).font(.headline)
                                if let date = entry.date { Text(date, format: .dateTime.month().day().hour().minute()).foregroundStyle(.secondary) }
                            }
                            if !entry.text.isEmpty { Text(entry.text).textSelection(.enabled) }
                        }
                        .padding(.vertical, 6)
                    }
                } else {
                    Text("Waiting for the session transcript…")
                }
            }
        }
        .listStyle(.plain)
        .overlay {
            if project.sessions.isEmpty { ContentUnavailableView("No Work Yet", systemImage: "clock") }
        }
    }
}
