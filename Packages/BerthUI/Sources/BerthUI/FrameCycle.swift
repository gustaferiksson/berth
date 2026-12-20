import AppKit
import SwiftUI

public struct FrameCycle<Frame: View>: NSViewRepresentable {
    let frames: [Frame]
    let interval: TimeInterval
    let phase: TimeInterval
    let still: Int
    let isAnimating: Bool

    public init(frames: [Frame], interval: TimeInterval, phase: TimeInterval = 0, still: Int = 0, isAnimating: Bool = true) {
        self.frames = frames
        self.interval = interval
        self.phase = phase
        self.still = still
        self.isAnimating = isAnimating
    }

    public func makeNSView(context _: Context) -> FrameCycleView<Frame> {
        FrameCycleView()
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    public func updateNSView(_ view: FrameCycleView<Frame>, context: Context) {
        context.coordinator.fitting = nil
        view.update(frames: frames, timing: .init(interval: interval, phase: phase, still: still, isAnimating: isAnimating && !context.environment.accessibilityReduceMotion))
    }

    public func sizeThatFits(_: ProposedViewSize, nsView view: FrameCycleView<Frame>, context: Context) -> CGSize? {
        let fitting = context.coordinator.fitting ?? view.subviews.reduce(.zero) { CGSize(width: max($0.width, $1.intrinsicContentSize.width), height: max($0.height, $1.intrinsicContentSize.height)) }
        context.coordinator.fitting = fitting
        return fitting
    }

    public final class Coordinator {
        var fitting: CGSize?
    }
}

public final class FrameCycleView<Frame: View>: NSView {
    struct Timing: Equatable {
        var interval: TimeInterval
        var phase: TimeInterval
        var still: Int
        var isAnimating: Bool
    }

    private var timing = Timing(interval: 1, phase: 0, still: 0, isAnimating: false)

    init() {
        super.init(frame: .zero)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func update(frames: [Frame], timing: Timing) {
        let hosts = subviews.compactMap { $0 as? NSHostingView<Frame> }
        if hosts.count == frames.count {
            zip(hosts, frames).forEach { $0.rootView = $1 }
        } else {
            hosts.forEach { $0.removeFromSuperview() }
            for frame in frames {
                let host = NSHostingView(rootView: frame)
                host.sizingOptions = [.intrinsicContentSize]
                host.frame = bounds
                host.autoresizingMask = [.width, .height]
                addSubview(host)
            }
        }
        if timing != self.timing || hosts.count != frames.count {
            self.timing = timing
            subviews.forEach { $0.layer?.removeAnimation(forKey: "frame") }
        }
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
        let count = subviews.count
        let duration = timing.interval * Double(count)
        for (index, host) in subviews.enumerated() {
            host.alphaValue = index == timing.still ? 1 : 0
            guard let layer = host.layer else { continue }
            guard timing.isAnimating, window != nil, count > 1 else {
                layer.removeAnimation(forKey: "frame")
                continue
            }
            guard layer.animation(forKey: "frame") == nil else { continue }

            let animation = CAKeyframeAnimation(keyPath: "opacity")
            animation.calculationMode = .discrete
            animation.values = (0..<count).map { $0 == index ? 1 : 0 }
            animation.keyTimes = (0...count).map { NSNumber(value: Double($0) / Double(count)) }
            animation.duration = duration
            // swiftlint:disable:next repeat_forever - render-server CAAnimation gated on accessibilityReduceMotion and removed when off-window
            animation.repeatCount = .infinity
            animation.isRemovedOnCompletion = false
            animation.timeOffset = (Date.timeIntervalSinceReferenceDate - timing.phase).truncatingRemainder(dividingBy: duration)
            layer.add(animation, forKey: "frame")
        }
    }
}
