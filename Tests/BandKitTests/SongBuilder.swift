import Foundation

/// Builds small songs in GarageBand's file format, so the tests need no real ones.
struct SongBuilder {
    struct Note {
        var pitch = 60
        var velocity = 100
        var at = 0
        var length = 480
        /// How far quantize moved the note, as the distance back to where it was recorded.
        var recordedOffset = 0
        var channel = 0
        var isMuted = false
    }

    struct Region {
        var lane = 1
        var at = 0
        var length = 3840
        /// How far the region's left edge was dragged inwards.
        var trim = 0
        var loop: Int?
        var transpose = 0
        var velocityOffset = 0
        var isMuted = false
        var isInactiveTake = false
        /// Whether notes stop at the region's end, as they do in every song GarageBand saves.
        var endsNotes = true
        var notes: [Note] = []
        /// Pedals, wheels and bends, as (status, data1, data2, tick).
        var controls: [(status: Int, data1: Int, data2: Int, at: Int)] = []
        /// Regions inside this one, as in a take folder.
        var takes: [Region] = []
        var hasAudioTakes = false
    }

    struct Track {
        var name = "Piano"
        /// The name the user typed over the instrument's own.
        var label: String?
        var isMuted = false
        var isDrums = false
        /// Send levels by bus number, counting from 1.
        var sends: [Int: Double] = [:]
        /// The buses whose sends are switched off.
        var sendsOff: Set<Int> = []
        /// The level, in percent, of a reverb that belongs to the instrument.
        var ownReverb: Float?
        var isOwnReverbOff = false
    }

    var tracks = [Track()]
    var regions: [Region] = []
    var audioLanes: [Int] = []
    var tempos: [(at: Int, bpm: Double)] = [(0, 120)]
    var transpositions: [(at: Int, semitones: Int)] = [(0, 0)]
    var beats = 4
    var unit = 4
    /// Where the song ends.
    var end = 0
    /// Effects by bus number, counting from 1.
    var busEffects: [Int: String] = [:]
    /// Notes of a Live Loops cell.
    var liveLoop: [Note] = []

    var data: Data {
        var file = Data([0x23, 0x47, 0xC0, 0xAB]) + Data(count: 20)
        var song = Data(count: 0x190)
        song[0xBE] = UInt8(beats)
        song[0xBF] = UInt8(unit.trailingZeroBitCount)
        song.put(38_400 + end, at: 0x180)
        file += record("Song", kind: 0xFFFF, song)

        file += record("EvSq", kind: 0x03, tempos.map { tempoEvent($0.at, $0.bpm) }.reduce(Data(), +) + endOfList)
        file += record("EvSq", kind: 0x19, transpositions.map { transpositionEvent($0.at, $0.semitones) }.reduce(Data(), +) + endOfList)

        var next = 0x18
        var sequences = Data()
        func place(_ region: Region) -> Data {
            let index = next
            next += 4
            var events = region.takes.map(place).reduce(Data(), +)
            for note in region.notes { events += noteEvent(note) }
            for control in region.controls { events += controlEvent(control) }
            if region.hasAudioTakes { events += regionEvent(Region(), sequence: 0, kind: 0x24) }
            sequences += record("MSeq", kind: 0x17, index: index, sequenceHead(trim: region.trim, length: region.length))
            sequences += record("EvSq", kind: 0x17, index: index, events + endOfList)
            return regionEvent(region, sequence: index)
        }
        var timeline = regions.map(place).reduce(Data(), +)
        for lane in audioLanes { timeline += regionEvent(Region(lane: lane), sequence: 0, kind: 0x24) }
        if !liveLoop.isEmpty {
            file += record("EvSq", kind: 0x09, place(Region(takes: [Region(notes: liveLoop)])) + endOfList)
        }
        file += record("MSeq", kind: 0x17, index: 4, sequenceHead(trim: 0, length: 0))
        file += record("EvSq", kind: 0x17, index: 4, timeline + endOfList)
        file += sequences

        for (number, track) in tracks.enumerated() {
            file += trackRecords(track, number: number)
        }
        for number in 0..<2 { file += record("AuCO", kind: 0x0E, channel: 0x50 + number, strip(0x44, number)) }
        for bus in 1...4 {
            file += record("AuCO", kind: 0x0E, channel: 0x60 + bus, strip(0x45, bus - 1))
            if let effect = busEffects[bus] {
                file += record("AuCU", kind: 0x0E, channel: 0x60 + bus, part: 2, effectRecord(effect))
            }
        }
        file.put(file.count - 24, at: 0x10)
        return file
    }

    /// Writes a `.band` package the way GarageBand for Mac does.
    func writeMacPackage(named name: String = "Test Song", key: String = "C", mode: String = "major") throws -> URL {
        let package = try Self.emptyPackage(named: name)
        let folder = package.appending(path: "Alternatives/000")
        let resources = package.appending(path: "Resources")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        try data.write(to: folder.appending(path: "ProjectData"))
        // The file that a phone keeps the song in is there too, with nothing in it.
        try SongBuilder().data.write(to: package.appending(path: "projectData"))
        try Data().write(to: resources.appending(path: "ProjectInformation.plist"))
        let details = ["SongKey": key, "SongGenderKey": mode]
        try PropertyListEncoder().encode(details).write(to: folder.appending(path: "MetaData.plist"))
        return package
    }

    /// Writes a `.band` package the way GarageBand for iPhone and iPad does.
    func writeMobilePackage(named name: String = "Test Song") throws -> URL {
        let package = try Self.emptyPackage(named: name)
        let output = package.appending(path: "Output")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let archive: [String: Any] = ["$objects": ["$null", ["NS.data": Data([1, 2, 3])], ["NS.data": data]]]
        try PropertyListSerialization.data(fromPropertyList: archive, format: .xml, options: 0)
            .write(to: package.appending(path: "projectData"))
        let prefix = "com_apple_garageband_metadata_"
        try PropertyListEncoder().encode([prefix + "songKey": "F", prefix + "songGender": "minor"])
            .write(to: output.appending(path: "metadata.plist"))
        return package
    }

    static func emptyPackage(named name: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "BandKitTests-\(UUID().uuidString)")
        let package = folder.appending(path: "\(name).band")
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        return package
    }

    // MARK: - Records

    private func record(_ type: String, kind: Int, index: Int = 0, channel: Int = 0, part: Int = 0, _ body: Data) -> Data {
        var head = Data(type.utf8.reversed()) + Data(count: 32)
        head.put(kind, at: 6, bytes: 2)
        head.put(index, at: 10)
        head.put(channel, at: 14)
        head.put(part, at: 18)
        head.put(body.count, at: 28)
        return head + body
    }

    private func sequenceHead(trim: Int, length: Int) -> Data {
        // The name has an odd length, so that the fields after it have to be found by rounding up.
        let name = "Riff!"
        var head = Data(count: 0x12) + Data(name.utf8) + Data(count: 0x60)
        head.put(name.utf8.count, at: 0x10, bytes: 2)
        let fields = 0x12 + name.utf8.count + 1
        head.put(trim, at: fields + 0x04)
        head.put(length, at: fields + 0x3C)
        return head
    }

    private func trackRecords(_ track: Track, number: Int) -> Data {
        let object = 0x100 + number * 4, label = 0x40 + number * 4, channel = 0x20 + number
        var row = Data(count: 57)
        row[0] = 1
        row[3] = track.isMuted ? 1 : 0
        row.put(track.label == nil ? 0 : label, at: 4)
        row.put(object, at: 8)
        var records = record("Trak", kind: 0x17, index: 4, part: number, row)

        let name = Data(track.name.utf8)
        var body = Data(count: 0xA0) + name + Data(count: name.count % 2 + 8)
        body[0x98] = track.isDrums ? 1 : 0
        body.put(name.count, at: 0x9E, bytes: 2)
        body.put(channel + 1, at: 0xA0 + name.count + name.count % 2, bytes: 2)
        records += record("Envi", kind: 0x14, index: object, body)

        if let text = track.label {
            var body = Data(count: 0x62) + Data(text.utf8) + Data([0])
            body.put(0x62, at: 0x10)
            body.put(body.count, at: 0x14)
            records += record("TxSq", kind: 0x20, index: label, body)
        }

        records += record("AuCO", kind: 0x0E, channel: channel, strip(0x43, number))
        for (slot, send) in track.sends.sorted(by: { $0.key < $1.key }).enumerated() {
            var body = Data(count: 60)
            body[0x13] = track.sendsOff.contains(send.key) ? 1 : 0
            // The two outputs come before the buses.
            body.put(send.key - 1 + 2, at: 0x14, bytes: 2)
            body.put(Int(send.value * Double(1 << 24)), at: 0x18)
            records += record("AuCU", kind: 0x0E, channel: channel, part: slot, body)
        }
        if let level = track.ownReverb {
            let effect = effectRecord("Reverb", level: level, isOff: track.isOwnReverbOff)
            records += record("AuCU", kind: 0x0E, channel: channel, part: 9, effect)
        }
        return records
    }

    private func strip(_ type: Int, _ number: Int) -> Data {
        var body = Data(count: 0xA0)
        body.put(type, at: 4, bytes: 2)
        body.put(number, at: 6, bytes: 2)
        return body
    }

    private func effectRecord(_ name: String, level: Float = 100, isOff: Bool = false) -> Data {
        var body = Data(count: 0x78) + Data(name.utf8) + Data(count: 40)
        body[4] = 1
        body[0x70] = isOff ? 1 : 0
        var settings = Data("GAMETSPP".utf8) + Data(count: 24 * 4)
        settings.put(Int(level.bitPattern), at: 8 + 21 * 4)
        return body + settings
    }

    // MARK: - Events

    private var endOfList: Data {
        var row = Data(count: 16)
        row[0] = 0xF1
        row.put(0x3FFF_FFFF, at: 4)
        return row
    }

    private func noteEvent(_ note: Note) -> Data {
        var event = Data(count: 32)
        event[0] = UInt8(0x90 | note.channel)
        event.put(38_400 + note.at, at: 4)
        event[11] = UInt8(note.velocity)
        event[12] = UInt8(note.pitch)
        event[15] = note.isMuted ? 0x11 : 0x01
        event.put(note.recordedOffset, at: 20, bytes: 2)
        event[23] = 0x89
        event.put(note.length, at: 28)
        return event
    }

    private func controlEvent(_ control: (status: Int, data1: Int, data2: Int, at: Int)) -> Data {
        var event = Data(count: 16)
        event[0] = UInt8(control.status)
        event.put(38_400 + control.at, at: 4)
        event[11] = UInt8(control.data2)
        event[12] = UInt8(control.data1)
        return event
    }

    private func tempoEvent(_ tick: Int, _ bpm: Double) -> Data {
        var event = Data(count: 32)
        event[0] = 0x60
        event.put(38_400 + tick, at: 4)
        event.put(Int(bpm * 10_000), at: 16)
        event[23] = 0x88
        return event
    }

    private func transpositionEvent(_ tick: Int, _ semitones: Int) -> Data {
        var event = Data(count: 32)
        event[0] = 0x70
        event.put(38_400 + tick, at: 4)
        event.put(semitones, at: 21, bytes: 1)
        event[23] = 0x88
        return event
    }

    private func regionEvent(_ region: Region, sequence: Int, kind: UInt8 = 0x20) -> Data {
        var event = Data(count: 80)
        event[0] = kind
        event.put(34_560 + region.at, at: 4)
        let flags = [
            (0x01, region.isMuted), (0x10, region.isInactiveTake), (0x400, region.endsNotes), (0x1200, region.loop != nil),
        ]
        event.put(flags.filter(\.1).map(\.0).reduce(0, |), at: 12)
        event.put(region.lane, at: 20, bytes: 2)
        event.put(region.loop ?? 0x3FFF_FFFF, at: 28)
        event.put(sequence, at: 32)
        event.put(region.velocityOffset, at: 52, bytes: 1)
        event.put(region.transpose, at: 53, bytes: 1)
        for row in 1..<5 { event[row * 16 + 7] = 0x88 }
        return event
    }
}

private extension Data {
    mutating func put(_ value: Int, at offset: Int, bytes: Int = 4) {
        for byte in 0..<bytes { self[offset + byte] = UInt8(truncatingIfNeeded: value >> (byte * 8)) }
    }
}
