import BerthCore
import BerthUI
import SwiftUI
import UniformTypeIdentifiers

struct ReviewPathBar: View {
    let model: ReviewModel
    let document: ReviewDocument
    let style: ReviewStyle
    @State private var icon: NSImage?
    @MainActor private static let icons = NSCache<NSString, NSImage>()

    private var fileExtension: String {
        ((document.path as NSString).lastPathComponent as NSString).pathExtension
    }

    var body: some View {
        let folders = document.path.split(separator: "/").dropLast().enumerated().map { index, name in
            (name: String(name), children: children(of: document.path.split(separator: "/").prefix(index + 1).joined(separator: "/")))
        }
        ViewThatFits(in: .horizontal) {
            bar(folders)
            bar(folders.isEmpty ? [] : [(name: "…", children: [])])
        }
        .font(.caption)
        .foregroundStyle(Color(nsColor: style.secondary))
        .lineLimit(1)
        .padding(.horizontal, 10)
        .frame(height: 22)
        .task(id: fileExtension) {
            let ext = fileExtension
            if let cached = Self.icons.object(forKey: ext as NSString) {
                icon = cached
                return
            }
            let loaded = await Task.detached { [ext] in
                let raw = assertingOffMain { NSWorkspace.shared.icon(for: UTType(filenameExtension: ext) ?? .data) }
                let copy = raw.copy() as? NSImage ?? raw
                copy.size = NSSize(width: 13, height: 13)
                return copy
            }.value
            Self.icons.setObject(loaded, forKey: ext as NSString)
            icon = loaded
        }
    }

    private func bar(_ folders: [(name: String, children: [ReviewFileTree])]) -> some View {
        let name = (document.path as NSString).lastPathComponent
        return HStack(spacing: 4) {
            if let link = document.pullRequestLink {
                Text(link.repository)
                chevron
                Text(verbatim: "PR #\(link.number)")
                ForEach(Array(folders.enumerated()), id: \.offset) { _, folder in
                    chevron
                    Text(folder.name)
                }
            } else if model.isSessionFiles {
                Text(sessionFolder)
            } else {
                segment((RepositoryRoot.checkout(model.changes?.root ?? model.folder) as NSString).lastPathComponent, children: model.tree)
                ForEach(Array(folders.enumerated()), id: \.offset) { _, folder in
                    chevron
                    segment(folder.name, children: folder.children)
                }
            }
            chevron
            if document.pullRequestTab == .diff, let link = document.pullRequestLink, let root = document.root,
               let files = model.pullRequestFiles[ReviewPullRequestLocation(link: link, root: root)]?.files, files.count > 1 {
                Menu {
                    ForEach(files, id: \.path) { file in
                        Button(file.path) { model.selectPullRequestFile(file, in: document) }
                            .disabled(file.path == document.path)
                    }
                } label: {
                    Text(name).monospaced()
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Choose a changed file")
            } else {
                if document.pullRequestLink == nil, let number = document.pullRequestNumber {
                    Text(verbatim: "PR #\(number)")
                    chevron
                }
                segment(name, children: document.pullRequestLink == nil ? children(of: (document.path as NSString).deletingLastPathComponent) : [], icon: Self.icons.object(forKey: fileExtension as NSString) ?? icon)
            }
            Spacer(minLength: 8)
            if document.isSVG, document.compare != nil { svgSwitch }
            if let drift = document.pullRequestOrigin?.drift { Text(drift) }
            if let reason = model.readOnlyReason(document) {
                Label(model.isSessionFiles ? "Read-only, no comments" : "Read-only", systemImage: "lock.fill")
                    .labelStyle(CompactLabel())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Color(nsColor: style.secondary).opacity(0.16), in: .capsule)
                    .fixedSize()
                    .help(reason)
            }
            switch document.compare {
            case .uncommitted: Text("Uncommitted")

            case .committed: Text("Committed")

            case let .commit(sha): Text("Commit \(sha.prefix(7))")

            case .range:
                if let link = document.pullRequestLink, document.pullRequestTab != .details, model.pullRequestCopies[link] == nil, !MachinePath.isElsewhere(document.root ?? "") {
                    Text("Check out the branch for language features")
                }

            case nil: EmptyView()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
    }

    private var svgSwitch: some View {
        SegmentedTabs(title: "SVG", tabs: [SegmentedTab(value: true, title: "Preview"), SegmentedTab(value: false, title: "Source")], selection: Binding(get: { !model.svgSourceDocuments.contains(document) }, set: { showsPreview in
            if showsPreview { model.svgSourceDocuments.remove(document) } else { model.svgSourceDocuments.insert(document) }
        }))
        .controlSize(.mini)
        .fixedSize()
    }

    private var sessionFolder: String {
        let folder = "/" + (document.path as NSString).deletingLastPathComponent
        return folder.hasPrefix(Store.resolvedHome + "/") ? "~" + folder.dropFirst(Store.resolvedHome.count) : MachinePath.display(folder)
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 8, weight: .semibold))
            .accessibilityHidden(true)
    }

    private func segment(_ title: String, children: [ReviewFileTree], icon: NSImage? = nil) -> some View {
        Menu {
            ReviewTreeMenuItems(nodes: children, model: model)
        } label: {
            HStack(spacing: 4) {
                if let icon {
                    Image(nsImage: icon)
                        .accessibilityHidden(true)
                }
                Text(title).monospaced()
            }
            .foregroundStyle(Color(nsColor: icon == nil ? style.secondary : style.foreground))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(children.isEmpty)
    }

    private func children(of folder: String) -> [ReviewFileTree] {
        folder.split(separator: "/").reduce(model.tree) { nodes, name in nodes.first { $0.name == name && $0.children != nil }?.children ?? [] }
    }
}

private struct ReviewTreeMenuItems: View {
    let nodes: [ReviewFileTree]
    let model: ReviewModel

    var body: some View {
        ForEach(nodes) { node in
            if let children = node.children {
                Menu(node.name) { Self(nodes: children, model: model) }
            } else {
                Button(node.name) { model.open(model.workingDocument(node.path)) }
            }
        }
    }
}
