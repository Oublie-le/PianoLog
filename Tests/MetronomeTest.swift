import Foundation

@main struct MetronomeTest {
    static func main() throws {
        let clock = ClickClock()
        func signal(at offset: Double, bpm: Int, frames: Int, block: Int = 257) -> [Float] {
            clock.seek(bpm: bpm, offset: offset)
            var samples = [Float](repeating: .nan, count: frames)
            samples.withUnsafeMutableBufferPointer { buffer in
                var pos = 0
                while pos < frames {
                    let n = min(block, frames - pos)
                    clock.render(into: buffer.baseAddress! + pos, count: n)
                    pos += n
                }
            }
            return samples
        }

        let measure = signal(at: 0, bpm: 120, frames: 96_000)
        precondition(measure == signal(at: 0, bpm: 120, frames: 96_000, block: 96_000))
        precondition(measure == signal(at: 14_400, bpm: 120, frames: 96_000))
        precondition(measure.allSatisfy { $0.isFinite && abs($0) < 0.25 })
        let peaks = (0..<4).map { beat in
            let start = beat * 24_000
            precondition(measure[(start + 1632)..<(start + 24_000)].allSatisfy { $0 == 0 })
            return measure[start..<(start + 1632)].map { abs($0) }.max()!
        }
        precondition(peaks[0] > peaks[1] && peaks[1] == peaks[2] && peaks[2] == peaks[3])
        precondition(measure.suffix(84_000).elementsEqual(signal(at: 0.25, bpm: 120, frames: 84_000)))
        let timing = signal(at: 0, bpm: 137, frames: 2_880_000, block: 511)
        var skipUntil = 0
        for i in timing.indices where abs(timing[i]) > 0.00001 {
            if i < skipUntil { continue }
            let number = (Double(i) * 137 / 2_880_000).rounded()
            let ideal = Int((number * 2_880_000 / 137).rounded())
            precondition(i == ideal + 1)
            skipUntil = i + 1632
        }
        for beat in 0..<137 {
            let onset = Int((Double(beat) * 2_880_000 / 137).rounded())
            precondition(timing[onset + 1] != 0)
        }
        print("PASS 4/4, peak levels \(peaks), seek, 137 beats over 60 s, no cumulative drift")

        clock.seek(bpm:120,offset:0,meters:[(0,4,4),(2,3,4)])
        var change = [Float](repeating:0,count:8*24_000)
        change.withUnsafeMutableBufferPointer { clock.render(into:$0.baseAddress!, count:$0.count) }
        for n in 0..<8 {
            let expected = ([0,4,7].contains(n) ? peaks[0] : peaks[1])
            let peak = change[(n*24_000)..<((n+1)*24_000)].map { abs($0) }.max()!
            precondition(peak == expected)
        }
        print("PASS 4/4 to 3/4 accents")
        let live = Metronome()
        live.volume = -1
        precondition(live.volume == 0)
        for position in [0.0, 0.07, 8.125, 0.0] {
            try live.start(bpm: 108, offset: position)
            Thread.sleep(forTimeInterval: 0.06)
        }
        live.stop()
        live.stop()
        do {
            try live.start(bpm: 0, offset: 0)
            preconditionFailure("Expected a tempo error")
        } catch {}
        print("PASS muted engine start, restart, stop, invalid tempo")
    }
}
