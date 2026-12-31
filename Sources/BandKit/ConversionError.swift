import Foundation

public enum ConversionError: LocalizedError, Equatable {
    case notASong
    case tooOld
    case damaged
    case onlyAudio
    case onlyLiveLoops
    case onlyMutedRegions
    case empty

    public var errorDescription: String? {
        switch self {
        case .notASong: "That isn’t a GarageBand song."
        case .tooOld: "This song was made with a very old version of GarageBand."
        case .damaged: "This song file is incomplete or damaged."
        case .onlyAudio, .onlyLiveLoops, .onlyMutedRegions, .empty: "There are no notes to convert."
        }
    }

    public var recoverySuggestion: String? {
        switch self {
        case .notASong: "Songs saved by GarageBand end in .band. If yours came in a zip file, double-click that first."
        case .tooOld: "Open it in a current GarageBand, save it, then try again."
        case .damaged: "Open it in GarageBand to check it, save it, then try again."
        case .onlyAudio: "This song only has audio recordings, and those don’t contain notes."
        case .onlyLiveLoops: "Record your Live Loops to the timeline in GarageBand, then try again."
        case .onlyMutedRegions: "All regions with notes are muted. Unmute them in GarageBand, save the song, then try again."
        case .empty: "This song doesn’t have any recorded notes yet."
        }
    }
}
