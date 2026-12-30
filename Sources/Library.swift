import SwiftUI

let sidebarWidth: CGFloat = 216
let trackWidth: CGFloat = 222
let pianoGutter: CGFloat = 51

struct Bevel: ViewModifier {
    var tint: Color?
    var radius: CGFloat = 5
    func body(content:Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let colors = tint.map { [$0.opacity(1),$0.opacity(0.80)] } ?? [Color(0x656668),Color(0x4E4F52)]
        content.background(shape.fill(LinearGradient(colors:colors,startPoint:.top,endPoint:.bottom)))
            .overlay(shape.strokeBorder(Color.white.opacity(0.155),lineWidth:0.6))
            .overlay(shape.inset(by:-0.5).strokeBorder(.black.opacity(0.6),lineWidth:0.5))
            .shadow(color:.black.opacity(0.18),radius:0.7,y:0.6)
    }
}
extension View {
    func bezel(_ tint: Color? = nil, _ radius: CGFloat = 5) -> some View { modifier(Bevel(tint:tint,radius:radius)) }
    func strip() -> some View {
        background(LinearGradient(colors:[Color(0x48494C),Color(0x3B3C3F)],startPoint:.top,endPoint:.bottom))
            .overlay(alignment:.top) { Color.white.opacity(0.085).frame(height:1) }
            .overlay(alignment:.bottom) { Ink.seam.frame(height:1) }
    }
}

struct ConsoleButton: View {
    var icon: String
    var hint: String
    var accent: Color?
    var highlight: Color = Ink.paper
    var w: CGFloat = 32
    var h: CGFloat = 29
    var size: CGFloat = 15
    var text: String = ""
    var action: () -> Void
    var body: some View {
        Button(action:action) {
            HStack(spacing:5) {
                Image(systemName:icon).font(.system(size:size,weight:.medium)).foregroundColor(highlight)
                if !text.isEmpty { Text(text).font(.system(size:12,weight:.medium)) }
            }.frame(width:w,height:h).bezel(accent, 4)
        }.buttonStyle(TapStyle(radius:4)).help(hint).accessibilityLabel(hint)
    }
}

struct Header: View {
    @ObservedObject var studio: Studio
    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:6) {
                Image(nsImage:Ink.brand).resizable().frame(width:16,height:16)
                Text(studio.take.title + "  —  PianoLog")
                    .lineLimit(1).font(.system(size:13,weight:.medium)).foregroundStyle(Ink.paper)
                if studio.mode == .recording { Circle().fill(Ink.red).frame(width:7,height:7) }
            }.padding(.horizontal,90).frame(maxWidth:.infinity).frame(height:28)
                .background(HeaderDrag()).background(Color(0x414245))
            GeometryReader { geo in
                let compact = geo.size.width < 1120
                HStack(spacing: compact ? 9 : 14) {
                    HStack(spacing:2) {
                        ConsoleButton(icon:"sidebar.left",hint:"显示或隐藏录音库",
                                      accent:studio.showLibrary ? Color(0x2B2D30) : nil) { studio.showLibrary.toggle() }
                        ConsoleButton(icon:"pianokeys",hint:"显示或隐藏演奏键盘",
                                      accent:studio.showKeys ? Color(0x2B2D30) : nil) { studio.showKeys.toggle() }
                        ConsoleButton(icon:"questionmark.circle",hint:"使用帮助") { studio.help() }.disabled(studio.capturing)
                    }
                    if !compact {
                        ConsoleButton(icon:"square.and.arrow.down",hint:"导入 MIDI 文件",w:65,size:14,text:"导入") {
                            studio.importPanel()
                        }.disabled(studio.capturing)
                    }
                    Spacer(minLength:0)
                    TransportBar(studio:studio)
                    DisplayPanel(studio:studio)
                    HStack(spacing:2) {
                        ConsoleButton(icon:"metronome.fill",hint:"节拍器  B",accent:studio.click ? Color(0x9257CC) : nil) {
                            studio.click.toggle()
                        }
                        ConsoleButton(icon:"headphones",hint:"实时监听",accent:studio.monitor ? Color(0x9257CC) : nil) {
                            studio.monitor.toggle()
                        }
                    }
                    Spacer(minLength:0)
                    HStack(spacing:7) {
                        Image(systemName:studio.volume > 0 ? "speaker.wave.2.fill" : "speaker.slash.fill")
                            .font(.system(size:13)).frame(width:18)
                        Level(value:$studio.volume).frame(width:compact ? 55 : 87).help("主音量，只影响电脑发声")
                    }
                    HStack(spacing:0) {
                        Button { studio.exportPanel(.both) } label: {
                            HStack(spacing:6) {
                                Image(systemName:"square.and.arrow.up").font(.system(size:14,weight:.medium))
                                Text(compact ? "导出" : "导出 MIDI + WAV").font(.system(size:12,weight:.medium))
                            }.padding(.horizontal,10).frame(height:29)
                        }.buttonStyle(TapStyle()).help("同时导出 MIDI 和 WAV  ⌘E")
                        Color.black.opacity(0.35).frame(width:1,height:18)
                        Menu {
                            Button("导出 MIDI 和 WAV…") { studio.exportPanel(.both) }
                            Divider()
                            Button("只导出 MIDI…") { studio.exportPanel(.midi) }
                            Button("只导出 WAV…") { studio.exportPanel(.wav) }
                        } label: {
                            Image(systemName:"chevron.down").frame(width:24,height:28)
                        }.quietMenu().tint(Color.white).frame(width:25,height:29).help("更多导出选项")
                    }.bezel().fixedSize().disabled(studio.capturing).opacity(studio.capturing ? 0.42 : 1)
                }.padding(.horizontal,14).frame(height:57)
            }.frame(height:57)
                .background(HeaderDrag())
                .background(LinearGradient(colors:[Color(0x46474A),Color(0x38393C)],startPoint:.top,endPoint:.bottom))
                .overlay(alignment:.bottom) { Ink.seam.frame(height:1) }
        }
    }
}

struct TransportBar: View {
    @ObservedObject var studio: Studio
    var body: some View {
        HStack(spacing:1.5) {
            ConsoleButton(icon:"backward.fill",hint:"后退一小节",w:33,size:14) {
                studio.seek(studio.grid.jump(from:studio.position,by:-1))
            }.disabled(studio.capturing)
            ConsoleButton(icon:"forward.fill",hint:"前进一小节",w:33,size:14) {
                studio.seek(studio.grid.jump(from:studio.position,by:1))
            }.disabled(studio.capturing)
            ConsoleButton(icon: studio.capturing || studio.isPlaying ? "stop.fill" : "backward.end.fill",
                          hint:"停止 / 回到开头  Esc",w:33,size:14) { studio.escape() }
            ConsoleButton(icon: studio.isPlaying ? "pause.fill" : "play.fill",hint:"播放或暂停  空格",
                          accent:studio.isPlaying ? Color(0x41AB48) : nil,w:36) { studio.togglePlay() }.disabled(studio.capturing)
            ConsoleButton(icon:studio.capturing ? "stop.fill" : "circle.fill",
                          hint:studio.capturing ? "停止录音  R" : "新录音  R",
                          accent:studio.capturing ? Ink.red : nil,highlight:studio.capturing ? .white : Ink.red,
                          w:63,size:16,text:studio.capturing ? "停止" : "录音") { studio.recordButton() }
            ConsoleButton(icon:"repeat",hint:"循环播放整段  C",
                          accent:studio.cycle ? Color(0xEDB236) : nil,
                          highlight:studio.cycle ? .black : Ink.paper,w:35) { studio.cycle.toggle() }
        }.fixedSize()
    }
}

struct DisplayPanel: View {
    @ObservedObject var studio: Studio
    @Local var adjust = false
    @Local var tempo = 100
    private func cell(_ value:String, _ caption:String, width:CGFloat) -> some View {
        VStack(spacing:1) {
            Text(value).font(.system(size:18,weight:.medium,design:.rounded))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.62)
            Text(caption).font(.system(size:9.5,weight:.medium)).foregroundStyle(Color(0xBAC6D7))
        }.frame(width:width,height:41)
    }
    var body: some View {
        HStack(spacing:0) {
            cell(clockString(studio.position,fractional:true), studio.capturing ? (studio.mode == .armed ? "等待演奏" : "录音中") : "时间",width:111)
                .foregroundStyle(studio.capturing ? Color(0xFF7770) : Ink.paper)
            EdgeLine(vertical:true).frame(height:35)
            cell(studio.beatPosition,"小节   拍",width:73)
            EdgeLine(vertical:true).frame(height:35)
            Button {
                tempo = min(300,max(30,studio.take.bpm))
                adjust = true
            } label: { cell(String(studio.take.bpm),"速度",width:51) }
            .buttonStyle(TapStyle()).disabled(studio.mode == .recording || studio.isPlaying)
            .help("设置 MIDI 网格和节拍器速度")
            .popover(isPresented:$adjust, arrowEdge:.bottom) {
                VStack(alignment:.leading,spacing:13) {
                    Text("节拍器与参考速度").font(.headline)
                    HStack {
                        Slider(value:Binding(get:{Double(tempo)},set:{tempo = Int($0)}),in:30...300,step:1).frame(width:135)
                        Stepper("\(tempo) BPM",value:$tempo,in:30...300).monospacedDigit()
                    }
                    Text("调整网格和 MIDI 速度标记，保留实际演奏时长。").font(.caption).foregroundStyle(Ink.body)
                    HStack {
                        Spacer()
                        Button("取消") { adjust = false }
                        Button("应用") { studio.updateTempo(tempo); adjust = false }.keyboardShortcut(.defaultAction)
                    }
                }.padding(16).frame(width:302)
            }
            EdgeLine(vertical:true).frame(height:35)
            cell(studio.activeMeter.label,"拍号",width:46)
        }.frame(height:46)
            .foregroundStyle(Color(0xF0F7FF))
            .background(LinearGradient(colors:[Color(0x1C242F),Color(0x293442)],startPoint:.top,endPoint:.bottom))
            .clipShape(RoundedRectangle(cornerRadius:6))
            .overlay(RoundedRectangle(cornerRadius:6).strokeBorder(Color.black.opacity(0.8)))
            .overlay(RoundedRectangle(cornerRadius:6).inset(by:-0.65).strokeBorder(.white.opacity(0.15),lineWidth:0.65))
    }
}

struct SourceMenu: View {
    @ObservedObject var studio: Studio
    var body: some View {
        Menu {
            if studio.sources.isEmpty { Text("未检测到 MIDI 设备") }
            ForEach(studio.sources) { source in
                Button { studio.choose(source.id) } label: {
                    if studio.selected == source.id { Label(source.name, systemImage:"checkmark") }
                    else { Text(source.name) }
                }
            }
            Divider()
            Button { studio.choose(nil) } label: {
                if studio.selected == nil { Label("电脑键盘",systemImage:"checkmark") }
                else { Text("电脑键盘") }
            }
            Divider()
            Button("连接电钢琴…") { studio.help() }
        } label: {
            Text(String(studio.inputName.prefix(19)))
        }.menuStyle(.borderlessButton).fixedSize().tint(Ink.paper).disabled(studio.capturing).help("选择 MIDI 来源 · " + studio.inputName)
    }
}

private struct PackChoices: View {
    @ObservedObject var studio: Studio
    // Keep the files pinned to the same release as the app's signed manifest.
    private static let release = "https://github.com/Oublie-le/PianoLog/releases"
    private static let packs: [String: BankCache.Pack] = {
        guard let resources = Bundle.main.resourceURL else { return [:] }
        return (try? BankCache.packs(resources: resources)) ?? [:]
    }()

    private func open(_ link: String) {
        guard let url = URL(string: link), NSWorkspace.shared.open(url) else {
            studio.problem = "无法打开下载链接，请在浏览器中访问 PianoLog 发布页。\n\(Self.release)"
            return
        }
    }

    private func choices(_ tones: [PianoTone]) -> some View {
        ForEach(tones) { tone in
            if let pack = Self.packs[tone.resource] {
                let name = tone == .concert ? "Yamaha C5（标准与柔和）" : tone.title
                let size = String(format: "%.1f MB", Double(pack.size) / 1_000_000)
                let status = tone.available ? "  ·  已安装" : ""
                Button("\(name)  ·  \(size)\(status)") {
                    open("\(Self.release)/download/v1.4.0/\(pack.filename)")
                }
            }
        }
    }

    var body: some View {
        if !Self.packs.isEmpty {
            Section("三角钢琴") { choices([.concert, .steinway, .kawai, .headroom]) }
            Section("立式钢琴") { choices([.knight, .uprightY]) }
            Divider()
        }
        Button("查看发布页与安装说明…") { open("\(Self.release)/tag/v1.4.0") }
    }
}

struct ToneMenu: View {
    @ObservedObject var studio: Studio
    var arrows = false
    private static let grands: [PianoTone] = [.concert, .soft, .steinway, .kawai, .headroom]
    private static let uprights: [PianoTone] = [.knight, .uprightY]
    private static var available: [PianoTone] { PianoTone.allCases.filter(\.available) }

    private func options(_ tones: [PianoTone]) -> some View {
        ForEach(tones) { tone in
            Button { studio.selectTone(tone) } label: {
                if tone == studio.tone { Label(tone.title, systemImage:"checkmark") }
                else { Text(tone.title) }
            }
        }
    }

    private var picker: some View {
        Menu {
            if Self.grands.contains(where: { $0.available }) {
                Section("三角钢琴") { options(Self.grands.filter(\.available)) }
            }
            if Self.uprights.contains(where: { $0.available }) {
                Section("立式钢琴") { options(Self.uprights.filter(\.available)) }
            }
            if PianoTone.system.available { Section("系统") { options([.system]) } }
            Divider()
            Menu("下载音色包") { PackChoices(studio: studio) }
            Button("导入音色包…") { studio.importPackPanel() }
        } label: {
            Text(studio.tone.title).font(.system(size:13,weight:.semibold)).lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .menuStyle(.borderlessButton).tint(Ink.paper)
        .accessibilityLabel("钢琴音色").accessibilityValue(studio.tone.title)
        .help(studio.canSelectTone ? "下载、导入或切换钢琴音色，WAV 使用当前音色" : "录音和文件处理结束后可切换音色")
    }

    private func step(_ direction: Int) -> some View {
        let tones = Self.available
        return ToolButton(icon:direction < 0 ? "chevron.left" : "chevron.right",
                          hint:direction < 0 ? "上一个钢琴音色" : "下一个钢琴音色", size:12) {
            guard let i = tones.firstIndex(of: studio.tone) else { return }
            studio.selectTone(tones[(i + direction + tones.count) % tones.count])
        }.disabled(tones.count < 2)
    }

    var body: some View {
        HStack(spacing:0) {
            if arrows && Self.available.count > 1 { step(-1); Spacer(minLength:0) }
            ViewThatFits(in:.horizontal) { picker.fixedSize(); picker }
            if arrows && Self.available.count > 1 { Spacer(minLength:0); step(1) }
        }.disabled(!studio.canSelectTone)
    }
}

struct LibraryPane: View {
    @ObservedObject var studio: Studio
    private func row(_ item:Take) -> some View {
        let selected = item.id == studio.take.id
        return Button { studio.open(item) } label: {
            HStack(spacing:7) {
                Image(systemName: selected && studio.isPlaying ? "waveform" : "music.note")
                    .font(.system(size:12,weight:.medium)).frame(width:16)
                    .foregroundStyle(selected ? Color.white : Ink.green)
                Text(item.title).font(.system(size:12.5,weight:.medium)).lineLimit(1)
                Spacer(minLength:0)
                Text(clockString(item.duration)).monospacedDigit().font(.system(size:11))
                    .opacity(0.8)
            }.padding(.horizontal,11).frame(height:31).foregroundStyle(Ink.paper)
        }.buttonStyle(TapStyle(fill:selected ? Ink.blue : .clear,radius:4))
            .contextMenu {
                if !item.isDemo {
                    Button("重命名…") { studio.open(item); studio.beginRename() }
                    Button(item.archived ? "移回录音库" : "移入归档") { studio.archive(item) }
                }
            }.disabled(studio.capturing)
    }
    private func shortcut(_ text:String,_ key:String) -> some View {
        HStack { Text(text).foregroundStyle(Ink.body).font(.system(size:12)); Spacer(); KeyCap(label:key) }
    }

    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:2) {
                Text("录音库").font(.system(size:13,weight:.semibold))
                Spacer()
                ToolButton(icon:"folder",hint:"在访达中打开录音库",size:13) { NSWorkspace.shared.open(studio.store.folder) }
                ToolButton(icon:"archivebox",hint:studio.showArchive ? "返回录音库" : "查看归档",size:13,
                           tint:studio.showArchive ? Ink.gold : Ink.body) { studio.showArchive.toggle() }.disabled(studio.capturing)
            }.padding(.leading,14).padding(.trailing,6).frame(height:34).strip()
            VStack(spacing:2) {
                Image(nsImage:Ink.grand).resizable().aspectRatio(contentMode:.fit)
                    .frame(width:108,height:94).shadow(color:.black.opacity(0.45),radius:5,y:4)
                ToneMenu(studio:studio,arrows:true).padding(.horizontal,8)
                Text(studio.tone.subtitle).font(.system(size:11)).foregroundStyle(Ink.body)
                    .lineLimit(1).minimumScaleFactor(0.8).padding(.horizontal,10)
                HStack(spacing:8) {
                    Menu { PackChoices(studio: studio) } label: {
                        Label("下载音色包", systemImage:"icloud.and.arrow.down")
                    }.quietMenu().help("选择要下载的钢琴，使用浏览器下载")
                    EdgeLine(vertical:true).frame(height:12)
                    Button("导入音色包…") { studio.importPackPanel() }
                        .buttonStyle(.plain).help("选择已下载的 .pianopack 文件")
                }.font(.system(size:11.5, weight:.medium)).foregroundStyle(Ink.gold).tint(Ink.gold)
                    .disabled(!studio.canSelectTone).padding(.top,4).padding(.bottom,8)
            }.frame(maxWidth:.infinity).padding(.top,9)
            .background(RadialGradient(colors:[Color(0x515357),Color(0x27282B)],center:.center,startRadius:0,endRadius:135))
            EdgeLine()
            HStack {
                Text(studio.showArchive ? "已归档" : "我的录音").font(.system(size:12,weight:.semibold)).foregroundStyle(Ink.body)
                Text(String(studio.activeTakes.count)).font(.system(size:11)).foregroundStyle(Ink.muted)
                Spacer()
                if studio.showArchive {
                    Button("返回") { studio.showArchive = false }.buttonStyle(.plain).foregroundStyle(Ink.gold)
                } else {
                    ToolButton(icon:"plus",hint:"开始新录音  R",size:14) { studio.arm() }.disabled(studio.capturing)
                }
            }.padding(.leading,14).padding(.trailing,6).frame(height:36)
            ScrollView {
                LazyVStack(spacing:2) {
                    if studio.capturing {
                        HStack(spacing:7) {
                            Circle().fill(Ink.red).frame(width:8,height:8)
                            Text(studio.mode == .armed ? "等待演奏" : "正在录音")
                            Spacer()
                            Text(clockString(studio.position)).monospacedDigit()
                        }.font(.system(size:12)).padding(.horizontal,10).frame(height:30)
                            .background(RoundedRectangle(cornerRadius:4).fill(Ink.red.opacity(0.15)))
                    }
                    ForEach(studio.activeTakes) { take in row(take) }
                    if studio.activeTakes.isEmpty && !studio.capturing {
                        Text(studio.showArchive ? "暂无归档" : "录音停止后自动保存在这里")
                            .font(.system(size:11.5)).foregroundStyle(Ink.muted).padding(.vertical,10)
                    }
                    if !studio.showArchive {
                        Text("内置示例").font(.system(size:12,weight:.semibold)).foregroundStyle(Ink.body)
                            .frame(maxWidth:.infinity,alignment:.leading).padding(.leading,8).padding(.top,17).padding(.bottom,5)
                        row(.demo)
                    }
                }.padding(.horizontal,6)
            }
            VStack(spacing:8) {
                Button { studio.importPanel() } label: {
                    Label("导入 MIDI",systemImage:"square.and.arrow.down")
                        .font(.system(size:12,weight:.medium)).frame(maxWidth:.infinity).frame(height:27).bezel()
                }.buttonStyle(TapStyle()).disabled(studio.capturing)
                EdgeLine().padding(.vertical,5)
                shortcut("录音 / 停止","R")
                shortcut("播放 / 暂停","空格")
                shortcut("延音踏板","Shift")
                shortcut("切换八度","Z   X")
            }.padding(15)
        }.frame(width:sidebarWidth).background(Ink.side)
    }
}
