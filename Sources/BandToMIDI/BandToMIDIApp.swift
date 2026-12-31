import SwiftUI

@main
struct BandToMIDIApp: App {
    @StateObject private var converter = Converter()

    var body: some Scene {
        Window("Band to MIDI", id: "main") {
            ContentView()
                .environmentObject(converter)
                .onOpenURL { converter.open($0) }
        }
        .defaultSize(width: 460, height: 480)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open…") { converter.chooseSong() }
                    .keyboardShortcut("o")
            }
            CommandGroup(after: .saveItem) {
                Button("Save MIDI File…") { converter.save() }
                    .keyboardShortcut("s")
                    .disabled(converter.song == nil || converter.isOpening)
            }
            CommandGroup(replacing: .help) {}
        }
    }
}
