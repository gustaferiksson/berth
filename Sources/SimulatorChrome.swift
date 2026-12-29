import AppKit
import BerthCore
import SwiftUI

struct DeviceChromeArt: Sendable {
    struct ButtonLayer: Sendable {
        let input: DeviceChromeSpec.Input
        let normal: CGImage
        let down: CGImage?
        let normalRect: CGRect
        let rolloverRect: CGRect
    }

    struct Bezel: Sendable {
        let image: CGImage
        let layout: DeviceChromeLayout
        let buttons: [ButtonLayer]
        let aboveScreenButtons: [Int]
        let behindBodyButtons: [Int]

        nonisolated init(image: CGImage, layout: DeviceChromeLayout, buttons: [ButtonLayer]) {
            self.image = image
            self.layout = layout
            self.buttons = buttons
            aboveScreenButtons = buttons.indices.filter { buttons[$0].input.onTop }
            behindBodyButtons = buttons.indices.filter { !buttons[$0].input.onTop }
        }
    }

    let display: DeviceDisplayProfile
    let bezel: Bezel?
    let mask: CGImage?
}

nonisolated enum DeviceChromeLoader {
    static func load(profileBundle: String, developerDirectory: String) -> [DeviceChromeArt] {
        let resources = URL(filePath: profileBundle).appending(path: "Contents/Resources")
        guard let profile = assertingOffMain({ try? Data(contentsOf: resources.appending(path: "profile.plist")) }) else { return [] }

        let capabilities = assertingOffMain { try? Data(contentsOf: resources.appending(path: "capabilities.plist")) }
        return DeviceProfile.displays(profile: profile, capabilities: capabilities).map { display in
            DeviceChromeArt(
                display: display,
                bezel: display.chromeIdentifier.flatMap { bezel(identifier: $0, display: display, developerDirectory: developerDirectory) },
                mask: display.maskName.flatMap { page(resources.appending(path: $0 + ".pdf")) }.flatMap(maskImage)
            )
        }
    }

    static func files(profileBundle: String, developerDirectory: String) -> [String: Data] {
        let resources = URL(filePath: profileBundle).appending(path: "Contents/Resources")
        guard let profile = assertingOffMain({ try? Data(contentsOf: resources.appending(path: "profile.plist")) }) else { return [:] }

        let displays = DeviceProfile.displays(profile: profile, capabilities: assertingOffMain { try? Data(contentsOf: resources.appending(path: "capabilities.plist")) })
        let own = ["profile.plist", "capabilities.plist"] + displays.compactMap { $0.maskName.map { $0 + ".pdf" } }
        let chromes = Set(displays.compactMap(\.chromeIdentifier)).compactMap { chromeResources($0, developerDirectory: developerDirectory) }
        let sources = own.map { (path: "Contents/Resources/" + $0, file: resources.appending(path: $0)) } + chromes.flatMap { chrome in
            let names = assertingOffMain { (try? FileManager.default.contentsOfDirectory(atPath: chrome.path)) ?? [] }
            let folder = chrome.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent
            return names.map { (path: "Platforms/Remote/Library/Developer/DeviceKit/Chrome/\(folder)/Contents/Resources/\($0)", file: chrome.appending(path: $0)) }
        }
        return Dictionary(sources.compactMap { source in assertingOffMain { try? Data(contentsOf: source.file) }.map { (source.path, $0) } }) { first, _ in first }
    }

    static func load(files: [String: Data]) -> [DeviceChromeArt] {
        let folder = URL.temporaryDirectory.appending(path: "berth-chrome-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }

        for (path, data) in files where !path.split(separator: "/").contains("..") {
            let file = folder.appending(path: path)
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file)
        }
        return load(profileBundle: folder.path, developerDirectory: folder.path)
    }

    private static func chromeResources(_ identifier: String, developerDirectory: String) -> URL? {
        guard let name = identifier.split(separator: ".").last.map({ $0 + ".devicechrome" }) else { return nil }

        let platforms = assertingOffMain { (try? FileManager.default.contentsOfDirectory(atPath: developerDirectory + "/Platforms")) ?? [] }
        let roots = platforms.map { "\(developerDirectory)/Platforms/\($0)/Library/Developer/DeviceKit/Chrome" } + ["/Library/Developer/DeviceKit/Chrome"]
        return roots.map { URL(filePath: $0).appending(path: "\(name)/Contents/Resources") }.first { url in assertingOffMain { FileManager.default.fileExists(atPath: url.path) } }
    }

    private static func bezel(identifier: String, display: DeviceDisplayProfile, developerDirectory: String) -> DeviceChromeArt.Bezel? {
        guard let resources = chromeResources(identifier, developerDirectory: developerDirectory),
              let json = assertingOffMain({ try? Data(contentsOf: resources.appending(path: "chrome.json")) }),
              let spec = DeviceChromeSpec.parse(json)
        else { return nil }

        let images = spec.images
        let composite = images.composite.flatMap { page(resources.appending(path: $0 + ".pdf")) }
        let compositeSize = composite?.getBoxRect(.mediaBox).size
        let screenPoints = display.points == .zero ? nil : display.points
        guard let layout = DeviceChromeLayout(sizing: images.sizing, composite: compositeSize, screenPoints: screenPoints) else { return nil }

        let scale = min(3, 2400 / max(layout.size.width, layout.size.height))
        let drawBody: (CGContext) -> Void
        if let composite, compositeSize == layout.size {
            drawBody = { draw(composite, in: CGRect(origin: .zero, size: layout.size), of: $0) }
        } else {
            let names = [images.topLeft, images.top, images.topRight, images.right, images.bottomRight, images.bottom, images.bottomLeft, images.left]
            let pages = names.compactMap { page(resources.appending(path: $0 + ".pdf")) }
            guard pages.count == names.count else { return nil }

            drawBody = { ninePatch(pages, in: layout.size, cornerRadius: spec.outerCornerRadius, of: $0) }
        }

        let inputs = spec.inputs.compactMap { input -> (input: DeviceChromeSpec.Input, page: CGPDFPage, rect: CGRect)? in
            guard let page = page(resources.appending(path: input.image + ".pdf")) else { return nil }

            let rect = input.rect(buttonSize: page.getBoxRect(.mediaBox).size, bodySize: layout.size)
            return (input, page, rect)
        }
        let (expanded, origin) = layout.expanded(toInclude: inputs.map(\.rect))
        let buttons = inputs.compactMap { input, normal, rect -> DeviceChromeArt.ButtonLayer? in
            let bounds = CGRect(origin: .zero, size: rect.size)
            guard let normalImage = raster(size: bounds.size, scale: scale, draw: { draw(normal, in: bounds, of: $0) }) else { return nil }

            let downImage = input.imageDown.flatMap { page(resources.appending(path: $0 + ".pdf")) }.flatMap { down in
                raster(size: bounds.size, scale: scale) { draw(down, in: bounds, of: $0) }
            }
            let rollover = input.rect(buttonSize: bounds.size, bodySize: layout.size, position: .rollover)
            return DeviceChromeArt.ButtonLayer(
                input: input,
                normal: normalImage,
                down: downImage,
                normalRect: rect.offsetBy(dx: -origin.x, dy: -origin.y),
                rolloverRect: rollover.offsetBy(dx: -origin.x, dy: -origin.y)
            )
        }

        return raster(size: expanded.size, scale: scale) { context in
            context.saveGState()
            context.translateBy(x: -origin.x, y: expanded.size.height - (layout.size.height - origin.y))
            drawBody(context)
            context.restoreGState()
        }.map { .init(image: $0, layout: expanded, buttons: buttons) }
    }

    private static func ninePatch(_ pages: [CGPDFPage], in size: CGSize, cornerRadius: Double, of context: CGContext) {
        let sizes = pages.map { $0.getBoxRect(.mediaBox).size }
        let topLeft = 0
        let top = 1
        let topRight = 2
        let right = 3
        let bottomRight = 4
        let bottom = 5
        let bottomLeft = 6
        let left = 7
        context.setFillColor(.black)
        let radius = min(cornerRadius, size.width / 2, size.height / 2)
        context.addPath(CGPath(roundedRect: CGRect(origin: .zero, size: size), cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.fillPath()
        let edges = [
            (left, CGRect(x: 0, y: sizes[bottomLeft].height, width: sizes[left].width, height: size.height - sizes[bottomLeft].height - sizes[topLeft].height)),
            (right, CGRect(x: size.width - sizes[right].width, y: sizes[bottomRight].height, width: sizes[right].width, height: size.height - sizes[bottomRight].height - sizes[topRight].height)),
            (top, CGRect(x: sizes[topLeft].width, y: size.height - sizes[top].height, width: size.width - sizes[topLeft].width - sizes[topRight].width, height: sizes[top].height)),
            (bottom, CGRect(x: sizes[bottomLeft].width, y: 0, width: size.width - sizes[bottomLeft].width - sizes[bottomRight].width, height: sizes[bottom].height)),
        ]
        let corners = [
            (topLeft, CGRect(origin: CGPoint(x: 0, y: size.height - sizes[topLeft].height), size: sizes[topLeft])),
            (topRight, CGRect(origin: CGPoint(x: size.width - sizes[topRight].width, y: size.height - sizes[topRight].height), size: sizes[topRight])),
            (bottomLeft, CGRect(origin: .zero, size: sizes[bottomLeft])),
            (bottomRight, CGRect(origin: CGPoint(x: size.width - sizes[bottomRight].width, y: 0), size: sizes[bottomRight])),
        ]
        for (index, rect) in edges where rect.width > 0 && rect.height > 0 {
            let columns = sizes[index].width < sizes[index].height ? sizes[index].width : 1
            let rows = sizes[index].height < sizes[index].width ? sizes[index].height : 1
            context.saveGState()
            context.clip(to: rect)
            draw(pages[index], in: CGRect(x: rect.minX, y: rect.minY, width: rect.width * columns, height: rect.height * rows), of: context)
            context.restoreGState()
        }
        for (index, rect) in corners { draw(pages[index], in: rect, of: context) }
    }

    private static func maskImage(_ page: CGPDFPage) -> CGImage? {
        let size = page.getBoxRect(.mediaBox).size
        return raster(size: size, scale: 2048 / max(size.width, size.height)) { draw(page, in: CGRect(origin: .zero, size: size), of: $0) }
    }

    private static func page(_ url: URL) -> CGPDFPage? {
        CGPDFDocument(url as CFURL)?.page(at: 1)
    }

    private static func draw(_ page: CGPDFPage, in rect: CGRect, of context: CGContext) {
        context.saveGState()
        context.concatenate(page.getDrawingTransform(.mediaBox, rect: rect, rotate: 0, preserveAspectRatio: false))
        context.drawPDFPage(page)
        context.restoreGState()
    }

    private static func raster(size: CGSize, scale: CGFloat, draw: (CGContext) -> Void) -> CGImage? {
        let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.scaleBy(x: scale, y: scale)
        context.map(draw)
        return context?.makeImage()
    }
}

struct SimulatorDeviceFrame<Screen: View>: View {
    let art: DeviceChromeArt?
    let aspect: CGFloat
    let screenSize: CGSize?
    let input: (any SimulatorInputBackend)?
    let udid: String?
    @ViewBuilder let screen: Screen
    // swiftlint:disable:next geometry_state - fits the device art to the pane; the pane no longer resizes during column animations
    @State private var container = CGSize.zero

    var body: some View {
        let layout = art?.bezel?.layout ?? .generic(screenAspect: aspect)
        let fit = screenSize.map { layout.scaled(screenSize: $0) } ?? layout.fit(in: container)
        ZStack(alignment: .topLeading) {
            Color.clear
            buttons(on: .behindBody, fit: fit.body, scale: fit.body.width / layout.size.width)
            bezel(in: fit.body, inset: fit.screen.minX - fit.body.minX, screenWidth: fit.screen.width)
                .allowsHitTesting(false)
            screen
                .frame(width: fit.screen.width, height: fit.screen.height)
                .mask { screenMask(width: fit.screen.width) }
                .offset(x: fit.screen.minX, y: fit.screen.minY)
            buttons(on: .aboveScreen, fit: fit.body, scale: fit.body.width / layout.size.width)
        }
        .frame(width: screenSize == nil ? nil : fit.body.width, height: screenSize == nil ? nil : fit.body.height)
        .onGeometryChange(for: CGSize.self, of: \.size) { container = $0 }
    }

    private enum ButtonPlane {
        case behindBody, aboveScreen
    }

    @ViewBuilder
    private func buttons(on plane: ButtonPlane, fit: CGRect, scale: CGFloat) -> some View {
        if let bezel = art?.bezel, scale > 0 {
            ForEach(plane == .aboveScreen ? bezel.aboveScreenButtons : bezel.behindBodyButtons, id: \.self) { index in
                let layer = bezel.buttons[index]
                let backend: (any SimulatorInputBackend, String)? = if let input, let udid, let usagePage = layer.input.usagePage, let usage = layer.input.usage,
                                                                       input.supportsButton(usagePage: usagePage, usage: usage) {
                    (input, udid)
                } else {
                    nil
                }
                SimulatorFrameButton(layer: layer, fit: fit, scale: scale, backend: backend)
                    .id(udid)
            }
        }
    }

    @ViewBuilder
    private func bezel(in body: CGRect, inset: CGFloat, screenWidth: CGFloat) -> some View {
        if let image = art?.bezel?.image {
            Image(decorative: image, scale: 1)
                .resizable()
                .frame(width: body.width, height: body.height)
                .offset(x: body.minX, y: body.minY)
        } else {
            RoundedRectangle(cornerRadius: screenWidth * 0.12 + inset, style: .continuous)
                .fill(.black)
                .overlay { RoundedRectangle(cornerRadius: screenWidth * 0.12 + inset, style: .continuous).strokeBorder(.white.opacity(0.2), lineWidth: 1) }
                .frame(width: body.width, height: body.height)
                .offset(x: body.minX, y: body.minY)
        }
    }

    @ViewBuilder
    private func screenMask(width: CGFloat) -> some View {
        if let mask = art?.mask {
            Image(decorative: mask, scale: 1).resizable()
        } else {
            RoundedRectangle(cornerRadius: width * 0.12, style: .continuous)
        }
    }
}

private struct SimulatorFrameButton: View {
    let layer: DeviceChromeArt.ButtonLayer
    let fit: CGRect
    let scale: CGFloat
    let backend: (any SimulatorInputBackend, String)?
    @State private var isHovered = false
    @State private var release: (@MainActor () async -> Void)?

    #if DEBUG
    @State private var isSnapshotPressed = false
    #endif

    var body: some View {
        #if DEBUG
        let pressed = release != nil || isSnapshotPressed
        #else
        let pressed = release != nil
        #endif
        let rect = (isHovered || pressed ? layer.rolloverRect : layer.normalRect).applying(CGAffineTransform(scaleX: scale, y: scale))
        let down = pressed ? layer.down : nil
        ZStack(alignment: .topLeading) {
            ZStack {
                if let down, layer.input.imageDownDrawMode == "compositeUnder" {
                    Image(decorative: down, scale: 1).resizable()
                    Image(decorative: layer.normal, scale: 1).resizable()
                } else {
                    Image(decorative: down ?? layer.normal, scale: 1).resizable()
                }
            }
            .frame(width: rect.width, height: rect.height)
            .offset(x: fit.minX + rect.minX, y: fit.minY + rect.minY)
            .allowsHitTesting(false)

            if backend != nil {
                let hit = layer.normalRect.union(layer.rolloverRect)
                    .applying(CGAffineTransform(scaleX: scale, y: scale))
                    .insetBy(dx: -3, dy: -3)
                Color.clear
                    .frame(width: hit.width, height: hit.height)
                    .contentShape(.interaction, Rectangle())
                    .pointerStyle(.link)
                    .onHover { isHovered = $0 }
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { _ in startPress() }
                        .onEnded { _ in endPress() })
                    .accessibilityElement()
                    .accessibilityLabel(layer.input.accessibilityTitle)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction {
                        startPress()
                        endPress()
                    }
                    .onDisappear {
                        isHovered = false
                        endPress()
                    }
                    .offset(x: fit.minX + hit.minX, y: fit.minY + hit.minY)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        #if DEBUG
        .onAppear {
            if Snapshot.simulatorPressName == layer.input.name {
                Snapshot.simulatorPressHandlers[layer.input.name] = probePress
            }
        }
        .onDisappear {
            Snapshot.simulatorPressHandlers[layer.input.name] = nil
        }
        #endif
    }

    private func startPress() {
        guard release == nil, let (input, udid) = backend, let page = layer.input.usagePage, let usage = layer.input.usage else { return }

        let down = Task { await input.button(usagePage: page, usage: usage, isDown: true, device: udid) }
        release = {
            await down.value
            await input.button(usagePage: page, usage: usage, isDown: false, device: udid)
        }
    }

    @discardableResult
    private func endPress() -> Task<Void, Never>? {
        guard let release else { return nil }

        self.release = nil
        return Task { await release() }
    }

    #if DEBUG
    private func probePress() async {
        let page = layer.input.usagePage.map(String.init) ?? "unknown"
        let usage = layer.input.usage.map(String.init) ?? "unknown"
        print("simulator snapshot press \(layer.input.name) usagePage \(page) usage \(usage) interactive \(backend != nil)")
        guard backend != nil else { return }

        startPress()
        isSnapshotPressed = true
        await endPress()?.value
    }
    #endif
}
