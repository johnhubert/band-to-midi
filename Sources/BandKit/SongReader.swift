import Foundation

/// Rebuilds the timeline from the records of a song: which notes each track plays, and when.
///
/// All of this happens in GarageBand's ticks, 960 per quarter note. `tick(_:)` turns the results into the song's.
struct SongReader {
    /// Region positions and all other positions count from different starting points.
    private static let regionOrigin = 34_560
    private static let eventOrigin = 38_400

    /// The sequence whose events are the regions on the timeline.
    private static let arrangement = 4
    private static let endless = 0x3FFF_FFFF
    /// Bar 69,905. A MIDI file can't hold positions far beyond that, and only damaged data has them.
    private static let latest = 0x1000_0000

    private enum Kind {
        static let tempo = 0x03
        static let liveLoops = 0x09
        static let arrangement = 0x17
        static let transposition = 0x19
    }

    /// The contents of a region, and the part of them the region shows.
    private struct Sequence {
        let trim: Int
        let length: Int
        let events: [Event]
    }

    /// A region on the timeline, or a take inside one.
    private struct Region {
        var start: Int
        var lane: Int
        let sequence: Int
        let isMuted: Bool
        let isInactiveTake: Bool
        /// Whether notes stop where the region does, however long they were played.
        let endsNotes: Bool
        /// The time covered by all passes of a looped region. Nil if it doesn't loop, and `endless` if it has no end of its own.
        var loopLength: Int?
        var transpose: Int
        var velocityOffset: Int

        init?(_ event: Event) {
            guard event.kind == Event.Kind.region, event.bytes.count >= 80 else { return nil }
            let bytes = event.bytes
            let flags = bytes.u32(12)
            start = event.position - SongReader.regionOrigin
            lane = bytes.u16(20)
            sequence = bytes.u32(32)
            isMuted = flags & 0x01 != 0
            isInactiveTake = flags & 0x10 != 0
            endsNotes = flags & 0x400 != 0
            let span = bytes.u32(28)
            loopLength = flags & 0x200 == 0 ? nil : span == 0 ? SongReader.endless : span
            velocityOffset = bytes.i8(52)
            transpose = bytes.i8(53)
        }
    }

    /// One time through the contents of a region.
    private struct Pass {
        /// Where the contents begin. The region can hide their first part.
        let origin: Int
        let heard: Range<Int>
        /// The time since the same place in the loop's first pass.
        let delay: Int
    }

    /// The tracks while regions are added to them.
    private struct Timeline {
        var tracks: [Int: Track] = [:]
        /// Damaged data can make regions repeat or contain each other almost without end. Real songs stay far below this.
        var eventsLeft = 5_000_000
    }

    /// A pedal, wheel or bend. In songs from an iPhone or iPad, each finger has its own.
    private struct Source: Hashable {
        let kind: Control.Kind
        let channel: Int
    }

    private var header = Bytes(Data())
    private var sequences: [Int: Sequence] = [:]
    private var tempoEvents: [Event] = []
    private var transpositions: [Event] = []
    private var liveLoops: [Region] = []
    private var rows: [Int: Bytes] = [:]
    private var objects: [Int: Bytes] = [:]
    private var labels: [Int: String] = [:]
    private let mixer: Mixer

    init(_ file: SongFile) {
        var heads: [Int: Bytes] = [:]
        var events: [Int: [Event]] = [:]

        for record in file.records {
            let body = record.body
            switch (record.type, record.kind) {
            case ("Song", _):
                header = body
            case ("MSeq", Kind.arrangement):
                heads[record.index] = body
            case ("EvSq", Kind.arrangement):
                events[record.index] = Event.list(in: body)
            case ("EvSq", Kind.tempo) where record.index == 0:
                tempoEvents = Event.list(in: body).filter { $0.kind == Event.Kind.tempo }
            case ("EvSq", Kind.transposition) where record.index == 0:
                transpositions = Event.list(in: body).filter { $0.kind == Event.Kind.transposition }
            case ("EvSq", Kind.liveLoops) where record.index == 0:
                liveLoops = Event.list(in: body).compactMap(Region.init)
            case ("Trak", Kind.arrangement) where record.index == Self.arrangement && body.count > 10:
                rows[record.part + 1] = body
            case ("Envi", _):
                objects[record.index] = body
            case ("TxSq", _):
                labels[record.index] = body.text(body.u32(0x10), body.u32(0x14) - body.u32(0x10))
            default:
                break
            }
        }

        for (index, head) in heads {
            // The fields after the region's name start at the next even offset.
            let nameLength = head.u16(0x10)
            let fields = head.slice(0x12 + nameLength + nameLength % 2, head.count)
            sequences[index] = Sequence(trim: fields.i32(0x04), length: fields.u32(0x3C), events: events[index] ?? [])
        }
        mixer = Mixer(file.records)
    }

    func song(named name: String, key: Key?) throws -> Song {
        let events = sequences[Self.arrangement]?.events ?? []
        let regions = events.compactMap(Region.init)
        var timeline = Timeline()
        var leftOut = LeftOut()

        for var region in regions {
            if region.isMuted {
                if contains(Event.Kind.note, region) { leftOut.mutedRegions += 1 }
                continue
            }
            if region.loopLength == Self.endless { region.loopLength = freeLoopLength(of: region, among: regions) }
            try add(region, within: 0..<Self.latest, to: &timeline)
        }
        let tracks = timeline.tracks.filter { $0.value.notes.contains(where: \.isHeard) }

        let audioLanes = events.filter { event in
            event.kind == Event.Kind.audioRegion || Region(event).map { contains(Event.Kind.audioRegion, $0) } ?? false
        }.map { $0.bytes.u16(20) }
        leftOut.audioTracks = Set(audioLanes).subtracting(tracks.keys).count
        leftOut.liveLoops = liveLoops.contains { contains(Event.Kind.note, $0) }

        guard !tracks.isEmpty else {
            if leftOut.mutedRegions > 0 { throw ConversionError.onlyMutedRegions }
            if leftOut.liveLoops { throw ConversionError.onlyLiveLoops }
            throw leftOut.audioTracks > 0 ? ConversionError.onlyAudio : ConversionError.empty
        }
        return Song(
            name: name,
            tempos: tempos,
            timeSignature: timeSignature,
            key: key,
            tracks: tracks.sorted { $0.key < $1.key }.map(\.value),
            leftOut: leftOut
        )
    }

    // MARK: - Notes

    /// Adds what a region plays to its track, once for each pass of a looped region.
    ///
    /// A take plays within a pass of the region around it, whose own `delay` adds to that of the take.
    private func add(
        _ region: Region, within window: Range<Int>, delay: Int = 0, depth: Int = 0, to timeline: inout Timeline
    ) throws {
        // GarageBand gives regions without contents this number.
        guard region.sequence != 0xFFFF_FFFF else { return }
        guard let sequence = sequences[region.sequence] else { throw ConversionError.damaged }
        guard sequence.length > 0, depth < 4 else { return }
        let end = min(region.start + (region.loopLength ?? sequence.length), window.upperBound)
        let firstPass = region.start + max((window.lowerBound - region.start) / sequence.length, 0) * sequence.length

        let passes = max((end - firstPass + sequence.length - 1) / sequence.length, 0)
        timeline.eventsLeft -= passes * (sequence.events.count + 1)
        guard timeline.eventsLeft > 0 else { throw ConversionError.damaged }

        for start in stride(from: firstPass, to: end, by: sequence.length) {
            let pass = Pass(
                origin: start - sequence.trim,
                heard: (start..<max(start, min(start + sequence.length, end))).clamped(to: window),
                delay: delay + start - region.start
            )
            var held: Set<Source> = []

            for event in sequence.events {
                switch event.kind {
                case Event.Kind.note:
                    guard let note = note(event, of: region, in: pass) else { continue }
                    timeline.tracks[region.lane, default: track(inLane: region.lane)].notes.append(note)
                case Event.Kind.region:
                    // Regions inside a region are the takes of a take folder. Only the chosen one plays.
                    guard var take = Region(event), !take.isMuted, !take.isInactiveTake else { continue }
                    take.start += pass.origin
                    take.lane = region.lane
                    take.transpose += region.transpose
                    take.velocityOffset += region.velocityOffset
                    try add(take, within: pass.heard, delay: pass.delay, depth: depth + 1, to: &timeline)
                default:
                    guard let control = control(event, in: pass, &held) else { continue }
                    timeline.tracks[region.lane, default: track(inLane: region.lane)].controls.append(control)
                }
            }
        }
    }

    private func note(_ event: Event, of region: Region, in pass: Pass) -> Note? {
        let position = event.position - Self.eventOrigin
        let start = pass.origin + position, recordedStart = start + event.bytes.i16(20)
        let length = event.bytes.u32(28)

        // A note played slightly ahead of the region's first beat sounds ahead of the region.
        // Notes hidden by dragging the region's edge inwards are silent.
        let isEarly = position < 0 && pass.origin == pass.heard.lowerBound && position + length > 0
        let isHeard = pass.heard.contains(start) || isEarly
        let isMuted = event.bytes[15] & 0x10 != 0
        guard event.bytes.count >= 32, !isMuted, isHeard || pass.heard.contains(recordedStart) else { return nil }

        let pitch = event.data1 + region.transpose + rise(of: region, at: start, after: pass.delay)
        guard (0..<128).contains(pitch) else { return nil }

        func timing(from start: Int) -> (start: Int, length: Int) {
            let isCut = region.endsNotes && start < pass.heard.upperBound
            let end = isCut ? min(start + length, pass.heard.upperBound) : start + length
            return (Self.tick(start), Self.tick(end) - Self.tick(start))
        }
        let played = timing(from: start), recorded = timing(from: recordedStart)
        return Note(
            pitch: pitch,
            velocity: min(max(event.data2 + region.velocityOffset, 1), 127),
            start: played.start,
            length: played.length,
            recordedStart: recorded.start,
            recordedLength: recorded.length,
            isHeard: isHeard,
            channel: event.channel
        )
    }

    /// How many semitones a note in a loop has risen since the first pass.
    ///
    /// GarageBand stores pitches with the Transposition track already added, which is right for the first pass only.
    /// Drums always stay the same.
    private func rise(of region: Region, at start: Int, after delay: Int) -> Int {
        guard delay > 0, transpositions.count > 1, mixerObject(inLane: region.lane)[0x98] & 1 == 0 else { return 0 }
        func transposition(at time: Int) -> Int {
            // The first one is at bar 1, but also counts for notes played slightly ahead of it.
            let point = transpositions.last { $0.position - Self.eventOrigin <= time } ?? transpositions.first
            return point?.bytes.i8(21) ?? 0
        }
        return transposition(at: start) - transposition(at: start - delay)
    }

    private func control(_ event: Event, in pass: Pass, _ held: inout Set<Source>) -> Control? {
        let kind: Control.Kind, value: Int
        switch event.kind {
        case Event.Kind.controller where event.data1 != Control.reverb: (kind, value) = (.controller(event.data1), event.data2)
        case Event.Kind.pressure: (kind, value) = (.pressure, event.data1)
        case Event.Kind.pitchBend: (kind, value) = (.pitchBend, event.data2 << 7 | event.data1)
        default: return nil
        }
        let source = Source(kind: kind, channel: event.channel)
        var position = max(pass.origin + event.position - Self.eventOrigin, pass.origin)

        // A pedal that's down when the region ends is let go there, although its release can be stored later.
        if position >= pass.heard.upperBound, value == kind.resting, held.contains(source) {
            position = pass.heard.upperBound
        } else if !pass.heard.contains(position) {
            return nil
        }
        if value == kind.resting { held.remove(source) } else { held.insert(source) }
        return Control(kind: kind, tick: Self.tick(position), value: value, channel: event.channel)
    }

    /// A loop that has no end of its own runs until the next region on its track, or the end of the song.
    private func freeLoopLength(of region: Region, among regions: [Region]) -> Int {
        if let next = regions.filter({ $0.lane == region.lane && $0.start > region.start }).map(\.start).min() {
            return next - region.start
        }
        let songEnd = header.u32(0x180) - Self.eventOrigin
        return max(songEnd - region.start, sequences[region.sequence]?.length ?? 0)
    }

    /// Whether a region, or a take inside it, has an event of this kind.
    private func contains(_ kind: Int, _ region: Region) -> Bool {
        var seen: Set<Int> = [region.sequence]
        var unread = [region.sequence]
        while let index = unread.popLast() {
            for event in sequences[index]?.events ?? [] {
                if event.kind == kind { return true }
                if let take = Region(event), seen.insert(take.sequence).inserted { unread.append(take.sequence) }
            }
        }
        return false
    }

    /// Rounds a position in GarageBand's ticks to the nearest of the song's.
    private static func tick(_ position: Int) -> Int {
        (position + 1) >> 1
    }

    // MARK: - Tracks and song settings

    private func track(inLane lane: Int) -> Track {
        guard let row = rows[lane] else { return Track(name: "Track \(lane)") }

        // The name in the mixer object gives way to one the user typed.
        let object = mixerObject(inLane: lane)
        let nameLength = object.u16(0x9E)
        let channel = object.u16(0xA0 + nameLength + nameLength % 2) - 1
        let names = [row.u32(4) == 0 ? "" : labels[row.u32(4)] ?? "", object.text(0xA0, nameLength), "Track \(lane)"]

        return Track(name: names.first { !$0.isEmpty }!, isMuted: row[3] & 1 != 0, reverb: mixer.reverb[channel] ?? 0)
    }

    private func mixerObject(inLane lane: Int) -> Bytes {
        rows[lane].flatMap { objects[$0.u16(8)] } ?? Bytes(Data())
    }

    private var tempos: [Tempo] {
        var tempos: [Tempo] = []
        for event in tempoEvents.sorted(by: { $0.position < $1.position }) {
            let tempo = Tempo(
                tick: Self.tick(max(event.position - Self.eventOrigin, 0)),
                beatsPerMinute: Double(event.bytes.u32(16)) / 10_000
            )
            guard tempo.beatsPerMinute > 0 else { continue }
            if tempos.last?.tick == tempo.tick { tempos.removeLast() }
            tempos.append(tempo)
        }
        if tempos.isEmpty { tempos = [Tempo(tick: 0, beatsPerMinute: 120)] }
        tempos[0].tick = 0
        return tempos
    }

    private var timeSignature: TimeSignature {
        let beats = header[0xBE], exponent = header[0xBF]
        guard beats > 0, exponent <= 6 else { return TimeSignature(beats: 4, unit: 4) }
        return TimeSignature(beats: beats, unit: 1 << exponent)
    }
}
