@testable import BerthCore
import Foundation
import Testing

struct ControlSimulatorTests {
    @Test func skillTellsAgentsToUseBerthSimForInput() {
        #expect(ControlInstall.skill.contains("Use `berth sim` for every UI action on the simulator"))
        #expect(ControlInstall.skill.contains("never raw `simctl` or `axe` for taps or typing"))
    }

    private let environment = [ControlEnvironment.socket: "/s.sock", ControlEnvironment.token: "tok", ControlEnvironment.tab: "me"]

    private func parse(_ arguments: [String]) throws -> ControlCommand.Invocation {
        try ControlCommand.parse(["sim"] + arguments, environment: environment, currentDirectory: "/work/app")
    }

    private func request(_ operation: ControlOp, path: String? = nil, text: String? = nil, url: String? = nil, target: String? = nil, input: SimulatorInput? = nil, arguments: [String]? = nil, process: String? = nil, lastSeconds: Int? = nil) -> ControlRequest {
        ControlRequest(token: "tok", caller: "me", operation: operation, path: path, text: text, url: url, target: target, input: input, arguments: arguments, process: process, lastSeconds: lastSeconds)
    }

    @Test func operationsHaveTheirWireNamesAndAreSimulatorOnly() {
        #expect(ControlOp.simOpenURL.rawValue == "sim-openurl")
        #expect(ControlOp.simButton.isSimulator)
        #expect(!ControlOp.simButton.isBrowser)
        #expect(!ControlOp.browserTabs.isSimulator)
        #expect(!ControlOp.list.isSimulator)
    }

    @Test func lifecycleCommandsParse() throws {
        #expect(try parse(["devices"]).request == request(.simDevices))
        #expect(try parse(["devices", "--json"]).json)
        #expect(try parse(["boot"]).request == request(.simBoot))
        #expect(try parse(["boot", "iPhone 17"]).request == request(.simBoot, target: "iPhone 17"))
        #expect(try parse(["shutdown"]).request == request(.simShutdown))
        #expect(try parse(["delete", "--json"]).request == request(.simDelete))
        #expect(try parse(["snapshot"]).request == request(.simSnapshot))
        #expect(try parse(["install", "build/App.app"]).request == request(.simInstall, path: "/work/app/build/App.app"))
        #expect(try parse(["install", "/abs/App.app"]).request == request(.simInstall, path: "/abs/App.app"))
        #expect(try parse(["openurl", "myapp://open?id=1"]).request == request(.simOpenURL, url: "myapp://open?id=1"))
        #expect(try parse(["appearance", "dark"]).request == request(.simAppearance, text: "dark"))
        #expect(try parse(["hinge", "open"]).request == request(.simHinge, text: "open"))
    }

    @Test func screenshotDefaultsToATemporaryPNG() throws {
        #expect(try parse(["screenshot", "--out", "shots/a.png"]).request == request(.simScreenshot, path: "/work/app/shots/a.png"))

        let path = try #require(try parse(["screenshot"]).request.path)
        #expect(path.hasPrefix(FileManager.default.temporaryDirectory.path) && path.hasSuffix(".png"))
    }

    @Test func launchTakesABundleIdAndArgumentsAfterTheSeparator() throws {
        #expect(try parse(["launch", "com.example.app"]).request == request(.simLaunch, target: "com.example.app"))
        #expect(try parse(["launch", "com.example.app", "--", "-flag", "--other", "x"]).request == request(.simLaunch, target: "com.example.app", arguments: ["-flag", "--other", "x"]))
        #expect(try parse(["launch", "com.example.app", "--"]).request == request(.simLaunch, target: "com.example.app", arguments: []))
    }

    @Test func logDefaultsToTheLastMinute() throws {
        #expect(try parse(["log"]).request == request(.simLog, lastSeconds: 60))
        #expect(try parse(["log", "--last", "30s"]).request.lastSeconds == 30)
        #expect(try parse(["log", "--last", "5m", "--process", "Demo", "--json"]).request == request(.simLog, process: "Demo", lastSeconds: 300))
        #expect(try parse(["log", "--last", "2h"]).request.lastSeconds == 7200)
    }

    @Test func inputCommandsParseIntoValidatedInputs() throws {
        #expect(try parse(["tap", "120", "340.5"]).request == request(.simTap, input: .tap(x: 120, y: 340.5)))
        #expect(try parse(["tap", "--label", "Save"]).request == request(.simTap, input: .tapLabel("Save")))
        #expect(try parse(["tap", "--id", "saveButton", "--json"]).request == request(.simTap, input: .tapID("saveButton")))
        #expect(try parse(["type", "hello"]).request == request(.simType, input: .type("hello")))
        #expect(try parse(["type", "--", "--help"]).request == request(.simType, input: .type("--help")))
        #expect(try parse(["swipe", "200", "700", "200", "200"]).request == request(.simSwipe, input: .swipe(startX: 200, startY: 700, endX: 200, endY: 200)))
        #expect(try parse(["button", "home"]).request == request(.simButton, input: .button("home")))
    }

    @Test func invalidSimulatorCommandsAreRejected() {
        let invalid: [[String]] = [
            [], ["bogus"], ["devices", "extra"], ["devices", "--bogus"], ["boot", "a", "b"], ["boot", ""], ["shutdown", "all"],
            ["install"], ["install", "a", "b"], ["launch"], ["launch", "bad id"], ["launch", "a;b"], ["launch", "a", "b"],
            ["openurl"], ["openurl", "file:///etc/passwd"], ["openurl", "javascript:alert(1)"], ["openurl", "a", "b"],
            ["appearance"], ["appearance", "sepia"], ["hinge"], ["hinge", "ajar"],
            ["log", "--last"], ["log", "--last", "5"], ["log", "--last", "0s"], ["log", "--last", "25h"], ["log", "--last", "-5s"], ["log", "--process"], ["log", "extra"],
            ["tap"], ["tap", "1"], ["tap", "a", "b"], ["tap", "-1", "5"], ["tap", "1", "9999"], ["tap", "nan", "1"], ["tap", "--label"], ["tap", "--label", "A", "--id", "b"], ["tap", "--label", "A", "1", "2"],
            ["type"], ["type", "caf\u{E9}"], ["type", "a", "b"],
            ["swipe", "1", "2", "3"], ["swipe", "1", "2", "3", "x"],
            ["button"], ["button", "power"], ["button", "home", "lock"],
            ["screenshot", "extra"], ["screenshot", "--out"],
        ]

        for arguments in invalid {
            #expect(throws: ControlCommand.UsageError.self, "\(arguments)") { try parse(arguments) }
        }
    }

    @Test func optionsOfOtherCommandsAreNotAcceptedOnSim() {
        #expect(throws: ControlCommand.UsageError.self) { try parse(["devices", "--tab", "abcd"]) }
        #expect(throws: ControlCommand.UsageError.self) { try parse(["boot", "--out", "x"]) }
    }

    @Test func usageListsEverySimulatorCommand() {
        for name in ["devices", "boot", "shutdown", "delete", "screenshot", "install", "launch", "openurl", "appearance", "log", "snapshot", "tap", "type", "swipe", "button", "hinge"] {
            #expect(ControlCommand.usage.contains("berth sim \(name)"), "\(name)")
        }
    }

    @Test func devicesRenderWithTheSessionsDeviceMarked() {
        let devices = [
            ControlSimulatorDevice(id: "A-1", name: "Berth 01234567", runtime: "iOS 27.2", state: "Booted", isSession: true),
            ControlSimulatorDevice(id: "B-2", name: "iPhone 17 Pro", runtime: "iOS 27.2", state: "Shutdown", isSession: false),
        ]

        #expect(ControlCommand.render(ControlResponse(devices: devices), json: false) == "* A-1  Booted  Berth 01234567  iOS 27.2\n  B-2  Shutdown  iPhone 17 Pro  iOS 27.2")
    }

    @Test func requestsAndResponsesRoundTripThroughJSON() throws {
        let tap = request(.simTap, input: .tap(x: 1.5, y: 2))
        let launch = request(.simLaunch, target: "com.example.app", arguments: ["-a"])
        let swipe = request(.simSwipe, input: .swipe(startX: 1, startY: 2, endX: 3, endY: 4))
        let log = request(.simLog, process: "Demo", lastSeconds: 60)
        for original in [tap, launch, swipe, log] {
            #expect(try JSONDecoder().decode(ControlRequest.self, from: JSONEncoder().encode(original)) == original)
        }

        let data = try JSONEncoder().encode(tap)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["operation"] as? String == "sim-tap")

        let response = ControlResponse(devices: [ControlSimulatorDevice(id: "A-1", name: "n", runtime: "iOS 27.2", state: "Booted", isSession: true)])
        #expect(try JSONDecoder().decode(ControlResponse.self, from: JSONEncoder().encode(response)) == response)
    }

    @Test func oldRequestsWithoutSimulatorFieldsStillDecode() throws {
        let data = Data(#"{"token":"t","caller":"c","operation":"ls"}"#.utf8)

        #expect(try JSONDecoder().decode(ControlRequest.self, from: data) == ControlRequest(token: "t", caller: "c", operation: .list))
    }
}
