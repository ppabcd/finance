// Draws the app icon (a bank card on a green tile) and writes Resources/AppIcon.icns, docs/icon.png
// and the iPhone app's ios/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png.
// Usage: swift tools/make_icons.swift        (run from the repository root; needs iconutil)
import AppKit

/// The design is drawn on Apple's 1024 px icon grid: an 824 px tile with a 100 px margin.
enum IconArtwork {
    static let grid: CGFloat = 1024
    static let tile = CGRect(x: 100, y: 100, width: 824, height: 824)

    static let green = color(0x34D399)
    static let deeperGreen = color(0x059669)
    static let ink = color(0x1C1917)
    static let raisedInk = color(0x2E2A27)
    static let gold = color(0xFDE047)

    static func draw(pixels: Int) -> NSBitmapImageRep {
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        )!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let scale = CGFloat(pixels) / grid
        let transform = NSAffineTransform()
        transform.scale(by: scale)
        transform.concat()
        drawTile(shadowScale: scale)
        drawCard(shadowScale: scale)
        NSGraphicsContext.restoreGraphicsState()
        return bitmap
    }

    /// The iPhone icon: the tile fills the whole square (iOS rounds the corners itself) and has no
    /// alpha channel, as the App Store asks.
    static func drawFullBleed(pixels: Int) -> CGImage {
        let context = CGContext(
            data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        let scale = CGFloat(pixels) / tile.width
        let transform = NSAffineTransform()
        transform.scale(by: scale)
        transform.translateX(by: -tile.minX, yBy: -tile.minY)
        transform.concat()
        NSGradient(starting: green, ending: deeperGreen)?.draw(in: tile, angle: -90)
        drawCard(shadowScale: scale)
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()!
    }

    private static func drawTile(shadowScale: CGFloat) {
        let outline = NSBezierPath(roundedRect: tile, xRadius: 185, yRadius: 185)
        withShadow(blur: 28 * shadowScale, drop: 12 * shadowScale, opacity: 0.3) {
            deeperGreen.setFill()
            outline.fill()
        }
        NSGradient(starting: green, ending: deeperGreen)?.draw(in: outline, angle: -90)
    }

    private static func drawCard(shadowScale: CGFloat) {
        let card = CGRect(x: 200, y: 290, width: 624, height: 420)
        let outline = NSBezierPath(roundedRect: card, xRadius: 64, yRadius: 64)
        withShadow(blur: 30 * shadowScale, drop: 14 * shadowScale, opacity: 0.25) {
            ink.setFill()
            outline.fill()
        }
        NSGradient(starting: raisedInk, ending: ink)?.draw(in: outline, angle: -90)
        NSColor.white.withAlphaComponent(0.85).setFill()
        NSBezierPath(rect: CGRect(x: card.minX, y: card.maxY - 140, width: card.width, height: 70)).fill()
        gold.setFill()
        NSBezierPath(roundedRect: CGRect(x: card.minX + 70, y: card.minY + 150, width: 120, height: 90), xRadius: 18, yRadius: 18).fill()
        NSColor.white.withAlphaComponent(0.55).setFill()
        NSBezierPath(roundedRect: CGRect(x: card.minX + 70, y: card.minY + 70, width: 300, height: 34), xRadius: 17, yRadius: 17).fill()
    }

    private static func withShadow(blur: CGFloat, drop: CGFloat, opacity: CGFloat, draw: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(opacity)
        shadow.shadowBlurRadius = blur
        shadow.shadowOffset = NSSize(width: 0, height: -drop)
        shadow.set()
        draw()
        NSGraphicsContext.restoreGraphicsState()
    }

    private static func color(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

func writePNG(_ bitmap: NSBitmapImageRep, to path: String) throws {
    try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

let iconset = NSTemporaryDirectory() + "AppIcon.iconset"
try? FileManager.default.removeItem(atPath: iconset)
try FileManager.default.createDirectory(atPath: iconset, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    try writePNG(IconArtwork.draw(pixels: points), to: "\(iconset)/icon_\(points)x\(points).png")
    try writePNG(IconArtwork.draw(pixels: points * 2), to: "\(iconset)/icon_\(points)x\(points)@2x.png")
}
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset, "-o", "Resources/AppIcon.icns"]
try iconutil.run()
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else { fatalError("iconutil failed") }

try FileManager.default.createDirectory(atPath: "docs", withIntermediateDirectories: true)
try writePNG(IconArtwork.draw(pixels: 512), to: "docs/icon.png")

let iPhoneIcon = "ios/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
let iPhoneBitmap = NSBitmapImageRep(cgImage: IconArtwork.drawFullBleed(pixels: 1024))
try writePNG(iPhoneBitmap, to: iPhoneIcon)
print("Wrote Resources/AppIcon.icns, docs/icon.png and \(iPhoneIcon)")
exit(0)
