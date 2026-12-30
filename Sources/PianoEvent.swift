import Foundation

/// Times are seconds from the start of this take. Status includes the original MIDI channel.
struct PianoEvent: Codable, Equatable {
    var time: Double
    var status: UInt8
    var data1: UInt8
    var data2: UInt8
}
