// Builds the icons from the square artwork: swift assets/icon.swift
// icon-art.png -> icon.png and HizliMac.icns (the app icon)
import AppKit

let dir = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "assets")
func load(_ name: String) -> CGImage { NSImage(contentsOf: dir.appendingPathComponent(name))!.cgImage(forProposedRect: nil, context: nil, hints: nil)! }
let art = load("icon-art.png")

// macOS icon grid: an 824 px rounded square on a 1024 px canvas, with a soft shadow
func icon(_ art: CGImage, _ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!, g = ctx.cgContext, k = CGFloat(px) / 1024
    g.interpolationQuality = .high
    g.scaleBy(x: k, y: k)
    let box = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: box, cornerWidth: 186, cornerHeight: 186, transform: nil)
    g.saveGState()
    g.setShadow(offset: CGSize(width: 0, height: -12 * k), blur: 28 * k, color: CGColor(gray: 0, alpha: 0.35))
    g.addPath(shape); g.setFillColor(CGColor(gray: 0.2, alpha: 1)); g.fillPath()
    g.restoreGState()
    g.addPath(shape); g.clip()
    g.draw(art, in: box)
    // A bright gradient border; half of the stroke falls outside the clip, so 34 shows as 17
    g.addPath(shape); g.setLineWidth(68); g.replacePathWithStrokedPath(); g.clip()
    let colors = [(0.10, 1.0, 0.70), (0.0, 0.75, 1.0), (0.70, 0.20, 1.0)].map { CGColor(srgbRed: $0.0, green: $0.1, blue: $0.2, alpha: 1) }
    g.drawLinearGradient(CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: nil)!,
                         start: CGPoint(x: box.minX, y: box.minY), end: CGPoint(x: box.maxX, y: box.maxY), options: [])
    ctx.flushGraphics()
    return rep.representation(using: .png, properties: [:])!
}

let set = FileManager.default.temporaryDirectory.appendingPathComponent("HizliMac-\(UUID().uuidString).iconset")
try! FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for pt in [16, 32, 128, 256, 512] {
    try! icon(art, pt).write(to: set.appendingPathComponent("icon_\(pt)x\(pt).png"))
    try! icon(art, pt * 2).write(to: set.appendingPathComponent("icon_\(pt)x\(pt)@2x.png"))
}
let p = try! Process.run(URL(fileURLWithPath: "/usr/bin/iconutil"),
                         arguments: ["-c", "icns", set.path, "-o", dir.appendingPathComponent("HizliMac.icns").path])
p.waitUntilExit()
try! icon(art, 512).write(to: dir.appendingPathComponent("icon.png"))
try! FileManager.default.removeItem(at: set)
exit(p.terminationStatus)
