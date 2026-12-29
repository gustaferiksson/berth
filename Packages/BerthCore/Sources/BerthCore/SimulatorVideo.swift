import CoreMedia
import CoreVideo
import Foundation
import IOSurface
import VideoToolbox

public struct SimulatorVideoFrame: Equatable, Sendable {
    // TunnelFrame uses 1 to 6 on the same connection.
    private static let kind: UInt8 = 7
    public let stream: UInt32
    public let sequence: UInt32
    // The HEVC VPS, SPS and PPS, with key frames only.
    public let parameterSets: [Data]
    public let picture: Data

    public init(stream: UInt32, sequence: UInt32, parameterSets: [Data], picture: Data) {
        self.stream = stream
        self.sequence = sequence
        self.parameterSets = parameterSets
        self.picture = picture
    }

    public init?(message: Data) {
        var rest = message[...]
        func take(_ count: Int) -> Data? {
            guard rest.count >= count else { return nil }

            defer { rest = rest.dropFirst(count) }
            return Data(rest.prefix(count))
        }
        func number(_ bytes: Int) -> UInt32? { take(bytes)?.reduce(0) { $0 << 8 | UInt32($1) } }

        guard number(1) == UInt32(Self.kind), let count = number(1), count <= 8, let stream = number(4), let sequence = number(4) else { return nil }

        var sets: [Data] = []
        for _ in 0..<count {
            guard let length = number(2), let set = take(Int(length)) else { return nil }

            sets.append(set)
        }
        guard !rest.isEmpty else { return nil }

        self.init(stream: stream, sequence: sequence, parameterSets: sets, picture: Data(rest))
    }

    public var message: Data {
        var data = Data([Self.kind, UInt8(parameterSets.count)])
        for value in [stream, sequence] { withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) } }
        for set in parameterSets {
            withUnsafeBytes(of: UInt16(set.count).bigEndian) { data.append(contentsOf: $0) }
            data.append(set)
        }
        return data + picture
    }
}

public final class SimulatorVideoEncoder: @unchecked Sendable {
    private static let maximumInFlight = 3
    private static let bitRates = 2_000_000...20_000_000
    private static let frameNanoseconds = 16_666_667

    // Everything below is only touched on this queue.
    private let queue = DispatchQueue(label: "dev.gustaf.berth.simulator.encoder", qos: .userInteractive, autoreleaseFrequency: .workItem)
    private let stream: UInt32
    private let send: @Sendable (SimulatorVideoFrame) -> Void
    private let fail: @Sendable (String) -> Void
    private var session: VTCompressionSession?
    private var image: CVPixelBuffer?
    private var isDamaged = false
    private var isEncoding = false
    private var isScheduled = false
    private var refinements = 0
    private var sequence: UInt32 = 0
    private var inFlight: [(sequence: UInt32, sentAt: ContinuousClock.Instant)] = []
    private var nextFrame = DispatchTime.now()
    private var bitRate = bitRates.upperBound
    private var quickest = Duration.seconds(1)
    private var adaptedAt: UInt32 = 0

    public init(stream: UInt32, send: @escaping @Sendable (SimulatorVideoFrame) -> Void, fail: @escaping @Sendable (String) -> Void) {
        self.stream = stream
        self.send = send
        self.fail = fail
    }

    public func show(_ surface: IOSurface) {
        queue.async { [self] in
            var created: Unmanaged<CVPixelBuffer>?
            CVPixelBufferCreateWithIOSurface(nil, surface, nil, &created)
            guard let next = created?.takeRetainedValue() else { return fail("The simulator’s screen can’t be read") }

            // Simulators draw in sRGB. Without these VideoToolbox converts to the BT.709 curve, which shifts colours by up to 12 levels.
            CVBufferSetAttachment(next, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
            CVBufferSetAttachment(next, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_sRGB, .shouldPropagate)
            CVBufferSetAttachment(next, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
            if image.map({ CVImageBufferGetEncodedSize($0) }) != CVImageBufferGetEncodedSize(next) {
                if let session { VTCompressionSessionInvalidate(session) }
                session = Self.session(width: CVPixelBufferGetWidth(next), height: CVPixelBufferGetHeight(next))
            }
            guard session != nil else { return fail("This Mac can’t encode the simulator’s screen") }

            image = next
            markDamaged()
        }
    }

    public func damage() {
        queue.async { [self] in markDamaged() }
    }

    public func acknowledge(_ sequence: UInt32) {
        queue.async { [self] in
            guard let frame = inFlight.last(where: { $0.sequence == sequence }) else { return }

            inFlight.removeAll { $0.sequence <= sequence }
            adapt(to: .now - frame.sentAt, for: sequence)
            encodeIfDue()
        }
    }

    public func stop() {
        queue.async { [self] in
            if let session { VTCompressionSessionInvalidate(session) }
            session = nil
            image = nil
        }
    }

    // Frames queue on a link slower than the bit rate, which shows as acknowledgements slower than the quickest one.
    private func adapt(to delay: Duration, for sequence: UInt32) {
        quickest = min(quickest, delay)
        guard sequence > adaptedAt, let session else { return }

        let queued = delay - quickest
        let wanted = queued > .milliseconds(50) ? bitRate * 3 / 4 : queued < .milliseconds(20) ? bitRate * 51 / 50 : bitRate
        let next = min(max(wanted, Self.bitRates.lowerBound), Self.bitRates.upperBound)
        guard next != bitRate else { return }

        bitRate = next
        adaptedAt = self.sequence
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: next as CFNumber)
    }

    private static func session(width: Int, height: Int) -> VTCompressionSession? {
        let specification = [kVTVideoEncoderSpecification_EnableLowLatencyRateControl: true, kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: true] as CFDictionary
        var session: VTCompressionSession?
        VTCompressionSessionCreate(allocator: nil, width: Int32(width), height: Int32(height), codecType: kCMVideoCodecType_HEVC, encoderSpecification: specification, imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &session)
        guard let session else { return nil }

        let properties = [
            kVTCompressionPropertyKey_RealTime: true,
            kVTCompressionPropertyKey_AllowFrameReordering: false,
            kVTCompressionPropertyKey_ExpectedFrameRate: 60,
            kVTCompressionPropertyKey_AverageBitRate: bitRates.upperBound,
            kVTCompressionPropertyKey_MaxKeyFrameInterval: Int(Int32.max),
            kVTCompressionPropertyKey_ColorPrimaries: kCVImageBufferColorPrimaries_ITU_R_709_2,
            kVTCompressionPropertyKey_TransferFunction: kCVImageBufferTransferFunction_sRGB,
            kVTCompressionPropertyKey_YCbCrMatrix: kCVImageBufferYCbCrMatrix_ITU_R_709_2,
        ] as CFDictionary
        guard VTSessionSetProperties(session, propertyDictionary: properties) == noErr else { return nil }

        VTCompressionSessionPrepareToEncodeFrames(session)
        return session
    }

    private func markDamaged() {
        isDamaged = true
        refinements = 3
        encodeIfDue()
    }

    private func encodeIfDue() {
        guard isDamaged, !isEncoding, !isScheduled, inFlight.count < Self.maximumInFlight, let session, let image else { return }

        let now = DispatchTime.now()
        guard now >= nextFrame else {
            isScheduled = true
            queue.asyncAfter(deadline: nextFrame) { [weak self] in
                self?.isScheduled = false
                self?.encodeIfDue()
            }
            return
        }

        isDamaged = false
        isEncoding = true
        nextFrame = max(nextFrame + .nanoseconds(Self.frameNanoseconds), now)
        let time = CMTime(value: Int64(now.uptimeNanoseconds), timescale: 1_000_000_000)
        let status = VTCompressionSessionEncodeFrame(session, imageBuffer: image, presentationTimeStamp: time, duration: .invalid, frameProperties: nil, infoFlagsOut: nil) { [weak self] status, _, sample in
            nonisolated(unsafe) let sample = sample
            self?.queue.async { self?.finish(status, sample) }
        }
        if status != noErr { finish(status, nil) }
    }

    private func finish(_ status: OSStatus, _ sample: CMSampleBuffer?) {
        isEncoding = false
        guard session != nil else { return }
        guard status == noErr else { return fail("The simulator’s screen could not be encoded (\(status))") }

        // The rate control skipped this frame.
        guard let sample, let picture = try? sample.dataBuffer?.dataBytes() else {
            isDamaged = true
            return encodeIfDue()
        }

        let isKeyFrame = sample.sampleAttachments.first?[.notSync] as? Bool != true
        sequence += 1
        inFlight.append((sequence, .now))
        send(SimulatorVideoFrame(stream: stream, sequence: sequence, parameterSets: isKeyFrame ? sample.formatDescription?.parameterSets.map { Data($0) } ?? [] : [], picture: picture))
        encodeIfDue()
        refineAtRest()
    }

    // A screen that stopped moving keeps the blur of its last fast frame until it is encoded again.
    private func refineAtRest() {
        let latest = sequence
        queue.asyncAfter(deadline: .now() + .milliseconds(100)) { [weak self] in
            guard let self, sequence == latest, refinements > 0 else { return }

            refinements -= 1
            isDamaged = true
            encodeIfDue()
        }
    }
}

public final class SimulatorVideoDecoder: @unchecked Sendable {
    // Everything below is only touched on this queue.
    private let queue = DispatchQueue(label: "dev.gustaf.berth.simulator.decoder", qos: .userInteractive, autoreleaseFrequency: .workItem)
    private var format: CMFormatDescription?
    private var session: VTDecompressionSession?
    // A layer shows only the surface, so these keep its pixel buffer from being reused under it.
    private var recent: [CVPixelBuffer] = []

    public init() {}

    /// Calls back with nil when the frame can't be decoded, after which the stream has to start again.
    public func decode(_ frame: SimulatorVideoFrame, then show: @escaping @Sendable (IOSurface?) -> Void) {
        queue.async { [self] in
            if !frame.parameterSets.isEmpty { start(with: frame.parameterSets) }
            guard let session, let format, let sample = Self.sample(frame.picture, format: format) else { return show(nil) }

            // Without the asynchronous flag this calls back before it returns.
            let status = VTDecompressionSessionDecodeFrame(session, sampleBuffer: sample, flags: [], infoFlagsOut: nil) { [self] status, _, image, _, _ in
                guard status == noErr, let image, let surface = CVPixelBufferGetIOSurface(image)?.takeUnretainedValue() else { return show(nil) }

                recent = recent.suffix(2) + [image]
                show(surface)
            }
            if status != noErr { show(nil) }
        }
    }

    public func stop() {
        queue.async { [self] in
            if let session { VTDecompressionSessionInvalidate(session) }
            session = nil
            recent = []
        }
    }

    private func start(with parameterSets: [Data]) {
        if let session { VTDecompressionSessionInvalidate(session) }
        session = nil
        format = try? CMFormatDescription(hevcParameterSets: parameterSets)
        guard let format else { return }

        let attributes = [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA, kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary
        _ = VTDecompressionSessionCreate(allocator: nil, formatDescription: format, decoderSpecification: nil, imageBufferAttributes: attributes, decompressionSessionOut: &session)
        if let session { VTSessionSetProperty(session, key: kVTDecompressionPropertyKey_RealTime, value: kCFBooleanTrue) }
    }

    private static func sample(_ picture: Data, format: CMFormatDescription) -> CMSampleBuffer? {
        guard let block = try? CMBlockBuffer(length: picture.count), (try? picture.withUnsafeBytes { try block.replaceDataBytes(with: $0) }) != nil else { return nil }

        return try? CMSampleBuffer(dataBuffer: block, formatDescription: format, numSamples: 1, sampleTimings: [.invalid], sampleSizes: [picture.count])
    }
}
