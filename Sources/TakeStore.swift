import Foundation

enum ExportMode { case both, midi, wav }

/// The caller serializes library operations. Each take has its own failure boundary.
struct TakeStore {
    let folder: URL

    init(folder: URL? = nil) {
        self.folder = folder ?? URL.applicationSupportDirectory
            .appendingPathComponent("PianoLog/Takes", isDirectory: true)
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    func save(_ take: Take) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(take.id.uuidString + ".json")
        try JSONEncoder().encode(take).write(to: url, options: .atomic)
    }

    func load() throws -> (takes: [Take], warnings: [String]) {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        let files = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys),
                                               options: .skipsHiddenFiles)
        var takes: [Take] = []
        var warnings: [String] = []
        for file in files where file.pathExtension == "json" {
            do {
                let info = try file.resourceValues(forKeys: keys)
                guard info.isRegularFile == true, info.isSymbolicLink != true,
                      let size = info.fileSize, size <= 128 * 1024 * 1024 else {
                    throw Failure("文件类型或大小异常。")
                }
                let raw = try Data(contentsOf: file)
                var take = try JSONDecoder().decode(Take.self, from: raw)
                guard file.lastPathComponent == take.id.uuidString + ".json",
                      take.created.timeIntervalSinceReferenceDate.isFinite,
                      (0...MIDIFile.maxDuration).contains(take.duration),
                      (4...60_000_000).contains(take.bpm) else { throw Failure("录音信息无效。") }
                var hands = Hands()
                var lastTime = 0.0
                for event in take.events {
                    guard (0x80...0xEF).contains(event.status), event.data1 < 128, event.data2 < 128,
                          (lastTime...MIDIFile.maxDuration).contains(event.time) else {
                        throw Failure("MIDI 消息或时间无效。")
                    }
                    lastTime = event.time
                    if take.draft { hands.apply(event) }
                }
                if take.draft {
                    take.finish(using: hands)
                    take.title += "（已恢复）"
                    do {
                        // Keep an untouched copy of this interrupted snapshot before committing.
                        let backup = folder.appendingPathComponent("Recovery", isDirectory: true)
                        try fm.createDirectory(at: backup, withIntermediateDirectories: true)
                        let copy = backup.appendingPathComponent(UUID().uuidString + ".json")
                        try raw.write(to: copy, options: .withoutOverwriting)
                        try save(take)
                        warnings.append("已从上次中断处恢复《\(take.title)》。")
                    } catch {
                        warnings.append("《\(take.title)》仅在内存中恢复，请先导出。\(error.localizedDescription)")
                    }
                } else if lastTime > take.duration {
                    throw Failure("事件超出录音时长。")
                }
                takes.append(take)
            } catch {
                let reason = error is DecodingError ? "录音内容无法读取。" : error.localizedDescription
                warnings.append("已跳过 \(file.lastPathComponent)，\(reason)")
            }
        }
        takes.sort { $0.created > $1.created }
        return (takes, warnings)
    }

    static func export(_ take: Take, mode: ExportMode, folder: URL, tone: PianoTone = .preferred,
                       progress: @escaping (Double) -> Void) throws -> [URL] {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let midi = mode == .wav ? nil : try take.midi()
        var staged: URL?
        if mode != .midi {
            // The audio writer replaces its target. Give it a private name instead of a user path.
            let temp = folder.appendingPathComponent("PianoLog-\(UUID().uuidString).wav")
            try Data().write(to: temp, options: .withoutOverwriting)
            do {
                try PianoAudio.render(events: take.events, duration: take.duration, to: temp, tone: tone) {
                    if $0 < 1 { progress($0) }
                }
            } catch {
                throw Failure("WAV 未完成，临时文件为 \(temp.lastPathComponent)。\(error.localizedDescription)")
            }
            staged = temp
        } else {
            progress(0)
        }

        // Bound UTF-8 bytes as well as grapheme count for emoji-rich titles.
        var base = take.filename
        while base.utf8.count > 220 { base.removeLast() }
        if base.isEmpty { base = "PianoLog" }
        let extensions = mode == .both ? ["mid", "wav"] : [mode == .midi ? "mid" : "wav"]
        for index in 1...100_000 {
            let stem = index == 1 ? base : "\(base) \(index)"
            let paths = extensions.map { folder.appendingPathComponent(stem + "." + $0) }
            guard paths.allSatisfy({ (try? fm.attributesOfItem(atPath: $0.path)) == nil }) else { continue }
            if let staged {
                let output = paths[paths.count - 1]
                // An exclusive rename also protects files created after the existence check.
                guard renamex_np(staged.path, output.path, UInt32(RENAME_EXCL)) == 0 else {
                    if errno == EEXIST { continue }
                    throw Failure("WAV 已渲染为 \(staged.lastPathComponent)，无法改名。")
                }
            }
            if let midi {
                do {
                    try midi.write(to: paths[0], options: .withoutOverwriting)
                } catch {
                    if staged != nil { throw Failure("已保存 \(paths[1].lastPathComponent)，MIDI 写入失败。\(error.localizedDescription)") }
                    throw error
                }
            }
            progress(1)
            return paths
        }
        throw Failure("同名文件过多，请更改曲名或选择其他文件夹。")
    }
}
