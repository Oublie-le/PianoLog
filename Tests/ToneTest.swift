import Foundation
import AVFoundation

/// Offline single-key probes. Each tone receives the identical event stream.
@main struct ToneTest {
    static let probes: [(key: UInt8, velocity: UInt8)] = [
        (60, 36), (60, 78), (60, 116), (108, 96), (21, 96)
    ]

    static func onset(_ index: Int) -> Double { 0.1 + Double(index) * 1.5 }

    // A level change alone leaves the normalized waveform correlation at 1.
    static func similarity(_ a: [Double], _ b: [Double]) -> Double {
        precondition(a.count == b.count)
        var aa = 0.0, bb = 0.0, ab = 0.0
        for i in a.indices {
            aa += a[i] * a[i]
            bb += b[i] * b[i]
            ab += a[i] * b[i]
        }
        return abs(ab) / sqrt(aa * bb)
    }

    static func measure(_ tone: PianoTone, folder: URL) throws -> [[Double]] {
        precondition(tone.available, "缺少音色资源：\(tone.title)")
        let url = folder.appendingPathComponent("Tone-\(tone.rawValue)-\(UUID().uuidString).wav")
        var events = [PianoEvent]()
        for (i, note) in probes.enumerated() {
            events.append(PianoEvent(time: onset(i), status: 0x90, data1: note.key, data2: note.velocity))
            events.append(PianoEvent(time: onset(i) + 0.35, status: 0x80, data1: note.key, data2: 0))
        }
        try PianoAudio.render(events: events, duration: onset(probes.count - 1) + 0.5,
                              to: url, tone: tone) { _ in }
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        precondition(format.channelCount == 2 && format.sampleRate == 48_000)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        let samples = buffer.floatChannelData!
        var peak: Float = 0
        for ch in 0..<2 {
            for i in 0..<Int(buffer.frameLength) {
                let value = abs(samples[ch][i])
                precondition(value.isFinite && value < 0.99999, "输出异常或已削波")
                peak = max(peak, value)
            }
        }
        var attacks = [[Double]](), levels = [Double]()
        for i in probes.indices {
            let start = Int((onset(i) * format.sampleRate).rounded())
            let stop = start + 9_600  // First 200 ms on each channel, before note-off.
            precondition(stop <= Int(buffer.frameLength))
            var attack = [Double]()
            for ch in 0..<2 {
                var energy = 0.0
                for frame in start..<stop {
                    let s = Double(samples[ch][frame])
                    energy += s * s
                    attack.append(s)
                }
                precondition(energy / Double(stop - start) > 1e-10, "琴键 \(probes[i].key) 声道 \(ch + 1) 无声")
            }
            attacks.append(attack)
            levels.append(sqrt(attack.reduce(0) { $0 + $1 * $1 } / Double(attack.count)))
        }
        print("\(tone.title) 峰值 \(peak)，C4 弱/中/强、C8、A0 的 RMS \(levels)")
        precondition(levels[2] > levels[0] * 1.5 && levels[1] > levels[0])
        return attacks
    }

    static func main() throws {
        precondition(CommandLine.arguments.count == 2, "ToneTest SCRATCH_FOLDER")
        let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let concert = try measure(.concert, folder: folder)
        let soft = try measure(.soft, folder: folder)
        let system = try measure(.system, folder: folder)
        let tones = similarity(concert[1], system[1])
        let layers = similarity(concert[0], concert[2])
        print("C4 波形相关度，音色间 \(tones)，演奏琴弱强层间 \(layers)")
        precondition(tones < 0.995 && layers < 0.995, "两种音色或力度层的波形几乎相同")
        let correlations = zip(concert, soft).map { similarity($0, $1) }
        print("柔和与标准的波形相关度 \(correlations)")
        precondition(correlations.filter { $0 < 0.995 }.count >= 3, "柔和预设没有切换采样层")
        var reference = [concert[1], soft[1], system[1]]
        for tone in [PianoTone.steinway, .kawai, .headroom, .knight, .uprightY] {
            let notes = try measure(tone, folder: folder)
            let match = reference.map { similarity($0, notes[1]) }.max()!
            print(tone.title, "与其他音色的最大相关度", match)
            precondition(match < 0.99, "音色未能区分")
            reference.append(notes[1])
        }
        precondition(reference.count == PianoTone.allCases.count)
        print("Tone OK")
    }
}
