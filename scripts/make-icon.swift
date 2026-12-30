// Zeichnet das App-Icon: swift scripts/make-icon.swift Resources/AppIcon.icns
import AppKit

func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}
func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> NSBezierPath {
    NSBezierPath(ovalIn: NSRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
}
func line(_ points: [(CGFloat, CGFloat)], _ width: CGFloat) -> NSBezierPath {
    let path = NSBezierPath()
    path.lineWidth = width
    path.lineCapStyle = .round
    path.lineJoinStyle = .round
    path.move(to: NSPoint(x: points[0].0, y: points[0].1))
    points.dropFirst().forEach { path.line(to: NSPoint(x: $0.0, y: $0.1)) }
    return path
}
func ear(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, lean: CGFloat) -> NSBezierPath {
    let path = NSBezierPath()
    let tip = NSPoint(x: x + lean, y: y + h)
    path.move(to: NSPoint(x: x - w / 2, y: y))
    path.curve(to: tip, controlPoint1: NSPoint(x: x - w * 0.8, y: y + h * 0.5), controlPoint2: NSPoint(x: tip.x - w * 0.4, y: tip.y - h * 0.1))
    path.curve(to: NSPoint(x: x + w / 2, y: y), controlPoint1: NSPoint(x: tip.x + w * 0.4, y: tip.y - h * 0.2), controlPoint2: NSPoint(x: x + w * 0.7, y: y + h * 0.4))
    path.close()
    return path
}

/// Zeichenfläche 1024 × 1024, Ursprung unten links.
func draw() {
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    NSGradient(starting: color(0x2B3A55), ending: color(0x10182A))!.draw(in: tile, angle: -90)
    tile.addClip()

    let wool = color(0xF6EAD7), shade = color(0xE3CFB2), dark = color(0x1B2438)
    shade.setFill(); shade.setStroke()
    ear(418, 690, 76, 176, lean: -14).fill()
    wool.setFill(); wool.setStroke()
    line([(400, 60), (412, 610)], 210).stroke()
    for (x, y) in [(302, 250), (296, 350), (300, 450), (312, 550), (340, 640)] as [(CGFloat, CGFloat)] { circle(x, y, 58).fill() }
    line([(440, 640), (620, 612)], 178).stroke()
    ear(496, 690, 80, 190, lean: 10).fill()
    color(0xD9A58C).setFill()
    ear(498, 712, 36, 132, lean: 9).fill()
    wool.setFill()
    for (x, y, r) in [(392, 716, 52), (450, 738, 50), (518, 728, 44)] as [(CGFloat, CGFloat, CGFloat)] { circle(x, y, r).fill() }
    shade.setStroke()
    line([(660, 590), (706, 584)], 128).stroke()
    dark.setFill(); dark.setStroke()
    circle(572, 652, 21).fill()
    circle(738, 612, 11).fill()
    line([(690, 556), (744, 560)], 11).stroke()
    NSColor.white.setFill()
    circle(579, 660, 7).fill()

    let pulse: [(CGFloat, CGFloat)] = [(60, 290), (330, 290), (385, 370), (450, 190), (520, 420), (580, 250), (615, 290), (964, 290)]
    dark.setStroke()
    line(pulse, 58).stroke()
    color(0x4ADE80).setStroke()
    line(pulse, 28).stroke()

    color(0x4ADE80, 0.25).setFill()
    circle(782, 782, 70).fill()
    color(0x4ADE80).setFill()
    circle(782, 782, 44).fill()
}

let output = URL(filePath: CommandLine.arguments[1])
let iconset = FileManager.default.temporaryDirectory.appending(path: "Lamawacht-\(UUID()).iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: iconset) }
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current!.cgContext.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
        draw()
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try rep.representation(using: .png, properties: [:])!.write(to: iconset.appending(path: name))
    }
}
let tool = try Process.run(URL(filePath: "/usr/bin/iconutil"), arguments: ["-c", "icns", iconset.path, "-o", output.path])
tool.waitUntilExit()
exit(tool.terminationStatus)
