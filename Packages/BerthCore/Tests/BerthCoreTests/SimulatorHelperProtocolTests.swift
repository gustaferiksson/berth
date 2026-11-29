import BerthCore
import CoreGraphics
import Testing

struct SimulatorHelperProtocolTests {
    typealias Command = SimulatorHelperProtocol.Command
    typealias Notice = SimulatorHelperProtocol.Notice

    private static let commands: [Command] = [
        Command.down(x: 0, y: 5000),
        .down(x: 10.25, y: 44, edge: .bottom),
        .down(x: 1, y: 2, edge: SimulatorHelperProtocol.Edge.regular),
        .move(x: 10.5, y: 50),
        .up(x: 8, y: 9),
        .button(.home, .down),
        .button(.lock, .up),
        .button(.side, .down),
        .button(.siri, .up),
        .key(4, .down),
        .key(65_535, .up),
        .hid(page: 12, usage: 233, .down),
        .hid(page: 11, usage: 45, .up),
    ]

    @Test(arguments: Self.commands) func commandRoundTrips(_ command: Command) {
        #expect(Command(line: command.line) == command)
    }

    @Test func explicitWireValues() {
        #expect(Command(line: "down 1 2 1") == .down(x: 1, y: 2, edge: .left))
        #expect(Command(line: "down 1 2 2") == .down(x: 1, y: 2, edge: .top))
        #expect(Command(line: "down 1 2 3") == .down(x: 1, y: 2, edge: .bottom))
        #expect(Command(line: "down 1 2 4") == .down(x: 1, y: 2, edge: .right))
        #expect(Command(line: "key 0xE1 up") == .key(225, .up))
        #expect(Command.key(4, .down).line == "key 4 down")
        #expect(Command(line: "hid 0xC 0xE9 down") == .hid(page: 12, usage: 233, .down))
        #expect(Command.hid(page: 12, usage: 234, .up).line == "hid 12 234 up")
    }

    private static let invalidCommands: [String] = [
        "", "DOWN 1 2", "down  1 2", "down 1", "down 1 2 ", "down 1 2\n",
        "down 1 2 5", "down 1 2 +3", "down 1 2 0 0", "move 1 2 0", "up 1 2 0",
        "down -1 2", "move 1 5000.01", "up 5001 2", "down NaN 2", "move 1 inf", "up 1 1e999",
        "button lock", "button volume down", "button siri press", "button lock up extra",
        "hid 12 233", "hid 12 233 press", "hid -1 2 up", "hid 65536 1 up", "hid 12 1 up extra", "key -1 up", "key +1 up", "key 65536 down", "key 0x10000 up", "key 0x down", "key 1.5 down", "key 1 press",
    ]

    @Test(arguments: Self.invalidCommands) func malformedCommandsAreRejected(_ line: String) {
        #expect(Command(line: line) == nil)
    }

    private static let notices: [Notice] = [
        Notice.ready(widthPoints: 402, heightPoints: 874, scale: 3),
        .frame,
        .surface,
        .error("Simulator is unavailable"),
    ]

    @Test(arguments: Self.notices) func noticeRoundTrips(_ notice: Notice) {
        #expect(Notice(line: notice.line) == notice)
    }

    private static let invalidNotices: [String] = [
        "", "ready 402 874", "ready 402 874 3 extra", "ready 0 874 3", "ready 402 -1 3",
        "ready 402 874 NaN", "ready 402 874 inf", "ready 402 874 0", "frame extra", "surface\n", "error", "error ",
    ]

    @Test(arguments: Self.invalidNotices) func malformedNoticesAreRejected(_ line: String) {
        #expect(Notice(line: line) == nil)
    }

    @Test func errorReasonsStayOnOneLine() {
        #expect(Notice.error("Library unavailable\ntry again").line == "error Library unavailable try again")
    }

    @Test func bottomEdgeRequiresAHomeIndicatorUnlessExplicit() {
        typealias Wire = SimulatorHelperProtocol
        #expect(Wire.touchDownEdge(explicit: nil, y: 780, heightPoints: 800, hasHomeIndicator: true) == .bottom)
        #expect(Wire.touchDownEdge(explicit: nil, y: 779.5, heightPoints: 800, hasHomeIndicator: true) == .regular)
        #expect(Wire.touchDownEdge(explicit: nil, y: 801, heightPoints: 800, hasHomeIndicator: true) == .regular)
        #expect(Wire.touchDownEdge(explicit: nil, y: 790, heightPoints: 800, hasHomeIndicator: false) == .regular)
        #expect(Wire.touchDownEdge(explicit: .top, y: 790, heightPoints: 800, hasHomeIndicator: true) == .top)
        #expect(Wire.touchDownEdge(explicit: Wire.Edge.regular, y: 790, heightPoints: 800, hasHomeIndicator: true) == .regular)
    }

    @Test func onlyTheNativePixelSizeMatches() {
        let native = CGSize(width: 1206, height: 2622)
        let presentation = CGSize(width: 7680, height: 4320)
        let other = CGSize(width: 1206, height: 2600)
        #expect(SimulatorHelperProtocol.nativeDescriptorIndex(surfaceSizes: [presentation, nil, other, native], nativePixelSize: native) == 3)
        #expect(SimulatorHelperProtocol.nativeDescriptorIndex(surfaceSizes: [presentation, nil, other], nativePixelSize: native) == nil)
    }
}
