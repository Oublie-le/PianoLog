import AppKit
import AVFoundation
import CoreMIDI

/// Run with a local scratch folder as the only argument. This test uses a hidden
/// window, a muted playback engine, and no MIDI destinations or hardware ports.
@main
struct StudioTest {
    struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ message: String) { description = message }
    }

    static func require(_ ok: Bool, _ message: String) throws {
        if !ok { throw Failure(message) }
    }

    static func wait(_ label: String, until condition: () -> Bool) throws {
        let end = Date().addingTimeInterval(4)
        while !condition() && Date() < end {
            RunLoop.main.run(until: Date().addingTimeInterval(0.005))
        }
        try require(condition(), "Timeout: \(label)")
    }

    static func emit(_ source: MIDIEndpointRef, _ tick: UInt64, _ words: [UInt32]) throws {
        try require(MIDIGetNumberOfSources() == 1 && MIDIGetSource(0) == source,
                    "Other MIDI input detected. Refusing to emit test messages.")
        var list = MIDIEventList()
        try withUnsafeMutablePointer(to: &list) { ptr in
            let initial = MIDIEventListInit(ptr, ._1_0)
            let packet: UnsafeMutablePointer<MIDIEventPacket>? = words.withUnsafeBufferPointer { buffer in
                MIDIEventListAdd(ptr, MemoryLayout<MIDIEventList>.size, initial, tick,
                                 buffer.count, buffer.baseAddress!)
            }
            try require(packet != nil, "Cannot construct MIDI packet")
            try require(MIDIReceivedEventList(source, ptr) == noErr, "Virtual source send failed")
        }
    }

    static func verifyExport(_ take: Take, in folder: URL) throws {
        var done = 0.0
        let urls = try TakeStore.export(take, mode: .both, folder: folder) { done = $0 }
        try require(done == 1 && urls.map(\.pathExtension) == ["mid", "wav"], "Missing exports")
        let decoded = try MIDIFile.decode(Data(contentsOf: urls[0]))
        try require(!decoded.events.isEmpty && decoded.events.count == take.events.count, "MIDI count")
        for (a, b) in zip(decoded.events, take.events) {
            try require(a.at(0) == b.at(0) && abs(a.time - b.time) <= 0.0001, "MIDI round trip")
        }
        let file = try AVAudioFile(forReading: urls[1])
        try require(file.processingFormat.sampleRate == 48_000 && file.processingFormat.channelCount == 2
                    && file.length > Int64(take.duration * 48_000), "WAV length / format")
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 16_384)!
        try file.read(into: buffer)
        let pcm = UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength))
        try require(pcm.contains { abs($0) > 0.0001 }, "WAV is silent despite a recorded note")
    }

    static func saved(_ studio: Studio) throws -> Take {
        try wait("final write") { !studio.isSaving }
        let disk = try studio.store.load()
        try require(disk.warnings.isEmpty && disk.takes.count == studio.library.count, "Library mismatch")
        guard let copy = disk.takes.first(where: { $0.id == studio.take.id }) else {
            throw Failure("Saved take missing")
        }
        try require(copy.events == studio.take.events && !copy.draft && copy.duration == studio.take.duration,
                    "Disk events or duration mismatch")
        return copy
    }

    static func runMIDI(_ studio: Studio, _ folder: URL) throws {
        var client = MIDIClientRef()
        try require(MIDIClientCreateWithBlock("PianoLog Studio Test" as CFString, &client, nil) == noErr,
                    "MIDI client")
        defer { MIDIClientDispose(client) }
        var source = MIDIEndpointRef()
        let name = "PianoLog Loop \(ProcessInfo.processInfo.processIdentifier)"
        try require(MIDISourceCreateWithProtocol(client, name as CFString, ._1_0, &source) == noErr,
                    "Virtual MIDI input")
        defer { if source != 0 { MIDIEndpointDispose(source) } }
        var id: Int32 = 0
        try require(MIDIObjectGetIntegerProperty(source, kMIDIPropertyUniqueID, &id) == noErr,
                    "Missing source ID")
        try wait("automatic input selection") { studio.selected == id && studio.inputName.contains(name) }
        studio.choose(nil)
        try require(studio.canType, "Keyboard not selected")
        studio.choose(id)
        try require(studio.selected == id && !studio.canType, "Manual selection")
        studio.recordButton()
        try require(studio.mode == .armed, "Arming failed")

        // Backdated host ticks let the test verify recorded spacing independently
        // from main-loop scheduling and the wall clock on the test machine.
        func ticks(_ seconds: Double) -> UInt64 { UInt64((seconds / HostTime.scale).rounded()) }
        let start = mach_absolute_time() - ticks(0.6)
        try emit(source, start - ticks(0.05), [0x20B34065])
        try wait("pre-roll CC64 through Studio.input.onEvent") { studio.hands.pedal == 101 }
        try require(studio.mode == .armed, "Pedal alone started a take")
        try emit(source, start, [0x20933C5B, 0x20934046])
        try emit(source, start + ticks(0.2), [0x20833C29, 0x20934000])
        try emit(source, start + ticks(0.4), [0x20B34000])
        try wait("MIDI capture") { studio.take.events.count >= 6 }
        try require(studio.mode == .recording && studio.score.notes.count == 2, "Attack / roll")
        studio.recordButton()
        try require(studio.mode == .ready && studio.library.count == 1, "Stop or save failed")
        let copy = try saved(studio)
        let expected: [PianoEvent] = [
            .init(time: 0, status: 0xB3, data1: 64, data2: 101),
            .init(time: 0, status: 0x93, data1: 60, data2: 91),
            .init(time: 0, status: 0x93, data1: 64, data2: 70),
            .init(time: 0.2, status: 0x83, data1: 60, data2: 41),
            .init(time: 0.2, status: 0x93, data1: 64, data2: 0),
            .init(time: 0.4, status: 0xB3, data1: 64, data2: 0)
        ]
        try require(copy.source.contains(name) && copy.events.count == expected.count, "Source or count")
        for (a, b) in zip(copy.events, expected) {
            try require(a.at(0) == b.at(0) && abs(a.time - b.time) < 0.000001, "MIDI bytes or host ticks")
        }
        try verifyExport(copy, in: folder)

        studio.togglePlay()
        try wait("muted playback") { studio.isPlaying && studio.position > 0.01 }
        studio.pause()
        try require(studio.mode == .paused && studio.hands.pressed.isEmpty, "Pause failed")
        studio.seek(0.3)
        studio.togglePlay()
        try require(studio.isPlaying && studio.hands.sustained.count == 2, "Seek under sustain")
        studio.escape()
        try require(studio.mode == .ready && studio.position == 0, "Transport reset failed")

        studio.arm()
        try emit(source, mach_absolute_time(), [0x20934154, 0x20B3407F])
        try wait("held note") { studio.mode == .recording && studio.hands.pedal == 127 }
        try require(MIDIEndpointDispose(source) == noErr, "Cannot disconnect test source")
        source = 0
        try wait("automatic stop after unplug") { studio.selected == nil && studio.mode == .ready }
        let unplugged = try saved(studio)
        try require(unplugged.events.count == 4 && unplugged.events[2].release
                    && unplugged.events[3].control && unplugged.events[3].data2 == 0,
                    "Unplug did not release note and pedal")
        try require(studio.hands.pressed.isEmpty && studio.hands.pedal == 0, "Stuck key or pedal")
        print("PASS Studio CoreMIDI: selection, first note, CC64, timestamps, MIDI + WAV, playback, seek, unplug")
    }

    static func verifyPlaybackSwitch(_ studio: Studio) throws {
        // The same key is held on channel 2 and sustained on channel 1.
        // This in-memory take leaves the recorded keyboard test untouched.
        let probe = Take(title:"换琴测试", source:"测试", duration:18, events:[
            .init(time:0, status:0xB0, data1:64, data2:100),
            .init(time:0, status:0x90, data1:72, data2:78),
            .init(time:0.1, status:0x80, data1:72, data2:0),
            .init(time:0.2, status:0x91, data1:72, data2:61),
            .init(time:15, status:0xB0, data1:64, data2:0),
            .init(time:15.1, status:0x81, data1:72, data2:0)
        ])
        let original = studio.tone
        let alternate: PianoTone = original == .system ? .concert : .system
        studio.monitor = false
        studio.open(probe)
        studio.seek(1)
        studio.togglePlay()
        let tick = mach_absolute_time()
        let initial = studio.position
        let tones = PianoTone.allCases.filter(\.available)
        for next in tones where next != studio.tone {
            let before = studio.position
            studio.selectTone(next)
            let elapsed = HostTime.elapsed(tick)
            try require(studio.tone == next && studio.problem == nil && studio.isPlaying && !studio.monitor,
                        "Playing tone switch failed for \(next.title)")
            try require(studio.position >= before && abs(studio.position - initial - elapsed) < 0.15,
                        "Playback clock changed while switching \(next.title)")
            try require(studio.hands.pedal == 100 && studio.hands.pressed == [200:61] &&
                        studio.hands.sustained == [72:78], "Channel, key or pedal state lost")
        }
        studio.seek(14.9)
        studio.selectTone(studio.tone == original ? alternate : original)
        try wait("release after instrument change") { studio.position > 15.12 }
        try require(studio.isPlaying && studio.hands.pedal == 0 && studio.hands.pressed.isEmpty &&
                    studio.hands.sustained.isEmpty, "A key or pedal stuck after switching")
        studio.pause()
        let paused = studio.position
        studio.selectTone(studio.tone == original ? alternate : original)
        try require(studio.mode == .paused && studio.position == paused && studio.take.id == probe.id &&
                    studio.take.events == probe.events, "Paused switch changed position or MIDI")
        studio.selectTone(original)
        studio.monitor = true
        print("PASS playing and paused tone switch, \(tones.count) tones, timeline, pedal, MIDI and releases")
    }

    static func run() throws {
        let beat = 0.857143
        let grid = MeterGrid(bpm:70,marks:[.init(time:0,type:0x58,bytes:[4,2,24,8]),.init(time:200*beat,type:0x58,bytes:[3,2,24,8])])
        precondition(grid.section(at:199.99*beat).label == "4/4")
        for bar in 51...54 {
            let time = Double(200+3*(bar-51))*beat
            let m = grid.section(at:time)
            precondition(m.label=="3/4" && m.position(time).bar==bar && m.position(time).beat==1)
        }
        precondition(abs(grid.jump(from:200*beat,by:-1) - 196*beat) < 0.000001)
        print("PASS changing meter and bar navigation")
        guard CommandLine.arguments.count == 2 else { throw Failure("Usage: StudioTest SCRATCH_FOLDER") }
        let scratch = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        _ = NSApplication.shared
        _ = NSApp.setActivationPolicy(.prohibited)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 160),
                              styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let studio = Studio(store: TakeStore(folder: scratch.appendingPathComponent("Takes")))
        studio.volume = 0
        studio.start(window)
        defer { studio.shutdown(); window.close() }
        try require(studio.problem == nil, studio.problem ?? "Startup failed")
        let output = scratch.appendingPathComponent("Exports")
        for sound in [PianoTone.system, .soft, .concert] where sound.available {
            studio.selectTone(sound)
            try require(studio.tone == sound && studio.problem == nil, "Instrument change failed")
        }
        let isolated = MIDIGetNumberOfSources() == 0 &&
            ProcessInfo.processInfo.environment["PIANOLOG_SKIP_VIRTUAL_MIDI"] != "1"
        if isolated { try runMIDI(studio, output) }
        else { print("SKIP CoreMIDI simulation: isolation not requested or unavailable") }

        studio.choose(nil)
        let previous = studio.take.id
        studio.arm()
        studio.finish()
        try require(studio.take.id == previous, "Empty take displaced the original")
        studio.arm()
        let currentTone = studio.tone
        let alternate: PianoTone = currentTone == .system ? .concert : .system
        studio.selectTone(alternate)
        try require(studio.tone == currentTone, "Tone changed while armed")
        studio.sustain(true)
        studio.virtual(72, down: true)
        let captured = studio.take.events
        studio.selectTone(alternate)
        try require(studio.mode == .recording && studio.tone == currentTone && studio.take.events == captured &&
                    studio.hands.pedal == 127 && studio.hands.pressed[72] != nil, "Recording interrupted by tone switch")
        RunLoop.main.run(until: Date().addingTimeInterval(0.12))
        studio.focusLost()
        studio.finish()
        let copy = try saved(studio)
        try require(copy.events.count == 4 && copy.events[1].attack && copy.events[2].release
                    && copy.events.last?.data2 == 0, "Keyboard lost focus with active keys")
        if !isolated { try verifyExport(copy, in: output) }
        if PianoTone.concert.available { try verifyPlaybackSwitch(studio) }
        try require(studio.library.first?.events == copy.events, "Instrument change modified the saved recording")
        print("PASS armed and recording tone lock, unchanged recording")
        try require(!window.isVisible && studio.volume == 0 && studio.problem == nil, "UI or audio state")
        print("PASS Studio keyboard: cancel, focus loss, save, reload | \(scratch.path)")
    }

    static func main() {
        do { try run() }
        catch {
            FileHandle.standardError.write(Data("StudioTest failed: \(error)\n".utf8))
            exit(1)
        }
    }
}
