import CoreMIDI
import Foundation

struct PianoSource: Identifiable, Equatable {
    let id: Int32
    let name: String
}

/// The owner calls start, select and stop on the main thread. CoreMIDI's
/// high-priority thread only copies the events and submits a batch to the UI.
final class MIDIInput {
    var onSources: (([PianoSource]) -> Void)?
    var onEvent: ((UInt64, UInt8, UInt8, UInt8) -> Void)?
    var onDisconnect: (() -> Void)?
    var onError: ((String) -> Void)?

    private var client = MIDIClientRef()
    private var port = MIDIPortRef()
    private var endpoints: [Int32: MIDIEndpointRef] = [:]
    private var sources: [PianoSource] = []
    private var wanted: Int32?
    private var connected: MIDIEndpointRef?
    private var generation: UInt = 0

    func start() throws {
        guard port == 0 else { return }
        if client == 0 {
            let status = MIDIClientCreateWithBlock("PianoLog" as CFString, &client) { [weak self] _ in
                DispatchQueue.main.async { [weak self] in self?.refresh() }
            }
            try Self.check(status, "无法启动系统 MIDI 服务")
        }
        // Request MIDI 1.0 channel voice packets. CoreMIDI handles conversion
        // and framing, including running status on physical DIN connections.
        let status = MIDIInputPortCreateWithProtocol(client, "PianoLog In" as CFString,
                                                     ._1_0, &port) { [weak self] list, context in
            guard let context else { return }
            let ticket = UInt(bitPattern: context)
            let events = Self.read(list)
            guard !events.isEmpty else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                for event in events {
                    // Even an already queued packet is invalid after a switch.
                    guard self.generation == ticket, self.connected != nil else { return }
                    self.onEvent?(event.tick, event.status, event.a, event.b)
                }
            }
        }
        try Self.check(status, "无法创建 MIDI 输入端口")
        refresh(force: true)
    }

    func select(_ id: Int32?) {
        wanted = id
        let next = id.flatMap { endpoints[$0] }
        guard next != connected else { return }
        disconnect()
        guard port != 0, let next else { return }
        // This is an opaque, nonzero connection token, never dereferenced.
        let context = UnsafeMutableRawPointer(bitPattern: generation)
        let result = MIDIPortConnectSource(port, next, context)
        if result == noErr {
            connected = next
        } else {
            onError?("无法连接 MIDI 设备（CoreMIDI \(result)）")
        }
    }

    func stop() {
        wanted = nil
        disconnect()
        if port != 0 { MIDIPortDispose(port) }
        port = 0
        sources = []
        endpoints = [:]
    }

    deinit {
        stop()
        if client != 0 { MIDIClientDispose(client) }
    }

    private func disconnect() {
        generation &+= 1
        if let connected { MIDIPortDisconnectSource(port, connected) }
        connected = nil
    }

    private func refresh(force: Bool = false) {
        guard port != 0 else { return }
        var lookup: [Int32: MIDIEndpointRef] = [:]
        var list: [PianoSource] = []
        for index in 0..<MIDIGetNumberOfSources() {
            let endpoint = MIDIGetSource(index)
            var id: Int32 = 0
            var offline: Int32 = 0
            guard endpoint != 0,
                  MIDIObjectGetIntegerProperty(endpoint, kMIDIPropertyUniqueID, &id) == noErr,
                  id != 0, lookup[id] == nil else { continue }
            if MIDIObjectGetIntegerProperty(endpoint, kMIDIPropertyOffline, &offline) == noErr,
               offline != 0 { continue }
            var value: Unmanaged<CFString>?
            let result = MIDIObjectGetStringProperty(endpoint, kMIDIPropertyDisplayName, &value)
            let name = result == noErr ? value?.takeRetainedValue() as String? : nil
            lookup[id] = endpoint
            list.append(PianoSource(id: id, name: name ?? "MIDI \(id)"))
        }
        guard force || list != sources || lookup != endpoints else { return }
        endpoints = lookup
        sources = list
        if let connected, wanted.flatMap({ lookup[$0] }) != connected {
            disconnect()
            onDisconnect?()
        }
        guard port != 0 else { return }
        select(wanted)
        onSources?(list)
    }

    private static func check(_ status: OSStatus, _ description: String) throws {
        if status != noErr {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status), userInfo: [
                NSLocalizedDescriptionKey: "\(description)（CoreMIDI \(status)）"
            ])
        }
    }

    private struct Message {
        let tick: UInt64
        let status, a, b: UInt8
    }

    private struct Batch {
        let now = mach_absolute_time()
        var messages: [Message] = []
    }

    private static func read(_ list: UnsafePointer<MIDIEventList>) -> [Message] {
        var batch = Batch()
        // The system iterator walks variable-length packets, including SysEx
        // and packets larger than the fixed C struct. No borrowed pointers escape.
        withUnsafeMutablePointer(to: &batch) { storage in
            MIDIEventListForEachEvent(list, { context, time, message in
                guard let context, message.type == .channelVoice1 else { return }
                let m = message.channelVoice1
                let a, b: UInt8
                switch m.status {
                case .noteOn, .noteOff: (a, b) = (m.note.number, m.note.velocity)
                case .polyPressure: (a, b) = (m.polyPressure.noteNumber, m.polyPressure.pressure)
                case .controlChange: (a, b) = (m.controlChange.index, m.controlChange.data)
                case .programChange: (a, b) = (m.program, 0)
                case .channelPressure: (a, b) = (m.channelPressure, 0)
                case .pitchBend: (a, b) = (UInt8(m.pitchBend & 127), UInt8((m.pitchBend >> 7) & 127))
                default: return
                }
                let storage = context.assumingMemoryBound(to: Batch.self)
                let tick = time == 0 ? storage.pointee.now : time
                let status = UInt8(m.status.rawValue) << 4 | m.channel
                storage.pointee.messages.append(Message(tick: tick, status: status, a: a & 127, b: b & 127))
            }, storage)
        }
        return batch.messages
    }
}
