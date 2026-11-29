@testable import BerthCore
import CoreGraphics
import Foundation
import Testing

struct DeviceChromeTests {
    private func plist(_ object: [String: Any]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: object, format: .binary, options: 0)
    }

    private let foldable = [
        "capabilities": [
            "displays": [
                ["displayType": "integrated", "chromeIdentifier": "chrome.outer", "framebufferMaskIdentifier": "OUTER", "width": 1398, "height": 2034, "scale": 3, "hdpi": 420],
                ["displayType": "integrated", "chromeIdentifier": "chrome.inner", "framebufferMaskIdentifier": "INNER", "width": 2007, "height": 2853, "scale": 3],
                ["displayType": "tvOut", "width": 720, "height": 480, "scale": 1],
                ["displayType": "scene", "width": 7680, "height": 4320, "scale": 3],
            ],
        ],
    ] as [String: Any]

    @Test func integratedDisplaysComeFromCapabilitiesAndSkipExternalOnes() throws {
        let displays = try DeviceProfile.displays(profile: plist(["chromeIdentifier": "ignored"]), capabilities: plist(foldable))

        #expect(displays.map(\.chromeIdentifier) == ["chrome.outer", "chrome.inner"])
        #expect(displays.map(\.maskName) == ["OUTER", "INNER"])
        #expect(displays[0].points == CGSize(width: 466, height: 678))
        #expect(displays.map(\.hdpi) == [420, 0])
    }

    @Test func aFrameSelectsTheDisplayWithItsAspectAndNoneWhenRotated() throws {
        let displays = try DeviceProfile.displays(profile: plist([:]), capabilities: plist(foldable))

        #expect(displays.first { $0.matches(aspect: 1398.0 / 2034.0) }?.chromeIdentifier == "chrome.outer")
        #expect(displays.first { $0.matches(aspect: 1000.0 / 1000.0 * 2007.0 / 2853.0) }?.chromeIdentifier == "chrome.inner")
        #expect(!displays.contains { $0.matches(aspect: 2034.0 / 1398.0) })
    }

    @Test func profileAloneGivesOneDisplayWithoutASize() throws {
        let displays = try DeviceProfile.displays(profile: plist(["chromeIdentifier": "chrome.phone", "framebufferMask": "MASK"]), capabilities: nil)

        #expect(displays == [DeviceDisplayProfile(chromeIdentifier: "chrome.phone", maskName: "MASK", pixelSize: .zero, scale: 1, hdpi: 0)])
        #expect(displays[0].matches(aspect: 0.5) == false)
    }

    @Test func unreadableProfilesGiveNoDisplays() throws {
        #expect(DeviceProfile.displays(profile: Data("nope".utf8), capabilities: Data("nope".utf8)).isEmpty)
        #expect(try DeviceProfile.displays(profile: plist(["modelIdentifier": "x"]), capabilities: nil).isEmpty)
    }

    private let chromeJSON = """
    {"identifier": "chrome.phone", "images": {"topLeft": "TL", "top": "T", "topRight": "TR", "right": "R", "bottomRight": "BR", "bottom": "B", "bottomLeft": "BL", "left": "L", "composite": "Composite", "screen": "Screen",
     "sizing": {"leftWidth": 26, "rightWidth": 22, "topHeight": 14, "bottomHeight": 14}, "padding": {"width": 10, "height": 10}}, "paths": {"simpleOutsideBorder": {"insets": {"top": 0}, "cornerRadiusX": 81, "cornerRadiusY": 81}}}
    """

    @Test func chromeJSONNamesTheImagesAndTheBezelThickness() throws {
        let spec = try #require(DeviceChromeSpec.parse(Data(chromeJSON.utf8)))

        #expect(spec.identifier == "chrome.phone")
        #expect(spec.images.composite == "Composite")
        #expect(spec.outerCornerRadius == 81)
        #expect(spec.images.sizing == DeviceChromeSpec.Sizing(leftWidth: 26, rightWidth: 22, topHeight: 14, bottomHeight: 14))
        #expect(spec.inputs.isEmpty)
        #expect(DeviceChromeSpec.parse(Data("{}".utf8)) == nil)
    }

    @Test func phone11ButtonsProtrudeFromBothSidesOfTheBody() throws {
        let json = """
        \(chromeJSON.dropLast()), "inputs": [
          {"image":"Mute BTN","onTop":false,"anchor":"left","align":"leading","offsets":{"normal":{"x":8,"y":160}}},
          {},
          {"image":"No Offset","anchor":"right"},
          {"image":"X_Power BTN","onTop":false,"anchor":"right","align":"leading","offsets":{"normal":{"x":-8,"y":262}}}
        ]}
        """
        let inputs = try #require(DeviceChromeSpec.parse(Data(json.utf8))).inputs
        let layout = DeviceChromeLayout(size: CGSize(width: 436, height: 908), screen: CGRect(x: 26, y: 14, width: 388, height: 880))
        let sizes = [CGSize(width: 16, height: 34), CGSize(width: 16, height: 101)]
        let rects = zip(inputs, sizes).map { input, size in input.rect(buttonSize: size, bodySize: layout.size) }
        let (expanded, origin) = layout.expanded(toInclude: rects)

        #expect(inputs.map(\.image) == ["Mute BTN", "X_Power BTN"])
        #expect(inputs.map(\.onTop) == [false, false])
        #expect(rects == [CGRect(x: -8, y: 160, width: 16, height: 34), CGRect(x: 428, y: 262, width: 16, height: 101)])
        #expect(expanded.size == CGSize(width: 452, height: 908))
        #expect(expanded.screen == CGRect(x: 34, y: 14, width: 388, height: 880))
        #expect(origin == CGPoint(x: -8, y: 0))
    }

    @Test func volumeButtonDecodesItsConsumerUsageAndRolloverOffset() throws {
        let json = """
        \(chromeJSON.dropLast()), "inputs": [
          {"name":"volume-up","accessibilityTitle":"Volume Up","usagePage":12,"usage":233,
           "image":"Volume","imageDown":"Volume Down","imageDownDrawMode":"replace","anchor":"left",
           "offsets":{"normal":{"x":8,"y":160},"rollover":{"x":3,"y":160}}}
        ]}
        """
        let spec = try #require(DeviceChromeSpec.parse(Data(json.utf8)))
        let input = try #require(spec.inputs.first)
        let buttonSize = CGSize(width: 16, height: 34)
        let bodySize = CGSize(width: 436, height: 908)

        #expect(input.name == "volume-up")
        #expect(input.accessibilityTitle == "Volume Up")
        #expect(input.usagePage == 12)
        #expect(input.usage == 233)
        #expect(input.imageDown == "Volume Down")
        #expect(input.imageDownDrawMode == "replace")
        #expect(input.rect(buttonSize: buttonSize, bodySize: bodySize) == CGRect(x: -8, y: 160, width: 16, height: 34))
        #expect(input.rect(buttonSize: buttonSize, bodySize: bodySize, position: .rollover) == CGRect(x: -13, y: 160, width: 16, height: 34))
    }

    @Test func aCompositeDefinesTheScreenByInsettingItsSizing() throws {
        let sizing = try #require(DeviceChromeSpec.parse(Data(chromeJSON.utf8))).images.sizing

        let layout = try #require(DeviceChromeLayout(sizing: sizing, composite: CGSize(width: 514, height: 706), screenPoints: CGSize(width: 1, height: 1)))

        #expect(layout.size == CGSize(width: 514, height: 706))
        #expect(layout.screen == CGRect(x: 26, y: 14, width: 466, height: 678))
    }

    @Test func withoutACompositeTheBezelGrowsAroundTheScreen() throws {
        let sizing = DeviceChromeSpec.Sizing(leftWidth: 45, rightWidth: 45, topHeight: 45, bottomHeight: 45)

        let layout = try #require(DeviceChromeLayout(sizing: sizing, composite: nil, screenPoints: CGSize(width: 1032, height: 1376)))

        #expect(layout.size == CGSize(width: 1122, height: 1466))
        #expect(layout.screen == CGRect(x: 45, y: 45, width: 1032, height: 1376))
        #expect(DeviceChromeLayout(sizing: sizing, composite: nil, screenPoints: nil) == nil)
    }

    @Test func fitCentersTheBezelAndKeepsTheScreenInside() {
        let layout = DeviceChromeLayout(size: CGSize(width: 100, height: 200), screen: CGRect(x: 10, y: 20, width: 80, height: 160))

        let wide = layout.fit(in: CGSize(width: 400, height: 200))
        let tall = layout.fit(in: CGSize(width: 100, height: 400))

        #expect(wide.body == CGRect(x: 150, y: 0, width: 100, height: 200))
        #expect(wide.screen == CGRect(x: 160, y: 20, width: 80, height: 160))
        #expect(tall.body == CGRect(x: 0, y: 0, width: 100, height: 200))
        #expect(layout.fit(in: .zero).screen == CGRect.zero)
    }

    @Test func genericBezelWrapsAnyAspect() {
        let layout = DeviceChromeLayout.generic(screenAspect: 0.5)

        #expect(layout.screen.width / layout.screen.height == 0.5)
        #expect(layout.screen.minX > 0)
        #expect(layout.size.width == layout.screen.width + layout.screen.minX * 2)
        #expect(layout.size.height == layout.screen.height + layout.screen.minY * 2)
    }

    @Test func scaleConvertsDeviceDimensionsToMacPoints() {
        let pixels = CGSize(width: 1200, height: 1800)
        let points = CGSize(width: 400, height: 600)
        let sizes = SimulatorScale.allCases.map { mode in
            mode.screenSize(pixels: pixels, points: points, hdpi: 400, macPointsPerInch: 100, backingScale: 2)
        }
        let expected: [CGSize?] = [nil, CGSize(width: 300, height: 450), CGSize(width: 400, height: 600), CGSize(width: 600, height: 900)]

        #expect(sizes == expected)
    }

    @Test func physicalSizeNeedsDeviceDensity() {
        let pixels = CGSize(width: 1200, height: 1800)
        let points = CGSize(width: 400, height: 600)

        #expect(SimulatorScale.physical.screenSize(pixels: pixels, points: points, hdpi: 0, macPointsPerInch: 110, backingScale: 2) == nil)
    }

    @Test func scaledBezelUsesTheRequestedScreenSizeAtTheTopLeft() {
        let layout = DeviceChromeLayout(size: CGSize(width: 120, height: 220), screen: CGRect(x: 8, y: 12, width: 100, height: 200))
        let scaled = layout.scaled(screenSize: CGSize(width: 250, height: 500))

        #expect(scaled.body == CGRect(x: 0, y: 0, width: 300, height: 550))
        #expect(scaled.screen == CGRect(x: 20, y: 30, width: 250, height: 500))
    }
}
