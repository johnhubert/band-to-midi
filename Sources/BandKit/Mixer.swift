/// Works out how much reverb each mixer channel gets.
///
/// Most reverbs in GarageBand sit on a shared bus, and each track has sends that feed it at a certain
/// level. Some instruments have a reverb of their own instead.
struct Mixer {
    private enum Strip {
        static let aux = 0x42
        static let output = 0x44
        static let bus = 0x45
        static let stereoInput = 0x49
    }

    /// The reverb level of each channel, from 0 to 127.
    let reverb: [Int: Double]

    init(_ records: [Record]) {
        var strips: [Int: Bytes] = [:]
        var reverbs: [Int: Double] = [:]
        var sends: [(channel: Int, destination: Int, level: Double)] = []

        // Sends and effects that are switched off stay in the file.
        for record in records {
            let body = record.body
            switch (record.type, body.u16(4)) {
            case ("AuCO", _):
                strips[record.channel] = body
            case ("AuCU", 0) where body[0x13] & 1 == 0:
                sends.append((record.channel, body.u16(0x14), Double(body.u32(0x18)) / Double(1 << 24)))
            case ("AuCU", 1) where body[0x70] & 1 == 0 && Self.isReverb(body.text(0x78, 12)):
                reverbs[record.channel] = Self.wetLevel(of: body)
            default:
                break
            }
        }

        // Send destinations count the outputs before the buses, and aux inputs count the stereo inputs.
        let outputs = strips.values.filter { $0.u16(4) == Strip.output }.count
        let inputs = strips.values.filter { $0.u16(4) == Strip.stereoInput }.count
        let reverbBuses = Set(reverbs.keys.compactMap { channel -> Int? in
            guard let strip = strips[channel] else { return nil }
            switch strip.u16(4) {
            case Strip.bus: return strip.u16(6)
            case Strip.aux: return strip.u16(0x5E) - inputs
            default: return nil
            }
        })
        for send in sends where reverbBuses.contains(send.destination - outputs) {
            reverbs[send.channel] = max(reverbs[send.channel] ?? 0, send.level)
        }
        reverb = reverbs
    }

    /// GarageBand shortens some effect names. "PtVerb" is PlatinumVerb, and "Space D" is Space Designer.
    private static func isReverb(_ effect: String) -> Bool {
        effect.lowercased().hasSuffix("verb") || effect == "Space D"
    }

    /// The reverbs that instruments have of their own keep the level as a percentage, in their 22nd setting.
    private static func wetLevel(of effect: Bytes) -> Double {
        guard ["Reverb", "PtVerb"].contains(effect.text(0x78, 12)),
              let settings = effect.offset(of: "GAMETSPP") else { return 0 }
        let percentage = Float(bitPattern: UInt32(effect.u32(settings + 8 + 21 * 4)))
        return (0...100).contains(percentage) ? Double(percentage) * 1.27 : 0
    }
}
