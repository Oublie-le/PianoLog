import Foundation

extension PianoEvent {
    var channel: Int { Int(status & 15) }
    var key: Int { channel * 128 + Int(data1) }
    var kind: UInt8 { status & 240 }
    var attack: Bool { kind == 0x90 && data2 > 0 }
    var release: Bool { kind == 0x80 || (kind == 0x90 && data2 == 0) }
    var control: Bool { kind == 0xB0 }
    func at(_ seconds: Double) -> Self {
        var copy = self
        copy.time = seconds
        return copy
    }
}

enum HostTime {
    static let scale: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return Double(info.numer) / Double(info.denom) / 1e9
    }()
    static func elapsed(_ start: UInt64, _ now: UInt64 = mach_absolute_time()) -> Double {
        now > start ? Double(now - start) * scale : 0
    }
}

struct Hands {
    private(set) var pressed: [Int: UInt8] = [:]
    private(set) var sustained: [Int: UInt8] = [:]
    private(set) var controllers: [Int: PianoEvent] = [:]
    var pedal: UInt8 { controllers.values.filter { $0.data1 == 64 }.map(\.data2).max() ?? 0 }
    var pitches: Set<Int> { Set(pressed.keys.map { $0 % 128 }) }
    var lastVelocity: UInt8 = 0
    var lastNote: Int?
    func down(_ channel: Int) -> Bool { (controllers[channel * 128 + 64]?.data2 ?? 0) >= 64 }

    mutating func apply(_ event: PianoEvent) {
        let k = event.key
        let c = event.channel
        if event.attack {
            pressed[k] = event.data2
            sustained[k] = nil
            lastVelocity = event.data2
            lastNote = Int(event.data1)
        } else if event.release {
            if let velocity = pressed.removeValue(forKey: k), down(c) { sustained[k] = velocity }
        } else if event.control {
            switch event.data1 {
            case 120, 123...127:
                if event.data1 != 120 && down(c) {
                    for (key, velocity) in pressed where key / 128 == c { sustained[key] = velocity }
                }
                pressed = pressed.filter { $0.key / 128 != c }
                if event.data1 == 120 { sustained = sustained.filter { $0.key / 128 != c } }
            case 121:
                controllers = controllers.filter { $0.key / 128 != c }
                sustained = sustained.filter { $0.key / 128 != c }
            default:
                controllers[k] = event
                if event.data1 == 64 && event.data2 < 64 {
                    sustained = sustained.filter { $0.key / 128 != c }
                }
            }
        } else if event.kind == 0xE0 {
            controllers[2048 + c] = event
        }
    }

    /// Rebuild the current sound on seek. Past attacks that have already faded stay silent.
    func replay(to send: (PianoEvent) -> Void) {
        for key in controllers.keys.sorted() { send(controllers[key]!) }
        for (key, vel) in sustained {
            send(.init(time: 0, status: 0x90 | UInt8(key / 128), data1: UInt8(key % 128), data2: vel))
            send(.init(time: 0, status: 0x80 | UInt8(key / 128), data1: UInt8(key % 128), data2: 0))
        }
        for (key, vel) in pressed {
            send(.init(time: 0, status: 0x90 | UInt8(key / 128), data1: UInt8(key % 128), data2: vel))
        }
    }

    func endings(at time: Double) -> [PianoEvent] {
        var events = pressed.keys.sorted().map {
            PianoEvent(time: time, status: 0x80 | UInt8($0 / 128), data1: UInt8($0 % 128), data2: 0)
        }
        for key in controllers.keys.sorted() {
            guard let event = controllers[key], event.control, (64...69).contains(event.data1), event.data2 > 0 else { continue }
            events.append(.init(time: time, status: event.status, data1: event.data1, data2: 0))
        }
        return events
    }
}

struct Take: Identifiable, Codable {
    var id = UUID()
    var title: String
    var created = Date()
    var source: String
    var bpm = 120
    var duration = 0.0
    var events: [PianoEvent] = []
    var draft = false
    var archived = false
    var marks: [ScoreMark]? = nil
    var isDemo: Bool { id == Self.demo.id }
    var filename: String {
        let forbidden = CharacterSet(charactersIn: "/:\\").union(.controlCharacters)
        let base = title.components(separatedBy: forbidden).joined(separator: "-")
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.init(charactersIn: ".")))
        return base.isEmpty ? "PianoLog" : String(base.prefix(50))
    }
    func midi() throws -> Data {
        try MIDIFile.encode(events: events, duration: duration, bpm: bpm, title: title, marks: marks ?? [])
    }
    mutating func finish(using hands: Hands) {
        duration = min(MIDIFile.maxDuration, max(0.06, duration, events.last?.time ?? 0))
        events.append(contentsOf: hands.endings(at: duration))
        draft = false
    }

    // Original broken-chord exercise for trying the player without a connected instrument.
    static let demo: Take = {
        let bars = [
            [48,55,64,67,72,67,64,55], [47,55,62,67,71,74,67,62],
            [45,52,60,64,69,72,76,72], [41,48,57,60,65,69,72,76],
            [50,57,65,69,74,77,74,69], [43,50,59,62,67,71,74,79],
            [48,55,62,64,67,72,76,79], [36,48,55,60,64,67,72,76]
        ]
        let beat = 60.0 / 100
        var notes: [PianoEvent] = []
        func note(_ key: Int, _ v: Int, _ start: Double, _ length: Double) {
            notes.append(.init(time: start, status: 0x90, data1: UInt8(key), data2: UInt8(v)))
            notes.append(.init(time: start + length, status: 0x80, data1: UInt8(key), data2: 38))
        }
        for (i, bar) in bars.enumerated() {
            let t = Double(i * 4) * beat
            notes.append(.init(time: t, status: 0xB0, data1: 64, data2: 108))
            notes.append(.init(time: t + 3.81 * beat, status: 0xB0, data1: 64, data2: 0))
            for (j, key) in bar.enumerated() {
                let delay = i == 7 ? Double(j) * 0.076 : Double(j) * beat / 2
                let held = i == 7 ? 2.15 - delay : (j == 0 ? 1.59 : [0.41, 0.30, 0.38, 0.265][j % 4])
                let velocity = [67,51,58,55,75,62,67,54][j] + [0,3,7,-3,2,9,0,-11][i]
                note(key, velocity, t + delay, held)
            }
            if i < 7 {
                note([76,74,72,72,77,79,76][i], 77, t, beat * 1.68)
                note([79,81,79,81,84,83,83][i], 71, t + beat * 2, beat * 1.48)
            }
        }
        return Take(id: UUID(uuidString: "4EEA5812-E324-40FF-9DB3-C41F82360D16")!,
                    title: "晨光琶音", source: "内置示例", bpm: 100, duration: 32 * beat,
                    events: notes.sorted { $0.time < $1.time })
    }()
}

/// Cached geometry for the piano roll. Keep in-progress notes until the corresponding key-up.
final class Score {
    struct Bar {
        var start: Double
        var end: Double?
        var pitch: Int
        var velocity: Int
        var attackIndex: Int
        var releaseIndex: Int?
    }
    private var eventCount = 0
    var notes: [Bar] = []
    var pedals: [(start: Double, end: Double?)] = []
    private var active: [Int: Int] = [:]
    private var pedalChannels = Set<Int>()
    var bottom = 128, top = 0

    init(_ events: [PianoEvent] = []) {
        for event in events { append(event) }
    }

    func append(_ event: PianoEvent) {
        defer { eventCount += 1 }
        let key = event.key
        let pitch = Int(event.data1)
        if event.attack || event.release {
            if let index = active.removeValue(forKey: key) {
                notes[index].end = event.time
                if event.release { notes[index].releaseIndex = eventCount }
            }
            if event.attack {
                active[key] = notes.count
                notes.append(Bar(start: event.time, pitch: pitch, velocity: Int(event.data2), attackIndex: eventCount))
                bottom = min(bottom, pitch)
                top = max(top, pitch)
            }
        } else if event.control {
            if event.data1 == 64 || event.data1 == 121 {
                let wasOff = pedalChannels.isEmpty
                if event.data1 == 64 && event.data2 >= 64 { pedalChannels.insert(event.channel) }
                else { pedalChannels.remove(event.channel) }
                if wasOff && !pedalChannels.isEmpty { pedals.append((event.time, nil)) }
                if !wasOff && pedalChannels.isEmpty { pedals[pedals.count - 1].end = event.time }
            }
            if event.data1 == 120 || event.data1 >= 123 {
                for (key, index) in active where key / 128 == event.channel {
                    notes[index].end = event.time
                    active[key] = nil
                }
            }
        }
    }

    var pitchBounds: (Int, Int) {
        if notes.isEmpty { return (36, 84) }
        let span = max(32, top - bottom + 6)
        let low = (top + bottom - span) / 2
        return (low, low + span)
    }
}
