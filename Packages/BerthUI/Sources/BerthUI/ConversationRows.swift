import AppKit
import BerthCore
import ImageIO
import QuickLookUI
import SwiftUI
import UniformTypeIdentifiers

public let elapsedFormat = Duration.UnitsFormatStyle.units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2)

public func copyToPasteboard(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}

public extension EnvironmentValues {
    @Entry var conversationIsShown = true
}

public struct PausablePeriodicSchedule: TimelineSchedule {
    let interval: TimeInterval
    let paused: Bool

    public func entries(from startDate: Date, mode _: TimelineScheduleMode) -> UnfoldFirstSequence<Date> {
        sequence(first: startDate) { paused ? nil : Date(timeIntervalSinceReferenceDate: (($0.timeIntervalSinceReferenceDate / interval).rounded(.down) + 1) * interval) }
    }
}

public extension TimelineSchedule where Self == PausablePeriodicSchedule {
    static func every(_ interval: TimeInterval, paused: Bool) -> PausablePeriodicSchedule {
        PausablePeriodicSchedule(interval: interval, paused: paused)
    }
}

public struct ConversationElapsed: View {
    let since: Date

    @Environment(\.conversationIsShown) private var isShown

    public init(since: Date) {
        self.since = since
    }

    public var body: some View {
        TimelineView(.every(1, paused: !isShown)) { context in
            Text(Duration.seconds(max(0, context.date.timeIntervalSince(since)).rounded(.down)).formatted(elapsedFormat))
                .monospacedDigit()
        }
    }
}

public struct PromptImageLoader {
    public let load: @MainActor (String, Int) async -> Data?

    public init(load: @escaping @MainActor (String, Int) async -> Data?) {
        self.load = load
    }

    @MainActor
    public func callAsFunction(_ entryID: String, _ index: Int) async -> Data? {
        await load(entryID, index)
    }
}

public struct ToolImageLoader {
    public let load: @MainActor (String, RemoteImageVariant) async -> Data?

    public init(load: @escaping @MainActor (String, RemoteImageVariant) async -> Data?) {
        self.load = load
    }

    @MainActor
    public func callAsFunction(_ id: String, _ variant: RemoteImageVariant) async -> Data? {
        await load(id, variant)
    }
}

public struct ConversationToolOutput {
    public let load: @MainActor (String) async -> RemoteToolOutput?

    public init(load: @escaping @MainActor (String) async -> RemoteToolOutput?) {
        self.load = load
    }

    public func callAsFunction(_ toolID: String) async -> RemoteToolOutput? {
        await load(toolID)
    }
}

public enum ConversationToolState {
    case finished, running, waiting
}

public struct ConversationSpinner: View {
    let color: Color

    @Environment(\.conversationIsShown) private var isShown

    public init(color: Color = .primary) {
        self.color = color
    }

    public var body: some View {
        Spinning(period: 1, isAnimating: isShown) {
            Circle()
                .trim(from: 0, to: 0.75)
                .stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
        .frame(width: 14, height: 14)
        .accessibilityLabel("Loading")
    }
}

public struct ConversationImageTag: View {
    let number: Int
    var scale: CGFloat = 1

    public init(number: Int, scale: CGFloat = 1) {
        self.number = number
        self.scale = scale
    }

    private var font: NSFont {
        let size = NSFont.preferredFont(forTextStyle: .caption2, options: [:]).pointSize
        return .systemFont(ofSize: size * scale, weight: .bold)
    }

    public var body: some View {
        Text(verbatim: "#\(number)")
            .font(scale == 1 ? .caption2.weight(.bold) : Font(font))
            .foregroundStyle(.white)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 6 * scale)
            .padding(.vertical, 2 * scale)
            .background(.black.opacity(0.6), in: .capsule)
    }

    public var baselineOffset: CGFloat {
        font.descender - 2 * scale
    }

    @MainActor
    public func image(displayScale: CGFloat) -> NSImage? {
        let key = "\(number)@\(scale)@\(displayScale)" as NSString
        if let cached = Self.images.object(forKey: key) { return cached }

        let renderer = ImageRenderer(content: self)
        renderer.scale = displayScale
        guard let image = renderer.nsImage else { return nil }

        Self.images.setObject(image, forKey: key)
        return image
    }

    @MainActor private static let images = NSCache<NSString, NSImage>()
}
