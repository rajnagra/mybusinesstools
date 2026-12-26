// swift Config/MakeAppIcon.swift briefcase MyBusinessTools/Assets.xcassets/AppIcon.appiconset/AppIcon.png
// Other designs: folder, receipt, tiles
import AppKit
let S: CGFloat = 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
func c(_ h: UInt32, _ a: CGFloat = 1) -> CGColor { CGColor(colorSpace: space, components: [CGFloat(h >> 16 & 0xFF)/255, CGFloat(h >> 8 & 0xFF)/255, CGFloat(h & 0xFF)/255, a])! }
func rr(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> CGPath { CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil) }
func gradient(_ a: UInt32, _ b: UInt32, in p: CGPath) {
    let r = p.boundingBox
    ctx.saveGState(); ctx.addPath(p); ctx.clip()
    ctx.drawLinearGradient(CGGradient(colorsSpace: space, colors: [c(a), c(b)] as CFArray, locations: [0, 1])!, start: CGPoint(x: r.midX, y: r.maxY), end: CGPoint(x: r.midX, y: r.minY), options: [])
    ctx.restoreGState()
}
func shadow(_ blur: CGFloat = 40, _ dy: CGFloat = -16, _ a: CGFloat = 0.3, _ draw: () -> Void) {
    ctx.saveGState(); ctx.setShadow(offset: CGSize(width: 0, height: dy), blur: blur, color: c(0x03102E, a)); ctx.beginTransparencyLayer(auxiliaryInfo: nil); draw(); ctx.endTransparencyLayer(); ctx.restoreGState()
}
func fill(_ p: CGPath, _ h: UInt32) { ctx.addPath(p); ctx.setFillColor(c(h)); ctx.fillPath() }
func line(_ pts: [CGPoint], _ w: CGFloat, _ h: UInt32) {
    ctx.beginPath(); ctx.addLines(between: pts); ctx.setLineCap(.round); ctx.setLineJoin(.round); ctx.setLineWidth(w); ctx.setStrokeColor(c(h)); ctx.strokePath()
}
func check(_ x: CGFloat, _ y: CGFloat, _ s: CGFloat, _ w: CGFloat, _ h: UInt32) { line([CGPoint(x: x - s, y: y), CGPoint(x: x - s * 0.25, y: y - s * 0.72), CGPoint(x: x + s, y: y + s * 0.72)], w, h) }
func receipt(_ r: CGRect, teeth: Int, depth: CGFloat, radius: CGFloat) -> CGPath {
    let p = CGMutablePath(); let w = r.width / CGFloat(teeth)
    p.move(to: CGPoint(x: r.minX, y: r.minY + depth))
    p.addLine(to: CGPoint(x: r.minX, y: r.maxY - radius)); p.addQuadCurve(to: CGPoint(x: r.minX + radius, y: r.maxY), control: CGPoint(x: r.minX, y: r.maxY))
    p.addLine(to: CGPoint(x: r.maxX - radius, y: r.maxY)); p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.maxY - radius), control: CGPoint(x: r.maxX, y: r.maxY))
    p.addLine(to: CGPoint(x: r.maxX, y: r.minY + depth))
    for i in 0..<teeth { let x = r.maxX - CGFloat(i) * w; p.addLine(to: CGPoint(x: x - w / 2, y: r.minY)); p.addLine(to: CGPoint(x: x - w, y: r.minY + depth)) }
    p.closeSubpath(); return p
}
func pin(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ h: UInt32, hole: UInt32) {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: x, y: y - r * 1.9))
    p.addCurve(to: CGPoint(x: x - r, y: y), control1: CGPoint(x: x - r * 0.3, y: y - r * 1.3), control2: CGPoint(x: x - r, y: y - r * 0.7))
    p.addArc(center: CGPoint(x: x, y: y), radius: r, startAngle: .pi, endAngle: 0, clockwise: true)
    p.addCurve(to: CGPoint(x: x, y: y - r * 1.9), control1: CGPoint(x: x + r, y: y - r * 0.7), control2: CGPoint(x: x + r * 0.3, y: y - r * 1.3))
    p.closeSubpath(); fill(p, h); fill(CGPath(ellipseIn: CGRect(x: x - r * 0.4, y: y - r * 0.4, width: r * 0.8, height: r * 0.8), transform: nil), hole)
}
func dollar(_ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ h: UInt32) {
    // Drawn as an outline from the system's rounded typeface.
    let f = NSFont(descriptor: NSFont.systemFont(ofSize: size, weight: .bold).fontDescriptor.withDesign(.rounded)!, size: size)!
    var ch: UniChar = 36, g: CGGlyph = 0; CTFontGetGlyphsForCharacters(f, &ch, &g, 1)
    let p = CTFontCreatePathForGlyph(f, g, nil)!, b = p.boundingBox; var t = CGAffineTransform(translationX: x - b.midX, y: y - b.midY)
    fill(p.copy(using: &t)!, h)
}
let full = CGPath(rect: CGRect(x: 0, y: 0, width: S, height: S), transform: nil)

switch CommandLine.arguments[1] {
case "briefcase":
    gradient(0x4C9BFF, 0x1550CF, in: full)
    shadow {
        ctx.addPath(rr(372, 640, 280, 170, 62)); ctx.setLineWidth(62); ctx.setStrokeColor(c(0xFFFFFF)); ctx.strokePath()
        fill(rr(162, 226, 700, 490, 92), 0xFFFFFF)
    }
    // Lower half, a shade darker, under a curved flap
    ctx.saveGState(); ctx.addPath(rr(162, 226, 700, 490, 92)); ctx.clip()
    let low = CGMutablePath(); low.move(to: CGPoint(x: 162, y: 500)); low.addQuadCurve(to: CGPoint(x: 862, y: 500), control: CGPoint(x: 512, y: 380)); low.addLine(to: CGPoint(x: 862, y: 200)); low.addLine(to: CGPoint(x: 162, y: 200)); low.closeSubpath()
    fill(low, 0xD3E4FF); ctx.restoreGState()
    shadow(24, -8, 0.25) { fill(CGPath(ellipseIn: CGRect(x: 392, y: 322, width: 240, height: 240), transform: nil), 0xFFB31A) }
    check(512, 442, 58, 34, 0xFFFFFF)
case "folder":
    gradient(0x4C9BFF, 0x1550CF, in: full)
    // Mileage map, meeting note and receipt standing in a case
    func paper(_ x: CGFloat, _ y: CGFloat, _ deg: CGFloat, _ draw: () -> Void) { ctx.saveGState(); ctx.translateBy(x: x, y: y); ctx.rotate(by: deg * .pi / 180); shadow(26, -6, 0.25) { draw() }; ctx.restoreGState() }
    paper(312, 560, 13) { fill(rr(-135, -260, 270, 520, 34), 0x22C3A0); pin(-8, 160, 58, 0xFFFFFF, hole: 0x22C3A0) }
    paper(712, 560, -13) { fill(rr(-135, -260, 270, 520, 34), 0xFFB31A); line([CGPoint(x: 5, y: 185), CGPoint(x: 88, y: 185)], 28, 0xFFFFFF); line([CGPoint(x: 5, y: 120), CGPoint(x: 88, y: 120)], 28, 0xFFFFFF) }
    paper(512, 600, 0) { fill(rr(-160, -290, 320, 580, 36), 0xFFFFFF); dollar(0, 145, 210, 0x1F66E5) }
    shadow(36, 10, 0.3) { fill(rr(142, 176, 740, 400, 84), 0x0B2F80) }
    gradient(0x16479F, 0x0A2866, in: rr(142, 176, 740, 400, 84))
    fill(rr(422, 340, 180, 76, 38), 0xFFFFFF)
case "receipt":
    gradient(0x4C9BFF, 0x1550CF, in: full)
    shadow { fill(receipt(CGRect(x: 262, y: 160, width: 500, height: 720), teeth: 5, depth: 62, radius: 56), 0xFFFFFF) }
    dollar(512, 690, 260, 0x1F66E5)
    line([CGPoint(x: 362, y: 478), CGPoint(x: 662, y: 478)], 40, 0xC3D3EC); line([CGPoint(x: 362, y: 382), CGPoint(x: 540, y: 382)], 40, 0xC3D3EC)
    shadow(28, -10, 0.3) { fill(CGPath(ellipseIn: CGRect(x: 606, y: 146, width: 270, height: 270), transform: nil), 0x14B88F) }
    check(741, 281, 66, 38, 0xFFFFFF)
case "tiles":
    gradient(0x14346F, 0x081B42, in: full)
    let t: CGFloat = 340, g: CGFloat = 44, o = (S - 2 * t - g) / 2, q = o + t + g
    func tile(_ x: CGFloat, _ y: CGFloat, _ a: UInt32, _ b: UInt32) { let p = rr(x, y, t, t, 84); shadow(24, -8, 0.3) { fill(p, b) }; gradient(a, b, in: p) }
    let h = t / 2
    tile(o, q, 0x5AA5FF, 0x2269EE); fill(receipt(CGRect(x: o + 92, y: q + 62, width: 156, height: 216), teeth: 3, depth: 32, radius: 20), 0xFFFFFF)
    line([CGPoint(x: o + 135, y: q + 226), CGPoint(x: o + 205, y: q + 226)], 20, 0x2269EE); line([CGPoint(x: o + 135, y: q + 172), CGPoint(x: o + 205, y: q + 172)], 20, 0x2269EE)
    tile(q, q, 0x35D9B2, 0x10AB85); pin(q + h, q + h + 40, 78, 0xFFFFFF, hole: 0x1CBD95)
    tile(o, o, 0xFFC94D, 0xF79A0B); dollar(o + h, o + h, 270, 0xFFFFFF)
    tile(q, o, 0xA68BFF, 0x7450EC)
    for (i, k) in ([60, 130, 200, 110, 70] as [CGFloat]).enumerated() { let x = q + h + CGFloat(i - 2) * 48; line([CGPoint(x: x, y: o + h - k / 2 + 12), CGPoint(x: x, y: o + h + k / 2 - 12)], 26, 0xFFFFFF) }
default: fatalError("unknown icon")
}
try! NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
