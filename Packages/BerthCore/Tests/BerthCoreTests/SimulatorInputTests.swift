@testable import BerthCore
import CoreGraphics
import Foundation
import Testing

struct SimulatorInputTests {
    private let screen = CGSize(width: 400, height: 800)

    @Test func tapsMapThroughAnAspectFitView() throws {
        let view = CGSize(width: 800, height: 800)

        let center = try #require(SimulatorScreen.deviceTap(viewPoint: CGPoint(x: 400, y: 400), viewSize: view, screenPoints: screen))
        let corner = try #require(SimulatorScreen.deviceTap(viewPoint: CGPoint(x: 200, y: 0), viewSize: view, screenPoints: screen))
        let rounded = try #require(SimulatorScreen.deviceTap(viewPoint: CGPoint(x: 200.6, y: 100.4), viewSize: view, screenPoints: screen))

        #expect(center == CGPoint(x: 200, y: 400))
        #expect(corner == CGPoint.zero)
        #expect(rounded == CGPoint(x: 0.5, y: 100.5))
    }

    @Test func tapsInTheLetterboxOrOutsideAreIgnored() {
        let view = CGSize(width: 800, height: 800)

        #expect(SimulatorScreen.deviceTap(viewPoint: CGPoint(x: 100, y: 400), viewSize: view, screenPoints: screen) == nil)
        #expect(SimulatorScreen.deviceTap(viewPoint: CGPoint(x: 400, y: 801), viewSize: view, screenPoints: screen) == nil)
        #expect(SimulatorScreen.deviceTap(viewPoint: CGPoint(x: 1, y: 1), viewSize: .zero, screenPoints: screen) == nil)
    }

    @Test func wideViewsLetterboxTopAndBottom() throws {
        let view = CGSize(width: 400, height: 1000)

        #expect(SimulatorScreen.deviceTap(viewPoint: CGPoint(x: 200, y: 50), viewSize: view, screenPoints: screen) == nil)
        #expect(try #require(SimulatorScreen.deviceTap(viewPoint: CGPoint(x: 200, y: 500), viewSize: view, screenPoints: screen)) == CGPoint(x: 200, y: 400))
    }

    @Test func validInputsPass() throws {
        try SimulatorInput.tap(x: 0, y: 5000).validate()
        try SimulatorInput.swipe(startX: 1, startY: 2, endX: 3, endY: 4).validate()
        try SimulatorInput.button("side-button").validate()
        try SimulatorInput.type("Hello, world!\nline 2").validate()
        try SimulatorInput.tapLabel("Save").validate()
        try SimulatorInput.tapID("saveButton").validate()
    }

    private static let invalidInputs: [SimulatorInput] = [
        .tap(x: -1, y: 0),
        .tap(x: 0, y: 5001),
        .tap(x: .nan, y: 0),
        .tap(x: .infinity, y: 0),
        .swipe(startX: 0, startY: 0, endX: 0, endY: -0.5),
        .button("power"),
        .button(""),
        .type(""),
        .type("caf\u{E9}"),
        .type("tab\there"),
        .type(String(repeating: "a", count: 2001)),
        .tapLabel(""),
        .tapID(""),
    ]

    @Test(arguments: Self.invalidInputs) func invalidInputsAreRejected(_ input: SimulatorInput) {
        #expect(throws: SimulatorError.self) { try input.validate() }
    }

    @Test func textGoesThroughStdinNeverAsAnOption() {
        let command = AXeCommand.arguments(for: .type("--help"), udid: "U-1")

        #expect(command.arguments == ["type", "--stdin", "--udid", "U-1"])
        #expect(command.stdin == Data("--help".utf8))
    }

    @Test func eachInputBuildsItsAXeArguments() {
        #expect(AXeCommand.arguments(for: .tap(x: 120, y: 340.5), udid: "U").arguments == ["tap", "-x", "120", "-y", "340.5", "--udid", "U"])
        #expect(AXeCommand.arguments(for: .swipe(startX: 1, startY: 2, endX: 3, endY: 4), udid: "U").arguments == ["swipe", "--start-x", "1", "--start-y", "2", "--end-x", "3", "--end-y", "4", "--udid", "U"])
        #expect(AXeCommand.arguments(for: .button("home"), udid: "U").arguments == ["button", "home", "--udid", "U"])
        #expect(AXeCommand.arguments(for: .tapID("a b"), udid: "U").arguments == ["tap", "--id", "a b", "--udid", "U"])
        #expect(AXeCommand.arguments(for: .tapLabel("-x 1; rm"), udid: "U").arguments == ["tap", "--label", "-x 1; rm", "--udid", "U"])
        #expect(AXeCommand.arguments(for: .tap(x: 1, y: 2), udid: "U").stdin == nil)
    }

    @Test func pointerInputsBuildAXeBatchSteps() {
        #expect(AXeCommand.batchStep(for: .tap(x: 200, y: 400.5)) == "tap -x 200 -y 400.5")
        #expect(AXeCommand.batchStep(for: .swipe(startX: 200.5, startY: 600, endX: 200, endY: 300)) == "swipe --start-x 200.5 --start-y 600 --end-x 200 --end-y 300")
    }

    @Test func openURLAllowsWebAndAppSchemesOnly() throws {
        for good in ["https://example.com", "http://localhost:3000/x", "myapp://open?id=1", "com.example.app+v2://x"] {
            #expect(try SimulatorOpenURL.allows(#require(URL(string: good))), "\(good)")
        }
        for bad in ["file:///etc/passwd", "javascript:alert(1)", "data:text/html,hi", "about:blank", "FILE:///x", "/just/a/path"] {
            #expect(try !SimulatorOpenURL.allows(#require(URL(string: bad))), "\(bad)")
        }
    }

    @Test func appearanceParsesFromItsName() {
        #expect(SimulatorAppearance(rawValue: "dark") == .dark)
        #expect(SimulatorAppearance(rawValue: "light") == .light)
        #expect(SimulatorAppearance(rawValue: "sepia") == nil)
    }
}

struct SimulatorOwnershipTests {
    private func device(_ udid: String, _ name: String, state: String = "Shutdown") -> SimulatorDevice {
        SimulatorDevice(udid: udid, name: name, runtimeID: "com.apple.CoreSimulator.SimRuntime.iOS-27-2", runtimeName: "iOS 27.2", state: state, isAvailable: true)
    }

    private func message(_ result: Result<String, SimulatorError>) -> String {
        if case let .failure(error) = result { error.message } else { "" }
    }

    @Test func agentsOnlyActOnCreatedOrPickedDevices() {
        var ownership = SimulatorOwnership()
        ownership.claim(udid: "MINE", session: "s1", created: true)
        ownership.claim(udid: "PICKED", session: "s2", created: false)

        #expect(ownership.canAct(session: "s1", udid: "MINE"))
        #expect(ownership.canAct(session: "s2", udid: "PICKED"))
        #expect(!ownership.canAct(session: "s1", udid: "USERS-OWN"))
        #expect(ownership.sessionDevice(for: "s1") == "MINE")
        #expect(ownership.sessionDevice(for: "s3") == nil)
    }

    @Test func deleteNeedsACreatedDeviceThatIsTheSessionsOwn() {
        var ownership = SimulatorOwnership()
        ownership.claim(udid: "CREATED", session: "s1", created: true)
        ownership.claim(udid: "PICKED", session: "s2", created: false)

        #expect(ownership.canDelete(session: "s1", udid: "CREATED"))
        #expect(!ownership.canDelete(session: "s2", udid: "CREATED"))
        #expect(!ownership.canDelete(session: "s2", udid: "PICKED"))
    }

    @Test func aSessionKeepsOneDevice() {
        var ownership = SimulatorOwnership()
        ownership.claim(udid: "A", session: "s1", created: true)
        ownership.claim(udid: "B", session: "s1", created: false)

        #expect(ownership.sessionDevice(for: "s1") == "B")
        #expect(!ownership.canDelete(session: "s1", udid: "A"))
    }

    @Test func quitShutsDownOnlyWhatBerthBootedAndIsStillBooted() {
        var ownership = SimulatorOwnership()
        ownership.markBooted("BERTH-BOOTED")
        ownership.markBooted("ALREADY-DOWN")
        ownership.markBooted("RESHUT")
        ownership.markShutdown("RESHUT")
        let devices = [
            device("BERTH-BOOTED", "A", state: "Booted"),
            device("USER-BOOTED", "B", state: "Booted"),
            device("ALREADY-DOWN", "C"),
            device("RESHUT", "D", state: "Booted"),
        ]

        #expect(ownership.devicesToShutDownOnQuit(devices: devices) == ["BERTH-BOOTED"])
    }

    @Test func resolveMatchesUDIDOrUniqueNameAgainstTheList() {
        var ownership = SimulatorOwnership()
        ownership.claim(udid: "U-1", session: "s1", created: true)
        let devices = [device("U-1", "Berth s1abcdef"), device("U-2", "iPhone 17"), device("U-3", "iPad"), device("U-4", "iPad")]

        #expect(ownership.resolve(nameOrUDID: "u-2", devices: devices) == .success("U-2"))
        #expect(ownership.resolve(nameOrUDID: "iphone 17", devices: devices) == .success("U-2"))
        #expect(ownership.resolve(nameOrUDID: "Berth s1abcdef", devices: devices) == .success("U-1"))
    }

    @Test func resolveErrorsAreAmbiguousOrNameOwnedDevices() {
        var ownership = SimulatorOwnership()
        ownership.claim(udid: "U-1", session: "s1", created: true)
        let devices = [device("U-1", "Berth s1abcdef"), device("U-3", "iPad"), device("U-4", "iPad")]

        let ambiguous = message(ownership.resolve(nameOrUDID: "iPad", devices: devices))
        let missing = message(ownership.resolve(nameOrUDID: "../../etc", devices: devices))
        let none = message(SimulatorOwnership().resolve(nameOrUDID: "x", devices: devices))

        #expect(ambiguous.contains("U-3") && ambiguous.contains("U-4"))
        #expect(missing.contains("Berth s1abcdef") && missing.contains("U-1"))
        #expect(none.contains("berth sim boot"))
    }

    @Test func newDevicesAreNamedAfterTheSession() {
        #expect(SimulatorOwnership.newDeviceName(session: "0123456789abcdef") == "Berth 01234567")
        #expect(SimulatorOwnership.newDeviceName(session: "abc") == "Berth abc")
    }
}
