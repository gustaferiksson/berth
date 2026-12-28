import BerthCore
import BerthUI
import GhosttyTerminal
import OSLog
import SwiftUI

let conversationLog = Logger(subsystem: "dev.gustaf.berth", category: "conversation")
private let transcriptScrollLog = Logger(subsystem: "dev.gustaf.berth", category: "transcript-scroll")

struct ConversationView: View {
    private nonisolated struct UnresolvedWait: Equatable, Sendable {
        let sessionID: String
        let statusUpdatedAt: Double?
    }

    private final class ShownLive {
        var value: LiveSession?
    }

    let model: ConversationModel
    let tab: Tab

    @Environment(Store.self) private var store
    @Environment(\.ghosttyTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.conversationIsShown) private var isShown
    @AppStorage(GeneralSettings.reviewKey) private var isReviewEnabled = false
    @State private var position = ScrollPosition(edge: .bottom)
    @State private var scrollEpoch = 0
    @State private var visibleTranscriptRows: Set<String> = []
    @State private var scrollPin = ConversationScrollPin()
    @State private var isDropTargeted = false
    @State private var composerFocus = 0
    @State private var bar = ConversationBarHeight()
    @State private var now = Date.now
    @State private var detailObservation: (wait: UnresolvedWait, date: Date)?
    @FocusState private var isFocused: Bool
    @State private var selection: ConversationSelection
    @State private var expansion: ConversationExpansion
    @State private var revealing: Task<Void, Never>?
    @State private var shownLive = ShownLive()
    @State private var scroller = ConversationTranscriptScroller()
    @AppStorage(GeneralSettings.nativeTranscriptKey) private var usesNativeTranscript = true

    init(model: ConversationModel, tab: Tab) {
        self.model = model
        self.tab = tab
        let expansion = ConversationExpansion()
        _expansion = State(initialValue: expansion)
        _selection = State(initialValue: ConversationSelection(expansion: expansion) { [model] in model.turns })
    }

    private static let topMargin: CGFloat = 24

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        let harness = tab.agent.harness
        let live = isShown ? tab.sessionID.flatMap { store.liveBySession[$0] } : shownLive.value
        let isWorking = model.isWorking(with: live)
        let isBusy = isWorking || !model.queued.isEmpty
        let waitingFor: String?? = if case let .needsInput(reason)? = live?.activity { .some(reason) } else { nil }
        let since = tab.sessionID.flatMap { store.turnStarts[$0] } ?? model.turns.last?.prompt?.date
        let resolvedApproval = model.approval(for: live, harness: harness)
        let approval = resolvedApproval ?? (waitingFor == nil ? nil : .loading)
        let waiting = live.flatMap { $0.status == "waiting" ? (waitingFor: $0.waitingFor, since: $0.statusUpdatedAt) : nil }
        let parent = store.delegateParent(of: tab.id)
        let showsStart = parent == nil && model.hasLoaded && model.turns.isEmpty && model.queued.isEmpty && model.pending.isEmpty && approval == nil && waiting == nil
        let unresolvedWait = resolvedApproval == .loading ? live.map { UnresolvedWait(sessionID: $0.sessionId, statusUpdatedAt: $0.statusUpdatedAt) } : nil
        let detailObservedAt = detailObservation?.wait == unresolvedWait ? detailObservation?.date : nil
        let terminalReason = (harness.liveSource == .sessionFiles || live != nil) && model.hasLoaded ? ConversationFallback.terminalReason(live: live, approval: resolvedApproval, tabAge: now.timeIntervalSince(tab.opened), detailObservedAt: detailObservedAt, now: now) : nil
        let needsTerminal = isShown && terminalReason != nil

        let canDeny = harness.approvalKeys.deny == .escape || approval?.isPermission == true
        let denial = canDeny ? waiting : nil

        findable(keyboard(transcript(isWorking: isWorking, showsStatus: isBusy, waitingFor: waitingFor, since: since), approval: approval, waiting: waiting))
            .onChange(of: needsTerminal, initial: true) {
                guard needsTerminal, let terminalReason else { return }

                conversationLog.notice("showing the terminal, \(terminalReason, privacy: .public)")
                store.suspendConversation(tab.id)
            }
            .task(id: isShown ? live?.statusUpdatedAt : nil) {
                guard isShown else { return }

                now = .now
                try? await Task.sleep(for: .seconds(4.5))
                guard !Task.isCancelled else { return }

                now = .now
                try? await Task.sleep(for: .seconds(5.5))
                guard !Task.isCancelled else { return }

                now = .now
            }
            .onChange(of: unresolvedWait, initial: true) {
                detailObservation = unresolvedWait.map { (wait: $0, date: Date.now) }
                if harness.readApproval == nil, unresolvedWait != nil, let live { store.readScreenApproval(for: live) }
            }
            .task(id: detailObservedAt) {
                guard let detailObservedAt else { return }

                let remainingGrace = ConversationFallback.detailGrace + detailObservedAt.timeIntervalSinceNow
                try? await Task.sleep(for: .seconds(max(0, remainingGrace)))
                guard !Task.isCancelled else { return }

                now = .now
            }
            .onChange(of: live, initial: true) { if isShown { shownLive.value = live } }
            .onChange(of: live?.status) { if isShown { model.refresh() } }
            .overlay {
                ZStack {
                    if !model.hasLoaded {
                        ConversationSpinner()
                            .allowsHitTesting(false)
                    } else if showsStart {
                        ConversationWelcome(folderName: URL(filePath: tab.folder).lastPathComponent, harness: harness) { suggestion in
                            model.setText(suggestion)
                            composerFocus += 1
                        }
                        .modifier(ConversationBarInset(bar: bar, kind: .padding))
                        .transition(.opacity)
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: showsStart)
            }
            .overlay(alignment: .bottom) {
                ConversationBottomBar(
                    model: model,
                    tab: tab,
                    parent: parent,
                    live: live,
                    harness: harness,
                    canAttach: tab.agent.harness.supports(.attachments),
                    since: since,
                    isWorking: isBusy,
                    isActive: isBusy || waitingFor != nil,
                    scrollPin: scrollPin,
                    approval: approval,
                    waiting: waiting,
                    denial: denial,
                    bar: bar,
                    composerFocus: $composerFocus,
                    jump: { _ = scrollToLatest() },
                    answer: { _ = answer($0, waiting) },
                    answerAll: { steps in Task { await model.answer(steps, waitingFor: waiting?.waitingFor, since: waiting?.since) } },
                    deny: { _ = deny(denial) }
                )
            }
            .overlay {
                if parent == nil {
                    ConversationDropTarget(isTargeted: $isDropTargeted) { files in
                        guard tab.agent.harness.supports(.attachments) else { return }

                        model.append(files)
                        composerFocus += 1
                    }
                    .overlay {
                        if isDropTargeted, tab.agent.harness.supports(.attachments) {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.accentColor, lineWidth: 2)
                                .background(Color.accentColor.opacity(0.08), in: .rect(cornerRadius: 12))
                                .allowsHitTesting(false)
                        }
                    }
                }
            }
            .disabled(model.openSubagent != nil)
            .accessibilityHidden(model.openSubagent != nil)
            .overlay {
                if let subagent = model.openSubagent {
                    ConversationSubagentView(model: subagent) { model.openSubagent = nil }
                        .id(subagent.subagent.id)
                        .environment(\.conversationBackgroundWait, nil)
                        .environment(\.conversationIsCompacting, false)
                }
            }
            .environment(\.openAgentConversation, model.openAgentAction)
            .environment(\.conversationFolder, tab.cwd)
            .environment(\.conversationDelegates, ConversationDelegates(turns: model.turns, tab: tab))
            .environment(\.conversationWorkingLabel, model.workingLabel)
            .environment(\.conversationIsCompacting, live?.isCompacting == true)
            .environment(\.conversationBackgroundWait, model.backgroundWait(with: live))
            .environment(\.conversationAdvisorModel, model.advisorModel)
            .environment(\.conversationToolOutput, model.toolOutputAction)
            .environment(\.conversationForeground, model.foreground)
            .environment(\.conversationBackgroundTasks, isShown ? store.backgroundTasks : [])
            .environment(\.openURL, store.linkOpeningAction)
            .environment(\.promptImageLoader, model.promptImageAction)
            .environment(\.toolImageLoader, model.toolImageAction)
            .accessibilityLabel("Conversation")
            .task(id: isShown) {
                guard isShown else { return }

                await model.pollProcesses()
            }
    }

    private func transcript(isWorking: Bool, showsStatus: Bool, waitingFor: String??, since: Date?) -> some View {
        let placed = PendingPrompts.placingShells(PendingPrompts.unqueued(model.pending, queued: model.queued), among: model.turns)
        let liveScript = isWorking || waitingFor != nil ? Turn.liveScript(in: model.turns, running: model.runningScripts) : nil

        return Group {
            if usesNativeTranscript {
                nativeTranscript(placed: placed, isWorking: isWorking, showsStatus: showsStatus, waitingFor: waitingFor, since: since, liveScript: liveScript)
            } else {
                lazyTranscript(placed: placed, isWorking: isWorking, showsStatus: showsStatus, waitingFor: waitingFor, since: since, liveScript: liveScript)
            }
        }
        // Without its own group, SwiftUI reparents every row's view each time the tab hides or shows.
        .compositingGroup()
        .environment(\.conversationSelection, selection)
        .environment(\.conversationExpansion, expansion)
        #if DEBUG
        .onChange(of: conversationExpandsAll ? model.turns.map(\.id) : [], initial: true) { previous, current in
            guard conversationExpandsAll else { return }

            let seen = Set(previous == current ? [] : previous)
            expansion.expand(model.turns.filter { !seen.contains($0.id) })
        }
        #endif
        .onChange(of: ObjectIdentifier(model)) { selection = ConversationSelection(expansion: expansion) { [model] in model.turns } }
        #if DEBUG
        .onAppear {
            ConversationProbe.scrollToTurnBottom = { id in
                if usesNativeTranscript { scroller.view?.scroll(to: .turnBottom(id)) } else { position.scrollTo(id: id, anchor: .bottom) }
            }
        }
        .onDisappear {
            guard isShown else { return }

            ConversationProbe.scrollMetrics = nil
            ConversationProbe.visibleRows = 0
        }
        .onChange(of: isShown, initial: true) {
            guard isShown else { return }

            ConversationProbe.loadEarlier = { await loadEarlier() }
            ConversationProbe.scrollToTop = { scrollToTop() }
            ConversationProbe.scrollToLatest = { _ = scrollToLatest() }
        }
        #endif
    }

    private func turnView(_ turn: Turn, isWorking: Bool, waitingFor: String??, liveScript: ToolCall?) -> ConversationTurnView {
        let isCurrent = turn.id == model.turns.last?.id
        return ConversationTurnView(
            turn: turn,
            isFinished: !(isCurrent && (isWorking || waitingFor != nil)),
            isWorking: false,
            agent: tab.agent,
            waitingFor: isCurrent ? waitingFor : nil,
            since: nil,
            tasks: turn.parts.contains(where: \.isCards) ? model.tasks : [],
            details: model.details,
            reviewChanges: isReviewEnabled ? { store.showChanges(opening: $0) } : nil,
            liveScript: liveScript
        )
    }

    private func nativeTranscript(placed: (above: [String: [PendingPrompt]], dequeued: [PendingPrompt], rest: [PendingPrompt]), isWorking: Bool, showsStatus: Bool, waitingFor: String??, since: Date?, liveScript: ToolCall?) -> some View {
        let shell = { (id: String, command: String, date: Date?, isQueued: Bool) in
            ConversationTranscriptRow(id: id, content: .shell(RemoteEntry(id: "", kind: .prompt, text: command, name: "bash", command: command, date: date), isQueued: isQueued))
        }
        let pending = { (prompt: PendingPrompt) in
            let id = "pending:\(prompt.sentAt.timeIntervalSince1970)"
            return prompt.shellCommand.map { shell(id, $0, prompt.sentAt, false) } ?? ConversationTranscriptRow(id: id, content: .pending(prompt))
        }
        let opening = [
            model.earlierStart == nil ? nil : ConversationTranscriptRow(id: "earlier", content: .earlier(isLoading: model.isLoadingEarlier)),
            tab.sessionID.flatMap { store.handoffLinks[$0] }.map { ConversationTranscriptRow(id: "handoff", content: .handoff($0, target: tab.agent)) },
        ].compactMap(\.self)
        let turns = model.turns.flatMap { turn in
            (placed.above[turn.id] ?? []).map { ConversationTranscriptSection.row(pending($0)) } + [.turn(turnView(turn, isWorking: isWorking, waitingFor: waitingFor, liveScript: liveScript))]
        }
        let queued = model.queued.enumerated().map { index, prompt in
            if let command = PendingPrompts.queuedShellCommand(prompt, pending: model.pending) {
                shell("queued:\(index)", command, PendingPrompts.shellStart(of: command, recorded: nil, pending: model.pending, queued: model.queued), true)
            } else if let sent = PendingPrompts.sent(queued: prompt, in: model.pending) {
                ConversationTranscriptRow(id: "queued:\(index)", content: .pending(sent))
            } else {
                ConversationTranscriptRow(id: "queued:\(index)", content: .queued(prompt))
            }
        }
        let status = showsStatus ? [ConversationTranscriptRow(id: "status", gap: 14, content: .piece(.working(tab.agent, since: since)))] : []
        let closing = placed.dequeued.map(pending) + queued + placed.rest.map(pending) + status

        return ConversationTranscript(
            sections: opening.map { .row($0) } + turns + closing.map { .row($0) },
            scroller: scroller,
            pin: scrollPin,
            bar: bar,
            bottomMargin: model.pillTasks.isEmpty ? 16 : 58,
            openSource: { store.reveal(.session($0.sessionID)) },
            reviewChanges: isReviewEnabled ? { store.showChanges(opening: $0) } : nil,
            loadEarlier: { isAutomatic in
                guard !isAutomatic || !pausesAutoLoad else { return }

                Task { await loadEarlier() }
            }
        )
    }

    private func lazyTranscript(placed: (above: [String: [PendingPrompt]], dequeued: [PendingPrompt], rest: [PendingPrompt]), isWorking: Bool, showsStatus: Bool, waitingFor: String??, since: Date?, liveScript: ToolCall?) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                if model.earlierStart != nil {
                    ConversationEarlierRow(isLoading: model.isLoadingEarlier) { Task { await loadEarlier() } }
                }
                LazyVStack(alignment: .leading, spacing: 28) {
                    if let link = tab.sessionID.flatMap({ store.handoffLinks[$0] }) {
                        HandoffDivider(link: link, target: tab.agent.harness) { store.reveal(.session(link.sessionID)) }
                    }
                    ForEach(model.turns) { turn in
                        ForEach(placed.above[turn.id] ?? [], id: \.sentAt) { prompt in
                            ConversationPrompt(entry: RemoteEntry(id: "", kind: .prompt, text: prompt.shellCommand ?? "", name: "bash", command: prompt.shellCommand, date: prompt.sentAt), isShellRunning: true)
                        }
                        turnView(turn, isWorking: isWorking, waitingFor: waitingFor, liveScript: liveScript).equatable()
                            .modifier(TranscriptRowVisibility(id: turn.id, visibleRows: $visibleTranscriptRows, epoch: $scrollEpoch))
                    }
                    ForEach(placed.dequeued, id: \.sentAt) { prompt in
                        PendingPromptBubble(prompt: prompt)
                    }
                    ForEach(model.queued.enumerated(), id: \.offset) { _, prompt in
                        if let command = PendingPrompts.queuedShellCommand(prompt, pending: model.pending) {
                            ConversationPrompt(entry: RemoteEntry(id: "", kind: .prompt, text: command, name: "bash", command: command, date: PendingPrompts.shellStart(of: command, recorded: nil, pending: model.pending, queued: model.queued)), isShellRunning: true, isShellQueued: true)
                        } else if let sent = PendingPrompts.sent(queued: prompt, in: model.pending) {
                            PendingPromptBubble(prompt: sent)
                        } else {
                            QueuedPrompt(text: prompt)
                        }
                    }
                    ForEach(placed.rest, id: \.sentAt) { prompt in
                        if let command = prompt.shellCommand {
                            ConversationPrompt(entry: RemoteEntry(id: "", kind: .prompt, text: command, name: "bash", command: command, date: prompt.sentAt), isShellRunning: true)
                        } else {
                            PendingPromptBubble(prompt: prompt)
                        }
                    }
                    if showsStatus {
                        ConversationWorking(agent: tab.agent, since: since)
                            .font(.subheadline)
                            .foregroundStyle(theme.secondary)
                            .padding(.leading, 2)
                            // swiftlint:disable:next negative_padding - no controls, halves the stack spacing above the row
                            .padding(.top, -14)
                            .transition(.opacity)
                            #if DEBUG
                            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { ConversationProbe.statusRowTop = $0 }
                            .onDisappear { ConversationProbe.statusRowTop = nil }
                            #endif
                    }
                }
            }
            .frame(maxWidth: theme.messageWidth, alignment: .leading)
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity)
        }
        .contentMargins(.top, Self.topMargin, for: .scrollContent)
        .modifier(ConversationBarInset(bar: bar, kind: .scrollContent(extra: model.pillTasks.isEmpty ? 16 : 58)))
        .scrollPosition($position)
        .defaultScrollAnchor(.bottom)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: showsStatus)
        .scrollEdgeEffectHidden(true, for: .bottom)
        .onScrollGeometryChange(for: ConversationScrollState.self) { geometry in
            let viewport = ConversationScrollState.Viewport(geometry)
            return ConversationScrollState(
                height: viewport.content,
                isAtBottom: viewport.isAtBottom,
                isAtTop: viewport.offset <= 40 - geometry.contentInsets.top,
                blankViewport: viewport.isBlank(turns: model.turns.count) ? viewport : nil
            )
        } action: { old, new in
            if old.blankViewport == nil, let viewport = new.blankViewport {
                transcriptScrollLog.notice("blank viewport, snapping to bottom: offset \(Int(viewport.offset)) content \(Int(viewport.content)) container \(Int(viewport.container)) bottomInset \(Int(viewport.bottomInset)) session \(tab.sessionID ?? "-", privacy: .public) turns \(model.turns.count) last \(model.turns.last?.id ?? "-", privacy: .public) queued \(model.queued.count) pending \(model.pending.count)")
                position.scrollTo(edge: .bottom)
            }
            guard !old.hasSameLayout(as: new) else { return }

            if new.height != old.height, scrollPin.isAtBottom {
                if position.edge != .bottom { position.scrollTo(edge: .bottom) }
            } else { scrollPin.isAtBottom = new.isAtBottom }
            if new.isAtTop, !old.isAtTop, !new.isAtBottom, !pausesAutoLoad { Task { await loadEarlier() } }
        }
        #if DEBUG
        .onScrollGeometryChange(for: ConversationScrollState.Viewport.self) { ConversationScrollState.Viewport($0) } action: { _, viewport in
            ConversationProbe.scrollMetrics = viewport
        }
        #endif
        // swiftlint:disable:next rekeyed_subtree - TranscriptBlankRecovery increments scrollEpoch only when SwiftUI's ScrollView renders blank
        .id(scrollEpoch)
        .modifier(TranscriptBlankRecovery(logger: transcriptScrollLog, sessionID: tab.sessionID, turnCount: model.turns.count, lastTurnID: model.turns.last?.id, queuedCount: model.queued.count, pendingCount: model.pending.count, visibleRows: $visibleTranscriptRows, epoch: $scrollEpoch, position: $position))
        #if DEBUG
        .background { TranscriptVisibleRowsProbe(rows: $visibleTranscriptRows) }
        #endif
    }

    private func keyboard(_ content: some View, approval: PendingApproval?, waiting: (waitingFor: String?, since: Double?)?) -> some View {
        let isReadOnly = store.delegateParent(of: tab.id) != nil
        let isDraftEmpty = isReadOnly || model.isDraftEmpty
        let isActionable = approval?.isActionable ?? false
        let isQuestionSet = if case .questions? = approval { true } else { false }
        let focusesTranscript = isReadOnly || isActionable && isDraftEmpty && !isQuestionSet
        let keys = tab.agent.harness.approvalKeys
        let canDeny = keys.deny == .escape || approval?.isPermission == true

        return content
            .focusable()
            .focused($isFocused)
            .focusEffectDisabled()
            .onChange(of: isFocused) { store.isConversationTranscriptFocused = isFocused }
            .onDisappear { if isShown { store.isConversationTranscriptFocused = false } }
            .onKeyPress(.end) { scrollToLatest() }
            .onKeyPress(.home) {
                scrollToTop()
                return .handled
            }
            .onKeyPress(keys: [.pageUp, .pageDown], phases: [.down, .repeat]) { press in
                guard usesNativeTranscript, let view = scroller.view else { return .ignored }

                view.scrollPage(by: press.key == .pageUp ? -1 : 1)
                return .handled
            }
            .onKeyPress(.downArrow, phases: .down) { press in press.modifiers == .command ? scrollToLatest() : .ignored }
            .onKeyPress(.return) { isActionable && isDraftEmpty && !isQuestionSet ? answer(keys.approve, waiting) : .ignored }
            .onKeyPress(.escape) { isActionable && canDeny ? deny(waiting) : .ignored }
            .onKeyPress(characters: .decimalDigits, phases: .down) { press in
                guard case let .question(_, options, _)? = approval, isDraftEmpty, let digit = Int(press.characters), (1...options.count).contains(digit) else { return .ignored }

                return answer(RemoteKey(rawValue: "digit\(digit)") ?? .digit1, waiting)
            }
            .onKeyPress(phases: [.down, .repeat]) { press in
                let scalars = press.characters.unicodeScalars
                guard isShown, !isReadOnly, press.modifiers.isSubset(of: .shift), !scalars.isEmpty, scalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7F && !(0xF700...0xF8FF).contains($0.value) }) else { return .ignored }

                model.draft.text += press.characters
                composerFocus += 1
                return .handled
            }
            .onChange(of: isShown ? store.conversationFocusRequests : nil, initial: true) {
                guard isShown, store.launcherMode == nil, store.sidebarSegment.itemKind == nil else { return }

                if focusesTranscript { isFocused = true } else { composerFocus += 1 }
            }
            .onChange(of: isReadOnly || isActionable) {
                guard isShown, store.launcherMode == nil, store.sidebarSegment.itemKind == nil else { return }

                if focusesTranscript { isFocused = true } else { composerFocus += 1 }
            }
    }

    private func answer(_ key: RemoteKey, _ waiting: (waitingFor: String?, since: Double?)?) -> KeyPress.Result {
        guard isShown, let waiting else { return .ignored }

        model.answer(key, waitingFor: waiting.waitingFor, since: waiting.since)
        return .handled
    }

    private func deny(_ waiting: (waitingFor: String?, since: Double?)?) -> KeyPress.Result {
        guard isShown, let waiting else { return .ignored }

        model.answer(.escape, waitingFor: waiting.waitingFor, since: waiting.since)
        composerFocus += 1
        return .handled
    }

    private var pausesAutoLoad: Bool {
        #if DEBUG
        ConversationProbe.pausesAutoLoad
        #else
        false
        #endif
    }

    private func loadEarlier() async {
        guard model.earlierStart != nil, !model.isLoadingEarlier, let anchor = model.turns.first?.id else { return }

        await model.showEarlier()
        if !usesNativeTranscript { position.scrollTo(id: anchor, anchor: .top) }
    }

    private func findable(_ content: some View) -> some View {
        let find = isShown ? store.conversationFind : nil

        return content
            .safeAreaInset(edge: .top, spacing: 0) {
                if find != nil, model.openSubagent == nil {
                    ConversationFindBar()
                        .padding(.vertical, 8)
                }
            }
            .onChange(of: find?.query) { runFind() }
            .onChange(of: find?.steps) { old, new in if let old, let new { runFind(steps: new - old) } }
            .onChange(of: find == nil) { if find == nil { selection.endFind() } }
            .onChange(of: model.turns.map(\.id)) { if find != nil { runFind(keepingCurrent: true) } }
            .onChange(of: expansion.keys) { if find != nil { runFind(keepingCurrent: true) } }
            .onChange(of: isShown) {
                guard !isShown else { return }

                store.conversationFind = nil
                isFocused = false
            }
            .onDisappear { if isShown { store.conversationFind = nil } }
    }

    private func runFind(steps: Int = 0, keepingCurrent: Bool = false) {
        guard isShown, let find = store.conversationFind else { return }

        if steps > 0 {
            let selected = (0..<steps).reduce(find.selected) { _, _ in selection.stepFind(backwards: find.isBackwards) }
            store.conversationFind?.selected = selected
        } else {
            let result = selection.find(find.query, keepingCurrent: keepingCurrent)
            store.conversationFind?.total = result.total
            store.conversationFind?.selected = result.selected
        }
        guard !keepingCurrent else { return }

        revealing?.cancel()
        revealing = Task {
            guard let turn = selection.currentFindTurn, !selection.revealFindMatch() else { return }

            if usesNativeTranscript, let item = selection.currentFindItem { scroller.view?.scroll(to: .item(item)) } else { position.scrollTo(id: turn, anchor: .top) }
            for _ in 0..<20 {
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled, !selection.revealFindMatch() else { return }
            }
        }
    }

    private func scrollToTop() {
        if usesNativeTranscript { scroller.view?.scroll(to: .top) } else { position.scrollTo(edge: .top) }
    }

    private func scrollToLatest() -> KeyPress.Result {
        guard !usesNativeTranscript else {
            scroller.view?.jumpToBottom(animated: !reduceMotion)
            return .handled
        }

        withAnimation(.easeOut(duration: 0.15)) { position.scrollTo(edge: .bottom) }
        scrollPin.isAtBottom = true
        return .handled
    }
}

struct PendingPromptBubble: View {
    let prompt: PendingPrompt

    var body: some View {
        let id = "pending:\(prompt.sentAt.timeIntervalSince1970)"
        ConversationPrompt(entry: RemoteEntry(id: id, kind: .prompt, text: prompt.text, images: prompt.images.isEmpty ? nil : prompt.images, imageNumbers: prompt.imageNumbers), expansionID: id)
            .opacity(0.5)
    }
}

struct QueuedPrompt: View {
    let text: String

    var body: some View {
        ConversationPrompt(entry: RemoteEntry(id: text, kind: .prompt, text: text), expansionID: "queued:\(text)")
            .opacity(0.5)
    }
}

@Observable
final class ConversationScrollPin {
    var isAtBottom = true
}

struct ConversationScrollState: Equatable {
    struct Viewport: Equatable {
        let offset: CGFloat
        let content: CGFloat
        let container: CGFloat
        let bottomInset: CGFloat
        let isAtBottom: Bool

        func isBlank(turns: Int) -> Bool {
            TranscriptScroll.isBlank(turns: turns, offset: offset, content: content, container: container, bottomInset: bottomInset)
        }
    }

    let height: CGFloat
    let isAtBottom: Bool
    var isAtTop = false
    var blankViewport: Viewport?

    func hasSameLayout(as other: Self) -> Bool {
        height == other.height && isAtBottom == other.isAtBottom && isAtTop == other.isAtTop
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.hasSameLayout(as: rhs) && (lhs.blankViewport == nil) == (rhs.blankViewport == nil)
    }
}

extension ConversationScrollState.Viewport {
    init(_ geometry: ScrollGeometry) {
        self.init(
            offset: geometry.contentOffset.y,
            content: geometry.contentSize.height,
            container: geometry.containerSize.height,
            bottomInset: geometry.contentInsets.bottom,
            isAtBottom: geometry.visibleRect.maxY >= geometry.contentSize.height + geometry.contentInsets.bottom - 40
        )
    }
}

struct ConversationEarlierRow: View {
    let isLoading: Bool
    let load: () -> Void

    var body: some View {
        Color.clear
            .frame(height: 0)
            .overlay(alignment: .bottom) {
                Button("Show Earlier", action: load)
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                    .disabled(isLoading)
                    .overlay { if isLoading { ProgressView().controlSize(.small) } }
            }
    }
}

struct ConversationTurnView: View, Equatable {
    let turn: Turn
    let isFinished: Bool
    let isWorking: Bool
    let agent: Agent
    let waitingFor: String??
    let since: Date?
    let tasks: [RemoteTask]
    let details: [String: ToolCallDetails]
    let reviewChanges: (([String]) -> Void)?
    var liveScript: ToolCall?

    // details are derived from the turn's calls
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.turn == rhs.turn && lhs.isFinished == rhs.isFinished && lhs.isWorking == rhs.isWorking && lhs.agent == rhs.agent && lhs.waitingFor == rhs.waitingFor
            && lhs.since == rhs.since && lhs.tasks == rhs.tasks && lhs.liveScript == rhs.liveScript && (lhs.reviewChanges == nil) == (rhs.reviewChanges == nil)
    }

    var pieces: [ConversationTurnPiece] {
        let parts = if let liveScript {
            turn.parts.compactMap { part -> TurnPart? in
                guard case let .work(calls) = part else { return part }

                let remaining = calls.filter { $0.id != liveScript.id }
                return remaining.isEmpty ? nil : .work(remaining)
            }
        } else {
            turn.parts
        }
        let workCount = parts.count { $0.isWork }
        let openCall = isFinished ? nil : turn.openCall
        let partPieces = parts.map { part -> ConversationTurnPiece in
            let view = ConversationPartView(part: part, tasks: tasks, details: details, openCall: part.id == parts.last?.id ? openCall : nil, isWaiting: waitingFor != nil)
            guard case let .work(calls) = part, !turn.isInterrupted, calls.first?.isFailed != true else { return .part(view) }

            let live = calls.last.flatMap { $0.id == openCall?.id ? $0 : nil }
            let state: ConversationToolState = live == nil ? .finished : waitingFor != nil ? .waiting : .running
            return .fold(view, label: foldLabel(calls: calls, live: live, workCount: workCount), state: state, images: calls.flatMap { $0.result?.imageRefs ?? [] })
        }
        let notice = turn.notice.flatMap { notice in turn.noticeSymbol.map { ConversationTurnPiece.notice(notice, symbol: $0) } }
        let prompt = turn.prompt.map { ConversationTurnPiece.prompt($0, selectionID: "prompt:\(turn.id)", isShellRunning: turn.parts.isEmpty) }
        let script = isFinished ? nil : liveScript.map { ConversationTurnPiece.part(ConversationPartView(part: .work([$0]), tasks: [], details: details, openCall: $0, isWaiting: false)) }
        let changes = isFinished && !turn.isInterrupted ? turn.fileChanges.map { ConversationTurnPiece.changedFiles($0) } : nil
        let opening: [ConversationTurnPiece?] = [turn.isCompaction ? .compaction : nil, notice, prompt]
        let closing: [ConversationTurnPiece?] = [script, changes, turn.isInterrupted ? .interrupted : nil, isWorking ? .working(agent, since: since) : nil]
        return opening.compactMap(\.self) + partPieces + closing.compactMap(\.self)
    }

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        VStack(alignment: .leading, spacing: 14) {
            ForEach(pieces) { ConversationTurnPieceView(piece: $0, reviewChanges: reviewChanges) }
        }
    }

    private func foldLabel(calls: [ToolCall], live: ToolCall?, workCount: Int) -> String {
        if let live {
            return waitingFor != nil ? (live.use.name == "AskUserQuestion" ? "Waiting for your answer" : "Waiting for approval") : "\(live.verb.present) \(live.subject)"
        }

        guard isFinished, workCount == 1 else { return ToolCall.summary(of: calls) }

        return turn.duration.map { "Worked for \($0.formatted(elapsedFormat))" } ?? "Worked"
    }
}

enum ConversationTurnPiece: Equatable, Identifiable {
    case compaction
    case notice(RemoteEntry, symbol: String)
    case prompt(RemoteEntry, selectionID: String, isShellRunning: Bool)
    case part(ConversationPartView)
    case fold(ConversationPartView, label: String, state: ConversationToolState, images: [RemoteImageRef])
    case changedFiles(FileChanges)
    case interrupted
    case working(Agent, since: Date?)

    var id: String {
        switch self {
        case .compaction: "compaction"
        case .notice: "notice"
        case .prompt: "prompt"
        case let .part(view), let .fold(view, _, _, _): "part:\(view.part.id)"
        case .changedFiles: "changes"
        case .interrupted: "interrupted"
        case .working: "working"
        }
    }

    var selectionID: String? {
        switch self {
        case let .prompt(_, selectionID, _): selectionID
        case let .part(view): if case let .reply(entry) = view.part { "reply:\(entry.id)" } else { nil }
        default: nil
        }
    }
}

struct ConversationTurnPieceView: View {
    let piece: ConversationTurnPiece
    let reviewChanges: (([String]) -> Void)?

    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        switch piece {
        case .compaction:
            HStack(spacing: 12) {
                Rectangle().fill(.separator).frame(height: 1)
                Text("Conversation compacted")
                    .font(.subheadline)
                    .foregroundStyle(theme.secondary)
                    .fixedSize()
                Rectangle().fill(.separator).frame(height: 1)
            }

        case let .notice(notice, symbol):
            ConversationNoticeRow(notice: notice, symbol: symbol)

        case let .prompt(entry, selectionID, isShellRunning):
            ConversationPrompt(entry: entry, selectionID: selectionID, isShellRunning: isShellRunning)

        case let .part(view):
            view.equatable()

        case let .fold(view, label, state, images):
            ConversationFold(id: view.part.id, label: label, state: state, images: images) { view.equatable() }

        case let .changedFiles(changes):
            changedFiles(changes)

        case .interrupted:
            Label("Interrupted", systemImage: "stop.circle")
                .font(.subheadline)
                .foregroundStyle(theme.secondary)

        case let .working(agent, since):
            ConversationWorking(agent: agent, since: since)
                .font(.subheadline)
                .foregroundStyle(theme.secondary)
                .padding(.leading, 2)
        }
    }

    private func changedFiles(_ changes: FileChanges) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "plus.forwardslash.minus")
                .accessibilityHidden(true)
                .foregroundStyle(theme.secondary)
            Text("\(changes.files) changed \(changes.files == 1 ? "file" : "files")")
            if let added = changes.added, let removed = changes.removed {
                Text(verbatim: "+\(added)")
                    .foregroundStyle(theme.working)
                Text(verbatim: "−\(removed)")
                    .foregroundStyle(theme.closed)
            }
            if let reviewChanges {
                Button("Review Changes") { reviewChanges(changes.paths) }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
            }
        }
        .font(.subheadline.monospacedDigit())
        .padding(.leading, 2)
    }
}

private struct ConversationNoticeRow: View {
    let notice: RemoteEntry
    let symbol: String

    @Environment(\.conversationExpansion) private var expansion
    @Environment(\.ghosttyTheme) private var theme

    private var state: ConversationRowState? { expansion?.row(notice.id) }

    var body: some View {
        if state?.isExpanded == true {
            row(lineLimit: nil, hasToggle: true)
        } else {
            ViewThatFits(in: .horizontal) {
                row(lineLimit: nil, hasToggle: false).fixedSize(horizontal: true, vertical: false)
                row(lineLimit: 1, hasToggle: true)
            }
        }
    }

    private func row(lineLimit: Int?, hasToggle: Bool) -> some View {
        let isExpanded = state?.isExpanded == true
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol)
                .accessibilityHidden(true)
            Text(notice.text).lineLimit(lineLimit).textSelection(.enabled)
            if let detail = notice.detail { Text(detail).opacity(0.7).textSelection(.enabled) }
            if hasToggle {
                Spacer(minLength: 0)
                Button(isExpanded ? "Show less" : "Show full text", systemImage: "chevron.right") {
                    withAnimation(.smooth(duration: 0.2)) { state?.isExpanded.toggle() }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .pointerStyle(.link)
                .font(.system(size: 10, weight: .semibold))
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                .help(isExpanded ? "Show less" : "Show full text")
            }
        }
        .font(.subheadline)
        .foregroundStyle(theme.secondary)
    }
}

struct ConversationPartView: View, Equatable {
    let part: TurnPart
    let tasks: [RemoteTask]
    let details: [String: ToolCallDetails]
    let openCall: ToolCall?
    let isWaiting: Bool

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.part == rhs.part && lhs.tasks == rhs.tasks && lhs.openCall == rhs.openCall && lhs.isWaiting == rhs.isWaiting
    }

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        switch part {
        case let .reply(entry):
            ConversationReply(text: entry.text, selectionID: "reply:\(entry.id)", isError: entry.isError)

        case let .work(calls):
            VStack(alignment: .leading, spacing: 8) {
                ForEach(calls) { call in
                    ConversationToolRow(call: call, details: details[call.id] ?? call.details, state: call.id == openCall?.id ? (isWaiting ? .waiting : .running) : .finished)
                }
            }

        case let .cards(calls):
            VStack(alignment: .leading, spacing: 8) {
                ForEach(calls) { call in
                    if call.kind == .delegate {
                        ConversationDelegateCard(call: call, isOpen: call.id == openCall?.id)
                            .padding(.leading, markerWidth)
                    } else {
                        ConversationTaskRow(call: call, task: tasks.first { $0.id == call.use.toolID || ($0.toolUseID != nil && $0.toolUseID == call.use.toolID) || (call.use.date != nil && $0.started == call.use.date && $0.title == call.cardTitle) })
                    }
                }
            }
        }
    }
}

private struct ConversationFold<Content: View>: View {
    let id: String
    let label: String
    let state: ConversationToolState
    let images: [RemoteImageRef]
    @ViewBuilder let content: Content

    @Environment(\.ghosttyTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.conversationExpansion) private var expansion

    var body: some View {
        let row = expansion?.row("fold:\(id)")
        let isExpanded = row?.isExpanded == true
        VStack(alignment: .leading, spacing: 14) {
            Button {
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.2)) { row?.isExpanded.toggle() }
            } label: {
                ConversationFoldLabel(label: label, state: state, isExpanded: isExpanded)
            }
            .buttonStyle(.plain)
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
            if isExpanded {
                content
                    .padding(.leading, 14)
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .fill(theme.foreground.opacity(0.14))
                            .frame(width: 1)
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
            } else {
                ConversationToolImages(refs: images)
            }
        }
        .clipped()
    }
}

private struct ConversationFoldLabel: View {
    let label: String
    let state: ConversationToolState
    let isExpanded: Bool

    @Environment(\.ghosttyTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            if state == .running, !reduceMotion {
                ConversationSpinner(color: theme.secondary)
            } else {
                Text(verbatim: state == .waiting ? "!" : "✻")
                    .foregroundStyle(state == .waiting ? theme.needsYou : theme.secondary)
                    .accessibilityHidden(true)
            }
            Text(label)
                .lineLimit(1)
                .monospacedDigit()
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                .accessibilityHidden(true)
        }
        .font(theme.conversationFont(-1))
        .foregroundStyle(theme.secondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(theme.foreground.opacity(isHovered ? 0.1 : 0.05), in: .capsule)
        .contentShape(.capsule)
        .onHover { isHovered = $0 }
    }
}

private struct ConversationStatusBar: View {
    let agent: Agent
    let since: Date?
    let isWorking: Bool
    let tasks: [RemoteTask]
    let model: ConversationModel
    let scrollPin: ConversationScrollPin
    let showsTasks: Bool
    let setShowsTasks: (Bool) -> Void
    let jump: () -> Void

    @Environment(\.ghosttyTheme) private var theme
    @Namespace private var glassNamespace
    @FocusState private var isTaskPanelFocused: Bool
    private let pillTransition = AnyTransition.opacity.combined(with: .scale(scale: 0.92))

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        let isAtBottom = scrollPin.isAtBottom
        // swiftlint:disable:next glass_in_content - floating status controls over the scrolling transcript
        GlassEffectContainer(spacing: 0) {
            HStack(alignment: .bottom, spacing: 10) {
                if isWorking, !isAtBottom {
                    ConversationWorking(agent: agent, since: since)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        // swiftlint:disable:next glass_in_content - floating working pill above the composer
                        .glassEffect(in: .capsule)
                        .transition(pillTransition)
                }
                if !tasks.isEmpty {
                    taskControl
                }
                if !isAtBottom {
                    Button(action: jump) {
                        Image(systemName: "arrow.down")
                            .frame(width: 31, height: 31)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    // swiftlint:disable:next glass_in_content - floating jump-to-latest control above the composer
                    .glassEffect(.regular.interactive(), in: .circle)
                    .disabled(showsTasks)
                    .allowsHitTesting(!showsTasks)
                    .accessibilityLabel("Jump to Latest")
                    .help("Jump to Latest (⌘↓)")
                    .transition(pillTransition)
                }
            }
        }
        .font(.subheadline)
        .animation(.easeOut(duration: 0.15), value: isAtBottom)
        .animation(.easeOut(duration: 0.15), value: isWorking)
        .animation(.easeOut(duration: 0.15), value: tasks.isEmpty)
    }

    @ViewBuilder private var taskControl: some View {
        if showsTasks {
            VStack(alignment: .leading, spacing: 0) {
                taskHeader
                ConversationTaskList(tasks: tasks, model: model, close: { setShowsTasks(false) })
            }
            .frame(width: 320)
            .fixedSize(horizontal: false, vertical: true)
            .background {
                Color.clear
                    .contentShape(.rect(cornerRadius: 20))
                    .onTapGesture {}
                    .accessibilityHidden(true)
            }
            .focusable()
            .focusEffectDisabled()
            .focused($isTaskPanelFocused)
            .onAppear { isTaskPanelFocused = true }
            .onExitCommand { setShowsTasks(false) }
            // swiftlint:disable:next glass_in_content - floating tasks popover above the composer
            .glassEffect(in: .rect(cornerRadius: 20))
            .glassEffectID("tasks", in: glassNamespace)
            .glassEffectTransition(.matchedGeometry)
        } else {
            taskHeader
                // swiftlint:disable:next glass_in_content - floating tasks pill above the composer
                .glassEffect(.regular.interactive(), in: .capsule)
                .glassEffectID("tasks", in: glassNamespace)
                .glassEffectTransition(.matchedGeometry)
        }
    }

    private var taskHeader: some View {
        let kinds = [RemoteTask.agent, RemoteTask.shell, RemoteTask.monitor, RemoteTask.terminal].compactMap { kind in tasks.first { $0.kind == kind } }

        return Button { setShowsTasks(!showsTasks) } label: {
            HStack(spacing: 8) {
                ForEach(kinds, id: \.kind) { task in
                    Image(systemName: task.symbol)
                        .accessibilityHidden(true)
                }
                Text(RemoteTask.summary(of: tasks))
                    .lineLimit(1)
                Image(systemName: "chevron.up")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(theme.secondary)
                    .rotationEffect(.degrees(showsTasks ? 180 : 0))
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: showsTasks ? .infinity : nil, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled(showsTasks)
        .accessibilityValue(showsTasks ? "Expanded" : "Collapsed")
    }
}

private struct ConversationTaskList: View {
    let tasks: [RemoteTask]
    let model: ConversationModel
    let close: () -> Void

    @Environment(\.ghosttyTheme) private var theme
    @Environment(Store.self) private var store

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        VStack(alignment: .leading, spacing: 2) {
            ForEach(tasks) { task in
                let delegateID = UUID(uuidString: task.id).flatMap { store.delegateStates[$0]?.parentTab == model.tabID ? $0 : nil }
                let stoppable = delegateID == nil && (task.kind == RemoteTask.agent || task.kind == RemoteTask.monitor) ? store.backgroundTask(matching: task.id).flatMap { background in store.subagentStop(for: background).map { (background, $0) } } : nil
                HStack(spacing: 8) {
                    ConversationAgentButton(isAgent: task.kind == RemoteTask.agent, agentID: task.id, toolUseID: task.id, title: task.title, beforeOpen: close, taskID: task.id, delegateID: delegateID, terminalID: task.kind == RemoteTask.terminal ? UUID(uuidString: task.id) : nil) {
                        HStack(spacing: 10) {
                            Image(systemName: task.symbol)
                                .foregroundStyle(task.kind == RemoteTask.agent ? theme.conversationAgentTint(for: .running) : theme.secondary)
                                .frame(width: 20)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(verbatim: task.title)
                                    .lineLimit(1)
                                Text(verbatim: task.agentType ?? task.kindName)
                                    .font(.caption)
                                    .foregroundStyle(theme.secondary)
                            }
                            Spacer(minLength: 12)
                            ConversationElapsed(since: task.started)
                                .font(.caption)
                                .foregroundStyle(theme.secondary)
                        }
                        .padding(.leading, 8)
                        .padding(.vertical, 6)
                        .accessibilityElement(children: .combine)
                    }
                    if let delegateID {
                        StopButton(title: "Stop Delegate") { store.stopDelegate(delegateID) }
                            .help("Stop Delegate")
                    } else if task.kind == RemoteTask.terminal, let terminalID = UUID(uuidString: task.id) {
                        StopButton(title: "Stop Terminal") { store.close(terminalID, stopsTask: true) }
                            .help("Stop Terminal")
                    } else if model.processShellIDs.contains(task.id) {
                        StopButton(title: "Stop Shell") { model.stopProcessShell(task.id) }
                            .help("Stop Shell")
                    } else if task.kind == RemoteTask.shell, store.backgroundTask(matching: task.id).map(store.canStop) == true {
                        StopButton(title: "Stop Shell") { store.stopBackgroundTask(task.id) }
                            .help("Stop Shell")
                    } else if let (background, mode) = stoppable {
                        StopButton(title: mode.title) { store.stopSubagent(background) }
                            .help(mode.title)
                    } else {
                        Color.clear.frame(width: 20, height: 20)
                    }
                }
                .padding(.trailing, 8)
                #if DEBUG
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { ConversationProbe.taskRows[task.id] = $0 }
                #endif
                .modifier(PopoverRowHover())
            }
            if let selectable = tasks.first(where: { !model.processShellIDs.contains($0.id) }) {
                Divider()
                    .padding(.vertical, 4)
                Button {
                    close()
                    store.showTasksPane(selecting: selectable.id)
                } label: {
                    Text("Show Background Tasks")
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .modifier(PopoverRowHover())
                .focusEffectDisabled()
            }
        }
        .padding([.horizontal, .bottom], 8)
        .transaction { $0.animation = nil }
    }

    private struct StopButton: View {
        let title: String
        let action: () -> Void

        @Environment(\.ghosttyTheme) private var theme
        @State private var isHovering = false

        var body: some View {
            Button(title, systemImage: "stop.circle", action: action)
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .foregroundStyle(isHovering ? .red : theme.secondary)
                .frame(width: 20, height: 20)
                .onHover { isHovering = $0 }
        }
    }
}

private extension PendingApproval {
    var isPermission: Bool {
        if case .permission = self { true } else { false }
    }

    var isActionable: Bool {
        switch self {
        case .permission, .question, .questions, .plan: true
        case .loading, .unrepresentable: false
        }
    }
}

@Observable
final class ConversationBarHeight {
    var height: CGFloat = 0
}

private struct ConversationBarInset: ViewModifier {
    enum Kind {
        case padding
        case scrollContent(extra: CGFloat)
    }

    let bar: ConversationBarHeight
    let kind: Kind

    func body(content: Content) -> some View {
        if case let .scrollContent(extra) = kind {
            content.contentMargins(.bottom, bar.height + extra, for: .scrollContent)
        } else {
            content.padding(.bottom, bar.height)
        }
    }
}

private struct ConversationDelegateBar: View {
    let parent: Tab
    let model: ConversationModel
    let isWorking: Bool
    @Environment(Store.self) private var store
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        let title = parent.title(terminalTitle: parent.label.title, sessionTitle: store.sessionTitle(of: parent))
        let open = Button("Open Parent", systemImage: "arrow.up.left") { store.activate(.tab(parent.id)) }

        HStack {
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text("Delegated by \(title)")
                        .lineLimit(1)
                        .foregroundStyle(theme.secondary)
                        .frame(idealWidth: 160, maxWidth: .infinity, alignment: .leading)
                    open.labelStyle(.titleOnly)
                }
                open.labelStyle(.titleOnly)
                open.labelStyle(.iconOnly)
            }
            .help("Open \(title)")
            if isWorking {
                Button("Stop", systemImage: "stop.fill", action: model.interrupt)
                    .labelStyle(.iconOnly)
                    .help("Stop")
            }
            Menu("More", systemImage: "ellipsis") {
                Button("Take Over") { store.control.takeOver(model.tabID) }
            }
            .labelStyle(.iconOnly)
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.vertical, 6)
    }
}

private struct ConversationBottomBar: View {
    let model: ConversationModel
    let tab: Tab
    let parent: Tab?
    let live: LiveSession?
    let harness: Harness
    let canAttach: Bool
    let since: Date?
    let isWorking: Bool
    let isActive: Bool
    let scrollPin: ConversationScrollPin
    let approval: PendingApproval?
    let waiting: (waitingFor: String?, since: Double?)?
    let denial: (waitingFor: String?, since: Double?)?
    let bar: ConversationBarHeight
    @Binding var composerFocus: Int
    let jump: () -> Void
    let answer: (RemoteKey) -> Void
    let answerAll: ([RemoteQuestion.Step]) -> Void
    let deny: () -> Void

    @Environment(Store.self) private var store
    @Environment(\.ghosttyTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.conversationIsShown) private var isShown
    @State private var branch: ReviewBranchSummary?
    @State private var showsTasks = conversationShowsTasksExpanded

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        let tasks = model.pillTasks
        let presentsTasks = showsTasks && !tasks.isEmpty

        bar(tasks: tasks, presentsTasks: presentsTasks)
            .background(alignment: .bottom) {
                LinearGradient(colors: [.clear, theme.background ?? Color(nsColor: .textBackgroundColor)], startPoint: .top, endPoint: .bottom)
                    .allowsHitTesting(false)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .background {
                if presentsTasks {
                    Color.clear
                        .contentShape(.rect)
                        .onTapGesture { setShowsTasks(false) }
                        .accessibilityHidden(true)
                        .transition(.identity)
                }
            }
            .onChange(of: tasks.isEmpty) { if tasks.isEmpty { setShowsTasks(false) } }
            #if DEBUG
            .onAppear { ConversationProbe.expandTasks = { setShowsTasks(true) } }
            #endif
            .task(id: isShown ? [tab.folder, String(isWorking)] : nil) {
                while isShown, !Task.isCancelled {
                    let summary = await ReviewGit.branchSummary(in: tab.folder)
                    guard !Task.isCancelled else { return }

                    branch = summary
                    try? await Task.sleep(for: .seconds(20))
                }
            }
    }

    private func setShowsTasks(_ showsTasks: Bool) {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) { self.showsTasks = showsTasks }
    }

    private func bar(tasks: [RemoteTask], presentsTasks: Bool) -> some View {
        let isShell = tab.kind == .shell || harness.supports(.bashMode) && model.draftStartsWithBang

        return VStack(spacing: 10) {
            if let approval, approval.isActionable || approval == .loading {
                ConversationApprovalCard(
                    approval: approval,
                    harness: harness,
                    since: waiting?.since.map { Date(timeIntervalSince1970: $0 / 1000) },
                    answer: answer,
                    answerAll: answerAll,
                    deny: denial == nil ? nil : deny,
                    declineWithMessage: parent == nil ? { composerFocus += 1 } : nil,
                    showTerminal: { AppAction.showTerminal.perform(on: store) }
                )
                .transition(.blurReplace)
            }
            if isShown, waiting == nil, model.isTurnOpen, harness.readApproval != nil || !harness.supports(.approvals) {
                TimelineView(.periodic(from: .now, by: 5)) { timeline in
                    if timeline.date.timeIntervalSince(model.lastChange) > 20 {
                        HStack {
                            Text("Still working, or waiting for you in the terminal.")
                            Button("Show Terminal") { AppAction.showTerminal.perform(on: store) }
                                .buttonStyle(.plain)
                                .pointerStyle(.link)
                        }
                        .font(.caption)
                        .foregroundStyle(theme.secondary)
                    }
                }
            }
            if let target = store.pendingHandoffs[tab.id] {
                HandoffPendingRow(source: harness, target: target.harness, launch: Binding(get: { store.handoffLaunch[tab.id] ?? LaunchChoice(agent: target) }, set: { store.handoffLaunch[tab.id] = $0 }), store: store, warning: model.handoffWarning, handOffAnyway: { Task { await model.handOffAnyway() } }, cancel: {
                    model.handoffWarning = nil
                    store.pendingHandoffs[tab.id] = nil
                })
                .transition(.blurReplace)
            }
            VStack(spacing: 2) {
                if let parent {
                    ConversationDelegateBar(parent: parent, model: model, isWorking: isWorking)
                } else {
                    ConversationComposer(model: model, folder: tab.folder, harness: harness, canAttach: canAttach, isShell: isShell, isWorking: isWorking, blocksSending: model.blocksSending(with: live), waiting: denial, focusRequest: composerFocus)
                }
                SessionStatusBar(model: model, tab: tab, live: live, harness: harness, isShell: isShell, isWorking: isWorking, isWaiting: waiting != nil, summary: branch)
            }
        }
        .frame(maxWidth: theme.messageWidth)
        .padding(.horizontal, 18)
        .padding(.bottom, 8)
        .allowsHitTesting(!presentsTasks)
        .background(alignment: .top) {
            ConversationStatusBar(agent: tab.agent, since: since, isWorking: isWorking, tasks: tasks, model: model, scrollPin: scrollPin, showsTasks: presentsTasks, setShowsTasks: setShowsTasks, jump: jump)
                .alignmentGuide(.top) { $0[.bottom] + 10 }
        }
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bar.height = $0 }
        .animation(.smooth(duration: 0.2), value: isActive)
        .animation(.smooth(duration: 0.2), value: approval)
        .animation(.smooth(duration: 0.2), value: store.pendingHandoffs[tab.id])
    }
}

#if DEBUG
private struct TranscriptVisibleRowsProbe: View {
    @Binding var rows: Set<String>

    var body: some View {
        Color.clear.onChange(of: rows.count, initial: true) { ConversationProbe.visibleRows = rows.count }
    }
}
#endif
