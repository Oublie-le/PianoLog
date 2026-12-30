import SwiftUI

struct MainTrack: View {
    @ObservedObject var studio:Studio
    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:9) {
                Image(systemName:"cable.connector").foregroundStyle(Ink.body)
                Text("MIDI 输入").foregroundStyle(Ink.body)
                SourceMenu(studio:studio)
                Spacer(minLength:8)
                if studio.capturing {
                    Circle().fill(Ink.red).frame(width:7,height:7)
                    Text(studio.mode == .armed ? "等待第一个音" : "正在录音")
                } else if studio.take.isDemo { Text("内置示例").foregroundStyle(Ink.muted) }
                else {
                    if studio.unsaved {
                        Button("重试保存") { studio.retry() }.buttonStyle(.plain).foregroundStyle(Ink.red)
                    } else {
                        Text(studio.isSaving ? "正在保存…" : studio.take.archived ? "已归档" : "已存储").foregroundStyle(Ink.muted)
                    }
                    ToolButton(icon:"pencil",hint:"重命名录音",size:14) { studio.beginRename() }
                    ToolButton(icon:studio.take.archived ? "arrow.uturn.backward" : "archivebox",
                               hint:studio.take.archived ? "还原录音" : "移入归档",size:14) { studio.archive(studio.take) }
                }
                EdgeLine(vertical:true).frame(height:15).padding(.horizontal,5)
                Button { studio.byBeat.toggle() } label: {
                    HStack(spacing:6) {
                        Image(systemName:studio.byBeat ? "music.note" : "clock")
                        Text(studio.byBeat ? "小节与拍" : "分与秒")
                        Image(systemName:"arrow.left.arrow.right").font(.system(size:10))
                    }.frame(height:25).padding(.horizontal,5)
                }.buttonStyle(TapStyle(radius:3)).help("切换时间标尺")
            }.padding(.horizontal,14).font(.system(size:12)).frame(height:34).strip()
            HStack(spacing:0) {
                VStack(spacing:0) {
                    HStack(spacing:5) {
                        ConsoleButton(icon:"plus",hint:"新录音  R",w:27,h:20,size:12) { studio.arm() }.disabled(studio.capturing)
                        Spacer()
                        Text("轨道").font(.system(size:11.5,weight:.medium)).foregroundStyle(Ink.body)
                        Spacer()
                        Image(systemName:"waveform").font(.system(size:12)).foregroundStyle(Ink.muted).frame(width:27)
                    }.padding(.horizontal,9).frame(height:27).strip()
                    HStack(spacing:8) {
                        VStack(spacing:8) {
                            Text("1").font(.system(size:11,weight:.semibold)).foregroundStyle(Ink.body)
                            Image(nsImage:Ink.grand).resizable().aspectRatio(contentMode:.fit).frame(width:46,height:41)
                        }
                        VStack(alignment:.leading,spacing:7) {
                            ToneMenu(studio:studio)
                            HStack(spacing:3) {
                                trackButton("M",active:studio.muted,tint:Color(0x4CAFC3),hint:"轨道静音") { studio.muted.toggle() }
                                trackButton("R",active:studio.capturing,tint:Ink.red,hint:"新录音 / 停止") { studio.recordButton() }
                                trackButton("I",active:studio.monitor,tint:Color(0xDF8B30),hint:"打开或关闭实时监听") { studio.monitor.toggle() }
                                Spacer()
                                Image(systemName:studio.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                    .font(.system(size:12)).foregroundStyle(Ink.body)
                            }
                            Level(value:$studio.trackLevel,tint:Ink.paper,label:"钢琴音量").frame(height:14)
                                .help("钢琴监听和回放音量，导出时保持原力度")
                        }
                    }.padding(.leading,12).padding(.trailing,14).frame(maxWidth:.infinity,maxHeight:.infinity)
                        .background(LinearGradient(colors:[Color(0x646568),Color(0x505154)],startPoint:.top,endPoint:.bottom))
                        .overlay(alignment:.leading) { (studio.capturing ? Ink.red : Ink.green).frame(width:4) }
                    HStack(spacing:7) {
                        Circle().fill(studio.hands.pedal >= 64 ? Ink.green : Ink.muted).frame(width:6,height:6)
                        Text("延音踏板")
                        Text("CC 64").foregroundStyle(Ink.muted)
                        Spacer()
                        Text(String(studio.hands.pedal)).monospacedDigit().foregroundStyle(Ink.green)
                    }.padding(.horizontal,14).frame(height:39).font(.system(size:11.5,weight:.medium))
                        .background(Color(0x454648)).overlay(alignment:.top) { Ink.seam.frame(height:1) }
                }.frame(width:trackWidth)
                RollView(studio:studio,overview:true)
            }.overlay(alignment:.bottom) { Ink.seam.frame(height:1) }
        }
    }

    func trackButton(_ title:String,active:Bool,tint:Color,hint:String,action:@escaping ()->Void) -> some View {
        Button(action:action) {
            Text(title).font(.system(size:11,weight:.bold)).frame(width:23,height:18)
                .bezel(active ? tint : Color(0x444548),3)
        }.buttonStyle(TapStyle(radius:3)).help(hint).accessibilityLabel(hint)
    }
}

struct Inspector: View {
    @ObservedObject var studio:Studio
    func field(_ label:String, _ value:String) -> some View {
        HStack {
            Text(label).foregroundStyle(Ink.muted)
            Spacer()
            Text(value).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
        }.font(.system(size:12)).frame(height:19)
    }
    func number(_ title:String,_ text:String,_ value: Binding<Int>,_ range:ClosedRange<Int>) -> some View {
        HStack {
            Text(title).font(.system(size:12)).foregroundStyle(Ink.body)
            Spacer()
            Button { value.wrappedValue -= 1 } label: { Image(systemName:"minus").frame(width:20,height:19).bezel() }
                .buttonStyle(TapStyle()).disabled(value.wrappedValue <= range.lowerBound)
            Text(text).font(.system(size:11,weight:.medium,design:.monospaced)).frame(width:34)
            Button { value.wrappedValue += 1 } label: { Image(systemName:"plus").frame(width:20,height:19).bezel() }
                .buttonStyle(TapStyle()).disabled(value.wrappedValue >= range.upperBound)
        }.font(.system(size:10))
    }
    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:6) {
                Image(systemName:"chevron.down").font(.system(size:10))
                Text(studio.selectedNote == nil ? "片段" : "音符").font(.system(size:12,weight:.semibold))
                Spacer()
                if studio.selectedNote != nil {
                    Button { studio.selectNote(nil) } label: { Image(systemName:"xmark").font(.system(size:10)) }.buttonStyle(.plain)
                }
            }.padding(.horizontal,11).frame(height:24).background(Color(0x444548))
            VStack(alignment:.leading,spacing:9) {
                if let index = studio.selectedNote,studio.score.notes.indices.contains(index) {
                    let bar = studio.score.notes[index]
                    field("起始",clockString(bar.start,fractional:true))
                    field("时长",String(format:"%.3f s",(bar.end ?? studio.take.duration)-bar.start))
                    EdgeLine()
                    number("音高",Keys.name(studio.editPitch),$studio.editPitch,0...127)
                    number("力度",String(studio.editVelocity),$studio.editVelocity,1...127)
                    Level(value:Binding(get:{Double(studio.editVelocity-1)/126},set:{studio.editVelocity = Int(($0*126).rounded()) + 1}),
                          tint:Ink.green,label:"音符力度").frame(height:15)
                    Button { studio.saveNoteCopy() } label: {
                        Text("保存为副本").font(.system(size:12,weight:.medium)).frame(maxWidth:.infinity).frame(height:24).bezel(Ink.blue)
                    }.buttonStyle(TapStyle()).disabled(bar.pitch == studio.editPitch && bar.velocity == studio.editVelocity)
                } else {
                    HStack(spacing:6) {
                        RoundedRectangle(cornerRadius:2).fill(studio.capturing ? Ink.red : Ink.green).frame(width:10,height:10)
                        Text(studio.take.title).lineLimit(1).font(.system(size:12.5,weight:.medium))
                    }.frame(height:21)
                    field("时长",clockString(studio.capturing ? studio.position : studio.take.duration,fractional:true))
                    field("音符",String(studio.score.notes.count))
                    field("速度",String(studio.take.bpm)+" BPM")
                    if let key = studio.keyName { field("调号",key) } else { field("节奏","原始演奏") }
                    EdgeLine()
                    Text(studio.capturing ? "按 R 或空格结束并保存。" : "点按右侧音符，可调整音高和力度。")
                        .font(.system(size:11.5)).foregroundStyle(Ink.muted).lineSpacing(3).fixedSize(horizontal:false,vertical:true)
                }
                Spacer(minLength:0)
            }.padding(.horizontal,13).padding(.top,12)
        }.frame(width:trackWidth-pianoGutter)
            .background(Color(0x37383B)).overlay(alignment:.trailing) { Ink.seam.frame(width:1) }
    }
}

struct EventList: View {
    @ObservedObject var studio:Studio
    private func name(_ e:PianoEvent) -> String {
        if e.attack { return "按键" }
        if e.release { return "松键" }
        if e.control { return e.data1 == 64 ? "延音踏板" : "控制器" }
        return [0xA0:"复音触后",0xC0:"音色",0xD0:"通道压力",0xE0:"弯音"][Int(e.kind)] ?? "事件"
    }
    func row(_ a:String,_ b:String,_ c:String,_ d:String,_ e:String) -> some View {
        HStack(spacing:8) {
            Text(a).frame(width:125,alignment:.leading)
            Text(b).frame(width:72)
            Text(c).frame(maxWidth:.infinity,alignment:.leading)
            Text(d).frame(width:90)
            Text(e).frame(width:65)
        }.padding(.horizontal,15).font(.system(size:12)).monospacedDigit().frame(height:24)
    }
    var body: some View {
        VStack(spacing:0) {
            row("位置","通道","MIDI 事件","音高 / 编号","值").strip()
            ScrollView {
                LazyVStack(spacing:0) {
                    ForEach(studio.take.events.indices,id:\.self) { i in
                        let e = studio.take.events[i]
                        Button { studio.seek(e.time) } label: {
                            row(clockString(e.time,fractional:true),String(e.channel+1),name(e),
                                e.attack || e.release ? Keys.name(Int(e.data1)) : String(e.data1),
                                e.kind == 0xc0 || e.kind == 0xd0 ? "—" : String(e.data2))
                                .foregroundStyle(e.attack ? Ink.green : Ink.body)
                        }.buttonStyle(TapStyle(fill:i%2==0 ? Color.white.opacity(0.045) : .clear,radius:0))
                        .disabled(studio.capturing)
                    }
                }
            }
        }.background(Color(0x26272A))
    }
}

struct EditorBar: View {
    @ObservedObject var studio:Studio
    var body: some View {
        HStack(spacing:8) {
            ConsoleButton(icon:"sidebar.left",hint:"显示或隐藏片段检查器",
                          accent:studio.showInspector ? Color(0x28292C) : nil,w:27,h:21,size:13) { studio.showInspector.toggle() }
                .disabled(studio.showEvents)
            HStack(spacing:1) {
                viewButton("钢琴卷帘",false)
                viewButton("MIDI 事件",true)
            }
            Spacer(minLength:8)
            if !studio.showEvents {
                ToolButton(icon:"minus.magnifyingglass",hint:"缩小时间轴",size:13.5) { studio.zoom = max(1,studio.zoom/2) }
                    .disabled(studio.capturing || studio.zoom<=1)
                Button { studio.zoom = 1 } label: {
                    Text("\(Int(studio.zoom))×").font(.system(size:11,weight:.medium)).frame(minWidth:28,minHeight:19)
                }.buttonStyle(TapStyle()).help("显示完整片段")
                ToolButton(icon:"plus.magnifyingglass",hint:"放大时间轴",size:13.5) { studio.zoom = min(4096,studio.zoom*2) }
                    .disabled(studio.capturing || studio.take.duration / studio.zoom <= 2 || studio.zoom >= 4096)
            }
        }.padding(.horizontal,9).frame(height:34).strip()
    }
    func viewButton(_ title:String,_ list:Bool) -> some View {
        Button { studio.showEvents = list } label: {
            Text(title).font(.system(size:12,weight:.medium)).frame(width:83,height:22)
                .bezel(studio.showEvents == list ? Color(0x26272A) : nil,4)
        }.buttonStyle(TapStyle(radius:4))
    }
}

struct KeyboardControls: View {
    @ObservedObject var studio:Studio
    var body: some View {
        HStack(spacing:8) {
            Button { studio.showKeys.toggle() } label: {
                HStack(spacing:6) {
                    Image(systemName:studio.showKeys ? "chevron.down" : "chevron.right").font(.system(size:9,weight:.bold))
                    Image(systemName:"pianokeys").font(.system(size:14))
                    Text("88 键钢琴").font(.system(size:12,weight:.medium))
                }.padding(.horizontal,4).frame(height:25)
            }.buttonStyle(TapStyle())
            if studio.selected == nil {
                EdgeLine(vertical:true).frame(height:14).padding(.horizontal,4)
                Menu {
                    ForEach([32,48,64,84,100,116,127],id:\.self) { v in
                        Button("试弹力度  \(v)") { studio.typingVelocity = Double(v) }
                    }
                } label: { Text("试弹力度  " + String(Int(studio.typingVelocity))) }.menuStyle(.borderlessButton).fixedSize().tint(Ink.body)
                ToolButton(icon:"minus",hint:"降低八度  Z",size:11) { studio.octave -= 1 }.disabled(studio.octave<=1)
                Text("八度  C" + String(studio.octave)).foregroundStyle(Ink.body).monospacedDigit()
                ToolButton(icon:"plus",hint:"升高八度  X",size:11) { studio.octave += 1 }.disabled(studio.octave>=6)
            }
            Spacer()
            if let n = studio.hands.lastNote { Text(Keys.name(n)).font(.system(size:12,weight:.semibold)).foregroundStyle(Ink.green) }
            Text("力度").foregroundStyle(Ink.body)
            HStack(spacing:1.5) {
                ForEach(0..<16,id:\.self) { i in
                    Rectangle().fill(Int(studio.hands.lastVelocity)*16 > i*127 ? (i>12 ? Color.yellow : Ink.green) : Color(0x252628))
                        .frame(width:4,height:10)
                }
            }
            Text(String(format:"%3d",studio.hands.lastVelocity)).font(.system(size:11,design:.monospaced))
            EdgeLine(vertical:true).frame(height:13).padding(.horizontal,4)
            Circle().fill(studio.hands.pedal >= 64 ? Ink.green : Ink.muted).frame(width:6,height:6)
            Text("延音").foregroundStyle(Ink.body)
            Text(String(format:"%3d",studio.hands.pedal)).font(.system(size:11,design:.monospaced))
        }.font(.system(size:11.5)).padding(.horizontal,10).frame(height:34).strip()
    }
}

struct Console: View {
    @ObservedObject var studio:Studio
    var body: some View {
        GeometryReader { geo in
            VStack(spacing:0) {
                MainTrack(studio:studio).frame(height:max(180,min(260,geo.size.height*0.30)))
                EditorBar(studio:studio)
                if studio.showEvents { EventList(studio:studio) }
                else {
                    HStack(spacing:0) {
                        if studio.showInspector { Inspector(studio:studio) }
                        RollView(studio:studio)
                    }
                }
                KeyboardControls(studio:studio)
                if studio.showKeys {
                    PianoKeys(studio:studio).frame(height:max(85,min(137,geo.size.height*0.155)))
                        .padding(.horizontal,6).padding(.bottom,6).padding(.top,3).background(Color(0x191A1C))
                }
            }
        }
    }
}

struct StudioView: View {
    @ObservedObject var studio: Studio
    var body: some View {
        VStack(spacing:0) {
            Header(studio:studio)
            EdgeLine()
            HStack(spacing:0) {
                if studio.showLibrary { LibraryPane(studio:studio)
                Ink.seam.frame(width:1) }
                Console(studio:studio)
            }
        }.background(Ink.base).foregroundStyle(Ink.paper)
        .disabled(studio.busy)
        .overlay(alignment:.bottom) {
            if let notice = studio.message {
                HStack(spacing:10) {
                    if notice.hasPrefix("已") {
                        Image(systemName:"checkmark.circle.fill").foregroundStyle(Ink.mint)
                    } else {
                        Image(systemName:"info.circle.fill").foregroundStyle(Ink.gold)
                    }
                    Text(notice).font(.system(size:13,weight:.medium))
                    if !studio.lastExport.isEmpty && notice.hasPrefix("已导出") {
                        Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting(studio.lastExport) }
                            .foregroundStyle(Ink.gold).buttonStyle(.plain)
                    }
                }.foregroundStyle(Ink.paper).padding(.vertical,12).padding(.horizontal,18)
                .background(RoundedRectangle(cornerRadius:11).fill(Color(0x34363E)).shadow(color:.black.opacity(0.35),radius:8,y:2))
                .padding(.bottom,24)
            }
        }
        .overlay {
            if studio.busy {
                ZStack {
                    Color.black.opacity(0.44)
                    VStack(spacing:18) {
                        if let progress = studio.exportProgress {
                            Text("正在导出  \(Int(progress*100))%").font(.headline)
                            ProgressView(value:progress).tint(Ink.gold)
                        } else if let progress = studio.packProgress {
                            Text("正在导入音色包  \(Int(progress.fraction * 100))%")
                                .font(.headline).monospacedDigit()
                            ProgressView(value: progress.fraction).tint(Ink.gold)
                            Text(progress.detail).foregroundStyle(Ink.body).monospacedDigit()
                        } else { Text("正在读取 MIDI…"); ProgressView().controlSize(.small) }
                    }.padding(26).frame(width:300).background(RoundedRectangle(cornerRadius:14).fill(Ink.panel))
                }
            }
        }
        .sheet(isPresented:$studio.renaming) {
            VStack(alignment:.leading,spacing:17) {
                Text("重命名录音").font(.title3).bold()
                TextField("录音名称",text:$studio.newName).textFieldStyle(.roundedBorder).controlSize(.large)
                    .onSubmit { studio.commitRename() }
                HStack {
                    Spacer()
                    Button("取消") { studio.renaming = false }.keyboardShortcut(.cancelAction)
                    Button("确定") { studio.commitRename() }.keyboardShortcut(.defaultAction)
                        .disabled(studio.newName.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }
            }.padding(25).frame(width:390)
        }
        .sheet(isPresented:$studio.showHelp) { QuickGuide(studio:studio) }
        .alert("PianoLog", isPresented:Binding(get:{ studio.problem != nil },set:{ if !$0 { studio.problem = nil } })) {
            Button("好") { studio.problem = nil }
        } message: { Text(studio.problem ?? "") }
        .environment(\.colorScheme,.dark).environment(\.locale,Locale(identifier:"zh_CN"))
        .tint(Ink.gold).ignoresSafeArea()
    }
}

struct QuickGuide: View {
    @ObservedObject var studio: Studio
    func section(_ symbol:String,_ name:String,_ detail:String) -> some View {
        HStack(alignment:.top,spacing:15) {
            Image(systemName:symbol).font(.system(size:18)).foregroundStyle(Ink.gold).frame(width:23)
            VStack(alignment:.leading,spacing:5) {
                Text(name).font(.system(size:14,weight:.semibold))
                Text(detail).font(.system(size:13)).foregroundStyle(Ink.body).lineSpacing(3).fixedSize(horizontal:false,vertical:true)
            }
        }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:20) {
            Text("用 PianoLog 录下演奏").font(.title2).bold()
            section("cable.connector","连接电钢琴","用数据线连接琴的 USB TO HOST 口和 Mac，在轨道上方的 MIDI 输入选择琴名。蓝牙 MIDI 请先在“音频 MIDI 设置”中连接。弹一个音，检查键盘和力度条是否响应。")
            section("headphones","选择钢琴音色","点琴名选「下载音色包」，挑一架琴。下载后双击 .pianopack 或选「导入音色包」。播放时用琴名两侧的箭头切换比较。打开监听可从 Mac 听到琴声。")
            section("record.circle","按 R 录音","弹出第一个音后开始计时，按 R 或空格结束并自动保存。没接琴时选电脑键盘，用 A S D F G H J K 弹白键，W E T Y U 弹黑键，按住 Shift 延音。")
            section("metronome.fill","节拍和编辑","点顶部速度数字设置 BPM。B 开关节拍器，C 切换整段循环。点卷帘里的音符即可修改音高或力度，保存副本后可继续编辑。")
            section("play.fill","回听和导出","空格播放或暂停，点击时间轴定位。WAV 使用当前钢琴音色，监听音量不影响导出。MIDI 保留可编辑的演奏数据，无法录下琴内音色。")
            HStack { Spacer(); Button("知道了") { studio.showHelp = false }.keyboardShortcut(.defaultAction) }
        }.padding(28).frame(width:505).background(Ink.panel)
    }
}
