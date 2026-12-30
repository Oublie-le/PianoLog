import CoreMIDI
import Foundation

/// Run as a separate executable alongside MIDIInput.swift. This uses a temporary
/// local virtual source only and does not open a hardware output port.
@main
struct InputTest {
    struct TestError: Error, CustomStringConvertible {
        let description: String
        init(_ text: String) { description = text }
    }

    static func check(_ status: OSStatus) throws {
        guard status == noErr else { throw TestError("CoreMIDI error \(status)") }
    }

    static func wait(_ label: String, until condition: () -> Bool) throws {
        let end = Date().addingTimeInterval(3)
        while !condition() && Date() < end {
            RunLoop.main.run(until: Date().addingTimeInterval(0.005))
        }
        guard condition() else { throw TestError("Timeout: \(label)") }
    }

    static func emit(_ source: MIDIEndpointRef, _ batches: [(UInt64, [UInt32])]) throws {
        var list = MIDIEventList()
        try withUnsafeMutablePointer(to: &list) { ptr in
            var last = MIDIEventListInit(ptr, ._1_0)
            for (tick, words) in batches {
                let next: UnsafeMutablePointer<MIDIEventPacket>? = words.withUnsafeBufferPointer { buffer in
                    MIDIEventListAdd(ptr, MemoryLayout<MIDIEventList>.size, last, tick,
                                     buffer.count, buffer.baseAddress!)
                }
                guard let next else { throw TestError("Failed to fill event list") }
                last = next
            }
            try check(MIDIReceivedEventList(source, ptr))
        }
    }

    static func main() throws {
        var client = MIDIClientRef()
        try check(MIDIClientCreateWithBlock("PianoLog Test" as CFString, &client, nil))
        defer { MIDIClientDispose(client) }
        let input = MIDIInput()
        var sources: [PianoSource] = []
        var events: [UInt32] = []
        var timestamps: [UInt64] = []
        var disconnects = 0
        var failures: [String] = []
        input.onSources = { precondition(Thread.isMainThread); sources = $0 }
        input.onDisconnect = { precondition(Thread.isMainThread); disconnects += 1 }
        input.onError = { failures.append($0) }
        input.onEvent = { time, status, a, b in
            precondition(Thread.isMainThread)
            timestamps.append(time)
            events.append(0x20000000 | (UInt32(status) << 16) | (UInt32(a) << 8) | UInt32(b))
        }
        try input.start()
        defer { input.stop() }
        var source = MIDIEndpointRef()
        let name = "PianoLog In Test \(ProcessInfo.processInfo.processIdentifier)"
        try check(MIDISourceCreateWithProtocol(client, name as CFString, ._1_0, &source))
        defer { if source != 0 { MIDIEndpointDispose(source) } }
        var id: Int32 = 0
        try check(MIDIObjectGetIntegerProperty(source, kMIDIPropertyUniqueID, &id))
        try wait("virtual input discovery") { sources.contains { $0.id == id && $0.name.contains(name) } }
        input.select(id)
        input.select(id)
        let notes = (0..<16).map { UInt32(0x20903C50) | UInt32($0 << 16) }
        let controls: [UInt32] = [0x20BF407F, 0x20BF4023, 0x20BF4000, 0x20A13C44, 0x20C51200,
                                  0x20D63400, 0x20E72361, 0x209F3C00]
        let releases = (0..<15).map { UInt32(0x20803C32) | UInt32($0 << 16) }
        let first = mach_absolute_time() - 10_000
        let second = first + 5_000
        try emit(source, [(first, notes), (second, controls + releases)])
        let expected = notes + controls + releases
        try wait("channel messages") { events.count >= expected.count }
        precondition(events == expected, "Event order, count, velocity or bytes changed")
        precondition(timestamps == Array(repeating: first, count: notes.count)
                     + Array(repeating: second, count: controls.count + releases.count))
        // The first release below is sent while the main queue cannot yet
        // process the callback. It must not leak into the next connection.
        try emit(source, [(0, [0x20803C64])])
        input.select(nil)
        try emit(source, [(0, [0x20803D64])])
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        precondition(events == expected)
        input.select(id)
        try emit(source, [(0, [0x20803E64])])
        try wait("reselect") { events.last == 0x20803E64 }
        precondition(events.count == expected.count + 1 && timestamps.last! > 0)
        try check(MIDIEndpointDispose(source))
        source = 0
        try wait("unplug") { disconnects == 1 && !sources.contains { $0.id == id } }
        input.stop()
        try input.start()
        precondition(failures.isEmpty, failures.joined(separator: ", "))
        print("PASS CoreMIDI virtual input: \(events.count) messages, 16 channels, host time, CC64, reconnect, unplug, restart")
    }
}
