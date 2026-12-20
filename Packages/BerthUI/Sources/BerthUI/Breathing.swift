import AppKit
import SwiftUI

public struct Breathing<Content: View>: NSViewRepresentable {
    let period: TimeInterval
    let isAnimating: Bool
    let content: Content

    public init(period: TimeInterval, isAnimating: Bool, @ViewBuilder content: () -> Content) {
        self.period = period
        self.isAnimating = isAnimating
        self.content = content()
    }

    public func makeNSView(context _: Context) -> BreathingView<Content> {
        BreathingView(content: content)
    }

    public func updateNSView(_ view: BreathingView<Content>, context: Context) {
        view.update(content: content, period: period, isAnimating: isAnimating && !context.environment.accessibilityReduceMotion)
    }
}

public final class BreathingView<Content: View>: NSView {
    private let host: NSHostingView<Content>
    private var period: TimeInterval = 1
    private var isAnimating = false

    init(content: Content) {
        host = NSHostingView(rootView: content)
        super.init(frame: .zero)
        wantsLayer = true
        host.sizingOptions = []
        host.autoresizingMask = [.width, .height]
        addSubview(host)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func update(content: Content, period: TimeInterval, isAnimating: Bool) {
        host.rootView = content
        if period != self.period {
            self.period = period
            host.layer?.removeAnimation(forKey: "breathe")
        }
        self.isAnimating = isAnimating
        animate()
    }

    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        animate()
    }

    override public func hitTest(_: NSPoint) -> NSView? {
        nil
    }

    private func animate() {
        guard let layer = host.layer else { return }
        guard isAnimating, window != nil else {
            layer.removeAnimation(forKey: "breathe")
            return
        }
        guard layer.animation(forKey: "breathe") == nil else { return }

        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = 0.25
        animation.toValue = 1.0
        animation.duration = period
        animation.autoreverses = true
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        // swiftlint:disable:next repeat_forever - render-server CAAnimation gated on accessibilityReduceMotion and removed when off-window
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        animation.timeOffset = Date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period * 2)
        layer.add(animation, forKey: "breathe")
    }
}
