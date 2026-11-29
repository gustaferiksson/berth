import CoreGraphics
import Foundation

public enum SimulatorScale: String, Codable, CaseIterable, Sendable {
    case fit, physical, point, pixel

    public var title: String {
        switch self {
        case .fit: "Fit"
        case .physical: "Physical Size"
        case .point: "Point Accurate"
        case .pixel: "Pixel Accurate"
        }
    }

    public func screenSize(pixels: CGSize, points: CGSize, hdpi: Double, macPointsPerInch: CGFloat, backingScale: CGFloat) -> CGSize? {
        let size: CGSize
        switch self {
        case .fit: return nil

        case .physical:
            guard hdpi > 0, macPointsPerInch > 0 else { return nil }

            size = CGSize(width: pixels.width / hdpi * macPointsPerInch, height: pixels.height / hdpi * macPointsPerInch)

        case .point: size = points

        case .pixel:
            guard backingScale > 0 else { return nil }

            size = CGSize(width: pixels.width / backingScale, height: pixels.height / backingScale)
        }
        guard size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite else { return nil }

        return size
    }
}

public struct DeviceDisplayProfile: Equatable, Sendable {
    public let chromeIdentifier: String?
    public let maskName: String?
    public let pixelSize: CGSize
    public let scale: Double
    public let hdpi: Double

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
                let hdpi: Double?
            }

            let displays: [Display]?
        }

        let capabilities: Inner
    }

    public static func displays(profile: Data, capabilities: Data?) -> [DeviceDisplayProfile] {
        let decoder = PropertyListDecoder()
        let decoded = capabilities.flatMap { try? decoder.decode(Capabilities.self, from: $0) }?.capabilities.displays ?? []
        let integrated = decoded.filter { display in
            display.displayType == "integrated" && (display.width ?? 0) > 0 && (display.height ?? 0) > 0
        }
        if !integrated.isEmpty {
            return integrated.map { display in
                DeviceDisplayProfile(chromeIdentifier: display.chromeIdentifier, maskName: display.framebufferMaskIdentifier, pixelSize: CGSize(width: display.width ?? 0, height: display.height ?? 0), scale: display.scale ?? 1, hdpi: display.hdpi ?? 0)
            }
        }

        guard let single = try? decoder.decode(Profile.self, from: profile), single.chromeIdentifier != nil else { return [] }

        return [DeviceDisplayProfile(chromeIdentifier: single.chromeIdentifier, maskName: single.framebufferMask, pixelSize: .zero, scale: 1, hdpi: 0)]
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

    public struct Input: Decodable, Equatable, Sendable {
        public enum Position: Sendable {
            case normal, rollover
        }

        private enum Anchor: String, Decodable, Sendable {
            case left, right, top, bottom
        }

        private enum CodingKeys: CodingKey {
            case name, accessibilityTitle, usagePage, usage, image, imageDown, imageDownDrawMode, onTop, anchor, align, offsets, normal, rollover, x, y
        }

        public let name: String
        public let accessibilityTitle: String
        public let usagePage: Int?
        public let usage: Int?
        public let image: String
        public let imageDown: String?
        public let imageDownDrawMode: String?
        public let onTop: Bool
        private let anchor: Anchor
        private let align: String?
        private let offset: CGPoint
        private let rolloverOffset: CGPoint?

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let offsets = try container.nestedContainer(keyedBy: CodingKeys.self, forKey: .offsets)
            let normal = try offsets.nestedContainer(keyedBy: CodingKeys.self, forKey: .normal)
            image = try container.decode(String.self, forKey: .image)
            name = try container.decodeIfPresent(String.self, forKey: .name) ?? image
            accessibilityTitle = try container.decodeIfPresent(String.self, forKey: .accessibilityTitle) ?? name
            usagePage = try container.decodeIfPresent(Int.self, forKey: .usagePage)
            usage = try container.decodeIfPresent(Int.self, forKey: .usage)
            imageDown = try container.decodeIfPresent(String.self, forKey: .imageDown)
            imageDownDrawMode = try container.decodeIfPresent(String.self, forKey: .imageDownDrawMode)
            onTop = (try? container.decode(Bool.self, forKey: .onTop)) ?? false
            anchor = try container.decode(Anchor.self, forKey: .anchor)
            align = try? container.decode(String.self, forKey: .align)
            offset = try CGPoint(x: normal.decode(Double.self, forKey: .x), y: normal.decode(Double.self, forKey: .y))
            if let rollover = try? offsets.nestedContainer(keyedBy: CodingKeys.self, forKey: .rollover),
               let x = try? rollover.decode(Double.self, forKey: .x),
               let y = try? rollover.decode(Double.self, forKey: .y) {
                rolloverOffset = CGPoint(x: x, y: y)
            } else {
                rolloverOffset = nil
            }
        }

        public func rect(buttonSize: CGSize, bodySize: CGSize, position: Position = .normal) -> CGRect {
            let offset = switch position {
            case .normal: self.offset
            case .rollover: rolloverOffset ?? self.offset
            }
            let origin = switch anchor {
            case .left: CGPoint(x: offset.x - buttonSize.width, y: offset.y)
            case .right: CGPoint(x: bodySize.width + offset.x, y: offset.y)
            case .top: CGPoint(x: align == "trailing" ? bodySize.width + offset.x - buttonSize.width : offset.x, y: offset.y - buttonSize.height)
            case .bottom: CGPoint(x: bodySize.width / 2 + offset.x - buttonSize.width / 2, y: bodySize.height + offset.y)
            }
            return CGRect(origin: origin, size: buttonSize)
        }
    }

    struct Paths: Decodable, Equatable {
        struct Border: Decodable, Equatable {
            let cornerRadiusX: Double
        }

        let simpleOutsideBorder: Border?
    }

    private enum CodingKeys: CodingKey {
        case identifier, images, paths, inputs
    }

    public let identifier: String
    public let images: Images
    public let inputs: [Input]
    let paths: Paths?

    public var outerCornerRadius: Double { paths?.simpleOutsideBorder?.cornerRadiusX ?? 0 }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        identifier = try container.decode(String.self, forKey: .identifier)
        images = try container.decode(Images.self, forKey: .images)
        paths = try container.decodeIfPresent(Paths.self, forKey: .paths)

        var inputs: [Input] = []
        if var entries = try? container.nestedUnkeyedContainer(forKey: .inputs) {
            while !entries.isAtEnd, let entry = try? entries.superDecoder() {
                if let input = try? Input(from: entry) { inputs.append(input) }
            }
        }
        self.inputs = inputs
    }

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

    public func expanded(toInclude rects: [CGRect]) -> (layout: Self, origin: CGPoint) {
        let bounds = rects.reduce(CGRect(origin: .zero, size: size)) { $0.union($1) }
        return (Self(size: bounds.size, screen: screen.offsetBy(dx: -bounds.minX, dy: -bounds.minY)), bounds.origin)
    }

    public func fit(in container: CGSize) -> (body: CGRect, screen: CGRect) {
        guard size.width > 0, size.height > 0 else { return (.zero, .zero) }

        let scale = min(container.width / size.width, container.height / size.height)
        let body = CGRect(x: (container.width - size.width * scale) / 2, y: 0, width: size.width * scale, height: size.height * scale)
        let screen = CGRect(x: body.minX + screen.minX * scale, y: body.minY + screen.minY * scale, width: screen.width * scale, height: screen.height * scale)
        return (body, screen)
    }

    public func scaled(screenSize: CGSize) -> (body: CGRect, screen: CGRect) {
        guard screen.width > 0 else { return (.zero, .zero) }

        let factor = screenSize.width / screen.width
        let body = CGRect(x: 0, y: 0, width: size.width * factor, height: size.height * factor)
        let screen = CGRect(origin: CGPoint(x: screen.minX * factor, y: screen.minY * factor), size: screenSize)
        return (body, screen)
    }
}
