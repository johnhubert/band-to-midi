/// Choices about how a song becomes a MIDI file.
public struct MIDIOptions: Equatable, Sendable {
    /// Starts notes where GarageBand plays them. If false, notes start where they were recorded.
    public var keepsQuantize = true
    /// Ends a note where the next one starts, if it runs into it only slightly.
    ///
    /// Singers in ACE Studio treat overlapping notes as one held note.
    public var trimsSmallOverlaps = true

    public init() {}
}

/// A track made ready for a MIDI file, where one instrument plays on one channel.
struct PlayableTrack {
    /// Some apps drop notes that round to no length at all.
    private static let shortestNote = 5
    private static let smallOverlap = ticksPerQuarterNote / 4
    /// Sets an instrument's bend range to 48 semitones each way, which is what a finger has in GarageBand.
    /// Without this, other apps expect the 2 semitones of a wheel.
    private static let fingerBendRange = [(101, 0), (100, 0), (6, 48), (38, 0)].map {
        Control(kind: .controller($0), tick: 0, value: $1)
    }

    private(set) var notes: [Note] = []
    private(set) var controls: [Control] = []
    private(set) var movedNotes = 0
    private(set) var trimmedNotes = 0

    init(_ track: Track, options: MIDIOptions) {
        notes = options.keepsQuantize ? track.notes.filter(\.isHeard) : track.notes
        if !options.keepsQuantize { useRecordedTiming() }
        moveEarlyNotesToBar1()
        for index in notes.indices { notes[index].length = max(notes[index].length, Self.shortestNote) }
        notes.sort { ($0.start, $0.pitch, -$0.length) < ($1.start, $1.pitch, -$1.length) }
        endNotesAtRepeats()
        if options.trimsSmallOverlaps { trimSmallOverlaps() }

        let bends = movements(.pitchBend, in: track)
        let isBentByFinger = !bends.isEmpty && track.controls.contains { $0.kind == .pitchBend && $0.channel > 0 }
        controls = track.controls.filter { if case .controller = $0.kind { true } else { false } }
            + (isBentByFinger ? Self.fingerBendRange : [])
            + bends
            + movements(.pressure, in: track)
    }

    private mutating func useRecordedTiming() {
        for index in notes.indices {
            notes[index].start = notes[index].recordedStart
            notes[index].length = notes[index].recordedLength
        }
    }

    /// MIDI files begin at bar 1, so a note played slightly ahead of it moves there.
    private mutating func moveEarlyNotesToBar1() {
        // If the note was entered again on the beat, the early one would only double it.
        let beat = 0..<ticksPerQuarterNote / 16
        let pitchesOnBeat = Set(notes.filter { beat.contains($0.start) }.map(\.pitch))
        notes.removeAll { $0.start < 0 && pitchesOnBeat.contains($0.pitch) }

        for index in notes.indices where notes[index].start < 0 {
            notes[index].length = max(notes[index].end, notes[index].length / 2)
            notes[index].start = 0
            movedNotes += 1
        }
    }

    /// A channel can hold a pitch only once at a time, so a note ends when the same pitch starts again.
    private mutating func endNotesAtRepeats() {
        var result: [Note] = []
        var latest: [Int: Int] = [:]
        for note in notes {
            if let index = latest[note.pitch], result[index].end > note.start {
                if result[index].start == note.start {
                    result[index].velocity = max(result[index].velocity, note.velocity)
                    continue
                }
                result[index].length = note.start - result[index].start
            }
            latest[note.pitch] = result.count
            result.append(note)
        }
        notes = result
    }

    private mutating func trimSmallOverlaps() {
        for index in notes.indices {
            let note = notes[index]
            guard let next = notes[index...].first(where: { $0.start > note.start }) else { continue }
            let overlap = note.end - next.start
            if overlap > 0, overlap <= min(Self.smallOverlap, note.length / 2) {
                notes[index].length -= overlap
                trimmedNotes += 1
            }
        }
    }

    /// Pitch bends or pressure, brought together on one channel.
    ///
    /// GarageBand for iPhone and iPad gives each finger a channel with its own bends. One channel has
    /// room for one bend, so this follows the newest note. A track of chords loses its bends, because
    /// bending one note of a chord would bend all of it.
    private func movements(_ kind: Control.Kind, in track: Track) -> [Control] {
        let moves = track.controls.filter { $0.kind == kind }.sorted { $0.tick < $1.tick }
        guard let resting = kind.resting, moves.contains(where: { $0.value != resting }) else { return [] }
        if Set(moves.map(\.channel) + notes.map(\.channel)).count == 1 { return moves }
        guard !hasChords else { return [] }

        var result: [Control] = []
        var values: [Int: Int] = [:]
        var finger: Int?
        var current = resting
        var upcoming = notes[...]

        func follow(at tick: Int) {
            let value = finger.flatMap { values[$0] } ?? resting
            guard value != current else { return }
            result.append(Control(kind: kind, tick: tick, value: value))
            current = value
        }
        for move in moves {
            while let note = upcoming.first, note.start <= move.tick {
                finger = note.channel
                follow(at: note.start)
                upcoming.removeFirst()
            }
            values[move.channel] = move.value
            follow(at: move.tick)
        }
        for note in upcoming {
            finger = note.channel
            follow(at: note.start)
        }
        return result
    }

    private var hasChords: Bool {
        let overlaps = zip(notes, notes.dropFirst()).filter { $1.start < $0.end - ticksPerQuarterNote / 8 }
        return overlaps.count * 10 > notes.count
    }
}
