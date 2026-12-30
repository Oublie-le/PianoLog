import Foundation
import AVFoundation

/// Run in an isolated test directory. All output is retained for inspection.
@main
struct StoreTest {
    static func main() throws {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "work/store",
                       isDirectory: true).appendingPathComponent(UUID().uuidString, isDirectory: true)
        let library = root.appendingPathComponent("Takes", isDirectory: true)
        let exports = root.appendingPathComponent("Export", isDirectory: true)
        let store = TakeStore(folder: library)
        let empty = try store.load()
        precondition(empty.takes.isEmpty && empty.warnings.isEmpty)

        var older = Take(title: "先录", created: Date(timeIntervalSince1970: 10), source: "测试",
                         duration: 0.25, events: [
                            .init(time: 0.03, status: 0x90, data1: 65, data2: 65),
                            .init(time: 0.22, status: 0x80, data1: 65, data2: 41)
                         ])
        try store.save(older)
        older.title = "新名"
        older.archived = true
        try store.save(older)
        let draft = Take(title: "临时录音", created: Date(timeIntervalSince1970: 100), source: "测试",
                         duration: 0.4, events: [
                            .init(time: 0.01, status: 0xB2, data1: 64, data2: 103),
                            .init(time: 0.10, status: 0x92, data1: 60, data2: 90)
                         ], draft: true)
        try store.save(draft)
        let original = try Data(contentsOf: library.appendingPathComponent(draft.id.uuidString + ".json"))
        let damaged = library.appendingPathComponent(UUID().uuidString + ".json")
        let junk = Data("truncated {".utf8)
        try junk.write(to: damaged, options: .withoutOverwriting)
        let first = try store.load()
        precondition(first.takes.count == 2 && first.warnings.count == 2)
        let restored = first.takes[0]
        precondition(restored.id == draft.id && !restored.draft && restored.title.contains("已恢复"))
        precondition(restored.events.count == 4 && restored.events[2].status == 0x82)
        precondition(restored.events[3] == PianoEvent(time: 0.4, status: 0xB2, data1: 64, data2: 0))
        precondition(first.takes[1].id == older.id && first.takes[1].archived && first.takes[1].title == "新名")
        let second = try store.load()
        precondition(second.takes.count == 2 && second.warnings.count == 1)
        precondition(second.takes[0].events == restored.events && !second.takes[0].draft)
        let backups = try fm.contentsOfDirectory(at: library.appendingPathComponent("Recovery"),
                                                 includingPropertiesForKeys: nil)
        precondition(backups.count == 1)
        let backup = try Data(contentsOf: backups[0]), damagedAfter = try Data(contentsOf: damaged)
        precondition(backup == original && damagedAfter == junk)

        let taken = exports.appendingPathComponent(restored.filename + ".mid")
        let other = exports.appendingPathComponent(restored.filename + " 2.wav")
        try fm.createDirectory(at: exports, withIntermediateDirectories: true)
        try junk.write(to: taken, options: .withoutOverwriting)
        try junk.write(to: other, options: .withoutOverwriting)
        var progress: [Double] = []
        let pair = try TakeStore.export(restored, mode: .both, folder: exports) { progress.append($0) }
        precondition(progress.count > 5 && progress.first == 0 && progress.last == 1 && progress == progress.sorted())
        precondition(pair.map(\.lastPathComponent) == [restored.filename + " 3.mid", restored.filename + " 3.wav"])
        let midi = try MIDIFile.decode(Data(contentsOf: pair[0]))
        precondition(midi.events.count == restored.events.count && midi.title == restored.title)
        let sound = try AVAudioFile(forReading: pair[1])
        precondition(sound.length == 91_200)
        let oldMIDI = try Data(contentsOf: taken), oldWAV = try Data(contentsOf: other)
        precondition(oldMIDI == junk && oldWAV == junk)

        var named = older
        named.title = "../..//外:部\\名"
        let single = try TakeStore.export(named, mode: .midi, folder: exports) { _ in }
        precondition(single.count == 1 && single[0].deletingLastPathComponent().path == exports.path)
        let next = try TakeStore.export(named, mode: .midi, folder: exports) { _ in }
        precondition(single != next)
        let wav = try TakeStore.export(named, mode: .wav, folder: exports) { _ in }
        precondition(wav.count == 1 && wav[0].pathExtension == "wav")
        let files = try fm.contentsOfDirectory(atPath: exports.path)
        precondition(files.count == 7)
        print("StoreTest passed: archive, recovery, damaged file, MIDI + WAV, conflicts, path safety | \(root.path)")
    }
}
