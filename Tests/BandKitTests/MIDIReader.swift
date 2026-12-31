import Foundation
import XCTest

/// Reads a MIDI file back, to check what another app would find in it.
///
/// Times are in GarageBand's ticks, 960 per quarter note, so that they compare to what a `SongBuilder` was given.
struct MIDIReader {
    struct Note: Equatable {
        var pitch: Int
        var velocity: Int
        var start: Int
        var length: Int
    }

    struct Message: Equatable {
        var tick: Int
        var status: Int
        var data: [Int]
    }

    struct Track {
        var name = ""
        var meta: [(tick: Int, type: Int, data: [UInt8])] = []
        var notes: [Note] = []
        /// Everything but notes.
        var messages: [Message] = []
        var channels: Set<Int> = []
    }

    var format = 0
    var ticksPerQuarterNote = 0
    var tracks: [Track] = []

    init(_ file: Data) throws {
        var bytes = [UInt8](file)[...]

        func take(_ count: Int) throws -> [UInt8] {
            guard bytes.count >= count else { throw CocoaError(.fileReadCorruptFile) }
            defer { bytes.removeFirst(count) }
            return Array(bytes.prefix(count))
        }
        func number(_ count: Int) throws -> Int { try take(count).reduce(0) { $0 << 8 | Int($1) } }
        func variable() throws -> Int {
            var value = 0
            for _ in 0..<4 {
                let byte = Int(try take(1)[0])
                value = value << 7 | byte & 0x7F
                if byte < 0x80 { return value }
            }
            XCTFail("A number has more than four bytes")
            throw CocoaError(.fileReadCorruptFile)
        }

        XCTAssertEqual(try take(4), Array("MThd".utf8))
        XCTAssertEqual(try number(4), 6)
        format = try number(2)
        let count = try number(2)
        ticksPerQuarterNote = try number(2)
        let scale = 960 / ticksPerQuarterNote

        for _ in 0..<count {
            XCTAssertEqual(try take(4), Array("MTrk".utf8))
            let length = try number(4)
            let end = bytes.startIndex + length
            var track = Track()
            var sounding: [Int: (start: Int, velocity: Int)] = [:]
            var tick = 0
            while bytes.startIndex < end {
                tick += try variable() * scale
                let status = try number(1)
                if status == 0xFF {
                    let type = try number(1)
                    let data = try take(try variable())
                    if type == 0x03 { track.name = String(decoding: data, as: UTF8.self) }
                    track.meta.append((tick, type, data))
                    continue
                }
                let data = try take(status & 0xF0 == 0xD0 ? 1 : 2).map(Int.init)
                XCTAssert(data.allSatisfy { $0 < 128 })
                track.channels.insert(status & 0x0F)
                switch status & 0xF0 {
                case 0x90:
                    XCTAssertNil(sounding[data[0]], "Pitch \(data[0]) starts again at \(tick) before it ended")
                    sounding[data[0]] = (tick, data[1])
                case 0x80:
                    let note = try XCTUnwrap(sounding.removeValue(forKey: data[0]))
                    track.notes.append(Note(pitch: data[0], velocity: note.velocity, start: note.start, length: tick - note.start))
                default:
                    track.messages.append(Message(tick: tick, status: status & 0xF0, data: data))
                }
            }
            XCTAssert(sounding.isEmpty, "Some notes never end")
            XCTAssertEqual(track.meta.last?.type, 0x2F, "The track has no end marker")
            track.notes.sort { ($0.start, $0.pitch) < ($1.start, $1.pitch) }
            tracks.append(track)
        }
        XCTAssert(bytes.isEmpty, "There is data after the last track")
    }
}
