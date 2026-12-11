import AppKit
import BerthCore
import SwiftUI

public enum ReviewColorScheme: String, CaseIterable {
    case oneDark, oneLight, gitHubDark, gitHubLight, terminal

    public var title: String {
        if self == .oneDark { return "One Dark" }
        if self == .oneLight { return "One Light" }
        if self == .gitHubDark { return "GitHub Dark" }
        if self == .gitHubLight { return "GitHub Light" }
        return "Match Terminal"
    }
}

public struct ReviewStyle: Equatable {
    public static let colorSchemeKey = "reviewColorScheme"
    public static let syntaxColorsKey = "reviewSyntaxColors"
    public static let fontFamilyKey = "reviewFontFamily"
    public static let fontSizeKey = "reviewFontSize"
    public static let lineHeightKey = "reviewLineHeight"
    public static let showsMinimapKey = "reviewShowsMinimap"
    public static let showsBlameKey = "reviewShowsBlame"
    public static let wrapsLinesKey = "reviewWrapsLines"
    public static let monospacedFamilies = Set((NSFontManager.shared.availableFontNames(with: .fixedPitchFontMask) ?? []).compactMap { NSFont(name: $0, size: 12)?.familyName }).sorted()

    private struct Syntax: Equatable {
        let keyword: NSColor
        let string: NSColor
        let number: NSColor
        let type: NSColor
        let function: NSColor
        let property: NSColor
        let tag: NSColor
        let `operator`: NSColor
        let comment: NSColor
        let variable: NSColor
        let constant: NSColor
        let regexp: NSColor
        let brackets: [NSColor]
    }

    public let isDark: Bool
    public let font: NSFont
    public let lineHeight: CGFloat
    public let background: NSColor
    public let foreground: NSColor
    public let secondary: NSColor
    public let gutterForeground: NSColor
    public let currentLineNumber: NSColor
    public let selection: NSColor
    public let removedLine: NSColor
    public let addedLine: NSColor
    public let removedWord: NSColor
    public let addedWord: NSColor
    public let filler: NSColor
    public let commentBackground: NSColor
    public let commentBorder: NSColor
    public let error: NSColor
    public let warning: NSColor
    public let link: NSColor
    public let indentGuide: NSColor
    private let commentFont: NSFont
    private let italicFont: NSFont
    private let syntax: Syntax
    private(set) var vscode: VSCodeTheme?

    public init(scheme: ReviewColorScheme, fontFamily: String, fontSize: Double, lineHeightMultiple: Double, ghostty: GhosttyTheme) {
        let size = fontSize > 0 ? fontSize : ghostty.font.pointSize
        let font = (fontFamily.isEmpty ? nil : NSFontManager.shared.font(withFamily: fontFamily, traits: [], weight: 5, size: size)) ?? ghostty.font.withSize(size)
        let lineHeight = ((font.ascender - font.descender + font.leading) * lineHeightMultiple).rounded(.up)
        let hex = { (rgba: UInt32) in NSColor(srgbRed: CGFloat(rgba >> 24) / 255, green: CGFloat(rgba >> 16 & 0xFF) / 255, blue: CGFloat(rgba >> 8 & 0xFF) / 255, alpha: CGFloat(rgba & 0xFF) / 255) }

        if scheme == .oneDark {
            self.init(
                isDark: true, font: font, lineHeight: lineHeight, ghostty: ghostty, italicComments: true, indentGuide: hex(0x3B4048FF),
                background: hex(0x282C34FF), foreground: hex(0xABB2BFFF), gutterForeground: hex(0x495162FF), selection: hex(0x67769660),
                removedLine: hex(0x9A353D40), addedLine: hex(0x10986833), removedWord: hex(0x9A353D80), addedWord: hex(0x10986866),
                syntax: Syntax(keyword: hex(0xC678DDFF), string: hex(0x98C379FF), number: hex(0xD19A66FF), type: hex(0xE5C07BFF), function: hex(0x61AFEFFF), property: hex(0xE06C75FF), tag: hex(0xE06C75FF), operator: hex(0x56B6C2FF), comment: hex(0x5C6370FF), variable: hex(0xE06C75FF), constant: hex(0xE5C07BFF), regexp: hex(0xE06C75FF), brackets: [hex(0xD19A66FF), hex(0xC678DDFF), hex(0x56B6C2FF)])
            )
            return
        }
        if scheme == .oneLight {
            self.init(
                isDark: false, font: font, lineHeight: lineHeight, ghostty: ghostty, italicComments: true,
                background: hex(0xFAFAFAFF), foreground: hex(0x383A42FF), gutterForeground: hex(0x9D9D9FFF), selection: hex(0xE5E5E6FF),
                removedLine: hex(0xE4564926), addedLine: hex(0x50A14F26), removedWord: hex(0xE456494D), addedWord: hex(0x50A14F4D),
                syntax: Syntax(keyword: hex(0xA626A4FF), string: hex(0x50A14FFF), number: hex(0x986801FF), type: hex(0xC18401FF), function: hex(0x4078F2FF), property: hex(0xE45649FF), tag: hex(0xE45649FF), operator: hex(0x0184BCFF), comment: hex(0xA0A1A7FF), variable: hex(0xE45649FF), constant: hex(0xC18401FF), regexp: hex(0xE45649FF), brackets: [hex(0x986801FF), hex(0xA626A4FF), hex(0x0184BCFF)])
            )
            return
        }
        if scheme == .gitHubDark {
            self.init(
                isDark: true, font: font, lineHeight: lineHeight, ghostty: ghostty, italicComments: false,
                background: hex(0x0D1117FF), foreground: hex(0xE6EDF3FF), gutterForeground: hex(0x6E7681FF), selection: hex(0x264F78FF),
                removedLine: hex(0xDA363326), addedLine: hex(0x23863626), removedWord: hex(0xFF7B724D), addedWord: hex(0x3FB9504D),
                syntax: Syntax(keyword: hex(0xFF7B72FF), string: hex(0xA5D6FFFF), number: hex(0x79C0FFFF), type: hex(0xFFA657FF), function: hex(0xD2A8FFFF), property: hex(0x79C0FFFF), tag: hex(0x7EE787FF), operator: hex(0xFF7B72FF), comment: hex(0x8B949EFF), variable: hex(0xE6EDF3FF), constant: hex(0x79C0FFFF), regexp: hex(0xA5D6FFFF), brackets: [hex(0x79C0FFFF), hex(0xFF7B72FF), hex(0xD2A8FFFF)])
            )
            return
        }
        if scheme == .gitHubLight {
            self.init(
                isDark: false, font: font, lineHeight: lineHeight, ghostty: ghostty, italicComments: false,
                background: hex(0xFFFFFFFF), foreground: hex(0x1F2328FF), gutterForeground: hex(0x8C959FFF), selection: hex(0xADD6FFFF),
                removedLine: hex(0xFFCECB4D), addedLine: hex(0xACEEBB4D), removedWord: hex(0xFF818266), addedWord: hex(0x6FDD8B80),
                syntax: Syntax(keyword: hex(0xCF222EFF), string: hex(0x0A3069FF), number: hex(0x0550AEFF), type: hex(0x953800FF), function: hex(0x8250DFFF), property: hex(0x0550AEFF), tag: hex(0x116329FF), operator: hex(0xCF222EFF), comment: hex(0x6E7781FF), variable: hex(0x1F2328FF), constant: hex(0x0550AEFF), regexp: hex(0x0A3069FF), brackets: [hex(0x0550AEFF), hex(0xCF222EFF), hex(0x8250DFFF)])
            )
            return
        }
        self.init(
            isDark: ghostty.isDark, font: font, lineHeight: lineHeight, ghostty: ghostty, italicComments: false,
            background: ghostty.background.map(NSColor.init) ?? .textBackgroundColor, foreground: NSColor(ghostty.foreground), gutterForeground: NSColor(ghostty.secondary), selection: NSColor.selectedContentBackgroundColor.withAlphaComponent(0.35),
            removedLine: NSColor(ghostty.closed).withAlphaComponent(0.2), addedLine: NSColor(ghostty.working).withAlphaComponent(0.2), removedWord: NSColor(ghostty.closed).withAlphaComponent(0.35), addedWord: NSColor(ghostty.working).withAlphaComponent(0.35),
            syntax: Syntax(keyword: NSColor(ghostty.merged), string: NSColor(ghostty.working), number: NSColor(ghostty.needsYou), type: NSColor(ghostty.branch), function: NSColor(ghostty.unread), property: NSColor(ghostty.closed), tag: NSColor(ghostty.branch), operator: NSColor(ghostty.foreground), comment: NSColor(ghostty.secondary), variable: NSColor(ghostty.closed), constant: NSColor(ghostty.branch), regexp: NSColor(ghostty.closed), brackets: [NSColor(ghostty.needsYou), NSColor(ghostty.merged), NSColor(ghostty.foreground)])
        )
    }

    private init(isDark: Bool, font: NSFont, lineHeight: CGFloat, ghostty: GhosttyTheme, italicComments: Bool, indentGuide: NSColor? = nil, background: NSColor, foreground: NSColor, gutterForeground: NSColor, selection: NSColor, removedLine: NSColor, addedLine: NSColor, removedWord: NSColor, addedWord: NSColor, syntax: Syntax) {
        self.isDark = isDark
        self.font = font
        self.lineHeight = lineHeight
        self.background = background
        self.foreground = foreground
        self.gutterForeground = gutterForeground
        secondary = foreground.withAlphaComponent(0.6)
        currentLineNumber = foreground
        self.selection = selection
        self.removedLine = removedLine
        self.addedLine = addedLine
        self.removedWord = removedWord
        self.addedWord = addedWord
        filler = foreground.withAlphaComponent(0.05)
        commentBackground = foreground.withAlphaComponent(0.06)
        commentBorder = foreground.withAlphaComponent(0.15)
        error = NSColor(ghostty.closed)
        warning = NSColor(ghostty.needsYou)
        link = syntax.function
        self.indentGuide = indentGuide ?? foreground.withAlphaComponent(0.12)
        italicFont = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
        commentFont = italicComments ? italicFont : font
        self.syntax = syntax
    }

    public static func stored(ghostty: GhosttyTheme) -> Self {
        let scheme = ReviewColorScheme(rawValue: UserDefaults.standard.string(forKey: colorSchemeKey) ?? "") ?? .terminal
        let source = SyntaxColorSource(rawValue: UserDefaults.standard.string(forKey: syntaxColorsKey) ?? "") ?? .terminal
        return matching(scheme: scheme, fontFamily: "", fontSize: 0, lineHeightMultiple: 1, ghostty: ghostty).withSyntaxColors(source)
    }

    public static func matching(scheme: ReviewColorScheme, fontFamily: String, fontSize: Double, lineHeightMultiple: Double, ghostty: GhosttyTheme) -> Self {
        let style = Self(scheme: scheme, fontFamily: fontFamily, fontSize: fontSize, lineHeightMultiple: lineHeightMultiple, ghostty: ghostty)
        return style.isDark == ghostty.isDark ? style : Self(scheme: .terminal, fontFamily: fontFamily, fontSize: fontSize, lineHeightMultiple: lineHeightMultiple, ghostty: ghostty)
    }

    public func withSyntaxColors(_ source: SyntaxColorSource) -> Self {
        guard source == .vscode, let theme = VSCodeTheme.active, theme.isDark == isDark else { return self }

        var style = self
        style.vscode = theme
        return style
    }

    public func color(forCapture capture: String) -> NSColor {
        if let vscode { return vscode.color(forCapture: capture) }

        let kind = String(capture.prefix { $0 != "." })
        if kind == "comment" { return syntax.comment }
        if capture == "string.regexp" { return syntax.regexp }
        if capture.hasPrefix("punctuation.bracket."), let depth = Int(capture.suffix(1)) { return syntax.brackets[depth] }
        if ["operator", "escape"].contains(kind) || capture == "string.escape" { return syntax.operator }
        if ["property", "attribute"].contains(kind) || ["string.special.key", "variable.member"].contains(capture) { return syntax.property }
        if kind == "tag" { return syntax.tag }
        if ["keyword", "charset", "import", "keyframes", "media", "namespace", "supports"].contains(kind) || capture == "text.title" { return syntax.keyword }
        if ["string", "character"].contains(kind) || capture == "text.literal" { return syntax.string }
        if ["constant", "variable.builtin"].contains(capture) { return syntax.constant }
        if ["number", "boolean", "constant"].contains(kind) { return syntax.number }
        if ["variable", "variable.parameter"].contains(capture) { return syntax.variable }
        if ["type", "constructor"].contains(kind) { return syntax.type }
        if kind == "function" || ["text.uri", "text.reference"].contains(capture) { return syntax.function }
        return foreground
    }

    public func color(for severity: LanguageServerDiagnostic.Severity?) -> NSColor {
        if severity == .error { return error }
        if severity == .warning { return warning }
        return secondary
    }

    public func font(forCapture capture: String) -> NSFont {
        if let vscode { return vscode.isItalic(forCapture: capture) ? italicFont : font }

        return capture.hasPrefix("comment") ? commentFont : font
    }
}

public extension ReviewStyle {
    var inlineCode: NSColor {
        isDark ? NSColor(srgbRed: 177 / 255, green: 185 / 255, blue: 249 / 255, alpha: 1) : NSColor(srgbRed: 79 / 255, green: 70 / 255, blue: 229 / 255, alpha: 1)
    }
}
