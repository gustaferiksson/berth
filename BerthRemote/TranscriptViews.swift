import SwiftUI
import UIKit
import UniformTypeIdentifiers

#if DEBUG
let expandsWork = UserDefaults.standard.bool(forKey: "snapshotExpanded")
let expandsCalls = UserDefaults.standard.bool(forKey: "snapshotExpandedCalls")
let focusesAndExpands = UserDefaults.standard.bool(forKey: "snapshotFocusAndExpand")
#else
let expandsWork = false
let expandsCalls = false
let focusesAndExpands = false
#endif

private struct NoticeRow: View {
    let notice: RemoteEntry
    let symbol: String

    @State private var isExpanded = false

    var body: some View {
        if isExpanded {
            toggleRow(lineLimit: nil)
        } else {
            ViewThatFits(in: .horizontal) {
                row(lineLimit: nil).fixedSize(horizontal: true, vertical: false)
                toggleRow(lineLimit: 1)
            }
        }
    }

    private func toggleRow(lineLimit: Int?) -> some View {
        Button {
            withAnimation(.smooth(duration: 0.2)) { isExpanded.toggle() }
        } label: {
            row(lineLimit: lineLimit, showsChevron: true)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint(isExpanded ? "Shows less" : "Shows the full text")
    }

    private func row(lineLimit: Int?, showsChevron: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol)
                .accessibilityHidden(true)
            Text(notice.text).lineLimit(lineLimit)
            if let detail = notice.detail { Text(detail).opacity(0.7) }
            if showsChevron {
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .accessibilityHidden(true)
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
    }
}

struct TurnView: View {
    let sessionID: String
    let turn: Turn
    let isFinished: Bool
    let isWorking: Bool
    let turnStartedAt: Date?
    let liveCall: LiveCall?
    let openChanges: (() -> Void)?

    @Environment(\.agentTint) private var agentTint
    @State private var showsWork = false
    @ScaledMetric(relativeTo: .subheadline) private var iconWidth = 22

    var body: some View {
        let lastWork = turn.parts.lastIndex { if case .work = $0 { true } else { false } }
        let folded = isFinished && !turn.isInterrupted ? lastWork.map { turn.parts[...$0] } : nil
        let foldedCards = folded?.flatMap { part -> [ToolCall] in
            guard case let .cards(calls) = part else { return [] }

            return calls
        } ?? []

        VStack(alignment: .leading, spacing: 16) {
            if turn.isCompaction {
                HStack(spacing: 12) {
                    Rectangle().fill(.separator).frame(height: 1)
                    Text("Conversation compacted")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                    Rectangle().fill(.separator).frame(height: 1)
                }
            }
            if let notice = turn.notice, let symbol = turn.noticeSymbol {
                NoticeRow(notice: notice, symbol: symbol)
            }
            if let prompt = turn.prompt {
                PromptBubble(entry: prompt)
            }
            if let folded {
                DisclosureGroup(isExpanded: $showsWork) {
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(folded) { part in
                            if !part.isCards { TurnPartView(sessionID: sessionID, part: part, liveCall: nil) }
                        }
                    }
                } label: {
                    Label {
                        Text(turn.duration.map { "Worked for \($0.formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow)))" } ?? "Worked")
                    } icon: {
                        Text(verbatim: "✻")
                            .foregroundStyle(agentTint)
                    }
                }
                .disclosureGroupStyle(WorkDisclosureStyle())
            }
            if let folded, !showsWork {
                let refs = folded.flatMap { part -> [RemoteImageRef] in
                    guard case let .work(calls) = part else { return [] }

                    return calls.flatMap { $0.result?.imageRefs ?? [] }
                }
                if !refs.isEmpty { ToolImageRow(refs: refs) }
            }
            if !foldedCards.isEmpty {
                TaskCards(calls: foldedCards, sessionID: sessionID, liveCall: nil)
            }
            ForEach(turn.parts[(folded?.endIndex ?? 0)...]) { TurnPartView(sessionID: sessionID, part: $0, liveCall: liveCall) }
            if folded != nil, !turn.fileEdits.isEmpty {
                ChangedFilesCard(edits: turn.fileEdits, openChanges: openChanges)
            }
            if turn.isInterrupted {
                Label("Interrupted", systemImage: "stop.circle")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if isWorking {
                WorkingStatus(sessionID: sessionID, since: turnStartedAt ?? turn.prompt?.date)
            }
        }
        .labelReservedIconWidth(iconWidth)
        #if DEBUG
        .task { await expandForSnapshot() }
        #endif
    }

    #if DEBUG
    private func expandForSnapshot() async {
        guard focusesAndExpands, isFinished else { return }

        try? await Task.sleep(for: .seconds(6))
        for _ in 0..<4 {
            showsWork.toggle()
            print("snapshotFocusAndExpand: \(turn.id) showsWork \(showsWork)")
            try? await Task.sleep(for: .seconds(1.5))
        }
    }
    #endif
}

private struct WorkDisclosureStyle: DisclosureGroupStyle {
    var isPill = true

    func makeBody(configuration: Configuration) -> some View {
        WorkDisclosure(configuration: configuration, isPill: isPill)
    }
}

private struct WorkDisclosure: View {
    let configuration: DisclosureGroupStyleConfiguration
    let isPill: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .subheadline) private var iconWidth = 16

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.2)) { configuration.isExpanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    configuration.label
                        .multilineTextAlignment(.leading)
                        .labelReservedIconWidth(iconWidth)
                    Image(systemName: "chevron.forward")
                        .font(.caption2.weight(.semibold))
                        .rotationEffect(.degrees(configuration.isExpanded ? 90 : 0))
                        .accessibilityHidden(true)
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.horizontal, isPill ? 12 : 0)
                .padding(.vertical, isPill ? 7 : 0)
                .background(.fill.quaternary.opacity(isPill ? 1 : 0), in: .rect(cornerRadius: 18, style: .continuous))
                .contentShape(Rectangle().inset(by: -5))
            }
            .buttonStyle(.plain)
            .accessibilityValue(configuration.isExpanded ? "Expanded" : "Collapsed")
            if configuration.isExpanded {
                configuration.content
                    .padding(.leading, 14)
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .fill(.quaternary)
                            .frame(width: 1)
                    }
            }
        }
    }
}

private struct WorkingStatus: View {
    let sessionID: String
    let since: Date?

    @Environment(RemoteClient.self) private var client
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.agentTint) private var agentTint
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .subheadline) private var glyphWidth = 16

    var body: some View {
        let agent = client.groups.lazy.flatMap(\.sessions).first { $0.id == sessionID }?.agent
        let isClaude = agent == nil || agent?.name == RemoteAgent.legacyClaude.name
        let frames = isClaude ? ["\u{B7}", "✢", "✳\u{FE0E}", "✶", "✻", "✽", "✻", "✶", "✳\u{FE0E}", "✢"] : ["⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"]
        let interval = isClaude ? 0.12 : 0.08

        HStack(spacing: 8) {
            TimelineView(.animation(minimumInterval: interval, paused: reduceMotion || scenePhase != .active)) { context in
                Text(verbatim: reduceMotion ? frames[4] : frames[Int(context.date.timeIntervalSinceReferenceDate / interval) % frames.count])
            }
            .foregroundStyle(agentTint)
            .frame(width: glyphWidth)
            .accessibilityHidden(true)
            Text("Working")
            if let since {
                ElapsedText(since: since)
                    .foregroundStyle(.secondary)
            }
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }
}

struct QueuedPrompt: View {
    let text: String

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            PromptBubble(entry: RemoteEntry(id: text, kind: .prompt, text: text), isQueued: true)
            Label("Queued", systemImage: "clock")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

struct PendingPromptBubble: View {
    let prompt: PendingPrompt
    let attachments: [Attachment]
    let canRetry: Bool
    let retry: () -> Void
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            if attachments.isEmpty, let command = prompt.shellCommand {
                PromptBubble(entry: RemoteEntry(id: "", kind: .prompt, text: command, name: "bash", command: command), isShellRunning: !prompt.isFailed)
            } else {
                PromptBubble(entry: RemoteEntry(id: "", kind: .prompt, text: prompt.text), attachments: attachments)
                    .opacity(0.6)
            }
            if prompt.isFailed {
                HStack(spacing: 4) {
                    Text("Not sent")
                        .foregroundStyle(.secondary)
                    Button(action: retry) {
                        Text("Retry")
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(.rect)
                    }
                    .disabled(!canRetry)
                    Button(action: dismiss) {
                        Image(systemName: "xmark")
                            .foregroundStyle(.secondary)
                            .frame(width: 44, height: 44)
                            .contentShape(.rect)
                    }
                    .accessibilityLabel("Dismiss")
                }
                .font(.footnote)
            }
        }
    }
}

private struct TurnPartView: View {
    let sessionID: String
    let part: TurnPart
    let liveCall: LiveCall?

    @Environment(\.agentTint) private var agentTint

    var body: some View {
        switch part {
        case let .reply(entry):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: "●")
                    .font(.caption2)
                    .foregroundStyle(entry.isError ? Color.yellow : agentTint)
                    .accessibilityHidden(true)
                if entry.isError {
                    Text(entry.text)
                } else {
                    MarkdownText(text: entry.text)
                }
            }
            .foregroundStyle(entry.isError ? Color.yellow : Color.primary)

        case let .work(calls):
            WorkGroupView(calls: calls, liveCall: liveCall)

        case let .cards(calls):
            TaskCards(calls: calls, sessionID: sessionID, liveCall: liveCall)
        }
    }
}

private struct PromptBubble: View {
    let entry: RemoteEntry
    var isQueued = false
    var attachments: [Attachment]?
    var isShellRunning = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var isExpanded = false
    @State private var isOutputExpanded = false
    @State private var viewerStart: ViewerImage?
    @ScaledMetric(relativeTo: .subheadline) private var markerWidth = 16
    @ScaledMetric(relativeTo: .caption2) private var imageTagDescent = 2.0
    @ScaledMetric(relativeTo: .subheadline) private var mentionTagDescent = 4.0

    var body: some View {
        if entry.name == "bash" {
            shell
        } else if entry.name == RemoteEntry.delegateResultName {
            delegateResult
        } else {
            promptBubble
        }
    }

    private var delegateResult: some View {
        Label(entry.text, systemImage: "arrow.turn.down.left")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
    }

    private var promptBubble: some View {
        let uploads = PendingPrompts.uploadPath
        let files = attachments?.filter { $0.thumbnail == nil }.map(\.name) ?? entry.text.matches(of: uploads).map { String($0.output.1) }
        let images = attachments?.compactMap(\.thumbnail) ?? entry.images ?? []
        let text = (attachments == nil ? entry.text.replacing(uploads, with: "") : entry.text).trimmingCharacters(in: .whitespacesAndNewlines)
        let lineLimit = 20
        let moreLines = text.count(where: \.isNewline) + 1 - lineLimit
        let split = PromptTextPart.split(text)
        let numbers = imageNumbers(parts: split, count: images.count)
        let parts = split.allSatisfy { if case .image = $0 { true } else { false } } && !images.isEmpty ? [] : split
        let viewerImages = images.enumerated().map { ViewerImage(id: String($0.offset), data: $0.element) }
        let showsText = !parts.isEmpty
        let bubble = UnevenRoundedRectangle(topLeadingRadius: 20, bottomLeadingRadius: 20, bottomTrailingRadius: 4, topTrailingRadius: 20, style: .continuous)

        return VStack(alignment: .trailing, spacing: 6) {
            if !images.isEmpty {
                HStack(spacing: 6) {
                    ForEach(images.enumerated(), id: \.offset) { index, data in
                        let number = numbers[index]
                        if let image = UIImage(data: data), image.size.width > 0, image.size.height > 0 {
                            let scale = min(200 / image.size.width, 120 / image.size.height)
                            Button { viewerStart = viewerImages[index] } label: {
                                Image(uiImage: image)
                                    .resizable()
                                    .frame(width: image.size.width * scale, height: image.size.height * scale)
                                    .clipShape(.rect(cornerRadius: 8, style: .continuous))
                                    .overlay(alignment: .bottomLeading) {
                                        PromptImageTag(number: number)
                                            .padding(4)
                                    }
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("Opens the image full screen")
                            .accessibilityLabel("Image \(String(number))")
                        }
                    }
                }
            }
            ForEach(files.enumerated(), id: \.offset) { _, name in
                Label(name, systemImage: "doc.fill")
                    .font(.subheadline.monospaced())
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background { RoundedRectangle(cornerRadius: 14).fill(Color(SyntaxPalette.prompt)) }
            }
            if showsText {
                VStack(alignment: .leading, spacing: 0) {
                    promptText(parts, text: text)
                        .lineLimit(moreLines > 0 && !isExpanded ? lineLimit : nil)
                        .textSelection(.enabled)
                    if moreLines > 0 {
                        Button { isExpanded.toggle() } label: {
                            Text(isExpanded ? "Show less" : "Show ^[\(moreLines) more line](inflect: true)")
                                .font(.caption)
                                .foregroundStyle(Color.secondary)
                                .frame(minHeight: 44)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.borderless)
                    }
                    if entry.name == "slash", entry.shellOutput?.isEmpty == false {
                        shellOutput
                            .font(.subheadline.monospaced())
                            .padding(.top, 4)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background { bubble.fill(Color(SyntaxPalette.prompt)) }
            }
        }
        .opacity(isQueued ? 0.6 : 1)
        .fullScreenCover(item: $viewerStart) { ImageViewer(images: viewerImages, start: $0) }
        .task { if UserDefaults.standard.bool(forKey: "snapshotOpenImageViewer") { viewerStart = viewerImages.first } }
        .containerRelativeFrame(.horizontal, alignment: .trailing) { length, _ in min(length, SessionView.readableWidth) * 0.85 }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func imageNumbers(parts: [PromptTextPart], count: Int) -> [Int] {
        if let numbers = entry.imageNumbers, numbers.count == count { return numbers }

        let references = parts.compactMap { part -> Int? in
            if case let .image(_, number) = part { return number }
            return nil
        }
        return references.count == count ? references : (0..<count).map { $0 + 1 }
    }

    private func promptText(_ parts: [PromptTextPart], text: String) -> Text {
        if entry.name == "slash", let command = entry.command, text.hasPrefix(command) {
            let name = Text(verbatim: command).font(.body.monospaced())
            let args = Text(verbatim: String(text.dropFirst(command.count)))
            return Text("\(name)\(args)")
        }
        var pending = (entry.mentions ?? [])[...]
        return parts.reduce(into: Text(verbatim: "")) { result, part in
            switch part {
            case let .text(value):
                var rest = value
                while let mention = pending.first, !mention.token.isEmpty, let range = rest.range(of: mention.token) {
                    result = Text("\(result)\(Text(verbatim: String(rest[..<range.lowerBound])))\(inlineMentionTag(mention))")
                    rest = rest[range.upperBound...]
                    pending.removeFirst()
                }
                result = Text("\(result)\(Text(verbatim: String(rest)))")

            case let .image(token, number):
                result = Text("\(result)\(inlineImageTag(token: token, number: number))")

            case let .pasted(value):
                let pasted = Text(verbatim: String(value)).font(.subheadline.monospaced()).foregroundStyle(.secondary)
                result = Text("\(result)\(pasted)")
            }
        }
    }

    private func inlineImageTag(token: Substring, number: Int) -> Text {
        let renderer = ImageRenderer(content: PromptImageTag(number: number)
            .environment(\.colorScheme, colorScheme)
            .environment(\.dynamicTypeSize, dynamicTypeSize))
        renderer.scale = displayScale
        guard let image = renderer.uiImage else { return Text(verbatim: String(token)) }

        return Text(Image(uiImage: image).renderingMode(.original))
            .baselineOffset(-imageTagDescent - 2)
            .accessibilityLabel(Text("Image \(String(number))"))
    }

    private func inlineMentionTag(_ mention: RemoteMention) -> Text {
        let renderer = ImageRenderer(content: PromptMentionTag(mention: mention)
            .environment(\.colorScheme, colorScheme)
            .environment(\.dynamicTypeSize, dynamicTypeSize))
        renderer.proposedSize = ProposedViewSize(width: 200, height: nil)
        renderer.scale = displayScale
        guard let image = renderer.uiImage else { return Text(verbatim: mention.token) }

        return Text(Image(uiImage: image).renderingMode(.original))
            .baselineOffset(-mentionTagDescent)
            .accessibilityLabel(Text(verbatim: mention.name))
    }

    private var shell: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: "!")
                    .foregroundStyle(.pink)
                    .frame(width: markerWidth, alignment: .leading)
                    .accessibilityHidden(true)
                Text(verbatim: entry.text)
                    .textSelection(.enabled)
                if isShellRunning, entry.shellOutput == nil, entry.shellError == nil {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("Running")
                }
            }
            shellOutput
        }
        .font(.subheadline.monospaced())
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var shellOutput: some View {
        let output = entry.shellOutput.map { $0.isEmpty ? [] : $0.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) } ?? []
        let errors = entry.shellError.map { $0.isEmpty ? [] : $0.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) } ?? []
        let lines = output.map { (text: $0, isError: false) } + errors.map { (text: $0, isError: true) }
        let moreLines = lines.count - 4

        if !lines.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: "⎿")
                    .foregroundStyle(.secondary)
                    .frame(width: markerWidth, alignment: .leading)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(lines.prefix(isOutputExpanded ? lines.count : 4).enumerated(), id: \.offset) { _, line in
                        Text(verbatim: line.text.isEmpty ? " " : String(line.text))
                            .foregroundStyle(line.isError ? Color.red.opacity(0.8) : .secondary)
                            .textSelection(.enabled)
                    }
                    if moreLines > 0 {
                        Button { isOutputExpanded.toggle() } label: {
                            Text(isOutputExpanded ? "Show less" : "Show ^[\(moreLines) more line](inflect: true)")
                                .font(.caption)
                                .foregroundStyle(Color.secondary)
                                .frame(minHeight: 44)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
            .padding(.leading, markerWidth)
        }
    }
}

struct PromptImageTag: View {
    let number: Int

    var body: some View {
        Text(verbatim: "#\(number)")
            .font(.caption2.weight(.bold))
            .foregroundStyle(.primary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color(.systemBackground).opacity(0.85), in: .capsule)
    }
}

private struct PromptMentionTag: View {
    let mention: RemoteMention

    var body: some View {
        let fileExtension = URL(filePath: mention.name).pathExtension
        let type = UTType(filenameExtension: fileExtension)
        let symbol = if !mention.exists {
            "doc.questionmark"
        } else if mention.isDirectory {
            "folder"
        } else if type?.conforms(to: .image) == true {
            "photo"
        } else if type?.conforms(to: .pdf) == true {
            "doc.richtext"
        } else {
            "doc.text"
        }

        return HStack(spacing: 4) {
            Image(systemName: symbol)
                .accessibilityHidden(true)
            Text(verbatim: mention.name)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .font(.subheadline)
        .foregroundStyle(.primary)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Color.accentColor.opacity(0.14), in: .capsule)
        .opacity(mention.exists ? 1 : 0.55)
    }
}

struct MarkdownText: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(MarkdownBlock.blocks(in: text).enumerated(), id: \.offset) { _, block in
                MarkdownBlockView(block: block)
            }
        }
        .textSelection(.enabled)
    }
}

private struct MarkdownBlockView: View {
    let block: MarkdownBlock

    var body: some View {
        let text = InlineMarkdown(source: block.lines.joined(separator: "\n"))

        switch block.kind {
        case .paragraph:
            text
                .frame(maxWidth: .infinity, alignment: .leading)

        case let .heading(level):
            text
                .font(level == 1 ? .title2.bold() : level == 2 ? .title3.bold() : .headline)
                .padding(.top, 6)

        case let .item(marker, depth):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(marker)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                text
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, CGFloat(depth) * 18)

        case let .code(language):
            CodeBox(text: block.lines.joined(separator: "\n"), language: language)

        case .table:
            MarkdownTable(lines: block.lines)

        case .quote:
            text
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 12)
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(.secondary.opacity(0.5))
                        .frame(width: 3)
                }
        }
    }
}

private struct InlineMarkdown: View {
    let source: String

    var body: some View {
        let text = MarkdownBlock.linkedInline(source)

        Text(text.runs.reduce(into: text) { result, run in
            guard run.inlinePresentationIntent?.contains(.code) == true else { return }

            result[run.range].swiftUI.foregroundColor = Color(SyntaxPalette.inlineCode)
        })
    }
}

private struct MarkdownTable: View {
    let lines: [String]

    var body: some View {
        let rows = lines
            .map { $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "|")).components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) } }
            .filter { row in !row.allSatisfy { $0.allSatisfy { "-: ".contains($0) } } }

        ScrollView(.horizontal) {
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
                ForEach(rows.enumerated(), id: \.offset) { index, row in
                    GridRow {
                        ForEach(row.enumerated(), id: \.offset) { _, cell in
                            InlineMarkdown(source: cell)
                                .bold(index == 0)
                        }
                    }
                    if index < rows.count - 1 {
                        Divider()
                    }
                }
            }
            .font(.subheadline)
            .padding(12)
        }
        .scrollIndicators(.hidden)
        .background(.fill.quaternary, in: .rect(cornerRadius: 12))
    }
}

struct CodeBox: View {
    let text: String
    var language = ""
    var syntax: String?
    var tint: Color?
    var maxHeight: CGFloat = .infinity

    @AppStorage("conversationCodeSize") private var codeSize = "medium"
    // swiftlint:disable:next geometry_state - measured height of the text, changes with the content
    @State private var height: CGFloat = 0
    @State private var isCopied = false

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                if !language.isEmpty {
                    Text(language)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.top, 10)
                }
                ScrollView(maxHeight.isFinite ? [.horizontal, .vertical] : .horizontal) {
                    HighlightedText(text: text, language: syntax ?? language)
                        .font((codeSize == "small" ? Font.caption : codeSize == "large" ? .callout : .footnote).monospaced())
                        .lineSpacing(1)
                        .textSelection(.enabled)
                        .padding(12)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                }
                .frame(height: maxHeight.isFinite ? min(height, maxHeight) : nil)
                .scrollIndicators(.hidden)
            }

            Button {
                UIPasteboard.general.string = text
                isCopied = true
                Task {
                    try? await Task.sleep(for: .seconds(1.5))
                    isCopied = false
                }
            } label: {
                Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isCopied ? "Copied" : "Copy")
            .sensoryFeedback(.success, trigger: isCopied) { _, copied in copied }
        }
        .textSelection(.disabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.map { AnyShapeStyle($0.opacity(0.12)) } ?? AnyShapeStyle(.fill.quaternary), in: .rect(cornerRadius: 12))
    }
}

private struct WorkGroupView: View {
    let calls: [ToolCall]
    let liveCall: LiveCall?

    @Environment(\.agentTint) private var agentTint
    @State private var isExpanded = expandsWork

    var body: some View {
        let live = calls.last.flatMap { $0.id == liveCall?.id ? $0 : nil }
        let done = live == nil ? calls : Array(calls.dropLast())

        VStack(alignment: .leading, spacing: 10) {
            if done.count > 1 {
                DisclosureGroup(isExpanded: $isExpanded) {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(done) { ToolCallRow(call: $0, live: nil, isNested: true) }
                    }
                } label: {
                    Label {
                        Text(ToolCall.summary(of: done))
                    } icon: {
                        Text(verbatim: "✻")
                            .foregroundStyle(done.contains { $0.result?.isError == true } ? .red : agentTint)
                    }
                }
                .disclosureGroupStyle(WorkDisclosureStyle())
                if !isExpanded {
                    let refs = done.flatMap { $0.result?.imageRefs ?? [] }
                    if !refs.isEmpty { ToolImageRow(refs: refs) }
                }
            } else {
                ForEach(done) { ToolCallRow(call: $0, live: nil) }
            }
            if let live {
                ToolCallRow(call: live, live: liveCall)
            }
        }
    }
}

private struct ToolCallRow: View {
    let call: ToolCall
    let live: LiveCall?
    var isNested = false

    @State private var isExpanded = expandsCalls
    @Environment(\.agentTint) private var agentTint
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isError = call.result?.isError == true
        let isWaiting = live == .waiting(call.id)
        let tint: Color = switch call.kind {
        case .command, .script: .green
        case .read, .search: .blue
        case .edit: .orange
        case .web, .worktree: .teal
        case .agent, .delegate, .workflow: .indigo
        case .skill, .mcp: .purple
        default: .secondary
        }
        let verb = Text(live == nil ? call.verb.past : isWaiting ? (call.use.name == "AskUserQuestion" ? "Waiting for your answer" : "Waiting for approval") : call.verb.present).fontWeight(isWaiting ? .semibold : nil)
        let subject = Text(call.subject).font([.command, .read, .edit, .search, .other].contains(call.kind) ? .subheadline.monospaced() : .subheadline)
        let description = [.command, .agent].contains(call.kind) ? call.use.detail.flatMap { $0.isEmpty ? nil : $0 } : nil
        let fixed: String? = switch call.use.name {
        case "Poll": "Waiting"
        case "REPL": call.use.detail.flatMap { $0.isEmpty ? nil : $0 } ?? "Running a script"
        default: nil
        }
        let title = fixed.map { Text(verbatim: $0) } ?? description.map { isWaiting ? Text("\(verb) \($0)") : Text($0) } ?? Text("\(verb) \(subject)")

        VStack(alignment: .leading, spacing: 8) {
            DisclosureGroup(isExpanded: $isExpanded) {
                ToolCallDetail(call: call)
            } label: {
                Label {
                    title
                        .lineLimit(1)
                } icon: {
                    if case .running = live, !reduceMotion {
                        ProgressView()
                            .controlSize(.small)
                    } else if case .waiting = live {
                        Text(verbatim: "!")
                            .fontWeight(.bold)
                            .foregroundStyle(.orange)
                    } else if isError {
                        Image(systemName: "xmark.circle")
                            .foregroundStyle(.red)
                            .accessibilityLabel("Failed")
                    } else if isNested {
                        Image(systemName: call.kind.icon)
                            .foregroundStyle(tint)
                    } else {
                        Text(verbatim: "✻")
                            .foregroundStyle(agentTint)
                    }
                }
            }
            .disclosureGroupStyle(WorkDisclosureStyle(isPill: !isNested))
            if let issues = call.issueCount, issues > 0 {
                Label("\(issues) new \(issues == 1 ? "issue" : "issues")", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            if let refs = call.result?.imageRefs {
                ToolImageRow(refs: refs)
            }
        }
    }
}

private struct ToolCallDetail: View {
    let call: ToolCall

    @Environment(RemoteClient.self) private var client

    var body: some View {
        let toolID = call.use.toolID
        let load = toolID.flatMap { client.toolOutput($0) }
        let loaded: RemoteToolOutput? = if case let .loaded(output)? = load { output } else { nil }
        let hunks = call.result?.isError == false ? call.result?.hunks : nil

        VStack(alignment: .leading, spacing: 8) {
            if let command = call.use.command {
                CodeBox(text: command, syntax: "bash")
            } else if let hunks {
                VStack(spacing: 0) {
                    ForEach(EditHunk.rows(of: hunks)) { row in
                        DiffLine(row: row, highlighted: nil)
                    }
                }
                .background(.fill.quaternary)
                .clipShape(.rect(cornerRadius: 12))
            } else if let newText = loaded?.newText ?? call.use.newText {
                VStack(spacing: 0) {
                    ForEach(EditHunk(old: loaded?.oldText ?? call.use.oldText, new: newText).rows) { row in
                        DiffLine(row: row, highlighted: nil)
                    }
                }
                .background(.fill.quaternary)
                .clipShape(.rect(cornerRadius: 12))
                if loaded == nil { ShowAllRow(hidden: call.use.hiddenCharacters, toolID: toolID, load: load) }
            } else if call.kind != .agent, let detail = call.use.detail ?? (call.kind == .other ? call.use.text : nil) {
                Text(detail)
                    .font([.search, .web, .other].contains(call.kind) ? .footnote.monospaced() : .footnote)
                    .foregroundStyle(.secondary)
            }
            if let result = call.result, !result.text.isEmpty, call.kind != .edit || result.isError {
                CodeBox(text: loaded?.text ?? result.text, tint: result.isError ? .red : nil, maxHeight: 240)
                if loaded?.text == nil { ShowAllRow(hidden: result.hiddenCharacters, toolID: toolID, load: load) }
            }
        }
    }
}

private struct ShowAllRow: View {
    let hidden: Int
    let toolID: String?
    let load: RemoteClient.ToolOutputLoad?

    @Environment(RemoteClient.self) private var client

    var body: some View {
        if hidden > 0 {
            HStack(spacing: 8) {
                Text("\(hidden.formatted()) more characters")
                    .foregroundStyle(.secondary)
                if load == .loading {
                    ProgressView()
                        .controlSize(.small)
                } else if let toolID, client.features.contains(RemoteToolOutputFeature.name) {
                    Button(load == .failed ? "Try Again" : "Show All") { client.loadToolOutput(toolID) }
                        .buttonStyle(.borderless)
                } else {
                    Text("Update Berth on your Mac to see the rest")
                        .foregroundStyle(.tertiary)
                }
            }
            .font(.caption)
        }
    }
}
