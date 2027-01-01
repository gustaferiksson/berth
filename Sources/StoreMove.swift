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
        guard let session = sessionsByID[sessionID], !delegateSessionIDs.contains(sessionID) || takenOverSessionIDs.contains(sessionID) else { return [] }

        let source = machines.connection(for: session.cwd)
        guard source?.takesMoves ?? !MachinePath.isElsewhere(session.cwd) else { return [] }

        let here = source != nil && Self.isEnabled(session.agent) ? [MoveTarget(machine: nil)] : []
        return here + machines.connections.filter { $0 !== source && $0.takesMoves && $0.agents?.contains(session.agent) == true }.map { MoveTarget(machine: $0.machine.name) }
    }

    /// Returns the id under which the session goes on there.
    func move(_ sessionID: String, to target: MoveTarget, selectsTab: Bool, onStep: @escaping @MainActor @Sendable (MoveStep) -> Void = { _ in }) async throws -> String {
        guard let session = sessionsByID[sessionID], moveTargets(for: sessionID).contains(target) else { throw ReviewGitError.elsewhere(message: "The session can’t move to \(target.name) now. Check that it is connected and up to date, and has the session’s agent turned on.") }

        try await finishTurn(of: session, onStep: onStep)
        onStep(.packing)
        let source = machines.connection(for: session.cwd)
        let destination = machines.connections.first { $0.machine.name == target.machine }
        guard let transcript = await reader(ofSession: sessionID, agent: session.agent)?.path() else { throw ReviewGitError.elsewhere(message: "\(session.agent.name)’s transcript couldn’t be read.") }

        let folder = try await MachineFiles.kinds(of: [session.cwd, session.checkout]).first?.path ?? session.cwd
        let place = try await placeForMove(of: folder, in: session, from: source, to: destination)
        let newID = UUID().uuidString.lowercased()
        let departure = SessionMove.Departure(agent: session.agent, sessionID: sessionID, newID: newID, transcript: transcript, folder: MachinePath.unwrapped(folder), knownCommits: place.commits)
        let package = try await SessionMove.pack(departure, on: source?.machine.name)
        let file = try await SessionMove.fetch(package, from: source?.machine.name) { done in await MainActor.run { onStep(.sending(done)) } }
        defer { try? FileManager.default.removeItem(at: file) }
        let sent = try await destination?.upload(file) { onStep(.sending($0)) } ?? file.path
        try Task.checkCancellation()

        onStep(.opening)
        let arrival = SessionMove.Arrival(agent: session.agent, id: newID, file: sent, previousFolder: MachinePath.unwrapped(session.cwd), folder: MachinePath.unwrapped(place.folder), work: package.work)
        let cwd = try await SessionMove.unpack(arrival, on: destination?.machine.name)
        let choice = LaunchChoice(agent: session.agent, on: destination).options
        let options = LaunchOptions(model: choice.model, effort: choice.effort, trustsFolder: true)
        let note = "This session moved here from \(source?.machine.name ?? "another Mac"). You now work in \(cwd). Check that other paths from before exist here. Files that Git ignores, running servers and background tasks stayed behind. Reply with only OK and wait for my next message."
        guard openSession(session.agent, cwd: MachinePath.placed(cwd, like: place.folder), resuming: newID, checkout: .main, pasting: note, options: options, selectsTab: selectsTab) != nil else { throw ReviewGitError.elsewhere(message: "The session arrived on \(target.name) but couldn’t be opened there.") }

        for _ in 0..<60 where sessionsByID[newID] == nil { try await Task.sleep(for: .milliseconds(500)) }
        if let problem = tab(forSession: newID)?.remote?.problem { throw ReviewGitError.elsewhere(message: "The session arrived on \(target.name) but couldn’t be opened there. \(problem)") }

        if let work = package.work { try? await MovedWork.markMoved(work, in: folder) }
        pullRequestMemory.copy(sessionID, to: newID)
        if pinnedIDs.contains(sessionID) { pin(newID) }
        if flaggedIDs.contains(sessionID) { flag(newID) }
        archive(sessionID)
        return newID
    }

    private func finishTurn(of session: SessionSummary, onStep: (MoveStep) -> Void) async throws {
        while liveBySession[session.id]?.status == "busy" {
            onStep(.waiting)
            try await Task.sleep(for: .seconds(1))
        }
        guard liveBySession[session.id]?.status != "waiting" else { throw ReviewGitError.elsewhere(message: "\(session.agent.name) is waiting for an answer. Answer it, then move the session.") }
    }

    private func placeForMove(of folder: String, in session: SessionSummary, from source: MachineConnection?, to destination: MachineConnection?) async throws -> (folder: String, commits: [String]?) {
        let user = FileManager.default.homeDirectoryForCurrentUser.path
        let homes = (from: source?.home ?? user, to: destination?.home ?? user)
        let counterpart = { (path: String) in path.hasPrefix(homes.from) ? homes.to + path.dropFirst(homes.from.count) : MachinePath.placed(MachinePath.unwrapped(path), like: homes.to) }
        let name = destination?.machine.name ?? "this Mac"
        guard try await ReviewGit.isInRepository(folder) else {
            guard try await MachineFiles.kinds(of: [counterpart(folder)]).first?.isFolder == true else { throw ReviewGitError.elsewhere(message: "There is no folder \(MachinePath.abbreviated(counterpart(folder))) on \(name).") }

            return (counterpart(folder), nil)
        }

        let main = repositoryRoots[session.checkout] ?? session.checkout
        let repository = repositories[main] ?? nil
        let clones = repository == nil ? [] : Set(repositoryRoots.values).filter { MachinePath.split($0)?.machine == destination?.machine.name && repositories[$0] == repository }.sorted()
        guard let checkout = await MovedWork.checkout(of: main, among: [counterpart(main)] + clones) else { throw ReviewGitError.elsewhere(message: "There is no copy of \(repository ?? URL(filePath: main).lastPathComponent) on \(name). Clone it there first.") }

        return (checkout.path, checkout.commits)
    }
}
