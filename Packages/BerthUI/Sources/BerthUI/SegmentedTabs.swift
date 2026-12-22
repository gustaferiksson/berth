import AppKit
import SwiftUI

public struct SegmentedTab<Value: Hashable> {
    public let value: Value
    public let title: String
    public var symbol: String?
    public var count: String?
    public var help: String?
    public var badge: Color?

    public init(value: Value, title: String, symbol: String? = nil, count: String? = nil, help: String? = nil, badge: Color? = nil) {
        self.value = value
        self.title = title
        self.symbol = symbol
        self.count = count
        self.help = help
        self.badge = badge
    }

    fileprivate func text(for label: SegmentLabel) -> String {
        if label == .symbol { return "" }
        if label == .title { return title }
        return count.map { "\(title) \($0)" } ?? title
    }
}

private enum SegmentLabel {
    case titleAndCount
    case title
    case symbol
}

public struct SegmentedTabs<Value: Hashable>: View {
    let title: String
    let tabs: [SegmentedTab<Value>]
    @Binding var selection: Value

    public init(title: String, tabs: [SegmentedTab<Value>], selection: Binding<Value>) {
        self.title = title
        self.tabs = tabs
        _selection = selection
    }

    public var body: some View {
        ViewThatFits(in: .horizontal) {
            if tabs.contains(where: { $0.count != nil }) {
                control(.titleAndCount)
            }
            control(.title)
            if tabs.allSatisfy({ $0.symbol != nil }) {
                control(.symbol)
            }
        }
    }

    @ViewBuilder
    private func control(_ label: SegmentLabel) -> some View {
        if #available(macOS 27, *) {
            NativeSegmentedTabs(title: title, tabs: tabs, label: label, selection: $selection)
        } else {
            Picker(title, selection: $selection) {
                ForEach(tabs, id: \.value) { tab in
                    if label == .symbol, let symbol = tab.symbol {
                        Image(systemName: symbol).accessibilityLabel(tab.title).tag(tab.value)
                    } else {
                        Text(tab.text(for: label)).tag(tab.value)
                    }
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }
}

@available(macOS 27, *)
private struct NativeSegmentedTabs<Value: Hashable>: NSViewRepresentable {
    let title: String
    let tabs: [SegmentedTab<Value>]
    let label: SegmentLabel
    @Binding var selection: Value

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl(labels: [], trackingMode: .selectOne, target: context.coordinator, action: #selector(Coordinator.select(_:)))
        control.role = .tabs
        control.borderShape = .capsule
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.parent = self
        control.setAccessibilityLabel(title)
        let size = NSControl.ControlSize(context.environment.controlSize) ?? .regular
        if control.controlSize != size {
            control.controlSize = size
            context.coordinator.fitting = nil
        }
        if control.segmentCount != tabs.count {
            control.segmentCount = tabs.count
            context.coordinator.imageKeys = [:]
            context.coordinator.fitting = nil
        }

        for (index, tab) in tabs.enumerated() {
            let text = tab.text(for: label)
            if control.label(forSegment: index) != text {
                control.setLabel(text, forSegment: index)
                context.coordinator.fitting = nil
            }
            let help = tab.help ?? tab.title
            if control.toolTip(forSegment: index) != help { control.setToolTip(help, forSegment: index) }
            let imageKey = "\(label == .symbol ? tab.symbol ?? "" : "")|\(tab.badge.map { "\($0)" } ?? "")"
            if context.coordinator.imageKeys[index] != imageKey {
                context.coordinator.imageKeys[index] = imageKey
                context.coordinator.fitting = nil
                control.setImage(image(for: tab), forSegment: index)
            }
        }

        let selected = tabs.firstIndex { $0.value == selection } ?? -1
        if control.selectedSegment != selected {
            control.selectedSegment = selected
            context.coordinator.fitting = nil
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView control: NSSegmentedControl, context: Context) -> CGSize? {
        let fitting = context.coordinator.fitting ?? control.fittingSize
        if control.window != nil, fitting.height > 0 { context.coordinator.fitting = fitting }
        guard let width = proposal.width, width.isFinite else { return fitting }

        return CGSize(width: width, height: fitting.height)
    }

    private func image(for tab: SegmentedTab<Value>) -> NSImage? {
        let badge = tab.badge.map { NSImage.SymbolConfiguration(paletteColors: [NSColor($0)]) }
        let description = badge == nil ? tab.title : [tab.title, tab.help].compactMap(\.self).joined(separator: ", ")
        if label == .symbol, let symbol = tab.symbol {
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: description)
            return badge.flatMap { image?.withSymbolConfiguration($0) } ?? image
        }
        guard let badge else { return nil }

        return NSImage(systemSymbolName: "circle.fill", accessibilityDescription: description)?
            .withSymbolConfiguration(badge.applying(NSImage.SymbolConfiguration(pointSize: 6, weight: .regular)))
    }

    @MainActor
    final class Coordinator: NSObject {
        var parent: NativeSegmentedTabs
        var imageKeys: [Int: String] = [:]
        var fitting: CGSize?

        init(parent: NativeSegmentedTabs) {
            self.parent = parent
        }

        @objc func select(_ control: NSSegmentedControl) {
            guard parent.tabs.indices.contains(control.selectedSegment) else { return }

            let value = parent.tabs[control.selectedSegment].value
            if value != parent.selection { parent.selection = value }
        }
    }
}
