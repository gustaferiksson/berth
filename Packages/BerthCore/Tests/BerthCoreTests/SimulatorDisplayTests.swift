import BerthCore
import CoreGraphics
import Foundation
import Testing

struct SimulatorDisplayTests {
    private func displays(outerActive: Bool) -> [SimulatorDisplay] {
        SimulatorDisplay.integrated(devicectl: Data("""
        {"result": {"displays": [
          {"displayId": 1, "active": \(outerActive), "primary": true, "currentOrientation": "rot0", "nativeSize": [1398, 2034], "pointScale": 3, "type": {"integrated": {}}},
          {"displayId": 3, "active": \(!outerActive), "primary": false, "currentOrientation": "rot90", "nativeSize": [2007, 2853], "pointScale": 3, "type": {"integrated": {}}},
          {"displayId": 5, "active": false, "primary": false, "currentOrientation": "rot0", "nativeSize": [720, 480], "pointScale": 1, "type": {"tvOut": {}}}
        ]}}
        """.utf8))
    }

    @Test func theHingePicksTheScreenInUse() throws {
        let closed = try #require(SimulatorDisplay.inUse(among: displays(outerActive: true)))
        #expect(closed.id == 1 && closed.hinge == .closed && closed.points == CGSize(width: 466, height: 678))

        let open = try #require(SimulatorDisplay.inUse(among: displays(outerActive: false)))
        #expect(open.id == 3 && open.hinge == .open && open.rotation == 90 && open.points == CGSize(width: 951, height: 669))
    }

    @Test func aDeviceWithOneScreenNeedsNoChoice() {
        let phone = SimulatorDisplay.integrated(devicectl: Data("""
        {"result": {"displays": [{"displayId": 1, "primary": true, "currentOrientation": "rot0", "nativeSize": [1206, 2622], "pointScale": 3, "type": {"integrated": {}}}]}}
        """.utf8))
        #expect(phone.count == 1)
        #expect(SimulatorDisplay.inUse(among: phone) == nil)
    }

    @Test func onlyAXe2DrivesSeveralScreens() {
        #expect(!AXeCommand.drivesSeveralScreens(version: "1.8.0\n"))
        #expect(AXeCommand.drivesSeveralScreens(version: "v2.4.0\n"))
        #expect(!AXeCommand.drivesSeveralScreens(version: ""))
    }
}
