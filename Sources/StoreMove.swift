import BerthCore
import Foundation

struct MoveTarget: Hashable {
    /// Nil is this Mac.
    let machine: String?

    var name: String { machine ?? "This Mac" }
}

struct PendingMove: Identifiable {
    let sessionID: String
    let target: MoveTarget

    var id: String { sessionID }
}

enum MoveStep: Equatable {
    case waiting, packing, sending(Double), opening
}

extension Store {
    func moveTargets(for sessionID: String) -> [MoveTarget] {
        guard let session = sessionsByID[sessionID], !delegateSessionIDs.contains(sessionID) || takenOverSessionIDs.contains(sessionID), project(ofSession: sessionID) == nil else { return [] }

        let source = machines.connection(for: session.cwd)
        guard source?.takesMoves ?? !MachinePath.isElsewhere(session.cwd) else { return [] }

        let here = source != nil && Self.isEnabled(session.agent) ? [MoveTarget(machine: nil)] : []
        return here + machines.connections.filter { $0 !== source && $0.takesMoves && $0.agents?.contains(session.agent) == true }.map { MoveTarget(machine: $0.machine.name) }
    }

    /// Returns the id under which the session goes on there.
    func move(_ sessionID: String, to target: MoveTarget, selectsTab: Bool, onStep: @escaping @MainActor @Sendable (MoveStep) -> Void = { _ in }) async throws -> String {
        guard moveTargets(for: sessionID).contains(target) else { throw ReviewGitError.elsewhere(message: "The session can’t move to \(target.name) now. Check that it is connected and up to date, and has the session’s agent turned on.") }
        guard movingSessionIDs.insert(sessionID).inserted else { throw ReviewGitError.elsewhere(message: "The session is already being moved.") }

        defer { movingSessionIDs.remove(sessionID) }
        try await finishTurn(of: sessionID, onStep: onStep)
        guard let session = sessionsByID[sessionID] else { throw ReviewGitError.elsewhere(message: "The session is no longer listed.") }

        onStep(.packing)
        let source = machines.connection(for: session.cwd)
        let destination = machines.connections.first { $0.machine.name == target.machine }
        guard let transcript = await reader(ofSession: sessionID, agent: session.agent)?.path() else { throw ReviewGitError.elsewhere(message: "\(session.agent.name)’s transcript couldn’t be read.") }
        guard try await MachineFiles.kinds(of: [session.cwd]).first?.isFolder == true else { throw ReviewGitError.elsewhere(message: "The session’s folder \(MachinePath.abbreviated(session.cwd)) no longer exists.") }

        let place = try await placeForMove(of: session, from: source, to: destination)
        let newID = UUID().uuidString.lowercased()
        let departure = SessionMove.Departure(agent: session.agent, sessionID: sessionID, newID: newID, transcript: transcript, folder: MachinePath.unwrapped(session.cwd), knownCommits: place.commits)
        let package = try await SessionMove.pack(departure, on: source?.machine.name)
        let file = try await SessionMove.fetch(package, from: source?.machine.name) { done in await MainActor.run { onStep(.sending(done)) } }
        defer { try? FileManager.default.removeItem(at: file) }
        let sent = try await destination?.upload(file) { onStep(.sending($0)) } ?? file.path
        try Task.checkCancellation()

        onStep(.opening)
        let arrival = SessionMove.Arrival(agent: session.agent, id: newID, file: sent, previousFolder: MachinePath.unwrapped(session.cwd), folder: MachinePath.unwrapped(place.folder), work: package.work)
        let landing = try await SessionMove.unpack(arrival, on: destination?.machine.name)
        let choice = LaunchChoice(agent: session.agent, on: destination).options
        let options = LaunchOptions(model: choice.model, effort: choice.effort, trustsFolder: true)
        let note = "This session moved here from \(source?.machine.name ?? "another Mac"). You now work in \(landing.folder). Check that other paths from before exist here. Files that Git ignores, running servers and background tasks stayed behind. Reply with only OK and wait for my next message."
        guard openSession(session.agent, cwd: MachinePath.placed(landing.folder, like: place.folder), resuming: newID, checkout: .main, pasting: note, options: options, selectsTab: selectsTab) != nil else { throw ReviewGitError.elsewhere(message: "The session arrived on \(target.name) but couldn’t be opened there.") }

        let deadline = Date.now + 90
        while Date.now < deadline, sessionsByID[newID] == nil || !hasStarted(newID), tab(forSession: newID)?.remote?.problem == nil { try await Task.sleep(for: .milliseconds(500)) }
        guard sessionsByID[newID] != nil, hasStarted(newID) else {
            let problem = tab(forSession: newID)?.remote?.problem
            throw ReviewGitError.elsewhere(message: ["The session arrived on \(target.name), but \(session.agent.name) didn’t start there. Nothing changed for the old one.", problem].compactMap(\.self).joined(separator: " "))
        }

        if let work = package.work, landing.keepsBranch { try? await MovedWork.markMoved(work, in: session.cwd) }
        pullRequestMemory.copy(sessionID, to: newID)
        if pinnedIDs.contains(sessionID) { pin(newID) }
        if flaggedIDs.contains(sessionID) { flag(newID) }
        guard sessionsByID[sessionID]?.lastPrompt == session.lastPrompt, !["busy", "waiting"].contains(liveBySession[sessionID]?.status) else { throw ReviewGitError.elsewhere(message: "The session now runs on \(target.name), but the old one also went on while it was copied. Both are still open.") }

        archive(sessionID)
        return newID
    }

    private func finishTurn(of sessionID: String, onStep: (MoveStep) -> Void) async throws {
        while liveBySession[sessionID]?.status == "busy" {
            onStep(.waiting)
            try await Task.sleep(for: .seconds(1))
        }
        guard liveBySession[sessionID]?.status != "waiting" else { throw ReviewGitError.elsewhere(message: "The session is waiting for your answer. Answer it, then move it.") }
    }

    private func placeForMove(of session: SessionSummary, from source: MachineConnection?, to destination: MachineConnection?) async throws -> (folder: String, commits: [String]?) {
        let user = FileManager.default.homeDirectoryForCurrentUser.path
        let homes = (from: source?.home ?? user, to: destination?.home ?? user)
        let counterpart = { (path: String) in path.hasPrefix(homes.from) ? homes.to + path.dropFirst(homes.from.count) : MachinePath.placed(MachinePath.unwrapped(path), like: homes.to) }
        let name = destination?.machine.name ?? "this Mac"
        guard try await ReviewGit.isInRepository(session.cwd) else {
            let folder = counterpart(session.cwd)
            guard try await MachineFiles.kinds(of: [folder]).first?.isFolder == true else { throw ReviewGitError.elsewhere(message: "There is no folder \(MachinePath.abbreviated(folder)) on \(name).") }

            return (folder, nil)
        }

        let main = repositoryRoots[session.checkout] ?? session.checkout
        let repository = repositories[main] ?? nil
        let clones = repository == nil ? [] : Set(repositoryRoots.values).filter { MachinePath.split($0)?.machine == destination?.machine.name && repositories[$0] == repository }.sorted()
        guard let checkout = await MovedWork.checkout(of: main, among: [counterpart(main)] + clones) else { throw ReviewGitError.elsewhere(message: "There is no copy of \(repository ?? URL(filePath: main).lastPathComponent) on \(name). Clone it there first.") }

        return (checkout.path, checkout.commits)
    }
}
