import CoreGraphics
import Foundation

public struct DeviceDisplayProfile: Equatable, Sendable {
    public let chromeIdentifier: String?
    public let maskName: String?
    public let pixelSize: CGSize
    public let scale: Double

    public var points: CGSize {
        guard scale > 0 else { return .zero }

        return CGSize(width: pixelSize.width / scale, height: pixelSize.height / scale)
    }

    public func matches(aspect: CGFloat) -> Bool {
        guard pixelSize.width > 0, pixelSize.height > 0, aspect > 0 else { return false }

        return abs(pixelSize.width / pixelSize.height / aspect - 1) < 0.01
    }
}

public enum DeviceProfile {
    private struct Profile: Decodable {
        let chromeIdentifier: String?
        let framebufferMask: String?
    }

    private struct Capabilities: Decodable {
        struct Inner: Decodable {
            struct Display: Decodable {
                let displayType: String?
                let chromeIdentifier: String?
                let framebufferMaskIdentifier: String?
                let width: Double?
                let height: Double?
                let scale: Double?
            }

            let displays: [Display]?
        }

        let capabilities: Inner
    }

    public static func displays(profile: Data, capabilities: Data?) -> [DeviceDisplayProfile] {
        let decoder = PropertyListDecoder()
        let decoded = capabilities.flatMap { try? decoder.decode(Capabilities.self, from: $0) }?.capabilities.displays ?? []
        let integrated = decoded.filter { display in
            display.displayType == "integrated" && display.chromeIdentifier != nil && (display.width ?? 0) > 0 && (display.height ?? 0) > 0
        }
        if !integrated.isEmpty {
            return integrated.map { display in
                DeviceDisplayProfile(chromeIdentifier: display.chromeIdentifier, maskName: display.framebufferMaskIdentifier, pixelSize: CGSize(width: display.width ?? 0, height: display.height ?? 0), scale: display.scale ?? 1)
            }
        }

        guard let single = try? decoder.decode(Profile.self, from: profile), single.chromeIdentifier != nil else { return [] }

        return [DeviceDisplayProfile(chromeIdentifier: single.chromeIdentifier, maskName: single.framebufferMask, pixelSize: .zero, scale: 1)]
    }
}

public struct DeviceChromeSpec: Decodable, Equatable, Sendable {
    public struct Sizing: Decodable, Equatable, Sendable {
        public let leftWidth: Double
        public let rightWidth: Double
        public let topHeight: Double
        public let bottomHeight: Double
    }

    public struct Images: Decodable, Equatable, Sendable {
        public let topLeft: String
        public let top: String
        public let topRight: String
        public let right: String
        public let bottomRight: String
        public let bottom: String
        public let bottomLeft: String
        public let left: String
        public let composite: String?
        public let sizing: Sizing
    }

    struct Paths: Decodable, Equatable {
        struct Border: Decodable, Equatable {
            let cornerRadiusX: Double
        }

        let simpleOutsideBorder: Border?
    }

    public let identifier: String
    public let images: Images
    let paths: Paths?

    public var outerCornerRadius: Double { paths?.simpleOutsideBorder?.cornerRadiusX ?? 0 }

    public static func parse(_ data: Data) -> Self? {
        try? JSONDecoder().decode(Self.self, from: data)
    }
}

public struct DeviceChromeLayout: Equatable, Sendable {
    public let size: CGSize
    public let screen: CGRect

    public init(size: CGSize, screen: CGRect) {
        self.size = size
        self.screen = screen
    }

    public init?(sizing: DeviceChromeSpec.Sizing, composite: CGSize?, screenPoints: CGSize?) {
        let insets = CGSize(width: sizing.leftWidth + sizing.rightWidth, height: sizing.topHeight + sizing.bottomHeight)
        let origin = CGPoint(x: sizing.leftWidth, y: sizing.topHeight)
        if let composite, composite.width > insets.width, composite.height > insets.height {
            self.init(size: composite, screen: CGRect(origin: origin, size: CGSize(width: composite.width - insets.width, height: composite.height - insets.height)))
            return
        }

        guard let screenPoints, screenPoints.width > 0, screenPoints.height > 0 else { return nil }

        self.init(size: CGSize(width: screenPoints.width + insets.width, height: screenPoints.height + insets.height), screen: CGRect(origin: origin, size: screenPoints))
    }

    public static func generic(screenAspect: CGFloat) -> Self {
        let width = 1000.0
        let inset = width * 0.04
        let height = width / max(screenAspect, 0.01)
        return Self(size: CGSize(width: width + inset * 2, height: height + inset * 2), screen: CGRect(x: inset, y: inset, width: width, height: height))
    }

    public var aspect: CGFloat { size.height > 0 ? size.width / size.height : 1 }

    public func fit(in container: CGSize) -> (body: CGRect, screen: CGRect) {
        guard size.width > 0, size.height > 0 else { return (.zero, .zero) }

        let scale = min(container.width / size.width, container.height / size.height)
        let body = CGRect(x: (container.width - size.width * scale) / 2, y: 0, width: size.width * scale, height: size.height * scale)
        let screen = CGRect(x: body.minX + screen.minX * scale, y: body.minY + screen.minY * scale, width: screen.width * scale, height: screen.height * scale)
        return (body, screen)
    }
}
