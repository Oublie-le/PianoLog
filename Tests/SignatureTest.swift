import Foundation

@main struct SignatureTest {
    // Independent SMF type 1 fixture: 120 PPQ. The second beat starts at 0.5 s,
    // when the tempo changes to 60 BPM. The third beat starts at 1.5 s.
    static func fixture() -> Data {
        let meta: [UInt8] = [
            0,0xff,0x58,4,4,2,24,8, 0,0xff,0x59,2,0,0,
            120,0xff,0x51,3,0x0f,0x42,0x40,
            0,0xff,0x59,2,2,0, 120,0xff,0x58,4,3,2,24,8,
            120,0xff,0x59,2,0xfe,1, 120,0xff,0x2f,0
        ]
        let notes: [UInt8] = [0,0x90,60,72, 120,0x80,60,0, 0,0xff,0x2f,0]
        var data = Data("MThd".utf8)
        data += [0,0,0,6,0,1,0,2,0,120]
        for track in [meta, notes] {
            data += Data("MTrk".utf8)
            data += [0,0,0,UInt8(track.count)]
            data += track
        }
        return data
    }

    static func main() throws {
        let decoded = try MIDIFile.decode(fixture())
        let expected: [ScoreMark] = [
            .init(time:0,type:0x58,bytes:[4,2,24,8]),
            .init(time:0,type:0x59,bytes:[0,0]),
            .init(time:0.5,type:0x59,bytes:[2,0]),
            .init(time:1.5,type:0x58,bytes:[3,2,24,8]),
            .init(time:2.5,type:0x59,bytes:[0xfe,1])
        ]
        precondition(decoded.marks == expected && decoded.duration == 3.5)
        precondition(decoded.events.count == 2 && decoded.events.last?.time == 0.5)
        let take = Take(title:"拍号", source:"测试", duration:decoded.duration,
                        events:decoded.events, marks:decoded.marks)
        let restored = try JSONDecoder().decode(Take.self, from: JSONEncoder().encode(take))
        let replay = try MIDIFile.decode(restored.midi())
        precondition(replay.marks == expected && replay.events == decoded.events && replay.duration == 3.5)

        let oldData = try JSONEncoder().encode(Take(title:"旧录音", source:"测试"))
        precondition(!String(decoding:oldData,as:UTF8.self).contains("\"marks\""))
        let old = try JSONDecoder().decode(Take.self, from:oldData)
        let bare = try MIDIFile.decode(old.midi())
        precondition(old.marks == nil && bare.marks.isEmpty)

        // Out-of-order marks, including a signature later than the last note.
        let secondsPerBeat = 0.857143
        let measure43 = ScoreMark(time:168*secondsPerBeat, type:0x59, bytes:[2,0])
        let measure51 = ScoreMark(time:200*secondsPerBeat, type:0x58, bytes:[3,2,24,8])
        let score = try MIDIFile.encode(events:decoded.events, duration:212*secondsPerBeat,
                                        bpm:70, title:"测试", marks:[measure51,measure43])
        let later = try MIDIFile.decode(score)
        precondition(later.marks.map(\.type) == [0x59,0x58])
        precondition(abs(later.marks[0].time - measure43.time) < 1e-9)
        precondition(abs(later.marks[1].time - measure51.time) < 1e-9)
        precondition(abs(later.duration - 212*secondsPerBeat) < 1e-9)

        var malformed = fixture()
        malformed[25] = 2 // Wrong payload length for a time signature.
        do {
            _ = try MIDIFile.decode(malformed)
            preconditionFailure("Invalid signature accepted")
        } catch { precondition(error is LocalizedError) }
        for invalid: ScoreMark in [.init(time:0,type:0x58,bytes:[0,2,24,8]),
                                   .init(time:0,type:0x59,bytes:[8,0]),
                                   .init(time:0,type:0x2f,bytes:[]),
                                   .init(time:.nan,type:0x59,bytes:[0,0])] {
            do {
                _ = try MIDIFile.encode(events:[], duration:1, bpm:120, title:"", marks:[invalid])
                preconditionFailure("Invalid mark accepted")
            } catch { precondition(error is LocalizedError) }
        }
        print("PASS meter and key signatures, tempo map, 70 BPM changes, legacy takes and MIDI round trip")
    }
}
