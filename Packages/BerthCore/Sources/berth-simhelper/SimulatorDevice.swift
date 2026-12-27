import BerthCore
import CoreGraphics
import Darwin
import Foundation

func loadSymbol<Function>(_ name: String) throws -> Function {
    guard let address = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else {
        throw HelperFailure("Missing symbol \(name)")
    }

    return unsafeBitCast(address, to: Function.self)
}

extension NSObject {
    func simulatorValue(_ key: String) -> Any? {
        guard responds(to: NSSelectorFromString(key)) else { return nil }

        return value(forKey: key)
    }

    func simulatorObject(_ name: String) -> NSObject? {
        let selector = NSSelectorFromString(name)
        guard responds(to: selector) else { return nil }

        return perform(selector)?.takeUnretainedValue() as? NSObject
    }
}

enum CoreSimulatorDevice {
    static func attach(udid: UUID) throws -> NSObject {
        let developerDirectory = try selectedDeveloperDirectory()
        try loadFrameworks(developerDirectory: developerDirectory)

        let contextSelector = NSSelectorFromString("sharedServiceContextForDeveloperDir:error:")
        let deviceSetSelector = NSSelectorFromString("defaultDeviceSetWithError:")
        guard let contextClass = NSClassFromString("SimServiceContext") as? NSObject.Type,
              contextClass.responds(to: contextSelector),
              let context = contextClass.perform(contextSelector, with: developerDirectory, with: nil)?.takeUnretainedValue() as? NSObject,
              context.responds(to: deviceSetSelector),
              let deviceSet = context.perform(deviceSetSelector, with: nil)?.takeUnretainedValue() as? NSObject,
              let devices = deviceSet.simulatorValue("devices") as? [NSObject] else {
            throw HelperFailure("CoreSimulator device set is unavailable")
        }
        guard let device = devices.first(where: { $0.simulatorValue("UDID") as? UUID == udid }) else {
            throw HelperFailure("Simulator \(udid) was not found")
        }

        try requireBooted(device)
        return device
    }

    static func requireBooted(_ device: NSObject) throws {
        guard let state = device.simulatorValue("stateString") as? String else {
            throw HelperFailure("Simulator state is unavailable")
        }
        guard state == "Booted" else {
            throw HelperFailure("Simulator is \(state), expected Booted")
        }
    }

    private static func selectedDeveloperDirectory() throws -> String {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        process.arguments = ["-p"]
        process.standardOutput = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let directory = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard process.terminationStatus == 0, directory.hasPrefix("/") else {
            throw HelperFailure("xcode-select -p did not return a developer directory")
        }

        return directory
    }

    private static func loadFrameworks(developerDirectory: String) throws {
        guard dlopen("/Library/Developer/PrivateFrameworks/CoreSimulator.framework/CoreSimulator", RTLD_NOW) != nil else {
            throw HelperFailure("Could not load CoreSimulator. \(dlopenError())")
        }

        let framework = "SimulatorKit.framework/SimulatorKit"
        let shared = "\(developerDirectory)/../SharedFrameworks/\(framework)"
        if dlopen(shared, RTLD_NOW) != nil { return }
        let sharedError = dlopenError()
        let legacy = "\(developerDirectory)/Library/PrivateFrameworks/\(framework)"
        guard dlopen(legacy, RTLD_NOW) != nil else {
            throw HelperFailure("Could not load SimulatorKit. \(sharedError) \(dlopenError())")
        }
    }

    private static func dlopenError() -> String {
        dlerror().map { String(cString: $0) } ?? "No loader diagnostic"
    }
}

struct SimulatorScreenGeometry {
    let pixels: CGSize
    let scale: Double
    let hasHomeIndicator: Bool

    var points: CGSize { CGSize(width: pixels.width / scale, height: pixels.height / scale) }

    init(pixels: CGSize, scale: Double) throws {
        guard Self.valid(pixels), scale.isFinite, scale > 0 else { throw HelperFailure("Invalid screen size") }

        self.pixels = pixels
        self.scale = scale
        hasHomeIndicator = false
    }

    init(device: NSObject) throws {
        guard let type = device.simulatorValue("deviceType") as? NSObject else {
            throw HelperFailure("Simulator device type is unavailable")
        }

        let capabilities = Self.capabilities(for: type)
        let dimensions = capabilities["ScreenDimensionsCapability"] as? [String: NSNumber]
        let typePixels = (type.simulatorValue("mainScreenSize") as? NSValue)?.sizeValue
        let plistPixels = CGSize(width: dimensions?["main-screen-width"]?.doubleValue ?? 0, height: dimensions?["main-screen-height"]?.doubleValue ?? 0)
        let nativePixels = typePixels.flatMap { Self.valid($0) ? $0 : nil } ?? plistPixels
        let plistScale = dimensions?["main-screen-scale"]?.doubleValue
        let typeScale = (type.simulatorValue("mainScreenScale") as? NSNumber)?.doubleValue
        let nativeScale = typeScale.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? plistScale ?? 0
        let points = CGSize(width: nativePixels.width / nativeScale, height: nativePixels.height / nativeScale)
        guard Self.valid(nativePixels), nativeScale.isFinite, nativeScale > 0,
              Self.valid(points), SimulatorInput.coordinateRange.contains(points.width), SimulatorInput.coordinateRange.contains(points.height) else {
            throw HelperFailure("Simulator native screen geometry is unavailable")
        }

        pixels = nativePixels
        scale = nativeScale
        hasHomeIndicator = (capabilities["HomeButtonType"] as? NSNumber)?.intValue == 2
    }

    private static func valid(_ size: CGSize) -> Bool {
        size.width.isFinite && size.height.isFinite && size.width > 0 && size.height > 0
    }

    private static func capabilities(for type: NSObject) -> [String: Any] {
        guard let path = type.simulatorValue("bundlePath") as? String,
              let url = Bundle(path: path)?.url(forResource: "capabilities", withExtension: "plist"),
              let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let capabilities = plist["capabilities"] as? [String: Any] else { return [:] }

        return capabilities
    }
}
