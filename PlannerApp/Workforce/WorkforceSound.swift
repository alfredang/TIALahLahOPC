import Foundation

// The sound of a video an agent makes (spec section 58): the words of each scene, said by the device's own voice, over
// music the app makes itself. Pure, and the same notes and levels as LahLah OPC for Windows and Mac: the Mac app gets the
// voice from the system and encodes what is mixed here. Nothing is loaded: the music is worked out sample by sample.

enum WFSound {
    static let rate = 48_000.0
    static let voiceMax = 400
    /// A computer's voice says about this many words in a second.
    static let wordsASecond = 2.3
    /// A scene's words start this long after the scene does, and the next ones wait this long after them.
    static let voiceLead = 0.3, voiceGap = 0.15
    static let notSaid = "This computer could not say the words, so the video has music only."
    static let notSaidSilent = "This computer could not say the words, so the video has no sound."
    static let noSound = "This computer cannot put sound in a video, so it has none."

    enum Music: String, CaseIterable, Sendable { case calm, upbeat, none }

    private static func isEastAsian(_ scalar: Unicode.Scalar) -> Bool {
        (0x3040...0x30FF).contains(scalar.value) || (0x3400...0x9FFF).contains(scalar.value) || (0xAC00...0xD7AF).contains(scalar.value)
    }

    /// Words, with a character of Chinese, Japanese or Korean counted as half a word.
    static func wordCount(_ text: String) -> Double {
        let wide = text.unicodeScalars.filter(isEastAsian).count
        let rest = String(String.UnicodeScalarView(text.unicodeScalars.map { isEastAsian($0) ? " " : $0 }))
        return Double(rest.split(whereSeparator: \.isWhitespace).count) + Double(wide) / 2
    }

    /// How long a scene must be for its words: the time to say them, and a breath before and after.
    static func voiceSeconds(_ text: String) -> Double {
        ((wordCount(text) / wordsASecond + 2 * voiceLead) * 10 - 1e-9).rounded(.up) / 10
    }

    struct Wav: Equatable { var rate: Double; var samples: [Float] }
    struct Problem: LocalizedError { var text: String; var errorDescription: String? { text } }

    /// A WAV file as one channel of samples from -1 to 1. 16-bit and 32-bit float files are read; anything else is refused.
    static func readWav(_ data: Data) throws -> Wav {
        let bytes = [UInt8](data)
        func tag(_ i: Int) -> String { String(decoding: bytes[i..<i + 4], as: UTF8.self) }
        func u16(_ i: Int) -> Int { Int(bytes[i]) | Int(bytes[i + 1]) << 8 }
        func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }
        guard bytes.count >= 44, tag(0) == "RIFF", tag(8) == "WAVE" else { throw Problem(text: "Not a WAV file.") }
        var format = 0, channels = 0, rate = 0, bits = 0, at = 12
        while at + 8 <= bytes.count {
            let name = tag(at), size = u32(at + 4), from = at + 8
            if name == "fmt ", from + 16 <= bytes.count {
                (format, channels, rate, bits) = (u16(from), u16(from + 2), u32(from + 4), u16(from + 14))
                // An extensible file names its real format further on.
                if format == 0xFFFE, size >= 26, from + 26 <= bytes.count { format = u16(from + 24) }
            } else if name == "data" {
                guard channels > 0, rate > 0, (format == 1 && bits == 16) || (format == 3 && bits == 32) else { throw Problem(text: "This kind of WAV file is not read.") }
                // A file written as it was made can give a length of 0 or one past its end: what is there is read.
                let step = bits / 8 * channels, length = min(size == 0 ? bytes.count : size, bytes.count - from) / step
                var samples = [Float](repeating: 0, count: length)
                for i in 0..<length {
                    var sum: Float = 0
                    for c in 0..<channels {
                        let p = from + i * step + c * (bits / 8)
                        sum += bits == 16 ? Float(Int16(truncatingIfNeeded: u16(p))) / 32_768 : Float(bitPattern: UInt32(u32(p)))
                    }
                    samples[i] = sum / Float(channels)
                }
                return Wav(rate: Double(rate), samples: samples)
            }
            at = from + size + size % 2
        }
        throw Problem(text: "The WAV file has no sound in it.")
    }

    /// The same sound at another number of samples a second.
    static func toRate(_ samples: [Float], from: Double, to: Double = rate) -> [Float] {
        guard from != to, from > 0 else { return samples }
        let count = Int((Double(samples.count) * to / from).rounded()), step = from / to
        return (0..<count).map { i in
            let x = Double(i) * step, k = Int(x)
            let a = k < samples.count ? samples[k] : 0, b = k + 1 < samples.count ? samples[k + 1] : a
            return a + (b - a) * Float(x - Double(k))
        }
    }

    /// Silence taken off both ends, and the loudest sample brought to 0.9.
    static func trimmed(_ samples: [Float]) -> [Float] {
        var from = 0, to = samples.count
        while from < to, abs(samples[from]) < 0.004 { from += 1 }
        while to > from, abs(samples[to - 1]) < 0.004 { to -= 1 }
        let out = Array(samples[from..<to]), peak = out.reduce(Float(0)) { max($0, abs($1)) }
        return peak > 0 ? out.map { $0 * 0.9 / peak } : out
    }

    private static func hz(_ note: Int) -> Double { 440 * pow(2, Double(note - 69) / 12) }
    // Four chords that go round, as notes of the keyboard (60 is middle C).
    private static func tune(_ kind: Music) -> (beat: Double, chords: [[Int]], kick: Bool) {
        kind == .upbeat ? (60.0 / 112, [[48, 52, 55], [43, 47, 50], [45, 48, 52], [41, 45, 48]], true)
            : (60.0 / 72, [[48, 52, 55, 59], [45, 48, 52, 55], [41, 45, 48, 52], [43, 47, 50, 52]], false)
    }

    /// Music of `seconds`: a soft chord for every four beats, a plucked note on every half beat, and a drum on the beat when it is upbeat.
    static func music(_ kind: Music, seconds: Double) -> [Float] {
        var out = [Float](repeating: 0, count: Int((seconds * rate).rounded()))
        guard kind != .none else { return out }
        let (beat, chords, kick) = tune(kind), bar = beat * 4, tau = 2 * Double.pi
        let tones = chords.map { $0.map(hz) }
        for i in out.indices {
            let t = Double(i) / rate, n = Int(t / bar), inBar = t - Double(n) * bar, chord = chords[n % chords.count], notes = tones[n % chords.count]
            // A chord swells in, and its end runs under the start of the next one.
            let swell = min(1, inBar / 0.5) * min(1, (bar - inBar) / 0.5)
            var pad = 0.0
            for f in notes { pad += sin(tau * f * t) + 0.3 * sin(tau * 2 * f * t) }
            let half = beat / 2, k = Int(inBar / half), since = inBar - Double(k) * half, f = hz(chord[k % chord.count] + 12)
            let pluck = exp(-since * (kick ? 9 : 5)) * (sin(tau * f * t) + 0.4 * sin(tau * 2 * f * t))
            let hit = inBar.truncatingRemainder(dividingBy: beat)
            let drum = kick ? exp(-hit * 18) * sin(tau * (45 * hit + (75.0 / 22) * (1 - exp(-hit * 22)))) : 0
            out[i] = Float(pad / Double(chord.count) * 0.5 * swell + pluck * 0.32 + drum * 0.7)
        }
        return out
    }

    struct Voice: Sendable {
        /// The scene's place in the film.
        var scene: Int
        var samples: [Float]
    }

    /// Where each scene's words start: a breath after the scene does, and never before the words of the scene before are done.
    static func voiceStarts(_ seconds: [Double], _ voices: [Voice]) -> [Double] {
        var starts: [Double] = [], at = 0.0
        for x in seconds { starts.append(at); at += x }
        var free = 0.0
        return voices.map { v in
            let begin = max((v.scene < starts.count ? starts[v.scene] : 0) + voiceLead, free)
            free = begin + Double(v.samples.count) / rate + voiceGap
            return begin
        }
    }

    /// The film's sound: the music, quieter while somebody speaks, and the words over it. It fades in, and out at the end.
    static func mix(_ seconds: [Double], _ kind: Music, _ voices: [Voice]) -> [Float] {
        let total = Int((seconds.reduce(0, +) * rate).rounded())
        var out = music(kind, seconds: Double(total) / rate)
        var speaking = [Bool](repeating: false, count: total), said = [Float](repeating: 0, count: total)
        let starts = voiceStarts(seconds, voices), edge = Int((0.25 * rate).rounded())
        for (n, v) in voices.enumerated() {
            let from = Int((starts[n] * rate).rounded())
            var i = 0
            while i < v.samples.count, from + i < total { said[from + i] = v.samples[i]; i += 1 }
            let lower = max(0, from - edge), upper = min(total, from + v.samples.count + edge)
            if lower < upper { for i in lower..<upper { speaking[i] = true } }
        }
        var level = 1.0
        let down = 0.3, ease = 1 / (0.12 * rate), fadeIn = (0.4 * rate).rounded(), fadeOut = (min(1, Double(total) / rate / 2) * rate).rounded()
        for i in 0..<total {
            level += ((speaking[i] ? down : 1) - level) * ease
            let ends = min(1, Double(total - i) / fadeOut), x = Double(out[i]) * 0.3 * level * min(1, Double(i) / fadeIn) + Double(said[i])
            out[i] = Float(tanh(x) * ends)
        }
        return out
    }

    /// One channel as 16-bit samples for two, left and right the same.
    static func pcm16(_ mono: [Float]) -> [Int16] {
        var out = [Int16](repeating: 0, count: mono.count * 2)
        for (i, x) in mono.enumerated() {
            let v = Int16(max(-32_768, min(32_767, (Double(x) * 32_767).rounded())))
            out[2 * i] = v
            out[2 * i + 1] = v
        }
        return out
    }
}
