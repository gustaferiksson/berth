import AppKit
import BerthCore
import BerthUI
import SwiftUI
import UniformTypeIdentifiers

struct ConversationComposer: View {
    let model: ConversationModel
    let folder: String
    let harness: Harness
    let canAttach: Bool
    let isShell: Bool
    let isWorking: Bool
    let blocksSending: Bool
    let waiting: (waitingFor: String?, since: Double?)?
    let focusRequest: Int

    private static let tileSize = 56.0

    @Environment(\.ghosttyTheme) private var theme
    @Environment(Store.self) private var store
    @State private var isImporting = false
    // swiftlint:disable:next geometry_state - the composer width, changes once the conversation column settles
    @State private var width: CGFloat = 0
    // swiftlint:disable:next geometry_state - the field height after the text changes, not a layout size
    @State private var settledHeight: CGFloat = 0
    @State private var measurement = ConversationComposerField.Measurement()
    @State private var slashPicker = ConversationSlashPicker()
    @State private var filePicker = ConversationFilePicker()
    @State private var shellCompleter = ConversationShellCompleter()
    @State private var typing = ComposerTyping()
    @AppStorage(ConversationShellCompleter.enabledKey) private var completesShell = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        let _ = typing.reshapes
        let draft = model.draft
        let files = model.draftFiles
        let isDraftEmpty = model.isDraftEmpty
        let hidesBang = isShell && model.draftStartsWithBang
        let shownText = hidesBang ? String(draft.text.dropFirst()) : draft.text
        let stops = isWorking && isDraftEmpty
        let canSend = stops || !(isDraftEmpty || model.isSending)
        let font = isShell ? theme.codeFont : theme.composerFont
        let field = shape(of: shownText, files: files)
        let isExpanded = field.isExpanded
        let animation = reduceMotion ? nil : Animation.smooth(duration: 0.25)
        let inset = ConversationComposerLayout.inset
        let controlSize = ConversationComposerLayout.controlSize
        let fieldWidth = field.fieldWidth
        let fieldHeight = field.fieldHeight
        let animatesHeight = abs(fieldHeight - settledHeight) > controlSize * 1.5
        let shape = RoundedRectangle(cornerRadius: controlSize / 2 + inset)
        let placeholder = hidesBang ? "Run a shell command" : blocksSending ? "Wait for \(harness.name) to finish, or stop it" : waiting != nil ? "Decline with a message…" : isWorking ? "Queue for after this turn…" : "Message \(harness.name)"
        let slashScope = isShell || slashPicker.query == nil ? nil : ConversationSlashPicker.Scope(folder: folder, agent: harness.agent)
        let fileScope = isShell || filePicker.query == nil ? nil : folder

        // swiftlint:disable:next glass_in_content - floating composer chrome over the scrolling transcript
        GlassEffectContainer(spacing: 8) {
            VStack(spacing: 8) {
                if let notice = model.notice {
                    Label(notice, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(theme.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        // swiftlint:disable:next glass_in_content - transient floating notice pill above the composer
                        .glassEffect(.regular, in: .capsule)
                        .task(id: notice) {
                            try? await Task.sleep(for: .seconds(8))
                            guard !Task.isCancelled else { return }

                            model.notice = nil
                        }
                }
                VStack(alignment: .leading, spacing: 0) {
                    if !files.isEmpty {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: Self.tileSize, maximum: Self.tileSize), spacing: inset)], alignment: .leading, spacing: inset) {
                            ForEach(files, id: \.self) { file in
                                ConversationAttachmentTile(file: file, number: draft.numbers[file], size: Self.tileSize, radius: controlSize / 2) { model.remove(file) }
                            }
                        }
                        .padding([.horizontal, .top], inset)
                    }
                    ConversationComposerLayout(progress: isExpanded ? 1 : 0, fieldHeight: fieldHeight, canAttach: canAttach) {
                        if canAttach {
                            Menu {
                                Button("Attach Files…", systemImage: "paperclip") { isImporting = true }
                            } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 12, weight: .medium))
                                    .frame(width: controlSize, height: controlSize)
                                    .background(.quaternary, in: .circle)
                            }
                            .menuIndicator(.hidden)
                            .buttonStyle(.plain)
                            .accessibilityLabel("Attach")
                            .help("Attach files or images. You can also drop or paste them.")
                        } else {
                            Color.clear.frame(width: 0, height: 0)
                                .accessibilityHidden(true)
                        }
                        ConversationComposerField(
                            text: Binding { hidesBang ? String(model.draft.text.dropFirst()) : model.draft.text } set: { setDraftText(hidesBang ? "!" + $0 : $0, shown: $0, files: files) },
                            placeholder: placeholder,
                            font: font,
                            color: NSColor(theme.foreground),
                            hidesBang: hidesBang,
                            rendersImageTags: !isShell,
                            focusRequest: focusRequest,
                            layoutWidth: fieldWidth,
                            measurement: measurement,
                            externalWrites: model.externalWrites,
                            slashPicker: isShell ? nil : slashPicker,
                            filePicker: isShell ? nil : filePicker,
                            shellCompleter: isShell && completesShell && !MachinePath.isElsewhere(folder) ? shellCompleter : nil,
                            submit: send,
                            attach: { canAttach ? model.attach($0) : "" },
                            recall: recallQueued,
                            stop: stopOrClear,
                            leaveShell: { model.setText(hidesBang ? String(model.draft.text.dropFirst()) : model.draft.text) }
                        )
                        Button {
                            guard stops else { return send() }

                            model.interrupt()
                        } label: {
                            Image(systemName: stops ? "stop.fill" : "arrow.up")
                                .contentTransition(.symbolEffect(.replace))
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(canSend ? AnyShapeStyle(theme.background ?? Color(nsColor: .textBackgroundColor)) : AnyShapeStyle(.tertiary))
                                .frame(width: controlSize, height: controlSize)
                                .background(canSend ? AnyShapeStyle(theme.foreground) : AnyShapeStyle(.quaternary), in: .circle)
                                .contentShape(.circle)
                        }
                        .buttonStyle(.plain)
                        .allowsHitTesting(canSend)
                        .accessibilityLabel(canSend ? (stops ? "Stop" : "Send") : "Send, unavailable")
                        .help(stops ? "Stop \(harness.name)" : waiting != nil ? "Deny and Send (↩)" : "Send (↩)")
                    }
                }
                .overlay { shape.strokeBorder(theme.shellAttached.opacity(0.6), lineWidth: 1).opacity(isShell ? 1 : 0).allowsHitTesting(false) }
                // swiftlint:disable:next glass_in_content - floating composer chrome over the scrolling transcript
                .glassEffect(.regular, in: shape)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                .animation(isDraftEmpty ? nil : animation, value: [isExpanded ? 1 : 0, animatesHeight ? fieldHeight : 0])
                .onChange(of: fieldHeight) { settledHeight = fieldHeight }
                .onChange(of: field, initial: true) { typing.rendered = field }
                .animation(.smooth(duration: 0.2), value: isShell)
            }
        }
        .overlay(alignment: .topLeading) {
            pickerMenu(slashScope: slashScope)
                .frame(maxWidth: 480)
                .fixedSize(horizontal: false, vertical: true)
                .alignmentGuide(.top) { $0[.bottom] + 6 }
        }
        .task(id: slashScope) {
            guard let slashScope else { return }

            slashPicker.commands = store.conversationSlashCommands[slashScope] ?? SlashCommand.builtIns(for: harness)
            let home = FileManager.default.homeDirectoryForCurrentUser
            let folder = URL(filePath: slashScope.folder, directoryHint: .isDirectory)
            let commands: [SlashCommand] = if let connection = store.machines.connection(for: slashScope.folder) {
                await connection.ask(.commands(folder: MachinePath.split(slashScope.folder)?.path ?? "", agent: harness.agent), of: "") ?? slashPicker.commands
            } else {
                await Task.detached { [harness] in SlashCommand.load(home: home, folder: folder, harness: harness) }.value
            }
            guard !Task.isCancelled else { return }

            store.conversationSlashCommands[slashScope] = commands
            slashPicker.commands = commands
        }
        .task(id: fileScope) {
            guard let fileScope else { return }

            if let cached = store.conversationFiles[fileScope] { filePicker.setFiles(cached) }
            let files: [String] = if let connection = store.machines.connection(for: fileScope) {
                await connection.ask(.files(folder: MachinePath.split(fileScope)?.path ?? ""), of: "") ?? []
            } else {
                await FileCompletion.list(in: fileScope)
            }
            guard !Task.isCancelled else { return }

            store.conversationFiles[fileScope] = files
            filePicker.setFiles(files)
        }
        .onChange(of: isShell) {
            if isShell {
                slashPicker.update(query: nil)
                filePicker.update(query: nil)
            } else {
                shellCompleter.reset()
            }
        }
        .onChange(of: completesShell) {
            if !completesShell { shellCompleter.reset() }
        }
        .onChange(of: folder, initial: true) {
            shellCompleter.folder = folder
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            model.append((try? result.get()) ?? [])
        }
    }

    @ViewBuilder
    private func pickerMenu(slashScope: ConversationSlashPicker.Scope?) -> some View {
        let matches = slashScope == nil ? [] : slashPicker.matches
        if !matches.isEmpty {
            ConversationPickerMenu(
                items: matches,
                id: \.name,
                selected: matches.first { $0.name == slashPicker.selectedName }?.name,
                label: "Slash commands",
                choose: { _ = slashPicker.insert($0) },
                row: { command in
                    ConversationPickerRow(
                        name: command.name,
                        detail: command.summary,
                        symbol: "",
                        source: command.source,
                        help: command.argumentHint.map { "\(command.name) \($0)" } ?? command.summary
                    )
                }
            )
        } else if !isShell, !filePicker.matches.isEmpty {
            ConversationPickerMenu(
                items: filePicker.matches,
                id: \.self,
                selected: filePicker.selectedPath,
                label: "Files",
                choose: { _ = filePicker.insert($0) },
                row: { path in
                    ConversationPickerRow(
                        name: URL(filePath: path).lastPathComponent,
                        detail: (path as NSString).deletingLastPathComponent,
                        symbol: "doc",
                        help: path
                    )
                }
            )
        } else if isShell, completesShell, shellCompleter.isShowing {
            ConversationPickerMenu(
                items: shellCompleter.rows,
                id: \.id,
                selected: shellCompleter.selectedID,
                label: "Shell completions",
                choose: { _ = shellCompleter.accept($0) },
                row: { row in
                    let item = row.item
                    return ConversationPickerRow(
                        name: item.name,
                        detail: item.description,
                        symbol: "chevron.right.square",
                        help: item.description.isEmpty ? item.name : item.description,
                        matches: item.matches,
                        isDangerous: item.isDangerous
                    )
                }
            )
        }
    }

    private func shape(of text: String, files: [URL]) -> ComposerShape {
        let font = isShell ? theme.codeFont : theme.composerFont
        let singleRowWidth = ConversationComposerLayout.fieldBounds(in: width, isExpanded: false, canAttach: canAttach).width
        let isExpanded = !files.isEmpty || text.contains(where: \.isNewline) || width > 0 && (text as NSString).size(withAttributes: [.font: font]).width > singleRowWidth
        let fieldWidth = ConversationComposerLayout.fieldBounds(in: width, isExpanded: isExpanded, canAttach: canAttach).width
        return ComposerShape(isExpanded: isExpanded, fieldWidth: fieldWidth, fieldHeight: measurement.height(of: text, font: font, width: fieldWidth, rendersImageTags: !isShell))
    }

    private func setDraftText(_ text: String, shown: String, files: [URL]) {
        #if DEBUG
        if let delay = UserDefaults.standard.string(forKey: "snapshotComposerEchoDelay").flatMap(Int.init) {
            let writes = model.externalWrites
            Task { [model] in
                try? await Task.sleep(for: .milliseconds(delay))
                guard model.externalWrites == writes else { return }

                model.typeText(text)
                typing.typed(shape(of: shown, files: files))
            }
            return
        }
        #endif
        model.typeText(text)
        typing.typed(shape(of: shown, files: files))
    }

    private func recallQueued() -> Bool {
        guard model.canRecallQueued else { return false }

        Task { await model.recallQueued() }
        return true
    }

    private func stopOrClear() {
        guard isWorking else { return model.clearDraft() }

        model.interrupt()
    }

    private func send() {
        let waiting = waiting
        Task {
            if let waiting { await model.decline(waitingFor: waiting.waitingFor, since: waiting.since) } else { await model.send() }
        }
    }
}

private struct ComposerShape: Equatable {
    let isExpanded: Bool
    let fieldWidth: CGFloat
    let fieldHeight: CGFloat
}

@Observable
private final class ComposerTyping {
    @ObservationIgnored var rendered: ComposerShape?
    private(set) var reshapes = 0

    func typed(_ shape: ComposerShape) {
        guard shape != rendered else { return }

        rendered = shape
        reshapes += 1
    }
}

private struct ConversationComposerLayout: Layout {
    static let inset: CGFloat = 10
    static let controlSize: CGFloat = 24
    private static let fieldTop: CGFloat = 12
    private static let fieldGap: CGFloat = 8

    var progress: CGFloat
    var fieldHeight: CGFloat
    let canAttach: Bool

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(progress, fieldHeight) }
        set { (progress, fieldHeight) = (newValue.first, newValue.second) }
    }

    static func fieldBounds(in width: CGFloat, isExpanded: Bool, canAttach: Bool) -> (leading: CGFloat, width: CGFloat) {
        let controlInset = controlSize + 2 * inset
        let leading: CGFloat = isExpanded ? inset : !canAttach ? 16 : controlInset
        let trailing: CGFloat = isExpanded ? inset : controlInset
        return (leading, max(0, width - leading - trailing))
    }

    private func blend(_ collapsed: CGFloat, _ expanded: CGFloat) -> CGFloat {
        collapsed + (expanded - collapsed) * progress
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews _: Subviews, cache _: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 400
        let collapsed = max(fieldHeight, Self.controlSize) + 2 * Self.inset
        let expanded = Self.fieldTop + fieldHeight + Self.fieldGap + Self.controlSize + Self.inset
        return CGSize(width: width, height: blend(collapsed, expanded))
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        let collapsed = Self.fieldBounds(in: bounds.width, isExpanded: false, canAttach: canAttach)
        let expanded = Self.fieldBounds(in: bounds.width, isExpanded: true, canAttach: canAttach)
        let controlsInset = Self.inset
        let controlsTop = bounds.maxY - controlsInset - Self.controlSize
        subviews[0].place(at: CGPoint(x: bounds.minX + controlsInset, y: controlsTop), anchor: .topLeading, proposal: .unspecified)
        let fieldY = blend(bounds.midY - fieldHeight / 2, bounds.minY + Self.fieldTop)
        let roomAboveControls = max(0, controlsTop - Self.fieldGap - fieldY)
        subviews[1].place(
            at: CGPoint(x: bounds.minX + blend(collapsed.leading, expanded.leading), y: fieldY),
            anchor: .topLeading,
            proposal: ProposedViewSize(width: blend(collapsed.width, expanded.width), height: progress > 0 && fieldHeight > Self.controlSize ? min(fieldHeight, roomAboveControls) : fieldHeight)
        )
        subviews[2].place(at: CGPoint(x: bounds.maxX - controlsInset, y: controlsTop), anchor: .topTrailing, proposal: .unspecified)
    }
}

private struct ConversationAttachmentTile: View {
    let file: URL
    let number: Int?
    let size: Double
    let radius: Double
    let remove: () -> Void
    @Environment(\.displayScale) private var displayScale
    @State private var image: NSImage?
    @State private var icon: NSImage?
    @State private var loadedFile: URL?

    var body: some View {
        let isImage = number != nil || UTType(filenameExtension: file.pathExtension)?.conforms(to: .image) == true

        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else if let icon, !isImage || loadedFile == file {
                Image(nsImage: icon)
                    .resizable()
                    .scaledToFit()
                    .padding(8)
                    .background(.quaternary)
            } else {
                Rectangle().fill(.quaternary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: radius))
        .task(id: file) {
            if isImage {
                // scaledToFill crops, so the bound leaves room for a 3:1 image
                let maxPixelSize = size * displayScale * 3
                image = await Task.detached { [file] in downsampledImage(contentsOf: file, maxPixelSize: maxPixelSize) }.value
            } else {
                image = nil
            }
            if image == nil {
                icon = await Task.detached { [file] in assertingOffMain { NSWorkspace.shared.icon(forFile: file.path) } }.value
            }
            loadedFile = file
        }
        .overlay(alignment: .bottomLeading) {
            if let number {
                ConversationImageTag(number: number)
                    .padding(4)
            }
        }
        .overlay(alignment: .topTrailing) {
            Button(action: remove) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 18, height: 18)
                    .background(.black.opacity(0.6), in: .circle)
                    .padding(4)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove \(file.lastPathComponent)")
        }
        .help(file.lastPathComponent)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(number.map { "Image \(String($0)), \(file.lastPathComponent)" } ?? file.lastPathComponent)
    }
}
