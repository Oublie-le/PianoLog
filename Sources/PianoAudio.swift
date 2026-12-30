import Foundation
import AVFoundation
import AudioToolbox

enum PianoTone: String, CaseIterable, Identifiable {
    case concert, soft, steinway, kawai, headroom, knight, uprightY, system
    var id: String { rawValue }
    var title: String {
        switch self {
        case .concert: return "Yamaha C5"
        case .soft: return "C5 · 柔和"
        case .steinway: return "Steinway B 1895"
        case .kawai: return "Kawai 三角"
        case .headroom: return "Yamaha C3"
        case .knight: return "Knight 立式"
        case .uprightY: return "Yamaha 立式"
        case .system: return "系统三角钢琴"
        }
    }
    var subtitle: String {
        switch self {
        case .concert: return "Salamander · 16 层力度"
        case .soft: return "Salamander · 轻触与厅堂混响"
        case .steinway: return "VCSL · 独立延音踏板采样"
        case .kawai: return "VCSL · 4 层力度"
        case .headroom: return "Headroom Piano · 双话筒"
        case .knight: return "VCSL · Knight 立式钢琴"
        case .uprightY: return "VCSL · VS Upright No. 1"
        case .system: return "macOS · Acoustic Grand"
        }
    }
    var resource: String {
        switch self {
        case .concert, .soft: return "Salamander"
        case .steinway: return "Steinway"
        case .kawai: return "Kawai"
        case .headroom: return "Headroom"
        case .knight: return "Knight"
        case .uprightY: return "UprightY"
        case .system: return "gs_instruments"
        }
    }
    // Fixed per-instrument compensation. Performance dynamics stay intact.
    var trim: Float {
        switch self {
        case .concert: return 0
        case .soft: return 7.6
        case .steinway: return -5.4
        case .kawai: return -2
        case .headroom: return 4.9
        case .knight: return -2.7
        case .uprightY: return -3.25
        case .system: return 8
        }
    }
    var upright: Bool { self == .knight || self == .uprightY }
    static let systemURL = URL(fileURLWithPath:
        "/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls")
    // Only a full build ships the FLAC directory. Both editions ship manifests.
    static let cacheDirectory: URL? = {
        guard let resources = Bundle.main.resourceURL,
              FileManager.default.fileExists(atPath: resources.appendingPathComponent("Pianos").path),
              Bundle.main.url(forResource: "Banks", withExtension: "json") != nil else { return nil }
        return URL.cachesDirectory.appendingPathComponent("studio.pianolog.recorder/Banks-1.3", isDirectory: true)
    }()

    // A downloaded pack can be discarded once installed. Keep its decoded bank
    // in Application Support so system cache eviction won't remove the instrument.
    static let installedDirectory: URL = {
        if let cacheDirectory { return cacheDirectory }
        if Bundle.main.bundleIdentifier == nil,
           let path = ProcessInfo.processInfo.environment["PIANOLOG_INSTRUMENTS"] {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return URL.applicationSupportDirectory.appendingPathComponent("PianoLog/Banks-1", isDirectory: true)
    }()

    private static func discover() -> [PianoTone: URL] {
        var result = [PianoTone: URL]()
        let cli = Bundle.main.bundleIdentifier == nil
        let env = ProcessInfo.processInfo.environment
        for tone in Self.allCases {
            let file = tone.resource + ".bank"
            let location: URL
            if tone == .system {
                location = systemURL
            } else if let bundled = Bundle.main.url(forResource: tone.resource, withExtension: "bank") {
                location = bundled
            } else if cli, let path = env["PIANOLOG_BANK"] {
                let base = URL(fileURLWithPath: path)
                location = tone.resource == "Salamander" ? base : base.deletingLastPathComponent().appendingPathComponent(file)
            } else if !cli || env["PIANOLOG_INSTRUMENTS"] != nil {
                location = installedDirectory.appendingPathComponent(file)
            } else { continue }
            if FileManager.default.isReadableFile(atPath: location.path) { result[tone] = location }
        }
        return result
    }

    // Refresh after installs. The picker and the offline exporter may look up
    // instruments on different queues. The audio callback never consults paths.
    private static let pathLock = NSLock()
    private static var paths = discover()
    static func reload() {
        let refreshed = discover()
        pathLock.withLock { paths = refreshed }
    }
    var url: URL? { Self.pathLock.withLock { Self.paths[self] } }
    var available: Bool { url != nil }
    static var preferred: Self { PianoTone.concert.available ? .concert : .system }
}

/// The render block holds the player until AVAudioEngine has released its source.
/// No Swift collection edits, locks or file decoding happen on the audio callback.
private final class GrandPlayer {
    private let piano: OpaquePointer
    private let soft: Bool

    init(tone: PianoTone) throws {
        guard let url = tone.url, let piano = PLGrandCreate(url.path) else {
            throw PianoSoundError.missingPiano(tone.title)
        }
        self.piano = piano
        soft = tone == .soft
    }

    deinit { PLGrandDestroy(piano) }

    func source(_ format: AVAudioFormat) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { [self] _, _, frames, buffers in
            let list = UnsafeMutableAudioBufferListPointer(buffers)
            guard list.count == 2, let l = list[0].mData, let r = list[1].mData else { return kAudio_ParamError }
            PLGrandRender(piano, l.assumingMemoryBound(to: Float.self),
                          r.assumingMemoryBound(to: Float.self), frames)
            return noErr
        }
    }

    func send(_ event: PianoEvent) {
        var velocity = event.data2
        // Only the sound generator uses this softer touch curve. MIDI is unchanged.
        if soft && (event.status & 0xf0) == 0x90 && velocity > 0 {
            velocity = UInt8(max(1, (Int(velocity) * 68 + 50) / 100))
        }
        PLGrandSend(piano, event.status, event.data1, velocity)
    }

    func stop(immediate: Bool) { PLGrandStop(piano, immediate ? 1 : 0) }
}

/// All live operations run on the same thread. A bounce has its own independent graph.
final class PianoAudio {
    private var live: PianoGraph?
    private var tone: PianoTone = .preferred

    func select(_ next: PianoTone) throws {
        guard next != tone else { return }
        if live != nil {
            // Start the replacement before releasing the old piano so a failed
            // load never leaves the current instrument unusable.
            let new = try PianoGraph(channels: Array(0..<16), offline: false, tone: next)
            new.setVolume(volume)
            try new.start()
            live?.releaseAll(immediate: true)
            live = new
        }
        tone = next
    }

    var volume: Float = 0.8 {
        didSet { live?.setVolume(volume) }
    }

    func start() throws {
        if live == nil { live = try PianoGraph(channels: Array(0..<16), offline: false, tone: tone) }
        live?.setVolume(volume)
        try live?.start()
    }

    func send(_ event: PianoEvent) {
        guard let live else { return }
        // A change of output device can stop an otherwise healthy engine.
        if !live.engine.isRunning { try? live.start() }
        live.play(event)
    }

    func silence() { live?.releaseAll(immediate: true) }

    /// Streams a stereo 24-bit PCM WAV, including a release after the end of the take.
    /// Progress runs on the calling thread. Pass a URL selected for writing.
    static func render(events: [PianoEvent], duration: Double, to url: URL, tone: PianoTone = .preferred,
                       progress: @escaping (Double) -> Void) throws {
        let rate = PianoGraph.rate
        let tail = 1.5
        guard duration.isFinite, duration >= 0,
              events.allSatisfy({ $0.time.isFinite && $0.time >= 0 }) else {
            throw PianoSoundError.badTime
        }
        let ordered = events.sorted { $0.time < $1.time }
        let length = max(duration, ordered.last?.time ?? 0)
        // RIFF/WAVE uses 32-bit chunk sizes. Reserve space for file headers.
        guard (length + tail) * rate * 6 < Double(UInt32.max) - 8192 else {
            throw PianoSoundError.tooLong
        }
        let channels = Set(ordered.map { Int($0.status & 15) }).union([0]).sorted()
        let graph = try PianoGraph(channels: channels, offline: true, tone: tone)
        try graph.start()
        defer { graph.engine.stop() }

        guard let pcm = AVAudioPCMBuffer(pcmFormat: graph.engine.manualRenderingFormat,
                                         frameCapacity: PianoGraph.blockSize) else {
            throw PianoSoundError.render
        }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate,
            AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 24,
            AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false, AVAudioFileTypeKey: kAudioFileWAVEType
        ]
        let end = Int64((length * rate).rounded())
        let total = end + Int64(tail * rate)
        progress(0)
        try autoreleasepool {
            let file = try AVAudioFile(forWriting: url, settings: settings,
                                       commonFormat: .pcmFormatFloat32, interleaved: false)
            defer { if #available(macOS 15.0, *) { file.close() } }
            var position: Int64 = 0
            var percent: Int64 = 0

            // End each block at the next MIDI event, including events falling
            // between consecutive samples. No quantization to the buffer size.
            func advance(to target: Int64) throws {
                var retries = 0
                while position < target {
                    let frames = AVAudioFrameCount(min(target - position, Int64(pcm.frameCapacity)))
                    switch try graph.engine.renderOffline(frames, to: pcm) {
                    case .success:
                        guard pcm.frameLength == frames else { throw PianoSoundError.render }
                        // Avoid a discontinuity when a long room tail reaches the WAV boundary.
                        if tone != .system, total - position < 14_400, let p = pcm.floatChannelData {
                            let start = max(0, Int(total - position) - 9_600)
                            if start < Int(frames) {
                                for i in start..<Int(frames) {
                                    let x = Float(total - position - Int64(i) - 1) / 9600
                                    let fade = x*x*(3-2*x)
                                    p[0][i] *= fade
                                    p[1][i] *= fade
                                }
                            }
                        }
                        try file.write(from: pcm)
                        position += Int64(frames)
                        retries = 0
                        let next = position * 100 / total
                        if next > percent && next < 100 {
                            progress(Double(next) / 100)
                            percent = next
                        }
                    case .cannotDoInCurrentContext where retries < 20:
                        retries += 1
                        Thread.sleep(forTimeInterval: 0.001)
                    default:
                        throw PianoSoundError.render
                    }
                }
            }
            for event in ordered {
                try advance(to: Int64((event.time * rate).rounded()))
                graph.play(event)
            }
            try advance(to: end)
            graph.releaseAll(immediate: false)
            try advance(to: total)
        }
        progress(1)
    }
}

private final class PianoGraph {
    static let rate = 48_000.0
    static let blockSize: AVAudioFrameCount = 4096
    let engine = AVAudioEngine()
    private var units = [AVAudioUnitSampler?](repeating: nil, count: 16)
    private var grand: GrandPlayer?

    init(channels: [Int], offline: Bool, tone: PianoTone) throws {
        guard tone.available else {
            throw tone == .system ? PianoSoundError.missingBank : PianoSoundError.missingPiano(tone.title)
        }
        let format = AVAudioFormat(standardFormatWithSampleRate: Self.rate, channels: 2)!
        if offline {
            try engine.enableManualRenderingMode(.offline, format: format,
                                                  maximumFrameCount: Self.blockSize)
        }
        let mix = AVAudioMixerNode()
        let limiter = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(
            componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_PeakLimiter,
            componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0,
            componentFlagsMask: 0))
        engine.attach(mix)
        engine.attach(limiter)
        engine.connect(mix, to: limiter, format: format)
        engine.connect(limiter, to: engine.mainMixerNode, format: format)
        // The system piano samples leave substantial headroom. Keep gain fixed
        // across takes, with a peak limiter for very dense or layered chords.
        limiter.auAudioUnit.parameterTree?.parameter(withAddress: AUParameterAddress(kLimiterParam_PreGain))?.value = tone.trim
        if offline { engine.mainMixerNode.outputVolume = 0.92 }
        if tone != .system {
            let player = try GrandPlayer(tone: tone)
            let source = player.source(format)
            let space = AVAudioUnitReverb()
            space.loadFactoryPreset(tone == .soft ? .mediumHall : (tone.upright ? .smallRoom : .mediumRoom))
            space.wetDryMix = tone == .soft ? 16 : (tone.upright ? 5 : 8)
            engine.attach(source)
            engine.attach(space)
            if tone == .soft {
                let eq = AVAudioUnitEQ(numberOfBands: 1)
                let shelf = eq.bands[0]
                shelf.filterType = .highShelf
                shelf.frequency = 3200
                shelf.gain = -2.5
                shelf.bypass = false
                engine.attach(eq)
                engine.connect(source, to: eq, format: format)
                engine.connect(eq, to: space, format: format)
            } else {
                engine.connect(source, to: space, format: format)
            }
            engine.connect(space, to: mix, format: format)
            grand = player
            return
        }
        // Apple's sampler shares controller state across channels. Independent
        // instances prevent one manual's pedal from releasing another's notes.
        for channel in channels {
            let sampler = AVAudioUnitSampler()
            engine.attach(sampler)
            engine.connect(sampler, to: mix, format: format)
            try sampler.loadSoundBankInstrument(at: PianoTone.systemURL, program: 0,
                                                bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB),
                                                bankLSB: UInt8(kAUSampler_DefaultBankLSB))
            units[channel] = sampler
        }
    }

    deinit { engine.stop() }

    func start() throws {
        if !engine.isRunning {
            engine.prepare()
            try engine.start()
        }
    }

    func setVolume(_ value: Float) {
        engine.mainMixerNode.outputVolume = max(0, min(1, value))
    }

    func play(_ event: PianoEvent) {
        if let grand { grand.send(event); return }
        guard let sampler = units[Int(event.status & 15)], event.data1 < 128, event.data2 < 128
        else { return }
        let a = event.data1, b = event.data2
        switch event.status & 0xf0 {
        case 0x80:
            sampler.stopNote(a, onChannel: 0)
        case 0x90:
            if b > 0 { sampler.startNote(a, withVelocity: b, onChannel: 0) }
            else { sampler.stopNote(a, onChannel: 0) }
        case 0xb0 where a != 0 && a != 32:
            sampler.sendController(a, withValue: b, onChannel: 0)
        case 0xe0:
            sampler.sendPitchBend(UInt16(a) | UInt16(b) << 7, onChannel: 0)
        case 0xa0:
            sampler.sendPressure(forKey: a, withValue: b, onChannel: 0)
        case 0xd0:
            sampler.sendPressure(a, onChannel: 0)
        default:
            // The original MIDI retains bank and program changes; preview stays piano.
            break
        }
    }

    func releaseAll(immediate: Bool) {
        if let grand { grand.stop(immediate: immediate); return }
        for case let unit? in units {
            for cc: UInt8 in [64, 66, 67, 123] {
                unit.sendController(cc, withValue: 0, onChannel: 0)
            }
            if immediate {
                unit.sendController(120, withValue: 0, onChannel: 0)
                unit.sendController(121, withValue: 0, onChannel: 0)
                unit.sendPitchBend(8192, onChannel: 0)
            }
        }
    }
}

private enum PianoSoundError: LocalizedError {
    case missingBank, missingPiano(String), badTime, tooLong, render

    var errorDescription: String? {
        switch self {
        case .missingPiano(let name): return "「\(name)」采样文件缺失或损坏，请选择其他钢琴。"
        case .missingBank: return "找不到 macOS 的钢琴音色库，仍可录制并导出 MIDI。"
        case .badTime: return "录音中含有无效的时间信息。"
        case .tooLong: return "录音超过 WAV 的 4 GB 容量上限，请改用 MIDI 导出。"
        case .render: return "钢琴音频渲染失败，请稍后再试。"
        }
    }
}
