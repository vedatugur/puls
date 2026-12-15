import Foundation

/// The two tracks the built-in show plays: drums and bass for one deck, pad and motif for the
/// other. They are written in code so the show needs no music files, and they share one
/// tempo, key and length so the decks can be mixed freely.
enum ShowStems {
    static let bpm = 124.0
    static let bars = 64

    /// The harmony, two bars a chord. 0 A minor, 1 F, 2 C, 3 G, 4 E minor.
    /// Bars 1-32 and 49-64 go Am F C G; the middle section turns it around to F G Am Em.
    static func chord(bar: Int) -> Int {
        if bar >= 32 && bar < 48 { return [1, 3, 0, 4][((bar - 32) / 2) % 4] }
        return [0, 1, 2, 3][((bar % 32) / 2) % 4]
    }
    static let bassRoot = [33, 29, 36, 31, 28]
    static let pad: [[Int]] = [[45, 52, 57, 60, 64], [41, 53, 57, 60, 64], [48, 52, 55, 60, 64], [43, 50, 55, 59, 62], [40, 52, 55, 59, 64]]
    /// The notes the synth's arpeggiator holds over each chord.
    static let arp: [[Int]] = [[57, 60, 64], [57, 60, 65], [55, 60, 64], [55, 59, 62], [55, 59, 64]]
    /// A two-bar phrase per chord, on a 3-3-2 rhythm.
    static let motif: [[[Int]]] = [
        [[76, 72, 69, 76, 72, 71], [76, 72, 69, 74, 72, 69]],
        [[77, 72, 69, 77, 72, 69], [76, 72, 69, 76, 74, 72]],
        [[79, 76, 72, 79, 76, 74], [79, 76, 72, 76, 74, 72]],
        [[74, 71, 67, 74, 71, 69], [74, 71, 67, 71, 74, 76]],
        [[76, 71, 67, 76, 71, 69], [76, 71, 67, 71, 74, 76]],
    ]
    static let motifSteps = [0, 3, 6, 8, 11, 14]

    /// How the drums are dressed in each part of the piece.
    private enum Dress { case full, sparse, lifted }
    private static func dress(bar: Int) -> Dress {
        if bar >= 32 && bar < 44 { return .sparse }
        if bar >= 48 { return .lifted }
        return .full
    }

    static func hz(_ midi: Int) -> Float { 440 * powf(2, Float(midi - 69) / 12) }

    private static func add(_ t: TrackBuffer, _ start: Double, _ seconds: Double, _ body: (Float) -> (Float, Float)) {
        let s = Int(start)
        let n = min(Int(seconds * t.sampleRate), t.frames - s)
        guard s >= 0, n > 0 else { return }
        let sr = Float(t.sampleRate)
        for i in 0..<n {
            let (a, b) = body(Float(i) / sr)
            t.l[s + i] += a
            t.r[s + i] += b
        }
    }

    // MARK: Drums and bass

    static func drums(sampleRate sr: Double) -> TrackBuffer {
        let beat = sr * 60 / bpm
        let frames = Int(beat * 4 * Double(bars))
        let t = TrackBuffer(frames: frames, sampleRate: sr)
        let fsr = Float(sr)
        var noise = Noise()
        noise.s = 0xA341_316C
        let sixteenth = beat / 4

        for bar in 0..<bars {
            let root = hz(bassRoot[chord(bar: bar)])
            for b in 0..<4 {
                let pos = Double(bar * 4 + b) * beat

                // Kick: a sine that falls fast in pitch, with a click on top.
                var kph: Float = 0
                add(t, pos, 0.42) { time in
                    let f = 47 + 190 * expf(-time * 60) + 35 * expf(-time * 14)
                    kph += f / fsr
                    let amp = min(1, time / 0.003) * expf(-max(0, time - 0.07) * 10)
                    let v = fastTanh(sinf(2 * .pi * kph) * 1.9 * amp) * 0.62 + noise.next() * expf(-time * 900) * 0.1
                    return (v, v)
                }

                let look = dress(bar: bar)
                if look == .sparse {
                    // The middle section: one long bass note on the off-beat, an octave up every other beat.
                    let f = b % 2 == 1 ? root * 2 : root
                    var p: Float = 0, lp1: Float = 0, lp2: Float = 0
                    let len = Float(sixteenth * 2 / sr) * 0.9
                    add(t, pos + 2 * sixteenth, Double(len)) { time in
                        p += f / fsr; if p >= 1 { p -= 1 }
                        let x = (2 * p - 1) * 0.5 + sinf(2 * .pi * p) * 0.75
                        let c = 1 - expf(-2 * .pi * (120 + 380 * expf(-time * 14)) / fsr)
                        lp1 += (x - lp1) * c
                        lp2 += (lp1 - lp2) * c
                        let env = min(1, time / 0.005) * min(1, max(0, (len - time) / 0.02))
                        let v = lp2 * env * 0.55
                        return (v, v)
                    }
                } else {
                    // Rolling bass on the three sixteenths after each kick.
                    for s in 1...3 {
                        let f = s == 3 && b % 2 == 1 ? root * 2 : root
                        var p: Float = 0, lp1: Float = 0, lp2: Float = 0
                        let len = Float(sixteenth / sr) * 0.92
                        add(t, pos + Double(s) * sixteenth, Double(len)) { time in
                            p += f / fsr; if p >= 1 { p -= 1 }
                            let x = (2 * p - 1) * 0.55 + sinf(2 * .pi * p) * 0.7
                            let c = 1 - expf(-2 * .pi * (110 + 520 * expf(-time * 28)) / fsr)
                            lp1 += (x - lp1) * c
                            lp2 += (lp1 - lp2) * c
                            let env = min(1, time / 0.004) * min(1, max(0, (len - time) / 0.012))
                            let v = lp2 * env * 0.5
                            return (v, v)
                        }
                    }
                }

                // Hats: closed on the sixteenths, open on the off-beat.
                for s in 0..<4 {
                    var h1: Float = 0, h2: Float = 0
                    let open = s == 2
                    let gain: Float = open ? 0.05 : (s == 0 ? 0.02 : 0.036)
                    let decay: Float = open ? 20 : 110
                    add(t, pos + Double(s) * sixteenth, open ? 0.2 : 0.05) { time in
                        let x = noise.next()
                        let y = x - h1; h1 = x
                        let z = y - h2; h2 = y
                        let v = z * expf(-time * decay) * gain
                        return open ? (v * 0.8, v) : (v, v * 0.8)
                    }
                }

                // Clap on two and four; the middle section leaves it out.
                if (b == 1 || b == 3) && look != .sparse {
                    var hp = SVF(), lp = SVF()
                    hp.set(900, q: 0.8, sr: fsr); lp.set(3600, q: 0.8, sr: fsr)
                    add(t, pos, 0.22) { time in
                        var env = expf(-time * 24) * 0.55
                        for k in 0..<3 {
                            let d = time - Float(k) * 0.011
                            if d >= 0 { env += expf(-d * 320) }
                        }
                        let v = lp.lowpass(hp.highpass(noise.next())) * env * 0.15
                        return (v, v * 0.9)
                    }
                }

                // A rim click that answers the clap.
                let rimStep = b == 0 ? 3 : (b == 2 ? 1 : -1)
                if rimStep >= 0 {
                    var rp: Float = 0
                    let left = b == 0
                    add(t, pos + Double(rimStep) * sixteenth, 0.05) { time in
                        rp += 1750 / fsr
                        let v = (sinf(2 * .pi * rp) * 0.6 + noise.next() * 0.3) * expf(-time * 150) * 0.07
                        return left ? (v, v * 0.4) : (v * 0.4, v)
                    }
                }
            }

            // A shaker through the middle section, a ride through the last one.
            if dress(bar: bar) != .full {
                let lifted = dress(bar: bar) == .lifted
                for k in 0..<(lifted ? 8 : 16) {
                    var h: Float = 0, rp1: Float = 0, rp2: Float = 0
                    let start = Double(bar * 4) * beat + Double(k) * (lifted ? sixteenth * 2 : sixteenth)
                    let accent: Float = k % 2 == 0 ? 1 : 0.6
                    add(t, start, lifted ? 0.28 : 0.04) { time in
                        if lifted {
                            rp1 += 5130 / fsr; rp2 += 7460 / fsr
                            let x = noise.next(); let y = x - h; h = x
                            let v = (sinf(2 * .pi * rp1) * sinf(2 * .pi * rp2) * 0.6 + y * 0.25) * expf(-time * 10) * 0.045 * accent
                            return (v * 0.5, v)
                        }
                        let x = noise.next(); let y = x - h; h = x
                        let v = y * min(1, time / 0.006) * expf(-time * 70) * 0.03 * accent
                        return (v, v * 0.5)
                    }
                }
            }

            // A short snare roll at the end of each eight-bar phrase (the two drum rolls are played live instead).
            if bar % 8 == 7 && bar != 23 && bar != 47 {
                for k in 0..<8 {
                    var hp = SVF()
                    hp.set(700, q: 0.7, sr: fsr)
                    var sp: Float = 0
                    let gain = 0.05 + Float(k) * 0.016
                    add(t, Double(bar * 4 + 2) * beat + Double(k) * sixteenth, 0.09) { time in
                        sp += 190 / fsr
                        let v = (hp.highpass(noise.next()) * 0.7 + sinf(2 * .pi * sp) * 0.5) * expf(-time * 45) * gain
                        return (v, v)
                    }
                }
            }
        }
        for i in 0..<frames {
            t.l[i] = fastTanh(t.l[i] * 1.15) * 0.92
            t.r[i] = fastTanh(t.r[i] * 1.15) * 0.92
        }
        return t
    }

    // MARK: Pad and motif

    static func melody(sampleRate sr: Double) -> TrackBuffer {
        let beat = sr * 60 / bpm
        let frames = Int(beat * 4 * Double(bars))
        let t = TrackBuffer(frames: frames, sampleRate: sr)
        let fsr = Float(sr)
        var noise = Noise()
        noise.s = 0x51ED_270B
        let sixteenth = beat / 4
        let beatSeconds = Float(beat / sr)

        // Pad: detuned saws through a slow filter, ducking on every beat so it breathes with the kick.
        for seg in 0..<(bars / 2) {
            let notes = pad[chord(bar: seg * 2)]
            let hold = Float(8 * beat / sr)
            var phases = [Float](repeating: 0, count: notes.count * 4)
            for i in phases.indices { phases[i] = noise.next() * 0.5 + 0.5 }
            let freqs = notes.map { hz($0) }
            var fl = SVF(), fr = SVF()
            var counter = 0
            add(t, Double(seg * 8) * beat, Double(hold) + 0.7) { time in
                let env = min(1, time / 0.45) * (time > hold ? max(0, 1 - (time - hold) / 0.7) : 1)
                var l: Float = 0, r: Float = 0
                for i in 0..<notes.count {
                    let f = freqs[i] / fsr
                    let w: Float = i == 0 ? 0.8 : 1
                    let base = i * 4
                    phases[base] += f * 0.9965; if phases[base] >= 1 { phases[base] -= 1 }
                    phases[base + 1] += f * 1.0022; if phases[base + 1] >= 1 { phases[base + 1] -= 1 }
                    phases[base + 2] += f * 1.0035; if phases[base + 2] >= 1 { phases[base + 2] -= 1 }
                    phases[base + 3] += f * 0.9978; if phases[base + 3] >= 1 { phases[base + 3] -= 1 }
                    l += (phases[base] + phases[base + 1] - 1) * 2 * w
                    r += (phases[base + 2] + phases[base + 3] - 1) * 2 * w
                }
                if counter % 32 == 0 {
                    let fc = 900 + 420 * sinf(time * 0.7 + Float(seg) * 1.3)
                    fl.set(fc, q: 0.9, sr: fsr); fr.set(fc * 1.06, q: 0.9, sr: fsr)
                }
                counter += 1
                let sinceBeat = time.truncatingRemainder(dividingBy: beatSeconds)
                let pump = 1 - 0.55 * expf(-sinceBeat * 7)
                let g = env * pump * 0.07
                return (fl.lowpass(l) * g, fr.lowpass(r) * g)
            }
        }

        // Motif: a pluck with dotted-eighth echoes that bounce from side to side.
        for bar in 0..<bars {
            let phrase = motif[chord(bar: bar)][bar % 2]
            for (k, step) in motifSteps.enumerated() {
                // Under the second lead the motif thins to one note a bar, so the two do not crowd each other.
                if bar >= 40 && bar < 44 && k != 0 { continue }
                let f = hz(phrase[k])
                let start = Double(bar * 16 + step) * sixteenth
                for echo in 0..<4 {
                    var p: Float = 0, lp1: Float = 0, lp2: Float = 0
                    let gain = 0.3 * powf(0.48, Float(echo))
                    let bright: Float = echo == 0 ? 1 : 0.55
                    let panL: Float = echo == 0 ? 0.75 : (echo % 2 == 1 ? 1 : 0.3)
                    let panR: Float = echo == 0 ? 0.75 : (echo % 2 == 1 ? 0.3 : 1)
                    add(t, start + Double(echo) * 3 * sixteenth, 0.5) { time in
                        p += f / fsr; if p >= 1 { p -= 1 }
                        let x = (2 * p - 1) + (p < 0.5 ? 0.4 : -0.4)
                        let c = 1 - expf(-2 * .pi * (500 + 5200 * expf(-time * 16) * bright) / fsr)
                        lp1 += (x - lp1) * c
                        lp2 += (lp1 - lp2) * c
                        let v = lp2 * min(1, time / 0.002) * expf(-time * 7) * gain
                        return (v * panL, v * panR)
                    }
                }
            }
        }
        // The last section adds a high sixteenth-note shimmer over the chords.
        for bar in 48..<bars {
            let tones = arp[chord(bar: bar)]
            let order = [0, 1, 2, 1]
            for step in 0..<16 {
                let f = hz(tones[order[step % 4]] + 24 + (step % 8 >= 4 ? 12 : 0))
                var p: Float = 0, lp: Float = 0
                let left = step % 2 == 0
                add(t, Double(bar * 16 + step) * sixteenth, 0.14) { time in
                    p += f / fsr; if p >= 1 { p -= 1 }
                    lp += ((2 * p - 1) - lp) * 0.55
                    let v = lp * min(1, time / 0.002) * expf(-time * 24) * 0.055
                    return left ? (v, v * 0.35) : (v * 0.35, v)
                }
            }
        }
        return t
    }
}
