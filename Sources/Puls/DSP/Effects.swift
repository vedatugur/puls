import Foundation
import Accelerate

/// The effects an FX slot can hold. Each has one main AMOUNT knob and one secondary knob.
enum FXType: Int, CaseIterable, Codable {
    case filter, delay, reverb, flanger, phaser, chorus, gater, crush, beatRepeat, drive, pitch, eq, compressor, limiter, duck
    // Kept by number in projects: new ones go at the end.
    case wah, talk, wobble, strings, shimmer, climb, freeze, brake, reverse, scatter, tape, orbit, vowel

    /// How the menu lays them out.
    static let groups: [(String, [FXType])] = [
        ("Colour", [.filter, .eq, .drive, .crush, .tape, .wah, .talk, .vowel]),
        ("Space", [.delay, .reverb, .shimmer, .climb, .strings]),
        ("Movement", [.flanger, .phaser, .chorus, .wobble, .orbit, .pitch]),
        ("Beat", [.gater, .beatRepeat, .reverse, .scatter, .freeze, .brake]),
        ("Level", [.compressor, .limiter, .duck]),
    ]

    /// Works on what has just played, so it takes that in while it is switched off.
    var listens: Bool { self == .beatRepeat || self == .freeze || self == .brake || self == .reverse || self == .scatter }
    /// Takes hold of the sound for as long as it is on.
    var holds: Bool { self == .beatRepeat || self == .freeze || self == .brake }

    var name: String {
        switch self {
        case .filter: "FILTER"
        case .delay: "DELAY"
        case .reverb: "REVERB"
        case .flanger: "FLANGER"
        case .phaser: "PHASER"
        case .chorus: "CHORUS"
        case .gater: "GATER"
        case .crush: "CRUSH"
        case .beatRepeat: "REPEAT"
        case .drive: "DRIVE"
        case .pitch: "PITCH"
        case .eq: "EQ"
        case .compressor: "COMP"
        case .limiter: "LIMIT"
        case .duck: "DUCK"
        case .wah: "WAH"
        case .talk: "TALK"
        case .wobble: "WOBBLE"
        case .strings: "STRINGS"
        case .shimmer: "SHIMMER"
        case .climb: "CLIMB"
        case .freeze: "FREEZE"
        case .brake: "BRAKE"
        case .reverse: "REVERSE"
        case .scatter: "SCATTER"
        case .tape: "TAPE"
        case .orbit: "ORBIT"
        case .vowel: "VOWEL"
        }
    }

    /// What the secondary knob does for this effect.
    /// One sentence on what the effect does and what its two knobs are, for the tooltip.
    var hint: String {
        switch self {
        case .filter: "FILTER: thins the sound out. AMOUNT is off in the middle; left is a low-pass (muffled), right a high-pass (thin). RESO brings out the cut-off point."
        case .delay: "DELAY: echoes the sound in time with the tempo. AMOUNT is how much echo, TIME the spacing."
        case .reverb: "REVERB: puts the sound in a room. AMOUNT is how much, SIZE how big the room is."
        case .flanger: "FLANGER: a sweeping, jet-like sound. AMOUNT is how much, the other knob the sweep speed."
        case .phaser: "PHASER: a turning, rippling sound. AMOUNT is how much, RATE the speed."
        case .chorus: "CHORUS: thickens and widens the sound. AMOUNT is how much, the other knob the speed."
        case .gater: "GATER: chops the sound in time with the tempo. AMOUNT is how deep the cut is, TIME the speed."
        case .crush: "CRUSH: breaks the sound up like an old machine. AMOUNT is how much, the other knob how coarse."
        case .beatRepeat: "REPEAT (stutter): the moment you press HOLD it catches the slice that just played and plays it again and again until you let go. TIME is the length of the slice (1/4 to 1/32), AMOUNT how much of the repeat is heard. Used in builds and transitions."
        case .drive: "DRIVE: distorts and hardens the sound. AMOUNT is how much, the other knob the tone."
        case .pitch: "PITCH: moves the sound up or down in pitch without changing its speed. SHIFT is how far, in semitones (centre is no shift, up to an octave either way); AMOUNT is how much of the shifted sound replaces the original."
        case .eq: "EQ: makes one band of the sound louder or quieter. AMOUNT is flat in the middle; left cuts the band (down to −24 dB), right lifts it (up to +12 dB). FREQ is where the band is, from 40 Hz (the deep low end) to 16 kHz (the air). Three EQs in one unit make a three-band equalizer."
        case .compressor: "COMP (compressor): evens out the loud and the quiet, so the sound sits steady and fuller. AMOUNT is how much (it squeezes harder and makes up the level it took); SPEED is how fast it grabs and lets go: slow glues the sound together, fast catches every hit."
        case .limiter: "LIMIT (limiter): nothing gets past the ceiling. GAIN makes the sound louder going in (up to +18 dB) while the peaks are held down; CEILING is the highest it may go (−12 dB to 0 dB)."
        case .duck: "DUCK (sidechain): dips this channel on every kick of the drums, so a bass or a pad makes room for the kick, or pumps with it. AMOUNT is how deep the dip is (up to −24 dB); RELEASE how long it takes to come back (40 ms to 600 ms)."
        case .wah: "WAH: every note says wah, the louder the wider. AMOUNT is how much, SENS how little it takes to open it."
        case .talk: "TALK: the sound speaks, a new vowel on each step of the beat. AMOUNT is how much, TIME how fast it talks."
        case .wobble: "WOBBLE: a filter opens and closes with the beat. AMOUNT is how much, TIME the length of one swing."
        case .strings: "STRINGS: five strings beside the sound, like a sitar's, ring along when it hits their notes. AMOUNT is how loud they ring, NOTE what they are tuned to."
        case .shimmer: "SHIMMER: a room whose echo rises by an octave again and again, like a choir far above. AMOUNT is how much, SIZE how long it stays."
        case .climb: "CLIMB: echoes that go up (or down) a stair, each one a step from the last. AMOUNT is how many, STEP how far apart in semitones."
        case .freeze: "FREEZE: HOLD stops time: the moment that just played hangs in the air until you let go, and you can go on over it from another channel. SIZE is how fine the grains are."
        case .brake: "BRAKE: HOLD stops the record: it slows down and sinks to a halt. TIME is how long that takes, from a beat to 16 bars. Let go and the music is back, on the beat."
        case .reverse: "REVERSE: each slice plays backwards, on the beat. AMOUNT is how much of it is heard, TIME the length of a slice."
        case .scatter: "SCATTER: throws the beat about: steps come back early, backwards, at half or double speed, or stutter. AMOUNT is how many of them, TIME their length. The pattern comes round every four bars."
        case .tape: "TAPE: an old cassette: it wavers, dulls and hisses. AMOUNT is how much, AGE how worn it is."
        case .orbit: "ORBIT: the sound walks round your head (best on headphones). AMOUNT is how much, TIME how long one round takes."
        case .vowel: "VOWEL: the sound says the vowel you choose. AMOUNT is how much; VOWEL slides from A through E, I and O to U, and the keys under it go straight to one."
        }
    }

    var paramName: String {
        switch self {
        case .filter: "RESO"
        case .delay, .gater, .beatRepeat: "TIME"
        case .reverb, .shimmer, .freeze: "SIZE"
        case .talk, .wobble, .brake, .reverse, .scatter, .orbit: "TIME"
        case .wah: "SENS"
        case .vowel: "VOWEL"
        case .strings: "NOTE"
        case .climb: "STEP"
        case .tape: "AGE"
        case .flanger, .phaser, .chorus: "RATE"
        case .crush: "RATE"
        case .drive: "TONE"
        case .pitch: "SHIFT"
        case .eq: "FREQ"
        case .compressor: "SPEED"
        case .limiter: "CEILING"
        case .duck: "RELEASE"
        }
    }

    /// Readable value of the secondary knob.
    func paramText(_ p: Float) -> String {
        switch self {
        case .delay: return FXTables.delayNames[FXTables.step(p, FXTables.delayBeats.count)]
        case .gater: return FXTables.gateNames[FXTables.step(p, FXTables.gateBeats.count)]
        case .beatRepeat: return FXTables.repeatNames[FXTables.step(p, FXTables.repeatBeats.count)]
        case .pitch:
            let semis = Int(FXTables.semitones(p))
            return semis == 0 ? "0 st" : String(format: "%+d st", semis)
        case .eq:
            let hz = FXTables.eqHz(p).rounded()
            return hz < 1000 ? "\(Int(hz)) Hz" : String(format: "%.1f kHz", hz / 1000)
        case .compressor:
            let ms = FXTables.compAttack(p) * 1000
            return ms < 10 ? String(format: "%.1f ms", ms) : "\(Int(ms.rounded())) ms"
        case .limiter: return String(format: "%.1f dB", FXTables.limitCeilingDB(p))
        case .talk, .wobble: return FXTables.sweepNames[FXTables.step(p, FXTables.sweepBeats.count)]
        case .brake: return FXTables.brakeNames[FXTables.step(p, FXTables.brakeBeats.count)]
        case .reverse: return FXTables.turnNames[FXTables.step(p, FXTables.turnBeats.count)]
        case .scatter: return FXTables.scatterNames[FXTables.step(p, FXTables.scatterBeats.count)]
        case .orbit: return FXTables.orbitNames[FXTables.step(p, FXTables.orbitBeats.count)]
        case .vowel: return FXTables.vowelText(p)
        case .strings: return FXTables.noteNames[FXTables.step(p, 12)]
        case .climb: return String(format: "%+d st", Int(FXTables.climbSteps[FXTables.step(p, FXTables.climbSteps.count)]))
        case .freeze: return "\(Int((FXTables.freezeSeconds(p) * 1000).rounded())) ms"
        case .duck: return "\(Int((FXTables.duckRelease(p) * 1000).rounded())) ms"
        default: return "\(Int(p * 100))"
        }
    }

    /// Readable value of the AMOUNT knob: the EQ says its boost or cut, the others a number.
    func amountText(_ a: Float) -> String {
        switch self {
        case .eq:
            let db = FXTables.eqDB(a)
            return db == 0 ? "FLAT" : String(format: "%+.1f dB", db)
        case .compressor: return a < 0.01 ? "OFF" : String(format: "%.0f dB", FXTables.compThresholdDB(a))
        case .limiter: return String(format: "+%.1f dB", FXTables.limitGainDB(a))
        case .duck: return a < 0.01 ? "OFF" : String(format: "%.0f dB", FXTables.duckDB(a))
        default: return "\(Int((a * 100).rounded()))"
        }
    }
}

enum FXTables {
    /// The pitch effect's knob as whole semitones: the middle is none, the ends an octave down and up.
    static func semitones(_ p: Float) -> Float { ((p - 0.5) * 24).rounded() }
    /// The EQ's AMOUNT in decibels: flat in the middle (a little dead zone around it), −24 at the left
    /// end, +12 at the right: a cut has to be able to take a band away, a boost seldom needs as much.
    static func eqDB(_ a: Float) -> Float {
        let d = a - 0.5
        if abs(d) < 0.02 { return 0 }
        return d < 0 ? (d + 0.02) / 0.48 * 24 : (d - 0.02) / 0.48 * 12
    }
    /// The compressor's AMOUNT as where it starts to squeeze (0 to −36 dB), and its SPEED as how fast it
    /// grabs (30 ms slow to 0.5 ms fast) and lets go (400 ms to 60 ms). It squeezes at 4:1.
    static let compRatio: Float = 4
    static func compThresholdDB(_ a: Float) -> Float { -36 * min(1, max(0, a)) }
    static func compAttack(_ p: Float) -> Float { 0.030 * powf(0.0005 / 0.030, min(1, max(0, p))) }
    static func compRelease(_ p: Float) -> Float { 0.4 * powf(0.06 / 0.4, min(1, max(0, p))) }
    /// The limiter's GAIN going in (0 to +18 dB) and its CEILING (−12 dB to 0 dB).
    static func limitGainDB(_ a: Float) -> Float { 18 * min(1, max(0, a)) }
    static func limitCeilingDB(_ p: Float) -> Float { -12 + 12 * min(1, max(0, p)) }
    /// The duck's dip (0 to −24 dB) and how long it takes to come back (40 ms to 600 ms).
    static func duckDB(_ a: Float) -> Float { -24 * min(1, max(0, a)) }
    static func duckRelease(_ p: Float) -> Float { 0.04 * powf(0.6 / 0.04, min(1, max(0, p))) }
    /// The EQ's FREQ knob: 40 Hz to 16 kHz, evenly by octaves.
    static func eqHz(_ p: Float) -> Float { 40 * powf(16000 / 40, min(1, max(0, p))) }
    static let delayBeats: [Float] = [0.25, 0.5, 0.75, 1, 1.5, 2, 3, 4]
    static let delayNames = ["1/16", "1/8", "3/16", "1/4", "3/8", "1/2", "3/4", "1/1"]
    static let gateBeats: [Float] = [1, 0.5, 0.25, 0.125]
    static let gateNames = ["1/4", "1/8", "1/16", "1/32"]
    static let repeatBeats: [Float] = [1, 0.5, 0.25, 0.125]
    static let repeatNames = ["1/4", "1/8", "1/16", "1/32"]

    @inline(__always) static func step(_ p: Float, _ count: Int) -> Int {
        min(count - 1, max(0, Int(p * Float(count))))
    }
}

/// Tempo and beat position for one render block, shared by everything that follows the beat.
struct BeatClock {
    var sr: Float = 48000
    var bpm: Float = 120
    /// Beat position at the first sample of the block.
    var beat: Double = 0
    var beatsPerSample: Double = 120.0 / 60.0 / 48000.0
    /// Beats since the transport was last reset. Unlike `beat` it never jumps when a deck
    /// loops or seeks, so anything scheduled ahead of time is timed against this.
    var transport: Double = 0
    /// Where in this block the drum machine's kicks strike (samples from its start), -1 for none: the
    /// DUCK effect dips on them.
    var kicks: (Int, Int, Int, Int) = (-1, -1, -1, -1)
}

final class Freeverb {
    static let combTuning = [1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617]
    static let apTuning = [556, 441, 341, 225]
    let combBuf: [UnsafeMutablePointer<Float>]
    let combLen: [Int]
    var combIdx = [Int](repeating: 0, count: 16)
    var combStore = [Float](repeating: 0, count: 16)
    let apBuf: [UnsafeMutablePointer<Float>]
    let apLen: [Int]
    var apIdx = [Int](repeating: 0, count: 8)

    init(sr: Float) {
        let scale = sr / 44100
        var cb = [UnsafeMutablePointer<Float>](), cl = [Int]()
        for ch in 0..<2 {
            for t in Freeverb.combTuning {
                let len = Int(Float(t + ch * 23) * scale)
                cb.append(allocFloats(len)); cl.append(len)
            }
        }
        var ab = [UnsafeMutablePointer<Float>](), al = [Int]()
        for ch in 0..<2 {
            for t in Freeverb.apTuning {
                let len = Int(Float(t + ch * 23) * scale)
                ab.append(allocFloats(len)); al.append(len)
            }
        }
        combBuf = cb; combLen = cl; apBuf = ab; apLen = al
    }

    deinit {
        combBuf.forEach { $0.deallocate() }
        apBuf.forEach { $0.deallocate() }
    }

    func clear() {
        for i in 0..<16 { combBuf[i].update(repeating: 0, count: combLen[i]); combStore[i] = 0 }
        for i in 0..<8 { apBuf[i].update(repeating: 0, count: apLen[i]) }
    }

    func process(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int, wet: Float, size: Float) {
        let feedback = 0.7 + size * 0.28
        let damp: Float = 0.25
        combIdx.withUnsafeMutableBufferPointer { ci in
            combStore.withUnsafeMutableBufferPointer { cs in
                apIdx.withUnsafeMutableBufferPointer { ai in
                    for i in 0..<n {
                        let input = (l[i] + r[i]) * 0.015
                        var outL: Float = 0, outR: Float = 0
                        for c in 0..<16 {
                            let buf = combBuf[c]
                            let idx = ci[c]
                            let y = buf[idx]
                            let st = y * (1 - damp) + cs[c] * damp
                            cs[c] = st
                            buf[idx] = input + st * feedback
                            ci[c] = idx + 1 == combLen[c] ? 0 : idx + 1
                            if c < 8 { outL += y } else { outR += y }
                        }
                        for a in 0..<8 {
                            let buf = apBuf[a]
                            let idx = ai[a]
                            let bufOut = buf[idx]
                            let x = a < 4 ? outL : outR
                            let y = bufOut - x
                            buf[idx] = x + bufOut * 0.5
                            ai[a] = idx + 1 == apLen[a] ? 0 : idx + 1
                            if a < 4 { outL = y } else { outR = y }
                        }
                        l[i] += outL * wet
                        r[i] += outR * wet
                    }
                }
            }
        }
    }
}

/// One effect instance for one channel. All memory is allocated up front.
final class FXProcessor {
    static let size = 1 << 18
    static let mask = size - 1

    let dl = allocFloats(FXProcessor.size)
    let dr = allocFloats(FXProcessor.size)
    /// What BRAKE plays ever slower, for up to 16 bars. The system gives the memory only where it is written.
    static let brakeRoom = 1 << 21
    let brakeL = calloc(FXProcessor.brakeRoom, 4)!.assumingMemoryBound(to: Float.self)
    let brakeR = calloc(FXProcessor.brakeRoom, 4)!.assumingMemoryBound(to: Float.self)
    var w = 0
    var current: FXType = .filter
    var sr: Float
    let reverb: Freeverb

    var amt = Smooth(0, ms: 15)
    private var lfo: Float = 0
    private var svfL = SVF(), svfR = SVF()
    var dTime: Float = 12000
    private var fbLpL: Float = 0, fbLpR: Float = 0
    private var apL = [Float](repeating: 0, count: 6), apR = [Float](repeating: 0, count: 6)
    private var phFbL: Float = 0, phFbR: Float = 0
    private var gate: Float = 1
    private var holdL: Float = 0, holdR: Float = 0, holdCount: Float = 0
    private var repOn = false, repStart = 0, repLen = 1, repPos = 0
    /// How many samples in a row the repeat has taken in while waiting; it needs a slice's worth before it can repeat.
    var heard = 0
    /// Where the pitch effect's two reading heads are in their sweep (0...1).
    private var pitchPhase: Float = 0
    private var toneL: Float = 0, toneR: Float = 0
    private var eqL = Biquad(), eqR = Biquad()
    private var eqDB: Float = 0, eqHz: Float = 0
    /// Where the band is, in octaves, glided towards the knob: a band that jumps from the top to the bottom
    /// in one step makes the filter ring.
    private var eqOctave: Float = -1
    /// The compressor's and the limiter's level followers.
    private var compEnv: Float = 0, limitEnv: Float = 0
    /// Where the chunk being worked on starts in the block, in samples.
    private var offset = 0
    /// How far the duck is dipped now (0 open, 1 fully down), and the samples left of its fall.
    private var duckDip: Float = 0, duckFalling = 0

    var more = MoreFXState()
    /// Room for one chunk (64) of what goes into the shimmer's room, and what went in.
    let roomL = allocFloats(64), roomR = allocFloats(64), dryL = allocFloats(64), dryR = allocFloats(64)

    init(sr: Float) {
        self.sr = sr
        reverb = Freeverb(sr: sr)
        amt = Smooth(0, ms: 15, sr: sr)
    }

    deinit { for p in [dl, dr, roomL, roomR, dryL, dryR] { p.deallocate() }; free(brakeL); free(brakeR) }

    private func reset() {
        dl.update(repeating: 0, count: FXProcessor.size)
        dr.update(repeating: 0, count: FXProcessor.size)
        reverb.clear()
        svfL.reset(); svfR.reset()
        for i in 0..<6 { apL[i] = 0; apR[i] = 0 }
        phFbL = 0; phFbR = 0; fbLpL = 0; fbLpR = 0
        repOn = false; holdCount = 0; toneL = 0; toneR = 0; gate = 1; heard = 0
        pitchPhase = 0
        eqL.reset(); eqR.reset(); eqDB = 0; eqHz = 0; eqOctave = -1
        compEnv = 0; limitEnv = 0; duckDip = 0; duckFalling = 0
        more = MoreFXState()
    }

    /// An effect that works on the last moment (a repeat, a freeze) still takes in what passes, so that pressing ON repeats the
    /// last slice of what was actually playing rather than silence or something old.
    func listen(_ type: FXType, _ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int) {
        if current != type { current = type; reset() }
        repOn = false
        more.held = false; more.fade = 0
        for i in 0..<n {
            dl[w] = l[i]; dr[w] = r[i]
            w = (w + 1) & FXProcessor.mask
        }
        heard = min(FXProcessor.size, heard + n)
    }

    @inline(__always) func tap(_ buf: UnsafeMutablePointer<Float>, _ delay: Float) -> Float {
        let pos = Float(w) - delay
        let ip = Int(pos.rounded(.down))
        let fr = pos - Float(ip)
        let a = buf[ip & FXProcessor.mask], b = buf[(ip + 1) & FXProcessor.mask]
        return a + (b - a) * fr
    }

    func process(_ type: FXType, _ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int,
                 amount: Float, param: Float, clock: BeatClock) {
        if type != current { current = type; reset() }
        sr = clock.sr
        var done = 0
        while done < n {
            let m = min(64, n - done)
            let beat = clock.beat + Double(done) * clock.beatsPerSample
            offset = done
            chunk(l + done, r + done, m, amount: amount, param: param, clock: clock, beat: beat)
            done += m
        }
    }

    private func chunk(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int,
                       amount: Float, param: Float, clock: BeatClock, beat: Double) {
        let mask = FXProcessor.mask
        switch current {
        case .duck:
            // On a kick the level falls to the dip in 3 ms (no click), then comes back exponentially.
            let k = clock.kicks
            let fall = max(1, Int(0.003 * sr))
            let back = 1 - expf(-1 / (FXTables.duckRelease(param) * sr))
            for i in 0..<n {
                let at = offset + i
                if at == k.0 || at == k.1 || at == k.2 || at == k.3 { duckFalling = fall }
                if duckFalling > 0 { duckDip += (1 - duckDip) / Float(duckFalling); duckFalling -= 1 } else { duckDip -= duckDip * back }
                let depth = 1 - dbToLin(FXTables.duckDB(amt.next(amount)))
                let g = 1 - depth * duckDip
                l[i] *= g; r[i] *= g
            }

        case .compressor:
            // A level follower on the louder side; above the threshold the level is turned down at 4:1,
            // and half of what the loudest sound loses is given back to all of it.
            let att = 1 - expf(-1 / (FXTables.compAttack(param) * sr)), rel = 1 - expf(-1 / (FXTables.compRelease(param) * sr))
            for i in 0..<n {
                let a = amt.next(amount)
                let x = max(abs(l[i]), abs(r[i]))
                compEnv += (x - compEnv) * (x > compEnv ? att : rel)
                guard a >= 0.01 else { continue }
                let threshold = FXTables.compThresholdDB(a)
                let level = 20 * log10f(max(compEnv, 1e-6))
                let over = level - threshold
                let cut = over > 0 ? over * (1 - 1 / FXTables.compRatio) : 0
                let g = dbToLin(-cut - threshold * (1 - 1 / FXTables.compRatio) * 0.5)
                l[i] *= g; r[i] *= g
            }

        case .limiter:
            // Instant on the way up, so no peak gets past; a tenth of a second to let go.
            let rel = 1 - expf(-1 / (0.1 * sr))
            let ceiling = dbToLin(FXTables.limitCeilingDB(param))
            for i in 0..<n {
                let gain = dbToLin(FXTables.limitGainDB(amt.next(amount)))
                let x = l[i] * gain, y = r[i] * gain
                let peak = max(abs(x), abs(y))
                limitEnv = peak > limitEnv ? peak : limitEnv + (peak - limitEnv) * rel
                let g = limitEnv > ceiling ? ceiling / limitEnv : 1
                l[i] = x * g; r[i] = y * g
            }

        case .eq:
            // One bell-shaped band, as wide as about an octave and a half.
            let a = amt.next(amount)
            for _ in 1..<n { _ = amt.next(amount) }
            let db = FXTables.eqDB(a)
            let want = log2f(min(FXTables.eqHz(param), sr * 0.45))
            eqOctave = eqOctave < 0 ? want : eqOctave + (want - eqOctave) * 0.25
            let hz = (powf(2, eqOctave) * 10).rounded() / 10
            if db == 0 { eqDB = 0; return }
            if db != eqDB || hz != eqHz {
                eqL.setPeak(hz, q: 0.9, gainDB: db, sr: sr); eqR.setPeak(hz, q: 0.9, gainDB: db, sr: sr)
                eqDB = db; eqHz = hz
            }
            for i in 0..<n { l[i] = eqL.process(l[i]); r[i] = eqR.process(r[i]) }

        case .filter:
            let a = amt.next(amount)
            for _ in 1..<n { _ = amt.next(amount) }
            let d = a - 0.5
            if abs(d) < 0.02 { return }
            let q = 0.7 + param * 7
            if d < 0 {
                let t = min(1, -d / 0.48)
                let f = 20000 * powf(80.0 / 20000.0, t)
                svfL.set(f, q: q, sr: sr); svfR.set(f, q: q, sr: sr)
                for i in 0..<n { l[i] = svfL.lowpass(l[i]); r[i] = svfR.lowpass(r[i]) }
            } else {
                let t = min(1, d / 0.48)
                let f = 20 * powf(8000.0 / 20.0, t)
                svfL.set(f, q: q, sr: sr); svfR.set(f, q: q, sr: sr)
                for i in 0..<n { l[i] = svfL.highpass(l[i]); r[i] = svfR.highpass(r[i]) }
            }

        case .delay:
            let beats = FXTables.delayBeats[FXTables.step(param, FXTables.delayBeats.count)]
            let target = min(Float(FXProcessor.size - 8), beats * 60 / max(clock.bpm, 30) * sr)
            for i in 0..<n {
                let a = amt.next(amount)
                dTime += (target - dTime) * 0.0004
                let oL = tap(dl, dTime), oR = tap(dr, dTime)
                fbLpL += (oL - fbLpL) * 0.45
                fbLpR += (oR - fbLpR) * 0.45
                let fb = 0.3 + 0.55 * a
                let send = a > 0.01 ? (l[i] + r[i]) * 0.5 : 0
                dl[w] = send + fbLpR * fb
                dr[w] = fbLpL * fb
                w = (w + 1) & mask
                l[i] += oL * a
                r[i] += oR * a
            }

        case .reverb:
            let a = amt.next(amount)
            for _ in 1..<n { _ = amt.next(amount) }
            reverb.process(l, r, n, wet: a * 1.4, size: param)

        case .flanger:
            let rate = 0.05 * powf(100, param)
            let inc = rate / sr
            for i in 0..<n {
                let a = amt.next(amount)
                lfo += inc; if lfo >= 1 { lfo -= 1 }
                let s = sinf(2 * .pi * lfo)
                let dL = (0.0035 + 0.0028 * s) * sr
                let dR = (0.0035 - 0.0028 * s) * sr
                let oL = tap(dl, dL), oR = tap(dr, dR)
                dl[w] = l[i] + oL * 0.65
                dr[w] = r[i] + oR * 0.65
                w = (w + 1) & mask
                l[i] += oL * a * 0.8
                r[i] += oR * a * 0.8
            }

        case .chorus:
            let rate = 0.15 * powf(20, param)
            let inc = rate / sr
            for i in 0..<n {
                let a = amt.next(amount)
                lfo += inc; if lfo >= 1 { lfo -= 1 }
                dl[w] = l[i]; dr[w] = r[i]
                w = (w + 1) & mask
                var oL: Float = 0, oR: Float = 0
                for v in 0..<3 {
                    let ph = lfo + Float(v) / 3
                    let d = (0.016 + 0.006 * sinf(2 * .pi * ph)) * sr
                    let d2 = (0.019 + 0.006 * cosf(2 * .pi * ph)) * sr
                    oL += tap(dl, d); oR += tap(dr, d2)
                }
                l[i] = l[i] * (1 - a * 0.3) + oL * a * 0.4
                r[i] = r[i] * (1 - a * 0.3) + oR * a * 0.4
            }

        case .phaser:
            let rate = 0.05 * powf(80, param)
            lfo += rate / sr * Float(n); if lfo >= 1 { lfo -= 1 }
            let a = amt.next(amount)
            for _ in 1..<n { _ = amt.next(amount) }
            let sweepL = 300 * powf(10, 0.5 + 0.5 * sinf(2 * .pi * lfo))
            let sweepR = 300 * powf(10, 0.5 + 0.5 * sinf(2 * .pi * (lfo + 0.25)))
            let tL = tanf(.pi * min(sweepL, sr * 0.4) / sr), tR = tanf(.pi * min(sweepR, sr * 0.4) / sr)
            let cL = (tL - 1) / (tL + 1), cR = (tR - 1) / (tR + 1)
            apL.withUnsafeMutableBufferPointer { zl in
                apR.withUnsafeMutableBufferPointer { zr in
                    for i in 0..<n {
                        var xl = l[i] + phFbL * 0.6, xr = r[i] + phFbR * 0.6
                        for s in 0..<6 {
                            let yl = cL * xl + zl[s]; zl[s] = xl - cL * yl; xl = yl
                            let yr = cR * xr + zr[s]; zr[s] = xr - cR * yr; xr = yr
                        }
                        phFbL = xl; phFbR = xr
                        l[i] += xl * a
                        r[i] += xr * a
                    }
                }
            }

        case .gater:
            let len = Double(FXTables.gateBeats[FXTables.step(param, FXTables.gateBeats.count)])
            for i in 0..<n {
                let a = amt.next(amount)
                let b = beat + Double(i) * clock.beatsPerSample
                let ph = (b / len) - (b / len).rounded(.down)
                let target: Float = ph < 0.5 ? 1 : 0
                gate += (target - gate) * 0.02
                let g = 1 - a * (1 - gate)
                l[i] *= g; r[i] *= g
            }

        case .crush:
            for i in 0..<n {
                let a = amt.next(amount)
                if a < 0.01 { continue }
                let levels = powf(2, 16 - a * 13)
                let factor = 1 + param * 39 * a
                holdCount += 1
                if holdCount >= factor {
                    holdCount -= factor
                    holdL = (l[i] * levels).rounded() / levels
                    holdR = (r[i] * levels).rounded() / levels
                }
                l[i] = holdL; r[i] = holdR
            }

        case .beatRepeat:
            // Switching the slot on catches the slice that just went by and repeats it until the slot is
            // switched off. While it is off the unit keeps listening (see `listen`), so the slice is
            // there the moment ON is pressed. AMOUNT is how much of the repeat is heard, TIME its length.
            let beats = FXTables.repeatBeats[FXTables.step(param, FXTables.repeatBeats.count)]
            let len = max(64, min(FXProcessor.size / 2, Int(beats * 60 / max(clock.bpm, 30) * sr)))
            for i in 0..<n {
                let a = amt.next(amount)
                // With AMOUNT at nothing the slot only listens, so a script can leave it on and bring the
                // repeat in by raising AMOUNT. And with nothing heard yet (the unit was only just switched
                // in) a slice is taken first, then repeated.
                let engaged = amount > 0.05
                if engaged && !repOn && heard >= len { repOn = true; repStart = w - len; repPos = 0; repLen = len }
                if !engaged && repOn && a < 0.02 { repOn = false; heard = 0 }
                if repOn {
                    repLen = len
                    if repPos >= repLen { repPos = 0 }
                    let idx = (repStart + repPos) & mask
                    let edge = Float(min(repPos, repLen - repPos))
                    let win = min(1, edge / 96)
                    let mixv = min(1, a * 1.6)
                    l[i] = l[i] * (1 - mixv) + dl[idx] * win * mixv
                    r[i] = r[i] * (1 - mixv) + dr[idx] * win * mixv
                    repPos += 1
                } else {
                    dl[w] = l[i]; dr[w] = r[i]
                    w = (w + 1) & mask
                    heard = min(FXProcessor.size, heard + 1)
                }
            }

        case .drive:
            let cutoff = 900 * powf(20, param)
            let c = 1 - expf(-2 * .pi * min(cutoff, sr * 0.45) / sr)
            for i in 0..<n {
                let a = amt.next(amount)
                if a < 0.01 { continue }
                let pre = 1 + a * 24
                let comp = 1 / (1 + a * 2.2)
                toneL += (fastTanh(l[i] * pre) * comp - toneL) * c
                toneR += (fastTanh(r[i] * pre) * comp - toneR) * c
                l[i] = toneL; r[i] = toneR
            }

        case .pitch:
            // Two heads read the last 60 ms of the sound faster or slower than it was written, which
            // raises or lowers its pitch. A head that reaches the end of its sweep jumps back; the
            // two are half a sweep apart and each fades out towards its jump, so the jump is not heard.
            let ratio = powf(2, FXTables.semitones(param) / 12)
            let window = sr * 0.06
            let step = (1 - ratio) / window
            for i in 0..<n {
                let a = amt.next(amount)
                dl[w] = l[i]; dr[w] = r[i]
                if a > 0.005, ratio != 1 {
                    pitchPhase += step
                    if pitchPhase >= 1 { pitchPhase -= 1 } else if pitchPhase < 0 { pitchPhase += 1 }
                    let p1 = pitchPhase
                    let p2 = p1 >= 0.5 ? p1 - 0.5 : p1 + 0.5
                    let g1 = 1 - abs(2 * p1 - 1), g2 = 1 - g1
                    let d1 = p1 * window + 1, d2 = p2 * window + 1
                    let wetL = tap(dl, d1) * g1 + tap(dl, d2) * g2
                    let wetR = tap(dr, d1) * g1 + tap(dr, d2) * g2
                    l[i] = l[i] * (1 - a) + wetL * a
                    r[i] = r[i] * (1 - a) + wetR * a
                }
                w = (w + 1) & mask
            }

        case .wah, .talk, .wobble, .strings, .shimmer, .climb, .freeze, .brake, .reverse, .scatter, .tape, .orbit, .vowel:
            chunkMore(l, r, n, amount: amount, param: param, clock: clock, beat: beat)
        }
    }
}

/// A Traktor-style group unit: three chained effects and a dry/wet, inserted on any mixer channel.
final class FXUnit {
    struct Slot {
        var type: FXType
        var on: Bool
        var amount: Float
        var param: Float
    }

    static let slotCount = 3
    /// As many channels as the mixer has room for outs.
    static let channelCount = 12

    let slots: UnsafeMutablePointer<Slot>
    /// Which channels the unit is inserted on. Change it with `setAssigned`.
    let assign: UnsafeMutablePointer<Bool>
    var mix: Float = 1
    var on = true

    /// One processor per channel and slot, made the first time a channel is assigned: each
    /// holds a few megabytes of delay line, and most channel and unit pairs are never used.
    private let procs: UnsafeMutablePointer<FXProcessor?>
    private let sr: Float
    private let dryL = allocFloats(4096), dryR = allocFloats(4096)
    private var lastMix: Float = 1

    init(sr: Float, defaults: [FXType]) {
        self.sr = sr
        slots = .allocate(capacity: FXUnit.slotCount)
        for i in 0..<FXUnit.slotCount {
            slots.advanced(by: i).initialize(to: Slot(type: defaults[i], on: false, amount: i == 0 ? 0.5 : 0, param: 0.5))
        }
        assign = .allocate(capacity: FXUnit.channelCount)
        assign.initialize(repeating: false, count: FXUnit.channelCount)
        procs = .allocate(capacity: FXUnit.slotCount * FXUnit.channelCount)
        procs.initialize(repeating: nil, count: FXUnit.slotCount * FXUnit.channelCount)
    }

    /// Inserts the unit on a channel or takes it off. Call on the main thread.
    func setAssigned(_ channel: Int, _ on: Bool) {
        if on {
            for s in 0..<FXUnit.slotCount where procs[channel * FXUnit.slotCount + s] == nil {
                procs[channel * FXUnit.slotCount + s] = FXProcessor(sr: sr)
            }
        }
        assign[channel] = on
    }

    /// Processes one channel in place if this unit is assigned to it.
    func process(channel: Int, _ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int, clock: BeatClock) {
        guard on, assign[channel] else { return }
        for s in 0..<FXUnit.slotCount where !slots[s].on && slots[s].type.listens {
            procs[channel * FXUnit.slotCount + s]?.listen(slots[s].type, l, r, n)
        }
        let anyOn = slots[0].on || slots[1].on || slots[2].on
        guard anyOn else { return }
        let bytes = n * MemoryLayout<Float>.size
        memcpy(dryL, l, bytes); memcpy(dryR, r, bytes)
        for s in 0..<FXUnit.slotCount where slots[s].on {
            let slot = slots[s]
            procs[channel * FXUnit.slotCount + s]?.process(slot.type, l, r, n, amount: slot.amount, param: slot.param, clock: clock)
        }
        let m = mix
        if m < 0.999 || lastMix < 0.999 {
            let step = (m - lastMix) / Float(n)
            var g = lastMix
            for i in 0..<n {
                g += step
                l[i] = dryL[i] + (l[i] - dryL[i]) * g
                r[i] = dryR[i] + (r[i] - dryR[i]) * g
            }
        }
        lastMix = m
    }
}
