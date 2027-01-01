import BerthCore
import BerthUI
import SwiftUI
import UniformTypeIdentifiers

struct ProjectSidebar: View {
    @Environment(Store.self) private var store
    @State private var removing: FolderProject?
    @State private var expanded = true

    var body: some View {
        SidebarSection(title: "Projects", help: "One orchestrator per folder", count: store.folderProjects.count, isExpanded: $expanded) {
            ForEach(store.folderProjects) { project in
                let selected = store.selectedProject == project.id
                let needsInput = store.projectNeedsInput(project)
                Button {
                    store.multiSelection = []
                    store.sidebarCursor = nil
                    store.selectedProject = project.id
                } label: {
                    Label {
                        VStack(alignment: .leading) {
                            Text(project.name)
                            Text(needsInput ? "Needs You" : project.agent.name)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .lineLimit(1)
                    } icon: {
                        Image(systemName: needsInput ? "questionmark.bubble" : "folder")
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background { RowFill(opacity: selected ? 0.18 : 0, color: .accentColor, cornerRadius: 6) }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .help(project.folder)
                .contextMenu {
                    Button("Remove Project…", role: .destructive) { removing = project }
                        .disabled(store.sendingProjects.contains(project.id))
                }
            }
            NewProjectButton()
                .buttonStyle(.borderless)
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
        }
        .confirmationDialog("Remove this project from Berth?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { project in
            Button("Remove Project", role: .destructive) {
                store.folderProjects.removeAll { $0.id == project.id }
                for session in project.sessions {
                    store.projectReadDates[session] = nil
                    store.projectLogs[session] = nil
                }
                store.projectDrafts[project.id] = nil
                store.projectErrors[project.id] = nil
                if store.selectedProject == project.id { store.selectedProject = store.folderProjects.first?.id }
            }
        } message: { project in
            Text("The folder and \(project.agent.name) session will stay on this Mac.")
        }
    }
}

private struct NewProjectButton: View {
    @Environment(Store.self) private var store
    @State private var choosing = false
    @State private var agent = Store.defaultAgent
    @State private var error: String?

    var body: some View {
        Menu {
            ForEach(Store.enabledAgents, id: \.self) { choice in
                Button("Use \(choice.name)…") {
                    agent = choice
                    choosing = true
                }
            }
        } label: {
            Label("New Project", systemImage: "plus")
        }
        .fixedSize()
        .disabled(store.projectsUnreadable)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
            do {
                let folder = try result.get().resolvingSymlinksInPath().path
                let project = store.folderProjects.first { $0.folder == folder } ?? FolderProject(folder: folder, agent: agent)
                if !store.folderProjects.contains(where: { $0.id == project.id }) { store.folderProjects.append(project) }
                store.selectedProject = project.id
            } catch {
                self.error = error.localizedDescription
            }
        }
        .alert("Couldn’t open folder", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {} message: { Text(error ?? "") }
    }
}

struct ProjectCentre: View {
    @Environment(Store.self) private var store
    @State private var showsTasks = true

    var body: some View {
        if store.projectsUnreadable {
            ContentUnavailableView("Couldn’t Read Saved Projects", systemImage: "exclamationmark.triangle")
        } else if let project = store.folderProjects.first(where: { $0.id == store.selectedProject }) {
            HStack(spacing: 8) {
                ItemCard { ProjectBriefing(project: project, showsTasks: $showsTasks).id(project.id) }
                if showsTasks {
                    ItemCard { ProjectTaskList(tasks: store.projectTasks(project)) }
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
    let project: FolderProject
    @Binding var showsTasks: Bool
    @Environment(Store.self) private var store
    @State private var showsLog = false
    @FocusState private var isFocused: Bool

    var body: some View {
        let session = project.sessions.last
        let live = session.flatMap { store.liveBySession[$0] }
        let waiting = live?.status == "waiting"
        let questions = session.flatMap { store.projectLogs[$0]?.decisions } ?? []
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
            if showsLog {
                ProjectHistory(project: project)
            } else if store.projectNeedsInput(project) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("Needs You").font(.headline)
                        if let error = live?.turnError { Text(error) }
                        if waiting {
                            Label(live?.waitingFor ?? "Answer in \(project.agent.name)", systemImage: "terminal")
                            Text("Open \(project.agent.name) to respond.").foregroundStyle(.secondary)
                        }
                        ForEach(questions.indices, id: \.self) { index in
                            Text(questions[index]).font(.title3).textSelection(.enabled)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else if let session, store.projectLogs[session] == nil {
                ContentUnavailableView("Waiting for Transcript", systemImage: "clock", description: Text("Open \(project.agent.name) to check for setup prompts or a missing session."))
            } else {
                ContentUnavailableView("Nothing Needs You", systemImage: "tray", description: Text(live?.status == "busy" ? "\(project.agent.name) is working." : "Send work below. Decisions will appear here."))
            }
            if let error = store.projectErrors[project.id] { Text(error).foregroundStyle(.secondary) }
            HStack(alignment: .bottom) {
                TextField("Message \(project.agent.name)…", text: draft, axis: .vertical)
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
                        let error = await store.sendToProject(project.id, text: text)
                        store.projectErrors[project.id] = error
                        if error == nil, draft.wrappedValue == text { draft.wrappedValue = "" }
                    }
                }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(sending || waiting || draft.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .controlSize(.large)
        }
        .padding(24)
    }

    private var actions: some View {
        HStack {
            Button("Open \(project.agent.name)", systemImage: "terminal") {
                if let tab = store.orchestrator(for: project) { store.activate(.tab(tab.id)) }
            }
            .help("Open \(project.agent.name)")
            Button(showsLog ? "Briefing" : "Work Log", systemImage: showsLog ? "tray" : "clock.arrow.circlepath") { showsLog.toggle() }
                .help(showsLog ? "Briefing" : "Work Log")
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
