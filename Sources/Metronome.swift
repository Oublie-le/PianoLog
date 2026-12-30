import AVFoundation
import Foundation

/// Standalone monitor click, with meter changes. The UI drives this on the main thread.
/// No metronome data goes to CoreMIDI or the piano's offline graph.
final class Metronome {
    private var engine: AVAudioEngine?
    private let clock = ClickClock()
    private var gain: Float = 0.76

    var volume: Float {
        get { gain }
        set {
            gain = newValue.isFinite ? min(1, max(0, newValue)) : 0
            engine?.mainMixerNode.outputVolume = gain
        }
    }

    func start(bpm: Int, offset: Double, meters: [(Double,Int,Int)] = []) throws {
        stop()
        guard (1...1000).contains(bpm), offset.isFinite, offset >= 0 else {
            throw NSError(domain: "PianoLog.Metronome", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "节拍器速度或播放位置超出范围。"
            ])
        }
        clock.seek(bpm: bpm, offset: offset, meters:meters)
        let graph = engine ?? makeGraph()
        graph.mainMixerNode.outputVolume = gain
        graph.prepare()
        try graph.start()
    }

    private func makeGraph() -> AVAudioEngine {
        let graph = AVAudioEngine()
        let mono = AVAudioFormat(standardFormatWithSampleRate: ClickClock.rate, channels: 1)!
        let node = AVAudioSourceNode(format: mono) { [clock] _, _, frames, output in
            guard let data = output.pointee.mBuffers.mData else { return kAudio_ParamError }
            clock.render(into: data.assumingMemoryBound(to: Float.self), count: Int(frames))
            return noErr
        }
        graph.attach(node)
        graph.connect(node, to: graph.mainMixerNode, format: mono)
        engine = graph
        return graph
    }

    func stop() { engine?.stop() }
    deinit { stop() }
}

/// Each beat is rounded independently from its exact position in the stream.
/// Only the render thread touches these counters while the graph is running.
final class ClickClock {
    static let rate = 48_000.0
    private let accent = pulse(hz: 1480, level: 0.19)
    private let plain = pulse(hz: 1050, level: 0.14)
    private var spans: [(origin:Double,beats:Int,period:Double)] = [(0,4,rate/2)]
    private var span = 0
    private var period = rate / 2
    private var frame = 0
    private var beat = 0
    private var onset = 0

    private static func pulse(hz: Double, level: Double) -> [Float] {
        let length = Int(rate * 0.034)
        return (0..<length).map { i in
            let t = Double(i) / rate
            let phase = 2 * Double.pi * hz * t
            let tone = sin(phase) + 0.24 * sin(phase * 2.37)
            let attack = min(1, t / 0.00065)
            let release = min(1, Double(length - 1 - i) / 96)
            return Float(level * tone * attack * release * exp(-t * 165))
        }
    }

    func seek(bpm: Int, offset: Double, meters: [(Double,Int,Int)] = []) {
        let quarter = Self.rate*60/Double(bpm)
        spans = [(0,4,quarter)]
        for (start,n,d) in meters where n > 0 && d > 0 {
            spans.append((start*Self.rate,n,quarter*4/Double(d)))
        }
        frame = Int((offset*Self.rate).rounded())
        span = spans.lastIndex(where: { $0.origin.rounded() <= Double(frame) }) ?? 0
        period = spans[span].period
        beat = max(0,Int((Double(frame)-spans[span].origin)/period))
        onset = Int((spans[span].origin + Double(beat)*period).rounded())
        while onset < frame { nextBeat() }
    }

    private func nextBeat() {
        beat += 1
        onset = Int((spans[span].origin + Double(beat)*period).rounded())
        if span+1 < spans.count, onset >= Int(spans[span+1].origin.rounded()) {
            span += 1
            beat = 0
            period = spans[span].period
            onset = Int(spans[span].origin.rounded())
        }
    }

    func render(into buffer: UnsafeMutablePointer<Float>, count: Int) {
        buffer.update(repeating: 0, count: count)
        let end = frame + count
        while onset < end {
            let sample = beat % spans[span].beats == 0 ? accent : plain
            let limit = span+1 < spans.count ? Int(spans[span+1].origin.rounded()) : Int.max
            let stop = min(onset + sample.count,limit,onset+max(1,Int(period)))
            for index in max(frame, onset)..<min(stop, end) {
                buffer[index - frame] = sample[index - onset]
            }
            if stop > end { break }
            nextBeat()
        }
        frame = end
    }
}
