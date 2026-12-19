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

// The icon: a dark rounded square (the macOS grid: an 824 body in 1024), a rising green line with its area,
// a dashed line at the start price, and a thin bar at the top for the menu bar.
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
    // The menu bar strip.
    c.setFillColor(NSColor.white.withAlphaComponent(0.07).cgColor)
    c.fill(CGRect(x: body.minX, y: body.maxY - 120 * s, width: body.width, height: 120 * s))
    c.setFillColor(green.cgColor)
    c.fill(CGRect(x: body.minX + 96 * s, y: body.maxY - 72 * s, width: 150 * s, height: 26 * s).insetBy(dx: 0, dy: 0))
    c.setFillColor(NSColor.white.withAlphaComponent(0.35).cgColor)
    c.fill(CGRect(x: body.minX + 270 * s, y: body.maxY - 72 * s, width: 90 * s, height: 26 * s))
    // The chart.
    let ys: [CGFloat] = [0.30, 0.24, 0.38, 0.33, 0.47, 0.42, 0.58, 0.52, 0.70, 0.66, 0.82]
    let left = body.minX - 20 * s, right = body.maxX + 20 * s, bottom = body.minY + 120 * s, top = body.maxY - 200 * s
    let pts = ys.enumerated().map { CGPoint(x: left + (right - left) * CGFloat($0.offset) / CGFloat(ys.count - 1), y: bottom + (top - bottom) * $0.element) }
    let line = CGMutablePath(); line.addLines(between: pts)
    let area = line.mutableCopy()!; area.addLine(to: CGPoint(x: right, y: body.minY)); area.addLine(to: CGPoint(x: left, y: body.minY)); area.closeSubpath()
    c.saveGState(); c.addPath(area); c.clip()
    let fill = CGGradient(colorsSpace: nil, colors: [green.withAlphaComponent(0.55).cgColor, green.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1])!
    c.drawLinearGradient(fill, start: CGPoint(x: 0, y: top), end: CGPoint(x: 0, y: body.minY), options: [])
    c.restoreGState()
    c.setStrokeColor(NSColor.white.withAlphaComponent(0.35).cgColor); c.setLineWidth(8 * s); c.setLineDash(phase: 0, lengths: [22 * s, 18 * s])
    c.move(to: CGPoint(x: left, y: pts[0].y)); c.addLine(to: CGPoint(x: right, y: pts[0].y)); c.strokePath()
    c.setLineDash(phase: 0, lengths: [])
    c.setStrokeColor(green.cgColor); c.setLineWidth(34 * s); c.setLineJoin(.round); c.setLineCap(.round)
    c.addPath(line); c.strokePath()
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
        text("Drag stockbar to Applications", 72, 17, NSColor(white: 0.12, alpha: 1), .semibold)
        text("Then open it from Applications. The first time, macOS asks: use Privacy & Security → Open Anyway.", 44, 11.5, NSColor(white: 0.40, alpha: 1), .regular)
    }
}
