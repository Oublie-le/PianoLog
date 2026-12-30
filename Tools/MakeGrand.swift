// A small, original grand-piano instrument badge, drawn without fonts or external artwork.
// swift Tools/MakeGrand.swift [optional preview folder]
import CoreGraphics
import ImageIO
import Foundation

private let space = CGColorSpace(name: CGColorSpace.sRGB)!
private typealias XY = (CGFloat, CGFloat)
private func p(_ xy: XY) -> CGPoint { CGPoint(x: xy.0, y: xy.1) }
private func rgb(_ v: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [CGFloat(v >> 16) / 255, CGFloat((v >> 8) & 255) / 255,
                                           CGFloat(v & 255) / 255, alpha])!
}

private func draw(size: Int) -> CGImage {
    let g = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(size)/256
    g.translateBy(x: 0, y: CGFloat(size))
    g.scaleBy(x: scale, y: -scale)
    g.setLineCap(.round)
    g.setLineJoin(.round)
    func path(_ coords: [XY]) -> CGMutablePath {
        let shape = CGMutablePath()
        shape.move(to: p(coords[0]))
        for point in coords.dropFirst() { shape.addLine(to: p(point)) }
        return shape
    }
    func fill(_ shape: CGPath, _ hex: Int, _ alpha: CGFloat = 1) {
        g.addPath(shape)
        g.setFillColor(rgb(hex,alpha))
        g.fillPath()
    }
    func line(_ shape: CGPath, _ hex: Int, _ width: CGFloat = 1, _ alpha: CGFloat = 1) {
        g.addPath(shape)
        g.setLineWidth(width)
        g.setStrokeColor(rgb(hex,alpha))
        g.strokePath()
    }
    func grad(_ shape: CGPath, _ colors: [Int], _ a: XY, _ b: XY, _ positions: [CGFloat]? = nil) {
        g.saveGState()
        g.addPath(shape)
        g.clip()
        let shade = CGGradient(colorsSpace:space,colors: colors.map{ rgb($0) } as CFArray,locations:positions)!
        g.drawLinearGradient(shade,start:p(a),end:p(b),options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
        g.restoreGState()
    }
    func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGPath {
        CGPath(ellipseIn:CGRect(x:x-w/2,y:y-h/2,width:w,height:h),transform:nil)
    }
    let brass = [0x765125,0xDCA957,0xFFF3B4,0xB4772A,0x6D4517]
    let ebony = [0x15161A,0x5F6064,0x151419,0x060509,0x292A2D]
    func leg(_ x: CGFloat, _ y: CGFloat, _ length: CGFloat, _ width: CGFloat) {
        let t = y + length
        fill(oval(x,t+6,width*1.2,4),0x0B0805,0.4)
        fill(oval(x,t+3,7,7),0x080608)
        grad(oval(x-1,t+4,4.5,5.2),brass,(x-3,t+2),(x+2,t+6))
        grad(path([(x-4,t-7),(x+4,t-7),(x+4,t+1),(x-4,t+1)]),brass,(x-4,t),(x+4,t))
        let left = x-width/2
        let right = x+width/2
        let column = path([(left,y),(right,y),(x+3,t-3),(x-3,t-3),(left,y)])
        grad(column,ebony,(left,y),(right,t-3))
        fill(path([(left,y),(x,y+1),(x-1,t-3),(x-3,t-3)]),0x030407,0.8)
        line(path([(x+0.5,y),(x,t-4)]),0xF4F2F4,0.7,0.37)
        line(path([(right,y),(x+3,t-4)]),0xCCCDD1,1.15,0.74)
        grad(path([(left-1,y-4),(right+1,y-4),(right+1,y+5),(left+2,y+7)]),ebony,(left,y),(right,y))
    }
    leg(222,112,58,15)
    leg(22,141,56,16)
    leg(147,182,61,20)
    // The lyre and three pedals.
    for x: CGFloat in [79,96] {
        line(path([(x,151),(x+1,199)]),0x08070A,5)
        line(path([(x+1,151),(x+2,199)]),0x65666A,1)
    }
    line(path([(98,194),(131,151)]),0x090A0D,3)
    for index in 0..<3 {
        let x = CGFloat(82+6*index)
        line(path([(x,153),(x,198)]),0xDAA95B,1.25)
    }
    grad(path([(75,189),(101,197),(101,205),(75,198)]),[0x585A61,0x111014,0x07060A],(83,191),(80,199))
    for index in 0..<3 {
        let x = CGFloat(80+7*index)
        let y = CGFloat(196+2*index)
        line(path([(x,y),(x-7,y+4)]),0x684B1B,4)
        line(path([(x,y-1),(x-7,y+3)]),0xF2C06B,3)
        line(path([(x-1,y-1),(x-7,y+2)]),0xFFF7B8,1)
    }
    // Curved case, stepped keybed and its mirror-like lacquer.
    let side = path([(144,164),(187,138)])
    side.addCurve(to:p((235,96)),control1:p((213,125)),control2:p((175,115)))
    side.addCurve(to:p((248,73)),control1:p((249,90)),control2:p((249,78)))
    side.addLine(to:p((248,108)))
    side.addCurve(to:p((229,130)),control1:p((248,121)),control2:p((242,124)))
    side.addCurve(to:p((190,165)),control1:p((202,141)),control2:p((212,151)))
    side.addLine(to:p((144,191)))
    side.closeSubpath()
    grad(side,[0x050509,0x313237,0x111115,0x030306,0x3E3D41,0x08080B,0x141517,0x61656E,0x0D0D10],
         (145,126),(250,126),[0,0.08,0.27,0.43,0.49,0.57,0.81,0.95,1])
    line(side,0x040406,1.8)
    let rim = path([(30,104),(154,46)])
    rim.addCurve(to:p((248,75)),control1:p((176,36)),control2:p((247,49)))
    rim.addCurve(to:p((228,99)),control1:p((248,89)),control2:p((240,95)))
    rim.addCurve(to:p((189,138)),control1:p((184,115)),control2:p((212,125)))
    rim.addLine(to:p((145,167)))
    rim.closeSubpath()
    grad(rim,[0x121114,0x262628,0x151316,0x7D7C78,0x09090A],(134,50),(160,140))
    line(rim,0xCFD1D6,1.8)
    // Brass harp and soundboard.
    let soundboard = path([(45,103),(158,53)])
    soundboard.addCurve(to:p((238,76)),control1:p((177,45)),control2:p((238,57)))
    soundboard.addCurve(to:p((220,94)),control1:p((238,85)),control2:p((231,90)))
    soundboard.addCurve(to:p((184,131)),control1:p((179,108)),control2:p((199,119)))
    soundboard.addLine(to:p((156,149)))
    soundboard.closeSubpath()
    grad(soundboard,[0x653A1B,0xCAA063,0xF5CF80,0xC38B42,0x643115],(117,66),(189,130))
    line(soundboard,0x251A10,4)
    g.saveGState()
    g.addPath(soundboard)
    g.clip()
    for i in 0..<32 {
        let d = CGFloat(i)
        line(path([(62+d*3.5,106+d*1.1),(173+d*3,48+d*1.9)]),0x7B4F27,0.9,0.77)
    }
    for (a,b) in [((88.0,116.0),(213.0,49.0)),((120,130),(234,68)),((160,139),(242,87))] as [(XY,XY)] {
        line(path([a,b]),0x7D4F25,6)
        line(path([a,b]),0xEFC169,4)
        line(path([(a.0,a.1-1),(b.0,b.1-1)]),0xFFF2B9,1.5)
    }
    g.restoreGState()
    line(path([(149,164),(189,139)]),0xDBDBDA,1.4,0.8)
    // Raised lid. Long highlights run across the hinged front edge.
    let lid = path([(29,106),(104,23)])
    lid.addCurve(to:p((156,10)),control1:p((116,10)),control2:p((133,22)))
    lid.addCurve(to:p((201,15)),control1:p((181,-2)),control2:p((201,7)))
    lid.addCurve(to:p((155,49)),control1:p((199,29)),control2:p((175,38)))
    lid.closeSubpath()
    grad(lid,[0x1E1F23,0x09090C,0x1C1C21,0x040407,0x131216],(57,31),(172,63))
    line(lid,0x030406,4)
    line(lid,0xE1E1E3,1.85,0.88)
    g.saveGState()
    g.addPath(lid)
    g.clip()
    let reflected = path([(90,50),(195,-16),(223,0),(138,33)])
    fill(reflected,0xF1E9DD,0.035)
    g.restoreGState()
    let fold = path([(29,106),(104,23),(112,18),(38,102)])
    grad(fold,[0x6E707A,0xB7B8BE,0x27282D,0x090A0C],(61,65),(69,72))
    line(path([(29,106),(104,23)]),0xE0E2E7,1.35)
    line(path([(88,75),(155,46),(178,33)]),0x8B8B8C,0.9,0.7)
    // Lid prop and fittings.
    line(path([(138,35),(191,118)]),0x0B0B0D,5)
    line(path([(136,34),(190,119)]),0xA6A5A2,1.2)
    for (x,y) in [(138.0,35.0),(191.0,118.0)] {
        grad(oval(x,y,6,5),brass,(x-3,y),(x+3,y))
    }
    // Fallboard and music desk.
    let rest = path([(66,110),(79,78),(153,99),(141,134)])
    grad(rest,[0x535459,0x161619,0x060609,0x2A292B],(107,85),(99,123))
    line(rest,0x060609,2)
    line(path([(79,78),(153,99)]),0xA6A6A7,1.3)
    let board = path([(23,115),(33,92),(174,137),(165,159)])
    grad(board,[0x525256,0x151519,0x07070A,0x26272B],(104,113),(97,137))
    line(board,0x030305,1.8)
    line(path([(33,92),(174,137)]),0xB8BABE,1.4)
    line(path([(84,120),(97,124.2)]),0xEDC075,1.75)
    // Piano keyboard, deliberately simplified to remain legible in a track header.
    let keybed = path([(5,119),(32,102),(174,147),(146,167),(146,191),(5,144)])
    grad(keybed,[0x27262A,0x060708,0x1B1C20,0x08080B],(19,122),(135,181))
    line(keybed,0x070709,1.5)
    line(path([(7,139),(145,186)]),0x606166,1.3,0.75)
    let whites = path([(12,122),(35,108),(164,150),(140,165)])
    grad(whites,[0xB2B1AA,0xFCFBF5,0xFFFDF7],(95,126),(88,142))
    let faces = path([(12,122),(140,165),(140,171),(12,128)])
    grad(faces,[0xE7E3D8,0xADADAB],(71,142),(69,150))
    for i in 1..<28 {
        let t = CGFloat(i)/28
        let f = (12+128*t,122+43*t)
        let b = (35+129*t,108+42*t)
        line(path([(f.0,f.1+5.5),f,b]),0x3A3531,0.7,0.62)
        if [1,2,4,5,6].contains(i%7) {
            let e = (b.0-14,b.1+7)
            line(path([b,e]),0x0B0A0E,3.4)
            line(path([(b.0,b.1-1.4),(e.0,e.1-0.9)]),0x454449,0.65)
        }
    }
    line(path([(12,122),(140,165)]),0xFFFFFF,0.9,0.9)
    // Molded cheek blocks at each end.
    for (x,y) in [(5.0,119.0),(140.0,164.0)] {
        let cheek = path([(x,y),(x+28,y-27),(x+34,y-24),(x+7,y+4),(x+7,y+12),(x,y+10)])
        grad(cheek,[0x434549,0x111116,0x040408],(x+14,y-14),(x+21,y-7))
        line(path([(x,y),(x+28,y-27),(x+34,y-24)]),0xB7BAC1,1.2)
    }
    line(path([(5,132),(145,178)]),0x636366,1.5)
    line(path([(146,166),(146,189)]),0x97989E,1.25)
    return g.makeImage()!
}

private func write(_ image: CGImage, _ url: URL) throws {
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1,nil)
    else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(dest,image,nil)
    guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
}

let folder = URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources")
let icon = draw(size:256)
try write(icon,folder.appendingPathComponent("Grand.png"))
if CommandLine.arguments.count > 1 {
    let output = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
    try FileManager.default.createDirectory(at:output, withIntermediateDirectories:true)
    let g = CGContext(data: nil, width: 820, height: 300, bitsPerComponent: 8, bytesPerRow: 0,
                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    g.setFillColor(rgb(0x454649))
    g.fill(CGRect(x:0,y:0,width:820,height:300))
    g.interpolationQuality = .high
    var x=CGFloat(8)
    for side:CGFloat in [256,128,96,64,56,44,32] {
        g.draw(icon,in:CGRect(x:x,y:150-side/2,width:side,height:side))
        x += side + 20
    }
    try write(g.makeImage()!,output.appendingPathComponent("sizes.png"))
}
