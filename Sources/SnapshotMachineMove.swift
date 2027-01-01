#if DEBUG
import BerthCore
import Foundation

extension Snapshot {
    static let machineMove = UserDefaults.standard.string(forKey: "snapshotMachineMove")

    /// Moves a real conversation to the other Mac and back, and asks its agent the same question at both ends.
    static func checkMachineMove(of id: String, store: Store, connection: MachineConnection, check: (_ label: String, _ seconds: Double, _ condition: () async -> Bool) async -> Void) async {
        let question = UserDefaults.standard.string(forKey: "snapshotMachineMoveQuestion") ?? "Which folder are you in? One line, no tools."
        await check("takes moves", 15) { connection.takesMoves }
        await check("lists the session to move", 15) { store.sessionsByID[id] != nil }
        store.pin(id)
        var current = id
        for target in [MoveTarget(machine: connection.machine.name), MoveTarget(machine: nil)] {
            print("offers \(store.moveTargets(for: current).map(\.name).joined(separator: ", "))")
            let previous = current
            do {
                current = try await store.move(previous, to: target, selectsTab: true) { print("step \($0)") }
            } catch {
                fail("move to \(target.name) FAIL: \(MoveFailure.message(of: error))")
            }
            await check("lists it on \(target.name) as \(current)", 30) { store.sessionsByID[current].map { MachinePath.split($0.cwd)?.machine == target.machine } == true }
            print("folder \(store.sessionsByID[current]?.cwd ?? "none")")
            await check("starts on its first message on \(target.name)", 90) { store.liveBySession[current]?.status == "busy" }
            await check("is ready on \(target.name)", 90) { store.liveBySession[current]?.status == "idle" }
            await check("keeps the pin and marks the old one done", 10) { store.pinnedIDs.contains(current) && !store.pinnedIDs.contains(previous) && store.archivedAt[previous] != nil }
            try? await Task.sleep(for: .seconds(5))
            let asked = await store.submit(question, files: [], to: current)
            print("asked \(asked)")
            await check("works there", 30) { store.liveBySession[current]?.status == "busy" }
            await check("finishes there", 90) { store.liveBySession[current]?.status == "idle" }
            try? await Task.sleep(for: .seconds(2))
        }
    }
}
#endif
