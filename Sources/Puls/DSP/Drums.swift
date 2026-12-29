import Foundation
import Accelerate
import os

/// The sixteen built-in drum sounds, written in code and rendered once into memory.
enum DrumKit {
    static let names = ["KICK", "KICK 2", "BASS", "SUB", "SNARE", "CLAP", "SNARE 2", "PERC",
                        "TOM 1", "TOM 2", "RIM", "SHAKER", "CRASH", "RIDE", "OPEN HAT", "HAT"]
    /// The words a script uses for each pad.
    static let aliases: [String: Int] = [
        "kick": 0, "bd": 0, "kick2": 1, "bass": 2, "sub": 3, "snare": 4, "sn": 4, "sd": 4, "clap": 5, "cp": 5,
        "snare2": 6, "perc": 7, "tom1": 8, "tom": 8, "tom2": 9, "rim": 10, "shaker": 11, "shkr": 11,
        "crash": 12, "ride": 13, "oh": 14, "openhat": 14, "hat": 15, "hh": 15, "ch": 15,
    ]
    /// 0 low drums, 1 snares and claps, 2 toms and small percussion, 3 cymbals.
    static func family(_ pad: Int) -> Int { pad / 4 }

    /// The characters every sound comes in. A kit is a choice of one for each pad.
    /// "Hand" is the hand drums: on the six middle pads it is another instrument altogether (see `hand`),
    /// on the others a softer, drier version of the plain sound.
    static let variants = ["Classic", "Deep", "Bright", "Hard", "Short", "Metallic", "Hand"]
    /// What the middle pads become with the Hand character: SNARE 2 a frame drum, PERC a darbuka's high
    /// "tek", TOM 1 its low "doum", TOM 2 an open tone on a hand drum, RIM the dry slap "ka", SHAKER a jingle.
    /// SNARE, outside the six, becomes a soft bendir stroke.
    static let handPads = 6...11
    private static let handSeconds: [Double] = [0.55, 0.24, 0.5, 0.6, 0.09, 0.13]
    /// The names these went by while the app was in Turkish: files written then still say them.
    static let oldNames = ["klasik": "classic", "derin": "deep", "parlak": "bright", "sert": "hard", "kısa": "short", "kisa": "short", "metalik": "metallic"]
    /// A kit's or a character's name as a file may write it, in any letter case and in either language.
    static func plain(_ name: String) -> String { let n = name.lowercased(); return oldNames[n] ?? n }

    /// How a character bends a sound: pitch, how long it rings, how hard it is driven, how much
    /// noise it carries, how bright it is, and how much metallic ring is mixed in.
    private struct Tweak {
        var pitch: Float = 1, decay: Float = 1, drive: Float = 1, noise: Float = 1, bright: Float = 1, metal: Float = 0
    }

    private static let tweaks: [Tweak] = [
        Tweak(),
        Tweak(pitch: 0.82, decay: 1.45, drive: 1, noise: 0.8, bright: 0.72),
        Tweak(pitch: 1.18, decay: 0.9, drive: 1, noise: 1.25, bright: 1.5),
        Tweak(pitch: 1, decay: 0.85, drive: 2.2, noise: 1.7, bright: 1.15),
        Tweak(pitch: 1.05, decay: 0.5, drive: 1.1, noise: 1, bright: 1.1),
        Tweak(pitch: 1, decay: 1.1, drive: 1.2, noise: 0.7, bright: 1.2, metal: 0.8),
        Tweak(pitch: 0.94, decay: 0.8, drive: 1, noise: 0.85, bright: 0.85),
    ]

    /// Ready-made kits: a name and the character of each of the sixteen pads.
    static let kits: [(name: String, hint: String, pads: [Int])] = [
        ("Classic", "Balanced, fits anything", [Int](repeating: 0, count: 16)),
        ("Deep", "Low and long: deep house", [1, 1, 1, 1, 1, 0, 1, 1, 1, 1, 0, 1, 0, 1, 1, 1]),
        ("Hard", "Pushed and noisy: techno", [3, 3, 3, 0, 3, 3, 3, 3, 3, 3, 3, 2, 5, 5, 5, 5]),
        ("Minimal", "Short and dry", [Int](repeating: 4, count: 16)),
        ("Bright", "Bright and lively: electro", [0, 2, 0, 0, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2]),
        ("Metallic", "Ringing cymbals and percussion", [0, 3, 0, 0, 2, 0, 5, 5, 5, 5, 5, 2, 5, 5, 5, 5]),
        ("Ethnic", "Hand drums in the middle: bendir, frame drum, darbuka", [0, 0, 0, 0, 6, 0, 6, 6, 6, 6, 6, 6, 0, 0, 0, 0]),
    ]

    static func render(_ pad: Int, sampleRate: Double) -> TrackBuffer { render(pad, variant: 0, sampleRate: sampleRate) }

    static func render(_ pad: Int, variant: Int, sampleRate: Double) -> TrackBuffer {
        let sr = Float(sampleRate)
        let k = tweaks[min(tweaks.count - 1, max(0, variant))]
        let seconds: [Double] = [0.45, 0.3, 0.7, 1.3, 0.25, 0.25, 0.14, 0.2, 0.42, 0.34, 0.05, 0.07, 1.7, 0.6, 0.32, 0.06]
        // SNARE has a hand drum of its own too: a soft bendir stroke.
        let hand = variant == 6 && (handPads.contains(pad) || pad == 4)
        let length = hand ? (pad == 4 ? 0.5 : handSeconds[pad - 6]) : seconds[pad] * Double(min(2.2, max(0.55, k.decay)))
        let t = TrackBuffer(frames: Int(length * sampleRate), sampleRate: sampleRate)
        var ph3: Float = 0
        var noise = Noise()
        noise.s = 0x9E37_79B9 &+ UInt32(pad) &* 0x85EB_CA6B
        var ph: Float = 0, ph2: Float = 0, h1: Float = 0, h2: Float = 0
        var hp = SVF(), lp = SVF(), tone = SVF(), ring = SVF()
        // Decay rates are divided by this: a larger value rings longer.
        let d = k.decay
        let cymbal = pad >= 11
        if cymbal {
            if k.bright < 1 { tone.set(8500 * k.bright, q: 0.6, sr: sr) } else if k.bright > 1 { tone.set(2600 * k.bright, q: 0.6, sr: sr) }
            ring.set(min(sr * 0.4, 5200 * k.pitch), q: 0.7, sr: sr)
        }
        // Drive, for the sounds that had none: the plain character passes through untouched, so
        // the kit people already know sounds exactly as it did.
        func sat(_ x: Float) -> Float { k.drive == 1 ? x : fastTanh(x * k.drive) / max(1, sqrtf(k.drive)) }
        // The bright noise cymbals are made of, shaped by the character.
        func bright() -> Float {
            let x = noise.next(); let y = x - h1; h1 = x; var z = y - h2; h2 = y
            if k.bright < 1 { z = tone.lowpass(z) * 1.6 } else if k.bright > 1 { z = tone.highpass(z) }
            return z * k.noise
        }
        // Six square waves at awkward ratios, as in the old drum machines' cymbals.
        var squares = [Float](repeating: 0, count: 6)
        let ratios: [Float] = [205.3, 304.4, 369.6, 522.7, 540, 800]
        func metal() -> Float {
            guard k.metal > 0 else { return 0 }
            var sum: Float = 0
            for i in 0..<6 {
                squares[i] += ratios[i] * (cymbal ? 8.2 : 1.9) * k.pitch / sr
                if squares[i] >= 1 { squares[i] -= 1 }
                sum += squares[i] < 0.5 ? 1 : -1
            }
            return (cymbal ? ring.highpass(sum) : sum) * 0.09 * k.metal
        }

        for i in 0..<t.frames {
            let time = Float(i) / sr
            var l: Float = 0, r: Float = 0
            switch pad {
            case 4 where hand: // bendir: the flat of the fingers on a wide skin, soft, with the gut strings
                // under the head humming along instead of a snare's crack
                if i == 0 { hp.set(500, q: 0.7, sr: sr); lp.set(2600, q: 0.7, sr: sr) }
                ph += (148 + 26 * expf(-time * 30)) / sr; ph2 += 148 * 1.59 / sr; ph3 += 148 * 2.3 / sr
                let skin = sinf(2 * .pi * ph) * expf(-time * 9) + sinf(2 * .pi * ph2) * 0.3 * expf(-time * 15) + sinf(2 * .pi * ph3) * 0.12 * expf(-time * 24)
                // The strings follow the skin's movement, so the buzz breathes with the note and dies with it.
                let hum = lp.lowpass(hp.highpass(noise.next())) * (0.35 + 0.65 * abs(sinf(2 * .pi * ph))) * expf(-time * 11) * 0.5
                let touch = lp.lowpass(noise.next()) * expf(-time * 220) * 0.25
                l = fastTanh((skin * 0.85 + hum + touch) * min(1, time / 0.004)) * 0.78; r = l * 0.92
            case 6 where hand: // frame drum: a low skin note with the buzz of the snares under the head
                if i == 0 { hp.set(1400, q: 0.8, sr: sr); lp.set(4200, q: 0.7, sr: sr) }
                ph += (104 + 55 * expf(-time * 38)) / sr; ph2 += 247 / sr
                let skin = sinf(2 * .pi * ph) * expf(-time * 7) + sinf(2 * .pi * ph2) * 0.22 * expf(-time * 16)
                let buzz = lp.lowpass(hp.highpass(noise.next())) * (0.5 + 0.5 * sinf(2 * .pi * ph)) * expf(-time * 13) * 0.55
                l = fastTanh((skin * 0.9 + buzz) * min(1, time / 0.002)) * 0.8; r = l * 0.9
            case 7 where hand: // darbuka "tek": a bright ringing stroke on the rim
                ph += 432 / sr; ph2 += 1012 / sr; ph3 += 1688 / sr
                l = sinf(2 * .pi * ph) * 0.7 * expf(-time * 26) + sinf(2 * .pi * ph2) * 0.45 * expf(-time * 38) + sinf(2 * .pi * ph3) * 0.3 * expf(-time * 60)
                // Pressed a little against the rim: the stroke keeps its peak and gains body, so the tek
                // stands up to the doum instead of ticking behind it.
                l = fastTanh((l + noise.next() * expf(-time * 700) * 0.5) * min(1, time / 0.0008) * 2.2) * 0.75; r = l; l *= 0.72
            case 8 where hand: // darbuka "doum": the low open stroke in the middle of the head
                if i == 0 { lp.set(900, q: 0.7, sr: sr) }
                ph += (66 + 70 * expf(-time * 48)) / sr; ph2 += (105 + 60 * expf(-time * 48)) / sr
                l = sinf(2 * .pi * ph) * expf(-time * 8.5) + sinf(2 * .pi * ph2) * 0.3 * expf(-time * 20)
                l = fastTanh((l * 1.3 + lp.lowpass(noise.next()) * expf(-time * 260) * 0.9) * min(1, time / 0.0015)) * 0.85; r = l
            case 9 where hand: // an open tone on a hand drum's skin: the head's own overtones (not a chord), a
                // pitch that settles as the skin does, and the slap of the palm in front of it
                if i == 0 { hp.set(900, q: 0.8, sr: sr); lp.set(3400, q: 0.7, sr: sr) }
                let bend = 1 + 0.16 * expf(-time * 55)
                ph += 176 * bend / sr; ph2 += 176 * 1.59 * bend / sr; ph3 += 176 * 2.14 * bend / sr
                let skin = sinf(2 * .pi * ph) * expf(-time * 11) + sinf(2 * .pi * ph2) * 0.38 * expf(-time * 22) + sinf(2 * .pi * ph3) * 0.2 * expf(-time * 34)
                let slap = lp.lowpass(hp.highpass(noise.next())) * expf(-time * 190) * 0.8
                l = fastTanh((skin * 1.15 + slap) * min(1, time / 0.0012)) * 0.8; r = l * 0.78
            case 10 where hand: // "ka": a dry slap with the fingertips
                if i == 0 { hp.set(1900, q: 1.6, sr: sr); lp.set(5200, q: 0.8, sr: sr) }
                ph += 820 / sr
                l = lp.lowpass(hp.highpass(noise.next())) * expf(-time * 85) * 1.1 + sinf(2 * .pi * ph) * 0.35 * expf(-time * 130)
                l *= min(1, time / 0.0006) * 0.8; r = l; l *= 0.8
            case 11 where hand: // the jingles of a tambourine
                ph += 6310 / sr; ph2 += 8870 / sr
                let x = noise.next(); let y = x - h1; h1 = x
                l = (sinf(2 * .pi * ph) * sinf(2 * .pi * ph2) * 0.7 + y * 0.35) * min(1, time / 0.004) * expf(-time * 42) * 0.3; r = l * 0.65
            case 0: // kick
                ph += (47 + 190 * expf(-time * 60) + 35 * expf(-time * 14)) * k.pitch / sr
                let amp = min(1, time / 0.003) * expf(-max(0, time - 0.07) * 10 / d)
                l = fastTanh(sinf(2 * .pi * ph) * 1.9 * k.drive * amp) * 0.85 + noise.next() * expf(-time * 900) * 0.12 * k.noise
                l += metal() * expf(-time * 30 / d); r = l
            case 1: // kick 2: shorter and harder
                ph += (55 + 260 * expf(-time * 90)) * k.pitch / sr
                let amp = min(1, time / 0.002) * expf(-max(0, time - 0.04) * 16 / d)
                l = fastTanh(sinf(2 * .pi * ph) * 2.8 * k.drive * amp) * 0.8 + noise.next() * expf(-time * 700) * 0.2 * k.noise
                l += metal() * expf(-time * 40 / d); r = l
            case 2: // bass: a tuned 808-style note on A (its pitch is left alone so it stays in key)
                ph += (55 + 55 * expf(-time * 40)) / sr
                l = fastTanh(sinf(2 * .pi * ph) * 2.2 * k.drive * min(1, time / 0.004) * expf(-time * 4.5 / d)) * 0.8
                l += metal() * expf(-time * 12 / d) * 0.5; r = l
            case 3: // sub: a long low boom, also kept on its note
                ph += (41.2 + 30 * expf(-time * 25)) / sr
                l = sat(sinf(2 * .pi * ph) * min(1, time / 0.006) * expf(-time * 2.6 / d)) * 0.9; r = l
            case 4, 6: // snares: a short tone under filtered noise
                let tight = pad == 6
                if i == 0 { hp.set((tight ? 1800 : 900) * k.bright, q: 0.7, sr: sr) }
                ph += (tight ? 240 : 185) * k.pitch / sr; ph2 += (tight ? 410 : 330) * k.pitch / sr
                let body = (sinf(2 * .pi * ph) + sinf(2 * .pi * ph2) * 0.5) * expf(-time * (tight ? 38 : 24) / d)
                let n = hp.highpass(noise.next()) * expf(-time * (tight ? 34 : 17) / d) * k.noise
                l = sat(body * 0.5 + n * 0.75) * 0.8 + metal() * expf(-time * 30 / d); r = l * 0.95
            case 5: // clap: three quick bursts and a tail
                if i == 0 { hp.set(900 * k.bright, q: 0.8, sr: sr); lp.set(min(sr * 0.4, 3600 * k.bright), q: 0.8, sr: sr) }
                // The tail carries the clap: with more of it the hands have a room around them, and the
                // clap sits beside the snare instead of ticking under it.
                var env = expf(-time * 24 / d) * 0.95
                for burst in 0..<3 { let dt = time - Float(burst) * 0.011; if dt >= 0 { env += expf(-dt * 320) } }
                l = sat(lp.lowpass(hp.highpass(noise.next())) * env * 0.9 * k.noise) + metal() * expf(-time * 40 / d)
                r = l * 0.9
            case 7: // perc: a conga-like hit
                ph += (310 + 60 * expf(-time * 50)) * k.pitch / sr
                l = sat(sinf(2 * .pi * ph) * expf(-time * 22 / d)) * 0.8
                l += noise.next() * expf(-time * 500) * 0.15 * k.noise + metal() * expf(-time * 25 / d); r = l * 0.8
            case 8, 9: // toms
                let hi = pad == 9
                ph += ((hi ? 115 : 72) + (hi ? 60 : 40) * expf(-time * 22)) * k.pitch / sr
                l = fastTanh(sinf(2 * .pi * ph) * 1.6 * k.drive * expf(-time * (hi ? 10 : 8) / d)) * 0.8 + noise.next() * expf(-time * 300) * 0.08 * k.noise
                l += metal() * expf(-time * 18 / d)
                r = l * (hi ? 0.7 : 1); l *= hi ? 1 : 0.7
            case 10: // rim
                ph += 1750 * k.pitch / sr; ph2 += 2630 * k.pitch / sr
                l = (sinf(2 * .pi * ph) * 0.6 + sinf(2 * .pi * ph2) * 0.3 + noise.next() * 0.3 * k.noise) * expf(-time * 150 / d) * 0.8
                l = sat(l) + metal() * expf(-time * 120 / d); r = l
            case 11: // shaker
                l = (bright() + metal() * 2) * min(1, time / 0.008) * expf(-time * 60 / d) * 0.22; r = l * 0.6
            case 12: // crash
                ph += 4120 * k.pitch / sr; ph2 += 6270 * k.pitch / sr
                let shimmer = sinf(2 * .pi * ph) * sinf(2 * .pi * ph2)
                l = (bright() * 0.16 + shimmer * 0.2 + metal() * 1.6) * min(1, time / 0.002) * expf(-time * 2.6 / d); r = l * 0.85
            case 13: // ride
                ph += 5130 * k.pitch / sr; ph2 += 7460 * k.pitch / sr
                let x = noise.next(); let y = x - h1; h1 = x
                l = (sinf(2 * .pi * ph) * sinf(2 * .pi * ph2) * 0.6 + y * 0.25 * k.noise + metal() * 2.2) * expf(-time * 9 / d) * 0.5; r = l * 0.7
            case 14: // open hat
                l = (bright() + metal() * 9) * expf(-time * 16 / d) * 0.2; r = l * 0.85
            default: // closed hat
                l = (bright() + metal() * 9) * expf(-time * 110 / d) * 0.22; r = l * 0.85
            }
            t.l[i] = l; t.r[i] = r
        }
        // A short fade so no sound ends on a click.
        let fade = min(t.frames, Int(0.004 * sampleRate))
        for i in 0..<fade {
            let g = Float(i) / Float(fade)
            t.l[t.frames - 1 - i] *= g; t.r[t.frames - 1 - i] *= g
        }
        // The balance of the kit. A pad's plain sound is trimmed to its place among the others; every
        // other character is then brought to the plain one's loudness as the ear weighs it, not to its
        // peak: a driven snare at the same peak is far louder than a clean one. Changing a kit so never
        // changes the balance of the drums against each other or against the rest.
        if variant == 0 {
            bring(t, by: powf(10, padTrim[pad] / 20))
        } else {
            let mine = loudness(t)
            // A hand drum is another instrument: it has a level of its own. The rest follow the plain sound.
            let target = hand ? (handLoudness[pad] ?? -9) : plainLoudness(pad, sampleRate: sampleRate) + variantLift[min(variant, variantLift.count - 1)]
            bring(t, by: powf(10, Float(min(26, max(-26, target - mine))) / 20))
        }
        return t
    }

    /// Turns a sound up or down. Where that would take it past full scale it is pressed instead of
    /// clipped: a short, peaky sound (a hat, a rim, a tek) gains body and comes forward while its peak
    /// stays under the ceiling, the way a hard hit sounds fuller, not just taller.
    private static func bring(_ t: TrackBuffer, by gain: Float) {
        let ceiling: Float = 0.98
        if peak(t) * gain <= ceiling {
            if gain != 1 { for i in 0..<t.frames { t.l[i] *= gain; t.r[i] *= gain } }
        } else {
            for i in 0..<t.frames {
                t.l[i] = ceiling * fastTanh(t.l[i] * gain / ceiling)
                t.r[i] = ceiling * fastTanh(t.r[i] * gain / ceiling)
            }
        }
    }

    /// How much each pad's plain sound is turned up or down (dB) to sit in the kit: the kick and the
    /// basses stay; the snares and the clap come under full scale (the clap's own tail gives it its
    /// level); the rim, the shaker and the closed hat come up; the toms, the crash and the open hat
    /// come down a little. The hats, the shaker and the ride are pressed forward: measured in the
    /// grooves, the top of the kit carried only one to three per cent of the energy.
    private static let padTrim: [Float] = [0, 0, 0, 0, -1.4, -1.2, -1.4, 0, -1.5, -1.5, 3.5, 7, -1, 3, 1.5, 7]
    /// How much louder or quieter than the plain sound a character sits (dB): Hard a little forward,
    /// Short and Hand a little back.
    private static let variantLift: [Double] = [0, 0, 0, 1.5, -1, 0, -1.5]
    /// The level of each hand drum (LKFS for a full hit): the doum and the frame drums under the kick,
    /// the tek clear above the ka and the jingles.
    private static let handLoudness: [Int: Double] = [4: -7, 6: -6.5, 7: -6.5, 8: -4.5, 9: -6, 10: -12.5, 11: -12.5]

    private static func peak(_ t: TrackBuffer) -> Float {
        var p: Float = 0
        for i in 0..<t.frames { p = max(p, abs(t.l[i]), abs(t.r[i])) }
        return p
    }

    /// How loud a sound is as the ear weighs it: its loudest tenth of a second, K-weighted (ITU-R
    /// BS.1770's two filters), in LKFS. For one drum hit this is the number that says how loud it feels.
    static func loudness(_ t: TrackBuffer) -> Double {
        var z = [[Double]](repeating: [0, 0, 0, 0], count: 2)
        func weigh(_ x: Double, _ c: Int) -> Double {
            let s1 = x + 1.69065929318241 * z[c][0] - 0.73248077421585 * z[c][1]
            let y1 = 1.53512485958697 * s1 - 2.69169618940638 * z[c][0] + 1.19839281085285 * z[c][1]
            z[c][1] = z[c][0]; z[c][0] = s1
            let s2 = y1 + 1.99004745483398 * z[c][2] - 0.99007225036621 * z[c][3]
            let y2 = s2 - 2 * z[c][2] + z[c][3]
            z[c][3] = z[c][2]; z[c][2] = s2
            return y2
        }
        let window = max(1, Int(t.sampleRate * 0.1))
        var squares = [Double](repeating: 0, count: t.frames)
        for i in 0..<t.frames {
            let a = weigh(Double(t.l[i]), 0), b = weigh(Double(t.r[i]), 1)
            squares[i] = a * a + b * b
        }
        var sum = 0.0, best = 0.0
        for i in 0..<t.frames {
            sum += squares[i]
            if i >= window { sum -= squares[i - window] }
            best = max(best, sum / Double(window))
        }
        return -0.691 + 10 * log10(max(1e-12, best))
    }

    /// How bright a sound is, as a number: how many times a second it crosses zero while it is still
    /// loud (within 30 dB of its peak). A kick crosses a few hundred times, a hat many thousand.
    static func brightness(_ t: TrackBuffer) -> Double {
        let floor = peak(t) * 0.0316
        var crossings = 0, loud = 0, last: Float = 0, level: Float = 0
        let fall = Float(exp(-1 / (t.sampleRate * 0.01)))
        for i in 0..<t.frames {
            let x = t.l[i] + t.r[i]
            level = max(abs(x) * 0.5, level * fall)
            guard level > floor else { last = x; continue }
            loud += 1
            if (x >= 0) != (last >= 0) { crossings += 1 }
            last = x
        }
        return loud > 0 ? Double(crossings) / (Double(loud) / t.sampleRate) : 0
    }

    /// How long a sound lasts: the seconds until it has fallen 30 dB under its peak for good.
    static func length(_ t: TrackBuffer) -> Double {
        let floor = peak(t) * 0.0316
        var end = 0
        for i in 0..<t.frames where abs(t.l[i]) > floor || abs(t.r[i]) > floor { end = i }
        return Double(end) / t.sampleRate
    }

    static func peakDB(_ t: TrackBuffer) -> Double { 20 * log10(Double(max(1e-9, peak(t)))) }

    private static var plainLouds: [Int: Double] = [:]

    /// The loudness of a pad's plain sound, worked out once.
    private static func plainLoudness(_ pad: Int, sampleRate: Double) -> Double {
        peakLock.lock(); defer { peakLock.unlock() }
        if let known = plainLouds[pad] { return known }
        let l = loudness(render(pad, variant: 0, sampleRate: sampleRate))
        plainLouds[pad] = l
        return l
    }

    private static var plainPeaks: [Int: Float] = [:]
    private static let peakLock = NSLock()

    /// The peak of a pad's plain sound, worked out once.
    private static func plainPeak(_ pad: Int, sampleRate: Double) -> Float {
        peakLock.lock(); defer { peakLock.unlock() }
        if let known = plainPeaks[pad] { return known }
        let p = peak(render(pad, variant: 0, sampleRate: sampleRate))
        plainPeaks[pad] = p
        return p
    }
}

/// Plays the pads: hits from the screen or MIDI, a 16-step sequencer, note repeat and
/// notes scheduled by scripts. Everything that follows the beat is timed against the
/// mixer's transport inside the audio thread, so it lands on the sample.
final class DrumMachine {
    static let padCount = 16
    /// Steps to the bar.
    static let stepCount = 16
    /// A pattern is one, two or four bars.
    static let maxSteps = 64
    /// Patterns A to D.
    static let patternCount = 4
    /// One more place after them, never shown: a loop held on the LOOPS pads plays from here, so the
    /// patterns themselves are left as they are.
    static let loopSlot = patternCount
    static let slotCount = patternCount + 1
    private static let voiceCount = 32

    private struct Voice {
        var active = false
        var pad = 0
        var pos = 0
        var delay = 0
        var gain: Float = 1
        var age = 0
    }

    private struct Timed {
        var beat: Double
        var pad: Int32
        var vel: Float
    }

    /// Step velocities of every pattern, 0 = off; see `cell`. Written on the main thread.
    let grid: UnsafeMutablePointer<UInt8>
    /// How many steps each pattern has: 16, 32 or 64.
    let lengths: UnsafeMutablePointer<Int32>
    /// The pattern that is playing.
    private(set) var pattern = 0
    /// The pattern the screen and the pads are editing.
    var editPattern = 0
    /// At this step of the transport the playing pattern becomes `switchTo`. Set from the main thread.
    private var switchStep = Int.max
    private var switchTo = 0
    /// Per pad: one step of the transport to stay silent on, because the performer just played it by hand.
    let skip: UnsafeMutablePointer<Int>
    /// The step of the transport the sequencer last played.
    private(set) var absoluteStep = 0
    /// Velocity of each pad currently held down, for note repeat.
    let held: UnsafeMutablePointer<UInt8>
    /// The drums are played by a real kit in a plug-in: a strike makes no sound here, it is written to
    /// `hitsOut` for the mixer to hand to that plug-in as a note, at its place in the block.
    var external = false
    let hitsOut = UnsafeMutablePointer<UInt32>.allocate(capacity: 256)
    private(set) var hitsOutCount = 0
    /// Where in this block the kicks (KICK and KICK 2) struck, for the DUCK effect: up to four, -1 for none.
    private(set) var kicks: (Int, Int, Int, Int) = (-1, -1, -1, -1)
    private var kickCount = 0
    /// Per pad: switched off. A drum that is off makes no sound, whoever strikes it.
    let muted: UnsafeMutablePointer<Bool>
    var running = false
    /// The first step that sounds: the ones before it (a count-in) pass in silence.
    var from = Int.min
    /// How late the off-beat sixteenths play, 0...0.5 of a step.
    var swing: Float = 0
    var repeatOn = false
    /// Note repeat interval in beats.
    var repeatBeats: Double = 0.5

    /// The step the sequencer is on, for the screen.
    private(set) var currentStep = 0
    /// How many times each pad has sounded; the screen flashes a pad when its count changes.
    let hits: UnsafeMutablePointer<Int>
    /// Every hit in order (pad | velocity << 8, bit 16 set when played by hand), for the stage.
    let flashes = UnsafeMutablePointer<Int32>.allocate(capacity: 64)
    private(set) var flashCount = 0

    private var sr: Double
    private var lock = os_unfair_lock_s()
    private var sounds: [TrackBuffer]
    /// The character each pad's built-in sound has (see `DrumKit.variants`).
    private(set) var variants = [Int](repeating: 0, count: DrumMachine.padCount)
    private let voices: UnsafeMutablePointer<Voice>
    private let immediate: UnsafeMutablePointer<Timed>
    private var immediateCount = 0
    private let timedIn: UnsafeMutablePointer<Timed>
    private var timedInCount = 0
    private let timed: UnsafeMutablePointer<Timed>
    private var timedCount = 0
    private var lastStep = Int.min
    private var lastRepeat = Int.min
    private var counter = 0
    var dropScheduled = false

    init(sr: Double) {
        self.sr = sr
        let cells = DrumMachine.slotCount * DrumMachine.padCount * DrumMachine.maxSteps
        grid = .allocate(capacity: cells)
        grid.initialize(repeating: 0, count: cells)
        lengths = .allocate(capacity: DrumMachine.slotCount)
        lengths.initialize(repeating: Int32(DrumMachine.stepCount), count: DrumMachine.slotCount)
        skip = .allocate(capacity: DrumMachine.padCount)
        skip.initialize(repeating: Int.min, count: DrumMachine.padCount)
        held = .allocate(capacity: DrumMachine.padCount)
        held.initialize(repeating: 0, count: DrumMachine.padCount)
        muted = .allocate(capacity: DrumMachine.padCount)
        muted.initialize(repeating: false, count: DrumMachine.padCount)
        hits = .allocate(capacity: DrumMachine.padCount)
        hits.initialize(repeating: 0, count: DrumMachine.padCount)
        flashes.initialize(repeating: 0, count: 64)
        voices = .allocate(capacity: DrumMachine.voiceCount)
        voices.initialize(repeating: Voice(), count: DrumMachine.voiceCount)
        immediate = .allocate(capacity: 64)
        timedIn = .allocate(capacity: 256)
        timed = .allocate(capacity: 1024)
        sounds = (0..<DrumMachine.padCount).map { DrumKit.render($0, sampleRate: sr) }
        trim.initialize(repeating: 1, count: DrumMachine.padCount)
    }

    deinit {
        grid.deallocate(); lengths.deallocate(); skip.deallocate(); held.deallocate(); muted.deallocate(); hits.deallocate()
        hitsOut.deallocate(); flashes.deallocate(); trim.deallocate()
        voices.deallocate(); immediate.deallocate(); timedIn.deallocate(); timed.deallocate()
    }

    // MARK: A second kit, played by notes

    /// A drum machine can also be the sound of an instrument (`Mixer.Instrument.kit`): its sixteen drums sit on
    /// sixteen notes in a row, from this one up, and its steps are the instrument's own notes in the sequencer.
    static let firstNote = 36
    /// The drum a note plays. Every key plays one: the sixteen repeat up and down the keyboard.
    static func pad(ofNote note: Int) -> Int { (((note - firstNote) % padCount) + padCount) % padCount }
    static func note(ofPad pad: Int) -> Int { firstNote + pad }
    /// How loud each drum is when notes play it.
    let trim = UnsafeMutablePointer<Float>.allocate(capacity: DrumMachine.padCount)
    private var lastLevel: Float = 1

    // MARK: Main thread

    func setSampleRate(_ v: Double) {
        guard v != sr else { return }
        let fresh = (0..<DrumMachine.padCount).map { DrumKit.render($0, variant: variants[$0], sampleRate: v) }
        os_unfair_lock_lock(&lock)
        sr = v
        let old = sounds
        sounds = fresh
        for i in 0..<DrumMachine.voiceCount { voices[i].active = false }
        os_unfair_lock_unlock(&lock)
        _ = old
    }

    /// Replaces a pad's sound; nil puts the built-in sound back.
    func setSound(_ pad: Int, _ buffer: TrackBuffer?) {
        let fresh = buffer ?? DrumKit.render(pad, variant: variants[pad], sampleRate: sr)
        os_unfair_lock_lock(&lock)
        let old = sounds[pad]
        sounds[pad] = fresh
        for i in 0..<DrumMachine.voiceCount where voices[i].pad == pad { voices[i].active = false }
        os_unfair_lock_unlock(&lock)
        _ = old
    }

    /// Gives a pad's built-in sound another character. Answers the new sound, for the caller to
    /// install unless the pad carries a sound of the performer's own.
    func setVariant(_ pad: Int, _ variant: Int, install: Bool) {
        variants[pad] = min(DrumKit.variants.count - 1, max(0, variant))
        if install { setSound(pad, nil) }
    }

    /// Plays a pad now.
    func hit(_ pad: Int, velocity: Float) {
        os_unfair_lock_lock(&lock)
        if immediateCount < 64 { immediate[immediateCount] = Timed(beat: 0, pad: Int32(pad), vel: velocity); immediateCount += 1 }
        os_unfair_lock_unlock(&lock)
    }

    /// Plays a pad at a transport beat.
    func schedule(_ pad: Int, velocity: Float, at beat: Double) {
        os_unfair_lock_lock(&lock)
        if timedInCount < 256 { timedIn[timedInCount] = Timed(beat: beat, pad: Int32(pad), vel: velocity); timedInCount += 1 }
        os_unfair_lock_unlock(&lock)
    }

    static func cell(_ pattern: Int, _ pad: Int, _ step: Int) -> Int { (pattern * padCount + pad) * maxSteps + step }

    /// A step of the pattern being edited.
    func step(_ pad: Int, _ step: Int) -> UInt8 { grid[DrumMachine.cell(editPattern, pad, step)] }
    func setStep(_ pad: Int, _ step: Int, _ velocity: UInt8) { grid[DrumMachine.cell(editPattern, pad, step)] = velocity }
    func step(_ pattern: Int, _ pad: Int, _ step: Int) -> UInt8 { grid[DrumMachine.cell(pattern, pad, step)] }
    func setStep(_ pattern: Int, _ pad: Int, _ step: Int, _ velocity: UInt8) { grid[DrumMachine.cell(pattern, pad, step)] = velocity }
    func length(_ pattern: Int) -> Int { Int(lengths[pattern]) }

    /// Changes the playing pattern: at once, or at a step of the transport when one is given.
    func select(_ p: Int, atStep step: Int?) {
        os_unfair_lock_lock(&lock)
        if let step { switchTo = p; switchStep = step } else { pattern = p; switchStep = Int.max }
        os_unfair_lock_unlock(&lock)
    }

    // MARK: Audio thread

    private func start(_ pad: Int, _ velocity: Float, delay: Int, byHand: Bool = false) {
        guard pad >= 0, pad < DrumMachine.padCount, !muted[pad] else { return }
        if pad <= 1, kickCount < 4 {
            let at = max(0, delay)
            switch kickCount { case 0: kicks.0 = at; case 1: kicks.1 = at; case 2: kicks.2 = at; default: kicks.3 = at }
            kickCount += 1
        }
        if external {
            // The kit is elsewhere: the strike goes out as (offset, pad, velocity) and lights the pad as usual.
            if hitsOutCount < 256 {
                hitsOut[hitsOutCount] = UInt32(max(0, delay) & 0xFFFF) | UInt32(pad & 0x7F) << 16 | UInt32(max(1, min(127, Int(velocity * 127)))) << 24
                hitsOutCount += 1
            }
            hits[pad] &+= 1
            flashes[flashCount & 63] = Int32(pad) | (Int32(velocity * 127) << 8) | (byHand ? 1 << 16 : 0)
            flashCount &+= 1
            return
        }
        // A closed hat cuts an open one short, as on a real pair.
        if pad == 15 { for i in 0..<DrumMachine.voiceCount where voices[i].active && voices[i].pad == 14 { voices[i].active = false } }
        var pick = 0, oldest = Int.max
        for i in 0..<DrumMachine.voiceCount {
            if !voices[i].active { pick = i; break }
            if voices[i].age < oldest { oldest = voices[i].age; pick = i }
        }
        counter += 1
        voices[pick] = Voice(active: true, pad: pad, pos: 0, delay: max(0, delay), gain: 0.25 + 0.75 * velocity * velocity, age: counter)
        hits[pad] &+= 1
        flashes[flashCount & 63] = Int32(pad) | (Int32(velocity * 127) << 8) | (byHand ? 1 << 16 : 0)
        flashCount &+= 1
    }

    /// `notes` are the notes an instrument's engine started in this block (see `Synth.notesOut`): each strikes its drum.
    func render(_ outL: UnsafeMutablePointer<Float>, _ outR: UnsafeMutablePointer<Float>, _ n: Int, clock: BeatClock,
                notes: UnsafeMutablePointer<UInt32>? = nil, noteCount: Int = 0, level: Float = 1) {
        memset(outL, 0, n * 4); memset(outR, 0, n * 4)
        hitsOutCount = 0
        kicks = (-1, -1, -1, -1); kickCount = 0
        guard os_unfair_lock_trylock(&lock) else { return }
        defer { os_unfair_lock_unlock(&lock) }

        let t0 = clock.transport
        let bps = clock.beatsPerSample
        let t1 = t0 + Double(n) * bps
        func offset(_ beat: Double) -> Int { min(n - 1, max(0, Int((beat - t0) / bps))) }

        for i in 0..<immediateCount { start(Int(immediate[i].pad), immediate[i].vel, delay: 0, byHand: true) }
        immediateCount = 0
        if let notes {
            for k in 0..<noteCount {
                let e = notes[k], velocity = Float((e >> 24) & 0x7F) / 127
                // The note's end is nothing to a drum: it plays itself out.
                guard velocity > 0 else { continue }
                let pad = DrumMachine.pad(ofNote: Int((e >> 16) & 0x7F))
                start(pad, velocity * trim[pad], delay: Int(e & 0xFFFF))
            }
        }

        if dropScheduled {
            // The steps are counted anew: a step the hand played ahead of itself belongs to the count before.
            for pad in 0..<DrumMachine.padCount { skip[pad] = Int.min }
            dropScheduled = false; timedCount = 0; lastStep = Int.min; lastRepeat = Int.min }
        let incoming = min(timedInCount, 1024 - timedCount)
        if incoming > 0 { memcpy(timed + timedCount, timedIn, incoming * MemoryLayout<Timed>.stride) }
        timedCount += incoming
        timedInCount = 0
        var i = 0
        while i < timedCount {
            if timed[i].beat < t1 {
                start(Int(timed[i].pad), timed[i].vel, delay: offset(timed[i].beat))
                timedCount -= 1
                timed[i] = timed[timedCount]
            } else { i += 1 }
        }

        // Step sequencer: sixteen steps to the bar. The transport can be nudged slightly to
        // stay with a deck, so each step is fired exactly once by its number, never by time alone.
        let present = Int((t0 / 0.25).rounded(.down))
        if running {
            if lastStep == Int.min || lastStep < present - 2 || lastStep > present + 1 { lastStep = present - 1 }
            while true {
                let s = lastStep + 1
                let beat = Double(s) * 0.25 + (s & 1 == 1 ? Double(swing) * 0.25 : 0)
                if beat >= t1 { break }
                lastStep = s
                if s >= switchStep { pattern = switchTo; switchStep = Int.max }
                if s < from { continue }
                // Every pattern counts from the same zero of the transport, so one that is longer
                // than a bar stays lined up with the four-bar phrase whenever it comes in.
                let length = max(1, Int(lengths[pattern]))
                let index = ((s % length) + length) % length
                currentStep = index
                absoluteStep = s
                let at = offset(beat)
                for pad in 0..<DrumMachine.padCount {
                    let v = grid[DrumMachine.cell(pattern, pad, index)]
                    if v > 0 && skip[pad] != s { start(pad, Float(v) / 127, delay: at) }
                }
            }
        } else {
            lastStep = Int.min
            if switchStep != Int.max { pattern = switchTo; switchStep = Int.max }
            let length = max(1, Int(lengths[pattern]))
            currentStep = ((present % length) + length) % length
            absoluteStep = present
        }

        // Note repeat: a held pad plays again on every repeat interval.
        if repeatOn {
            let period = max(0.0625, repeatBeats)
            let now = Int((t0 / period).rounded(.down))
            if lastRepeat == Int.min || lastRepeat < now - 2 || lastRepeat > now + 1 { lastRepeat = now }
            while true {
                let k = lastRepeat + 1
                let beat = Double(k) * period
                if beat >= t1 { break }
                lastRepeat = k
                for pad in 0..<DrumMachine.padCount where held[pad] > 0 { start(pad, Float(held[pad]) / 127, delay: offset(beat)) }
            }
        } else {
            lastRepeat = Int.min
        }

        for v in 0..<DrumMachine.voiceCount where voices[v].active {
            let sound = sounds[voices[v].pad]
            let from = voices[v].delay
            voices[v].delay = 0
            let count = min(n - from, sound.frames - voices[v].pos)
            if count > 0 {
                var g = voices[v].gain
                vDSP_vsma(sound.l + voices[v].pos, 1, &g, outL + from, 1, outL + from, 1, vDSP_Length(count))
                vDSP_vsma(sound.r + voices[v].pos, 1, &g, outR + from, 1, outR + from, 1, vDSP_Length(count))
                voices[v].pos += count
            }
            if voices[v].pos >= sound.frames { voices[v].active = false }
        }
        if level != 1 || lastLevel != 1 {
            // Turned while it sounds, the level glides over the block.
            var from = lastLevel, step = (level - lastLevel) / Float(n)
            vDSP_vrampmul(outL, 1, &from, &step, outL, 1, vDSP_Length(n))
            from = lastLevel
            vDSP_vrampmul(outR, 1, &from, &step, outR, 1, vDSP_Length(n))
            lastLevel = level
        }
    }
}
