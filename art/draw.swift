// Draws the app icon and the dmg background: swift art/draw.swift <out folder>
// Writes icon-1024.png, dmg.png (660x400) and dmg@2x.png. The Makefile turns them into AppIcon.icns and the dmg.
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
let green = NSColor(red: 0.0, green: 0.80, blue: 0.47, alpha: 1)

func png(_ w: Int, _ h: Int, _ name: String, _ draw: (CGContext) -> Void) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    draw(NSGraphicsContext.current!.cgContext)
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name))
}

// The icon: a dark rounded square (the macOS grid: an 824 body in 1024) with the mark: a bar cut in two by a
// price line. The points are those of the logo on its 256 grid (y down), so the icon and the logo files agree.
func icon(_ c: CGContext, _ s: CGFloat) {
    let body = CGRect(x: 100, y: 100, width: 824, height: 824).applying(CGAffineTransform(scaleX: s, y: s))
    let r = 185 * s
    let shape = CGPath(roundedRect: body, cornerWidth: r, cornerHeight: r, transform: nil)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -10 * s), blur: 24 * s, color: NSColor.black.withAlphaComponent(0.45).cgColor)
    c.addPath(shape); c.setFillColor(NSColor.black.cgColor); c.fillPath()
    c.restoreGState()
    c.saveGState()
    c.addPath(shape); c.clip()
    let bg = CGGradient(colorsSpace: nil, colors: [NSColor(red: 0.13, green: 0.15, blue: 0.18, alpha: 1).cgColor,
                                                    NSColor(red: 0.05, green: 0.06, blue: 0.07, alpha: 1).cgColor] as CFArray, locations: [0, 1])!
    c.drawLinearGradient(bg, start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.minY), options: [])
    let m = 2.7 * s  // the 208-wide mark at 562 of the 1024 canvas
    var t = CGAffineTransform(a: m, b: 0, c: 0, d: -m, tx: 166.4 * s, ty: 857.6 * s)
    func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
    let top = CGMutablePath()
    top.move(to: p(48, 64))
    top.addArc(tangent1End: p(232, 64), tangent2End: p(232, 92), radius: 24)
    // addLine, not addLines: addLines starts a new subpath, which cuts a sliver out of the shape.
    for q in [p(232, 92), p(168, 92), p(136, 124), p(112, 100), p(72, 140), p(24, 140)] { top.addLine(to: q) }
    top.addArc(tangent1End: p(24, 64), tangent2End: p(48, 64), radius: 24)
    top.closeSubpath()
    let low = CGMutablePath()
    low.addLines(between: [p(24, 164), p(72, 164), p(112, 124), p(136, 148), p(168, 116), p(232, 116)])
    low.addArc(tangent1End: p(232, 192), tangent2End: p(24, 192), radius: 24)
    low.addArc(tangent1End: p(24, 192), tangent2End: p(24, 164), radius: 24)
    low.closeSubpath()
    c.addPath(top.copy(using: &t)!); c.setFillColor(NSColor(red: 0.957, green: 0.965, blue: 0.969, alpha: 1).cgColor); c.fillPath()
    c.addPath(low.copy(using: &t)!); c.setFillColor(green.cgColor); c.fillPath()
    c.restoreGState()
}

png(1024, 1024, "icon-1024.png") { icon($0, 1) }

// The dmg window background: the app on the left, Applications on the right (icon centers 165 and 495, y 190),
// an arrow between them and one line of help. Light, because Finder draws the file names in black.
for (scale, name) in [(CGFloat(1), "dmg.png"), (CGFloat(2), "dmg@2x.png")] {
    png(Int(660 * scale), Int(400 * scale), name) { c in
        c.scaleBy(x: scale, y: scale)
        let bg = CGGradient(colorsSpace: nil, colors: [NSColor(white: 0.99, alpha: 1).cgColor, NSColor(white: 0.93, alpha: 1).cgColor] as CFArray, locations: [0, 1])!
        c.drawLinearGradient(bg, start: CGPoint(x: 0, y: 400), end: CGPoint(x: 0, y: 0), options: [])
        let deep = NSColor(red: 0.0, green: 0.62, blue: 0.36, alpha: 1)
        // The arrow, at window y 190 (this context counts from the bottom: 400 - 190 = 210).
        c.setStrokeColor(deep.cgColor); c.setLineWidth(5); c.setLineCap(.round); c.setLineJoin(.round)
        c.setLineDash(phase: 0, lengths: [10, 9])
        c.move(to: CGPoint(x: 262, y: 210)); c.addLine(to: CGPoint(x: 388, y: 210)); c.strokePath()
        c.setLineDash(phase: 0, lengths: [])
        c.move(to: CGPoint(x: 376, y: 226)); c.addLine(to: CGPoint(x: 398, y: 210)); c.addLine(to: CGPoint(x: 376, y: 194)); c.strokePath()
        let style = NSMutableParagraphStyle(); style.alignment = .center
        func text(_ s: String, _ y: CGFloat, _ size: CGFloat, _ color: NSColor, _ weight: NSFont.Weight) {
            NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: style])
                .draw(in: CGRect(x: 0, y: y, width: 660, height: size + 8))
        }
        text("Drag VeoStocks to Applications", 72, 17, NSColor(white: 0.12, alpha: 1), .semibold)
        text("Then open VeoStocks from Applications. It lives in the menu bar, not in the Dock.", 44, 11.5, NSColor(white: 0.40, alpha: 1), .regular)
    }
}
