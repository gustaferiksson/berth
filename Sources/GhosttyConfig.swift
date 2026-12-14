import CoreText
import Foundation
import GhosttyTerminal
import SwiftUI
import UniformTypeIdentifiers

enum GhosttyConfig {
    static let home = FileManager.default.homeDirectoryForCurrentUser.path
    static let directories = ["\(home)/.config/ghostty", "\(home)/Library/Application Support/com.mitchellh.ghostty"]
    static let configFiles = directories.flatMap { ["\($0)/config", "\($0)/config.ghostty"] }.filter { FileManager.default.fileExists(atPath: $0) }
    // App shortcuts the embedded surface would otherwise swallow (Settings, new, palette, find, search, quit, close window, fullscreen, tab switching).
    static let appKeybinds = (
        ["super+comma", "super+shift+comma", "super+n", "super+t", "super+k", "super+q", "super+f", "super+shift+f", "super+shift+d", "super+shift+a", "super+shift+w", "super+alt+w", "super+enter"]
            + ["super+9", "super+shift+[", "super+shift+]", "ctrl+tab", "ctrl+shift+tab"]
            + (1...8).flatMap { ["super+\($0)", "super+digit_\($0)"] }
    ).map { "keybind = \($0)=unbind" }

    static func registerBundledFonts() {
        let urls = Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? []
        CTFontManagerRegisterFontURLs(urls as CFArray, .process, true, nil)
    }

    static var prefersDark: Bool {
        switch AppearanceMode.stored {
        case .dark: true
        case .light: false
        case .system: UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
        }
    }

    static let watchedPaths = directories + ["\(home)/.config"]
    static let overrideFile = "\(home)/.config/berth/ghostty"
    static let overrideExample = """
    # Ghostty settings that apply only inside Berth, read after your Ghostty config.
    # font-size = 14
    # theme = Atom One Dark
    # cursor-style = bar

    """

    private(set) static var overrideIssue: String?

    static let controller: TerminalController = {
        let controller = TerminalController(configSource: .generated(load().contents), theme: TerminalTheme())
        if let issue = controller.lastConfigurationIssue {
            NSLog("Berth: Ghostty config issue: %@", issue)
        }
        overrideIssue = dropRejectedOverrides(from: controller)
        return controller
    }()

    // swiftlint:disable:next blocking_io - small local config read synchronously to build the terminal controller before the first frame
    static var overrideText: String { (try? String(contentsOfFile: overrideFile, encoding: .utf8)) ?? "" }

    static var appliedValues: [String: String] {
        _ = controller
        return load(overrides: overrideIssue == nil ? overrideText : "").values
    }

    static func reload() {
        controller.updateConfigSource(.generated(load().contents))
        overrideIssue = dropRejectedOverrides(from: controller)
    }

    static func editOverrides() {
        if !FileManager.default.fileExists(atPath: overrideFile) {
            try? FileManager.default.createDirectory(atPath: (overrideFile as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try? overrideExample.write(toFile: overrideFile, atomically: true, encoding: .utf8)
        }
        #if DEBUG
        if SettingsSnapshot.output != nil {
            print("snapshot edit \(overrideFile)")
            return
        }
        #endif
        let url = URL(filePath: overrideFile)
        guard let editor = NSWorkspace.shared.urlForApplication(toOpen: .plainText) else {
            NSWorkspace.shared.activateFileViewerSelecting([url])
            return
        }

        NSWorkspace.shared.open([url], withApplicationAt: editor, configuration: NSWorkspace.OpenConfiguration())
    }

    static func revealOverrides() {
        let url = URL(filePath: overrideFile)
        guard FileManager.default.fileExists(atPath: overrideFile) else {
            NSWorkspace.shared.open(url.deletingLastPathComponent().deletingLastPathComponent())
            return
        }

        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // libghostty rejects the whole config on any diagnostic, so a bad override line must not cost the user's own config.
    private static func dropRejectedOverrides(from controller: TerminalController) -> String? {
        guard let issue = controller.lastConfigurationIssue, !overrideText.isEmpty else { return nil }

        controller.updateConfigSource(.generated(load(overrides: "").contents))
        return controller.lastConfigurationIssue == nil ? issue.replacing(/\S+\.conf:/, with: "line ") : nil
    }

    static func load(overrides: String = overrideText) -> (contents: String, values: [String: String]) {
        #if DEBUG
        let themeOverride = (UserDefaults.standard.string(forKey: "snapshotGhosttyTheme") ?? SnapshotThemes.requested).map { "theme = \($0)" }
        #else
        let themeOverride: String? = nil
        #endif
        let userConfig = themeOverride ?? configFiles
            // swiftlint:disable:next blocking_io - small local config read synchronously to build the terminal controller before the first frame
            .compactMap { try? String(contentsOfFile: $0, encoding: .utf8) }
            .joined(separator: "\n")
        let lines = (userConfig + "\n" + overrides).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let themeContents = settings(in: lines).last { $0.key == "theme" }.flatMap { themeFile(named: $0.value) } ?? ""
        let withoutTheme = lines.filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("theme") }
        let combined = [themeContents] + withoutTheme
        let values = settings(in: combined.flatMap { $0.split(separator: "\n").map(String.init) }).reduce(into: [String: String]()) { values, setting in
            if setting.key == "font-feature" {
                values[setting.key] = [values[setting.key], setting.value].compactMap(\.self).joined(separator: ",")
                return
            }

            guard setting.key == "palette" else {
                values[setting.key] = setting.value
                return
            }

            let entry = setting.value.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if entry.count == 2 { values["palette-\(entry[0])"] = entry[1] }
        }
        return ((combined + appKeybinds).joined(separator: "\n"), values)
    }

    static var themeName: String? {
        // swiftlint:disable:next blocking_io - the Terminal settings page shows the theme from the user's small config, which can change while it is open
        let lines = (configFiles.compactMap { try? String(contentsOfFile: $0, encoding: .utf8) } + [overrideIssue == nil ? overrideText : ""])
            .flatMap { $0.split(separator: "\n").map(String.init) }
        return settings(in: lines).last { $0.key == "theme" }?.value
    }

    static func colorConfiguration(_ values: [String: String]) -> TerminalConfiguration {
        let keys = ["background", "foreground", "selection-background", "selection-foreground", "cursor-color", "cursor-text"]
        let palette = (0..<16).compactMap { index in values["palette-\(index)"].map { TerminalConfigCommand.palette(index: index, color: $0) } }
        let colors = keys.compactMap { key in values[key].map { TerminalConfigCommand.custom(key: key, value: $0) } }
        return (colors + palette).reduce(TerminalConfiguration()) { $0.appending($1) }
    }

    private static func settings(in lines: [String]) -> [(key: String, value: String)] {
        lines.compactMap { line in
            let parts = line.split(separator: "=", maxSplits: 1)
            guard parts.count == 2, !line.trimmingCharacters(in: .whitespaces).hasPrefix("#") else { return nil }

            return (parts[0].trimmingCharacters(in: .whitespaces), parts[1].trimmingCharacters(in: .whitespaces))
        }
    }

    private static func themeFile(named value: String) -> String? {
        let isDark = prefersDark
        let variants = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let name = variants.first { $0.hasPrefix(isDark ? "dark:" : "light:") }.map { String($0.drop { $0 != ":" }.dropFirst()) } ?? value
        #if DEBUG
        if let fixture = SnapshotThemes.fixtures[name] { return fixture }
        #endif
        return ["\(home)/.config/ghostty/themes/\(name)", "/Applications/Ghostty.app/Contents/Resources/ghostty/themes/\(name)"]
            .lazy
            // swiftlint:disable:next blocking_io - small local config read synchronously to build the terminal controller before the first frame
            .compactMap { try? String(contentsOfFile: $0, encoding: .utf8) }
            .first
    }
}
