import AppKit
import BerthCore
import BerthUI
import SwiftUI
import Testing

struct RenderTests {
    private static let output = URL(filePath: ProcessInfo.processInfo.environment["BERTH_RENDER_OUT"] ?? NSTemporaryDirectory()).appending(path: "berth-render")
    private static let themes: [ColorScheme: [String: String]] = [
        .dark: ["background": "#1d1f21", "foreground": "#c5c8c6", "palette-1": "#cc6666", "palette-2": "#b5bd68", "palette-3": "#f0c674", "palette-4": "#81a2be", "palette-5": "#b294bb"],
        .light: ["background": "#fafafa", "foreground": "#383a42", "palette-1": "#c4321f", "palette-2": "#2f7d32", "palette-3": "#8a6100", "palette-4": "#2f5fc4", "palette-5": "#8434a8"],
    ]

    @Test(arguments: [ColorScheme.dark, .light]) func rendersLeafViews(in scheme: ColorScheme) throws {
        try render("pill-buttons", scheme) {
            PillButtonGroup {
                Button("Back", systemImage: "chevron.left") {}
                Button("Forward", systemImage: "chevron.right") {}
                Button("Reload", systemImage: "arrow.clockwise") {}
            }
        }
        try render("buttons", scheme) {
            HStack {
                Button("Cancel") {}.buttonStyle(.berth)
                Button("Create Pull Request") {}.buttonStyle(.berthPrimary)
            }
        }
        try render("status", scheme) {
            HStack(spacing: 14) {
                StatusSlot(mark: .harness(Agent.claude.harness), state: .needsYou("Permission prompt"), isUnread: false)
                StatusSlot(mark: .harness(Agent.claude.harness), state: .needsYou("Should I merge it?", isQuestion: true), isUnread: false)
                StatusSlot(mark: .harness(Agent.codex.harness), state: nil, isUnread: true, isOpen: true, handoffSource: Agent.claude.harness)
                HarnessBadge(harness: Agent.codex.harness, size: 14)
                ContextRing(context: SessionContext(model: "opus", tokens: 124_000), window: 200_000)
            }
        }
        try render("checks", scheme) {
            ItemChecksList(checks: [
                .init(name: "Build Mac app", outcome: .passed, duration: 312),
                .init(name: "Lint", outcome: .failed, duration: 41),
                .init(name: "Build Berth Remote", outcome: .running),
                .init(name: "Release", outcome: .skipped),
            ])
            .frame(width: 340)
        }
        try render("labels", scheme) {
            HStack {
                ItemLabelChip(label: .init(name: "bug", color: "d73a4a"))
                ItemLabelChip(label: .init(name: "enhancement", color: "a2eeef"))
                ItemLabelChip(label: .init(name: "good first issue", color: "7057ff"))
            }
        }
        try render("badges", scheme) {
            HStack(spacing: 10) {
                TimelineBadge(symbol: "checkmark", fill: .green)
                TimelineBadge(symbol: "eye")
                TimelineBadge(symbol: "tag")
                ConversationImageTag(number: 1)
                ConversationImageTag(number: 12)
            }
        }
    }

    private func render(_ name: String, _ scheme: ColorScheme, @ViewBuilder content: () -> some View) throws {
        let theme = GhosttyTheme(values: Self.themes[scheme] ?? [:])
        let renderer = ImageRenderer(content: content()
            .padding(16)
            .background(theme.background ?? .clear)
            .environment(\.colorScheme, scheme)
            .environment(\.ghosttyTheme, theme))
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        try FileManager.default.createDirectory(at: Self.output, withIntermediateDirectories: true)
        try png.write(to: Self.output.appending(path: "\(name)-\(scheme == .dark ? "dark" : "light").png"))
    }
}
