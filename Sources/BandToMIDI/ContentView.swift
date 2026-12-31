import BandKit
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var converter: Converter
    @State private var isDropTarget = false

    var body: some View {
        Group {
            if converter.isOpening {
                ProgressView("Opening…")
            } else if let song = converter.song {
                SongView(song: song)
            } else {
                welcome
            }
        }
        .frame(minWidth: 400, maxWidth: .infinity, minHeight: 320, maxHeight: .infinity)
        .overlay {
            if isDropTarget {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(.tint, lineWidth: 3)
                    .padding(6)
            }
        }
        .dropDestination(for: URL.self) { files, _ in
            guard let file = files.first else { return false }
            converter.open(file)
            return true
        } isTargeted: {
            isDropTarget = $0
        }
        .alert(converter.problem?.title ?? "", isPresented: hasProblem) {} message: {
            Text(converter.problem?.advice ?? "")
        }
    }

    private var welcome: some View {
        VStack(spacing: 14) {
            Image(systemName: "pianokeys")
                .font(.system(size: 52))
                .foregroundStyle(.tint)
            Text("Drop a GarageBand song here")
                .font(.title2)
            Button("Choose Song…") { converter.chooseSong() }
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
        }
        .padding(30)
    }

    private var hasProblem: Binding<Bool> {
        Binding { converter.problem != nil } set: { if !$0 { converter.problem = nil } }
    }
}

private struct SongView: View {
    let song: Song
    @EnvironmentObject private var converter: Converter

    var body: some View {
        VStack(spacing: 0) {
            Form {
                tracks
                options
            }
            .formStyle(.grouped)
            Divider()
            actions
        }
        .navigationTitle(song.name)
        .navigationSubtitle(song.summary)
    }

    private var tracks: some View {
        let noteCounts = song.noteCounts(converter.options)
        return Section {
            ForEach(song.tracks.indices, id: \.self) { TrackRow(track: song.tracks[$0], noteCount: noteCounts[$0]) }
        } header: {
            HStack {
                Text("Track")
                Spacer()
                Text("Notes").trackColumn()
                Text("Reverb").trackColumn()
            }
        } footer: {
            if !song.notices.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(song.notices, id: \.self) { Text($0) }
                }
                .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var options: some View {
        let overlaps = song.smallOverlaps(converter.options)
        if song.hasQuantizedNotes || overlaps > 0 {
            Section {
                if song.hasQuantizedNotes {
                    Toggle(isOn: $converter.options.keepsQuantize) {
                        Text("Keep quantized timing")
                        Text("Turn this off for the timing you originally played.")
                    }
                }
                if overlaps > 0 {
                    Toggle(isOn: $converter.options.trimsSmallOverlaps) {
                        Text("Trim \(counted(overlaps, "small overlap"))")
                        Text("Singers in ACE Studio hold overlapping notes as one long note.")
                    }
                }
            }
        }
    }

    private var actions: some View {
        HStack {
            if converter.savedFile != nil {
                Label("Saved", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Button("Show in Finder") { converter.showInFinder() }
                    .buttonStyle(.link)
            }
            Spacer()
            Button("Open Another…") { converter.chooseSong() }
            Button("Save MIDI File…") { converter.save() }
                .keyboardShortcut(.defaultAction)
        }
        .padding()
    }
}

private struct TrackRow: View {
    let track: Track
    let noteCount: Int

    var body: some View {
        let reverb = (track.reverb / 127).formatted(.percent.precision(.fractionLength(0)))
        HStack {
            Text(track.name)
                .lineLimit(1)
            if track.isMuted {
                Image(systemName: "speaker.slash")
                    .foregroundStyle(.secondary)
                    .help("Muted in GarageBand")
                    .accessibilityLabel("Muted in GarageBand")
            }
            Spacer()
            Text(noteCount, format: .number)
                .trackColumn()
                .accessibilityLabel(counted(noteCount, "note"))
            Text(reverb)
                .trackColumn()
                .accessibilityLabel("Reverb \(reverb)")
        }
        .monospacedDigit()
        .accessibilityElement(children: .combine)
    }
}

private extension View {
    func trackColumn() -> some View {
        frame(width: 56, alignment: .trailing)
    }
}

private extension Song {
    /// Tempo, time signature and key, such as `120 BPM · 4/4 · C major`.
    var summary: String {
        let speeds = tempos.map(\.beatsPerMinute)
        let ends = Set([speeds.min(), speeds.max()]).compactMap { $0 }.sorted()
        let tempo = ends.map { $0.formatted(.number.precision(.fractionLength(0...2))) }.joined(separator: "–")
        let parts = ["\(tempo) BPM", "\(timeSignature.beats)/\(timeSignature.unit)", key?.name]
        return parts.compactMap { $0 }.joined(separator: " · ")
    }

    /// Where the MIDI file differs from what the user sees and hears in GarageBand.
    var notices: [String] {
        var notices: [String] = []
        if notesMovedToBar1 > 0 {
            notices.append("Moved to bar 1: \(counted(notesMovedToBar1, "note")) played just ahead of it. GarageBand shows such notes but doesn’t play them.")
        }
        if leftOut.audioTracks > 0 {
            notices.append("Not included: \(counted(leftOut.audioTracks, "audio track")). Audio recordings don’t contain notes.")
        }
        if leftOut.mutedRegions > 0 {
            notices.append("Not included: \(counted(leftOut.mutedRegions, "muted region")).")
        }
        if leftOut.liveLoops {
            notices.append("Not included: Live Loops cells. To convert those, record them to the timeline first.")
        }
        return notices
    }
}

private func counted(_ count: Int, _ noun: String) -> String {
    "\(count.formatted()) \(noun)\(count == 1 ? "" : "s")"
}
