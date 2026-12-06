import AppKit

enum IconMaker {
    private static let iconEntries: [(base: Int, scale: Int)] = [
        (16, 1), (16, 2), (32, 1), (32, 2), (128, 1),
        (128, 2), (256, 1), (256, 2), (512, 1), (512, 2),
    ]

    static func image(size: CGFloat, color: NSColor) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            draw(in: rect, color: color)
            return true
        }
    }

    static func statusItemImage(color: NSColor) -> NSImage {
        let size: CGFloat = 18
        return NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            StatusPalette.surface.setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: 1.5, dy: 1.5), xRadius: 4, yRadius: 4).fill()
            color.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 5.5, dy: 5.5)).fill()
            return true
        }
    }

    /// 生成 macOS .icns（供打包脚本调用）。
    static func exportIcns(to url: URL) -> Int32 {
        let color = StatusPalette.good
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("net-monitor-iconset-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
            let iconset = temporaryDirectory.appendingPathComponent("net-monitor.iconset", isDirectory: true)
            try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
            for entry in iconEntries {
                let pixels = entry.base * entry.scale
                guard let image = pngData(pixels: pixels, color: color) else {
                    FileHandle.standardError.write(Data("图标渲染失败: \(pixels)px\n".utf8))
                    return 1
                }
                let suffix = entry.scale == 2 ? "@2x" : ""
                try image.write(to: iconset.appendingPathComponent("icon_\(entry.base)x\(entry.base)\(suffix).png"))
            }
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
            process.arguments = ["-c", "icns", iconset.path, "-o", url.path]
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0 ? 0 : 1
        } catch {
            FileHandle.standardError.write(Data("生成 icns 失败: \(error.localizedDescription)\n".utf8))
            return 1
        }
    }

    private static func draw(in rect: NSRect, color: NSColor) {
        let scale = rect.width / 64
        StatusPalette.surface.setFill()
        NSBezierPath(roundedRect: rect, xRadius: 16 * scale, yRadius: 16 * scale).fill()
        color.setFill()
        NSBezierPath(ovalIn: NSRect(
            x: rect.minX + 16 * scale,
            y: rect.minY + 16 * scale,
            width: 32 * scale,
            height: 32 * scale
        )).fill()
    }

    private static func pngData(pixels: Int, color: NSColor) -> Data? {
        guard let representation = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixels,
            pixelsHigh: pixels,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: representation)
        draw(in: NSRect(x: 0, y: 0, width: CGFloat(pixels), height: CGFloat(pixels)), color: color)
        NSGraphicsContext.restoreGraphicsState()
        return representation.representation(using: .png, properties: [:])
    }
}
