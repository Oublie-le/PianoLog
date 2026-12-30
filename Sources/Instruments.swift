import SwiftUI

private func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
    CGRect(x: x, y: y, width: max(0, w), height: max(0, h))
}

/// The overview and the piano roll use the same time model. Both can seek.
struct RollView: View {
    @ObservedObject var studio: Studio
    var overview = false
    @Local private var scrubbing = false
    @Local private var resume = false
    @Local private var frozenStart = 0.0
    @Local private var hovered: CGPoint? = nil
    var ruler: Double { overview ? 27 : 24 }
    var gutter: Double { overview ? 0 : pianoGutter }
    var foot: Double { overview ? 39 : 45 }
    var body: some View {
        GeometryReader { geo in
            let width = max(1,geo.size.width - gutter)
            let runningSpan = max(5,min(30,studio.barDuration * 8))
            let length = studio.capturing ? runningSpan : max(1,studio.take.duration * 1.07 / (overview ? 1 : studio.zoom))
            let start = scrubbing ? frozenStart : (studio.capturing ? max(0,studio.position - length * 0.86)
                : max(0,min(studio.take.duration - length,studio.position - length * 0.5)))
            let px = width / length
            ZStack {
                Canvas { ctx,size in paint(&ctx,size,length,start) }
                if !overview && studio.mode == .armed {
                    VStack(spacing:8) {
                        Text("弹下第一个音，录音就会开始").font(.system(size:15,weight:.medium))
                        Text(studio.selected == nil ? "用 A S D F G H J K 试弹，按住 Shift 延音" : studio.inputName)
                            .font(.system(size:12)).foregroundStyle(Ink.body)
                    }.padding(.horizontal,23).padding(.vertical,14)
                    .background(RoundedRectangle(cornerRadius:7).fill(Color(0x1E2022).opacity(0.94)))
                }
                if let h = hovered, h.x > gutter, h.y < ruler && !studio.capturing {
                    let t = min(studio.take.duration, start + (h.x - gutter) / px)
                    Text(clockString(t, fractional:true)).font(.system(size:10,weight:.semibold,design:.monospaced))
                        .padding(.horizontal,5).frame(height:17).background(Color(0x17181A))
                        .position(x:min(geo.size.width-42,max(42,h.x)),y:12)
                }
            }
            .onContinuousHover { phase in
                if case let .active(p) = phase { hovered = p } else { hovered = nil }
            }
            .overlay(TouchSurface(change:{ point in
                guard !studio.capturing && !studio.busy, point.x >= gutter else { return }
                let time = start + (point.x-gutter) / px
                if !scrubbing {
                    if !overview && point.y >= ruler {
                        let (low,high) = studio.score.pitchBounds
                        let row = (geo.size.height-ruler-foot)/Double(high-low+1)
                        let pitch = high - Int((point.y-ruler)/max(0.15,row))
                        let bar = studio.score.notes.lastIndex { b in
                            if point.y >= geo.size.height - foot { return abs(b.start-time)*px <= 3 }
                            return b.pitch == pitch && time >= b.start - 1/px && time <= max(b.end ?? studio.take.duration,b.start+3/px)
                        }
                        studio.selectNote(bar)
                        if bar != nil { return }
                    }
                    frozenStart = start
                    resume = studio.isPlaying
                    if resume { studio.pause() }
                    scrubbing = true
                }
                studio.seek(time)
            },end:{
                if resume && studio.position < studio.take.duration { studio.togglePlay() }
                scrubbing = false
                resume = false
            }))
            .accessibilityLabel(overview ? "MIDI 轨道，点按定位" : "钢琴卷帘，点按音符编辑")
        }.background(Color(0x27282A))
    }

    private func paint(_ ctx:inout GraphicsContext, _ size:CGSize,_ length:Double,_ start:Double) {
        let score = studio.score
        let edge = size.width, bottom = size.height - foot
        let width = edge - gutter
        let scale = width / length
        let end = start + length
        let horizon = studio.capturing ? studio.position : studio.take.duration
        let (low,high) = score.pitchBounds
        let step = max(0.15,(bottom-ruler)/Double(high-low+1))
        let pitches = studio.hands.pitches
        func x(_ t:Double) -> Double { gutter + (t-start)*scale }
        func y(_ pitch:Int) -> Double { ruler + (Double(high-pitch)+0.5)*step }
        func fill(_ rect:CGRect,_ c:Color) { ctx.fill(Path(rect),with:.color(c)) }
        func text(_ str:String,_ x:Double,_ y:Double,_ c:Color,_ size:Double = 10.5,_ anchor:UnitPoint = .leading) {
            ctx.draw(Text(str).font(.system(size:size,weight:.medium)).monospacedDigit().foregroundColor(c),
                     at:CGPoint(x:x,y:y),anchor:anchor)
        }
        fill(box(0,0,edge,ruler),Color(0x393A3C))
        fill(box(0,bottom,edge,foot),Color(0x303134))
        if overview {
            fill(box(0,ruler,edge,bottom-ruler),Color(0x333437))
        } else {
            for key in low...high {
                let isBlack = [1,3,6,8,10].contains((key+132)%12)
                let yy = y(key)
                let pressed = pitches.contains(key)
                fill(box(gutter,yy-step/2,width,step),isBlack ? Color(0x252628) : Color(0x303134))
                if key % 12 == 0 {
                    fill(box(gutter,round(yy+step/2),width,0.78),.black.opacity(0.8))
                }
                if !isBlack {
                    let left = box(0,yy-step*0.98,gutter,step*1.96)
                    ctx.fill(Path(left),with:.linearGradient(Gradient(colors:pressed ? [Ink.green,Ink.green] : [Color(0xB9BABD),Color(0xEFEFF0)]),
                         startPoint:CGPoint(x:0,y:yy),endPoint:CGPoint(x:gutter,y:yy)))
                    let isEorB = [4,11].contains((key+132)%12)
                    let line = yy - step*(isEorB ? 0.5 : 1)
                    fill(box(0,line,gutter,0.6),Color(0x393A3D))
                }
            }
            for key in low...high {
                let yy = y(key)
                if [1,3,6,8,10].contains((key+132)%12) {
                    let r = box(-1,yy-step*0.54,gutter*0.62,step*1.08)
                    ctx.fill(Path(roundedRect:r,cornerRadius:1),with:.color(pitches.contains(key) ? Ink.green : Color(0x161719)))
                    fill(box(0,r.minY+0.4,r.width-4,0.65),Color.white.opacity(0.2))
                }
                if key % 12 == 0 && (step > 2.1 || key % 24 == 0) {
                    text("C"+String(key/12-1),gutter-3,yy,Color(0x202126),min(10.5,step*2.45),.trailing)
                }
            }
            fill(box(0,0,gutter,ruler),Color(0x414245))
            fill(box(0,bottom,gutter,foot),Color(0x393A3D))
            text("力度",gutter/2,bottom+foot/2,Ink.body,11,.center)
            fill(box(gutter-1,0,1,size.height),Ink.seam)
        }
        let bars = studio.byBeat
        let intervals:[Double] = [0.2,0.5,1,2,3,5,10,15,30,60,120,300,600,900,1800,3600]
        var dividers = [Double]()
        var labelEnd = -100.0
        func gridTicks(origin:Double, until limit:Double, firstBar:Int, span:Double, beats:Int) {
            var major = span
            var skip = 1
            while major*scale < 45 { major *= 2; skip *= 2 }
            let multiplier = major*scale > 164 ? 4 : (major*scale > 85 && !overview ? 2 : 1)
            let unitBeats = min(16,beats)
            let divisions = max(1,unitBeats*multiplier)
            let unit = major/Double(divisions)
            let first = max(0,Int(ceil((start-origin)/unit-1e-7)))
            let last = Int(floor((min(end,limit)-origin)/unit+1e-7))
            guard first <= last else { return }
            for i in first...last {
                let t = origin + Double(i)*unit
                if t >= limit-1e-8 { break }
                let xx = x(t).rounded()
                let strong = i%divisions == 0
                let beat = i%multiplier == 0
                if strong { dividers.append(xx) }
                if bars && (i/divisions)%2 == 1 && strong {
                    fill(box(xx,ruler,min(major,limit-t)*scale,bottom-ruler),.black.opacity(0.065))
                }
                let tick:Double = strong ? 11 : (beat ? 6 : 3)
                fill(box(xx,ruler-tick,0.8,tick),Color.white.opacity(strong ? 0.55 : 0.29))
                fill(box(xx,ruler,0.8,size.height-ruler),Color.black.opacity(strong ? 0.77 : beat ? 0.41 : 0.22))
                if strong && xx < edge - (bars ? 19 : 45) && xx > labelEnd {
                    let caption = bars ? String(i/divisions*skip+firstBar) : (major < 1 ? String(format:"%.1fs",t) : clockString(t))
                    text(caption,xx+7,10,Ink.body,11)
                    labelEnd = xx + Double(caption.count)*7.5 + 7
                }
            }
        }
        if bars {
            let sections = studio.grid.sections
            for (index,meter) in sections.enumerated() {
                let next = index+1 < sections.count ? sections[index+1].start : Double.infinity
                if next <= start || meter.start > end { continue }
                gridTicks(origin:meter.start,until:next,firstBar:meter.firstBar,span:meter.duration,beats:meter.beats)
            }
        } else {
            gridTicks(origin:0,until:.infinity,firstBar:1,span:intervals.first(where:{$0*scale >= 58}) ?? 3600,beats:4)
        }
        fill(box(0,ruler-1,edge,1),Ink.seam)
        fill(box(0,bottom,edge,1),Ink.seam)
        if studio.cycle && !studio.capturing {
            fill(box(gutter,ruler-4,min(width,x(horizon)-gutter),3.5),Color(0xFBD246))
        }
        let left = gutter
        let extent = min(edge-1,max(left+2,x(horizon)))
        if overview && !score.notes.isEmpty {
            let region = box(left+1,ruler+2,extent-left-1,bottom-ruler-4)
            let outline = Path(roundedRect:region,cornerRadius:5)
            let base = studio.capturing ? Color(0xA52F33) : Color(0x327C30)
            let bright = studio.capturing ? Color(0xFC7978) : Color(0x98DE69)
            let colors = studio.capturing ? [Color(0xA73838),base] : [Color(0x539D38),base]
            ctx.fill(outline,with:.linearGradient(Gradient(colors:colors),startPoint:CGPoint(x:0,y:ruler),endPoint:CGPoint(x:0,y:bottom)))
            var clipped = ctx
            clipped.clip(to:outline)
            clipped.fill(Path(box(left,ruler+2,region.width+1,18)),with:.color(bright))
            if region.width > 38 {
                clipped.draw(Text(studio.take.title).font(.system(size:11.5,weight:.semibold)).foregroundColor(Color(0x172718)),
                             at:CGPoint(x:left+8,y:ruler+11),anchor:.leading)
            }
            for p in dividers {
                clipped.fill(Path(box(p,ruler+20,0.8,bottom-ruler-20)),with:.color(.black.opacity(0.13)))
            }
            ctx.stroke(outline,with:.color(bright),lineWidth:0.85)
        }
        var previous = [Int:Double]()
        let h = max(1.3,min(12,step*0.98))
        for (index,note) in score.notes.enumerated() {
            if note.start > end { break }
            let stop = note.end ?? horizon
            if stop < start { continue }
            let l = max(left+1,x(note.start))
            let r = min(edge,x(stop))
            if score.notes.count > 6000 && l < (previous[note.pitch] ?? -2)+1 && r-l < 2 { continue }
            previous[note.pitch] = l
            let width = min(edge-l,max(2.6,r-l-0.75))
            let active = (studio.isPlaying || studio.capturing) && note.start <= studio.position && stop >= studio.position
            let selected = studio.selectedNote == index
            if overview {
                let yy = ruler+23+Double(high-note.pitch)/Double(high-low)*(bottom-ruler-29)
                fill(box(l,yy,width,1.9),active || selected ? .white : Color(0x142213).opacity(0.88))
            } else {
                let color = studio.capturing ? Color(0xFF8482) : (note.velocity >= 73 ? Color(0xC6E663) : note.velocity >= 58 ? Color(0x96D95A) : Color(0x63CE73))
                let bar = Path(roundedRect:box(l,y(note.pitch)-h/2,width,h),cornerRadius:min(1.6,h/4))
                let ink:Color = selected || active ? .white : color
                ctx.fill(bar,with:.color(ink))
                ctx.stroke(bar,with:.color(.black.opacity(0.65)),lineWidth:0.55)
                if h > 3 && width > 5 { fill(box(l+1,y(note.pitch)-h/2+0.5,width-2,0.65),Color.white.opacity(0.32)) }
                let yy = size.height - 4 - (foot-9)*Double(note.velocity)/127
                if note.start >= start {
                    fill(box(l,yy,1.35,size.height-yy),ink.opacity(0.86))
                    ctx.fill(Path(ellipseIn:box(l-1.2,yy-1.8,3.8,3.8)),with:.color(ink))
                }
            }
        }
        if overview {
            let baseline = size.height-8
            fill(box(0,baseline,edge,0.9),Ink.green.opacity(0.57))
            for pedal in score.pedals {
                if pedal.start > end { break }
                let stop = pedal.end ?? horizon
                if stop < start { continue }
                let l = max(left,x(pedal.start)), r = min(edge,x(stop))
                let d = max(1.3,r-l)
                fill(box(l,baseline-21,d,21),Ink.green.opacity(0.17))
                fill(box(l,baseline-21,d,1.25),Ink.green)
                fill(box(l,baseline-21,1.1,22),Ink.green)
                fill(box(l+d-1.1,baseline-21,1.1,22),Ink.green)
                ctx.fill(Path(ellipseIn:box(l-1.5,baseline-23,4,4)),with:.color(Ink.green))
            }
        }
        let pointer = max(gutter+1.5,x(studio.position))
        let head = studio.capturing ? Color(0xFF5856) : Color(0xFFFFFF)
        fill(box(pointer-0.6,ruler-8,1.3,size.height-ruler+8),head)
        var flag = Path()
        flag.move(to:CGPoint(x:pointer-5,y:ruler-13))
        for (dx,dy) in [(5.0,-13.0),(5,-6),(0,0),(-5,-6)] {
            flag.addLine(to:CGPoint(x:pointer+dx,y:ruler+dy))
        }
        flag.closeSubpath()
        ctx.fill(flag,with:.color(head))
    }
}

struct PianoKeys: View {
    @ObservedObject var studio: Studio
    @Local private var clicked: UInt8?
    static let whites = (21...108).filter { ![1,3,6,8,10].contains($0 % 12) }
    static let blacks: [(Int, Int)] = whites.enumerated().compactMap { i, key in
        [0,2,5,7,9].contains(key % 12) && key < 108 ? (i+1, key+1) : nil
    }
    private func hit(_ p: CGPoint, _ size: CGSize) -> UInt8? {
        guard box(0,0,size.width,size.height).contains(p) else { return nil }
        let index = p.x / (size.width / 52)
        if p.y < size.height * 0.62, let key = Self.blacks.first(where: { abs(Double($0.0) - index) < 0.314 }) {
            return UInt8(key.1)
        }
        return UInt8(Self.whites[min(51, max(0, Int(index)))])
    }
    private func click(_ note: UInt8?) {
        guard note != clicked else { return }
        if let prev = clicked { studio.virtual(prev, down: false) }
        if let next = note { studio.virtual(next, down: true) }
        clicked = note
    }

    var body: some View {
        GeometryReader { proxy in
            Canvas { ctx,size in
                let held = studio.hands.pitches
                let length = size.height, step = size.width / 52
                let start = 12 * (studio.octave + 1)
                func drawKey(_ key: Int, _ r: CGRect, _ black: Bool) {
                    let down = held.contains(key)
                    let depth: Double = down ? 1 : (black ? 5 : 4)
                    let path = Path(roundedRect: r, cornerRadius: black ? 2 : 2.7)
                    let surface = box(r.minX, r.minY, r.width, r.height - depth)
                    let colors: [Color]
                    if down { colors = [Color(0x54995E), Ink.green, Color(0xC3E88D)] }
                    else if black { colors = [Color(0x101014),Color(0x25262B),Color(0x303135)] }
                    else { colors = [Color(0xBEBEC0),Color(0xF4F3EE),Color(0xDFDFDC)] }
                    ctx.fill(path, with:.color(black ? Color(0x08090C) : (down ? Color(0xBE843E) : Color(0xACADB0))))
                    ctx.fill(Path(roundedRect: surface, cornerRadius: 2.5), with: .linearGradient(
                        Gradient(stops: [.init(color:colors[0],location:0),.init(color:colors[1],location: black ? 0.8 : 0.16),
                                         .init(color:colors[2],location:1)]),
                        startPoint: CGPoint(x:r.midX,y:r.minY), endPoint:CGPoint(x:r.midX,y:surface.maxY)))
                    if black {
                        ctx.stroke(Path(roundedRect: surface.insetBy(dx: 0.6,dy: 0.8),cornerRadius: 1.7),
                                   with: .color(.white.opacity(0.11)), lineWidth: 0.9)
                        ctx.fill(Path(box(r.minX + 1, surface.maxY - 3, r.width - 2, 1)), with:.color(.white.opacity(0.22)))
                    }
                    let mapped = studio.selected == nil && Keys.labels.indices.contains(key - start)
                    if mapped {
                        let text = Keys.labels[key-start]
                        let c = black && !down ? Color(0xE9E9EA) : Color(0x41434A)
                        let yy = surface.maxY - (black ? 11 : 21)
                        ctx.draw(Text(text).font(.system(size: min(10, step * 0.6), weight:.semibold)).foregroundColor(c),
                                 at:CGPoint(x: r.midX, y: yy))
                    }
                    if key % 12 == 0 {
                        ctx.draw(Text(Keys.name(key)).font(.system(size:min(9, step * 0.55),weight:.medium))
                                    .foregroundColor(Color(0x67696F)), at:CGPoint(x:r.midX,y:surface.maxY-8))
                    }
                }
                for (i,key) in Self.whites.enumerated() {
                    drawKey(key, box(Double(i)*step+0.48,-2,step-0.96,length+2),false)
                }
                for (i,key) in Self.blacks {
                    let r = box(Double(i)*step-step*0.318,-2,step*0.636,length*0.62+2)
                    ctx.fill(Path(roundedRect: r.offsetBy(dx: 1,dy: 2),cornerRadius: 2), with:.color(.black.opacity(0.2)))
                    drawKey(key,r,true)
                }
            }.background(Color(0x101013))
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .overlay(TouchSurface(change: { point in
                if studio.canType { click(hit(point, proxy.size)) }
            }, end: { click(nil) }))
            .accessibilityLabel("88 键钢琴")
        }
    }
}
