import XCTest
@testable import BandKit

final class ConversionTests: XCTestCase {
    private typealias Region = SongBuilder.Region
    private typealias Note = SongBuilder.Note
    private let bar = 3840

    /// Converts a song all the way to a MIDI file and reads that back, without the settings track.
    private func convert(_ builder: SongBuilder, _ options: MIDIOptions = MIDIOptions()) throws -> [MIDIReader.Track] {
        let song = try song(builder)
        return Array(try MIDIReader(song.midiFile(options)).tracks.dropFirst())
    }

    private func song(_ builder: SongBuilder) throws -> Song {
        try SongReader(SongFile(builder.data)).song(named: "Test", key: nil)
    }

    private func notes(_ region: Region, _ options: MIDIOptions = MIDIOptions()) throws -> [MIDIReader.Note] {
        try convert(SongBuilder(regions: [region]), options)[0].notes
    }

    /// The pedals and bends of a region, without the reverb level that every track starts with.
    private func movements(_ region: Region) throws -> [MIDIReader.Message] {
        try convert(SongBuilder(regions: [region]))[0].messages.filter { $0.data.first != 91 }
    }

    // MARK: - Notes

    func testKeepsPitchVelocityStartAndLength() throws {
        let region = Region(at: 2 * bar, notes: [
            Note(pitch: 60, velocity: 1, at: 0, length: 482),
            Note(pitch: 64, velocity: 127, at: 1442, length: 238),
        ])
        XCTAssertEqual(try notes(region), [
            .init(pitch: 60, velocity: 1, start: 7680, length: 482),
            .init(pitch: 64, velocity: 127, start: 9122, length: 238),
        ])
    }

    func testNotesThatTouchStillTouchAfterRounding() throws {
        let region = Region(notes: [Note(at: 1, length: 480), Note(pitch: 62, at: 481, length: 481), Note(pitch: 64, at: 962)])
        XCTAssertEqual(try notes(region).map(\.start), [2, 482, 962])
        XCTAssertEqual(try notes(region).map(\.length), [480, 480, 480])
    }

    func testQuantizedNotesPlayOnTheGridUnlessRecordedTimingIsWanted() throws {
        let region = Region(notes: [Note(at: 960, recordedOffset: -36), Note(pitch: 62, at: 1920, recordedOffset: 52)])
        XCTAssertEqual(try notes(region).map(\.start), [960, 1920])

        var options = MIDIOptions()
        options.keepsQuantize = false
        XCTAssertEqual(try notes(region, options).map(\.start), [924, 1972])
        XCTAssertEqual(try notes(region, options).map(\.length), [480, 480])

        XCTAssert(try song(SongBuilder(regions: [region])).hasQuantizedNotes)
        XCTAssertFalse(try song(SongBuilder(regions: [Region(notes: [Note(at: 7)])])).hasQuantizedNotes)
    }

    func testAppliesTransposeAndVelocityOffsetOfTheRegion() throws {
        let region = Region(transpose: -12, velocityOffset: 20, notes: [
            Note(pitch: 60, velocity: 80, at: 0),
            Note(pitch: 60, velocity: 120, at: 960),
            Note(pitch: 5, at: 1920),
        ])
        XCTAssertEqual(try notes(region).map(\.pitch), [48, 48], "A note transposed below 0 can't be played")
        XCTAssertEqual(try notes(region).map(\.velocity), [100, 127])
    }

    func testLeavesOutNotesOutsideTheRegion() throws {
        let region = Region(at: bar, length: 1920, trim: 960, notes: [
            Note(pitch: 60, at: 480, length: 960),
            Note(pitch: 61, at: 960),
            Note(pitch: 62, at: 2878, length: 960),
            Note(pitch: 63, at: 2880),
        ])
        XCTAssertEqual(try notes(region).map(\.pitch), [61, 62])
        XCTAssertEqual(try notes(region).map(\.start), [bar, bar + 1918])
    }

    func testEndsNotesWhereTheRegionEnds() throws {
        var region = Region(at: bar, length: 1920, loop: 4800, notes: [Note(at: 1440, length: 2000)])
        XCTAssertEqual(try notes(region).map(\.start), [1440, 3360].map { $0 + bar })
        XCTAssertEqual(try notes(region).map(\.length), [480, 480])

        region.endsNotes = false
        region.loop = nil
        XCTAssertEqual(try notes(region).map(\.length), [2000])
    }

    func testANotePlayedJustAheadOfItsRegionSoundsAheadOfIt() throws {
        let region = Region(at: bar, length: 1920, loop: 3840, notes: [Note(at: -76, length: 644)])
        XCTAssertEqual(try notes(region), [bar, bar + 1920].map { .init(pitch: 60, velocity: 100, start: $0 - 76, length: 644) })
    }

    func testANotePlayedJustAheadOfBar1StartsOnBar1() throws {
        let region = Region(notes: [Note(at: -76, length: 644)])
        XCTAssertEqual(try notes(region), [.init(pitch: 60, velocity: 100, start: 0, length: 568)])
        XCTAssertEqual(try song(SongBuilder(regions: [region])).notesMovedToBar1, 1)

        // This one was entered again on the beat, so the early one would only double it.
        let repeated = Region(notes: [Note(at: -25, length: 178), Note(velocity: 90, at: 0, length: 240)])
        XCTAssertEqual(try notes(repeated), [.init(pitch: 60, velocity: 90, start: 0, length: 240)])
        XCTAssertEqual(try song(SongBuilder(regions: [repeated])).notesMovedToBar1, 0)
    }

    func testKeepsAllFastNotesPlayedAheadOfTheBeat() throws {
        let sixteenths = Region(notes: (0..<4).map { Note(at: $0 * 240 - 20, length: 200) })
        XCTAssertEqual(try notes(sixteenths).map(\.start), [0, 220, 460, 700])
        XCTAssertEqual(try notes(sixteenths).map(\.length), [180, 200, 200, 200])

        let short = Region(notes: [Note(at: -50, length: 60)])
        XCTAssertEqual(try notes(short), [.init(pitch: 60, velocity: 100, start: 0, length: 30)])
    }

    func testRecordedTimingHasTheNotesThatQuantizeMovedOutOfTheRegion() throws {
        var recorded = MIDIOptions()
        recorded.keepsQuantize = false
        let region = Region(loop: 2 * bar, notes: [Note(), Note(at: bar, recordedOffset: -40)])
        XCTAssertEqual(try notes(region).map(\.start), [0, bar])
        XCTAssertEqual(try notes(region, recorded).map(\.start), [0, bar - 40, bar, 2 * bar - 40])
    }

    func testLeavesOutMutedNotesAndRegions() throws {
        let song = try song(SongBuilder(regions: [
            Region(notes: [Note(pitch: 60), Note(pitch: 61, isMuted: true)]),
            Region(at: bar, isMuted: true, notes: [Note(pitch: 62)]),
        ]))
        XCTAssertEqual(song.tracks.flatMap(\.notes).map(\.pitch), [60])
        XCTAssertEqual(song.leftOut.mutedRegions, 1)
    }

    func testEndsANoteWhenItsPitchStartsAgain() throws {
        let region = Region(notes: [
            Note(velocity: 70, at: 0, length: 2000), Note(velocity: 80, at: 960, length: 480),
            Note(velocity: 60, at: 1920, length: 200), Note(velocity: 90, at: 1920, length: 480),
        ])
        XCTAssertEqual(try notes(region), [
            .init(pitch: 60, velocity: 70, start: 0, length: 960),
            .init(pitch: 60, velocity: 80, start: 960, length: 480),
            .init(pitch: 60, velocity: 90, start: 1920, length: 480),
        ])
    }

    func testGivesEveryNoteALength() throws {
        XCTAssertEqual(try notes(Region(notes: [Note(length: 0)])).map(\.length), [10])
    }

    func testTrimsSmallOverlapsButLeavesChordsAlone() throws {
        let region = Region(notes: [
            Note(pitch: 60, at: 0, length: 1000), Note(pitch: 64, at: 0, length: 3000),
            Note(pitch: 62, at: 960, length: 960),
        ])
        XCTAssertEqual(try notes(region).map(\.length), [960, 3000, 960])
        XCTAssertEqual(try song(SongBuilder(regions: [region])).smallOverlaps(MIDIOptions()), 1)

        var options = MIDIOptions()
        options.trimsSmallOverlaps = false
        XCTAssertEqual(try notes(region, options).map(\.length), [1000, 3000, 960])
    }

    // MARK: - Regions

    func testRepeatsLoopedRegionsUntilTheLoopEnds() throws {
        let region = Region(at: bar, length: 1920, loop: 4800, notes: [Note(at: 0, length: 240), Note(pitch: 62, at: 960, length: 240)])
        XCTAssertEqual(try notes(region).map(\.start), [0, 960, 1920, 2880, 3840].map { $0 + bar })
    }

    func testALoopWithoutAnEndStopsAtTheNextRegion() throws {
        let track = try convert(SongBuilder(regions: [
            Region(length: 1920, loop: 0x3FFF_FFFF, notes: [Note()]),
            Region(at: 5760, notes: [Note(pitch: 72)]),
        ]))[0]
        XCTAssertEqual(track.notes.map(\.start), [0, 1920, 3840, 5760])
        XCTAssertEqual(track.notes.map(\.pitch), [60, 60, 60, 72])
    }

    func testTheLastLoopWithoutAnEndStopsWhereTheSongDoes() throws {
        var builder = SongBuilder(regions: [Region(at: bar, length: 1920, loop: 0, notes: [Note(length: 960)])])
        builder.end = bar + 4320
        let track = try convert(builder)[0]
        XCTAssertEqual(track.notes.map(\.start), [0, 1920, 3840].map { $0 + bar })
        XCTAssertEqual(track.notes.map(\.length), [960, 960, 480])

        builder.end = 0
        XCTAssertEqual(try convert(builder)[0].notes.map(\.start), [bar], "Without a song end, the region still plays once")
    }

    func testPlaysOnlyTheChosenTake() throws {
        let folder = Region(at: bar, length: 1920, takes: [
            Region(isInactiveTake: true, notes: [Note(pitch: 50)]),
            Region(at: 480, notes: [Note(pitch: 60), Note(pitch: 61, at: 1920)]),
        ])
        XCTAssertEqual(try notes(folder), [.init(pitch: 60, velocity: 100, start: bar + 480, length: 480)])
    }

    func testLoopsFollowTheTranspositionTrackUnlessTheyAreDrums() throws {
        // GarageBand writes the first transposition into the notes. The second begins in the loop's third pass.
        var builder = SongBuilder(tracks: [.init(), .init(isDrums: true)], transpositions: [(0, 2), (bar, 5)])
        builder.regions = [1, 2].map { Region(lane: $0, length: 1920, loop: 4 * 1920, notes: [Note(at: 480)]) }
        XCTAssertEqual(try convert(builder).map { $0.notes.map(\.pitch) }, [[60, 60, 63, 63], [60, 60, 60, 60]])

        // When the first pass already reaches the second transposition, only the notes ahead of it rise, however close they are.
        let notes = [Note(at: bar - 2, length: 240), Note(pitch: 70, at: bar, length: 240)]
        builder.regions = [Region(length: 2 * bar, loop: 4 * bar, notes: notes)]
        XCTAssertEqual(try convert(builder)[0].notes.map(\.pitch), [60, 70, 63, 70])

        // The first transposition is at bar 1, but a note ahead of it rises by as much as the ones after it.
        builder.regions = [Region(length: 2 * bar, loop: 4 * bar, notes: [Note(at: -40), Note(pitch: 70, at: 480)])]
        XCTAssertEqual(try convert(builder)[0].notes.map(\.pitch), [60, 70, 63, 73])
    }

    func testAddsTheTransposeAndVelocityOfATakeFolder() throws {
        let folder = Region(transpose: 12, velocityOffset: 20, takes: [Region(transpose: 1, notes: [Note()])])
        XCTAssertEqual(try notes(folder), [.init(pitch: 73, velocity: 120, start: 0, length: 480)])
    }

    func testRepeatsALoopedTakeUntilItsFolderEnds() throws {
        for loop in [0, 0x3FFF_FFFF] {
            let folder = Region(at: bar, takes: [Region(length: 1920, loop: loop, notes: [Note()])])
            XCTAssertEqual(try notes(folder).map(\.start), [bar, bar + 1920])
        }
    }

    func testStopsAtTakesThatContainThemselves() throws {
        // Damaged data could make a region its own take. The region's contents have the number 0x18, those of its take 0x1C.
        var data = SongBuilder(regions: [Region(notes: [Note()], takes: [Region(notes: [Note(pitch: 72)])])]).data
        let take = try XCTUnwrap(data.range(of: Data([0x20, 0, 0, 0, 0, 0x87, 0, 0]), options: .backwards)).lowerBound
        XCTAssertEqual(data[take + 32], 0x1C)
        data[take + 32] = 0x18
        let song = try SongReader(SongFile(data)).song(named: "Test", key: nil)
        XCTAssertEqual(song.tracks.map { Set($0.notes.map(\.pitch)) }, [[60]])

        // The same in a muted region, which only gets searched for notes.
        let muted = try XCTUnwrap(data.range(of: Data([0x20, 0, 0, 0, 0, 0x87, 0, 0]))).lowerBound
        data[muted + 12] |= 1
        XCTAssertThrowsError(try SongReader(SongFile(data)).song(named: "Test", key: nil)) {
            XCTAssertEqual($0 as? ConversionError, .onlyMutedRegions)
        }
    }

    func testSkipsRegionsWithoutContents() throws {
        var data = SongBuilder(regions: [Region(), Region(at: bar, notes: [Note()])]).data
        let region = try XCTUnwrap(data.range(of: Data([0x20, 0, 0, 0, 0, 0x87, 0, 0]))).lowerBound
        data.replaceSubrange(region + 32..<region + 36, with: Data(repeating: 0xFF, count: 4))
        XCTAssertEqual(try SongReader(SongFile(data)).song(named: "Test", key: nil).tracks.map(\.notes.count), [1])
    }

    func testStopsWhenDamagedDataRepeatsWithoutEnd() {
        let region = Region(length: 1, loop: 0x0FFF_FFFF, notes: [Note()])
        XCTAssertThrowsError(try song(SongBuilder(regions: [region]))) { XCTAssertEqual($0 as? ConversionError, .damaged) }
    }

    func testKeepsFarPositionsWithinWhatAMIDIFileCanHold() throws {
        var builder = SongBuilder(regions: [
            Region(notes: [Note()]),
            Region(at: 0x0FFF_0000, endsNotes: false, notes: [Note(length: 0xFFFF_FFFF), Note(pitch: 62, at: 960)]),
            Region(at: 0x7000_0000, notes: [Note()]),
        ])
        builder.tempos = [(0, 120), (0x7FFF_0000, 90)]
        XCTAssertEqual(try convert(builder)[0].notes.map(\.start), [0, 0x0FFF_0000, 0x0FFF_0000 + 960])
    }

    // MARK: - Tracks

    func testKeepsTracksInOrderWithTheirNames() throws {
        let tracks = try convert(SongBuilder(
            tracks: [.init(name: "Inst 1", label: "Trompete für Käthe"), .init(name: "Strings"), .init(name: "Bass", isMuted: true)],
            regions: [Region(lane: 3, notes: [Note(pitch: 36)]), Region(lane: 1, notes: [Note(pitch: 60)])]
        ))
        XCTAssertEqual(tracks.map(\.name), ["Trompete für Käthe", "Bass (muted)"], "A track without notes isn't included")
        XCTAssertEqual(tracks.map(\.notes.first?.pitch), [60, 36])
    }

    func testPutsEachTrackOnItsOwnChannelButNotTheDrumChannel() throws {
        let tracks = try convert(SongBuilder(
            tracks: Array(repeating: .init(), count: 17),
            regions: (1...17).map { Region(lane: $0, notes: [Note()]) }
        ))
        XCTAssertEqual(tracks.map { $0.channels.sorted() }, [0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 11, 12, 13, 14, 15, 0, 1].map { [$0] })
    }

    func testWritesTheReverbLevel() throws {
        let builder = SongBuilder(
            tracks: [.init(sends: [1: 100, 3: 41.614, 4: 42.6]), .init(sends: [1: 100]), .init(sends: [3: 20], ownReverb: 30)],
            regions: (1...3).map { Region(lane: $0, notes: [Note()]) },
            busEffects: [1: "Tape Delay", 3: "Space D", 4: "ChromaVerb"]
        )
        XCTAssertEqual(try song(builder).tracks.map { ($0.reverb * 10).rounded() / 10 }, [42.6, 0, 38.1])
        XCTAssertEqual(try convert(builder).map(\.messages), [43, 0, 38].map { [.init(tick: 0, status: 0xB0, data: [91, $0])] })
    }

    func testIgnoresReverbsThatAreSwitchedOff() throws {
        let builder = SongBuilder(
            tracks: [.init(sends: [3: 41, 4: 80], sendsOff: [4]), .init(sends: [3: 20], ownReverb: 90, isOwnReverbOff: true)],
            regions: (1...2).map { Region(lane: $0, notes: [Note()]) },
            busEffects: [3: "Space D", 4: "ChromaVerb"]
        )
        XCTAssertEqual(try song(builder).tracks.map(\.reverb), [41, 20])
    }

    // MARK: - Pedals and bends

    func testKeepsPedalsAndBends() throws {
        let region = Region(at: bar, notes: [Note(length: 1920)], controls: [
            (0xB0, 64, 127, 0), (0xB0, 64, 0, 1900), (0xE0, 5, 80, 480), (0xE0, 0, 64, 960), (0xD0, 33, 33, 960), (0xB0, 1, 9, 3840),
        ])
        XCTAssertEqual(try movements(region), [
            .init(tick: bar, status: 0xB0, data: [64, 127]),
            .init(tick: bar + 480, status: 0xE0, data: [5, 80]),
            .init(tick: bar + 960, status: 0xE0, data: [0, 64]),
            .init(tick: bar + 960, status: 0xD0, data: [33]),
            .init(tick: bar + 1900, status: 0xB0, data: [64, 0]),
        ])
    }

    func testLetsGoOfPedalsWhereTheRegionEnds() throws {
        // The release can be stored right at the region's end or after it. The rest of what's there doesn't play.
        for release in [bar, bar + 700] {
            let region = Region(loop: 2 * bar, notes: [Note()], controls: [
                (0xB0, 64, 127, 0), (0xB0, 64, 0, release), (0xB0, 64, 127, release + 10), (0xD0, 0, 0, release),
            ])
            XCTAssertEqual(try movements(region), [
                .init(tick: 0, status: 0xB0, data: [64, 127]),
                .init(tick: bar, status: 0xB0, data: [64, 0]),
                .init(tick: bar, status: 0xB0, data: [64, 127]),
                .init(tick: 2 * bar, status: 0xB0, data: [64, 0]),
            ])
        }
    }

    func testLeavesVolumeAloneWhereTheRegionEnds() throws {
        // The end of a fade-out can lie past the region's end. Silencing the track there would mute all that follows.
        let fades = [7, 10, 11].flatMap { [(0xB0, $0, 100, 0), (0xB0, $0, 0, bar)] }
        XCTAssertEqual(try movements(Region(notes: [Note()], controls: fades)), [7, 10, 11].map {
            .init(tick: 0, status: 0xB0, data: [$0, 100])
        })
    }

    func testKeepsPedalsFromRegionsWithoutNotes() throws {
        let track = try convert(SongBuilder(regions: [
            Region(controls: [(0xB0, 64, 127, 480), (0xB0, 64, 0, 960)]), Region(at: bar, notes: [Note()]),
        ]))[0]
        XCTAssertEqual(track.messages.filter { $0.data[0] == 64 }.map(\.tick), [480, 960])
    }

    func testWritesOneReverbLevelPerTrack() throws {
        var builder = SongBuilder(regions: [Region(notes: [Note()], controls: [(0xB0, 91, 7, 0), (0xB0, 91, 100, 960)])])
        builder.tracks[0].ownReverb = 50
        XCTAssertEqual(try convert(builder)[0].messages, [.init(tick: 0, status: 0xB0, data: [91, 64])])
    }

    func testFollowsTheBendOfTheNewestNote() throws {
        let region = Region(notes: [Note(at: 0, channel: 1), Note(pitch: 62, at: 960, channel: 2)], controls: [
            (0xE1, 0, 80, 100), (0xE2, 0, 70, 900), (0xE1, 0, 90, 1000),
        ])
        XCTAssertEqual(try movements(region), [
            .init(tick: 0, status: 0xB0, data: [101, 0]),
            .init(tick: 0, status: 0xB0, data: [100, 0]),
            .init(tick: 0, status: 0xB0, data: [6, 48]),
            .init(tick: 0, status: 0xB0, data: [38, 0]),
            .init(tick: 100, status: 0xE0, data: [0, 80]),
            .init(tick: 960, status: 0xE0, data: [0, 70]),
        ])
    }

    func testLeavesOutBendsOfSingleNotesInChords() throws {
        let region = Region(notes: [Note(channel: 1), Note(pitch: 64, channel: 2)], controls: [(0xE1, 0, 80, 100)])
        XCTAssertEqual(try movements(region), [])
    }

    // MARK: - Song settings

    func testWritesTempoMeterKeyAndName() throws {
        var builder = SongBuilder(regions: [Region(notes: [Note()])])
        builder.tempos = [(0, 98.5), (7680, 140)]
        builder.beats = 6
        builder.unit = 8
        let file = try MIDIReader(Song(contentsOf: builder.writeMacPackage(named: "Größe", key: "Bb", mode: "minor")).midiFile())
        XCTAssertEqual(file.format, 1)
        XCTAssertEqual(file.ticksPerQuarterNote, 480)

        let settings = file.tracks[0]
        func values(_ type: Int) -> [[UInt8]] { settings.meta.filter { $0.type == type }.map(\.data) }
        XCTAssertEqual(settings.name, "Größe")
        XCTAssertEqual(values(0x58), [[6, 3, 24, 8]])
        XCTAssertEqual(values(0x59), [[UInt8(bitPattern: -5), 1]])
        XCTAssertEqual(settings.meta.filter { $0.type == 0x51 }.map(\.tick), [0, 7680])
        XCTAssertEqual(values(0x51).map { $0.reduce(0) { $0 << 8 | Int($1) } }, [609_137, 428_571])
    }

    func testCountsSharpsAndFlats() {
        let expected: [(String, Bool, Int)] = [
            ("C", false, 0), ("G", false, 1), ("F#", false, 6), ("F", false, -1), ("Db", false, -5), ("Gb", false, -6), ("G#", false, -4),
            ("A", true, 0), ("C#", true, 4), ("Db", true, 4), ("Eb", true, -6), ("F", true, -4), ("B", true, 2),
        ]
        for (tonic, isMinor, accidentals) in expected {
            XCTAssertEqual(Key(tonic: tonic, isMinor: isMinor).accidentals, accidentals, "\(tonic) \(isMinor)")
        }
    }

    // MARK: - Files

    func testReadsSongsFromPhoneAndTablet() throws {
        let song = try Song(contentsOf: SongBuilder(regions: [Region(notes: [Note()])]).writeMobilePackage(named: "My Song"))
        XCTAssertEqual(song.name, "My Song")
        XCTAssertEqual(song.key?.name, "F minor")
        XCTAssertEqual(song.tracks.map(\.notes.count), [1])
    }

    func testReadsSongsThatArriveAsAZipFile() throws {
        let builder = SongBuilder(regions: [Region(notes: [Note()])])
        for (package, key) in [(try builder.writeMacPackage(), "C major"), (try builder.writeMobilePackage(), "F minor")] {
            for options in [["-ck"], ["-ck", "--keepParent"]] {
                let folder = package.deletingLastPathComponent()
                let file = folder.appending(path: "What [a] Song?.band")
                try Data().write(to: folder.appending(path: "What a Song!.band"))
                let zip = try Process.run(URL(filePath: "/usr/bin/ditto"), arguments: options + [package.path, file.path])
                zip.waitUntilExit()

                let song = try Song(contentsOf: file)
                XCTAssertEqual(song.name, "What [a] Song?")
                XCTAssertEqual(song.key?.name, key)
                XCTAssertEqual(song.tracks.map(\.notes.count), [1])
            }
        }
    }

    func testNamesTheMIDIFileTheWayTheFinderShowsTheSong() throws {
        // On disk, a slash in a file's name is a colon, and accents can be characters of their own.
        let builder = SongBuilder(regions: [Region(notes: [Note()])])
        let song = try Song(contentsOf: builder.writeMacPackage(named: "Ide\u{301}e 12:31"))
        XCTAssertEqual(song.name, "Idée 12/31")
        XCTAssertEqual(try MIDIReader(song.midiFile()).tracks[0].meta.first { $0.type == 0x03 }?.data, Array("Id\u{E9}e 12/31".utf8))
    }

    func testFollowsAliasesAndLinks() throws {
        let package = try SongBuilder(regions: [Region(notes: [Note()])]).writeMacPackage(named: "Original")
        let folder = package.deletingLastPathComponent()
        let link = folder.appending(path: "Link.band"), alias = folder.appending(path: "Alias.band")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: package)
        let bookmark = try package.bookmarkData(options: .suitableForBookmarkFile, includingResourceValuesForKeys: nil, relativeTo: nil)
        try URL.writeBookmarkData(bookmark, to: alias)
        for url in [link, alias] { XCTAssertEqual(try Song(contentsOf: url).name, "Original") }
    }

    func testExplainsSongsWithoutNotes() {
        let cases: [(SongBuilder, ConversionError)] = [
            (SongBuilder(), .empty),
            (SongBuilder(audioLanes: [1]), .onlyAudio),
            (SongBuilder(regions: [Region(hasAudioTakes: true)]), .onlyAudio),
            (SongBuilder(regions: [Region(isMuted: true, notes: [Note()])], audioLanes: [2]), .onlyMutedRegions),
            (SongBuilder(liveLoop: [Note()]), .onlyLiveLoops),
        ]
        for (builder, expected) in cases {
            XCTAssertThrowsError(try song(builder)) { XCTAssertEqual($0 as? ConversionError, expected) }
        }
    }

    func testCountsWhatItLeavesOut() throws {
        let regions = [Region(notes: [Note()]), Region(lane: 4, hasAudioTakes: true), Region(at: bar, isMuted: true)]
        let builder = SongBuilder(regions: regions, audioLanes: [2, 2, 3], liveLoop: [Note()])
        XCTAssertEqual(try song(builder).leftOut, LeftOut(audioTracks: 3, mutedRegions: 0, liveLoops: true))
    }

    func testCountsANoteThatIsThereTwiceOnce() throws {
        let doubled = SongBuilder(regions: [Region(notes: [Note(), Note(), Note(pitch: 62)])])
        XCTAssertEqual(try song(doubled).noteCounts(), [2])
        XCTAssertEqual(try convert(doubled)[0].notes.count, 2)
    }

    func testRejectsOtherFiles() throws {
        let empty = try SongBuilder.emptyPackage(named: "Empty")
        XCTAssertThrowsError(try Song(contentsOf: empty)) { XCTAssertEqual($0 as? ConversionError, .notASong) }

        let text = empty.appending(path: "Text.band")
        try Data("Not a song".utf8).write(to: text)
        XCTAssertThrowsError(try Song(contentsOf: text)) { XCTAssertEqual($0 as? ConversionError, .notASong) }

        // Inside a zip file with its proper name, there can be anything.
        let package = try SongBuilder(regions: [Region(notes: [Note()])]).writeMobilePackage()
        let archive = empty.appending(path: "Song.zip")
        try Process.run(URL(filePath: "/usr/bin/ditto"), arguments: ["-ck", package.path, archive.path]).waitUntilExit()
        XCTAssertThrowsError(try Song(contentsOf: archive)) { XCTAssertEqual($0 as? ConversionError, .notASong) }

        let old = Data([0x23, 0x47, 0xC0, 0xAB]) + Data(repeating: 1, count: 200)
        XCTAssertThrowsError(try SongFile(old)) { XCTAssertEqual($0 as? ConversionError, .tooOld) }
    }

    func testNoticesDamagedSongs() throws {
        let whole = SongBuilder(regions: [Region(notes: [Note()])]).data
        // The last record has 36 bytes of its own and 160 of contents, so these end in, right after and before one.
        var damaged = [5, 170, 196].map { whole.dropLast($0) + Data() }
        damaged += [Data(), whole.prefix(24), Data(count: whole.count), whole.prefix(whole.count - 500) + Data(count: 500)]
        for data in damaged {
            XCTAssertThrowsError(try SongFile(data)) { XCTAssertEqual($0 as? ConversionError, .damaged) }
        }

        // This region's contents have a number that isn't in the file.
        var unlinked = whole
        let region = try XCTUnwrap(whole.range(of: Data([0x20, 0, 0, 0, 0, 0x87, 0, 0]))).lowerBound
        unlinked[region + 32] = 0x77
        XCTAssertThrowsError(try SongReader(SongFile(unlinked)).song(named: "Test", key: nil)) {
            XCTAssertEqual($0 as? ConversionError, .damaged)
        }

        // Without its own data, a song from a Mac still has the empty one that's there for phones.
        let package = try SongBuilder(regions: [Region(notes: [Note()])]).writeMacPackage()
        try FileManager.default.removeItem(at: package.appending(path: "Alternatives"))
        XCTAssertThrowsError(try Song(contentsOf: package)) { XCTAssertEqual($0 as? ConversionError, .damaged) }
    }

    func testSaysWhenASongMayNotBeRead() throws {
        let builder = SongBuilder(regions: [Region(notes: [Note()])])
        for path in ["", "Alternatives/000/ProjectData"] {
            let package = try builder.writeMacPackage()
            let locked = package.appending(path: path).path
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked) }
            XCTAssertThrowsError(try Song(contentsOf: package)) { XCTAssertEqual(($0 as? CocoaError)?.code, .fileReadNoPermission) }
        }
    }

    func testReadsTheCurrentStateWhenOlderOnesFollow() throws {
        let current = SongBuilder(regions: [Region(notes: [Note(pitch: 60)])]).data
        let older = SongBuilder(regions: [Region(notes: [Note(pitch: 50)])]).data.dropFirst(24)
        let song = try SongReader(SongFile(current + older)).song(named: "Test", key: nil)
        XCTAssertEqual(song.tracks.map { $0.notes.map(\.pitch) }, [[60]])
    }

    /// Changes random bytes and checks that nothing crashes or hangs. An error is fine.
    func testSurvivesDamagedFiles() {
        var random = SplitMix(state: 42)
        let whole = SongBuilder(
            tracks: [.init(label: "Lead", sends: [3: 40])],
            regions: [Region(loop: 7680, notes: [Note(), Note(at: 960)], controls: [(0xE0, 0, 80, 5)], takes: [Region(notes: [Note()])])],
            busEffects: [3: "Space D"]
        ).data
        for _ in 0..<3000 {
            var data = whole
            for _ in 0..<Int.random(in: 1...6, using: &random) {
                data[Int.random(in: 4..<data.count, using: &random)] = UInt8.random(in: 0...255, using: &random)
            }
            guard let song = try? SongReader(SongFile(data)).song(named: "Test", key: nil) else { continue }
            XCTAssertNoThrow(try MIDIReader(song.midiFile()))
        }
    }
}

private struct SplitMix: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}
