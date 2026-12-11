#if DEBUG
import AppKit

extension Snapshot {
    static func probeTaskStop() async -> Bool {
        guard let window = NSApp.windows.first(where: \.isVisible), let expand = ConversationProbe.expandTasks else {
            print("task stop probe SETUP no window or tasks pill")
            return false
        }

        expand()
        let start = ContinuousClock.now
        var glyphs: [Int: [String: (icon: CGFloat, stop: CGFloat)]] = [:]
        for elapsed in [0, 100, 300, 600] {
            try? await Task.sleep(until: start + .milliseconds(elapsed))
            guard let image = LayoutAudit.image(of: window) else {
                print("task stop probe SETUP no window image")
                return false
            }

            for (id, row) in ConversationProbe.taskRows.sorted(by: { $0.key < $1.key }) {
                let icon = glyphMidY(in: CGRect(x: row.minX + 6, y: row.minY, width: 24, height: row.height), image: image, window: window)
                let stop = glyphMidY(in: CGRect(x: row.maxX - 30, y: row.minY, width: 24, height: row.height), image: image, window: window)
                if let icon, let stop { glyphs[elapsed, default: [:]][id] = (icon, stop) }
                print("task stop \(elapsed) ms \(id) row midY \(row.midY) icon midY \(icon.map { "\($0)" } ?? "not drawn") stop midY \(stop.map { "\($0)" } ?? "not drawn")")
            }
        }

        // The icon tracks where the panel is drawn mid-morph; its own ink centre is not the row's centre.
        let offsets = [300, 600].map { elapsed in
            Dictionary(uniqueKeysWithValues: ConversationProbe.taskRows.compactMap { id, row -> (String, CGFloat)? in
                guard let now = glyphs[elapsed]?[id], let settled = glyphs[600]?[id] else { return nil }

                return (id, ((now.stop - now.icon + settled.icon - row.midY) * 100).rounded() / 100)
            })
        }
        let isDrawn = offsets.allSatisfy { $0.count == ConversationProbe.taskRows.count }
        let isCentred = offsets.allSatisfy { $0.values.allSatisfy { abs($0) <= 0.5 } }
        let isStill = offsets[0].allSatisfy { abs($0.value - (offsets[1][$0.key] ?? .infinity)) < 0.25 }
        print("task stop probe \(isDrawn && isCentred && isStill ? "PASS" : "FAIL") stop offset from the row centre at 300 ms \(offsets[0].sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }) at 600 ms \(offsets[1].sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }) (drawn \(isDrawn), centred \(isCentred), still \(isStill))")
        return isDrawn && isCentred && isStill
    }

    private static func glyphMidY(in rect: CGRect, image: CGImage, window: NSWindow) -> CGFloat? {
        let scale = CGFloat(image.width) / window.frame.width
        let pixels = CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale).integral
        guard let crop = image.cropping(to: pixels) else { return nil }

        var gray = [UInt8](repeating: 0, count: crop.width * crop.height)
        gray.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: crop.width, height: crop.height, bitsPerComponent: 8, bytesPerRow: crop.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            context?.draw(crop, in: CGRect(x: 0, y: 0, width: crop.width, height: crop.height))
        }
        let counts = gray.reduce(into: [Int](repeating: 0, count: 256)) { $0[Int($1)] += 1 }
        let background = counts.indices.max { counts[$0] < counts[$1] } ?? 0
        let weights = (0..<crop.height).map { line in gray[line * crop.width..<(line + 1) * crop.width].reduce(0) { $0 + max(0, Int($1) - background - 8) } }
        let total = weights.reduce(0, +)
        guard total > 400 else { return nil }

        let centroid = weights.enumerated().reduce(0) { $0 + CGFloat($1.element) * (CGFloat($1.offset) + 0.5) } / CGFloat(total)
        return ((pixels.minY + centroid) / scale * 100).rounded() / 100
    }
}
#endif
