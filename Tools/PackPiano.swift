// Build from the unzipped sfzinstruments/SalamanderGrandPiano folder.
// xcrun swiftc -O Tools/PackPiano.swift -o /tmp/PackPiano
// /tmp/PackPiano /path/to/SalamanderGrandPiano /path/to/new/Salamander.bank
// Keep Salamander-Credits.txt with the bank. No networking or external codecs.
import AVFoundation
import Foundation

struct BankError: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

struct Sample {
    let name: String
    let start: Int
}

func samples(in root: URL) throws -> [Sample] {
    let notes = (0..<30).map { index in
        ["A","C","D#","F#"][index % 4] + String((index + 3) / 4)
    }
    var result = [Sample]()
    for layer in 1...16 {
        let file = root.appendingPathComponent(String(format:"Data/vel_%02d.txt",layer))
        let settings = try String(contentsOf:file, encoding:.utf8)
        var offsets: [Int:Int] = [:]
        for line in settings.split(whereSeparator: { $0.isNewline }) {
            let parts = line.split(whereSeparator: { $0.isWhitespace })
            guard parts.count == 3, parts[0] == "#define", parts[1].hasPrefix("$OFF"),
                  let i = Int(parts[1].dropFirst(4)), let frame = Int(parts[2]) else { continue }
            offsets[i] = frame
        }
        for (i, note) in notes.enumerated() {
            guard let offset = offsets[i + 1] else { throw BankError("Missing offset for \(note)v\(layer)") }
            // Leave 2 ms of lead-in to avoid cutting the attack. All original frames remain in the bank.
            result.append(Sample(name:"\(note)v\(layer)", start:max(offset - 96, 0)))
        }
    }
    for prefix in ["harmL", "harmS"] {
        for note in notes.prefix(23) { result.append(Sample(name:prefix + note, start:0)) }
    }
    for key in 1...88 { result.append(Sample(name:"rel\(key)", start:0)) }
    return result
}

extension Data {
    mutating func appendLE<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of:value.littleEndian) { append(contentsOf:$0) }
    }
}

func pack(_ root: URL, to destination: URL) throws {
    let list = try samples(in:root)
    guard list.count == 614, Set(list.map(\.name)).count == 614 else { throw BankError("Unexpected sample list") }
    // PLGRAND1, u32 sample rate, u32 count, then one (u64 offset, u32 frames, u32 start)
    // per sample. All numbers are little endian. Audio is interleaved stereo Float32.
    var directory = Data("PLGRAND1".utf8)
    directory.appendLE(UInt32(48_000))
    directory.appendLE(UInt32(list.count))
    var position = UInt64(16 + 16 * list.count)
    try Data(count: Int(position)).write(to:destination,options:.withoutOverwriting)
    let output = try FileHandle(forWritingTo:destination)
    defer { try? output.close() }
    try output.seek(toOffset:position)
    for (index, sample) in list.enumerated() {
        try autoreleasepool {
            let path = root.appendingPathComponent("Samples").appendingPathComponent(sample.name + ".flac")
            let source = try AVAudioFile(forReading:path, commonFormat:.pcmFormatFloat32, interleaved:true)
            guard source.processingFormat.channelCount == 2, source.processingFormat.sampleRate == 48_000,
                  source.processingFormat.isInterleaved, source.length > sample.start, source.length < 48_000 * 120,
                  let buffer = AVAudioPCMBuffer(pcmFormat:source.processingFormat, frameCapacity:AVAudioFrameCount(source.length)) else {
                throw BankError("Unexpected format at \(path.path)")
            }
            try source.read(into:buffer)
            guard buffer.frameLength == source.length, let pcm = buffer.floatChannelData?[0] else {
                throw BankError("Incomplete read at \(path.path)")
            }
            let frames = Int(buffer.frameLength)
            var peak = Float(0)
            for j in 0..<(2 * frames) {
                let x = abs(pcm[j])
                guard x <= 1 else { throw BankError("Invalid PCM at \(path.path)") }
                peak = max(peak, x)
            }
            guard peak > 0 else { throw BankError("Empty sample at \(path.path)") }
            let end = min(frames, sample.start + 7200)
            var sum = 0.0, frontPeak = Float(0)
            for j in (2 * sample.start)..<(2 * end) {
                sum += Double(pcm[j]) * Double(pcm[j])
                frontPeak = max(frontPeak, abs(pcm[j]))
            }
            let rms = sqrt(sum / Double(2 * (end - sample.start)))
            print("\(index) \(sample.name) frames=\(frames) start=\(sample.start) rms150=\(rms) peak150=\(frontPeak) peak=\(peak)")
            directory.appendLE(position)
            directory.appendLE(buffer.frameLength)
            directory.appendLE(UInt32(sample.start))
            let data = Data(bytesNoCopy:pcm, count:frames * 8, deallocator:.none)
            try withExtendedLifetime(buffer) { try output.write(contentsOf:data) }
            position += UInt64(data.count)
        }
    }
    guard try output.offset() == position, directory.count == 16 + 16 * list.count else {
        throw BankError("Unexpected file size")
    }
    try output.seek(toOffset:0)
    try output.write(contentsOf:directory)
    try output.synchronize()
    print("Packed \(list.count) stereo samples into \(position) bytes")
}

guard CommandLine.arguments.count == 3 else { throw BankError("Usage: PackPiano <SalamanderGrandPiano folder> <new bank file>") }
try pack(URL(fileURLWithPath:CommandLine.arguments[1], isDirectory:true), to:URL(fileURLWithPath:CommandLine.arguments[2]))
