import AppKit
import os
import SwiftUI

private let tabBarLog = Logger(subsystem: "dev.gustaf.berth", category: "tab-bar")

enum NativeTabBarSupport {
    private static let barSelectors = ["addTabBarViewItem:", "removeTabBarViewItem:", "selectTabBarViewItem:", "setDelegate:", "setShouldShowAddButton:", "setEnabled:", "setForcesActiveWindowState:"]
    private static let itemSelectors = ["setLabel:", "setToolTip:", "setAccessoryViews:"]

    static let isSupported: Bool = {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "snapshotTabBarFallback") { return false }
        #endif
        guard let barClass = NSClassFromString("NSTabBar") as? NSView.Type,
              let itemClass = NSClassFromString("NSTabBarItem") as? NSObject.Type,
              barSelectors.allSatisfy({ barClass.instancesRespond(to: NSSelectorFromString($0)) }),
              itemSelectors.allSatisfy({ itemClass.instancesRespond(to: NSSelectorFromString($0)) }),
              let delegate = NSProtocolFromString("NSTabBarDelegate")
        else { return false }

        var count: UInt32 = 0
        guard let required = protocol_copyMethodDescriptionList(delegate, true, true, &count) else { return true }

        defer { free(required) }
        let unimplemented = (0..<Int(count)).compactMap { required[$0].name }.filter { !NativeTabBarCoordinator.instancesRespond(to: $0) }
        if !unimplemented.isEmpty { tabBarLog.error("NSTabBarDelegate requires \(unimplemented.map(NSStringFromSelector).joined(separator: ", "), privacy: .public)") }
        return unimplemented.isEmpty
    }()
}

private final class TabBarContainer: NSView {
    var onWindow: (() -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { onWindow?() }
    }
}

struct NativeTabBar: NSViewRepresentable {
    static var isSupported: Bool { NativeTabBarSupport.isSupported }

    let items: [DocumentTabItem]
    let selection: UUID?
    let select: (UUID) -> Void
    let close: (UUID) -> Void
    let move: (UUID, Int) -> Void
    let actions: (UUID) -> [DocumentTabAction]
    let onFailure: () -> Void

    func makeCoordinator() -> NativeTabBarCoordinator { NativeTabBarCoordinator(owner: self) }

    func makeNSView(context: Context) -> NSView {
        let container = TabBarContainer()
        container.onWindow = { [coordinator = context.coordinator] in coordinator.attached() }
        guard let bar = context.coordinator.makeBar() else { return container }

        bar.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            bar.topAnchor.constraint(equalTo: container.topAnchor),
            bar.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        return container
    }

    func updateNSView(_ view: NSView, context: Context) {
        view.appearance = NSAppearance(named: context.environment.colorScheme == .dark ? .darkAqua : .aqua)
        context.coordinator.owner = self
        context.coordinator.sync()
    }
}

private final class ActionBox {
    let perform: () -> Void

    init(perform: @escaping () -> Void) {
        self.perform = perform
    }
}

final class NativeTabBarCoordinator: NSObject {
    private struct Entry {
        var spec: DocumentTabItem
        let item: NSObject
    }

    var owner: NativeTabBar
    private var bar: NSView?
    private var entries: [Entry] = []
    private var selectedID: UUID?
    private var hasFailed = false

    init(owner: NativeTabBar) {
        self.owner = owner
    }

    func makeBar() -> NSView? {
        guard let barClass = NSClassFromString("NSTabBar") as? NSView.Type else { return nil }

        let bar = barClass.init(frame: NSRect(x: 0, y: 0, width: 600, height: DocumentTabBar.height))
        self.bar = bar
        guarded {
            bar.setValue(self, forKey: "delegate")
            bar.setValue(false, forKey: "shouldShowAddButton")
            bar.setValue(true, forKey: "forcesActiveWindowState")
            bar.setValue(true, forKey: "enabled")
        }
        return bar
    }

    func attached() {
        sync()
        Task { @MainActor in
            guarded {
                for selector in ["_windowChangedKeyState", "_updateButtonStateAndKeyLoop"].map(NSSelectorFromString) where bar?.responds(to: selector) == true {
                    bar?.perform(selector)
                }
            }
        }
    }

    func sync() {
        guard let bar, bar.window != nil, !hasFailed else { return }

        guarded {
            let ids = owner.items.map(\.id)
            let isStructural = ids != entries.map(\.spec.id)
            if isStructural {
                for entry in entries where !ids.contains(entry.spec.id) { remove(entry) }
                if !ids.starts(with: entries.map(\.spec.id)) {
                    for entry in entries { remove(entry) }
                }
                for spec in owner.items where !entries.contains(where: { $0.spec.id == spec.id }) { append(spec) }
            }
            for (index, entry) in entries.enumerated() {
                guard let spec = owner.items.first(where: { $0.id == entry.spec.id }), spec != entry.spec else { continue }

                configure(entry.item, with: spec)
                entries[index].spec = spec
            }
            guard let selection = owner.selection, isStructural || selection != selectedID, let entry = entries.first(where: { $0.spec.id == selection }) else { return }

            selectedID = selection
            bar.perform(NSSelectorFromString("selectTabBarViewItem:"), with: entry.item)
        }
    }

    private func append(_ spec: DocumentTabItem) {
        guard let bar, let itemClass = NSClassFromString("NSTabBarItem") as? NSObject.Type else { return }

        let item = itemClass.init()
        configure(item, with: spec)
        entries.append(Entry(spec: spec, item: item))
        bar.perform(NSSelectorFromString("addTabBarViewItem:"), with: item)
    }

    private func remove(_ entry: Entry) {
        bar?.perform(NSSelectorFromString("removeTabBarViewItem:"), with: entry.item)
        entries.removeAll { $0.item === entry.item }
    }

    private func configure(_ item: NSObject, with spec: DocumentTabItem) {
        item.setValue(spec.title, forKey: "label")
        item.setValue(spec.help, forKey: "toolTip")
        item.setValue(spec.dot.map { [Self.dotView(NSColor($0))] } ?? [], forKey: "accessoryViews")
    }

    private static func dotView(_ color: NSColor) -> NSView {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 7, height: 7))
        view.wantsLayer = true
        view.layer?.backgroundColor = color.cgColor
        view.layer?.cornerRadius = 3.5
        view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([view.widthAnchor.constraint(equalToConstant: 7), view.heightAnchor.constraint(equalToConstant: 7)])
        return view
    }

    private func guarded(_ work: () -> Void) {
        do {
            try BerthExceptionCatcher.perform(work)
        } catch {
            guard !hasFailed else { return }

            hasFailed = true
            tabBarLog.error("NSTabBar threw, using the SwiftUI strip: \(error.localizedDescription, privacy: .public)")
            owner.onFailure()
        }
    }

    private func id(of item: NSObject) -> UUID? {
        entries.first { $0.item === item }?.spec.id
    }

    @objc(createNewTabInTabBar:) func createNewTab(_: NSView) {}

    @objc(selectedTabBarViewItemAfterClosingCurrentTabInTabBar:) func itemAfterClosing(_: NSView) -> NSObject? {
        guard let index = entries.firstIndex(where: { $0.spec.id == selectedID }) else { return entries.last?.item }

        let remaining = entries.enumerated().filter { $0.offset != index }.map(\.element)
        return remaining.isEmpty ? nil : remaining[min(index, remaining.count - 1)].item
    }

    @objc(tabBar:acceptDrop:index:) func acceptDrop(_: NSView, _: NSObject, _: UInt) -> Bool { false }
    @objc(tabBar:acceptTabDrop:index:) func acceptTabDrop(_: NSView, _: NSObject, _: UInt) -> Bool { false }

    @objc(tabBar:closeTabBarViewItem:) func closeItem(_: NSView, _ item: NSObject) {
        guard let id = id(of: item) else { return }

        owner.close(id)
    }

    @objc(tabBar:destinationWindowForDetachedTabBarViewItem:) func destination(_: NSView, _: NSObject) -> NSWindow? { nil }
    @objc(tabBar:detachedWindowImageForDraggedTabBarViewItem:) func detachedImage(_: NSView, _: NSObject) -> NSImage? { nil }
    @objc(tabBar:didFinishTransitionAnimationForWindow:) func didFinishTransition(_: NSView, _: NSWindow?) {}

    @objc(tabBar:didMoveTabBarViewItem:fromIndex:toIndex:isChangingPinnedness:) func didMove(_: NSView, _ item: NSObject, _: UInt, _ to: UInt, _: Bool) {
        guard let index = entries.firstIndex(where: { $0.item === item }) else { return }

        let entry = entries.remove(at: index)
        let destination = min(Int(to), entries.count)
        entries.insert(entry, at: destination)
        owner.move(entry.spec.id, destination)
    }

    @objc(tabBar:menuForTabBarViewItem:event:) func menu(_: NSView, _ item: NSObject, _: NSEvent?) -> NSMenu? {
        guard let id = id(of: item) else { return nil }

        let menu = NSMenu()
        for action in owner.actions(id) {
            if action.startsSection { menu.addItem(.separator()) }
            let entry = NSMenuItem(title: action.title, action: #selector(fire(_:)), keyEquivalent: "")
            entry.target = self
            entry.isEnabled = action.isEnabled
            entry.representedObject = ActionBox(perform: action.perform)
            menu.addItem(entry)
        }
        return menu
    }

    @objc private func fire(_ sender: NSMenuItem) {
        (sender.representedObject as? ActionBox)?.perform()
    }

    @objc(tabBar:selectTabBarViewItem:) func didSelect(_ bar: NSView, _ item: NSObject) {
        guard let id = id(of: item), id != selectedID else { return }

        selectedID = id
        bar.perform(NSSelectorFromString("selectTabBarViewItem:"), with: item)
        owner.select(id)
    }

    @objc(tabBar:validateDrop:) func validateDrop(_: NSView, _: NSObject) -> UInt { 0 }
    @objc(tabBar:validateTabDrop:) func validateTabDrop(_: NSView, _: NSObject) -> UInt { 0 }
    @objc(tabBar:canDetachTabBarViewItem:) func canDetach(_: NSView, _: NSObject) -> Bool { false }
    @objc(tabBar:canDragToPinTab:) func canPin(_: NSView, _: NSObject) -> Bool { false }
    @objc(tabBarCanDragItems:) func canDrag(_: NSView) -> Bool { true }
    @objc(tabBar:canCloseTabBarViewItem:) func canClose(_: NSView, _: NSObject) -> Bool { true }
}
