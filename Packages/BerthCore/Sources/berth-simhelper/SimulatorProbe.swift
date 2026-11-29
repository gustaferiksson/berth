import BerthCore
import CoreGraphics
import Foundation

enum SimulatorProbe: String {
    case tap, drag, idle

    func run(hid: SimulatorHID, frames: SimulatorFrames, screen: CGSize, point: CGPoint?) async throws {
        let position = point ?? CGPoint(x: screen.width / 2, y: screen.height * (self == .drag ? 0.75 : 0.5))
        guard position.x <= screen.width, position.y <= screen.height else {
            throw HelperFailure("Probe point is outside the simulator screen")
        }

        switch self {
        case .tap:
            try await measureTap(hid: hid, frames: frames, point: position)

        case .drag:
            try await measureDrag(hid: hid, frames: frames, from: position, toY: max(0, position.y - screen.height * 0.45))

        case .idle:
            let start = uptimeMilliseconds()
            try await Task.sleep(for: .seconds(5))
            let samples = frames.samples(from: start, through: start + 5000)
            writeLine("idle callbacks in 5 s \(samples.count)")
        }
    }

    private func measureTap(hid: SimulatorHID, frames: SimulatorFrames, point: CGPoint) async throws {
        let start = uptimeMilliseconds()
        let down = try hid.measureAcknowledgement(.down(x: point.x, y: point.y))
        try await Task.sleep(for: .milliseconds(30))
        let up = try hid.measureAcknowledgement(.up(x: point.x, y: point.y))
        try await Task.sleep(for: .milliseconds(1100))

        let samples = frames.samples(from: start, through: start + 1100)
        writeLine("tap HID ack ms \(Self.statistics([down, up]))")
        writeLine("down to first changed frame ms \(Self.firstChange(samples, after: start))")
    }

    private func measureDrag(hid: SimulatorHID, frames: SimulatorFrames, from point: CGPoint, toY: Double) async throws {
        let steps = 90
        let start = uptimeMilliseconds()
        _ = try hid.measureAcknowledgement(.down(x: point.x, y: point.y))
        var sendTimes: [Double] = []
        var acknowledgements: [Double] = []
        for step in 1...steps {
            let sent = uptimeMilliseconds()
            let y = point.y + (toY - point.y) * Double(step) / Double(steps)
            sendTimes.append(sent)
            try acknowledgements.append(hid.measureAcknowledgement(.move(x: point.x, y: y)))
            let wait = 8 - (uptimeMilliseconds() - sent)
            if wait > 0 { try await Task.sleep(for: .milliseconds(wait)) }
        }
        let end = uptimeMilliseconds()
        _ = try hid.measureAcknowledgement(.up(x: point.x, y: toY))

        let samples = frames.samples(from: start, through: end)
        let frameTimes = samples.map(\.time)
        let intervals = zip(frameTimes.dropFirst(), frameTimes).map { current, previous in current - previous }
        let cadence = intervals.count(where: { abs($0 - 1000 / 60) < 2 })
        let nextFrame = sendTimes.compactMap { time in frameTimes.first(where: { $0 >= time }).map { $0 - time } }
        let seconds = (end - start) / 1000
        writeLine(String(format: "drag moves/s %.1f", Double(steps) / seconds))
        writeLine(String(format: "frame callbacks/s %.1f", Double(frameTimes.count) / seconds))
        writeLine("60 Hz cadence \(cadence)/\(intervals.count) intervals within 2 ms of 16.67 ms. Interval ms \(Self.statistics(intervals))")
        writeLine("drag HID ack ms \(Self.statistics(acknowledgements))")
        writeLine("down to first changed frame ms \(Self.firstChange(samples, after: start))")
        writeLine("move to next frame ms \(Self.statistics(nextFrame))")
    }

    static func statistics(_ values: [Double]) -> String {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return "n=0" }

        let middle = sorted.count / 2
        let median = sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
        let p95 = sorted[Int(ceil(Double(sorted.count) * 0.95)) - 1]
        return String(format: "n=%d median=%.2f p95=%.2f", sorted.count, median, p95)
    }

    private static func firstChange(_ samples: [SimulatorFrames.Sample], after start: Double) -> String {
        guard let changed = samples.first(where: \.changed) else { return "unobserved" }

        return String(format: "%.2f", changed.time - start)
    }
}
