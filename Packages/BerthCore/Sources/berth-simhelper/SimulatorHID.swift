import BerthCore
import CoreGraphics
import Dispatch
import Foundation
import ObjectiveC

@objc private protocol LegacyHIDClient {
    @objc(sendWithMessage:freeWhenDone:completionQueue:completion:) func send(message: UnsafeMutableRawPointer, freeWhenDone: Bool, completionQueue: DispatchQueue, completion: @escaping (NSError?) -> Void)
}

final class SimulatorHID {
    private typealias Allocate = @convention(c) (AnyClass, Selector) -> UnsafeMutableRawPointer
    private typealias Initialize = @convention(c) (UnsafeMutableRawPointer, Selector, AnyObject, AutoreleasingUnsafeMutablePointer<NSError?>) -> Unmanaged<AnyObject>?
    private typealias MouseMessage = @convention(c) (UnsafePointer<CGPoint>, UnsafePointer<CGPoint>?, UInt32, Int32, CGFloat, CGFloat, UInt32) -> UnsafeMutableRawPointer?
    private typealias ButtonMessage = @convention(c) (Int32, Int32, Int32) -> UnsafeMutableRawPointer?
    private typealias ArbitraryMessage = @convention(c) (UInt32, UInt32, UInt32, UInt32) -> UnsafeMutableRawPointer?
    private typealias KeyMessage = @convention(c) (UInt32, UInt32) -> UnsafeMutableRawPointer?

    private let queue = DispatchQueue(label: "berth.simhelper.input", qos: .userInteractive)
    private let completionQueue = DispatchQueue(label: "berth.simhelper.ack", qos: .userInteractive)
    private let client: any LegacyHIDClient
    private let screen: SimulatorScreenGeometry
    private let mouseMessage: MouseMessage
    private let buttonMessage: ButtonMessage
    private let arbitraryMessage: ArbitraryMessage
    private let keyMessage: KeyMessage
    private var touchEdge = SimulatorHelperProtocol.Edge.regular

    init(device: NSObject, screen: SimulatorScreenGeometry) throws {
        self.screen = screen
        mouseMessage = try loadSymbol("IndigoHIDMessageForMouseNSEvent")
        buttonMessage = try loadSymbol("IndigoHIDMessageForButton")
        arbitraryMessage = try loadSymbol("IndigoHIDMessageForHIDArbitrary")
        keyMessage = try loadSymbol("IndigoHIDMessageForKeyboardArbitrary")

        let messageSend: UnsafeMutableRawPointer = try loadSymbol("objc_msgSend")
        let initialize = NSSelectorFromString("initWithDevice:error:")
        let send = NSSelectorFromString("sendWithMessage:freeWhenDone:completionQueue:completion:")
        guard let clientClass = NSClassFromString("SimulatorKit.SimDeviceLegacyHIDClient"),
              class_getInstanceMethod(clientClass, initialize) != nil,
              class_getInstanceMethod(clientClass, send) != nil else {
            throw HelperFailure("SimDeviceLegacyHIDClient is unavailable")
        }

        let allocated = unsafeBitCast(messageSend, to: Allocate.self)(clientClass, NSSelectorFromString("alloc"))
        var error: NSError?
        guard let object = unsafeBitCast(messageSend, to: Initialize.self)(allocated, initialize, device, &error)?.takeRetainedValue() else {
            throw HelperFailure("Could not initialize HID client. \(error?.localizedDescription ?? "No diagnostic")")
        }

        client = unsafeBitCast(object, to: (any LegacyHIDClient).self)
    }

    func send(_ command: SimulatorHelperProtocol.Command) throws {
        try queue.sync {
            try emit(command) { error in
                if let error { fail(HelperFailure("HID delivery failed. \(error.localizedDescription)")) }
            }
        }
    }

    func measureAcknowledgement(_ command: SimulatorHelperProtocol.Command) throws -> Double {
        let acknowledgement = DispatchSemaphore(value: 0)
        var completedAt = 0.0
        var deliveryError: NSError?
        let start = uptimeMilliseconds()
        try queue.sync {
            try emit(command) { error in
                completedAt = uptimeMilliseconds()
                deliveryError = error
                acknowledgement.signal()
            }
        }
        guard acknowledgement.wait(timeout: .now() + .seconds(5)) == .success else {
            throw HelperFailure("HID acknowledgement timed out")
        }

        if let deliveryError { throw HelperFailure("HID delivery failed. \(deliveryError.localizedDescription)") }

        return completedAt - start
    }

    func warmUp() async throws -> [Double] {
        let down = try measureAcknowledgement(.down(x: 1, y: 1, edge: SimulatorHelperProtocol.Edge.regular))
        try await Task.sleep(for: .milliseconds(30))
        let up = try measureAcknowledgement(.up(x: 1, y: 1))
        return [down, up]
    }

    private func emit(_ command: SimulatorHelperProtocol.Command, completion: @escaping (NSError?) -> Void) throws {
        let message: UnsafeMutableRawPointer?
        switch command {
        case let .down(x, y, edge):
            touchEdge = SimulatorHelperProtocol.touchDownEdge(explicit: edge, y: y, heightPoints: screen.points.height, hasHomeIndicator: screen.hasHomeIndicator)
            message = touch(x: x, y: y, eventType: 1)

        case let .move(x, y):
            // Indigo rejects NSEventType.mouseDragged, so a move repeats down.
            message = touch(x: x, y: y, eventType: 1)

        case let .up(x, y):
            message = touch(x: x, y: y, eventType: 2)
            touchEdge = .regular

        case let .button(button, direction):
            message = hardwareButton(button, direction: direction == .down ? 1 : 2)

        case let .key(usage, direction):
            message = keyMessage(UInt32(usage), direction == .down ? 1 : 2)

        case let .hid(page, usage, direction):
            message = arbitraryMessage(0x32, UInt32(page), UInt32(usage), direction == .down ? 1 : 2)
        }
        guard let message else { throw HelperFailure("Indigo could not encode \(command.line)") }

        client.send(message: message, freeWhenDone: true, completionQueue: completionQueue, completion: completion)
    }

    private func touch(x: Double, y: Double, eventType: Int32) -> UnsafeMutableRawPointer? {
        let size = screen.points
        var ratio = CGPoint(x: x / size.width, y: y / size.height)
        return mouseMessage(&ratio, nil, 0x32, eventType, 1, 1, touchEdge.rawValue)
    }

    private func hardwareButton(_ button: SimulatorHelperProtocol.Button, direction: UInt32) -> UnsafeMutableRawPointer? {
        let legacy: Int32
        switch button {
        case .home: return arbitraryMessage(0x32, 0x0C, 0x40, direction) ?? buttonMessage(0, Int32(direction), 0x33)

        case .lock: legacy = 0x1

        case .side: legacy = 0xBB8

        case .siri: legacy = 0x400002
        }
        if let message = buttonMessage(legacy, Int32(direction), 0x33) { return message }

        return button == .siri ? nil : arbitraryMessage(0x32, 0x0C, 0x30, direction)
    }
}
