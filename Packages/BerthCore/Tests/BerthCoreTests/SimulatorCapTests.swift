@testable import BerthCore
import Testing

struct SimulatorCapTests {
    private let pro = SimulatorDevice(udid: "pro", name: "iPhone 17 Pro", runtimeID: "iOS-27-2", runtimeName: "iOS 27.2", state: "Booted", isAvailable: true)
    private let air = SimulatorDevice(udid: "air", name: "iPhone Air", runtimeID: "iOS-27-2", runtimeName: "iOS 27.2", state: "Booted", isAvailable: true)
    private let ipad = SimulatorDevice(udid: "ipad", name: "iPad Pro", runtimeID: "iOS-27-2", runtimeName: "iOS 27.2", state: "Shutdown", isAvailable: true)

    @Test func underCapAllowsBoot() {
        #expect(SimulatorCap.decision(booting: ipad.udid, devices: [pro, ipad], limit: 2, bootOrder: []) == .allowed)
    }

    @Test func atCapNamesEveryRunningDevice() {
        let decision = SimulatorCap.decision(booting: ipad.udid, devices: [pro, air, ipad], limit: 2, bootOrder: [])
        let message = "Already running 2 of 2 (iPhone 17 Pro, iPhone Air). Shut one down first, or raise Maximum running simulators in Settings."

        #expect(decision == .refused(.init(message: message, oldestBootedByBerth: nil)))
    }

    @Test func offersOldestStillRunningDeviceBerthBooted() {
        var ownership = SimulatorOwnership()
        ownership.markBooted(ipad.udid)
        ownership.markBooted(air.udid)
        ownership.markBooted(pro.udid)
        ownership.markBooted(air.udid)
        let decision = SimulatorCap.decision(booting: nil, devices: [pro, air, ipad], limit: 2, bootOrder: ownership.booted)

        guard case let .refused(refusal) = decision else {
            Issue.record("Expected a cap refusal")
            return
        }

        #expect(refusal.oldestBootedByBerth == air)
    }

    @Test func noShutdownOfferWhenAllRunningDevicesStartedOutsideBerth() {
        let decision = SimulatorCap.decision(booting: nil, devices: [pro, air, ipad], limit: 2, bootOrder: [ipad.udid])

        guard case let .refused(refusal) = decision else {
            Issue.record("Expected a cap refusal")
            return
        }

        #expect(refusal.oldestBootedByBerth == nil)
    }

    @Test func alreadyBootedDeviceIsAllowedAtCap() {
        #expect(SimulatorCap.decision(booting: pro.udid, devices: [pro, air], limit: 2, bootOrder: []) == .allowed)
    }
}
