import Foundation

extension Snapshot {
    #if DEBUG
    static let probesSimulatorLatency = UserDefaults.standard.bool(forKey: "snapshotSimulatorLatency")
    #else
    static let probesSimulatorLatency = false
    #endif
}

#if DEBUG
import AppKit
import BerthCore
import Darwin

extension Snapshot {
    static func captureSimulatorLatency(store: Store) async -> Never {
        let defaults = UserDefaults.standard
        func fail(_ reason: String) -> Never {
            print("simulator latency FAIL \(reason)")
            exit(1)
        }

        guard let account = getpwuid(getuid()),
              let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"], home.hasPrefix("/"),
              URL(filePath: home).resolvingSymlinksInPath().standardizedFileURL.path != URL(filePath: String(cString: account.pointee.pw_dir)).resolvingSymlinksInPath().standardizedFileURL.path,
              !store.persistsTabs,
              let udid = defaults.string(forKey: "snapshotSimulatorUDID").flatMap(UUID.init(uuidString:))
        else { fail("-snapshotSimulatorLatency needs a temporary CFFIXED_USER_HOME, persistence off and -snapshotSimulatorUDID") }
        guard let executable = SimulatorHelperClient.executable else { fail("The embedded berth-simhelper is missing") }
        guard let screen = NSScreen.main else { fail("No display for the frame sink") }

        let tapX = defaults.string(forKey: "snapshotSimulatorTapX") ?? "201"
        let tapY = defaults.string(forKey: "snapshotSimulatorTapY") ?? "406"
        guard let x = SimulatorHelperProtocol.coordinate(tapX[...]),
              let y = SimulatorHelperProtocol.coordinate(tapY[...]) else { fail("Invalid tap coordinates") }

        NSApp.setActivationPolicy(.accessory)
        let probe = SimulatorLatencyProbe(screen: screen)
        if let reason = await probe.run(executable: executable, udid: udid.uuidString, point: CGPoint(x: x, y: y), axePath: AxeRunner.locate(in: store.simulator.axeSearchPath)) {
            fail(reason)
        }
        exit(0)
    }
}

private final class SimulatorLatencyProbe {
    private let client = SimulatorHelperClient()
    private let sink = SimulatorFrameSink()
    private let view = NSView()
    private var ready: (points: CGSize, time: ContinuousClock.Instant)?
    private var ended: String?
    private var damage: [ContinuousClock.Instant] = []

    init(screen: NSScreen) {
        view.wantsLayer = true
        sink.attach(to: view, screen: screen)
    }

    func run(executable: URL, udid: String, point: CGPoint, axePath: String?) async -> String? {
        defer { sink.detach(from: view) }

        let running = Task {
            ended = await client.run(executable: executable, udid: udid) { event in
                switch event {
                case let .ready(points, _, surface, time):
                    ready = (points, time)
                    sink.push(surface)

                case let .surface(surface):
                    sink.push(surface)

                case let .frame(receivedAt):
                    damage.append(receivedAt)
                    sink.damage()

                case .ended:
                    break
                }
            }
        }
        let deadline = ContinuousClock.now + .seconds(17)
        while ready == nil, ended == nil, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }

        let failure: String?
        switch await measure(point: point) {
        case let .success(end):
            await measureAxe(path: axePath, udid: udid, from: point, to: end)
            failure = client.isRunning ? nil : (ended ?? "The helper stopped during the probe")

        case let .failure(error):
            failure = error.message
        }

        let pid = client.pid
        client.stop()
        await running.value
        if let pid {
            guard kill(pid, 0) == -1, errno == ESRCH else { return "The helper process survived stop" }

            print("helper process stopped")
        }
        return failure
    }

    private func measure(point: CGPoint) async -> Result<CGPoint, SimulatorError> {
        guard let ready, let spawn = client.spawnTime, let pid = client.pid, client.isRunning else {
            return .failure(SimulatorError(ended ?? "The helper did not become ready"))
        }

        Self.metric("helper spawn to ready ms", Self.milliseconds(ready.time - spawn))
        guard point.x <= ready.points.width, point.y <= ready.points.height else {
            return .failure(SimulatorError("The tap point is outside the simulator screen"))
        }

        let travel = ready.points.height * 0.35
        let end = CGPoint(x: point.x, y: point.y + (point.y >= travel ? -travel : travel))
        await measureTap(at: point)
        await measureDrag(from: point, to: end, pid: pid)
        await measureIdle(pid: pid)
        guard client.isRunning else { return .failure(SimulatorError(ended ?? "The helper stopped during the probe")) }
        guard sink.surfaceAssignments > 0 else { return .failure(SimulatorError("The frame sink did not present the helper’s IOSurface")) }

        return .success(end)
    }

    private func measureTap(at point: CGPoint) async {
        let down = ContinuousClock.now
        client.send(.down(x: point.x, y: point.y))
        let downCall = ContinuousClock.now - down
        try? await Task.sleep(for: .milliseconds(30))
        let up = ContinuousClock.now
        client.send(.up(x: point.x, y: point.y))
        let upCall = ContinuousClock.now - up
        try? await Task.sleep(for: .milliseconds(350))
        Self.metric("tap down send call ms", Self.milliseconds(downCall))
        Self.metric("tap up send call ms", Self.milliseconds(upCall))
        Self.metric("tap send to first damage ms", damage.first { $0 >= down }.map { Self.milliseconds($0 - down) })
    }

    private func measureDrag(from point: CGPoint, to end: CGPoint, pid: pid_t) async {
        let helperStart = await Self.helperCPU(pid: pid)
        let berthStart = Self.berthCPU()
        let assignments = sink.surfaceAssignments
        let start = ContinuousClock.now
        client.send(.down(x: point.x, y: point.y))
        var moves: [ContinuousClock.Instant] = []
        for step in 1...90 {
            try? await Task.sleep(until: start + .milliseconds(step * 10), clock: .continuous)
            let fraction = Double(step) / 90
            moves.append(.now)
            client.send(.move(x: point.x + (end.x - point.x) * fraction, y: point.y + (end.y - point.y) * fraction))
        }
        client.send(.up(x: end.x, y: end.y))
        let finish = ContinuousClock.now
        let berthEnd = Self.berthCPU()
        let seconds = Self.milliseconds(finish - start) / 1000
        let dragAssignments = sink.surfaceAssignments - assignments
        let helperEnd = await Self.helperCPU(pid: pid)

        try? await Task.sleep(until: finish + .milliseconds(250), clock: .continuous)
        let intervals = moves.compactMap { move in
            damage.first { $0 >= move && $0 - move <= .milliseconds(250) }.map { Self.milliseconds($0 - move) }
        }.sorted()
        let dragDamage = damage.count { $0 >= start && $0 <= finish }
        Self.metric("drag damage notices per second", Double(dragDamage) / seconds)
        Self.metric("drag layer contents assignments per second", Double(dragAssignments) / seconds)
        let median = intervals.isEmpty ? nil : (intervals[(intervals.count - 1) / 2] + intervals[intervals.count / 2]) / 2
        let p95 = intervals.isEmpty ? nil : intervals[Int(ceil(Double(intervals.count) * 0.95)) - 1]
        Self.metric("drag move to next damage median ms", median)
        Self.metric("drag move to next damage p95 ms", p95)
        print("drag moves with damage \(intervals.count) of \(moves.count)")
        Self.metric("drag Berth CPU seconds", berthEnd - berthStart)
        Self.metric("drag helper CPU seconds", helperStart.flatMap { start in helperEnd.map { $0 - start } })
    }

    private func measureIdle(pid: pid_t) async {
        try? await Task.sleep(for: .milliseconds(500))
        let helperStart = await Self.helperCPU(pid: pid)
        let berthStart = Self.berthCPU()
        let start = ContinuousClock.now
        let deadline = start + .seconds(5)
        try? await Task.sleep(until: deadline, clock: .continuous)
        let berthEnd = Self.berthCPU()
        let helperEnd = await Self.helperCPU(pid: pid)
        let notices = damage.count { $0 >= start && $0 <= deadline }
        print("idle damage notices in 5 s \(notices)")
        Self.metric("idle Berth CPU seconds", berthEnd - berthStart)
        Self.metric("idle helper CPU seconds", helperStart.flatMap { start in helperEnd.map { $0 - start } })
    }

    private func measureAxe(path: String?, udid: String, from point: CGPoint, to end: CGPoint) async {
        guard let path else {
            print("AXe baseline skipped because AXe is unavailable")
            return
        }

        let runner = AxeRunner()
        let inputs: [(String, SimulatorInput)] = [
            ("tap", .tap(x: point.x, y: point.y)),
            ("swipe", .swipe(startX: point.x, startY: point.y, endX: end.x, endY: end.y)),
        ]
        for (name, input) in inputs {
            let command = AXeCommand.arguments(for: input, udid: udid)
            let start = ContinuousClock.now
            let result = await runner.run(executable: path, udid: udid, arguments: command.arguments, stdin: command.stdin)
            let elapsed = Self.milliseconds(.now - start)
            Self.metric("AXe \(name) wall ms", elapsed)
            if result.status != 0 {
                print("AXe \(name) exited \(result.status) \(result.output.split(whereSeparator: \.isWhitespace).joined(separator: " "))")
            }
        }
    }

    private static func helperCPU(pid: pid_t) async -> Double? {
        let result = await SimctlRunner.run(executable: "/bin/ps", arguments: ["-o", "cputime=", "-p", String(pid)], timeout: .seconds(2))
        guard result.status == 0 else { return nil }

        let fields = result.output.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "-")
        let units = fields.last?.split(separator: ":").compactMap { Double($0) } ?? []
        guard units.count >= 2 else { return nil }

        let days = fields.count == 2 ? (Double(fields[0]) ?? 0) : 0
        return days * 86_400 + units.reduce(0) { $0 * 60 + $1 }
    }

    private static func berthCPU() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
    }

    private static func milliseconds(_ duration: Duration) -> Double {
        let parts = duration.components
        return Double(parts.seconds) * 1000 + Double(parts.attoseconds) / 1e15
    }

    private static func metric(_ name: String, _ value: Double?) {
        print("\(name) \(value.map { String(format: "%.3f", $0) } ?? "unavailable")")
    }
}
#endif
