import Foundation

/// Positions and lengths throughout are in ticks, counted from the start of bar 1.
///
/// This is the grid that ACE Studio works on. GarageBand's own ticks are half as long, but an app that
/// has to round a file's notes by itself can make them overlap.
public let ticksPerQuarterNote = 480

/// A GarageBand song, reduced to what a MIDI file can hold.
public struct Song: Sendable {
    public var name: String
    /// The first entry is always at tick 0.
    public var tempos: [Tempo]
    public var timeSignature: TimeSignature
    public var key: Key?
    /// Tracks that have notes, in the order GarageBand shows them.
    public var tracks: [Track]
    /// Parts of the song that can't be converted, for telling the user.
    public var leftOut: LeftOut

    /// Reads a song from a `.band` package, or from an alias of one.
    public init(contentsOf url: URL) throws {
        let url = (try? URL(resolvingAliasFileAt: url)) ?? url
        let project = try ProjectFile(url)
        let reader = SongReader(try SongFile(project.song))
        // The Finder shows a colon in a file's name as a slash.
        let name = url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: ":", with: "/")
        self = try reader.song(named: name, key: project.key)
    }

    init(name: String, tempos: [Tempo], timeSignature: TimeSignature, key: Key?, tracks: [Track], leftOut: LeftOut) {
        self.name = name
        self.tempos = tempos
        self.timeSignature = timeSignature
        self.key = key
        self.tracks = tracks
        self.leftOut = leftOut
    }
}

public struct LeftOut: Equatable, Sendable {
    public var audioTracks = 0
    public var mutedRegions = 0
    public var liveLoops = false
}

public struct Tempo: Equatable, Sendable {
    public var tick: Int
    public var beatsPerMinute: Double
}

public struct TimeSignature: Equatable, Sendable {
    public var beats: Int
    /// The note value of one beat: 4 for quarter notes, 8 for eighths.
    public var unit: Int
}

public struct Key: Equatable, Sendable {
    static let circleOfFifths = Array("FCGDAEB")

    /// A note name such as `C`, `F#` or `Bb`.
    public var tonic: String
    public var isMinor: Bool

    public var name: String { "\(tonic) \(isMinor ? "minor" : "major")" }

    /// The number of sharps, or of flats if negative, that a MIDI key signature uses.
    var accidentals: Int {
        var count = (Self.circleOfFifths.firstIndex(of: tonic.first ?? "C") ?? 1) - 1
        switch tonic.dropFirst().first {
        case "#", "♯": count += 7
        case "b", "♭": count -= 7
        default: break
        }
        if isMinor { count -= 3 }
        // Keys past seven accidentals are written as the same pitch under its other name.
        if count > 7 { count -= 12 }
        if count < -7 { count += 12 }
        return count
    }
}

public struct Track: Sendable {
    public var name: String
    public var isMuted = false
    /// How much of the track goes to a reverb, from 0 to 127.
    public var reverb = 0.0
    public var notes: [Note] = []
    public var controls: [Control] = []
}

public struct Note: Equatable, Sendable {
    public var pitch: Int
    public var velocity: Int
    /// Where the note starts when GarageBand plays it, so with the region's quantize applied.
    /// A note played slightly ahead of bar 1 has a start below zero.
    public var start: Int
    public var length: Int
    /// Where the note started when it was recorded, before quantize.
    public var recordedStart: Int
    public var recordedLength: Int
    /// False if quantize moved the note out of its region, where GarageBand doesn't play it.
    public var isHeard = true
    var channel = 0

    var end: Int { start + length }
}

/// A pedal, wheel or pitch bend movement.
public struct Control: Equatable, Sendable {
    /// The controller for the reverb level. The MIDI file has the mixer's setting there, so tracks don't have their own.
    static let reverb = 91

    public enum Kind: Hashable, Sendable {
        case controller(Int)
        case pressure
        /// Values run from 0 to 16383, with 8192 in the centre.
        case pitchBend

        /// The value when the pedal, wheel or finger is let go. Volume and the like have none, as 0 is silence there.
        var resting: Int? {
            switch self {
            case .controller(let number): number == 1 || (64...69).contains(number) ? 0 : nil
            case .pressure: 0
            case .pitchBend: 8192
            }
        }
    }

    public var kind: Kind
    public var tick: Int
    public var value: Int
    var channel = 0
}
