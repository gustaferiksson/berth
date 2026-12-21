import AppKit
import SwiftUI

public struct Breathing<Content: View>: NSViewRepresentable {
    let period: TimeInterval
    let low: Double
    let phase: Double
    let isAnimating: Bool
    let content: Content

    public init(period: TimeInterval, low: Double = 0.1, phase: Double = 0, isAnimating: Bool, @ViewBuilder content: () -> Content) {
        self.period = period
        self.low = low
        self.phase = phase
        self.isAnimating = isAnimating
        self.content = content()
    }

    public func makeNSView(context _: Context) -> BreathingView<Content> {
        BreathingView(content: content)
    }

    public func updateNSView(_ view: BreathingView<Content>, context: Context) {
        view.update(content: content, period: period, low: low, phase: phase, isAnimating: isAnimating && !context.environment.accessibilityReduceMotion)
    }
}

public final class BreathingView<Content: View>: NSView {
    private let host: NSHostingView<Content>
    private var period: TimeInterval = 1
    private var low = 0.1
    private var phase = 0.0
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

    func update(content: Content, period: TimeInterval, low: Double, phase: Double, isAnimating: Bool) {
        host.rootView = content
        if period != self.period || low != self.low || phase != self.phase {
            self.period = period
            self.low = low
            self.phase = phase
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

        let animation = CAKeyframeAnimation(keyPath: "opacity")
        animation.values = [low, 1.0, 1.0, low]
        animation.keyTimes = [0, 0.3, 0.8, 1]
        animation.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: 3)
        animation.duration = period
        // swiftlint:disable:next repeat_forever - render-server CAAnimation gated on accessibilityReduceMotion and removed when off-window
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        animation.timeOffset = (Date.timeIntervalSinceReferenceDate + phase * period).truncatingRemainder(dividingBy: period)
        layer.add(animation, forKey: "breathe")
    }
}

public func breathingPhase(for id: String) -> Double {
    Double(id.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 1000 }) / 1000
}
