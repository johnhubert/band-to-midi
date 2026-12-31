# How a GarageBand song stores its notes

Apple doesn't document this format. These notes cover what Band to MIDI relies on. They start from other people's research (see [Sources](#sources)) and were then checked against more than 150 songs from GarageBand 10 for Mac and GarageBand for iPhone and iPad, and by comparing converted songs with what GarageBand 10.4.15 shows and plays. Logic Pro saves its projects in the same format, with more in them.

All numbers are little-endian, and all offsets count from the start of the thing they describe. u16 and i16 mean 16-bit numbers without and with a sign. A tick is 1/960 of a quarter note.

## The package

A `.band` file is a folder that Finder shows as one file. A song that was sent from an iPhone or iPad can also arrive as a zip file of that folder that's still called `.band`.

| | GarageBand for Mac | GarageBand for iPhone and iPad |
|---|---|---|
| Song data | `Alternatives/000/ProjectData` | `projectData`, wrapped in a property list |
| Key | `SongKey` and `SongGenderKey` in `Alternatives/000/MetaData.plist` | The same as `com_apple_garageband_metadata_songKey` and `…_songGender` in `Output/metadata.plist` |

- Songs from a Mac have a `projectData` file too, but it's only a placeholder: the same empty song in every package. What tells them apart is `Resources/ProjectInformation.plist`, which only songs from a Mac have.
- On iPhone and iPad, `projectData` is a property list written by `NSKeyedArchiver`. The song data is the one block of data in its `$objects` that starts with the signature below.

## Records

The song data starts with a 24-byte header. Its first four bytes are always `23 47 C0 AB`, and the u32 at 0x10 is the size of everything after the header. Records follow back to back until the end. Each has a 36-byte header, then its contents:

| Offset | Type | Meaning |
|---|---|---|
| 0x00 | 4 letters | Type, written backwards: `gnoS` is a `Song` record |
| 0x06 | u16 | Kind |
| 0x0A | u32 | Index |
| 0x0E | u32 | Mixer channel, in mixer records |
| 0x12 | u32 | Row or slot number, in records that come as a numbered set |
| 0x1C | u64 | Size of the contents |

The first record is always a `Song`. Songs from before GarageBand 10 have the same signature but a different layout after it. Some Logic projects go on with older states of the project, kept for undo. Each of those starts with a `Song` record of its own, so reading stops at the second one.

These records matter for the notes:

| Type | Kind | Index | Contents |
|---|---|---|---|
| `Song` | | | Song settings |
| `EvSq` | 0x03 | 0 | Tempo |
| `EvSq` | 0x09 | 0 | Live Loops cells |
| `EvSq` | 0x19 | 0 | The Transposition track |
| `MSeq`, `EvSq` | 0x17 | 4 | The timeline: its events are the regions |
| `MSeq`, `EvSq` | 0x17 | others | A region's settings and events. Index 0 is the trash and 8 is automation |
| `Trak` | 0x17 | 4 | One row of the timeline each. Some are empty and have the row number 0x7FFFFFFF |
| `Envi` | 0x14 | | A track's link to the mixer. On a Mac it also has the instrument's name |
| `TxSq` | 0x20 | | A text, such as the name of a track |
| `AuCO`, `AuCU` | 0x0E | | Mixer channels, and their sends and effects |

## Song settings (`Song`)

| Offset | Type | Meaning |
|---|---|---|
| 0xBE | u8 | Beats per bar |
| 0xBF | u8 | The beat's note value as a power of two: 2 for quarter notes, 3 for eighths |
| 0x180 | u32 | Position of the end of the song |

## Event lists (`EvSq`)

An event list is made of 16-byte rows. An event is one row, plus all rows after it whose byte at 0x07 has the bit 0x80 set. The last event sits at position 0x3FFFFFFF and starts with 0xF1, or in a few files with 0.

The first byte says what an event is. For MIDI messages, its lower half is the channel. In songs from an iPhone or iPad, each finger can have a channel of its own.

| First byte | Event |
|---|---|
| 0x20 | Region with notes |
| 0x24 | Region with audio |
| 0x60 | Tempo |
| 0x70 | Transposition |
| 0x90 to 0x9F | Note |
| 0xB0 to 0xBF | Controller |
| 0xD0 to 0xDF | Pressure |
| 0xE0 to 0xEF | Pitch bend |

The u32 at 0x04 is the event's position in ticks. Bar 1 is at 34,560 for regions and at 38,400 for everything else. Inside a region, the same two numbers stand for the start of its contents: 34,560 for takes and 38,400 for everything else.

### Notes

| Offset | Type | Meaning |
|---|---|---|
| 0x04 | u32 | Position as GarageBand plays it, with quantize applied |
| 0x0B | u8 | Velocity |
| 0x0C | u8 | Pitch, 60 for GarageBand's C3 |
| 0x0F | bit 0x10 | The note is muted (known from Logic) |
| 0x14 | i16 | How far quantize moved the note: add it to the position to get the time it was recorded |
| 0x1C | u32 | Length |

### Controllers, pressure and pitch bend

A controller has its number at 0x0C and its value at 0x0B. Pressure has its value at 0x0C. A pitch bend has its upper seven bits at 0x0B and its lower seven at 0x0C, with 8192 for no bend. The full range is 48 semitones each way for bends made with a finger, which are the ones on other channels than the first.

### Tempo

The u32 at 0x10 is the tempo in beats per minute, times 10,000. It holds until the next tempo event. A tempo curve is stored as a step every 240 ticks.

### Transposition

The i8 at 0x15 is the transposition in semitones. It holds from exactly that position until the next one, so a note played slightly ahead still belongs to the one before. The first, at bar 1, is usually the distance of the song's key from C, and also counts for notes ahead of bar 1.

### Regions

| Offset | Type | Meaning |
|---|---|---|
| 0x0C | u32 | Flags |
| 0x14 | u16 | Track: the row number of its `Trak` record, plus 1 |
| 0x1C | u32 | The time that all passes of a looped region cover. 0 or 0x3FFFFFFF if the loop has no end of its own |
| 0x20 | u32 | Index of the `MSeq` and `EvSq` records with the region's contents. 0xFFFFFFFF if it has none, as in empty Live Loops cells |
| 0x34 | i8 | Added to the velocity of every note |
| 0x35 | i8 | Transposition in semitones |

| Flag | Meaning |
|---|---|
| 0x01 | Muted (known from Logic) |
| 0x10 | Doesn't play: a take that isn't the chosen one, or any region of a muted track |
| 0x200 | Loops |
| 0x400 | Notes end where the region ends. Set on every region with notes seen so far on a timeline |
| 0x1000 | The loop has an end of its own |

A take folder is a region whose events are regions: its takes.

## Region settings (`MSeq`)

The u16 at 0x10 is the length of the region's name, which starts at 0x12. The fields after it are at fixed distances from the next even offset:

| Offset | Type | Meaning |
|---|---|---|
| 0x04 | i32 | Left trim: how much of the contents was hidden by dragging the region's left edge |
| 0x3C | u32 | Length of the region, or of one pass if it loops |
| 0x48 | i16 | Time Quantize: 0 for off, −6 for 1/16 notes. [wavelength](https://github.com/austinginder/wavelength) has the full list |
| 0x56 | i8 | Quantize strength in percent, minus 100 |

A converter doesn't need the last two, because the notes' positions already include them.

## When a note sounds

- A note starts at the region's start, minus the left trim, plus its own position.
- Notes stop where the region ends, or where that pass of a loop ends.
- Notes in the hidden part of a trimmed region are silent, even if they last into the visible part.
- In a region that isn't trimmed, notes slightly ahead of its first beat sound at their true time, ahead of the region. The exception is bar 1: GarageBand shows notes ahead of it, but never plays them.
- A loop without an end of its own runs until the next region on its track, or the end of the song.
- If a pedal is still down when its region ends, its release is stored at the region's end or after it. Band to MIDI puts it at the region's end, and does the same for the modulation wheel. Bends and pressure that are held there usually have no release stored.
- A region's transposition isn't part of the stored pitches. The Transposition track and changes of key are: GarageBand rewrites the pitches for those, except on drum tracks.
- The rewritten pitches are those of a loop's first pass. A later pass that plays under another transposition differs by as many semitones.

## Tracks

`Trak`, with the row number in the record header:

| Offset | Type | Meaning |
|---|---|---|
| 0x03 | bit 0x01 | Muted |
| 0x04 | u32 | Index of the `TxSq` record with the track's name, or 0. In songs from an iPhone or iPad every track has one |
| 0x08 | u16 | Index of the track's `Envi` record |

`Envi`:

| Offset | Type | Meaning |
|---|---|---|
| 0x98 | bit 0x01 | Drums, which the Transposition track leaves alone |
| 0x9E | u16 | Length of the name that follows |
| 0xA0 | text | On a Mac, the instrument's name. On an iPhone or iPad only something like `Inst 1` |
| next even offset | u16 | The track's mixer channel, plus 1 |

The text of a `TxSq` record runs from the offset stored at 0x10 to the one stored at 0x14.

## Reverb

Each mixer channel has an `AuCO` record, and an `AuCU` record for each of its sends and effects. All of them have the channel's number in their record header.

`AuCO`:

| Offset | Type | Meaning |
|---|---|---|
| 0x04 | u16 | 0x40 for an audio track, 0x42 for an aux, 0x43 for an instrument, 0x44 for an output, 0x45 for a bus, 0x49 for a stereo input |
| 0x06 | u16 | Its number among the channels of that type, from 0 |
| 0x5E | i16 | Input of an aux |

`AuCU`:

| Offset | Type | Meaning |
|---|---|---|
| 0x04 | u16 | 0 for a send, 1 for an effect |
| 0x13 | bit 0x01 | Send: switched off |
| 0x14 | u16 | Send: destination |
| 0x18 | u32 | Send: level from 0 to 127, times 2^24 |
| 0x70 | bit 0x01 | Effect: switched off |
| 0x78 | text | Effect: name. `PtVerb` is PlatinumVerb, `Space D` is Space Designer |

GarageBand's reverb usually sits on a bus that all tracks share, or on an aux that the bus feeds. A track's Master Reverb slider is the level of its send to that bus. Two things are needed to find the bus:

- Send destinations count the outputs first, so the bus is the destination minus the number of outputs.
- Aux inputs count the stereo inputs first, so the bus is the input minus the number of stereo inputs.

Some instruments have a reverb of their own instead, as an effect on the track's channel. In `Reverb` and `PtVerb`, the level is the 22nd setting, in percent. The settings are 32-bit floating point numbers that start 8 bytes after the beginning of the text `GAMETSPP`.

## Sources

Only facts were taken from these projects and articles, no code.

- [LogicProFormatWriter](https://github.com/jonkubis/LogicProFormatWriter)
- [wavelength](https://github.com/austinginder/wavelength)
- [logic2ableton](https://github.com/Evilander/logic2ableton)
- [logicxkit](https://github.com/phierceweb/logicxkit)
- [Band2Midi](https://github.com/tomoutsuki/Band2Midi)
- [band2score](https://github.com/akirasunny/band2score)
- [bandgit](https://github.com/junnnnnw00/bandgit)
- [band2flp](https://github.com/veexctrl/band2flp)
- [Litti Garage Studio](https://github.com/LittiLuigi/Litti-Garage-Studio)
- [LYNX-SHARE](https://github.com/Ka1-S/LYNX-SHARE)
- [Echoes Pro Studio](https://github.com/bramble-apps/echoes-pro-studio)
- [loov/logicx](https://github.com/loov/logicx)
- [Wit](https://github.com/sep-lab/Wit)
- [progic](https://github.com/robenkleene/progic)
- [logic-format-kit](https://github.com/ALTARFRIFF/logic-format-kit)
- [logicx-analyzer](https://github.com/geoffmyers/logicx-analyzer)
- [daw2logic](https://github.com/audiohacking/daw2logic)
- [Inside Logic Pro's ProjectData](https://miyagawa.co/blog/logic-projectdata), an article
- [Yuezheng](https://github.com/AchouStudio/Yuezheng), for how ACE Studio reads MIDI files
