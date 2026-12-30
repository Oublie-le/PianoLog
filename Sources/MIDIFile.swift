import Foundation

/// Time and key signatures keep their raw SMF payload and the same time base as notes.
struct ScoreMark: Codable, Equatable {
    var time: Double
    var type: UInt8
    var bytes: [UInt8]

    fileprivate var valid: Bool {
        guard (0...MIDIFile.maxDuration).contains(time) else { return false }
        switch type {
        case 0x58: return bytes.count == 4 && bytes[0] > 0 && bytes[1] <= 7
        case 0x59: return bytes.count == 2 && (-7...7).contains(Int8(bitPattern: bytes[0])) && bytes[1] <= 1
        default: return false
        }
    }
}

/// Standard MIDI Files. The app stores performance time in seconds, independent of the beat grid.
enum MIDIFile {
    static let maxFileBytes = 16 * 1024 * 1024
    static let maxEvents = 1_000_000
    static let maxDuration: Double = 4 * 60 * 60

    private static let ppq = 3840
    private static let maxDelta = 0x0FFF_FFFF
    private static let maxMarks = 100_000

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    private static func writeVLQ(_ value: Int, into bytes: inout [UInt8]) {
        for shift in [21, 14, 7] where value >= 1 << shift {
            bytes.append(UInt8((value >> shift) & 0x7F) | 0x80)
        }
        bytes.append(UInt8(value & 0x7F))
    }

    private static func needsSecondByte(_ status: UInt8) -> Bool {
        let type = status & 0xF0
        return type != 0xC0 && type != 0xD0
    }

    /// Write a single track at constant tempo. Use the actual integer tempo in
    /// the header for all absolute tick conversions so rounding never accumulates.
    static func encode(events: [PianoEvent], duration: Double, bpm: Int, title: String,
                       marks: [ScoreMark] = []) throws -> Data {
        guard (4...60_000_000).contains(bpm) else { throw Failure("MIDI 速度超出可写入的范围。") }
        guard events.count <= maxEvents else { throw Failure("MIDI 消息超过 100 万条，请缩短录制。") }
        guard marks.count <= maxMarks, marks.allSatisfy({ $0.valid }) else { throw Failure("MIDI 拍号或调号无效或数量过多。") }
        guard title.utf8.count <= 4096 else { throw Failure("曲名过长，请缩短后再导出。") }
        guard (0...maxDuration).contains(duration), events.allSatisfy({ (0...maxDuration).contains($0.time) })
        else { throw Failure("录音时间无效或超过 4 小时。") }

        let tempo = Int((60_000_000.0 / Double(bpm)).rounded())
        let ticksPerSecond = Double(ppq) * 1_000_000 / Double(tempo)
        var track: [UInt8] = []
        track.reserveCapacity(32 + title.utf8.count + events.count * 5)
        if !title.isEmpty {
            track += [0, 0xFF, 0x03]
            writeVLQ(title.utf8.count, into: &track)
            track += title.utf8
        }
        track += [0, 0xFF, 0x51, 3, UInt8(tempo >> 16), UInt8((tempo >> 8) & 255), UInt8(tempo & 255)]

        var previousTick = 0
        func advance(to seconds: Double) {
            let tick = Int((seconds * ticksPerSecond).rounded())
            var delta = tick - previousTick
            // The SMF VLQ is limited to four bytes. An empty text event bridges long rests.
            while delta > maxDelta {
                writeVLQ(maxDelta, into: &track)
                track += [0xFF, 1, 0]
                delta -= maxDelta
            }
            writeVLQ(delta, into: &track)
            previousTick = tick
        }

        var pending = marks.sorted { $0.time < $1.time }[...]
        func writeMarks(through time: Double) {
            while let mark = pending.first, mark.time <= time {
                advance(to: mark.time)
                track += [0xFF, mark.type, UInt8(mark.bytes.count)]
                track += mark.bytes
                pending.removeFirst()
            }
        }
        let ordered = events.sorted { $0.time < $1.time }
        for event in ordered {
            let two = needsSecondByte(event.status)
            guard (0x80...0xEF).contains(event.status), event.data1 < 128, !two || event.data2 < 128
            else { throw Failure("无法导出无效的 MIDI 通道消息。") }
            writeMarks(through: event.time)
            advance(to: event.time)
            track.append(event.status)
            track.append(event.data1)
            if two { track.append(event.data2) }
        }
        let endTime = max(duration, ordered.last?.time ?? 0, pending.last?.time ?? 0)
        writeMarks(through: endTime)
        advance(to: endTime)
        track += [0xFF, 0x2F, 0]

        var data = Data("MThd".utf8)
        data += [0, 0, 0, 6, 0, 0, 0, 1, UInt8(ppq >> 8), UInt8(ppq & 255)]
        data.append(contentsOf: "MTrk".utf8)
        withUnsafeBytes(of: UInt32(track.count).bigEndian) { data.append(contentsOf: $0) }
        data.append(contentsOf: track)
        return data
    }

    /// Each chunk has its own bounded slice. A malformed event cannot read into the next track.
    private struct Reader {
        var bytes: ArraySlice<UInt8>

        mutating func byte() throws -> UInt8 {
            guard let value = bytes.popFirst() else { throw Failure("MIDI 文件意外结束。") }
            return value
        }

        mutating func take(_ count: Int) throws -> ArraySlice<UInt8> {
            guard count <= bytes.count else { throw Failure("MIDI 数据块不完整。") }
            let part = bytes.prefix(count)
            bytes.removeFirst(count)
            return part
        }

        mutating func integer(_ count: Int) throws -> Int {
            try take(count).reduce(0) { ($0 << 8) | Int($1) }
        }

        mutating func vlq() throws -> Int {
            var value = 0
            for _ in 0..<4 {
                let b = try byte()
                value = (value << 7) | Int(b & 0x7F)
                if b < 128 { return value }
            }
            throw Failure("MIDI 可变长度数值超过 4 字节。")
        }

        mutating func chunk() throws -> Reader {
            let length = try integer(4)
            return Reader(bytes: try take(length))
        }
    }

    private enum Message {
        case channel(UInt8, UInt8, UInt8)
        case tempo(Int)
        case signature(UInt8, [UInt8])
    }

    private struct Timeline {
        var entries: [(tick: Int, message: Message)] = []
        var endTick = 0
        var title: String?
        var eventCount = 0
        var tempoCount = 0
        var markCount = 0

        mutating func parseTrack(_ track: inout Reader) throws {
            var tick = 0
            var running: UInt8?
            while !track.bytes.isEmpty {
                tick += try track.vlq()
                guard let first = track.bytes.first else { throw Failure("MIDI 事件不完整。") }
                if first >= 0x80 {
                    _ = try track.byte()
                    running = first < 0xF0 ? first : nil
                }
                if first == 0xFF {
                    let type = try track.byte()
                    let length = try track.vlq()
                    switch type {
                    case 0x2F:
                        guard length == 0, track.bytes.allSatisfy({ $0 == 0 })
                        else { throw Failure("MIDI 音轨结束标记无效。") }
                        endTick = max(endTick, tick)
                        return
                    case 0x51:
                        guard length == 3 else { throw Failure("MIDI 速度消息长度无效。") }
                        let tempo = try track.integer(3)
                        guard tempo > 0 else { throw Failure("MIDI 速度不能为零。") }
                        tempoCount += 1
                        guard tempoCount <= 100_000 else { throw Failure("MIDI 速度变化过多。") }
                        entries.append((tick, .tempo(tempo)))
                    case 0x58, 0x59:
                        guard length == (type == 0x58 ? 4 : 2) else { throw Failure("MIDI 拍号或调号长度无效。") }
                        let bytes = Array(try track.take(length))
                        guard ScoreMark(time: 0, type: type, bytes: bytes).valid else { throw Failure("MIDI 拍号或调号无效。") }
                        markCount += 1
                        guard markCount <= maxMarks else { throw Failure("MIDI 拍号或调号变化过多。") }
                        entries.append((tick, .signature(type, bytes)))
                    case 0x03 where title == nil && length <= 4096:
                        let text = try track.take(length)
                        if let raw = String(bytes: text, encoding: .utf8) {
                            let name = raw.components(separatedBy: .controlCharacters)
                                .joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                            if !name.isEmpty { title = name }
                        }
                    default:
                        _ = try track.take(length)
                    }
                } else if first == 0xF0 || first == 0xF7 {
                    let length = try track.vlq()
                    _ = try track.take(length) // SysEx is private to the originating hardware.
                } else {
                    guard let status = running else { throw Failure("MIDI 状态字节缺失或无效。") }
                    let a = try track.byte()
                    let b = needsSecondByte(status) ? try track.byte() : 0
                    guard a < 128, b < 128 else { throw Failure("MIDI 数据字节无效。") }
                    eventCount += 1
                    guard eventCount <= maxEvents else { throw Failure("MIDI 消息超过 100 万条。") }
                    entries.append((tick, .channel(status, a, b)))
                }
            }
            throw Failure("MIDI 音轨缺少结束标记。")
        }
    }

    /// Flatten format 0/1 to a stable timeline. Tempo events may be in a separate track.
    static func decode(_ data: Data) throws -> (events: [PianoEvent], duration: Double, bpm: Int, title: String?, marks: [ScoreMark]) {
        guard data.count <= maxFileBytes else { throw Failure("MIDI 文件超过 16 MB。") }
        var reader = Reader(bytes: Array(data)[...])
        guard try reader.integer(4) == 0x4D54_6864 else { throw Failure("这不是标准 MIDI 文件。") }
        var header = try reader.chunk()
        let format = try header.integer(2)
        let count = try header.integer(2)
        let division = try header.integer(2)
        guard format == 0 || format == 1 else { throw Failure("仅支持格式 0 和 1 的 MIDI 文件。") }
        guard (1...1024).contains(count), format == 1 || count == 1 else { throw Failure("MIDI 音轨数量无效或超过 1024 轨。") }
        guard (1...0x7FFF).contains(division) else { throw Failure("请使用按拍计时的 MIDI 文件，暂不支持 SMPTE 时间码。") }

        var timeline = Timeline()
        var parsed = 0
        while parsed < count {
            let code = try reader.integer(4)
            var chunk = try reader.chunk()
            guard code == 0x4D54_726B else { continue } // Skip non-track extension chunks.
            try timeline.parseTrack(&chunk)
            parsed += 1
        }

        if count > 1 { timeline.entries.sort { $0.tick < $1.tick } }
        var events: [PianoEvent] = []
        events.reserveCapacity(timeline.eventCount)
        var marks: [ScoreMark] = []
        marks.reserveCapacity(timeline.markCount)
        var bpm = 120
        var tempo = 500_000
        var lastTick = 0
        var elapsed = 0.0
        func advance(to tick: Int) throws {
            elapsed += Double(tick - lastTick) * Double(tempo) / (Double(division) * 1_000_000)
            guard elapsed <= maxDuration + 0.001 else { throw Failure("MIDI 时长超过 4 小时。") }
            lastTick = tick
        }
        for (tick, message) in timeline.entries {
            try advance(to: tick)
            switch message {
            case let .tempo(value):
                tempo = value
                if tick == 0 { bpm = Int((60_000_000.0 / Double(value)).rounded()) }
            case let .channel(status, a, b):
                events.append(PianoEvent(time: min(elapsed, maxDuration), status: status, data1: a, data2: b))
            case let .signature(type, bytes):
                marks.append(ScoreMark(time: min(elapsed, maxDuration), type: type, bytes: bytes))
            }
        }
        try advance(to: timeline.endTick)
        return (events, min(elapsed, maxDuration), bpm, timeline.title, marks)
    }
}
