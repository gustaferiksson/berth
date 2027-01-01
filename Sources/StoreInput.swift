import BerthCore
import Foundation
import GhosttyTerminal
import os

enum InputOutcome: Equatable {
    case sent
    case refused(String)
}

@MainActor private var seededModes: [Tab.ID: ModeTracking] = [:]

extension Store {
    func composerDraft(for id: Tab.ID) -> ComposerDraft {
        if let draft = composerDrafts[id] { return draft }

        let draft = ComposerDraft()
        composerDrafts[id] = draft
        return draft
    }

    func draftPrompt(_ prompt: String, in id: Tab.ID) {
        let composer = composerDraft(for: id)
        var draft = composer.value
        draft.text = draft.text.isEmpty ? prompt : draft.text + "\n" + prompt
        composer.replace(with: draft)
        if selectedTabID == id, launcherMode == nil { conversationFocusRequests += 1 }
    }

    private static let openFirst = "Open the session in a tab first, so the message wasn’t sent"

    func submit(_ text: String, files: [URL], toUnclaimedTab tabID: Tab.ID) async -> InputOutcome {
        let key = tabID.uuidString
        guard !submittingSessions.contains(key) else { return .refused("The previous message is still being sent or the session is starting, so this one wasn’t sent") }

        submittingSessions.insert(key)
        defer { submittingSessions.remove(key) }

        guard let opened = tabs.first(where: { $0.id == tabID }), opened.sessionID == nil, opened.agent.harness.claimsNewSession else { return .refused("The session has already started, so the message wasn’t sent. Try again.") }

        return await deliver(text, files: files, to: opened) {
            if let refusal = refusalWhileWaiting(key) { return refusal }

            return opened.agent == .codex && CodexRunState(title: opened.label.title) == nil ? .refused("Codex hasn’t started yet, so the message wasn’t sent") : nil
        }
    }

    private func deliver(_ text: String, files: [URL], to opened: Tab, refusal: () -> InputOutcome?) async -> InputOutcome {
        let remaining = 5 - Date.now.timeIntervalSince(opened.opened)
        if remaining > 0 { try? await Task.sleep(for: .seconds(remaining)) }

        return await typeAndSend(text, files: files, in: opened, settlesText: true) {
            guard !Task.isCancelled else { return .refused("Message cancelled") }
            guard tabs.contains(where: { $0.id == opened.id }) else { return .refused(Self.openFirst) }

            return refusal()
        }
    }

    private func typeAndSend(_ text: String, files attached: [URL], in tab: Tab, settlesText: Bool, refusal: () -> InputOutcome?) async -> InputOutcome {
        func refused() -> InputOutcome? {
            refusalElsewhere(tab).map(InputOutcome.refused) ?? refusal()
        }

        if let refused = refused() { return refused }

        let terminal = tab.input
        guard terminal.isReady else { return .refused("The session’s terminal isn’t ready, so the message wasn’t sent") }

        let files: [URL]
        do { files = try await copied(attached, to: tab) } catch {
            return .refused("\((error as? MachineConnection.UploadFailure)?.message ?? error.localizedDescription) The message wasn’t sent.")
        }

        let images = files.filter(ConversationDraft.isImage)
        let others = files.filter { !images.contains($0) }.map { "@\($0.path)" }
        let parts = text.split(separator: /\[Image #\d+\]/, omittingEmptySubsequences: false).map(String.init)
        let isInline = !images.isEmpty && parts.count == images.count + 1
        let message = (others + [isInline ? parts[0] : text]).filter { !$0.isEmpty }.joined(separator: " ")
        lastKeyInput = .now
        for (index, image) in images.enumerated() {
            if let refused = refused() { return refused }

            if isInline { type(index == 0 ? message : parts[index], into: terminal) }
            terminal.paste(text: image.path)
            try? await Task.sleep(for: .milliseconds(500))
        }
        if let refused = refused() { return refused }

        type(isInline ? parts[images.count] : images.isEmpty ? message : " \(message)", into: terminal)
        if settlesText || !images.isEmpty { try? await Task.sleep(for: .milliseconds(300)) }
        if let refused = refused() { return refused }

        lastKeyInput = .now
        terminal.sendKey(TerminalKeyPress(.enter))
        return .sent
    }

    private func refusalElsewhere(_ tab: Tab) -> String? {
        guard let connection = tab.remote?.connection, connection.state != .connected else { return nil }

        return "\(connection.machine.name) isn’t connected, so nothing was sent"
    }

    private func copied(_ files: [URL], to tab: Tab) async throws -> [URL] {
        guard let connection = tab.remote?.connection else { return files }

        var copies: [URL] = []
        for file in files {
            let path = if let place = MachinePath.split(file.path) { place.path } else { try await connection.upload(file) }
            copies.append(URL(filePath: path))
        }
        return copies
    }

    private func type(_ text: String, into terminal: any TerminalInput) {
        for (index, line) in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
            if index > 0 { terminal.sendKey(TerminalKeyPress(.enter, modifiers: .alt)) }
            if !line.isEmpty { terminal.paste(text: String(line)) }
        }
    }

    func submit(_ text: String, files: [URL], to sessionID: String) async -> InputOutcome {
        if let unclaimed = tabs.first(where: { $0.sessionID == nil && ($0.id.uuidString == sessionID || $0.cleared?.sessionID == sessionID && tab(forSession: sessionID) == nil) }) {
            return await submit(text, files: files, toUnclaimedTab: unclaimed.id)
        }

        let sentAt = Date.now
        let outcome = await send(text, files: files, to: sessionID)
        guard case .sent = outcome, text.split(whereSeparator: \.isWhitespace).first?.lowercased() == "/clear", liveBySession[sessionID]?.status == "idle",
              let tab = tab(forSession: sessionID), tab.agent.harness.claimsNewSession
        else { return outcome }

        unclaim(tab.id, clearedAt: sentAt)
        if let connection = tab.remote?.connection { let _: Bool? = await connection.ask(.clear, of: sessionID) }
        return outcome
    }

    private func send(_ text: String, files: [URL], to sessionID: String) async -> InputOutcome {
        guard !submittingSessions.contains(sessionID) else { return .refused("The previous message is still being sent or the session is starting, so this one wasn’t sent") }

        submittingSessions.insert(sessionID)
        defer { submittingSessions.remove(sessionID) }

        #if DEBUG
        if let delay = UserDefaults.standard.string(forKey: "snapshotSubmitDelay").flatMap(Int.init) { try? await Task.sleep(for: .milliseconds(delay)) }
        if UserDefaults.standard.bool(forKey: "snapshotSubmitRefuse") { return .refused("Snapshot refusal") }
        #endif

        guard sessionsByID[sessionID] != nil || tab(forSession: sessionID) != nil else { return .refused("Unknown session") }

        let harness = (tab(forSession: sessionID)?.agent ?? sessionsByID[sessionID]?.agent ?? .claude).harness
        if harness.liveSource == .tabSignals {
            guard let opened = tab(forSession: sessionID) else { return .refused(Self.openFirst) }

            let name = harness.name
            return await deliver(text, files: files, to: opened) {
                self.refreshLive()
                guard let live = self.liveBySession[sessionID] else { return nil }

                if live.status == "waiting" { return .refused("\(name) is waiting for an answer in the terminal, so the message wasn’t sent") }
                if live.status == "busy", !(live.reportsWaiting && harness.supports(.sendsWhileWorking)) { return .refused("\(name) is working, so the message wasn’t sent") }
                return nil
            }
        }

        refreshLive()
        guard liveBySession[sessionID]?.status != "waiting" else { return .refused("\(harness.name) is waiting for an answer, so the message wasn’t sent") }

        if tab(forSession: sessionID) == nil || !hasStarted(sessionID) {
            if isLockedElsewhere(liveBySession[sessionID]), tab(forSession: sessionID) == nil {
                return .refused("This session is running in another terminal, so it is read-only here")
            }
            if sessionsByID[sessionID] != nil, selectedProject == nil || tab(forSession: sessionID) == nil { activate(.session(sessionID)) }
            let deadline = Date.now + 30
            while Date.now < deadline || startingSessions[sessionID] != nil, tab(forSession: sessionID) == nil || !hasStarted(sessionID) {
                guard await (try? Task.sleep(for: .milliseconds(250))) != nil else { return .refused("Message cancelled") }
                guard sessionsByID[sessionID] != nil || tab(forSession: sessionID) != nil else { return .refused("\(harness.name) was closed, so the message wasn’t sent") }

                refreshLive()
            }
            try? await Task.sleep(for: .seconds(2))
        }

        refreshLive()
        guard !Task.isCancelled else { return .refused("Message cancelled") }
        guard let tab = tab(forSession: sessionID), hasStarted(sessionID) else { return .refused("\(harness.name) hasn’t started. It may be waiting for an answer in its terminal, such as whether to trust the folder.") }

        return await typeAndSend(text, files: files, in: tab, settlesText: false) { refusalWhileWaiting(sessionID) }
    }

    func setConversation(_ isShown: Bool) {
        guard let id = sessionTab?.id else { return }

        conversationDialogTabs.remove(id)
        conversationSuspended.remove(id)
        if isShown { conversationTabIDs.insert(id) } else { conversationTabIDs.remove(id) }
        endTerminalSearch()
        DispatchQueue.main.async { [weak self] in self?.focusSelected() }
    }

    func suspendForDialog(afterSending text: String, in tabID: Tab.ID) {
        guard let tab = tabs.first(where: { $0.id == tabID }), SlashCommand.opensDialog(text, in: SlashCommand.builtIns(for: tab.agent.harness)) != nil else { return }

        conversationDialogTabs.insert(tabID)
        suspendConversation(tabID)
    }

    private struct Refusal: Error {
        let message: String
    }

    func screenApproval(for live: LiveSession) -> PendingApproval? {
        guard live.status == "waiting", let read = screenApprovals[live.sessionId], read.since == live.statusUpdatedAt else { return nil }

        return read.approval
    }

    // A Code Mode script's inner question or permission has no transcript record until the script ends, so its dialog is read off the hidden terminal
    func readScreenApproval(for live: LiveSession) {
        guard live.status == "waiting", screenApproval(for: live) == nil, let terminal = tab(forSession: live.sessionId)?.input else { return }

        screenApprovals[live.sessionId] = (live.statusUpdatedAt, .loading)
        Task {
            var approval = PendingApproval.unrepresentable(reason: "terminal screen unreadable")
            for _ in 0..<12 where screenApproval(for: live) == .loading {
                approval = terminal.visibleLines.map(ClaudeScreenDialog.approval) ?? .unrepresentable(reason: "terminal screen unreadable")
                guard case .unrepresentable = approval else { break }

                try? await Task.sleep(for: .milliseconds(250))
            }
            guard screenApproval(for: live) == .loading else { return }

            screenApprovals[live.sessionId] = (live.statusUpdatedAt, approval)
        }
    }

    private func approvalTab(in sessionID: String, answering waitingFor: String?, since waitingSince: Double?) throws(Refusal) -> Tab {
        refreshLive()
        let tab = tab(forSession: sessionID)
        let harness = (tab?.agent ?? sessionsByID[sessionID]?.agent ?? .claude).harness
        guard harness.supports(.approvals) else { throw Refusal(message: "Answer \(harness.name) in the terminal") }
        guard let live = liveBySession[sessionID], live.status == "waiting", live.waitingFor == waitingFor, live.statusUpdatedAt == waitingSince else { throw Refusal(message: "\(harness.name)’s question changed, so the key wasn’t sent") }
        guard let tab else { throw Refusal(message: "\(harness.name) isn’t running in a Berth tab for this session") }

        if let refusal = refusalElsewhere(tab) { throw Refusal(message: refusal) }

        if let read = screenApproval(for: live), let shown = tab.input.visibleLines.map(ClaudeScreenDialog.approval), shown != read {
            switch (read, shown) {
            case (.question, .unrepresentable), (.loading, .unrepresentable), (.unrepresentable, .unrepresentable): break // a half-typed answer reads as unrepresentable
            case _ where harness.agent != .claude: break // only asks about the folder, and a terminal sized by another Mac garbles the words

            default:
                screenApprovals[sessionID] = (waitingSince, shown)
                throw Refusal(message: "\(harness.name)’s question changed, so the key wasn’t sent")
            }
        }

        return tab
    }

    func pasteAnswer(_ text: String, in sessionID: String, answering waitingFor: String?, since waitingSince: Double?) -> InputOutcome {
        let tab: Tab
        do { tab = try approvalTab(in: sessionID, answering: waitingFor, since: waitingSince) } catch { return .refused(error.message) }

        if case .question(_, _, takesText: false)? = liveBySession[sessionID].flatMap(screenApproval) { return .refused("This question only takes one of its options") }
        guard tab.agent.harness.supports(.questionText) else { return .refused("Type the answer in \(tab.agent.harness.name) on your Mac") }

        lastKeyInput = .now
        let line = text.unicodeScalars.prefix(RemoteQuestionTextFeature.maxLength).map { $0.properties.generalCategory == .control ? " " : Character($0) }
        tab.input.paste(text: String(line))
        return .sent
    }

    // Claude ignores number keys in some of these dialogs, so the cursor is moved and checked before Enter
    private func choose(_ number: Int, in terminal: any TerminalInput, of sessionID: String, since waitingSince: Double?) async {
        guard let current = terminal.visibleLines.flatMap(ClaudeScreenDialog.selectedOption) else { return }

        for _ in 0..<abs(number - current) {
            terminal.sendKey(TerminalKeyPress(number > current ? .arrowDown : .arrowUp))
            try? await Task.sleep(for: .milliseconds(100))
        }
        try? await Task.sleep(for: .milliseconds(200))
        refreshLive()
        guard liveBySession[sessionID]?.status == "waiting", liveBySession[sessionID]?.statusUpdatedAt == waitingSince,
              terminal.visibleLines.flatMap(ClaudeScreenDialog.selectedOption) == number
        else { return }

        terminal.sendKey(TerminalKeyPress(.enter))
    }

    func press(_ key: RemoteKey, in sessionID: String, answering waitingFor: String?, since waitingSince: Double?) -> InputOutcome {
        if key == .shiftTab, waitingFor == nil { return cycleMode(sessionID) }

        let tab: Tab
        do { tab = try approvalTab(in: sessionID, answering: waitingFor, since: waitingSince) } catch { return .refused(error.message) }

        if key != .escape, case .question(_, _, takesText: false)? = liveBySession[sessionID].flatMap(screenApproval) {
            guard let number = Int(key.rawValue.trimmingPrefix("digit")) else { return .refused("This question only takes one of its options") }

            lastKeyInput = .now
            if tab.agent != .claude, number != 1 {
                close(tab.id)
                return .sent
            }
            Task { await choose(number, in: tab.input, of: sessionID, since: waitingSince) }
            return .sent
        }

        let harness = tab.agent.harness
        let mappedKey = key == .escape ? harness.approvalKeys.deny : key
        if key == .escape, mappedKey != .escape, let readApproval = harness.readApproval {
            let approval = tab.remote == nil
                ? sessionIndex(for: tab.agent).url(ofSession: sessionID).flatMap(readApproval)
                : conversationModels[tab.id]?.approval(for: liveBySession[sessionID], harness: harness)
            guard case .permission? = approval else {
                return .refused("Answer \(harness.name) in the terminal")
            }
        }
        lastKeyInput = .now
        let press = switch mappedKey {
        case .enter: TerminalKeyPress(.enter)
        case .escape: TerminalKeyPress(.escape)
        case .shiftTab: TerminalKeyPress(.tab, modifiers: .shift)
        case .arrowDown: TerminalKeyPress(.arrowDown)
        case .digit1: TerminalKeyPress(.digit1)
        case .digit2: TerminalKeyPress(.digit2)
        case .digit3: TerminalKeyPress(.digit3)
        case .digit4: TerminalKeyPress(.digit4)
        case .digit5: TerminalKeyPress(.digit5)
        case .digit6: TerminalKeyPress(.digit6)
        case .digit7: TerminalKeyPress(.digit7)
        case .digit8: TerminalKeyPress(.digit8)
        case .digit9: TerminalKeyPress(.digit9)
        }
        tab.input.sendKey(press)
        return .sent
    }

    func modelCatalog(of agent: Agent, on connection: MachineConnection?) -> [HarnessModel]? {
        guard let connection else { return modelCatalogs[agent] }

        return connection.modelCatalogs[agent]
    }

    func loadModelCatalog(for agent: Agent, on connection: MachineConnection? = nil) async {
        guard let list = agent.harness.modelSwitching?.list, modelCatalog(of: agent, on: connection) == nil else { return }

        if let connection {
            connection.modelCatalogs[agent] = await connection.ask(.models(agent), of: "")
            return
        }

        let models = await list()
        if !models.isEmpty { modelCatalogs[agent] = models }
    }

    func switchModel(_ slug: String, in sessionID: String) async -> InputOutcome {
        guard let tab = tab(forSession: sessionID), let switching = tab.agent.harness.modelSwitching else { return .refused("Open the session in a tab first, so the model wasn’t changed") }

        let name = tab.agent.name
        let catalog = modelCatalog(of: tab.agent, on: tab.remote?.connection) ?? []
        guard catalog.contains(where: { $0.slug == slug }), let action = switching.action(slug, catalog) else { return .refused("\(name) doesn’t list that model, so it wasn’t changed") }

        refreshLive()
        guard liveBySession[sessionID]?.status == "idle" else { return .refused("\(name) is busy or waiting, so the model wasn’t changed") }

        switch action {
        case let .submit(text):
            return await submit(text, files: [], to: sessionID)

        case let .picker(command, keys):
            guard !submittingSessions.contains(sessionID) else { return .refused("The previous message is still being sent, so the model wasn’t changed") }

            submittingSessions.insert(sessionID)
            defer { submittingSessions.remove(sessionID) }

            lastKeyInput = .now
            tab.input.paste(text: command)
            try? await Task.sleep(for: .milliseconds(300))
            tab.input.sendKey(TerminalKeyPress(.enter))
            try? await Task.sleep(for: .milliseconds(1200))
            for key in keys {
                guard liveBySession[sessionID]?.status != "waiting" || liveBySession[sessionID]?.waitingFor == "dialog open" else { return .refused("\(name) started waiting for an answer, so the model change wasn’t finished") }

                tab.input.sendKey(Self.press(key))
                try? await Task.sleep(for: .milliseconds(150))
            }
            return .sent
        }
    }

    func change(_ setting: RemoteSessionSetting, from current: RemoteSessionSetting, in sessionID: String) async -> InputOutcome {
        guard !submittingSessions.contains(sessionID) else { return .refused("The previous message is still being sent, so the change wasn’t made") }

        submittingSessions.insert(sessionID)
        defer { submittingSessions.remove(sessionID) }

        var position = current
        for _ in 0..<2 {
            refreshLive()
            guard liveBySession[sessionID]?.status == "idle" else { return .refused("Claude is busy or waiting, so the change wasn’t made") }
            guard let terminal = tab(forSession: sessionID)?.input, let reader = reader(ofSession: sessionID, agent: .claude) else { return .refused("The agent isn’t running in a Berth tab for this session") }

            let keys: [PickerKey]
            switch (position, setting) {
            case let (.model(from), .model(to)): keys = SessionPicker.keys(from: from, to: to)
            case let (.effort(from), .effort(to)): keys = SessionPicker.keys(from: from, to: to)
            default: return .refused("Unknown setting")
            }
            let command = if case .model = setting { "/model" } else { "/effort" }
            let started = await reader.now() - 1

            lastKeyInput = .now
            terminal.paste(text: command)
            try? await Task.sleep(for: .milliseconds(300))
            terminal.sendKey(TerminalKeyPress(.enter))
            for _ in 0..<50 where liveBySession[sessionID]?.waitingFor != "dialog open" {
                try? await Task.sleep(for: .milliseconds(100))
                refreshLive()
            }
            guard liveBySession[sessionID]?.waitingFor == "dialog open" else {
                terminal.sendKey(TerminalKeyPress(.escape))
                return .refused("Claude didn’t open the picker, so nothing was changed")
            }

            for key in keys {
                guard liveBySession[sessionID]?.status != "waiting" || liveBySession[sessionID]?.waitingFor == "dialog open" else { return .refused("Claude started waiting for an answer, so the change wasn’t finished") }

                terminal.sendKey(Self.press(key))
                try? await Task.sleep(for: .milliseconds(150))
            }

            let outcome = await pickerOutcome(in: reader, since: started)
            guard let outcome else {
                terminal.sendKey(TerminalKeyPress(.escape))
                return .refused("Claude didn’t confirm the change, so nothing was changed")
            }
            guard outcome.isSessionOnly else { return .refused("Claude saved that as your default for new sessions instead of this session only") }

            switch (outcome.model, outcome.effort, setting) {
            case let (model?, _, .model(target)):
                if model == target { return .sent }
                position = .model(model)

            case let (_, effort?, .effort(target)):
                if effort == target { return .sent }
                position = .effort(effort)

            default:
                return .refused("Claude’s answer wasn’t understood, so the change may not have applied")
            }
        }
        return .refused("Claude ended up on a different setting than the one picked")
    }

    private static func press(_ key: PickerKey) -> TerminalKeyPress {
        switch key {
        case .up: TerminalKeyPress(.arrowUp)
        case .down: TerminalKeyPress(.arrowDown)
        case .left: TerminalKeyPress(.arrowLeft)
        case .right: TerminalKeyPress(.arrowRight)
        case .sessionOnly: TerminalKeyPress(typing: "s") ?? TerminalKeyPress(.escape)
        case let .digit(number): TerminalKeyPress(typing: Character(String(number))) ?? TerminalKeyPress(.escape)
        }
    }

    private func pickerOutcome(in reader: SessionReader, since date: Date) async -> SessionPicker.Outcome? {
        for _ in 0..<25 {
            try? await Task.sleep(for: .milliseconds(200))
            if let outcome = await reader.tail().flatMap({ SessionPicker.outcomes(in: $0, after: date) }).flatMap(\.last) { return outcome }
        }
        return nil
    }

    func recordTerminalInterrupt(in tab: Tab) {
        guard let sessionID = tab.sessionID else { return }

        if delegateStates[tab.id] != nil { control.interruptDelegate(tab) }
        if tab.agent.harness.liveSource == .tabSignals { interruptedAt[sessionID] = .now }
    }

    func interrupt(_ sessionID: String) -> InputOutcome {
        stopChildren(of: sessionID)
        if (tab(forSession: sessionID)?.agent ?? sessionsByID[sessionID]?.agent)?.harness.liveSource == .tabSignals {
            guard let tab = tab(forSession: sessionID) else { return .refused("Open the session in a tab first, so the key wasn’t sent") }

            if let refusal = refusalElsewhere(tab) { return .refused(refusal) }

            if delegateStates[tab.id] != nil { control.interruptDelegate(tab) }
            lastKeyInput = .now
            interruptedAt[sessionID] = lastKeyInput
            tab.input.sendKey(TerminalKeyPress(.escape))
            refreshLive()
            return .sent
        }

        refreshLive()
        guard liveBySession[sessionID]?.status == "busy", let tab = tab(forSession: sessionID) else { return .refused("The agent isn’t working in a Berth tab for this session") }

        if let refusal = refusalElsewhere(tab) { return .refused(refusal) }

        if delegateStates[tab.id] != nil { control.interruptDelegate(tab) }
        lastKeyInput = .now
        tab.input.sendKey(TerminalKeyPress(.escape))
        return .sent
    }

    func stopSubagentThroughTasksDialog(_ task: SessionBackgroundTask, in sessionID: String, among tasks: [SessionBackgroundTask], isStopped: () -> Bool) async -> InputOutcome {
        let noun = task.kind == .monitor ? "monitor" : "subagent"
        guard let stop = TerminalKeyPress(typing: "x") else { return .refused("The agent isn’t running in a Berth tab for this session") }
        guard !submittingSessions.contains(sessionID) else { return .refused("The previous message is still being sent, so the \(noun) wasn’t stopped") }

        submittingSessions.insert(sessionID)
        defer { submittingSessions.remove(sessionID) }

        refreshLive()
        guard let terminal = tab(forSession: sessionID)?.input, let live = liveBySession[sessionID] else { return .refused("The agent isn’t running in a Berth tab for this session") }
        guard live.status == "idle" else { return .refused("The agent is busy or waiting, so the \(noun) wasn’t stopped") }
        guard SubagentStop.isSupported(version: live.version), let keys = SubagentStop.keys(stopping: task, among: tasks) else { return .refused("This version of Claude isn’t known to show the task list the same way, so the \(noun) wasn’t stopped") }

        for key in keys {
            refreshLive()
            guard liveBySession[sessionID]?.status != "waiting" else { return .refused("Claude started waiting for an answer, so the \(noun) may not have been stopped and the Tasks dialog may still be open in the terminal") }

            lastKeyInput = .now
            switch key {
            case let .command(text):
                terminal.paste(text: text)
                try? await Task.sleep(for: .milliseconds(300))

            case .enter:
                terminal.sendKey(TerminalKeyPress(.enter))
                try? await Task.sleep(for: .milliseconds(1200))

            case .down:
                terminal.sendKey(TerminalKeyPress(.arrowDown))
                try? await Task.sleep(for: .milliseconds(150))

            case .stop:
                terminal.sendKey(stop)
                try? await Task.sleep(for: .milliseconds(500))

            case .escape:
                guard liveBySession[sessionID]?.status == "idle" else { return .refused("Claude started working again, so the Tasks dialog may still be open in the terminal") }

                terminal.sendKey(TerminalKeyPress(.escape))
            }
        }

        for _ in 0..<25 {
            if isStopped() { return .sent }

            try? await Task.sleep(for: .milliseconds(200))
        }
        return .refused("The keys were sent, but Claude hasn’t reported the \(noun) stopped. Check the Tasks pane.")
    }

    func recallQueued(_ text: String, in sessionID: String) async -> InputOutcome {
        refreshLive()
        guard liveBySession[sessionID]?.status == "busy", let terminal = tab(forSession: sessionID)?.input,
              let clear = TerminalKeyPress(typing: "u", modifiers: .ctrl)
        else { return .refused("The agent isn’t working in a Berth tab for this session, so the queue wasn’t pulled back") }

        lastKeyInput = .now
        terminal.sendKey(TerminalKeyPress(.arrowUp))
        try? await Task.sleep(for: .milliseconds(300))
        for _ in 0..<(2 * text.split(separator: "\n", omittingEmptySubsequences: false).count + 2) {
            terminal.sendKey(clear)
            try? await Task.sleep(for: .milliseconds(20))
        }
        return .sent
    }

    func setMode(_ sessionID: String, to target: String, reportedMode: String?) async -> InputOutcome {
        let sessionTab = tab(forSession: sessionID)
        let shownMode = sessionTab.flatMap { conversationModels[$0.id]?.shownPermissionMode ?? trackedMode(of: $0.id) }
        guard let current = shownMode ?? reportedMode else { return .refused("Berth doesn’t know this session’s mode yet, so the key wasn’t sent") }

        let cycle = sessionTab.flatMap { modeTracking(of: $0.id)?.cycle ?? $0.remote?.connection.permissionModeCycle } ?? permissionModeCycle
        guard let presses = cycle.presses(from: current, to: target) else { return .refused("Berth can’t reach that mode from \(current), so the key wasn’t sent") }
        guard presses > 0 else { return .sent }

        remoteLog.info("permissionMode \(sessionID, privacy: .public) from \(current, privacy: .public) to \(target, privacy: .public), \(presses, privacy: .public) presses")
        for index in 0..<presses {
            if index > 0 { try? await Task.sleep(for: .milliseconds(150)) }

            let outcome = cycleMode(sessionID)
            guard outcome == .sent else { return outcome }
        }
        return .sent
    }

    func cycleMode(_ sessionID: String) -> InputOutcome {
        refreshLive()
        guard let tab = tab(forSession: sessionID), tab.agent.harness.supports(.permissionModes) else { return .refused("Open the session in a tab first, so the key wasn’t sent") }

        if let refusal = refusalElsewhere(tab) { return .refused(refusal) }
        guard liveBySession[sessionID]?.status != "waiting" else { return .refused("\(tab.agent.harness.name) is waiting for an answer, so the key wasn’t sent") }

        lastKeyInput = .now
        tab.input.sendKey(TerminalKeyPress(.tab, modifiers: .shift))
        if let tracking = modeTracking(of: tab.id), let next = tracking.cycle.next(after: trackedMode(of: tab.id) ?? tracking.start) { trackedModes[tab.id] = next }
        return .sent
    }

    /// The mode a session on another Mac was in there, until it is changed here.
    func seedMode(_ mode: String, of id: Tab.ID) {
        guard let tab = tabs.first(where: { $0.id == id }), tab.remote != nil, let cycle = seededModes[id]?.cycle ?? tab.agent.harness.modeTracking?.cycle else { return }

        seededModes[id] = ModeTracking(start: mode, cycle: cycle.next(after: mode) == nil ? PermissionModeCycle(fixedOrder: [mode, "plan"]) : cycle)
    }

    func trackedMode(of id: Tab.ID) -> String? {
        guard let tracking = modeTracking(of: id) else { return nil }
        guard let tracked = trackedModes[id], tracking.cycle.next(after: tracked) != nil else { return tracking.start }

        return tracked
    }

    func modeTracking(of id: Tab.ID) -> ModeTracking? {
        guard let tab = tabs.first(where: { $0.id == id }), let tracking = tab.agent.harness.modeTracking else { return nil }

        if let seeded = seededModes[id] { return seeded }
        guard let url = tab.sessionID.flatMap({ sessionIndex(for: tab.agent).url(ofSession: $0) }), let read = tab.agent.harness.readMode?(url) else { return tracking }

        seededModes[id] = read
        return read
    }

    private func refusalWhileWaiting(_ sessionID: String) -> InputOutcome? {
        refreshLive()
        guard liveBySession[sessionID]?.status == "waiting" else { return nil }

        let name = (tab(forSession: sessionID)?.agent ?? sessionsByID[sessionID]?.agent ?? .claude).harness.name
        return .refused("\(name) started waiting for an answer, so the message wasn’t sent")
    }
}
