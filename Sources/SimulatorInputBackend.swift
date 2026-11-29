import BerthCore
import CoreGraphics
import Foundation

@MainActor
protocol SimulatorInputBackend: AnyObject {
    var isAvailable: Bool { get }

    func touch(phase: SimulatorTouchPhase, x: Double, y: Double, device udid: String) async
    func button(usagePage: Int, usage: Int, isDown: Bool, device udid: String) async
    func key(usage: Int, isDown: Bool, device udid: String) async
    func supportsButton(usagePage: Int, usage: Int) -> Bool
}

enum SimulatorTouchPhase: Sendable {
    case down, move, up
}

final class AxeInputBackend: SimulatorInputBackend {
    private struct Button: Hashable, Sendable {
        let udid: String
        let name: String
    }

    weak var model: SimulatorModel?
    private var touches: [String: CGPoint] = [:]
    private var presses: [Button: [ContinuousClock.Instant]] = [:]

    var isAvailable: Bool {
        #if DEBUG
        if model?.commandRecorder != nil { return true }
        #endif
        return model?.hasAXe == true
    }

    func touch(phase: SimulatorTouchPhase, x: Double, y: Double, device udid: String) async {
        switch phase {
        case .down: touches[udid] = CGPoint(x: x, y: y)

        case .move: return

        case .up:
            guard let start = touches.removeValue(forKey: udid) else { return }

            let input: SimulatorInput = hypot(x - start.x, y - start.y) <= 6
                ? .tap(x: start.x, y: start.y)
                : .swipe(startX: start.x, startY: start.y, endX: x, endY: y)
            await dispatch(AXeCommand.arguments(for: input, udid: udid).arguments, device: udid)
        }
    }

    func button(usagePage: Int, usage: Int, isDown: Bool, device udid: String) async {
        guard let name = buttonName(usagePage: usagePage, usage: usage) else { return }

        let button = Button(udid: udid, name: name)
        if isDown {
            presses[button, default: []].append(ContinuousClock.now)
            return
        }
        guard let start = presses[button]?.popLast() else { return }

        if presses[button]?.isEmpty == true { presses[button] = nil }
        let held = start.duration(to: ContinuousClock.now)
        var arguments = AXeCommand.arguments(for: .button(name), udid: udid).arguments
        if held > .milliseconds(500) {
            let (seconds, attoseconds) = held.components
            arguments += ["--duration", String(Double(seconds) + Double(attoseconds) / 1e18)]
        }
        await dispatch(arguments, device: udid)
    }

    func key(usage _: Int, isDown _: Bool, device _: String) async {}

    func supportsButton(usagePage: Int, usage: Int) -> Bool {
        buttonName(usagePage: usagePage, usage: usage) != nil
    }

    private func buttonName(usagePage: Int, usage: Int) -> String? {
        switch (usagePage, usage) {
        case (12, 48): "lock"
        case (12, 64): "home"
        case (12, 207): "siri"
        default: nil
        }
    }

    private func dispatch(_ arguments: [String], device udid: String) async {
        guard let model else { return }

        if case let .failure(error) = await model.runAxe(udid: udid, arguments: arguments) {
            model.errorMessage = error.message
            return
        }
        await model.refreshFrame(of: udid)
    }
}

final class HelperInputBackend: SimulatorInputBackend {
    weak var model: SimulatorModel?
    private let fallback: AxeInputBackend

    init(fallback: AxeInputBackend) {
        self.fallback = fallback
    }

    var isAvailable: Bool { model?.hasActiveHelper == true || fallback.isAvailable }

    func touch(phase: SimulatorTouchPhase, x: Double, y: Double, device udid: String) async {
        guard let helper = model?.activeHelper(for: udid) else { return await fallback.touch(phase: phase, x: x, y: y, device: udid) }

        switch phase {
        case .down: helper.send(.down(x: x, y: y))

        case .move: helper.send(.move(x: x, y: y))

        case .up: helper.send(.up(x: x, y: y))
        }
    }

    func button(usagePage: Int, usage: Int, isDown: Bool, device udid: String) async {
        guard let helper = model?.activeHelper(for: udid) else {
            return await fallback.button(usagePage: usagePage, usage: usage, isDown: isDown, device: udid)
        }
        guard let page = UInt16(exactly: usagePage), let usage = UInt16(exactly: usage) else { return }

        let direction: SimulatorHelperProtocol.Direction = isDown ? .down : .up
        switch (page, usage) {
        case (12, 64): helper.send(.button(.home, direction))

        case (12, 48): helper.send(.button(.lock, direction))

        case (12, 207): helper.send(.button(.siri, direction))

        default: helper.send(.hid(page: page, usage: usage, direction))
        }
    }

    func key(usage: Int, isDown: Bool, device udid: String) async {
        guard let helper = model?.activeHelper(for: udid), let usage = UInt16(exactly: usage) else { return }

        helper.send(.key(usage, isDown ? .down : .up))
    }

    func supportsButton(usagePage: Int, usage: Int) -> Bool {
        model?.hasActiveHelper == true ? usagePage == 12 : fallback.supportsButton(usagePage: usagePage, usage: usage)
    }
}
