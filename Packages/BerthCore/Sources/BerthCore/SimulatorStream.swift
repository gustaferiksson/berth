import CoreGraphics
import Foundation

public struct MJPEGFrames {
    public static let maxFrameBytes = 8 * 1024 * 1024
    private static let maxHeaderBytes = 8 * 1024
    private static let boundary = Data("--mjpegstream".utf8)
    private static let headerEnd = Data("\r\n\r\n".utf8)

    private var buffer = Data()

    public init() {}

    public mutating func append(_ chunk: Data) -> [Data] {
        buffer.append(chunk)

        var frames: [Data] = []
        while let frame = nextPart() {
            if let frame { frames.append(frame) }
        }
        return frames
    }

    /// Returns nil when more bytes are needed, .some(nil) when a part was consumed without a frame.
    private mutating func nextPart() -> Data?? {
        guard let boundary = buffer.range(of: Self.boundary) else {
            discard(upTo: max(0, buffer.count - Self.boundary.count + 1))
            return nil
        }

        let headersStart = boundary.upperBound
        guard let headerEnd = buffer.range(of: Self.headerEnd, in: headersStart..<buffer.count) else {
            guard buffer.count - headersStart > Self.maxHeaderBytes else {
                discard(upTo: boundary.lowerBound)
                return nil
            }

            discard(upTo: headersStart)
            return .some(nil)
        }

        let headers = String(decoding: buffer[headersStart..<headerEnd.lowerBound], as: UTF8.self)
        let length = headers.split(whereSeparator: \.isNewline).compactMap { line -> Int? in
            let pair = line.split(separator: ":", maxSplits: 1)
            guard pair.count == 2, pair[0].trimmingCharacters(in: .whitespaces).lowercased() == "content-length" else { return nil }

            return Int(pair[1].trimmingCharacters(in: .whitespaces))
        }.first

        guard let length, length > 0, length <= Self.maxFrameBytes else {
            discard(upTo: headerEnd.upperBound)
            return .some(nil)
        }

        let bodyEnd = headerEnd.upperBound + length
        guard buffer.count >= bodyEnd else {
            discard(upTo: boundary.lowerBound)
            return nil
        }

        let frame = Data(buffer[headerEnd.upperBound..<bodyEnd])
        discard(upTo: bodyEnd)
        return .some(frame)
    }

    private mutating func discard(upTo index: Int) {
        guard index > 0 else { return }

        buffer = Data(buffer[index...])
    }
}

public enum AXeOutline {
    public static let maxLines = 400

    private struct Node: Decodable {
        struct Frame: Decodable {
            let x: Double
            let y: Double
            let width: Double
            let height: Double
        }

        let frame: Frame?
        let label: String?
        let id: String?
        let value: String?
        let title: String?
        let type: String?
        let children: [Self]

        enum CodingKeys: String, CodingKey {
            case frame, title, type, children
            case label = "AXLabel"
            case id = "AXUniqueId"
            case value = "AXValue"
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            frame = try? container.decodeIfPresent(Frame.self, forKey: .frame)
            label = try? container.decodeIfPresent(String.self, forKey: .label)
            id = try? container.decodeIfPresent(String.self, forKey: .id)
            title = try? container.decodeIfPresent(String.self, forKey: .title)
            type = try? container.decodeIfPresent(String.self, forKey: .type)
            children = (try? container.decodeIfPresent([Self].self, forKey: .children)) ?? []
            if let text = try? container.decodeIfPresent(String.self, forKey: .value) {
                value = text
            } else if let number = try? container.decodeIfPresent(Double.self, forKey: .value) {
                value = number.rounded() == number ? String(Int(number)) : String(number)
            } else {
                value = nil
            }
        }
    }

    public static func render(_ describeUI: Data) -> String {
        guard let roots = try? JSONDecoder().decode([Node].self, from: describeUI) else { return "" }

        var lines: [String] = []
        for root in roots {
            append(root, depth: 0, to: &lines)
        }
        guard lines.count > maxLines else { return lines.joined(separator: "\n") }

        return (lines.prefix(maxLines) + ["... \(lines.count - maxLines) more"]).joined(separator: "\n")
    }

    public static func screenSize(_ describeUI: Data) -> CGSize? {
        guard let frame = (try? JSONDecoder().decode([Node].self, from: describeUI))?.first?.frame, frame.width > 0, frame.height > 0 else { return nil }

        return CGSize(width: frame.width, height: frame.height)
    }

    public static func frame(ofLabel label: String, in describeUI: Data) -> CGRect? {
        var pending = (try? JSONDecoder().decode([Node].self, from: describeUI)) ?? []
        while !pending.isEmpty {
            let node = pending.removeFirst()
            if node.label == label, let frame = node.frame { return CGRect(x: frame.x, y: frame.y, width: frame.width, height: frame.height) }

            pending.append(contentsOf: node.children)
        }
        return nil
    }

    private static func append(_ node: Node, depth: Int, to lines: inout [String]) {
        let present = { (text: String?) in text?.isEmpty == false ? text : nil }
        let text = present(node.label) ?? present(node.title)
        var childDepth = depth
        if text != nil || present(node.id) != nil || present(node.value) != nil {
            var line = String(repeating: "  ", count: depth) + (node.type ?? "Element")
            if let text { line += " \"" + text.replacing("\n", with: " ").replacing("\"", with: "\\\"") + "\"" }
            if let id = present(node.id) { line += " id=" + id }
            if let value = present(node.value) { line += " value=" + value.replacing("\n", with: " ") }
            if let frame = node.frame {
                line += " (\(point(frame.x + frame.width / 2)), \(point(frame.y + frame.height / 2))) \(point(frame.width))x\(point(frame.height))"
            }
            lines.append(line)
            childDepth += 1
        }
        for child in node.children {
            append(child, depth: childDepth, to: &lines)
        }
    }

    private static func point(_ value: Double) -> String {
        let halves = (value * 2).rounded() / 2
        return halves.rounded() == halves ? String(Int(halves)) : String(halves)
    }
}
