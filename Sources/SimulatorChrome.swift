import AppKit
import BerthCore
import SwiftUI

struct DeviceChromeArt: Sendable {
    struct Bezel: Sendable {
        let image: CGImage
        let layout: DeviceChromeLayout
    }

    let display: DeviceDisplayProfile
    let bezel: Bezel?
    let mask: CGImage?
}

nonisolated enum DeviceChromeLoader {
    static func load(profileBundle: String, developerDirectory: String) -> [DeviceChromeArt] {
        let resources = URL(filePath: profileBundle).appending(path: "Contents/Resources")
        guard let profile = try? Data(contentsOf: resources.appending(path: "profile.plist")) else { return [] }

        let capabilities = try? Data(contentsOf: resources.appending(path: "capabilities.plist"))
        return DeviceProfile.displays(profile: profile, capabilities: capabilities).map { display in
            DeviceChromeArt(
                display: display,
                bezel: display.chromeIdentifier.flatMap { bezel(identifier: $0, display: display, developerDirectory: developerDirectory) },
                mask: display.maskName.flatMap { page(resources.appending(path: $0 + ".pdf")) }.flatMap(maskImage)
            )
        }
    }

    private static func bezel(identifier: String, display: DeviceDisplayProfile, developerDirectory: String) -> DeviceChromeArt.Bezel? {
        guard let name = identifier.split(separator: ".").last.map({ $0 + ".devicechrome" }) else { return nil }

        let platforms = (try? FileManager.default.contentsOfDirectory(atPath: developerDirectory + "/Platforms")) ?? []
        let roots = platforms.map { "\(developerDirectory)/Platforms/\($0)/Library/Developer/DeviceKit/Chrome" } + ["/Library/Developer/DeviceKit/Chrome"]
        let resources = roots.map { URL(filePath: $0).appending(path: "\(name)/Contents/Resources") }.first { FileManager.default.fileExists(atPath: $0.path) }
        guard let resources,
              let json = try? Data(contentsOf: resources.appending(path: "chrome.json")),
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

        let inputs = spec.inputs.compactMap { input -> (page: CGPDFPage, rect: CGRect, onTop: Bool)? in
            guard let page = page(resources.appending(path: input.image + ".pdf")) else { return nil }

            let rect = input.rect(buttonSize: page.getBoxRect(.mediaBox).size, bodySize: layout.size)
            return (page, rect, input.onTop)
        }
        let (expanded, origin) = layout.expanded(toInclude: inputs.map(\.rect))
        let buttons = inputs.map { input in
            let rect = input.rect
            return (page: input.page, rect: CGRect(x: rect.minX - origin.x, y: expanded.size.height - (rect.maxY - origin.y), width: rect.width, height: rect.height), onTop: input.onTop)
        }

        return raster(size: expanded.size, scale: scale) { context in
            for button in buttons where !button.onTop { draw(button.page, in: button.rect, of: context) }
            context.saveGState()
            context.translateBy(x: -origin.x, y: expanded.size.height - (layout.size.height - origin.y))
            drawBody(context)
            context.restoreGState()
            for button in buttons where button.onTop { draw(button.page, in: button.rect, of: context) }
        }.map { .init(image: $0, layout: expanded) }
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
    let island: CGRect?
    @ViewBuilder let screen: Screen
    @State private var container = CGSize.zero

    var body: some View {
        let layout = art?.bezel?.layout ?? .generic(screenAspect: aspect)
        let fit = layout.fit(in: container)
        ZStack(alignment: .topLeading) {
            Color.clear
            bezel(in: fit.body, inset: fit.screen.minX - fit.body.minX, screenWidth: fit.screen.width)
            screen
                .frame(width: fit.screen.width, height: fit.screen.height)
                .mask { screenMask(width: fit.screen.width) }
                .offset(x: fit.screen.minX, y: fit.screen.minY)
            if let island {
                Capsule()
                    .fill(.black)
                    .frame(width: island.width * fit.screen.width, height: island.height * fit.screen.height)
                    .offset(x: fit.screen.minX + island.minX * fit.screen.width, y: fit.screen.minY + island.minY * fit.screen.height)
                    .allowsHitTesting(false)
            }
        }
        .onGeometryChange(for: CGSize.self, of: \.size) { container = $0 }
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
