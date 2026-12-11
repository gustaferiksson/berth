import AppKit
import CoreText
import SwiftUI

public struct GhosttyTheme: Equatable {
    public let isDark: Bool
    public let background: Color?
    public let chrome: Color?
    public var foreground: Color
    public let secondary: Color
    public let needsYou: Color
    public let warning: Color
    public let working: Color
    public let branch: Color
    public let merged: Color
    public let shellAttached: Color
    public let closed: Color
    public let unread: Color
    public let inlineCode: Color
    public let series: [Color]
    public var font: NSFont
    public var codeFont: NSFont
    public var composerFont: NSFont
    public var lineHeightMultiple: CGFloat = 1
    public var codeStyle: ReviewStyle?
    public var messageWidth: CGFloat = 860

    public init(values: [String: String]) {
        let background = values["background"].flatMap(RGB.init(hex:))
        let surface = background ?? RGB(red: 1, green: 1, blue: 1)
        let readable = { (key: String, fallback: Color, minimum: Double) -> Color in
            guard let rgb = values[key].flatMap(RGB.init(hex:)), rgb.contrast(with: surface) >= minimum else { return fallback }

            return rgb.color
        }
        isDark = surface.luminance < 0.18
        self.background = background?.color
        chrome = background?.color.mix(with: .black, by: isDark ? 0.4 : 0.05).mix(with: .white, by: 0.03)
        foreground = readable("foreground", .primary, 4.5)
        let foregroundRGB = values["foreground"].flatMap(RGB.init(hex:)) ?? RGB(red: 0, green: 0, blue: 0)
        let secondaryOpacity = isDark ? 0.6 : stride(from: 0.6, through: 1, by: 0.05).first { foregroundRGB.blended(over: surface, opacity: $0).contrast(with: surface) >= 4.5 } ?? 1
        secondary = foreground.opacity(secondaryOpacity)
        needsYou = readable("palette-3", .orange, 4.5)
        warning = readable("palette-3", isDark ? Color(red: 229 / 255, green: 192 / 255, blue: 123 / 255) : Color(red: 150 / 255, green: 108 / 255, blue: 30 / 255), 4.5)
        working = readable("palette-2", .green, 4.5)
        branch = readable("palette-6", .teal, 4.5)
        merged = readable("palette-5", .purple, 4.5)
        shellAttached = values["palette-13"] == values["palette-5"] ? .pink : readable("palette-13", .pink, 4.5)
        closed = readable("palette-1", .red, 4.5)
        unread = readable("palette-4", .blue, 4.5)
        inlineCode = isDark ? Color(red: 177 / 255, green: 185 / 255, blue: 249 / 255) : Color(red: 79 / 255, green: 70 / 255, blue: 229 / 255)
        let slots = [("palette-6", Color.teal), ("palette-1", .red), ("palette-4", .blue), ("palette-3", .yellow), ("palette-5", .purple), ("palette-2", .green)]
        series = slots.enumerated().map { index, slot in
            slots[(index + 1)...].contains { values[$0.0] == values[slot.0] } ? slot.1 : readable(slot.0, slot.1, 3)
        }
        let fontSize = values["font-size"].flatMap(Double.init) ?? 13
        let family = values["font-family"]?.trimmingCharacters(in: CharacterSet(charactersIn: "\"")) ?? "JetBrains Mono"
        let base = NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: fontSize) ?? .monospacedSystemFont(ofSize: fontSize, weight: .regular)
        let features = (values["font-feature"] ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.count >= 4 }.map { feature -> [String: Any] in
            let enabled = !feature.hasPrefix("-")
            let tag = String(feature.drop { $0 == "-" || $0 == "+" }.prefix(4))
            return [kCTFontOpenTypeFeatureTag as String: tag, kCTFontOpenTypeFeatureValue as String: enabled ? 1 : 0]
        }
        font = features.isEmpty ? base : NSFont(descriptor: base.fontDescriptor.addingAttributes([.featureSettings: features]), size: fontSize) ?? base
        codeFont = font
        composerFont = .systemFont(ofSize: fontSize)
    }
}

public struct RGB {
    public let red: Double
    public let green: Double
    public let blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    public init?(hex: String) {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }

        self.init(red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }

    public var color: Color { Color(red: red, green: green, blue: blue) }

    public var luminance: Double {
        let linear = [red, green, blue].map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
    }

    public func blended(over other: Self, opacity: Double) -> Self {
        Self(red: red * opacity + other.red * (1 - opacity), green: green * opacity + other.green * (1 - opacity), blue: blue * opacity + other.blue * (1 - opacity))
    }

    public func contrast(with other: Self) -> Double {
        let light = max(luminance, other.luminance)
        let dark = min(luminance, other.luminance)
        return (light + 0.05) / (dark + 0.05)
    }
}

public extension EnvironmentValues {
    @Entry var ghosttyTheme = GhosttyTheme(values: [:])
}
