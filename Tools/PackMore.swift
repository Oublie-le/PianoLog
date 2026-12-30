// Build the five additional instruments from the supplied VCSL Keys and
// Headroom Piano directories. This is a converter for those particular mappings,
// not a general SFZ reader. Preserve the accompanying sample licenses and credits.
// xcrun swiftc -O Tools/PackMore.swift -o /tmp/PackMore
// /tmp/PackMore ../免费钢琴音色 /path/to/new-banks [Steinway Kawai Headroom Knight UprightY]
import AVFoundation
import Foundation

struct PackError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

extension Data {
    mutating func le<T: FixedWidthInteger>(_ n: T) {
        Swift.withUnsafeBytes(of: n.littleEndian) { append(contentsOf: $0) }
    }
}

struct Region {
    let path: URL
    var low = 0, high = 127, soft = 0, hard = 127, root = 60
    var pedalLo = 0, pedalHi = 127, releaseSample = false
    var start = 0, cents = 0.0, gain = 1.0, power = 1.76
    var attack = 0.004, release = 0.4, releaseDecay = 0.0, decay = 0.0, sustain = 1.0
    var rotation = 0
    var bounds: [Int] { [low, high, soft, hard, root, pedalLo, pedalHi, releaseSample ? 1 : 0] }
    func metadata(rate: Double) -> [Double] {
        [rate, cents, gain, power, attack, release, releaseDecay, decay, sustain, Double(rotation)]
    }
}

typealias Fields = [String: String]

func lines(_ text: String) -> [String] {
    text.split(whereSeparator: { $0.isNewline }).compactMap {
        let s = $0.components(separatedBy: "//")[0].trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? nil : s
    }
}

func fields(_ text: String) -> Fields {
    var values = Fields()
    for line in lines(text) {
        let parts = line.split(separator:"=", maxSplits:1)
        if parts.count == 2 { values[String(parts[0])] = String(parts[1]) }
    }
    return values
}

func value<T: LosslessStringConvertible>(_ fields: Fields, _ key: String, _ fallback: T? = nil) throws -> T {
    if let raw = fields[key] {
        guard let x = T(raw) else { throw PackError("Unexpected \(key)=\(raw)") }
        return x
    }
    if let x = fallback { return x }
    throw PackError("Missing \(key)")
}

func vcsl(_ dir: URL, _ name: String) throws -> [Region] {
    let file = dir.appendingPathComponent(name + ".sfz")
    let source = try String(contentsOf: file, encoding: .utf8)
    let groups = lines(source).joined(separator: "\n").components(separatedBy: "<group>")
    let global = fields(groups[0])
    var result = [Region]()
    for group in groups.dropFirst() {
        let regions = group.components(separatedBy: "<region>")
        let base = global.merging(fields(regions[0])) { _, b in b }
        if base["on_locc64"] != nil { continue }  // Knight mechanical pedal noises.
        for body in regions.dropFirst() {
            let f = base.merging(fields(body)) { _, b in b }
            guard let sample = f["sample"], sample.hasPrefix(name + "/"),
                  !sample.contains(".."), sample.hasSuffix(".flac") else {
                throw PackError("Bad sample in \(name)")
            }
            var r = Region(path: dir.appendingPathComponent(sample))
            r.low = try value(f, "lokey")
            r.high = try value(f, "hikey")
            r.soft = try value(f, "lovel", 0)
            r.hard = try value(f, "hivel", 127)
            r.root = try value(f, "pitch_keycenter")
            r.pedalLo = try value(f, "locc64", 0)
            r.pedalHi = try value(f, "hicc64", 127)
            r.releaseSample = f["trigger"] == "release"
            r.start = try value(f, "offset", 0)
            r.cents = try value(f, "tune", 0.0)
            let db = try value(f, "global_volume", 0.0) + value(f, "volume", 0.0)
            r.gain = pow(10, db / 20)
            r.power = try value(f, "amp_veltrack", 100.0) / 50
            r.attack = try value(f, "ampeg_attack", 0.0)
            r.release = try value(f, "ampeg_release", 0.4)
            r.releaseDecay = try value(f, "rt_decay", 0.0)
            r.decay = try value(f, "ampeg_decay", 0.0)
            r.sustain = try value(f, "ampeg_sustain", 100.0) / 100
            r.rotation = try value(f, "seq_position", 0)
            let cycle = try value(f, "seq_length", 1)
            // Upright Y has one three-way release set. The two-way player uses
            // the first two recordings, keeping both aligned with their attacks.
            if r.releaseSample && cycle == 3 && r.rotation == 3 { continue }
            guard (0...2).contains(r.rotation), r.rotation <= cycle else {
                throw PackError("Unexpected sequence in \(sample)")
            }
            result.append(r)
        }
    }
    for i in result.indices where result[i].releaseSample && result[i].rotation != 0 {
        // A few Y release pairs have only one active region in the source.
        // Reuse it for both strikes instead of referencing commented-out files.
        let r = result[i]
        let pair = result.contains { $0.bounds == r.bounds && $0.rotation == 3 - r.rotation }
        if !pair { result[i].rotation = 0 }
    }
    return result
}

func headroom(_ dir: URL) throws -> [Region] {
    func document(_ file: String) throws -> [String] {
        lines(try String(contentsOf: dir.appendingPathComponent(file), encoding: .utf8))
    }
    let main = try document("Headroom Piano (NoFX).sfz")
    var defines = Fields()
    for line in main where line.hasPrefix("#define ") {
        let parts = line.split(whereSeparator: { $0.isWhitespace })
        guard parts.count == 3 else { throw PackError("Malformed definition") }
        defines[String(parts[1])] = String(parts[2])
    }
    let controls = fields(main.joined(separator:"\n"))
    let release = try value(controls, "set_hdcc$RELEASE", 0.4) * value(controls, "ampeg_release_oncc$RELEASE", 2.0)
    let regions = try document("Data/region.txt").filter { $0.hasPrefix("<region>") }
    var layers = [Region]()
    for mic in ["CLOSE", "DECCA"] {
        let micGain = try value(controls, mic == "CLOSE" ? "set_hdcc$C_VOL" : "set_hdcc$D_VOL", 0.0)
        for v in 1...5 {
            let db: Double = try value(defines, "$VOL_VEL\(v)")
            for line in regions {
                let parts = line.split(separator: " ")
                guard parts.count >= 8, parts[2] == "$KEY", let key = Int(parts[3]) else {
                    throw PackError("Bad Headroom key in \(line)")
                }
                let zone = fields(parts[4...5].joined(separator:"\n"))
                let sample = "Samples/HEADROOM PIANO LEVEL\(v) \(mic) \(key).flac"
                var r = Region(path: dir.appendingPathComponent(sample))
                r.low = try value(zone, "lokey")
                r.high = try value(zone, "hikey")
                r.soft = try value(defines, "$LOVEL\(v)")
                r.hard = try value(defines, "$HIVEL\(v)")
                r.root = key
                r.gain = micGain * pow(10, db / 20)
                r.power = 2
                r.attack = 0.001
                r.release = release + (line.contains("ampeg_release_oncc$DAMPER=10") ? 10 : 0)
                layers.append(r)
            }
        }
    }
    return layers
}

func check(_ list: [Region], _ name: String) throws {
    let expected = name == "Headroom" ? 2 : 1
    let mappings = list.filter { !$0.releaseSample }
    let points = Set(mappings.flatMap { [$0.pedalLo, $0.pedalHi + 1] }).filter { $0 <= 127 }.sorted()
    guard !list.isEmpty, points.first == 0 else { throw PackError("Empty mapping") }
    for r in list {
        guard r.bounds.allSatisfy({ (0...127).contains($0) }),
              r.low <= r.high, r.soft <= r.hard, r.pedalLo <= r.pedalHi,
              r.metadata(rate:48000).allSatisfy({ Float($0).isFinite }),
              r.gain > 0, r.start >= 0 else { throw PackError("Invalid region \(r.path)") }
    }
    for cc in points {
        for turn in 1...2 {
            var attacks = [Int](repeating: 0, count: 128 * 128)
            for r in mappings where (r.pedalLo...r.pedalHi).contains(cc) && (r.rotation == 0 || r.rotation == turn) {
                for k in r.low...r.high {
                    for v in r.soft...r.hard { attacks[128*k+v] += 1 }
                }
            }
            for k in 21...108 {
                for v in 1...127 where attacks[128*k+v] != expected {
                    throw PackError("\(name) key \(k) velocity \(v) pedal \(cc) rotation \(turn) coverage differs")
                }
            }
        }
    }
    print("\(name) \(list.count) regions, \(mappings.count) attacks. 88 x 127, both rotations, all pedal values: \(expected) layers")
}

func pack(_ list: [Region], name: String, file: URL) throws {
    try check(list, name)
    var index = Data("PLGRAND2".utf8)
    index.le(UInt32(48_000))
    index.le(UInt32(list.count))
    var offset = UInt64(16 + list.count * 64)
    try Data(count: Int(offset)).write(to: file, options:.withoutOverwriting)
    let output = try FileHandle(forWritingTo: file)
    defer { try? output.close() }
    try output.seek(toOffset: offset)
    var rates = Set<Int>()
    for r in list {
        try autoreleasepool {
            let source = try AVAudioFile(forReading:r.path, commonFormat:.pcmFormatFloat32, interleaved:true)
            let format = source.processingFormat
            let channels = Int(format.channelCount)
            let length = Int(source.length)
            guard channels == 1 || channels == 2, length > r.start + 8,
                  length < Int(format.sampleRate)*120, format.isInterleaved,
                  let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity:AVAudioFrameCount(length)) else {
                throw PackError("Bad format for \(r.path)")
            }
            try source.read(into:b)
            guard b.frameLength == length, let pcm = b.floatChannelData?[0] else {
                throw PackError("Read error for \(r.path)")
            }
            var peak: Float=0
            for i in (channels * r.start)..<(channels * length) {
                let x = abs(pcm[i])
                guard x <= 1 else { throw PackError("Invalid sample for \(r.path)") }
                peak = max(peak, x)
            }
            guard peak > 0 else { throw PackError("Silent sample for \(r.path)") }
            rates.insert(Int(format.sampleRate))
            index.le(offset)
            index.le(UInt32(length))
            index.le(UInt32(r.start))
            for value in r.bounds { index.append(UInt8(value)) }
            for number in r.metadata(rate:format.sampleRate) { index.le(Float(number).bitPattern) }
            if channels == 2 {
                let bytes = Data(bytesNoCopy:pcm, count:length*8, deallocator:.none)
                try withExtendedLifetime(b) { try output.write(contentsOf: bytes) }
            } else {
                var bytes = Data(capacity:length*8)
                for i in 0..<length {
                    bytes.le(pcm[i].bitPattern)
                    bytes.le(pcm[i].bitPattern)
                }
                try output.write(contentsOf:bytes)
            }
            offset += UInt64(length * 8)
        }
    }
    guard index.count == 16 + 64 * list.count, try output.offset() == offset else {
        throw PackError("File length mismatch")
    }
    try output.seek(toOffset:0)
    try output.write(contentsOf:index)
    try output.synchronize()
    print("\(name) \(offset) bytes. Original rates \(rates.sorted())")
}

func run() throws {
    let args = CommandLine.arguments
    guard args.count >= 3 else { throw PackError("Usage: PackMore <instrument folder> <output directory> [names...]") }
    let root = URL(fileURLWithPath: args[1], isDirectory:true)
    let output = URL(fileURLWithPath: args[2], isDirectory:true)
    try FileManager.default.createDirectory(at:output, withIntermediateDirectories:true)
    let mappings = ["Steinway":"Grand Piano, S Model B 1895", "Kawai":"Grand Piano, K",
                    "Knight":"Upright Piano, Knight", "UprightY":"Upright Piano, Y"]
    let names = args.count > 3 ? Array(args.dropFirst(3)) : ["Steinway","Kawai","Headroom","Knight","UprightY"]
    for name in names {
        let list: [Region]
        if name == "Headroom" {
            list = try headroom(root.appendingPathComponent("Headroom Piano"))
        } else if let mapping = mappings[name] {
            list = try vcsl(root.appendingPathComponent("VCSL Keys"), mapping)
        } else { throw PackError("Unknown bank \(name)") }
        try pack(list, name: name, file: output.appendingPathComponent(name + ".bank"))
    }
}

do { try run() } catch {
    FileHandle.standardError.write(Data("\(error)\n".utf8))
    exit(1)
}
