import Foundation

/// GarageBand's binary song data, split into its records.
///
/// The data is a 24-byte header followed by records, each with a 36-byte header of its own.
/// `docs/FORMAT.md` describes the layout.
struct SongFile {
    static let signature: [UInt8] = [0x23, 0x47, 0xC0, 0xAB]
    private static let headerSize = 24
    private static let recordHeaderSize = 36

    let records: [Record]

    init(_ data: Data) throws {
        let bytes = Bytes(data)
        guard data.starts(with: Self.signature), bytes.count >= Self.headerSize + Self.recordHeaderSize else {
            throw ConversionError.damaged
        }
        // Songs from before GarageBand 10 share the signature but not the record layout.
        guard bytes.text(Self.headerSize, 4) == "gnoS" else { throw ConversionError.tooOld }
        // The header says how much follows it. There's less if the file was cut off, as by a copy that never finished.
        guard bytes.u32(0x10) <= bytes.count - Self.headerSize else { throw ConversionError.damaged }

        var records: [Record] = []
        var offset = Self.headerSize
        while offset + Self.recordHeaderSize <= bytes.count {
            let type = String(bytes.text(offset, 4).reversed())
            let size = bytes.u32(offset + 28)
            guard type.count == 4, bytes.u32(offset + 32) == 0, size <= bytes.count - offset - Self.recordHeaderSize else {
                throw ConversionError.damaged
            }
            // Older states of the song, kept for undo, can follow. Each has a song record of its own.
            if type == "Song", !records.isEmpty { break }
            records.append(Record(
                type: type,
                kind: bytes.u16(offset + 6),
                index: bytes.u32(offset + 10),
                channel: bytes.u32(offset + 14),
                part: bytes.u32(offset + 18),
                body: bytes.slice(offset + Self.recordHeaderSize, size)
            ))
            offset += Self.recordHeaderSize + size
        }
        self.records = records
    }
}

struct Record {
    /// Four letters, such as `MSeq`. The file stores them back to front.
    let type: String
    let kind: Int
    let index: Int
    /// The mixer channel, in mixer records.
    let channel: Int
    /// The row or slot number, in records that come as a numbered set.
    let part: Int
    let body: Bytes
}

/// One entry of an event list: a 16-byte row, plus any rows that continue it.
struct Event {
    /// Entries below 0x80 are GarageBand's own; the rest are MIDI messages without their channel.
    enum Kind {
        static let region = 0x20
        static let audioRegion = 0x24
        static let tempo = 0x60
        static let transposition = 0x70
        static let note = 0x90
        static let controller = 0xB0
        static let pressure = 0xD0
        static let pitchBend = 0xE0
    }

    let bytes: Bytes

    var kind: Int { bytes[0] < 0x80 ? bytes[0] : bytes[0] & 0xF0 }
    var channel: Int { bytes[0] & 0x0F }
    var position: Int { bytes.u32(4) }
    /// Pitch, controller number, pressure, or the low bits of a pitch bend.
    var data1: Int { bytes[12] }
    /// Velocity, controller value, or the high bits of a pitch bend.
    var data2: Int { bytes[11] }

    static func list(in body: Bytes) -> [Event] {
        var events: [Event] = []
        var start = 0
        while start + 16 <= body.count {
            var end = start + 16
            while end + 16 <= body.count, body[end + 7] & 0x80 != 0 { end += 16 }
            events.append(Event(bytes: body.slice(start, end - start)))
            start = end
        }
        return events
    }
}
