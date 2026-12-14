// swift Config/MakeAppIcon.swift MyBusinessTools/Assets.xcassets/AppIcon.appiconset/AppIcon.png
import AppKit
let S: CGFloat = 1024
let ctx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
func c(_ h: UInt32, _ a: CGFloat = 1) -> CGColor { CGColor(red: CGFloat(h >> 16 & 0xFF)/255, green: CGFloat(h >> 8 & 0xFF)/255, blue: CGFloat(h & 0xFF)/255, alpha: a) }
let space = CGColorSpaceCreateDeviceRGB()

// Background: deep navy to blue
let bg = CGGradient(colorsSpace: space, colors: [c(0x0A1E46), c(0x14408F), c(0x2F7BF5)] as CFArray, locations: [0, 0.55, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: S), end: CGPoint(x: S, y: 0), options: [])
let glow = CGGradient(colorsSpace: space, colors: [c(0x8FC3FF, 0.35), c(0x8FC3FF, 0)] as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 470, y: 560), startRadius: 0, endCenter: CGPoint(x: 470, y: 560), endRadius: 520, options: [])

// Scanner corner brackets
ctx.setStrokeColor(c(0x9FE1FF)); ctx.setLineWidth(30); ctx.setLineCap(.round); ctx.setLineJoin(.round)
let (l, r, b, t, k): (CGFloat, CGFloat, CGFloat, CGFloat, CGFloat) = (170, 770, 150, 880, 110)
for (x, y, dx, dy) in [(l, t, 1.0, -1.0), (r, t, -1.0, -1.0), (l, b, 1.0, 1.0)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
    ctx.beginPath()
    ctx.move(to: CGPoint(x: x, y: y + dy * k)); ctx.addLine(to: CGPoint(x: x, y: y)); ctx.addLine(to: CGPoint(x: x + dx * k, y: y))
    ctx.strokePath()
}

// Page with folded corner and a soft shadow
let page = CGRect(x: 265, y: 230, width: 410, height: 560)
let fold: CGFloat = 110
func pagePath() -> CGPath {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: page.minX + 24, y: page.minY))
    p.addLine(to: CGPoint(x: page.maxX - 24, y: page.minY))
    p.addQuadCurve(to: CGPoint(x: page.maxX, y: page.minY + 24), control: CGPoint(x: page.maxX, y: page.minY))
    p.addLine(to: CGPoint(x: page.maxX, y: page.maxY - fold))
    p.addLine(to: CGPoint(x: page.maxX - fold, y: page.maxY))
    p.addLine(to: CGPoint(x: page.minX + 24, y: page.maxY))
    p.addQuadCurve(to: CGPoint(x: page.minX, y: page.maxY - 24), control: CGPoint(x: page.minX, y: page.maxY))
    p.addLine(to: CGPoint(x: page.minX, y: page.minY + 24))
    p.addQuadCurve(to: CGPoint(x: page.minX + 24, y: page.minY), control: CGPoint(x: page.minX, y: page.minY))
    p.closeSubpath()
    return p
}
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 40, color: c(0x000000, 0.35))
ctx.addPath(pagePath()); ctx.setFillColor(c(0xFFFFFF)); ctx.fillPath()
ctx.restoreGState()
// Fold
ctx.beginPath()
ctx.move(to: CGPoint(x: page.maxX, y: page.maxY - fold))
ctx.addLine(to: CGPoint(x: page.maxX - fold, y: page.maxY - fold))
ctx.addLine(to: CGPoint(x: page.maxX - fold, y: page.maxY))
ctx.closePath(); ctx.setFillColor(c(0xC9DBF5)); ctx.fillPath()
// Text lines
ctx.setFillColor(c(0x2F7BF5))
ctx.addPath(CGPath(roundedRect: CGRect(x: page.minX + 50, y: page.maxY - 95, width: 170, height: 34), cornerWidth: 17, cornerHeight: 17, transform: nil)); ctx.fillPath()
ctx.setFillColor(c(0xB7C7DE))
for (i, w) in [300, 300, 250, 300, 190].enumerated() {
    let y = page.maxY - 175 - CGFloat(i) * 62
    ctx.addPath(CGPath(roundedRect: CGRect(x: page.minX + 50, y: y, width: CGFloat(w), height: 26), cornerWidth: 13, cornerHeight: 13, transform: nil)); ctx.fillPath()
}

// Chat bubble, bottom right
let bubble = CGRect(x: 560, y: 150, width: 320, height: 240)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 30, color: c(0x000000, 0.35))
let bp = CGMutablePath()
bp.addRoundedRect(in: bubble, cornerWidth: 90, cornerHeight: 90)
bp.move(to: CGPoint(x: bubble.maxX - 110, y: bubble.minY + 30))
bp.addLine(to: CGPoint(x: bubble.maxX - 10, y: bubble.minY - 60))
bp.addLine(to: CGPoint(x: bubble.maxX - 40, y: bubble.minY + 60))
bp.closeSubpath()
ctx.addPath(bp); ctx.setFillColor(c(0x19C5A8)); ctx.fillPath()
ctx.restoreGState()
ctx.setFillColor(c(0xFFFFFF))
for i in 0..<3 {
    let x = bubble.midX - 80 + CGFloat(i) * 80
    ctx.fillEllipse(in: CGRect(x: x - 24, y: bubble.midY - 24, width: 48, height: 48))
}

let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
