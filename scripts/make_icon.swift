// Generates macOS/Resources/AppIcon.icns and the 1024px Resources/AppIcon.png, the full-bleed, opaque iOS app icon and the
// layers of the Android adaptive icon and the Android TV home screen banner for BonView.
//   swift scripts/make_icon.swift
// Everything is drawn with CoreGraphics paths (no SF Symbols / third-party artwork).
import AppKit
import CoreGraphics

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

/// `fullBleed`: iOS variant — the body fills the whole square without rounded corners or shadow (the
/// system applies the mask), and the image must be opaque for App Store Connect.
func drawIcon(_ ctx: CGContext, size: CGFloat, fullBleed: Bool = false) {
    let s = size / 1024
    ctx.scaleBy(x: s, y: s)
    // Flip to top-left origin for easier layout.
    ctx.translateBy(x: 0, y: 1024)
    ctx.scaleBy(x: 1, y: -1)
    if fullBleed {
        ctx.scaleBy(x: 1024 / 824, y: 1024 / 824)
        ctx.translateBy(x: -100, y: -100)
    }

    // macOS icon grid: 824×824 body with ~185 corner radius, centred, with a soft drop shadow.
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let radius: CGFloat = fullBleed ? 0 : 185
    let bodyPath = CGPath(roundedRect: body, cornerWidth: radius, cornerHeight: radius, transform: nil)
    ctx.saveGState()
    if !fullBleed {
        ctx.setShadow(offset: CGSize(width: 0, height: 12), blur: 28, color: rgb(0x000000, 0.35))
    }
    ctx.addPath(bodyPath)
    ctx.setFillColor(rgb(0x1B2366))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(bodyPath)
    ctx.clip()
    drawBackground(ctx)
    ctx.restoreGState()
    drawSet(ctx)
}

/// The gradient and light behind the TV set; reaches past the body to whatever the clip allows.
func drawBackground(_ ctx: CGContext) {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let bg = CGGradient(colorsSpace: space, colors: [rgb(0x4C6BFF), rgb(0x2A2F9E), rgb(0x151A4F)] as CFArray,
                        locations: [0, 0.55, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 300, y: 100), end: CGPoint(x: 724, y: 924), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    // Glossy top light.
    let gloss = CGGradient(colorsSpace: space, colors: [rgb(0xFFFFFF, 0.18), rgb(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(gloss, startCenter: CGPoint(x: 512, y: 120), startRadius: 0,
                           endCenter: CGPoint(x: 512, y: 120), endRadius: 620, options: [])
}

/// The TV set. `monochrome`: a flat white silhouette (Android's themed icons tint its alpha), with the
/// screen cut out. `shadowScale`: shadows are in pixels, whatever the context's scale.
func drawSet(_ ctx: CGContext, monochrome: Bool = false, shadowScale: CGFloat = 1) {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    // Antenna.
    ctx.setLineCap(.round)
    ctx.setStrokeColor(rgb(0xFFFFFF))
    ctx.setLineWidth(26)
    let hub = CGPoint(x: 512, y: 352)
    for tip in [CGPoint(x: 404, y: 214), CGPoint(x: 626, y: 196)] {
        ctx.move(to: hub)
        ctx.addLine(to: tip)
        ctx.strokePath()
        ctx.setFillColor(rgb(0xFFFFFF))
        ctx.fillEllipse(in: CGRect(x: tip.x - 24, y: tip.y - 24, width: 48, height: 48))
    }

    // Set body (white bezel) with shadow.
    let tv = CGRect(x: 214, y: 340, width: 596, height: 420)
    let tvPath = CGPath(roundedRect: tv, cornerWidth: 78, cornerHeight: 78, transform: nil)
    let screen = tv.insetBy(dx: 38, dy: 38)
    let screenPath = CGPath(roundedRect: screen, cornerWidth: 46, cornerHeight: 46, transform: nil)
    ctx.saveGState()
    if !monochrome { ctx.setShadow(offset: CGSize(width: 0, height: 18 * shadowScale), blur: 30 * shadowScale, color: rgb(0x000000, 0.35)) }
    ctx.addPath(tvPath)
    if monochrome { ctx.addPath(screenPath) }
    ctx.setFillColor(rgb(0xF4F6FF))
    ctx.fillPath(using: .evenOdd)
    ctx.restoreGState()

    // Screen.
    ctx.saveGState()
    ctx.addPath(screenPath)
    ctx.clip()
    if !monochrome {
        let scr = CGGradient(colorsSpace: space, colors: [rgb(0x0B1030), rgb(0x23307A)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(scr, start: CGPoint(x: screen.minX, y: screen.minY), end: CGPoint(x: screen.maxX, y: screen.maxY), options: [])
    }

    // Signal waves from the lower-left corner of the screen.
    let origin = CGPoint(x: screen.minX + 76, y: screen.maxY - 64)
    ctx.setLineWidth(30)
    for (i, r) in [CGFloat(78), 142, 206].enumerated() {
        ctx.setStrokeColor(rgb(0x7FE3FF, monochrome ? 1 : 1 - CGFloat(i) * 0.22))
        ctx.addArc(center: origin, radius: r, startAngle: -.pi / 2 + 0.12, endAngle: -0.12, clockwise: false)
        ctx.strokePath()
    }
    ctx.setFillColor(rgb(0x7FE3FF))
    ctx.fillEllipse(in: CGRect(x: origin.x - 30, y: origin.y - 30, width: 60, height: 60))

    // Play mark.
    let c = CGPoint(x: screen.maxX - 112, y: screen.midY + 4)
    let tri = CGMutablePath()
    tri.move(to: CGPoint(x: c.x - 46, y: c.y - 62))
    tri.addLine(to: CGPoint(x: c.x + 62, y: c.y))
    tri.addLine(to: CGPoint(x: c.x - 46, y: c.y + 62))
    tri.closeSubpath()
    ctx.addPath(tri)
    ctx.setLineJoin(.round)
    ctx.setLineWidth(22)
    ctx.setStrokeColor(rgb(0xFF8A3D))
    ctx.setFillColor(rgb(0xFF8A3D))
    ctx.drawPath(using: .fillStroke)
    ctx.restoreGState()

    // Stand.
    ctx.setFillColor(rgb(0xF4F6FF))
    let feet = CGMutablePath()
    feet.addRoundedRect(in: CGRect(x: 330, y: 754, width: 70, height: 52), cornerWidth: 18, cornerHeight: 18)
    feet.addRoundedRect(in: CGRect(x: 624, y: 754, width: 70, height: 52), cornerWidth: 18, cornerHeight: 18)
    ctx.addPath(feet)
    ctx.fillPath()
}

func png(_ size: Int, fullBleed: Bool = false) -> Data {
    let alpha: CGImageAlphaInfo = fullBleed ? .noneSkipLast : .premultipliedLast
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: alpha.rawValue)!
    drawIcon(ctx, size: CGFloat(size), fullBleed: fullBleed)
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    return rep.representation(using: .png, properties: [:])!
}

enum AndroidLayer: String, CaseIterable { case background, foreground, monochrome }

/// A layer of the Android adaptive icon: 108 dp square, of which the launcher's mask shows at most the
/// middle 72 dp and always the middle 66 dp circle.
func androidLayer(_ layer: AndroidLayer, size: Int) -> Data {
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: (layer == .background ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast).rawValue)!
    let dp = CGFloat(size) / 108
    // Top-left origin, centred.
    ctx.translateBy(x: CGFloat(size) / 2, y: CGFloat(size) / 2)
    ctx.scaleBy(x: 1, y: -1)
    if layer == .background {
        // The icon body (824 wide, centred on 512, 512) covers the 72 dp a mask can show.
        ctx.scaleBy(x: 72 * dp / 824, y: 72 * dp / 824)
        ctx.translateBy(x: -512, y: -512)
        drawBackground(ctx)
    } else {
        // The set with its antenna fits a circle of radius 360 around (512, 505): as large as the safe circle.
        ctx.scaleBy(x: 33 * dp / 360, y: 33 * dp / 360)
        ctx.translateBy(x: -512, y: -505)
        drawSet(ctx, monochrome: layer == .monochrome, shadowScale: 33 * dp / 360)
    }
    return NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
}

/// "BonView" in round strokes (no font, whose licence would come with the image). Baseline at y = 0,
/// capitals 100 high, y downwards. Returns the outline's width.
@discardableResult
func addWordmark(to path: CGMutablePath) -> CGFloat {
    let cap: CGFloat = 100, r: CGFloat = 33 // radius of the round lowercase letters
    let xh = 2 * r, gap: CGFloat = 27
    var x: CGFloat = 0
    func line(_ points: [(CGFloat, CGFloat)]) { path.addLines(between: points.map { CGPoint(x: x + $0.0, y: -$0.1) }) }
    // B: the lower bowl is the wider one.
    let mid: CGFloat = 53
    path.move(to: CGPoint(x: x, y: -mid))
    path.addLine(to: CGPoint(x: x + 30, y: -mid))
    path.addArc(center: CGPoint(x: x + 30, y: -(cap + mid) / 2), radius: (cap - mid) / 2, startAngle: .pi / 2, endAngle: -.pi / 2, clockwise: true)
    path.addLine(to: CGPoint(x: x, y: -cap))
    path.addLine(to: CGPoint(x: x, y: 0))
    path.addLine(to: CGPoint(x: x + 34, y: 0))
    path.addArc(center: CGPoint(x: x + 34, y: -mid / 2), radius: mid / 2, startAngle: .pi / 2, endAngle: -.pi / 2, clockwise: true)
    x += 34 + mid / 2 + gap
    // o
    path.addEllipse(in: CGRect(x: x, y: -xh, width: xh, height: xh))
    x += xh + gap
    // n
    line([(0, xh), (0, 0)])
    path.move(to: CGPoint(x: x, y: -(xh - 28)))
    path.addArc(center: CGPoint(x: x + 28, y: -(xh - 28)), radius: 28, startAngle: .pi, endAngle: 0, clockwise: false)
    path.addLine(to: CGPoint(x: x + 56, y: 0))
    x += 56 + gap - 6
    // V
    line([(0, cap), (40, 0), (80, cap)])
    x += 80 + gap - 2
    // i: the dot is a line of no length, round with the stroke's caps.
    line([(0, xh), (0, 0)])
    line([(0, cap), (0, cap - 0.01)])
    x += gap
    // e
    path.move(to: CGPoint(x: x, y: -r))
    path.addLine(to: CGPoint(x: x + xh, y: -r))
    path.addArc(center: CGPoint(x: x + r, y: -r), radius: r, startAngle: 0, endAngle: .pi * 0.24, clockwise: true)
    x += xh + gap - 4
    // w
    line([(0, xh), (22, 0), (44, xh), (66, 0), (88, xh)])
    return x + 88
}

/// Android TV's home screen banner, 16:9 with the name in it (320 × 180 at xhdpi).
func androidBanner(width: Int) -> Data {
    let height = width * 9 / 16, px = CGFloat(width) / 320
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.translateBy(x: 0, y: CGFloat(height))
    ctx.scaleBy(x: px, y: -px)
    ctx.saveGState()
    // The icon body's 824 units across the width; the top of its gradient at the top.
    ctx.scaleBy(x: 320.0 / 824, y: 320.0 / 824)
    ctx.translateBy(x: -100, y: -100)
    drawBackground(ctx)
    ctx.restoreGState()
    // The set (596 × 634 units with its antenna, centred on 512, 489) and the name, together centred.
    let name = CGMutablePath()
    let nameWidth = addWordmark(to: name)
    let setScale: CGFloat = 0.142, nameScale: CGFloat = 0.27, stroke: CGFloat = 17, space: CGFloat = 18
    let setWidth = 596 * setScale, total = setWidth + space + (nameWidth + stroke) * nameScale
    let left = (320 - total) / 2
    ctx.saveGState()
    ctx.translateBy(x: left + setWidth / 2, y: 90)
    ctx.scaleBy(x: setScale, y: setScale)
    ctx.translateBy(x: -512, y: -489)
    drawSet(ctx, shadowScale: setScale * px)
    ctx.restoreGState()
    ctx.translateBy(x: left + setWidth + space + stroke / 2 * nameScale, y: 90 + 50 * nameScale)
    ctx.scaleBy(x: nameScale, y: nameScale)
    ctx.addPath(name)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.setLineWidth(stroke)
    ctx.setStrokeColor(rgb(0xFFFFFF))
    ctx.strokePath()
    return NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
}

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try png(base).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try png(base * 2).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
let resources = root.appendingPathComponent("Resources")
try png(1024).write(to: resources.appendingPathComponent("AppIcon.png"))
try png(1024, fullBleed: true).write(to: root.appendingPathComponent("iOS/BonView/Assets.xcassets/AppIcon.appiconset/AppIcon.png"))
for (density, size) in [("mdpi", 108), ("hdpi", 162), ("xhdpi", 216), ("xxhdpi", 324), ("xxxhdpi", 432)] {
    let dir = root.appendingPathComponent("android/app/src/main/res/mipmap-\(density)")
    for layer in AndroidLayer.allCases {
        try androidLayer(layer, size: size).write(to: dir.appendingPathComponent("ic_launcher_\(layer.rawValue).png"))
    }
}
// 1080p TVs are xhdpi, 4K ones xxxhdpi.
for (density, width) in [("xhdpi", 320), ("xxxhdpi", 640)] {
    let dir = root.appendingPathComponent("android/app/src/main/res/drawable-\(density)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try androidBanner(width: width).write(to: dir.appendingPathComponent("tv_banner.png"))
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", root.appendingPathComponent("macOS/Resources/AppIcon.icns").path]
try p.run()
p.waitUntilExit()
print(p.terminationStatus == 0 ? "macOS/Resources/AppIcon.icns" : "iconutil failed")
