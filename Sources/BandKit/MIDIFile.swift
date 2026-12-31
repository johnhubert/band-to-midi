import Foundation

extension Song {
    /// Whether quantize moved any notes, so that keeping it or not makes a difference.
    public var hasQuantizedNotes: Bool {
        tracks.contains { $0.notes.contains { max($0.recordedStart, 0) != max($0.start, 0) } }
    }

    /// How many notes were played slightly ahead of bar 1. GarageBand skips those, but the MIDI file has them on bar 1.
    public var notesMovedToBar1: Int {
        tracks.map { PlayableTrack($0, options: MIDIOptions()).movedNotes }.reduce(0, +)
    }

    /// How many notes each track has in the MIDI file. A note that's there twice at the same time counts once.
    public func noteCounts(_ options: MIDIOptions = MIDIOptions()) -> [Int] {
        tracks.map { PlayableTrack($0, options: options).notes.count }
    }

    /// How many notes run into the next one only slightly.
    public func smallOverlaps(_ options: MIDIOptions) -> Int {
        var options = options
        options.trimsSmallOverlaps = true
        return tracks.map { PlayableTrack($0, options: options).trimmedNotes }.reduce(0, +)
    }

    /// The song as a standard MIDI file: one track for tempo and key, then one for each instrument.
    public func midiFile(_ options: MIDIOptions = MIDIOptions()) -> Data {
        var file = Data("MThd".utf8)
        file.append(contentsOf: bigEndian(6, bytes: 4))
        file.append(contentsOf: bigEndian(1, bytes: 2))
        file.append(contentsOf: bigEndian(tracks.count + 1, bytes: 2))
        file.append(contentsOf: bigEndian(ticksPerQuarterNote, bytes: 2))

        file.append(settingsTrack())
        for (index, track) in tracks.enumerated() {
            file.append(noteTrack(track, channel: Self.channels[index % Self.channels.count], options))
        }
        return file
    }

    /// Channel 10 is left out, because many apps play it as drums.
    private static let channels = (0..<16).filter { $0 != 9 }

    private func settingsTrack() -> Data {
        var chunk = TrackChunk()
        chunk.add(.name, text: name)
        chunk.add(.timeSignature, [UInt8(clamping: timeSignature.beats), UInt8(timeSignature.unit.trailingZeroBitCount), 24, 8])
        if let key {
            chunk.add(.keySignature, [UInt8(bitPattern: Int8(key.accidentals)), key.isMinor ? 1 : 0])
        }
        for tempo in tempos {
            let microseconds = (60_000_000 / tempo.beatsPerMinute).rounded()
            chunk.add(.tempo, bigEndian(Int(min(microseconds, 0xFF_FFFF)), bytes: 3), at: tempo.tick)
        }
        return chunk.data
    }

    private func noteTrack(_ track: Track, channel: Int, _ options: MIDIOptions) -> Data {
        var chunk = TrackChunk()
        chunk.add(.name, text: track.isMuted ? "\(track.name) (muted)" : track.name)
        chunk.add(.controller, channel, Control.reverb, Int(track.reverb.rounded()), at: 0)

        let playable = PlayableTrack(track, options: options)
        for control in playable.controls {
            switch control.kind {
            case .controller(let number): chunk.add(.controller, channel, number, control.value, at: control.tick)
            case .pressure: chunk.add(.pressure, channel, control.value, at: control.tick)
            case .pitchBend: chunk.add(.pitchBend, channel, control.value & 0x7F, control.value >> 7, at: control.tick)
            }
        }
        for note in playable.notes {
            chunk.add(.noteOn, channel, note.pitch, note.velocity, at: note.start)
            chunk.add(.noteOff, channel, note.pitch, 64, at: note.end)
        }
        return chunk.data
    }
}

private func bigEndian(_ value: Int, bytes: Int) -> [UInt8] {
    (0..<bytes).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
}

/// Collects the events of one track and puts them in order.
private struct TrackChunk {
    enum Meta: UInt8 {
        case name = 0x03, tempo = 0x51, timeSignature = 0x58, keySignature = 0x59
    }

    enum Message: Int {
        case noteOff = 0x80, noteOn = 0x90, controller = 0xB0, pressure = 0xD0, pitchBend = 0xE0

        /// At the same tick, notes end first and pedals and bends move before the next notes start.
        var order: Int {
            switch self {
            case .noteOff: 1
            case .controller, .pressure, .pitchBend: 2
            case .noteOn: 3
            }
        }
    }

    /// The longest time between two events that a MIDI file can hold. Only damaged songs come near it.
    private static let latest = 0x0FFF_FFFF

    private var events: [(tick: Int, order: Int, bytes: [UInt8])] = []

    mutating func add(_ meta: Meta, _ bytes: [UInt8], at tick: Int = 0) {
        events.append((tick, 0, [0xFF, meta.rawValue] + Self.variableLength(bytes.count) + bytes))
    }

    mutating func add(_ meta: Meta, text: String) {
        // File names have accents as characters of their own, which not every app puts back together.
        add(meta, Array(text.precomposedStringWithCanonicalMapping.utf8))
    }

    mutating func add(_ message: Message, _ channel: Int, _ values: Int..., at tick: Int) {
        let bytes = [UInt8(message.rawValue | channel)] + values.map { UInt8(min(max($0, 0), 127)) }
        events.append((tick, message.order, bytes))
    }

    var data: Data {
        var body: [UInt8] = []
        var last = 0
        let ordered = events.enumerated().sorted {
            ($0.element.tick, $0.element.order, $0.offset) < ($1.element.tick, $1.element.order, $1.offset)
        }
        for (_, event) in ordered {
            let tick = min(event.tick, Self.latest)
            body += Self.variableLength(tick - last) + event.bytes
            last = tick
        }
        body += [0x00, 0xFF, 0x2F, 0x00]
        return Data("MTrk".utf8) + Data(bigEndian(body.count, bytes: 4)) + Data(body)
    }

    /// Seven bits per byte, highest first, with the top bit set on all but the last.
    private static func variableLength(_ value: Int) -> [UInt8] {
        var bytes = [UInt8(value & 0x7F)]
        var rest = value >> 7
        while rest > 0 {
            bytes.insert(UInt8(rest & 0x7F) | 0x80, at: 0)
            rest >>= 7
        }
        return bytes
    }
}
