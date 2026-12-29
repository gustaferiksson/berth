import BerthCore
import Foundation
import Testing

struct TunnelFrameTests {
    @Test func survivesTheWire() {
        for frame in [TunnelFrame.open(1, port: 5173), .opened(.max), .data(258, Data([0, 1, 255])), .credit(3, 65_536), .end(4), .close(5)] {
            #expect(TunnelFrame(frame.encoded) == frame)
            #expect(TunnelFrame((Data([9]) + frame.encoded).dropFirst()) == frame)
        }
    }

    @Test func refusesWhatNoBerthSends() {
        let malformed: [[UInt8]] = [
            [],
            [1, 0, 0, 0],
            [0, 0, 0, 0, 1],
            [7, 0, 0, 0, 1],
            [1, 0, 0, 0, 1, 80],
            [1, 0, 0, 0, 1, 0, 80, 0],
            [2, 0, 0, 0, 1, 0],
            [3, 0, 0, 0, 1],
            [4, 0, 0, 0, 1, 0, 0, 1],
            [5, 0, 0, 0, 1, 0],
        ]
        for bytes in malformed { #expect(TunnelFrame(Data(bytes)) == nil, "\(bytes)") }
    }
}
