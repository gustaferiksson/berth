#if DEBUG
import AppKit

extension Snapshot {
    static func prepareReviewImages() {
        guard UserDefaults.standard.bool(forKey: "snapshotReviewImages") else { return }

        let folder = FileManager.default.currentDirectoryPath + "/.build/review-images"
        try? FileManager.default.removeItem(atPath: folder)
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let write = { (name: String, data: Data) in try? data.write(to: URL(filePath: folder + "/" + name)) }
        write("README.md", Data("# Images\n".utf8))
        write("logo.png", png(size: 24) { drawGlyph(in: $0, color: .systemBlue) })
        write("icon.svg", Data(svg(color: "#3b82f6", radius: 14).utf8))
        git(folder, "init", "-q", "-b", "main")
        git(folder, "add", ".")
        git(folder, "commit", "-q", "-m", "init")
        git(folder, "checkout", "-q", "-b", "images")
        write("logo.png", png(size: 200) { drawGlyph(in: $0, color: .systemOrange) })
        write("new.png", png(size: 160) { rect in
            NSGradient(colors: [.systemPink.withAlphaComponent(0.9), .systemPurple.withAlphaComponent(0.1)])?.draw(in: NSBezierPath(ovalIn: rect.insetBy(dx: 12, dy: 12)), angle: 45)
        })
        write("icon.svg", Data(svg(color: "#10b981", radius: 22).utf8))
        var arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        arguments["snapshotReview"] = folder
        UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
    }

    private static func git(_ folder: String, _ arguments: String...) {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/git")
        process.arguments = ["-C", folder] + arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
        process.waitUntilExit()
    }

    private static func svg(color: String, radius: Int) -> String {
        """
        <svg xmlns="http://www.w3.org/2000/svg" width="96" height="64" viewBox="0 0 96 64">
          <rect width="96" height="64" rx="8" fill="\(color)"/>
          <circle cx="48" cy="32" r="\(radius)" fill="#fde047"/>
        </svg>
        """
    }

    private static func drawGlyph(in rect: NSRect, color: NSColor) {
        color.setFill()
        NSBezierPath(roundedRect: rect, xRadius: rect.width / 6, yRadius: rect.width / 6).fill()
        NSColor.white.setFill()
        NSBezierPath(ovalIn: rect.insetBy(dx: rect.width / 4, dy: rect.width / 4)).fill()
    }

    private static func png(size: Int, draw: (NSRect) -> Void) -> Data {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return Data() }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        draw(NSRect(x: 0, y: 0, width: size, height: size))
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:]) ?? Data()
    }
}
#else
extension Snapshot {
    static func prepareReviewImages() {}
}
#endif
