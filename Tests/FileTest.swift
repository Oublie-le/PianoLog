import Foundation
import AudioToolbox

@main
struct FileTest {
    // Independent fixtures, not generated with the encoder under test.
    static func file(_ tracks: [[UInt8]], format: UInt8 = 0, division: UInt16 = 480) -> Data {
        var out = Data("MThd".utf8)
        out += [0, 0, 0, 6, 0, format, 0, UInt8(tracks.count), UInt8(division >> 8), UInt8(division & 255)]
        for track in tracks {
            out.append(contentsOf: "MTrk".utf8)
            out += [0, 0, 0, UInt8(track.count)]
            out += track
        }
        return out
    }

    static func rejected(_ data: Data) {
        do {
            _ = try MIDIFile.decode(data)
            preconditionFailure("Malformed input accepted")
        } catch {
            precondition(error is LocalizedError && !error.localizedDescription.isEmpty)
        }
    }

    /// Cross-check note timing, channel and pedal with the macOS SMF importer.
    static func verifyAppleImporter(_ data: Data) {
        var seq: MusicSequence?
        precondition(NewMusicSequence(&seq) == noErr)
        guard let seq else { preconditionFailure() }
        defer { DisposeMusicSequence(seq) }
        precondition(MusicSequenceFileLoadData(seq, data as CFData, .midiType, []) == noErr)
        var track: MusicTrack?
        precondition(MusicSequenceGetIndTrack(seq, 0, &track) == noErr)
        guard let track else { preconditionFailure() }
        var iter: MusicEventIterator?
        precondition(NewMusicEventIterator(track, &iter) == noErr)
        guard let iter else { preconditionFailure() }
        defer { DisposeMusicEventIterator(iter) }
        var has = DarwinBoolean(false)
        var foundNote = false
        var pedals: [UInt8] = []
        while MusicEventIteratorHasCurrentEvent(iter, &has) == noErr && has.boolValue {
            var beat = MusicTimeStamp(0)
            var type = MusicEventType(0)
            var ptr: UnsafeRawPointer?
            var size: UInt32 = 0
            precondition(MusicEventIteratorGetEventInfo(iter, &beat, &type, &ptr, &size) == noErr)
            if let ptr, type == kMusicEventType_MIDINoteMessage {
                let note = ptr.loadUnaligned(as: MIDINoteMessage.self)
                precondition(note.channel == 2 && note.note == 61 && note.velocity == 103)
                var start = 0.0, end = 0.0
                precondition(MusicSequenceGetSecondsForBeats(seq, beat, &start) == noErr)
                precondition(MusicSequenceGetSecondsForBeats(seq, beat + Double(note.duration), &end) == noErr)
                precondition(abs(start - 0.72345) < 0.0002 && abs(end - 1.02345) < 0.0002)
                foundNote = true
            }
            if let ptr, type == kMusicEventType_MIDIChannelMessage {
                let cc = ptr.loadUnaligned(as: MIDIChannelMessage.self)
                if cc.status == 0xB2 && cc.data1 == 64 { pedals.append(cc.data2) }
            }
            precondition(MusicEventIteratorNextEvent(iter) == noErr)
        }
        precondition(foundNote && pedals == [91, 0])
    }

    static func main() throws {
        let events = [
            PianoEvent(time: 0.72345, status: 0x92, data1: 61, data2: 103),
            PianoEvent(time: 0.72345, status: 0xB2, data1: 64, data2: 91),
            PianoEvent(time: 1.02345, status: 0x82, data1: 61, data2: 57),
            PianoEvent(time: 1.5, status: 0xB2, data1: 64, data2: 0)
        ]
        let name = String(repeating: "踏板测试", count: 12)
        let data = try MIDIFile.encode(events: events, duration: 2.125, bpm: 103, title: name)
        let decoded = try MIDIFile.decode(data)
        precondition(decoded.title == name && decoded.bpm == 103)
        precondition(abs(decoded.duration - 2.125) < 0.0001 && decoded.events.count == events.count)
        for (event, original) in zip(decoded.events, events) {
            precondition(event.status == original.status && event.data1 == original.data1 && event.data2 == original.data2)
            precondition(abs(event.time - original.time) < 0.0001)
        }
        verifyAppleImporter(data)

        let eot: [UInt8] = [0, 0xFF, 0x2F, 0]
        let conductor: [UInt8] = [
            0, 0xFF, 0x51, 3, 0x09, 0x27, 0xC0,  // 600000 µs
            0x83, 0x60, 0xFF, 0x51, 3, 0x0F, 0x42, 0x40, // tick 480, 1000000 µs
            0x87, 0x40, 0xFF, 0x2F, 0 // tick 1440
        ]
        let notes: [UInt8] = [
            0, 0xFF, 3, 1, 65,
            0, 0xF0, 3, 1, 2, 0xF7, 0, 0xF7, 1, 0x7F,
            0, 0xCF, 10, 0, 12, 0, 0xDF, 38, 0, 28, 0, 0x9F, 72, 87,
            0x87, 0x40, 72, 0
        ]
        let pedal: [UInt8] = [0x83, 0x60, 0xBF, 64, 120, 0x83, 0x60, 64, 0]
        let mixed = try MIDIFile.decode(file([conductor, notes + eot, pedal + eot], format: 1))
        precondition(mixed.title == "A" && mixed.bpm == 100 && abs(mixed.duration - 2.6) < 1e-9)
        precondition(mixed.events.map(\.status) == [0xCF, 0xCF, 0xDF, 0xDF, 0x9F, 0xBF, 0x9F, 0xBF])
        precondition(abs(mixed.events[5].time - 0.6) < 1e-9 && abs(mixed.events[6].time - 1.6) < 1e-9)
        precondition(mixed.events[6].data2 == 0 && mixed.events[6].data1 == 72)

        let allChannels = (0x80...0xEF).map { s in
            PianoEvent(time: 0, status: UInt8(s), data1: 63, data2: (0xC0...0xDF).contains(s) ? 0 : 13)
        }
        let long = try MIDIFile.encode(events: allChannels, duration: 14_400, bpm: 350, title: "")
        let replay = try MIDIFile.decode(long)
        precondition(replay.events == allChannels && abs(replay.duration - 14_400) < 0.001)
        let silence = try MIDIFile.decode(file([eot]))
        precondition(silence.bpm == 120 && silence.duration == 0 && silence.events.isEmpty)

        for count in 0..<data.count { rejected(data.prefix(count)) }
        rejected(file([eot], format: 2))
        rejected(file([eot, eot]))
        rejected(file([eot], division: 0))
        rejected(file([eot], division: 0xE760))
        rejected(file([[0xFF, 0xFF, 0xFF, 0x7F, 0xFF, 0x2F, 0]], division: 1))
        rejected(Data(count: MIDIFile.maxFileBytes + 1))
        for bad: [UInt8] in [
            [0, 65, 100], [0, 0x90, 0xF1, 1], [0, 0x90, 55, 0xF1],
            [0x80, 0x80, 0x80, 0x80], [0, 0xF0, 127], [0, 0xFF, 0x51, 3, 0, 0, 0],
            [0, 0xFF, 0x51, 2, 3, 4], [0, 0xFF, 0x2F, 1, 0],
            [0, 0x90, 60, 80, 0, 0xFF, 1, 0, 0, 60, 0]
        ] { rejected(file([bad + eot])) }
        rejected(file([[0, 0x90, 60], [0] + eot], format: 1))
        for t in [Double.nan, .infinity, -1, 14_500] {
            var bad = events[0]
            bad.time = t
            do {
                _ = try MIDIFile.encode(events: [bad], duration: 1, bpm: 90, title: "")
                preconditionFailure("Invalid event time accepted")
            } catch { precondition(error is LocalizedError) }
        }

        print("FileTest passed: Apple MusicSequence, type 0/1, tempo map, running status, all channels, 4-hour rest, malformed input")
    }
}
