import CoreGraphics
import Foundation

public enum SimulatorHinge: String, Codable, CaseIterable, Sendable {
    case open, closed

    public var title: String {
        switch self {
        case .open: "Open"
        case .closed: "Closed"
        }
    }
}

public struct SimulatorDisplay: Codable, Equatable, Sendable {
    public let id: Int
    public let isActive: Bool
    public let rotation: Int
    public let pixels: CGSize
    public let scale: Double
    private let isPrimary: Bool

    public var hinge: SimulatorHinge { isPrimary ? .closed : .open }

    public var points: CGSize {
        let mounted = CGSize(width: pixels.width / scale, height: pixels.height / scale)
        return rotation.isMultiple(of: 180) ? mounted : CGSize(width: mounted.height, height: mounted.width)
    }

    private struct Report: Decodable {
        struct Result: Decodable {
            let displays: [Display]
        }

        struct Display: Decodable {
            let displayId: Int
            let active: Bool?
            let primary: Bool?
            let currentOrientation: String?
            let nativeSize: [Double]
            let pointScale: Double
            let type: [String: [String: String]]
        }

        let result: Result
    }

    public static func integrated(devicectl data: Data) -> [Self] {
        guard let report = try? JSONDecoder().decode(Report.self, from: data) else { return [] }

        return report.result.displays.compactMap { display in
            guard display.type["integrated"] != nil, display.nativeSize.count == 2, display.pointScale > 0 else { return nil }

            let rotation = display.currentOrientation.flatMap { Int($0.trimmingPrefix("rot")) } ?? 0
            let pixels = CGSize(width: display.nativeSize[0], height: display.nativeSize[1])
            return Self(id: display.displayId, isActive: display.active == true, rotation: rotation, pixels: pixels, scale: display.pointScale, isPrimary: display.primary == true)
        }
    }

    /// The screen in use when a device has several, nil for a device with one.
    public static func inUse(among displays: [Self]) -> Self? {
        displays.count > 1 ? displays.first(where: \.isActive) : nil
    }
}
