import AVFoundation
import Foundation

@main struct ExportDemo {
    static func main() throws {
        guard CommandLine.arguments.count == 2 else { fatalError("ExportDemo OUTPUT_FOLDER") }
        let folder = URL(fileURLWithPath: CommandLine.arguments[1],isDirectory:true)
        let demo = Take.demo
        let files = try TakeStore.export(demo,mode:.both,folder:folder) { _ in }
        let midi = try MIDIFile.decode(Data(contentsOf:files[0]))
        precondition(midi.events.count == demo.events.count && abs(midi.duration-demo.duration) < 0.0002)
        for (a,b) in zip(midi.events,demo.events) {
            precondition(a.at(0) == b.at(0) && abs(a.time-b.time) < 0.0002)
        }
        let file = try AVAudioFile(forReading: files[1])
        let buffer = AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:AVAudioFrameCount(file.length))!
        try file.read(into:buffer)
        var peak = 0.0, sum = 0.0, final = 0.0
        for channel in 0..<Int(buffer.format.channelCount) {
            let samples = buffer.floatChannelData![channel]
            for sample in 0..<Int(buffer.frameLength) {
                let v = Double(abs(samples[sample]))
                peak = max(peak,v)
                sum += v*v
                if sample > Int(buffer.frameLength) - 960 { final = max(final, v) }
            }
        }
        print("Demo: \(midi.events.count) MIDI events, \(midi.duration) s, peak \(peak), final \(final), RMS \(sqrt(sum / Double(buffer.frameLength) / 2))")
        precondition(peak > 0.02 && peak < 1 && final < 0.0005)
    }
}
