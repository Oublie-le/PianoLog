import AVFoundation
import CryptoKit
import Darwin
import Foundation

/// Materialize the bundled, losslessly compressed instruments outside the signed
/// app. Run on a worker queue, before a sampler is opened or any audio starts.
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

    private static func validate(_ bank: Manifest, name: String) throws {
        let first = name == "Salamander"
        let stride = first ? 16 : 64
        let header = bank.header
        let invalid = Failure("音色索引损坏（\(name)）。请重新下载完整的应用。")
        func word(_ i: Int) -> Int {
            header.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: i, as: UInt32.self))) }
        }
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

    static func restore(resources: URL, destination: URL, progress: (Double, String) -> Void) throws {
        let manifest = try Data(contentsOf: resources.appendingPathComponent("Banks.json"))
        let banks = try JSONDecoder().decode([String: Manifest].self, from: manifest)
        guard Set(banks.keys) == Set(names) else { throw Failure("钢琴音色清单不完整。") }
        let source = resources.appendingPathComponent("Pianos", isDirectory: true).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        var total = 0
        for (name, bank) in banks {
            try validate(bank, name: name)
            total += bank.size
        }
        var done = 0
        for name in names {
            guard let bank = banks[name] else { throw Failure("缺少 \(name) 音色。") }
            let target = destination.appendingPathComponent(name + ".bank")
            if try !ready(target, bank) {
                progress(Double(done) / Double(total), name)
                try unpack(bank, source: source, target: target) { bytes in
                    progress(Double(done + bytes) / Double(total), name)
                }
            }
            done += bank.size
            progress(Double(done) / Double(total), name)
        }
    }

    private static func unpack(_ bank: Manifest, source: URL, target: URL,
                               progress: (Int) -> Void) throws {
        let directory = target.deletingLastPathComponent()
        if let free = try directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage, free < bank.size {
            throw Failure("磁盘空间不足。完整钢琴音色缓存约需 8 GB。")
        }
        let temp = directory.appendingPathComponent(".\(target.lastPathComponent).\(UUID().uuidString).partial")
        try bank.header.write(to: temp, options: .withoutOverwriting)
        let file = try FileHandle(forWritingTo: temp)
        defer { try? file.close() }
        try file.seekToEnd()
        var digest = SHA256()
        digest.update(data: bank.header)
        var position = bank.header.count
        for sample in bank.files {
            try autoreleasepool {
                let input = source.appendingPathComponent(sample.path).resolvingSymlinksInPath()
                guard input.path.hasPrefix(source.path + "/"),
                      try input.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true,
                      hex(SHA256.hash(data: try Data(contentsOf: input, options: .mappedIfSafe))) == sample.sha256
                else { throw Failure("钢琴采样校验失败（\(sample.path)）。请重新下载完整的应用。") }
                let flac = try AVAudioFile(forReading: input, commonFormat: .pcmFormatFloat32, interleaved: true)
                let format = flac.processingFormat
                let length = flac.length
                guard format.channelCount == 2, format.isInterleaved, length > 0,
                      length <= 120 * 48000, position + Int(length) * 8 <= bank.size,
                      let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(length))
                else { throw Failure("钢琴采样格式异常（\(sample.path)）。") }
                try flac.read(into: buffer)
                guard buffer.frameLength == length, let pcm = buffer.floatChannelData?[0]
                else { throw Failure("钢琴采样读取不完整（\(sample.path)）。") }
                try withExtendedLifetime(buffer) {
                    let bytes = Data(bytesNoCopy: pcm, count: Int(length) * 8, deallocator: .none)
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
            guard errno == EEXIST, lstat(target.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
                  renamex_np(temp.path, target.path, UInt32(RENAME_SWAP)) == 0 else {
                throw Failure("无法保存钢琴音色（\(target.lastPathComponent)）。")
            }
        }
    }
}
