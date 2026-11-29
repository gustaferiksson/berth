@testable import BerthCore
import Foundation
import Testing

struct SimulatorCatalogTests {
    private let devicesJSON = Data("""
    {"devices": {
      "com.apple.CoreSimulator.SimRuntime.iOS-27-2": [
        {"udid":"B-2","name":"iPhone 17 Pro","state":"Shutdown","isAvailable":true},
        {"udid":"A-1","name":"iPhone 17 Pro","state":"Booted","isAvailable":true},
        {"udid":"C-3","name":"Broken","state":"Shutdown","isAvailable":false}
      ],
      "com.apple.CoreSimulator.SimRuntime.watchOS-12-0": [
        {"udid":"W-1","name":"Watch","state":"Shutdown","isAvailable":true}
      ],
      "com.apple.CoreSimulator.SimRuntime.iOS-26-4": [
        {"udid":"D-4","name":"iPad","state":"Shutting Down","isAvailable":true}
      ]
    }}
    """.utf8)

    private func runtime(_ id: String, version: String, available: Bool = true, platform: String = "iOS", types: [(String, String, String)]) -> String {
        let supported = types.map { "{\"identifier\":\"\($0.0)\",\"name\":\"\($0.1)\",\"productFamily\":\"\($0.2)\"}" }.joined(separator: ",")
        return "{\"identifier\":\"\(id)\",\"name\":\"iOS \(version)\",\"version\":\"\(version)\",\"platform\":\"\(platform)\",\"isAvailable\":\(available),\"supportedDeviceTypes\":[\(supported)]}"
    }

    @Test func devicesKeepOnlyAvailableIOSAndSortByNameThenUDID() {
        let devices = SimulatorCatalog.devices(from: devicesJSON)

        #expect(devices.map(\.udid) == ["D-4", "A-1", "B-2"])
        #expect(devices[1].runtimeName == "iOS 27.2")
        #expect(devices[1].isBooted)
        #expect(!devices[0].isBooted)
        #expect(devices[0].state == "Shutting Down")
    }

    @Test func devicesCarryTheirDeviceType() {
        let json = Data("""
        {"devices": {"com.apple.CoreSimulator.SimRuntime.iOS-27-2": [
          {"udid":"A-1","name":"Phone","state":"Booted","isAvailable":true,"deviceTypeIdentifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro"},
          {"udid":"B-2","name":"Old","state":"Shutdown","isAvailable":true}
        ]}}
        """.utf8)

        let devices = SimulatorCatalog.devices(from: json)

        #expect(devices.map(\.deviceTypeID) == [nil, "com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro"])
    }

    @Test func deviceTypeBundlesMapIdentifiersToProfileFolders() {
        let json = Data("""
        {"devicetypes": [
          {"identifier":"type.a","name":"A","bundlePath":"/profiles/A.simdevicetype"},
          {"identifier":"type.b","name":"B"}
        ]}
        """.utf8)

        #expect(SimulatorCatalog.deviceTypeBundles(from: json) == ["type.a": "/profiles/A.simdevicetype"])
        #expect(SimulatorCatalog.deviceTypeBundles(from: Data("nope".utf8)).isEmpty)
    }

    @Test func garbageGivesNoDevices() {
        #expect(SimulatorCatalog.devices(from: Data("nope".utf8)).isEmpty)
    }

    @Test func pairComesFromTheHighestRuntimeAndItsOwnFirstIPhone() throws {
        let json = "{\"runtimes\":[" + [
            runtime("com.apple.CoreSimulator.SimRuntime.iOS-26-4", version: "26.4", types: [("t.old", "iPhone 16", "iPhone")]),
            runtime("com.apple.CoreSimulator.SimRuntime.iOS-27-0", version: "27.0", types: [("t.pad", "iPad Pro", "iPad"), ("t.17", "iPhone 17", "iPhone"), ("t.16", "iPhone 16", "iPhone")]),
            runtime("com.apple.CoreSimulator.SimRuntime.iOS-27-9", version: "27.9", available: false, types: [("t.99", "iPhone 99", "iPhone")]),
            runtime("com.apple.CoreSimulator.SimRuntime.watchOS-27-0", version: "27.0", platform: "watchOS", types: [("t.w", "Watch", "Watch")]),
        ].joined(separator: ",") + "]}"

        let pair = try #require(SimulatorCatalog.creationPair(runtimes: Data(json.utf8)))

        #expect(pair == SimulatorCreationPair(runtimeID: "com.apple.CoreSimulator.SimRuntime.iOS-27-0", deviceTypeID: "t.17", deviceTypeName: "iPhone 17"))
    }

    @Test func sameVersionPrefersTheRuntimeWithMoreDeviceTypes() throws {
        let json = "{\"runtimes\":[" + [
            runtime("com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4", version: "27.2", types: [("t.duo", "iPhone Duo", "iPhone")]),
            runtime("com.apple.CoreSimulator.SimRuntime.iOS-27-2", version: "27.2", types: [("t.18", "iPhone 18 Pro", "iPhone"), ("t.17", "iPhone 17 Pro", "iPhone")]),
        ].joined(separator: ",") + "]}"

        let pair = try #require(SimulatorCatalog.creationPair(runtimes: Data(json.utf8)))

        #expect(pair.runtimeID == "com.apple.CoreSimulator.SimRuntime.iOS-27-2")
        #expect(pair.deviceTypeName == "iPhone 18 Pro")
    }

    @Test func noUsableRuntimeGivesNoPair() {
        let json = "{\"runtimes\":[" + runtime("com.apple.CoreSimulator.SimRuntime.iOS-27-0", version: "27.0", available: false, types: [("t", "iPhone", "iPhone")]) + "]}"

        #expect(SimulatorCatalog.creationPair(runtimes: Data(json.utf8)) == nil)
    }
}
