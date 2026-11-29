@testable import BerthCore
import CoreGraphics
import Foundation
import Testing

struct SimulatorStreamTests {
    private let preamble = "HTTP/1.1 200 OK\r\nContent-Type: multipart/x-mixed-replace; boundary=--mjpegstream\r\n\r\n--mjpegstream\r\n\r\n"

    private func part(_ body: Data) -> Data {
        Data("--mjpegstream\r\nContent-Type: image/jpeg\r\nContent-Length: \(body.count)\r\n\r\n".utf8) + body + Data("\r\n".utf8)
    }

    private func jpeg(_ seed: UInt8, count: Int = 50) -> Data {
        Data([0xFF, 0xD8] + (0..<count).map { UInt8(truncatingIfNeeded: Int(seed) + $0) } + [0xFF, 0xD9])
    }

    @Test func framesComeOutOfOneChunkAfterThePreamble() {
        var frames = MJPEGFrames()
        let first = jpeg(1)
        let second = jpeg(9, count: 200)

        let out = frames.append(Data(preamble.utf8) + part(first) + part(second))

        #expect(out == [first, second])
    }

    @Test func chunksSplitAnywhereGiveTheSameFrames() {
        let first = jpeg(1)
        let second = jpeg(7, count: 300)
        let stream = Data(preamble.utf8) + part(first) + part(second)

        for size in [1, 2, 3, 7, 33, 100] {
            var frames = MJPEGFrames()
            var out: [Data] = []
            for start in stride(from: 0, to: stream.count, by: size) {
                out += frames.append(stream[start..<min(start + size, stream.count)])
            }
            #expect(out == [first, second], "chunk size \(size)")
        }
    }

    @Test func aFrameContainingCRLFIsKeptWhole() {
        var frames = MJPEGFrames()
        let body = Data([0xFF, 0xD8, 0x0D, 0x0A, 0x0D, 0x0A, 0xFF, 0xD9])

        #expect(frames.append(Data(preamble.utf8) + part(body)) == [body])
    }

    @Test func anOversizedFrameIsDroppedAndTheNextOneSurvives() {
        var frames = MJPEGFrames()
        let huge = Data("--mjpegstream\r\nContent-Type: image/jpeg\r\nContent-Length: \(MJPEGFrames.maxFrameBytes + 1)\r\n\r\n".utf8) + Data(repeating: 0xAA, count: 4000)
        let good = jpeg(3)

        let out = frames.append(Data(preamble.utf8) + huge) + frames.append(Data(repeating: 0xBB, count: 4000) + Data("\r\n".utf8) + part(good))

        #expect(out == [good])
    }

    @Test func garbageBeforeABoundaryIsSkippedWithoutGrowing() {
        var frames = MJPEGFrames()
        let good = jpeg(5)

        var out = frames.append(Data(repeating: 0x41, count: 100_000))
        out += frames.append(part(good))

        #expect(out == [good])
    }

    @Test func outlineIsFlatIndentedWithCenterPoints() {
        let json = Data("""
        [{"type":"Application","AXLabel":"Demo","AXUniqueId":null,"AXValue":null,"title":null,"frame":{"x":0,"y":0,"width":402,"height":874},"children":[
          {"type":"Group","AXLabel":null,"AXUniqueId":null,"AXValue":null,"title":null,"frame":{"x":0,"y":0,"width":402,"height":800},"children":[
            {"type":"Button","AXLabel":"Save","AXUniqueId":"saveButton","AXValue":"1","title":null,"frame":{"x":80,"y":318,"width":80,"height":44},"children":[]},
            {"type":"StaticText","AXLabel":"Say \\"hi\\"\\nthere","AXUniqueId":null,"AXValue":null,"title":null,"frame":{"x":10.25,"y":10,"width":21,"height":10},"children":[]}
          ]},
          {"type":"Other","AXLabel":"","AXUniqueId":"","AXValue":null,"title":"Title only","frame":null,"children":[]}
        ]}]
        """.utf8)

        let outline = AXeOutline.render(json)

        #expect(outline == """
        Application "Demo" (201, 437) 402x874
          Button "Save" id=saveButton value=1 (120, 340) 80x44
          StaticText "Say \\"hi\\" there" (21, 15) 21x10
          Other "Title only"
        """)
    }

    @Test func outlineIsCappedWithAMoreLine() {
        let nodes = (0..<450).map { "{\"type\":\"Button\",\"AXLabel\":\"B\($0)\",\"children\":[]}" }.joined(separator: ",")

        let lines = AXeOutline.render(Data("[\(nodes)]".utf8)).split(separator: "\n")

        #expect(lines.count == 401)
        #expect(lines.last == "... 50 more")
    }

    @Test func screenSizeComesFromTheRootFrame() {
        let json = Data(#"[{"type":"Application","frame":{"x":0,"y":0,"width":402,"height":874},"children":[]}]"#.utf8)

        #expect(AXeOutline.screenSize(json) == CGSize(width: 402, height: 874))
        #expect(AXeOutline.screenSize(Data(#"[{"type":"Application","frame":null,"children":[]}]"#.utf8)) == nil)
        #expect(AXeOutline.screenSize(Data("oops".utf8)) == nil)
    }

    @Test func frameOfLabelFindsANestedElement() {
        let json = Data(#"[{"type":"Application","frame":{"x":0,"y":0,"width":402,"height":874},"children":[{"AXLabel":"Dock","children":[{"AXLabel":"Settings","frame":{"x":300,"y":780,"width":60,"height":60},"children":[]}]}]}]"#.utf8)

        #expect(AXeOutline.frame(ofLabel: "Settings", in: json) == CGRect(x: 300, y: 780, width: 60, height: 60))
        #expect(AXeOutline.frame(ofLabel: "Missing", in: json) == nil)
    }

    @Test func unreadableOutlineIsEmpty() {
        #expect(AXeOutline.render(Data("oops".utf8)).isEmpty)
    }
}
