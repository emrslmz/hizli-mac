// Uygulama simgesini cizer: swift ikon.swift <cikti.png>
import AppKit

let S: CGFloat = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
let ctx = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = ctx
let g = ctx.cgContext
func rgb(_ h: Int) -> CGColor { CGColor(red: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1) }
func mix(_ a: Int, _ b: Int, _ t: CGFloat) -> CGColor {
    let x = rgb(a).components!, y = rgb(b).components!
    return CGColor(red: x[0] + (y[0] - x[0]) * t, green: x[1] + (y[1] - x[1]) * t, blue: x[2] + (y[2] - x[2]) * t, alpha: 1)
}

// Zemin (macOS simge izgarasi: 824 px kare, yumusak golge)
let box = CGRect(x: 100, y: 100, width: 824, height: 824)
let shape = CGPath(roundedRect: box, cornerWidth: 186, cornerHeight: 186, transform: nil)
g.saveGState(); g.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: CGColor(gray: 0, alpha: 0.35))
g.addPath(shape); g.setFillColor(rgb(0x14213D)); g.fillPath(); g.restoreGState()
g.saveGState(); g.addPath(shape); g.clip()
g.drawLinearGradient(CGGradient(colorsSpace: nil, colors: [rgb(0x22386B), rgb(0x0C1428)] as CFArray, locations: [0, 1])!,
                     start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
g.restoreGState()

// Gosterge yayi: 210 dereceden -30 dereceye
let c = CGPoint(x: 512, y: 462), r: CGFloat = 268, a0: CGFloat = 210, a1: CGFloat = -30, needle: CGFloat = 32
func pt(_ d: CGFloat, _ rad: CGFloat) -> CGPoint { CGPoint(x: c.x + rad * cos(d * .pi / 180), y: c.y + rad * sin(d * .pi / 180)) }
g.setLineCap(.round); g.setLineWidth(74)
g.setStrokeColor(CGColor(gray: 1, alpha: 0.12))
g.addArc(center: c, radius: r, startAngle: a0 * .pi / 180, endAngle: a1 * .pi / 180, clockwise: true); g.strokePath()
var d = a0
while d > needle {
    g.setStrokeColor(mix(0x22D3EE, 0xA3E635, (a0 - d) / (a0 - needle)))
    g.addArc(center: c, radius: r, startAngle: d * .pi / 180, endAngle: max(d - 2, needle) * .pi / 180, clockwise: true); g.strokePath()
    d -= 1
}
// Ibre
let tip = pt(needle, 214), l = pt(needle + 90, 30), q = pt(needle - 90, 30)
g.setFillColor(CGColor(gray: 1, alpha: 1)); g.setStrokeColor(CGColor(gray: 1, alpha: 1)); g.setLineWidth(16); g.setLineJoin(.round)
g.beginPath(); g.move(to: l); g.addLine(to: tip); g.addLine(to: q); g.closePath(); g.drawPath(using: .fillStroke)
g.fillEllipse(in: CGRect(x: c.x - 56, y: c.y - 56, width: 112, height: 112))
g.setFillColor(rgb(0x14213D)); g.fillEllipse(in: CGRect(x: c.x - 22, y: c.y - 22, width: 44, height: 44))
ctx.flushGraphics()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
