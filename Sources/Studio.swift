import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum Transport { case ready, armed, recording, playing, paused }

enum Keys {
    // Physical US keyboard positions also work under Chinese input methods.
    static let map: [UInt16: Int] = [
        0:0, 13:1, 1:2, 14:3, 2:4, 3:5, 17:6, 5:7, 16:8, 4:9,
        32:10, 38:11, 40:12, 31:13, 37:14, 35:15, 41:16, 39:17
    ]
    static let labels = Array("AWSEDFTGYHUJKOLP;'").map(String.init)
    static func name(_ key: Int) -> String {
        ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"][key % 12] + String(key / 12 - 1)
    }
}

func clockString(_ seconds: Double, fractional: Bool = false) -> String {
    let ticks = Int(max(0, seconds) * 100 + 0.00001)
    let s = ticks / 100
    let base = s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60)
                         : String(format: "%02d:%02d", s / 60, s % 60)
    return fractional ? base + String(format: ".%02d", ticks % 100) : base
}

final class Studio: ObservableObject {
    private static let toneKey = "PianoLog.pianoTone"
    let input = MIDIInput()
    let audio = PianoAudio()
    private let metronome = Metronome()
    let store: TakeStore
    private let io = DispatchQueue(label: "PianoLog.LocalFiles", qos: .userInitiated)
    private var timer: Timer?
    private var startTick: UInt64 = 0
    private var playOffset: Double = 0
    private var nextEvent = 0
    private var lastPaint: UInt64 = 0
    private var lastSave = 0.0
    private var returning: Take?
    private var heldCodes: [UInt16: UInt8] = [:]
    private var shift = false
    private var monitorToken: Any?
    private var releaseJob: DispatchWorkItem?
    private var notices: DispatchWorkItem?
    private var autoPick = true
    private var soundReady = false
    private var lastSaveFailed = Set<UUID>()
    private var awaitingWrite = Set<UUID>()
    weak var window: NSWindow?
    @Published private(set) var tone: PianoTone
    @Published var sources: [PianoSource] = []
    @Published private(set) var selected: Int32?
    @Published private(set) var library: [Take] = []
    @Published private(set) var mode: Transport = .ready
    @Published var message: String?
    @Published var problem: String?
    @Published var exportProgress: Double?
    @Published private(set) var packProgress: (fraction: Double, detail: String)?
    @Published var importing = false
    @Published var showArchive = false
    @Published var showHelp = false
    @Published var renaming = false
    @Published var newName = ""
    @Published var showLibrary = true
    @Published var showKeys = true
    @Published var showInspector = true
    @Published var showEvents = false
    @Published var byBeat = true
    @Published var cycle = false
    @Published var click = false { didSet { syncMetronome() } }
    @Published var muted = false { didSet { updateLevel() } }
    @Published var trackLevel: Double = 0.86 { didSet { updateLevel() } }
    @Published var selectedNote: Int?
    @Published var editPitch = 60
    @Published var editVelocity = 80
    @Published var octave = 4
    @Published var zoom = 1.0
    @Published var typingVelocity: Double = 84
    @Published var monitor = true {
        didSet {
            guard !isPlaying else { return }
            if monitor && ensureAudio() { hands.replay(to: audio.send) }
            else { audio.silence() }
        }
    }
    @Published var volume: Double = 0.76 { didSet { updateLevel() } }
    @Published var lastExport: [URL] = []
    private(set) var hands = Hands()
    private(set) var take = Take.demo
    private(set) var grid = MeterGrid(bpm:Take.demo.bpm)
    private(set) var score = Score(Take.demo.events)
    private(set) var position = 0.0
    var isPlaying: Bool { mode == .playing }
    var capturing: Bool { mode == .armed || mode == .recording }
    var busy: Bool { importing || exportProgress != nil || packProgress != nil }
    var canSelectTone: Bool { !capturing && !busy }
    var inputName: String { sources.first(where: { $0.id == selected })?.name ?? "电脑键盘" }
    var unsaved: Bool { lastSaveFailed.contains(take.id) }
    var isSaving: Bool { awaitingWrite.contains(take.id) }
    var activeTakes: [Take] { library.filter { $0.archived == showArchive } }
    var canType: Bool { selected == nil && !isPlaying && !busy && !renaming && !showHelp }
    var blocked: Bool { busy || renaming || showHelp || NSApp?.modalWindow != nil || window?.attachedSheet != nil }

    init(store: TakeStore = TakeStore()) {
        self.store = store
        let saved = UserDefaults.standard.string(forKey: Self.toneKey).flatMap(PianoTone.init(rawValue:))
        if let saved, saved.available { tone = saved }
        else { tone = .preferred }
    }

    func start(_ window: NSWindow) {
        self.window = window
        updateLevel()
        input.onEvent = { [weak self] tick, status, a, b in
            self?.receive(tick, status, a, b)
        }
        input.onSources = { [weak self] list in
            guard let self else { return }
            self.sources = list
            self.pickIfNeeded()
        }
        input.onDisconnect = { [weak self] in
            guard let self else { return }
            let recording = self.mode == .recording
            if self.capturing { self.finish() }
            if !self.isPlaying { self.resetSound() }
            self.selected = nil
            self.autoPick = true
            self.input.select(nil)
            self.monitor = true
            self.notify(recording ? "设备已断开，录音已停止" : "MIDI 设备已断开")
        }
        input.onError = { [weak self] text in
            guard let self else { return }
            self.selected = nil
            self.autoPick = false
            self.input.select(nil)
            self.problem = text
        }
        do { try input.start() } catch { problem = error.localizedDescription }
        monitorToken = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) {
            [weak self] e in
            guard let self, self.window?.isKeyWindow == true else { return e }
            return self.handleKeyEvent(e) ? nil : e
        }
        do {
            let result = try store.load()
            library = result.takes
            if let latest = library.first(where: { !$0.archived }) { open(latest) }
            if !result.warnings.isEmpty { problem = result.warnings.prefix(4).joined(separator: "\n") }
        } catch { problem = "录音库无法读取。\n" + error.localizedDescription }
        if monitor { _ = ensureAudio() }
    }

    func shutdown() {
        if capturing { finish() }
        haltClock()
        metronome.stop()
        resetSound()
        input.stop()
        if let monitorToken { NSEvent.removeMonitor(monitorToken) }
        monitorToken = nil
        io.sync {}
    }

    private func ensureAudio() -> Bool {
        if soundReady { return true }
        do {
            do {
                try audio.select(tone)
                try audio.start()
            } catch {
                guard tone != .system, PianoTone.system.available else { throw error }
                try audio.select(.system)
                try audio.start()
                notify("\(tone.title) 无法加载，已切换到\(PianoTone.system.title)")
                tone = .system
            }
            soundReady = true
            return true
        } catch {
            if monitor { monitor = false }
            problem = "钢琴音源无法启动。仍可录制和导出 MIDI。\n" + error.localizedDescription
            return false
        }
    }

    func selectTone(_ next: PianoTone) {
        guard canSelectTone, next != tone, next.available else { return }
        do {
            try audio.select(next)
            tone = next
            if isPlaying {
                // Keep the playback and metronome clocks running. The replacement
                // instrument needs the sounding notes even with live input muted.
                advance(restoringTone: true)
            } else if monitor && soundReady {
                hands.replay(to: audio.send)
            }
            UserDefaults.standard.set(next.rawValue, forKey: Self.toneKey)
        } catch {
            problem = "无法切换到\(next.title)。\n" + error.localizedDescription
        }
    }

    private func pickIfNeeded() {
        if autoPick && selected == nil && !capturing, let device = sources.first {
            choose(device.id, automatic: true)
        }
    }

    func choose(_ id: Int32?, automatic: Bool = false) {
        guard !capturing else { return }
        autoPick = automatic
        if !isPlaying { resetSound() }
        let old = selected
        selected = id
        input.select(id)
        if old != selected { monitor = (selected == nil) }
    }

    func arm() {
        guard !busy && !capturing else { return }
        let pedals = isPlaying ? [] : hands.controllers.values.filter { $0.control && (64...69).contains($0.data1) && $0.data2 > 0 }
        let heldShift = shift
        haltClock()
        resetSound()
        shift = heldShift
        pedals.forEach { hands.apply($0); if monitor { audio.send($0) } }
        zoom = 1
        returning = take
        selectedNote = nil
        showEvents = false
        take = Take(title: "新录音", source: inputName, bpm: min(300,max(30,take.bpm)), draft: true)
        grid = MeterGrid(bpm:take.bpm)
        score = Score()
        position = 0
        showArchive = false
        lastSave = -1
        mode = .armed
        syncMetronome()
        message = nil
    }

    func recordButton() { if capturing { finish() } else { arm() } }

    func receive(_ tick: UInt64, _ status: UInt8, _ a: UInt8, _ b: UInt8) {
        guard !isPlaying && !busy && !renaming && !showHelp else { return }
        releaseJob?.cancel()
        let e = PianoEvent(time: 0, status: status, data1: a, data2: b)
        if mode == .armed && e.attack {
            startTick = tick
            let date = Date()
            take.created = date
            take.title = "演奏 " + Self.dateName.string(from: date)
            // Carry pedals and other continuous controls held before the first attack.
            for k in hands.controllers.keys.sorted() { append(hands.controllers[k]!.at(0)) }
            returning = nil
            mode = .recording
            runClock()
        }
        hands.apply(e)
        if monitor && soundReady { audio.send(e) }
        if mode == .recording {
            let second = max(take.events.last?.time ?? 0, HostTime.elapsed(startTick, tick))
            append(e.at(min(MIDIFile.maxDuration, second)))
            if take.events.count >= MIDIFile.maxEvents - 2304 || second >= MIDIFile.maxDuration {
                finish()
                problem = "本次录音已达时长或事件上限，已自动停止。请另开一次录音。"
            }
        }
        objectWillChange.send()
    }

    private static let dateName: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM.dd HH.mm.ss"
        return f
    }()

    private func append(_ event: PianoEvent) {
        take.events.append(event)
        score.append(event)
    }

    func finish() {
        guard capturing else { return }
        haltClock()
        if mode == .armed {
            let old = returning ?? .demo
            returning = nil
            mode = .ready
            open(old)
            pickIfNeeded()
            return
        }
        take.duration = min(MIDIFile.maxDuration, HostTime.elapsed(startTick))
        take.finish(using: hands)
        let saved = take
        library.insert(saved, at: 0)
        mode = .ready
        open(saved)
        persist(saved, announce: true)
        pickIfNeeded()
    }

    private func persist(_ value: Take, announce: Bool = false) {
        let id = value.id
        if !value.draft { awaitingWrite.insert(id) }
        io.async { [weak self, store] in
            let result = Result { try store.save(value) }
            DispatchQueue.main.async {
                guard let self else { return }
                if !value.draft { self.awaitingWrite.remove(id) }
                switch result {
                case .success:
                    self.lastSaveFailed.remove(id)
                    if announce { self.notify("已保存到录音库") }
                case .failure(let error):
                    if self.lastSaveFailed.insert(id).inserted || !value.draft {
                        self.problem = "本机保存失败，请及时导出录音。\n" + error.localizedDescription
                    }
                }
                self.objectWillChange.send()
            }
        }
    }

    func retry() { if !take.isDemo && !capturing { persist(take, announce: true) } }

    func open(_ item: Take) {
        guard !capturing && !busy else { return }
        haltClock()
        resetSound()
        mode = .ready
        position = 0
        take = item
        grid = MeterGrid(bpm:item.bpm,marks:item.marks)
        selectedNote = nil
        metronome.stop()
        zoom = 1
        score = Score(item.events)
        showArchive = item.archived
        objectWillChange.send()
    }

    func beginRename() {
        guard !take.isDemo && !capturing && !busy else { return }
        if isPlaying { pause() }
        resetSound()
        newName = take.title
        renaming = true
    }

    func commitRename() {
        let text = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let i = library.firstIndex(where: { $0.id == take.id }) else { return }
        take.title = String(text.prefix(60))
        library[i] = take
        persist(take)
        renaming = false
    }

    func archive(_ item: Take) {
        guard !capturing && !busy, let i = library.firstIndex(where: { $0.id == item.id }) else { return }
        library[i].archived.toggle()
        let updated = library[i]
        persist(updated)
        if take.id == item.id {
            if let next = activeTakes.first { open(next) }
            else { open(.demo) }
        }
        notify(updated.archived ? "已移入归档，可在录音库找回" : "已还原到录音库")
    }

    func togglePlay() {
        guard !busy else { return }
        if capturing { finish(); return }
        if isPlaying { pause(); return }
        guard ensureAudio() else { return }
        resetSound()
        if position >= take.duration - 0.001 { position = 0 }
        chase()
        hands.replay(to: audio.send)
        playOffset = position
        startTick = mach_absolute_time()
        mode = .playing
        syncMetronome()
        runClock()
        advance()
    }

    private func chase() {
        nextEvent = 0
        hands = Hands()
        while nextEvent < take.events.count && take.events[nextEvent].time < position {
            hands.apply(take.events[nextEvent])
            nextEvent += 1
        }
    }

    func pause() {
        guard isPlaying else { return }
        haltClock()
        resetSound()
        mode = .paused
        metronome.stop()
    }

    func seek(_ seconds: Double) {
        guard !capturing && !busy else { return }
        let was = isPlaying
        if was { pause() }
        position = min(take.duration, max(0, seconds))
        mode = position == 0 ? .ready : .paused
        if was && position < take.duration { togglePlay() }
    }

    func escape() {
        if capturing { finish() }
        else { pause(); seek(0); resetSound() }
    }

    private func resetSound() {
        releaseJob?.cancel()
        hands = Hands()
        heldCodes.removeAll()
        shift = false
        audio.silence()
        objectWillChange.send()
    }

    private func runClock() {
        haltClock()
        let timer = Timer(timeInterval: isPlaying ? 0.003 : 1 / 30, repeats: true) { [weak self] _ in self?.advance() }
        timer.tolerance = isPlaying ? 0.0005 : 0.003
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
    private func haltClock() { timer?.invalidate(); timer = nil }

    private func advance(restoringTone: Bool = false) {
        let now = mach_absolute_time()
        let time = HostTime.elapsed(startTick, now)
        if isPlaying {
            position = min(take.duration, playOffset + time)
            while nextEvent < take.events.count && take.events[nextEvent].time <= position {
                let e = take.events[nextEvent]
                hands.apply(e)
                if !restoringTone { audio.send(e) }
                nextEvent += 1
            }
            // Fold events due during loading into Hands first. A note that
            // ended during the swap stays silent, and a new attack plays once.
            if restoringTone && position < take.duration { hands.replay(to: audio.send) }
            if position >= take.duration {
                haltClock()
                for e in hands.endings(at: position) { audio.send(e) }
                hands = Hands()
                mode = .ready
                if cycle && take.duration > 0.08 {
                    position = 0
                    togglePlay()
                    return
                }
                metronome.stop()
                let job = DispatchWorkItem { [weak self] in
                    guard let self, self.mode == .ready, self.hands.pressed.isEmpty else { return }
                    self.audio.silence()
                }
                releaseJob = job
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: job)
            }
        } else if mode == .recording {
            position = time
            if time >= MIDIFile.maxDuration { finish(); return }
            if time - lastSave >= 4 || lastSave < 0 {
                take.duration = min(MIDIFile.maxDuration, max(time, take.events.last?.time ?? 0))
                persist(take)
                lastSave = time
            }
        }
        if HostTime.elapsed(lastPaint, now) >= 1.0/40 || !isPlaying {
            objectWillChange.send()
            lastPaint = now
        }
    }

    func handleKeyEvent(_ event: NSEvent) -> Bool {
        let code = event.keyCode
        if event.type == .keyUp, let note = heldCodes.removeValue(forKey: code) {
            virtual(note, down: false)
            return true
        }
        guard !blocked && problem == nil else { return false }
        if event.type == .flagsChanged {
            guard canType, code == 56 || code == 60 else { return false }
            let down = event.modifierFlags.contains(.shift)
            if shift != down { sustain(down) }
            return false
        }
        guard event.type == .keyDown, event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        if event.isARepeat { return [49,15,8,11,6,7,53].contains(code) || Keys.map[code] != nil }
        switch code {
        case 15: recordButton()
        case 49: togglePlay()
        case 53: escape()
        case 8: cycle.toggle()
        case 11: click.toggle()
        case 6,7:
            guard canType else { return false }
            octave = min(6, max(1, octave + (code == 6 ? -1 : 1)))
        default:
            guard canType, let n = Keys.map[code], heldCodes[code] == nil else { return false }
            let note = UInt8((octave + 1) * 12 + n)
            heldCodes[code] = note
            virtual(note, down: true)
        }
        return true
    }

    func virtual(_ note: UInt8, down: Bool) {
        guard canType else { return }
        receive(mach_absolute_time(), down ? 0x90 : 0x80, note, down ? UInt8(typingVelocity) : 0)
    }
    func sustain(_ down: Bool) {
        guard canType else { return }
        shift = down
        receive(mach_absolute_time(), 0xB0, 64, down ? 127 : 0)
    }

    func focusLost() {
        guard selected == nil && !isPlaying else { return }
        for event in hands.endings(at: 0) { receive(mach_absolute_time(), event.status, event.data1, event.data2) }
        heldCodes.removeAll()
        shift = false
    }
    func help() {
        guard !capturing else { return }
        if isPlaying { pause() }
        resetSound()
        showHelp = true
    }

    func notify(_ text: String) {
        notices?.cancel()
        message = text
        let job = DispatchWorkItem { [weak self] in self?.message = nil }
        notices = job
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.2, execute: job)
    }
}

extension Studio {
    func importPackPanel() {
        guard !blocked && !capturing else { return }
        let panel = NSOpenPanel()
        panel.title = "导入音色包"
        panel.message = "选择下载的 PianoLog 音色包（.pianopack），可一次选择多个。"
        panel.prompt = "导入"
        panel.allowedContentTypes = [UTType(filenameExtension: "pianopack") ?? .data]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        importPacks(panel.urls)
    }

    // The file menu and Finder share one serial import path. Each pack commits
    // independently, so a bad file does not roll back the rest of a selection.
    func importPacks(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        guard !capturing && !blocked else {
            notify(capturing ? "请停止录音后再导入音色包" : "请完成当前操作后再导入音色包")
            return
        }
        guard let resources = Bundle.main.resourceURL else {
            problem = "找不到钢琴音色清单，请重新下载 PianoLog。"
            return
        }
        if isPlaying { pause() } else { resetSound() }
        message = nil
        packProgress = (0, "正在检查音色包…")
        io.async { [weak self] in
            var installed = [PianoTone]()
            var failures = [String]()
            for (index, url) in urls.enumerated() {
                do {
                    var lastPercent = -1
                    let bank = try BankCache.install(pack: url, resources: resources,
                                                     destination: PianoTone.installedDirectory) { fraction, name in
                        let total = (Double(index) + fraction) / Double(urls.count)
                        let percent = Int(total * 100)
                        guard percent != lastPercent else { return }
                        lastPercent = percent
                        let label = PianoTone.allCases.first { $0.resource == name }?.title ?? name
                        let detail = urls.count > 1 ? "\(index + 1) / \(urls.count)   \(label)" : label
                        DispatchQueue.main.async {
                            self?.packProgress = (total, detail)
                        }
                    }
                    if let tone = PianoTone.allCases.first(where: { $0.resource == bank }) {
                        installed.append(tone)
                    }
                } catch {
                    failures.append("\(url.lastPathComponent)\n\(error.localizedDescription)")
                }
            }
            DispatchQueue.main.async { [installed, failures] in
                guard let self else { return }
                PianoTone.reload()
                self.packProgress = nil
                if let last = installed.last {
                    self.selectTone(last)
                    if self.tone == last {
                        self.notify("已导入 \(installed.count) 个音色包，当前使用 \(last.title)")
                    }
                }
                if !failures.isEmpty {
                    let summary = "\(failures.count) 个音色包导入失败"
                    let detail = failures.prefix(4).joined(separator: "\n\n")
                    self.problem = [self.problem, summary, detail].compactMap { $0 }.joined(separator: "\n\n")
                }
            }
        }
    }

    func importPanel() {
        guard !blocked && !capturing else { return }
        if isPlaying { pause() }
        resetSound()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.midi]
        panel.allowsMultipleSelection = false
        panel.prompt = "导入"
        panel.message = "选择钢琴 MIDI 文件。导入后会在录音库里保存一份演奏副本。"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importMIDI(url)
    }

    func importMIDI(_ url: URL) {
        guard !capturing && !busy else { return }
        importing = true
        io.async { [weak self] in
            let result = Result { () -> Take in
                let file = try FileHandle(forReadingFrom: url)
                defer { try? file.close() }
                let data = try file.read(upToCount: MIDIFile.maxFileBytes + 1) ?? Data()
                let content = try MIDIFile.decode(data)
                guard content.events.contains(where: { $0.attack }) else {
                    throw NSError(domain: "PianoLog", code: 1, userInfo: [NSLocalizedDescriptionKey:"这个 MIDI 文件没有可以演奏的音符。"])
                }
                let name = content.title ?? url.deletingPathExtension().lastPathComponent
                return Take(title: String(name.prefix(60)), source: "MIDI 文件", bpm: content.bpm,
                            duration: max(0.06, content.duration), events: content.events,
                            marks: content.marks.isEmpty ? nil : content.marks)
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.importing = false
                switch result {
                case .success(let value):
                    self.library.insert(value, at: 0)
                    self.open(value)
                    self.persist(value)
                    self.notify("已导入 MIDI")
                case .failure(let error): self.problem = error.localizedDescription
                }
            }
        }
    }

    func exportPanel(_ option: ExportMode) {
        guard !blocked && !capturing else { return }
        if isPlaying { pause() }
        resetSound()
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "导出到这里"
        let suffix = option == .both ? ".mid 和 .wav" : (option == .midi ? ".mid" : ".wav")
        panel.message = "导出《\(take.filename)》的 \(suffix) 文件。若有重名，自动在文件名后加序号。"
        if option != .midi { panel.message += "\nWAV 使用「\(tone.title)」音色。" }
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        export(option, folder: folder)
    }

    func export(_ option: ExportMode, folder: URL) {
        guard !capturing && !busy else { return }
        let item = take
        let exportTone = tone
        exportProgress = 0
        lastExport = []
        io.async { [weak self] in
            let result = Result {
                try TakeStore.export(item, mode: option, folder: folder, tone: exportTone) { progress in
                    DispatchQueue.main.async { self?.exportProgress = progress }
                }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.exportProgress = nil
                switch result {
                case .success(let urls):
                    self.lastExport = urls
                    let format = option == .both ? "MIDI 和 WAV" : (option == .midi ? "MIDI" : "WAV")
                    self.notify("已导出 " + format)
                case .failure(let error): self.problem = error.localizedDescription
                }
            }
        }
    }
}

extension Studio {
    private func updateLevel() {
        audio.volume = muted ? 0 : Float(volume * trackLevel)
        metronome.volume = Float(volume) * 0.55
    }

    private func syncMetronome() {
        guard click && (isPlaying || capturing) else { metronome.stop(); return }
        do { try metronome.start(bpm: take.bpm, offset: position, meters:grid.sections.map { ($0.start,$0.beats,$0.denominator) }) }
        catch {
            click = false
            problem = "节拍器启动失败。\n" + error.localizedDescription
        }
    }

    var activeMeter: MeterGrid.Section { grid.section(at:position) }
    var barDuration: Double { activeMeter.duration }
    var beatPosition: String {
        let location = activeMeter.position(position)
        return String(format: "%03d  %d", location.bar, location.beat)
    }
    var keyName: String? {
        guard let marker = take.marks?.last(where:{ $0.type == 0x59 && $0.time <= position + 1e-8 }),
              marker.bytes.count == 2 else { return nil }
        let index = Int(Int8(bitPattern:marker.bytes[0]))+7
        guard (0...14).contains(index) else { return nil }
        let keys = marker.bytes[1] == 0
            ? ["C♭","G♭","D♭","A♭","E♭","B♭","F","C","G","D","A","E","B","F♯","C♯"]
            : ["A♭","E♭","B♭","F","C","G","D","A","E","B","F♯","C♯","G♯","D♯","A♯"]
        return keys[index] + (marker.bytes[1] == 0 ? " 大调" : " 小调")
    }

    func updateTempo(_ bpm: Int) {
        guard mode != .recording && !isPlaying else { return }
        take.bpm = min(300, max(30,bpm))
        grid = MeterGrid(bpm:take.bpm,marks:take.marks)
        if let i = library.firstIndex(where: { $0.id == take.id }) {
            library[i] = take
            persist(take)
        }
        syncMetronome()
        objectWillChange.send()
    }

    func selectNote(_ index: Int?) {
        guard !capturing else { return }
        selectedNote = index
        guard let index, score.notes.indices.contains(index) else { return }
        let note = score.notes[index]
        editPitch = note.pitch
        editVelocity = note.velocity
        showInspector = true
    }

    // Create a new take for the edit. The source, including all raw controls, stays intact.
    func saveNoteCopy() {
        guard let index = selectedNote, score.notes.indices.contains(index), !busy, !capturing else { return }
        let note = score.notes[index]
        guard (0...127).contains(editPitch), (1...127).contains(editVelocity),
              note.pitch != editPitch || note.velocity != editVelocity else { return }
        let channel = take.events[note.attackIndex].channel
        var copy = take
        if note.pitch != editPitch {
            guard let off = note.releaseIndex else {
                problem = "此音符没有单独的松键消息，可单独调整力度。"
                return
            }
            if score.notes.contains(where: { bar in
                bar.pitch == editPitch && take.events[bar.attackIndex].channel == channel
                && bar.start < (note.end ?? take.duration) && (bar.end ?? take.duration) > note.start
            }) {
                problem = "这个音高与同一通道上已有的音符重叠，请换一个音高。"
                return
            }
            copy.events[off].data1 = UInt8(editPitch)
            copy.events[note.attackIndex].data1 = UInt8(editPitch)
        }
        copy.events[note.attackIndex].data2 = UInt8(editVelocity)
        copy.id = UUID()
        copy.created = Date()
        copy.archived = false
        copy.title = String(take.title.prefix(54)) + " · 副本"
        if take.isDemo { copy.source = "示例编辑" }
        library.insert(copy, at: 0)
        open(copy)
        persist(copy, announce: true)
    }
}

/// Constant-tempo reference grid with a new bar at each time signature.
struct MeterGrid {
    struct Section {
        let start: Double
        let firstBar: Int
        let beats: Int
        let denominator: Int
        let beatLength: Double
        var duration: Double { Double(beats) * beatLength }
        var label: String { "\(beats)/\(denominator)" }
        func position(_ seconds: Double) -> (bar: Int, beat: Int, fraction: Double) {
            let amount = max(0,seconds-start) / beatLength
            let n = Int(amount+0.0000001)
            return (firstBar+n/beats,1+n%beats,max(0,amount-Double(n)))
        }
    }
    var sections: [Section]
    init(bpm: Int, marks: [ScoreMark]? = nil) {
        let q = (60_000_000.0/Double(max(1,bpm))).rounded()/1_000_000
        var current = Section(start:0,firstBar:1,beats:4,denominator:4,beatLength:q)
        var list = [current]
        for item in marks ?? [] where item.type == 0x58 {
            guard item.time >= current.start, item.time <= MIDIFile.maxDuration,
                  item.bytes.count == 4, item.bytes[0] > 0, item.bytes[1] <= 7 else { continue }
            let d = 1 << Int(item.bytes[1])
            let bars = Int(ceil((item.time-current.start) / current.duration - 1e-7))
            current = Section(start:item.time,firstBar:current.firstBar+bars,beats:Int(item.bytes[0]),
                              denominator:d,beatLength:q*4/Double(d))
            if list.last!.start == current.start { list[list.count-1] = current }
            else { list.append(current) }
        }
        sections = list
    }
    func section(at t:Double) -> Section {
        var lo = 0, hi = sections.count
        while lo+1 < hi {
            let mid = (lo+hi)/2
            if sections[mid].start <= t+1e-8 { lo = mid } else { hi = mid }
        }
        return sections[lo]
    }
    func jump(from t:Double, by bars:Int) -> Double {
        let s = section(at:t), here = s.position(t)
        let goal = max(1,here.bar+bars)
        if here.bar+bars < 1 { return 0 }
        let target = sections.last(where: { $0.firstBar <= goal }) ?? sections[0]
        let beat = Double(min(here.beat,target.beats) - 1) + here.fraction
        return target.start + Double(goal-target.firstBar)*target.duration + beat*target.beatLength
    }
}
