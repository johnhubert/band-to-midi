import AppKit
import BandKit
import UniformTypeIdentifiers

/// The song in the window and what the user can do with it.
@MainActor
final class Converter: ObservableObject {
    @Published private(set) var song: Song?
    @Published private(set) var isOpening = false
    /// The MIDI file the song was saved to, as long as it matches the current options.
    @Published private(set) var savedFile: URL?
    @Published var options = MIDIOptions() {
        didSet { savedFile = nil }
    }
    @Published var problem: Problem?

    private var source: URL?
    private var opening: Task<Void, Never>?

    func chooseSong() {
        let panel = NSOpenPanel()
        // The second type is for songs that arrive as a zip file.
        panel.allowedContentTypes = [
            UTType(importedAs: "com.apple.garageband.project", conformingTo: .package),
            UTType(filenameExtension: "band", conformingTo: .data),
        ].compactMap { $0 }
        panel.message = "Choose a GarageBand song."
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }

    func open(_ url: URL) {
        isOpening = true
        opening?.cancel()
        opening = Task {
            // Songs in iCloud may have to download first, so this can take a while.
            let result = await Task.detached { Result { try Song(contentsOf: url) } }.value
            // The user may have chosen another song in the meantime.
            guard !Task.isCancelled else { return }
            isOpening = false
            switch result {
            case .success(let song):
                self.song = song
                source = url
                options = MIDIOptions()
            case .failure(let error):
                problem = Problem(error)
            }
        }
    }

    func save() {
        guard let song, let source, !isOpening else { return }
        let options = options
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.midi]
        panel.nameFieldStringValue = "\(song.name).mid"
        panel.directoryURL = source.deletingLastPathComponent()
        guard panel.runModal() == .OK, let file = panel.url else { return }
        do {
            try song.midiFile(options).write(to: file, options: .atomic)
            // While the panel was open, another song may have been opened from the Finder.
            if source == self.source, options == self.options { savedFile = file }
        } catch {
            problem = Problem(error)
        }
    }

    func showInFinder() {
        if let savedFile { NSWorkspace.shared.activateFileViewerSelecting([savedFile]) }
    }
}

struct Problem {
    let title: String
    let advice: String

    init(_ error: Error) {
        title = error.localizedDescription
        advice = (error as NSError).localizedRecoverySuggestion ?? ""
    }
}
