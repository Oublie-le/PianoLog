// macOS 14+. From the project folder, run:
// swift Tools/MakeIcon.swift /path/to/a/scratch/folder
import AppKit
import ImageIO

private let space = CGColorSpace(name: CGColorSpace.sRGB)!

private func rgb(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    func component(_ shift: Int) -> CGFloat { CGFloat((hex >> shift) & 255) / 255 }
    return CGColor(colorSpace: space, components: [component(16), component(8), component(0), alpha])!
}

private func gradient(_ g: CGContext, _ path: CGPath, _ colors: [CGColor],
                      from: CGPoint, to: CGPoint) {
    g.saveGState()
    g.addPath(path)
    g.clip()
    let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!
    g.drawLinearGradient(gradient, start: from, end: to,
                         options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    g.restoreGState()
}

// Build a 1024-unit template using the same smooth corner in four rotations.
private func plate() -> CGPath {
    let path = CGMutablePath()
    path.move(to: CGPoint(x: 512, y: 100))
    for i in 0..<4 {
        let theta = CGFloat(i) * .pi / 2
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: 512 + cos(theta) * (x - 512) - sin(theta) * (y - 512),
                    y: 512 + sin(theta) * (x - 512) + cos(theta) * (y - 512))
        }
        path.addLine(to: p(628, 100))
        path.addCurve(to: p(871, 153), control1: p(746, 100), control2: p(818, 100))
        path.addCurve(to: p(924, 396), control1: p(924, 206), control2: p(924, 278))
        path.addLine(to: p(924, 512))
    }
    path.closeSubpath()
    return path
}

// F G A B. Each key ends a little higher, with black keys in negative space.
private func keys(gap: CGFloat) -> CGPath {
    let naturals = CGMutablePath()
    let sharps = CGMutablePath()
    let pitch = (576 + gap) / 4
    for i in 0..<4 {
        let x = 232 + CGFloat(i) * pitch
        let key = CGRect(x: x, y: 292, width: pitch - gap, height: 504 - 54 * CGFloat(i))
        naturals.addRoundedRect(in: key, cornerWidth: 22, cornerHeight: 22)
        if i > 0 {
            let notch = CGRect(x: x - gap / 2 - 42, y: 260, width: 84, height: 257)
            sharps.addRoundedRect(in: notch, cornerWidth: 18, cornerHeight: 18)
        }
    }
    let silhouette = naturals.subtracting(sharps)
    return silhouette.union(silhouette.copy(strokingWithWidth: 6, lineCap: .round,
                                           lineJoin: .round, miterLimit: 1))
}

private func render(size: Int, mark: Bool) -> CGImage {
    let g = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(size) / (mark ? 848 : 1024)
    g.translateBy(x: 0, y: CGFloat(size))
    g.scaleBy(x: scale, y: -scale)
    if mark { g.translateBy(x: -88, y: -88) }

    let shape = plate()
    if !mark {
        g.saveGState()
        g.setShadow(offset: CGSize(width: 0, height: -12 * scale),
                    blur: 25 * scale, color: rgb(0x070608, 0.28))
        g.addPath(shape)
        g.setFillColor(rgb(0x121317))
        g.fillPath()
        g.restoreGState()
    }
    gradient(g, shape, [rgb(0x4E4D50), rgb(0x242528), rgb(0x121315)],
             from: CGPoint(x: 385, y: 80), to: CGPoint(x: 640, y: 930))
    let rim = shape.copy(strokingWithWidth: mark ? 10 : 5, lineCap: .round, lineJoin: .round, miterLimit: 1)
    gradient(g, rim, [rgb(0xEBE8E6, 0.30), rgb(0xFDFBFF, 0.12), rgb(0xFFFFEE, 0.10)],
             from: CGPoint(x: 512, y: 100), to: CGPoint(x: 512, y: 924))

    let gold = keys(gap: mark ? 30 : size <= 32 ? 34 : 23)
    g.saveGState()
    g.setShadow(offset: CGSize(width: 0, height: -8 * scale),
                blur: 16 * scale, color: rgb(0x0B0B0E, 0.35))
    g.addPath(gold)
    g.setFillColor(rgb(0x926536))
    g.fillPath()
    g.restoreGState()
    gradient(g, gold, [rgb(0xFFE3AA), rgb(0xF7C477), rgb(0xEFAA54)],
             from: CGPoint(x: 240, y: 280), to: CGPoint(x: 680, y: 730))
    g.addPath(gold)
    g.clip()
    let edge = gold.copy(strokingWithWidth: 6, lineCap: .round, lineJoin: .round, miterLimit: 1)
    gradient(g, edge, [rgb(0xFFFFFF, 0.40), rgb(0xFFF4E0, 0.02), rgb(0xA26818, 0.18)],
             from: CGPoint(x: 512, y: 290), to: CGPoint(x: 512, y: 744))
    return g.makeImage()!
}

private func writePNG(_ image: CGImage, _ url: URL) throws {
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)
    else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
}

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let resources = root.appendingPathComponent("Resources")
let scratch = CommandLine.arguments.dropFirst().first.map { URL(fileURLWithPath: $0) }
    ?? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
let iconset = scratch.appendingPathComponent("AppIcon.iconset")
for folder in [resources, iconset] {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
}
try writePNG(render(size: 128, mark: true), resources.appendingPathComponent("Mark.png"))
for size in [16, 32, 128, 256, 512] {
    for factor in [1, 2] {
        let name = "icon_\(size)x\(size)" + (factor == 2 ? "@2x" : "") + ".png"
        try writePNG(render(size: size * factor, mark: false), iconset.appendingPathComponent(name))
    }
}
let icns = resources.appendingPathComponent("AppIcon.icns")
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", "-o", icns.path, iconset.path]
try task.run()
task.waitUntilExit()
if task.terminationStatus != 0 { exit(task.terminationStatus) }
