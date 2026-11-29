import BerthCore
import CoreGraphics
import Dispatch
import Foundation
import IOSurface

@objc private protocol FramebufferDescriptor {
    @objc(registerScreenCallbacksWithUUID:callbackQueue:frameCallback:surfacesChangedCallback:propertiesChangedCallback:) func registerScreenCallbacks(
        uuid: UUID,
        callbackQueue: DispatchQueue,
        frameCallback: @convention(block) @escaping () -> Void,
        surfacesChangedCallback: @convention(block) @escaping () -> Void,
        propertiesChangedCallback: @convention(block) @escaping () -> Void
    )
}

final class SimulatorFrames {
    struct Sample {
        let time: Double
        let changed: Bool
    }

    private let queue = DispatchQueue(label: "berth.simhelper.frames", qos: .userInteractive, autoreleaseFrequency: .workItem)
    private let surfaceLock = NSLock()
    private let ioClient: NSObject
    private let descriptors: [NSObject]
    private let nativePixels: CGSize
    private let probing: Bool
    private var surfaces: [IOSurface?]
    private var selected: Int?
    private var cachedSurface: IOSurface?
    private var publishing = false
    private var framePending = false
    private var nextFrameNotice = DispatchTime.now()
    private var samples: [Sample] = []
    private var lastSeed: UInt32?

    var surface: IOSurface? { surfaceLock.withLock { cachedSurface } }

    init(device: NSObject, nativePixels: CGSize, probing: Bool) throws {
        self.nativePixels = nativePixels
        self.probing = probing
        let updatePorts = NSSelectorFromString("updateIOPorts")
        guard let ioClient = device.simulatorObject("io"), ioClient.responds(to: updatePorts) else {
            throw HelperFailure("Simulator device IO is unavailable")
        }

        self.ioClient = ioClient
        _ = ioClient.perform(updatePorts)
        let registerCallbacks = NSSelectorFromString("registerScreenCallbacksWithUUID:callbackQueue:frameCallback:surfacesChangedCallback:propertiesChangedCallback:")
        let ports = ioClient.simulatorValue("deviceIOPorts") as? [NSObject] ?? []
        descriptors = ports.compactMap { port in
            guard port.simulatorObject("portIdentifier") as? String == "com.apple.framebuffer.display",
                  let descriptor = port.simulatorObject("descriptor"),
                  descriptor.responds(to: NSSelectorFromString("framebufferSurface")),
                  descriptor.responds(to: registerCallbacks) else { return nil }

            return descriptor
        }
        surfaces = Array(repeating: nil, count: descriptors.count)

        try queue.sync {
            for (index, descriptor) in descriptors.enumerated() {
                unsafeBitCast(descriptor, to: (any FramebufferDescriptor).self).registerScreenCallbacks(
                    uuid: UUID(),
                    callbackQueue: queue,
                    frameCallback: { [weak self] in self?.damaged(index) },
                    surfacesChangedCallback: { [weak self] in self?.surfaceChanged(index) },
                    propertiesChangedCallback: {}
                )
            }
            surfaces = descriptors.map(Self.readSurface)
            selectSurface()
            guard selected != nil else {
                throw HelperFailure("No framebuffer descriptor matches the simulator native screen size")
            }
        }
    }

    func publishReady(_ screen: SimulatorScreenGeometry) {
        queue.sync {
            writeNotice(.ready(widthPoints: screen.points.width, heightPoints: screen.points.height, scale: screen.scale))
            publishing = true
        }
    }

    func samples(from start: Double, through end: Double) -> [Sample] {
        queue.sync { samples.filter { $0.time >= start && $0.time <= end } }
    }

    private static func readSurface(_ descriptor: NSObject) -> IOSurface? {
        guard let object = descriptor.perform(NSSelectorFromString("framebufferSurface"))?.takeUnretainedValue() else { return nil }

        return unsafeBitCast(object, to: IOSurface.self)
    }

    private func surfaceChanged(_ index: Int) {
        surfaces[index] = Self.readSurface(descriptors[index])
        selectSurface()
    }

    private func selectSurface() {
        let sizes = surfaces.map { surface in
            surface.map { CGSize(width: IOSurfaceGetWidth($0), height: IOSurfaceGetHeight($0)) }
        }
        selected = SimulatorHelperProtocol.nativeDescriptorIndex(surfaceSizes: sizes, nativePixelSize: nativePixels)
        guard let selected, let replacement = surfaces[selected] else { return }

        let different = surfaceLock.withLock {
            let previousID = cachedSurface.map(IOSurfaceGetID)
            cachedSurface = replacement
            return previousID != IOSurfaceGetID(replacement)
        }
        guard different else { return }

        if probing { lastSeed = IOSurfaceGetSeed(replacement) }
        if publishing { writeNotice(.surface) }
    }

    private func damaged(_ index: Int) {
        guard index == selected, let surface = surfaces[index] else { return }

        if probing {
            let seed = IOSurfaceGetSeed(surface)
            samples.append(Sample(time: uptimeMilliseconds(), changed: seed != lastSeed))
            lastSeed = seed
        }
        guard publishing, !framePending else { return }

        if DispatchTime.now() >= nextFrameNotice {
            publishFrame()
        } else {
            framePending = true
            queue.asyncAfter(deadline: nextFrameNotice) { [weak self] in
                guard let self else { return }

                framePending = false
                if selected != nil { publishFrame() }
            }
        }
    }

    private func publishFrame() {
        writeNotice(.frame)
        nextFrameNotice = .now() + .milliseconds(4)
    }
}
