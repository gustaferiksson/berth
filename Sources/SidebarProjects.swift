import BerthCore
import BerthUI
import SwiftUI

extension Store {
    var showsProjects: Bool { localProjectsEnabled && sidebarFilter.isEmpty && sidebarStatus == .all }

    func project(ofTab tab: Tab) -> ListedProject? {
        listedProjects.first { self.tab(of: $0)?.id == tab.id }
    }

    func tab(of project: ListedProject) -> Tab? {
        let bound: Tab? = if case let .here(project) = project { tabs.first { $0.id == project.tabID } } else { nil }
        return bound ?? project.sessionID.flatMap(tab(forSession:))
    }

    func waitingDelegates(of project: ListedProject, in layout: SidebarLayout) -> Int {
        let owners = [project.sessionID.map(SidebarItem.session), tab(of: project).map { .tab($0.id) }]
        return owners.compactMap(\.self).compactMap { layout.waitingDelegateCounts[$0] }.reduce(0, +)
    }
}

struct ProjectRowContent {
    static let mark = StatusMark.symbol("folder.fill")

    let name: String
    let question: String?
    let progress: String?
    let machine: String?

    init(_ project: ListedProject, in store: Store) {
        let tasks = store.tasks(of: project)
        name = project.name
        question = store.needsInput(project) ? store.questions(of: project).first : nil
        progress = tasks.isEmpty ? nil : "\(tasks.count { $0.state == .done }) of \(tasks.count) tasks done"
        machine = project.connection?.machine.name
    }
}

struct ProjectsSection: View {
    let layout: SidebarLayout
    @Binding var isExpanded: Bool
    @Environment(Store.self) private var store
    @State private var removing: ListedProject?
    @State private var removalError: String?

    var body: some View {
        let projects = store.listedProjects
        SidebarSection(isExpanded: $isExpanded) {
            ForEach(projects) { project in
                let isLocked = project.connection.map { $0.state != .connected || !$0.changesProjects } == true
                SessionItem(
                    id: project.sessionID ?? project.id.uuidString,
                    place: .project,
                    waitingDelegates: store.waitingDelegates(of: project, in: layout),
                    card: .whole,
                    project: project,
                    removeProject: isLocked ? nil : { removing = project }
                )
                .id(SidebarItem.project(project.id))
            }
            if projects.isEmpty {
                Group {
                    if store.projectsUnreadable { Label("Couldn’t Read Saved Projects", systemImage: "exclamationmark.triangle") } else { NewProjectButton().buttonStyle(.plain) }
                }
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
        .confirmationDialog("Remove “\(removing?.name ?? "")” from Projects?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { project in
            Button("Remove Project", role: .destructive) {
                Task { removalError = await store.remove(project) }
            }
        } message: { project in
            Text("The folder and the session stay on \(project.connection?.machine.name ?? "this Mac").")
        }
        .alert("Couldn’t Remove Project", isPresented: Binding(get: { removalError != nil }, set: { if !$0 { removalError = nil } })) {} message: { Text(removalError ?? "") }
    }
}

struct StartingProjectRow: View {
    let project: ProjectRowContent
    let state: RowState?
    let isOpen: Bool

    var body: some View {
        let status = state ?? project.question.map { .needsYou($0) }
        let text = liveText(state: state, line: nil, wait: nil, recap: nil) ?? project.question ?? project.progress
        let tone: LiveLineText.Tone = if case .needsYou = status { .needsYou } else { .settled }
        VStack(alignment: .leading, spacing: SidebarRowLayout.lineGap) {
            HStack(spacing: 6) {
                StatusSlot(mark: ProjectRowContent.mark, state: status, isUnread: false, isOpen: isOpen, breathingPhase: breathingPhase(for: project.name))
                RowTitle(title: project.name)
                Spacer(minLength: 0)
                if let machine = project.machine { RowGlyph(symbol: "desktopcomputer", title: "On \(machine)") }
            }
            .frame(height: SidebarRowLayout.titleLineHeight)
            LiveLineText(text: text, tone: tone)
                .padding(.leading, StatusSlot.width + 6)
                .frame(height: SidebarRowLayout.extraLineHeight)
        }
        .frame(height: SidebarRowLayout.twoLineHeight)
    }
}
