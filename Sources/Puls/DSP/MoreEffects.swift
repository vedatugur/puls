import Foundation

/// What the effects of `chunkMore` remember between blocks.
struct MoreFXState {
    /// A held or stepped effect is under way, how far in it is (samples), and where in the line it began.
    var held = false
    var pos = 0
    var start = 0
    var len = 1
    var step = Int.min
    /// The sound was changed a moment ago: fades between the plain and the changed one.
    var fade: Float = 0
    var speed: Double = 1
    var read: Double = 0
    /// FREEZE: where each of its four grains reads.
    var grains: (Int, Int, Int, Int) = (0, 0, 0, 0)
    /// SCATTER: how the step being played is changed.
    var from = 0, loop = 1
    var rate: Float = 1
    var changed = false
    var env: Float = 0
    var phase: Float = 0, phase2: Float = 0
    /// Three filters a side: TALK's mouth, and the first pair for WAH and WOBBLE.
    var f1L = SVF(), f2L = SVF(), f3L = SVF(), f1R = SVF(), f2R = SVF(), f3R = SVF()
    var formant: (Float, Float, Float) = (800, 1150, 2900)
    /// STRINGS: what each string's loop has smoothed.
    var strings: (Float, Float, Float, Float, Float) = (0, 0, 0, 0, 0)
    var lpL: Float = 0, lpR: Float = 0
    var crackle: Float = 0
    var noise = Noise()
}

extension FXTables {
    static let sweepBeats: [Float] = [4, 2, 1, 0.5, 0.25]
    static let sweepNames = ["1/1", "1/2", "1/4", "1/8", "1/16"]
    static let orbitBeats: [Float] = [16, 8, 4, 2, 1]
    static let orbitNames = ["4 bars", "2 bars", "1 bar", "1/2", "1/4"]
    static let turnBeats: [Float] = [2, 1, 0.5, 0.25]
    static let turnNames = ["1/2", "1/4", "1/8", "1/16"]
    static let brakeBeats: [Float] = [64, 32, 16, 8, 4, 2, 1]
    static let brakeNames = ["16 bars", "8 bars", "4 bars", "2 bars", "1 bar", "1/2", "1/4"]
    static let scatterBeats: [Float] = [0.5, 0.25, 0.125]
    static let scatterNames = ["1/8", "1/16", "1/32"]
    static let climbSteps: [Float] = [-12, -7, -5, 5, 7, 12]
    static let noteNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    /// The first three resonances of a mouth saying a, e, i, o, u.
    static let vowels: [(Float, Float, Float)] = [(800, 1150, 2900), (400, 1700, 2600), (290, 2000, 2900), (450, 800, 2830), (325, 700, 2700)]
    static let vowelNames = ["A", "E", "I", "O", "U"]
    /// VOWEL's knob between two of them: the mouth moves from one to the next.
    static func mouth(_ p: Float) -> (Float, Float, Float) {
        let at = min(1, max(0, p)) * 4, i = min(3, Int(at)), t = at - Float(i), a = vowels[i], b = vowels[i + 1]
        func between(_ x: Float, _ y: Float) -> Float { x * powf(y / x, t) }
        return (between(a.0, b.0), between(a.1, b.1), between(a.2, b.2))
    }
    static func vowelText(_ p: Float) -> String {
        let at = min(1, max(0, p)) * 4, near = Int(at.rounded())
        return abs(at - Float(near)) < 0.2 ? vowelNames[near] : vowelNames[Int(at)] + "›" + vowelNames[min(4, Int(at) + 1)]
    }
    /// The strings that ring along: root, fifth, octave, its fifth, two octaves up.
    static let stringNotes: [Float] = [48, 55, 60, 67, 72]

    static func freezeSeconds(_ p: Float) -> Float { 0.08 * powf(10, min(1, max(0, p))) }

    /// A number between 0 and 1 for a step of the bar. The same step gives the same number, so what SCATTER and TALK do
    /// is a pattern that comes round every four bars, and a performance played again sounds the same.
    @inline(__always) static func chance(_ step: Int, _ salt: Int) -> Float {
        var h = UInt32(truncatingIfNeeded: step &* 73_856_093 ^ salt &* 19_349_663)
        h ^= h >> 13; h = h &* 0x5bd1_e995; h ^= h >> 15; h = h &* 0x2545_F491; h ^= h >> 16
        return Float(h & 0xFFFFFF) / Float(0x1000000)
    }
}

extension FXProcessor {
    @inline(__always) private func grid(_ beat: Double, _ len: Float) -> (step: Int, phase: Float) {
        let x = beat / Double(len), whole = x.rounded(.down)
        let steps = max(1, Int(16 / len))
        return (((Int(whole) % steps) + steps) % steps, Float(x - whole))
    }

    /// A sound that fades in and out at its ends, so joining it does not click.
    @inline(__always) private func edge(_ k: Int, _ len: Int) -> Float { min(1, Float(min(k, len - k)) / 96) }

    /// The slice effects take in what passes at all times; the ones that hold it stop for as long as they do.
    @inline(__always) private func take(_ a: Float, _ b: Float) {
        dl[w] = a; dr[w] = b
        w = (w + 1) & FXProcessor.mask
        heard = min(FXProcessor.size, heard + 1)
    }

    func chunkMore(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int,
                   amount: Float, param: Float, clock: BeatClock, beat: Double) {
        let mask = FXProcessor.mask
        let beatLen = 60 / max(clock.bpm, 30) * sr
        switch current {
        case .wah:
            // The filter opens as far as the sound is loud: every pluck says "wah".
            let up = 1 - expf(-1 / (0.004 * sr)), down = 1 - expf(-1 / (0.13 * sr))
            let sens = 1 + param * param * 24
            for i in 0..<n {
                let a = amt.next(amount), x = max(abs(l[i]), abs(r[i]))
                more.env += (x - more.env) * (x > more.env ? up : down)
                if i & 7 == 0 {
                    let hz = 320 * powf(9, min(1, more.env * sens))
                    more.f1L.set(hz, q: 4.5, sr: sr); more.f1R.set(hz, q: 4.5, sr: sr)
                }
                let wL = more.f1L.bandpass(l[i]) * 2, wR = more.f1R.bandpass(r[i]) * 2
                l[i] = mixf(l[i], wL, a); r[i] = mixf(r[i], wR, a)
            }

        case .talk, .vowel:
            let to: (Float, Float, Float)
            if current == .vowel { to = FXTables.mouth(param) } else {
                let g = grid(beat, FXTables.sweepBeats[FXTables.step(param, FXTables.sweepBeats.count)])
                to = FXTables.vowels[min(4, Int(FXTables.chance(g.step, 5) * 5))]
            }
            let glide = 1 - expf(-Float(n) / (0.035 * sr))
            more.formant.0 += (to.0 - more.formant.0) * glide
            more.formant.1 += (to.1 - more.formant.1) * glide
            more.formant.2 += (to.2 - more.formant.2) * glide
            more.f1L.set(more.formant.0, q: 7, sr: sr); more.f1R.set(more.formant.0, q: 7, sr: sr)
            more.f2L.set(more.formant.1, q: 9, sr: sr); more.f2R.set(more.formant.1, q: 9, sr: sr)
            more.f3L.set(more.formant.2, q: 10, sr: sr); more.f3R.set(more.formant.2, q: 10, sr: sr)
            for i in 0..<n {
                let a = amt.next(amount)
                let wL = more.f1L.bandpass(l[i]) * 2.6 + more.f2L.bandpass(l[i]) * 2 + more.f3L.bandpass(l[i]) * 1.2
                let wR = more.f1R.bandpass(r[i]) * 2.6 + more.f2R.bandpass(r[i]) * 2 + more.f3R.bandpass(r[i]) * 1.2
                l[i] = mixf(l[i], wL, a); r[i] = mixf(r[i], wR, a)
            }

        case .wobble:
            let len = FXTables.sweepBeats[FXTables.step(param, FXTables.sweepBeats.count)]
            for i in 0..<n {
                let a = amt.next(amount)
                if i & 7 == 0 {
                    let open = 0.5 - 0.5 * cosf(2 * .pi * grid(beat + Double(i) * clock.beatsPerSample, len).phase)
                    let hz = 110 * powf(60, open)
                    more.f1L.set(hz, q: 3.2, sr: sr); more.f1R.set(hz, q: 3.2, sr: sr)
                }
                let wL = more.f1L.lowpass(l[i]), wR = more.f1R.lowpass(r[i])
                l[i] = mixf(l[i], wL, a); r[i] = mixf(r[i], wR, a)
            }

        case .strings:
            // Five strings beside the instrument, like a sitar's: nobody plucks them, the sound sets them ringing.
            let root = Float(FXTables.step(param, 12)), region = 16384
            for s in 0..<5 {
                let period = sr / (440 * powf(2, (FXTables.stringNotes[s] + root - 69) / 12))
                roomL[s] = period - 0.333
                roomR[s] = powf(10, -3 * period / (2.6 * sr))
            }
            withUnsafeMutablePointer(to: &more.strings) { p in
                p.withMemoryRebound(to: Float.self, capacity: 5) { z in
                    for i in 0..<n {
                        let a = amt.next(amount)
                        let x = l[i], y = r[i]
                        var oL: Float = 0, oR: Float = 0
                        for s in 0..<5 {
                            let buf = (s & 1 == 0 ? dl : dr) + s * region
                            // The loop's own filter is late by about a third of a sample.
                            let at = Float(w & (region - 1)) - roomL[s], i0 = Int(at.rounded(.down)), f = at - Float(i0)
                            let v = mixf(buf[i0 & (region - 1)], buf[(i0 + 1) & (region - 1)], f)
                            z[s] += (v - z[s]) * 0.75
                            buf[w & (region - 1)] = fastTanh((s & 1 == 0 ? x * 0.7 + y * 0.3 : x * 0.3 + y * 0.7) * 0.07 + z[s] * roomR[s])
                            let pan: Float = s & 1 == 0 ? 0.75 : 0.25
                            oL += v * pan; oR += v * (1 - pan)
                        }
                        w = (w + 1) & mask
                        l[i] = x * (1 - a * 0.35) + oL * a * 1.5
                        r[i] = y * (1 - a * 0.35) + oR * a * 1.5
                    }
                }
            }

        case .shimmer:
            // A room whose sound comes back into it an octave higher, again and again.
            let window = sr * 0.09, step: Float = -1 / window
            for i in 0..<n {
                more.phase += step
                if more.phase < 0 { more.phase += 1 }
                let p1 = more.phase, p2 = p1 >= 0.5 ? p1 - 0.5 : p1 + 0.5
                let g1 = 1 - abs(2 * p1 - 1), g2 = 1 - g1
                // The line is filled a chunk at a time: read from before the one being worked on.
                let back: Float = 66
                let uL = tap(dl, p1 * window + back) * g1 + tap(dl, p2 * window + back) * g2
                let uR = tap(dr, p1 * window + back) * g1 + tap(dr, p2 * window + back) * g2
                more.lpL += (uL - more.lpL) * 0.5; more.lpR += (uR - more.lpR) * 0.5
                roomL[i] = l[i] * 0.8 + fastTanh(more.lpL) * 0.75
                roomR[i] = r[i] * 0.8 + fastTanh(more.lpR) * 0.75
                dryL[i] = roomL[i]; dryR[i] = roomR[i]
                w = (w + 1) & mask
            }
            reverb.process(roomL, roomR, n, wet: 1.6, size: 0.45 + param * 0.5)
            for i in 0..<n {
                let a = amt.next(amount)
                let wetL = roomL[i] - dryL[i], wetR = roomR[i] - dryR[i]
                let at = (w - n + i) & mask
                dl[at] = wetL; dr[at] = wetR
                l[i] += wetL * a * 1.2; r[i] += wetR * a * 1.2
            }

        case .climb:
            // Every echo is moved again by the same step, so they walk up (or down) a stair.
            let semis = FXTables.climbSteps[FXTables.step(param, FXTables.climbSteps.count)]
            let ratio = powf(2, semis / 12), window = sr * 0.06, step = (1 - ratio) / window
            let target = min(Float(FXProcessor.size) - window - 8, 0.75 * beatLen)
            for i in 0..<n {
                let a = amt.next(amount)
                dTime += (target - dTime) * 0.0004
                more.phase += step
                if more.phase >= 1 { more.phase -= 1 } else if more.phase < 0 { more.phase += 1 }
                let p1 = more.phase, p2 = p1 >= 0.5 ? p1 - 0.5 : p1 + 0.5
                let g1 = 1 - abs(2 * p1 - 1), g2 = 1 - g1
                let oL = tap(dl, dTime + p1 * window) * g1 + tap(dl, dTime + p2 * window) * g2
                let oR = tap(dr, dTime + p1 * window) * g1 + tap(dr, dTime + p2 * window) * g2
                more.lpL += (oL - more.lpL) * 0.6; more.lpR += (oR - more.lpR) * 0.6
                let fb = 0.35 + 0.45 * a, send: Float = a > 0.01 ? 1 : 0
                // They change sides as they go.
                dl[w] = l[i] * send + more.lpR * fb
                dr[w] = r[i] * send + more.lpL * fb
                w = (w + 1) & mask
                l[i] += oL * a; r[i] += oR * a
            }

        case .freeze:
            let len = max(256, Int(FXTables.freezeSeconds(param) * sr)), reach = Int(sr * 0.35)
            for i in 0..<n {
                let a = amt.next(amount), on = amount > 0.05
                if on, !more.held, heard >= reach + len { more.held = true; more.pos = 0; more.start = w; more.len = len }
                if !on, more.held, a < 0.02 { more.held = false; heard = 0; more.fade = 0 }
                guard more.held else { take(l[i], r[i]); continue }
                more.fade = min(1, more.fade + 1 / (0.012 * sr))
                // Four grains, each at a place of its own in the last moment, one always at its loudest while another is silent.
                var oL: Float = 0, oR: Float = 0
                let length = more.len, quarter = length / 4, at = more.start, pos = more.pos
                withUnsafeMutablePointer(to: &more.grains) { p in
                    p.withMemoryRebound(to: Int.self, capacity: 4) { g in
                        for k in 0..<4 {
                            let x = pos + k * quarter, in_ = x % length
                            if in_ == 0 || pos == 0 { g[k] = at - length - Int(FXTables.chance(x / length, k) * Float(reach)) }
                            let win = 0.5 - 0.5 * cosf(2 * .pi * Float(in_) / Float(length)), j = (g[k] + in_) & mask
                            oL += dl[j] * win; oR += dr[j] * win
                        }
                    }
                }
                more.pos += 1
                let m = a * more.fade
                l[i] = mixf(l[i], oL * 0.75, m); r[i] = mixf(r[i], oR * 0.75, m)
            }

        case .brake:
            // The record stops: the reading falls behind as it slows, and its pitch falls with it.
            let beats = FXTables.brakeBeats[FXTables.step(param, FXTables.brakeBeats.count)]
            // It has fallen behind by half of that time when it stops: what comes in is kept from the press on.
            let long = min(Double(FXProcessor.brakeRoom) * 1.9, Double(beats * beatLen))
            for i in 0..<n {
                let a = amt.next(amount), on = amount > 0.05
                if on, !more.held { more.held = true; more.speed = 1; more.read = 0; more.pos = 0 }
                if !on, more.held, a < 0.02 { more.held = false }
                take(l[i], r[i])
                guard more.held else { continue }
                if more.pos < FXProcessor.brakeRoom { brakeL[more.pos] = l[i]; brakeR[more.pos] = r[i]; more.pos += 1 }
                let at = more.read
                more.speed = max(0, more.speed - 1 / long)
                more.read += more.speed
                var oL: Float = 0, oR: Float = 0
                if more.speed > 0 {
                    let j = min(FXProcessor.brakeRoom - 2, Int(at)), f = Float(at - Double(j)), g = min(1, Float(more.speed) * 8)
                    let k = min(j + 1, more.pos - 1)
                    oL = (brakeL[j] + (brakeL[k] - brakeL[j]) * f) * g; oR = (brakeR[j] + (brakeR[k] - brakeR[j]) * f) * g
                }
                l[i] = mixf(l[i], oL, a); r[i] = mixf(r[i], oR, a)
            }

        case .reverse:
            let beats = FXTables.turnBeats[FXTables.step(param, FXTables.turnBeats.count)]
            let len = max(256, min(FXProcessor.size / 2 - 8, Int(beats * beatLen)))
            for i in 0..<n {
                let a = amt.next(amount)
                let s = grid(beat + Double(i) * clock.beatsPerSample, beats).step
                if s != more.step || more.pos >= more.len { more.step = s; more.start = w; more.pos = 0; more.len = min(len, max(1, heard)) }
                let j = (more.start - 1 - more.pos) & mask, win = edge(more.pos, more.len)
                let oL = dl[j] * win, oR = dr[j] * win
                more.pos += 1
                take(l[i], r[i])
                l[i] = mixf(l[i], oL, a); r[i] = mixf(r[i], oR, a)
            }

        case .scatter:
            // Each step is left alone or thrown: an earlier one, backwards, at half or double speed, or stuttered.
            let beats = FXTables.scatterBeats[FXTables.step(param, FXTables.scatterBeats.count)]
            let len = max(128, min(FXProcessor.size / 10, Int(beats * beatLen)))
            for i in 0..<n {
                let a = amt.next(amount)
                let s = grid(beat + Double(i) * clock.beatsPerSample, beats).step
                if s != more.step {
                    more.step = s; more.pos = 0; more.len = len
                    more.changed = a > 0.01 && FXTables.chance(s, 1) < a * 0.95 && heard > len * 9
                    more.rate = 1; more.loop = len; more.from = w - len * (1 + Int(FXTables.chance(s, 2) * 7))
                    switch Int(FXTables.chance(s, 3) * 5) {
                    case 0: break
                    case 1: more.rate = -1; more.from = w - 1
                    case 2: more.rate = 0.5
                    case 3: more.rate = 2; more.from = w - len * 2 * (1 + Int(FXTables.chance(s, 2) * 3))
                    default: more.loop = max(64, len / (FXTables.chance(s, 4) < 0.5 ? 4 : 3)); more.from = w - len
                    }
                }
                more.fade += ((more.changed ? 1 : 0) - more.fade) * 0.02
                let k = more.pos % more.loop
                let x = Float(k) * more.rate, i0 = Int(x.rounded(.down)), f = x - Float(i0)
                let win = more.pos < more.len ? edge(k, min(more.loop, more.len)) : 0
                let oL = mixf(dl[(more.from + i0) & mask], dl[(more.from + i0 + 1) & mask], f) * win
                let oR = mixf(dr[(more.from + i0) & mask], dr[(more.from + i0 + 1) & mask], f) * win
                more.pos += 1
                take(l[i], r[i])
                l[i] = mixf(l[i], oL, more.fade); r[i] = mixf(r[i], oR, more.fade)
            }

        case .tape:
            // An old cassette: it wavers, it is dull, it hisses and crackles while something plays.
            let cut = 1 - expf(-2 * .pi * (12000 - amount * 9000) / sr), rel = 1 - expf(-1 / (0.25 * sr))
            for i in 0..<n {
                let a = amt.next(amount)
                more.phase += 0.55 / sr; if more.phase >= 1 { more.phase -= 1 }
                more.phase2 += 6.3 / sr; if more.phase2 >= 1 { more.phase2 -= 1 }
                let x = max(abs(l[i]), abs(r[i]))
                more.env = max(x, more.env + (x - more.env) * rel)
                take(l[i], r[i])
                if a < 0.01 { continue }
                let depth = a * (0.3 + param)
                let waver = (1 + sinf(2 * .pi * more.phase)) * 0.0022 * depth + (1 + sinf(2 * .pi * more.phase2)) * 0.00012 * depth
                let d = waver * sr + 1
                if more.noise.next() > 1 - 0.00035 * param * a { more.crackle = more.noise.next() }
                more.crackle *= 0.82
                let dirt = (more.noise.next() * 0.012 * param + more.crackle * 0.5) * a * min(1, more.env * 4)
                let drive = 1 + a * 2.5, back = 1 / (1 + a * 1.4)
                more.lpL += (fastTanh(tap(dl, d) * drive) * back - more.lpL) * cut
                more.lpR += (fastTanh(tap(dr, d) * drive) * back - more.lpR) * cut
                l[i] = more.lpL + dirt; r[i] = more.lpR + dirt * 0.8
            }

        case .orbit:
            // The sound walks round your head: the far ear hears it later, softer and duller, and behind you it dims.
            let len = FXTables.orbitBeats[FXTables.step(param, FXTables.orbitBeats.count)]
            for i in 0..<n {
                let a = amt.next(amount)
                let angle = 2 * Float.pi * grid(beat + Double(i) * clock.beatsPerSample, len).phase
                let side = sinf(angle), behind = 0.5 - 0.5 * cosf(angle)
                let mid = (l[i] + r[i]) * 0.5, wide = (l[i] - r[i]) * 0.25
                dl[w] = mid + wide; dr[w] = mid - wide
                w = (w + 1) & mask
                let late = 0.0006 * sr
                let xL = tap(dl, 1 + max(0, side) * late), xR = tap(dr, 1 + max(0, -side) * late)
                let cL = 1 - 0.75 * max(0, side) - 0.2 * behind, cR = 1 - 0.75 * max(0, -side) - 0.2 * behind
                more.lpL += (xL - more.lpL) * max(0.06, cL * cL); more.lpR += (xR - more.lpR) * max(0.06, cR * cR)
                let gL = 1 - 0.65 * max(0, side) - 0.15 * behind, gR = 1 - 0.65 * max(0, -side) - 0.15 * behind
                l[i] = mixf(l[i], more.lpL * gL * 1.15, a); r[i] = mixf(r[i], more.lpR * gR * 1.15, a)
            }

        default: break
        }
    }
}
