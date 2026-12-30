import AVFoundation
import AudioToolbox
import CryptoKit
import Darwin
import Foundation

/// Expand a bundled library or one downloaded instrument on a worker queue.
enum BankCache {
    private static let names = ["Salamander", "Steinway", "Kawai", "Headroom", "Knight", "UprightY"]
    private static let marker = "studio.pianolog.recorder.bank-v1"

    private struct Sample: Decodable {
        let path: String
        let sha256: String
    }

    private struct Manifest: Decodable {
        let header: Data
        let size: Int
        let sha256: String
        let files: [Sample]
    }

    struct Pack: Decodable {
        let filename: String
        let size: Int
        let sha256: String
    }

    private struct PackHeader: Decodable {
        let bank: String
        let credits: String
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    private static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func validHash(_ text: String) -> Bool {
        text.utf8.count == 64 && text.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    private static func uint32(_ data: Data, at offset: Int = 0) -> Int {
        data.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self))) }
    }

    private static func validate(_ bank: Manifest, name: String) throws {
        let first = name == "Salamander"
        let stride = first ? 16 : 64
        let header = bank.header
        let invalid = Failure("音色索引损坏（\(name)）。请重新下载完整的应用。")
        func word(_ i: Int) -> Int { uint32(header, at: i) }
        guard (1...614).contains(bank.files.count), !first || bank.files.count == 614,
              header.count == 16 + bank.files.count * stride,
              header.prefix(8) == Data((first ? "PLGRAND1" : "PLGRAND2").utf8),
              word(8) == 48000, word(12) == bank.files.count,
              validHash(bank.sha256), bank.size < 4_294_967_296 else { throw invalid }
        var offset = header.count
        for (i, sample) in bank.files.enumerated() {
            let base = 16 + i * stride
            let frames = word(base + 8)
            let parts = sample.path.components(separatedBy: "/")
            guard word(base) == offset, word(base + 4) == 0, frames > word(base + 12) + 7,
                  frames <= 120 * 48000, validHash(sample.sha256),
                  sample.path.hasSuffix(".flac"), !sample.path.contains("\0"),
                  !sample.path.contains("\\"),
                  parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { throw invalid }
            offset += frames * 8
        }
        guard offset == bank.size else { throw invalid }
    }

    // Store the verified digest and exact modification time on the staged file.
    // The marker follows the inode through its final atomic rename. On a volume
    // without extended attributes, fall back to checking the cached bytes.
    private static func stamp(_ sha256: String, _ info: stat) -> Data {
        Data("\(sha256):\(info.st_mtimespec.tv_sec):\(info.st_mtimespec.tv_nsec)".utf8)
    }

    private static func ready(_ file: URL, _ bank: Manifest) throws -> Bool {
        var info = stat()
        guard lstat(file.path, &info) == 0 else {
            if errno == ENOENT { return false }
            throw Failure("无法检查本地钢琴音色缓存。")
        }
        guard (info.st_mode & S_IFMT) == S_IFREG else {
            throw Failure("音色缓存中有非普通文件（\(file.lastPathComponent)）。")
        }
        guard info.st_size == bank.size else { return false }
        let expected = stamp(bank.sha256, info)
        var actual = Data(count: expected.count)
        let count = actual.withUnsafeMutableBytes { bytes in
            getxattr(file.path, marker, bytes.baseAddress, bytes.count, 0, XATTR_NOFOLLOW)
        }
        if count == expected.count && actual == expected { return true }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var digest = SHA256()
        while let block = try handle.read(upToCount: 1024 * 1024), !block.isEmpty {
            digest.update(data: block)
        }
        return hex(digest.finalize()) == bank.sha256
    }

    private static func library(_ resources: URL) throws -> [String: Manifest] {
        let manifest = try Data(contentsOf: resources.appendingPathComponent("Banks.json"))
        let banks = try JSONDecoder().decode([String: Manifest].self, from: manifest)
        guard Set(banks.keys) == Set(names) else { throw Failure("钢琴音色清单不完整。") }
        for (name, bank) in banks { try validate(bank, name: name) }
        return banks
    }

    static func packs(resources: URL) throws -> [String: Pack] {
        let catalog = try Data(contentsOf: resources.appendingPathComponent("Packs.json"))
        return try JSONDecoder().decode([String: Pack].self, from: catalog)
    }

    /// PLPACK01 contains no paths. Both the destination name and the sample
    /// order come from the app. Verify the entire download before staging PCM,
    /// including on a repeat import where no new output needs to be written.
    static func install(pack: URL, resources: URL, destination: URL,
                        progress: (Double, String) -> Void) throws -> String {
        let invalid = Failure("音色包不完整或已损坏，请重新下载。")
        let unsupported = Failure("无法识别这个音色包，请选择适用于当前版本的 PianoLog 音色包。")
        guard pack.isFileURL, try pack.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
        else { throw unsupported }
        let file = try FileHandle(forReadingFrom: pack)
        defer { try? file.close() }
        let size = try file.seekToEnd()
        guard size >= 12, size <= 1_073_741_824 else { throw invalid }
        try file.seek(toOffset: 0)
        func read(_ count: Int) throws -> Data {
            guard let bytes = try file.read(upToCount: count), bytes.count == count else { throw invalid }
            return bytes
        }
        let prefix = try read(12)
        guard prefix.prefix(8) == Data("PLPACK01".utf8) else { throw unsupported }
        let length = uint32(prefix, at: 8)
        guard (1...65_536).contains(length) else { throw invalid }
        let metadata = try read(length)
        guard let header = try? JSONDecoder().decode(PackHeader.self, from: metadata),
              let name = names.first(where: { $0 == header.bank }) else { throw unsupported }
        guard let info = try packs(resources: resources)[name], validHash(info.sha256),
              let bank = try library(resources)[name]
        else { throw unsupported }
        guard size == info.size else { throw invalid }
        progress(0, name)

        var digest = SHA256()
        digest.update(data: prefix)
        digest.update(data: metadata)
        let start = try file.offset()
        func sampleSize(_ bytes: Data) throws -> Int {
            let count = uint32(bytes)
            guard (1...16_777_216).contains(count) else { throw invalid }
            return count
        }
        for sample in bank.files {
            try autoreleasepool {
                let field = try read(4)
                let bytes = try read(sampleSize(field))
                guard hex(SHA256.hash(data: bytes)) == sample.sha256 else { throw invalid }
                digest.update(data: field)
                digest.update(data: bytes)
                progress(0.15 * Double(try file.offset()) / Double(size), name)
            }
        }
        guard try file.offset() == size, try file.seekToEnd() == size,
              hex(digest.finalize()) == info.sha256 else { throw invalid }

        let target = destination.appendingPathComponent(name + ".bank")
        if try !ready(target, bank) {
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            try file.seek(toOffset: start)
            try unpack(bank, target: target, source: { _ in
                try read(sampleSize(read(4)))
            }) { bytes in
                progress(0.15 + 0.84 * Double(bytes) / Double(bank.size), name)
            }
        }
        progress(1, name)
        return name
    }

    static func restore(resources: URL, destination: URL, progress: (Double, String) -> Void) throws {
        let banks = try library(resources)
        let source = resources.appendingPathComponent("Pianos", isDirectory: true).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let total = banks.values.reduce(0) { $0 + $1.size }
        var done = 0
        for name in names {
            guard let bank = banks[name] else { throw Failure("缺少 \(name) 音色。") }
            let target = destination.appendingPathComponent(name + ".bank")
            if try !ready(target, bank) {
                progress(Double(done) / Double(total), name)
                try unpack(bank, target: target, source: { sample in
                    let input = source.appendingPathComponent(sample.path).resolvingSymlinksInPath()
                    guard input.path.hasPrefix(source.path + "/"),
                          try input.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
                    else { throw Failure("钢琴采样路径异常（\(sample.path)）。") }
                    return try Data(contentsOf: input, options: .mappedIfSafe)
                }) { bytes in
                    progress(Double(done + bytes) / Double(total), name)
                }
            }
            done += bank.size
            progress(Double(done) / Double(total), name)
        }
    }

    // Core Audio reads just the verified FLAC held in memory. This avoids
    // extracting a second copy of the compressed library to temporary files.
    private static func decode(_ flac: Data, path: String) throws -> AVAudioPCMBuffer {
        let invalid = Failure("钢琴采样格式异常（\(path)）。")
        let bytes = flac as NSData
        defer { withExtendedLifetime(bytes) {} }
        var stream: AudioFileID?
        let status = AudioFileOpenWithCallbacks(Unmanaged.passUnretained(bytes).toOpaque(), {
            context, position, requested, output, count in
            let data = Unmanaged<NSData>.fromOpaque(context).takeUnretainedValue()
            guard position >= 0, position < data.length else {
                count.pointee = 0
                return noErr
            }
            let length = min(Int(requested), data.length - Int(position))
            output.copyMemory(from: data.bytes.advanced(by: Int(position)), byteCount: length)
            count.pointee = UInt32(length)
            return noErr
        }, nil, { Int64(Unmanaged<NSData>.fromOpaque($0).takeUnretainedValue().length) }, nil,
        kAudioFileFLACType, &stream)
        guard status == noErr, let stream else { throw invalid }
        defer { AudioFileClose(stream) }
        var decoder: ExtAudioFileRef?
        guard ExtAudioFileWrapAudioFileID(stream, false, &decoder) == noErr, let decoder else { throw invalid }
        defer { ExtAudioFileDispose(decoder) }
        var source = AudioStreamBasicDescription()
        var sourceSize = UInt32(MemoryLayout.size(ofValue: source))
        var length: Int64 = 0
        var lengthSize = UInt32(MemoryLayout.size(ofValue: length))
        guard ExtAudioFileGetProperty(decoder, kExtAudioFileProperty_FileDataFormat, &sourceSize, &source) == noErr,
              source.mChannelsPerFrame == 2,
              ExtAudioFileGetProperty(decoder, kExtAudioFileProperty_FileLengthFrames, &lengthSize, &length) == noErr,
              length > 0, length <= 120 * 48000,
              let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: source.mSampleRate,
                                         channels: 2, interleaved: true),
              ExtAudioFileSetProperty(decoder, kExtAudioFileProperty_ClientDataFormat,
                                      sourceSize, format.streamDescription) == noErr,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(length))
        else { throw invalid }
        buffer.frameLength = UInt32(length)
        var frames = buffer.frameLength
        guard ExtAudioFileRead(decoder, &frames, buffer.mutableAudioBufferList) == noErr,
              frames == UInt32(length), frames == buffer.frameLength
        else { throw Failure("钢琴采样读取不完整（\(path)）。") }
        return buffer
    }

    private static func unpack(_ bank: Manifest, target: URL, source: (Sample) throws -> Data,
                               progress: (Int) -> Void) throws {
        let directory = target.deletingLastPathComponent()
        if let free = try directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage, free < bank.size {
            let space = ByteCountFormatter.string(fromByteCount: Int64(bank.size), countStyle: .file)
            throw Failure("磁盘空间不足。此音色需要约 \(space) 可用空间。")
        }
        let temp = directory.appendingPathComponent(".\(target.lastPathComponent).\(UUID().uuidString).partial")
        try bank.header.write(to: temp, options: .withoutOverwriting)
        var published = false
        // Only an unpublished staging file created by this invocation is ours
        // to discard. A successful swap leaves the prior file at this path.
        defer { if !published { _ = unlink(temp.path) } }
        let file = try FileHandle(forWritingTo: temp)
        defer { try? file.close() }
        try file.seekToEnd()
        var digest = SHA256()
        digest.update(data: bank.header)
        var position = bank.header.count
        for sample in bank.files {
            try autoreleasepool {
                let input = try source(sample)
                guard hex(SHA256.hash(data: input)) == sample.sha256
                else { throw Failure("钢琴采样校验失败（\(sample.path)）。") }
                let buffer = try decode(input, path: sample.path)
                let length = Int(buffer.frameLength)
                guard position + length * 8 <= bank.size, let pcm = buffer.floatChannelData?[0]
                else { throw Failure("钢琴采样读取不完整（\(sample.path)）。") }
                try withExtendedLifetime(buffer) {
                    let bytes = Data(bytesNoCopy: pcm, count: length * 8, deallocator: .none)
                    try file.write(contentsOf: bytes)
                    digest.update(data: bytes)
                    position += bytes.count
                }
            }
            progress(position)
        }
        guard position == bank.size, try file.offset() == UInt64(bank.size),
              hex(digest.finalize()) == bank.sha256 else {
            throw Failure("钢琴音色校验失败（\(target.lastPathComponent)）。")
        }
        try file.synchronize()
        try file.close()
        var info = stat()
        if lstat(temp.path, &info) == 0 {
            _ = stamp(bank.sha256, info).withUnsafeBytes {
                setxattr(temp.path, marker, $0.baseAddress, $0.count, 0, XATTR_NOFOLLOW)
            }
        }
        // Publish only complete banks. When replacing a stale file, keep the
        // previous inode at the staging path so even a failed swap loses nothing.
        if renamex_np(temp.path, target.path, UInt32(RENAME_EXCL)) != 0 {
            let failure = Failure("无法保存钢琴音色（\(target.lastPathComponent)）。")
            guard errno == EEXIST else { throw failure }
            // Another importer may have finished while we were decoding.
            if try ready(target, bank) { return }
            guard lstat(target.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
                  renamex_np(temp.path, target.path, UInt32(RENAME_SWAP)) == 0 else {
                throw failure
            }
        }
        published = true
    }
}
