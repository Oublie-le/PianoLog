import Foundation
import AVFoundation
import AudioToolbox

/// Call with a scratch directory. The test writes uniquely named WAV files there.
/// A single-key articulation and controller test, with no sound sent to the speakers.
@main
struct AudioTest {
    static func main() throws {
        let folder = CommandLine.arguments.dropFirst().first.map {
            URL(fileURLWithPath: $0, isDirectory: true)
        } ?? FileManager.default.temporaryDirectory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        precondition(PianoTone.system.available)
        for tone in PianoTone.allCases where tone.available {
            try probe(tone, folder: folder)
        }
    }

    static func probe(_ tone: PianoTone, folder: URL) throws {
        let url = folder.appendingPathComponent("Piano-\(tone.rawValue)-\(UUID().uuidString).wav")
        func message(_ time: Double, _ status: UInt8, _ a: UInt8, _ b: UInt8) -> PianoEvent {
            PianoEvent(time: time, status: status, data1: a, data2: b)
        }

        // The second channel raises its pedal while channel 16 is still sustaining.
        let input = [
            message(0.10, 0x99, 60, 35),
            message(0.20, 0x99, 60, 0),
            message(1.00, 0xbf, 0, 2),
            message(1.00, 0xcf, 24, 0),
            message(1.00, 0x9f, 60, 110),
            message(1.02, 0xbf, 64, 127),
            message(1.02 + 1 / 48000, 0x8f, 60, 0),
            message(1.10, 0xb1, 64, 0),
            message(1.75, 0xbf, 64, 0),
            message(2.63, 0x92, 60, 110) // Interrupted recording, no Note Off.
        ]
        var progress = [Double]()
        try PianoAudio.render(events: input, duration: 2.80, to: url, tone: tone) { progress.append($0) }
        precondition(progress.first == 0 && progress.last == 1 && progress == progress.sorted())
        let file = try AVAudioFile(forReading: url)
        let info = file.fileFormat.streamDescription.pointee
        precondition(info.mFormatID == kAudioFormatLinearPCM && info.mBitsPerChannel == 24)
        precondition(info.mSampleRate == 48000 && info.mChannelsPerFrame == 2)
        precondition(file.length == 206_400)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                       frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        let data = buffer.floatChannelData!
        func rms(_ t0: Double, _ t1: Double) -> Double {
            let from = Int(48000 * t0)
            let to = Int(48000 * t1)
            var sum = 0.0
            for i in from..<to { sum += Double(data[0][i]) * Double(data[0][i]) }
            return sqrt(sum / Double(to - from))
        }

        let soft = rms(0.125, 0.195)
        let loud = rms(1.025, 1.095)
        let held = rms(1.58, 1.70)
        let damped = rms(2.44, 2.58)
        let final = rms(3.95, 4.25)
        print("48 kHz · 24-bit PCM · 2 ch · \(file.length) frames")
        print("soft=\(soft) loud=\(loud) sustain=\(held) damped=\(damped) end=\(final)")
        precondition(rms(0, 0.095) < 0.00001 && soft > 0.0001 && loud > soft * 1.5)
        if tone == .system {
            precondition(rms(0.85, 0.99) < soft / 50 && held > 0.001 && damped < held / 100)
            precondition(rms(2.67, 2.76) > 0.001 && final < 0.00001)
        } else {
            // The room and captured string resonances ring beyond key-up.
            // Check for a clear decay, a nonzero release and a smooth fade to silence.
            let quiet = rms(0.85, 0.99), strike = rms(2.67, 2.76), last = rms(4.295, 4.30)
            print("quiet=\(quiet) strike=\(strike) last=\(last)")
            precondition(held > 0.001 && quiet < soft / 8 && damped < held / 6)
            precondition(strike > 0.001 && final < strike / 25 && last < 0.00001)
        }
        print("Audio OK | \(url.path)")
    }
}
