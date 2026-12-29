import Foundation

public struct SimulatorDevice: Codable, Equatable, Sendable {
    public let udid: String
    public let name: String
    public let runtimeID: String
    public let runtimeName: String
    public let state: String
    public let isAvailable: Bool
    public let deviceTypeID: String?

    public var isBooted: Bool { state == "Booted" }

    public init(udid: String, name: String, runtimeID: String, runtimeName: String, state: String, isAvailable: Bool, deviceTypeID: String? = nil) {
        self.udid = udid
        self.name = name
        self.runtimeID = runtimeID
        self.runtimeName = runtimeName
        self.state = state
        self.isAvailable = isAvailable
        self.deviceTypeID = deviceTypeID
    }
}

public struct SimulatorCreationPair: Equatable, Sendable {
    public let runtimeID: String
    public let deviceTypeID: String
    public let deviceTypeName: String
}

public enum SimulatorCatalog {
    private static let runtimePrefix = "com.apple.CoreSimulator.SimRuntime."

    private struct DeviceList: Decodable {
        struct Entry: Decodable {
            let udid: String
            let name: String
            let state: String
            let isAvailable: Bool?
            let deviceTypeIdentifier: String?
        }

        let devices: [String: [Entry]]
    }

    private struct RuntimeList: Decodable {
        struct DeviceType: Decodable {
            let identifier: String
            let name: String
            let productFamily: String?
        }

        struct Runtime: Decodable {
            let identifier: String
            let version: String
            let platform: String?
            let isAvailable: Bool?
            let supportedDeviceTypes: [DeviceType]?
        }

        let runtimes: [Runtime]
    }

    public static func devices(from data: Data) -> [SimulatorDevice] {
        (try? allDevices(from: data))?.filter { $0.isAvailable && $0.runtimeID.hasPrefix(runtimePrefix + "iOS-") } ?? []
    }

    public static func allDevices(from data: Data) throws -> [SimulatorDevice] {
        let list = try JSONDecoder().decode(DeviceList.self, from: data)
        let devices = list.devices.flatMap { runtimeID, entries -> [SimulatorDevice] in
            let identifier = runtimeID.hasPrefix(runtimePrefix) ? String(runtimeID.dropFirst(runtimePrefix.count)) : runtimeID
            let parts = identifier.split(separator: "-")
            let version = parts.dropFirst().prefix { $0.allSatisfy(\.isNumber) }.joined(separator: ".")
            let runtimeName = version.isEmpty ? identifier : "\(parts[0]) \(version)"
            return entries.map { entry in
                SimulatorDevice(udid: entry.udid, name: entry.name, runtimeID: runtimeID, runtimeName: runtimeName, state: entry.state, isAvailable: entry.isAvailable == true, deviceTypeID: entry.deviceTypeIdentifier)
            }
        }
        return devices.sorted { ($0.name, $0.udid) < ($1.name, $1.udid) }
    }

    public static func deviceTypeBundles(from data: Data) -> [String: String] {
        struct Types: Decodable {
            struct Entry: Decodable {
                let identifier: String
                let bundlePath: String?
            }

            let devicetypes: [Entry]
        }

        guard let types = try? JSONDecoder().decode(Types.self, from: data) else { return [:] }

        return Dictionary(types.devicetypes.compactMap { entry in entry.bundlePath.map { (entry.identifier, $0) } }, uniquingKeysWith: { first, _ in first })
    }

    public static func creationPair(runtimes data: Data) -> SimulatorCreationPair? {
        guard let list = try? JSONDecoder().decode(RuntimeList.self, from: data) else { return nil }

        let candidates = list.runtimes.compactMap { runtime -> (runtime: RuntimeList.Runtime, version: [Int], phone: RuntimeList.DeviceType)? in
            guard runtime.platform == "iOS", runtime.isAvailable == true, let phone = runtime.supportedDeviceTypes?.first(where: { $0.productFamily == "iPhone" }) else { return nil }

            return (runtime, runtime.version.split(separator: ".").map { Int($0) ?? 0 }, phone)
        }
        let best = candidates.max { lhs, rhs in
            if lhs.version != rhs.version { return lhs.version.lexicographicallyPrecedes(rhs.version) }

            return (lhs.runtime.supportedDeviceTypes?.count ?? 0) < (rhs.runtime.supportedDeviceTypes?.count ?? 0)
        }
        return best.map { SimulatorCreationPair(runtimeID: $0.runtime.identifier, deviceTypeID: $0.phone.identifier, deviceTypeName: $0.phone.name) }
    }
}
