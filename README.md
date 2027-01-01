# Band to MIDI

A small Mac app that turns a GarageBand song (`.band`) into a MIDI file (`.mid`). It was made for taking notes from GarageBand to [ACE Studio](https://acestudio.ai), but the file works in any app that opens MIDI files.

It's free and open source. Songs are converted on your Mac and never leave it.

## Install

You need a Mac with macOS 13 or later, with Apple silicon or an Intel processor. It works without GarageBand.

1. Download the `Band-to-MIDI` zip from the [latest release](https://github.com/johnhubert/band-to-midi/releases/latest) and unzip it. You can also [build it yourself](#build).
2. Move **Band to MIDI** to your Applications folder and open it.
3. The first time, macOS blocks the app, because it isn't signed with a paid Apple developer account. Go to **System Settings > Privacy & Security**, scroll down and click **Open Anyway**. You only do this once.

## Convert a song

1. Drop a `.band` file on the window, or click **Choose Song…**.
2. Click **Save MIDI File…**.

Two switches show up when they make a difference to the song. Both start switched on.

| Switch | On | Off |
|---|---|---|
| Keep quantized timing | Notes are where GarageBand plays them, with each region's Time Quantize applied. | Notes are where they were recorded. |
| Trim small overlaps | A note that runs into the next one by a 16th note or less, and by no more than half its own length, ends where the next one starts. | Notes keep their full length, unless the same pitch starts again. |

## What the MIDI file has

- Every note with its pitch, start, length and velocity. Loops, chosen takes and transpositions are worked in, so the notes match what you hear in GarageBand. If a track has the same note twice at the same time, the file has it once.
- Pitch bends, modulation, the sustain pedal and other controller movements. If a song from an iPhone or iPad bends each finger on its own, the file follows the newest note, and tracks with chords have no bends.
- The tempo and its changes, the time signature and the key.
- Track names.
- The reverb level of each track, as MIDI controller 91. The app also shows it as a percentage.

It doesn't have audio recordings, muted regions, instruments, volume, pan, automation or other effects. Live Loops cells are left out too, but you can record them to the timeline in GarageBand first. The app tells you when a song has audio tracks, muted regions or Live Loops notes that it leaves out.

Good to know:

- A note played slightly ahead of bar 1 moves to bar 1. GarageBand shows such notes, but never plays them.
- Muted tracks are included, with "(muted)" after their name.
- Times are rounded to 480 steps per quarter note, the grid that ACE Studio works on. At 120 BPM that's half a millisecond at most.

## Tips for ACE Studio

- Put the playhead on bar 1, then choose **File > Import > MIDI files**. If ACE Studio asks whether to apply the tempo and time signature, say yes.
- Its singers sing one note at a time. To split chords, hold Option while you drag the MIDI file in: notes that overlap go to separate tracks.
- Set the reverb by hand, for example with ACE Studio's Little Reverb effect, and use the percentages in Band to MIDI as a guide.
- ACE Studio names octaves one higher than GarageBand, so GarageBand's C3 is C4 there. The pitch is the same.

## Build

You need Xcode 15 or later. Its Command Line Tools are enough if you don't run the tests (`xcode-select --install`).

```bash
git clone https://github.com/johnhubert/band-to-midi.git
cd band-to-midi
./scripts/build-app.sh
```

This makes two things in `dist`:

- `Band to MIDI.app`, for both Apple silicon and Intel. On the Mac that built it, it opens without the Privacy & Security step.
- A zip with the same app, ready to pass on. It's named after the version, such as `Band-to-MIDI-1.0.1.zip`.

To run the tests:

```bash
swift test
```

For a new version, change `CFBundleShortVersionString` in `Resources/Info.plist` and build again.

## The code

| Folder | What's in it |
|---|---|
| `Sources/BandKit` | Reads songs and writes MIDI files. It has no dependencies. |
| `Sources/BandToMIDI` | The app: one window, made with SwiftUI. |
| `Tests/BandKitTests` | The tests. They build their own songs, so they need no real ones. |
| `docs/FORMAT.md` | [How a `.band` file stores its notes](docs/FORMAT.md). |

## Credits

Apple doesn't document the `.band` format. This app builds on what other people found out about it, above all in [LogicProFormatWriter](https://github.com/jonkubis/LogicProFormatWriter), [wavelength](https://github.com/austinginder/wavelength), [logic2ableton](https://github.com/Evilander/logic2ableton), [Band2Midi](https://github.com/tomoutsuki/Band2Midi) and [Inside Logic Pro's ProjectData](https://miyagawa.co/blog/logic-projectdata). The [format notes](docs/FORMAT.md#sources) list all of them. Only facts were used, no code.

## License

Copyright 2026 The Band to MIDI Authors. Licensed under the [Apache License 2.0](LICENSE): anyone may use, change and share the app and its code, for free.

GarageBand and Logic Pro are trademarks of Apple Inc. This project has no connection to Apple or to the makers of ACE Studio.
