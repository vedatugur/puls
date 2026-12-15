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

    static func render(_ pad: Int, sampleRate: Double) -> TrackBuffer {
        let sr = Float(sampleRate)
        let seconds: [Double] = [0.45, 0.3, 0.7, 1.3, 0.25, 0.25, 0.14, 0.2, 0.42, 0.34, 0.05, 0.07, 1.7, 0.6, 0.32, 0.06]
        let t = TrackBuffer(frames: Int(seconds[pad] * sampleRate), sampleRate: sampleRate)
        var noise = Noise()
        noise.s = 0x9E37_79B9 &+ UInt32(pad) &* 0x85EB_CA6B
        var ph: Float = 0, ph2: Float = 0, h1: Float = 0, h2: Float = 0
        var hp = SVF(), lp = SVF()
        func bright() -> Float { let x = noise.next(); let y = x - h1; h1 = x; let z = y - h2; h2 = y; return z }

        for i in 0..<t.frames {
            let time = Float(i) / sr
            var l: Float = 0, r: Float = 0
            switch pad {
            case 0: // kick
                ph += (47 + 190 * expf(-time * 60) + 35 * expf(-time * 14)) / sr
                let amp = min(1, time / 0.003) * expf(-max(0, time - 0.07) * 10)
                l = fastTanh(sinf(2 * .pi * ph) * 1.9 * amp) * 0.85 + noise.next() * expf(-time * 900) * 0.12; r = l
            case 1: // kick 2: shorter and harder
                ph += (55 + 260 * expf(-time * 90)) / sr
                let amp = min(1, time / 0.002) * expf(-max(0, time - 0.04) * 16)
                l = fastTanh(sinf(2 * .pi * ph) * 2.8 * amp) * 0.8 + noise.next() * expf(-time * 700) * 0.2; r = l
            case 2: // bass: a tuned 808-style note on A
                ph += (55 + 55 * expf(-time * 40)) / sr
                l = fastTanh(sinf(2 * .pi * ph) * 2.2 * min(1, time / 0.004) * expf(-time * 4.5)) * 0.8; r = l
            case 3: // sub: a long low boom
                ph += (41.2 + 30 * expf(-time * 25)) / sr
                l = sinf(2 * .pi * ph) * min(1, time / 0.006) * expf(-time * 2.6) * 0.9; r = l
            case 4, 6: // snares: a short tone under filtered noise
                let tight = pad == 6
                if i == 0 { hp.set(tight ? 1800 : 900, q: 0.7, sr: sr) }
                ph += (tight ? 240 : 185) / sr; ph2 += (tight ? 410 : 330) / sr
                let tone = (sinf(2 * .pi * ph) + sinf(2 * .pi * ph2) * 0.5) * expf(-time * (tight ? 38 : 24))
                let n = hp.highpass(noise.next()) * expf(-time * (tight ? 34 : 17))
                l = (tone * 0.5 + n * 0.75) * 0.8; r = l * 0.95
            case 5: // clap: three quick bursts and a tail
                if i == 0 { hp.set(900, q: 0.8, sr: sr); lp.set(3600, q: 0.8, sr: sr) }
                var env = expf(-time * 24) * 0.55
                for k in 0..<3 { let d = time - Float(k) * 0.011; if d >= 0 { env += expf(-d * 320) } }
                l = lp.lowpass(hp.highpass(noise.next())) * env * 0.5; r = l * 0.9
            case 7: // perc: a conga-like hit
                ph += (310 + 60 * expf(-time * 50)) / sr
                l = sinf(2 * .pi * ph) * expf(-time * 22) * 0.8 + noise.next() * expf(-time * 500) * 0.15; r = l * 0.8
            case 8, 9: // toms
                let hi = pad == 9
                ph += ((hi ? 115 : 72) + (hi ? 60 : 40) * expf(-time * 22)) / sr
                l = fastTanh(sinf(2 * .pi * ph) * 1.6 * expf(-time * (hi ? 10 : 8))) * 0.8 + noise.next() * expf(-time * 300) * 0.08
                r = l * (hi ? 0.7 : 1); l *= hi ? 1 : 0.7
            case 10: // rim
                ph += 1750 / sr; ph2 += 2630 / sr
                l = (sinf(2 * .pi * ph) * 0.6 + sinf(2 * .pi * ph2) * 0.3 + noise.next() * 0.3) * expf(-time * 150) * 0.8; r = l
            case 11: // shaker
                l = bright() * min(1, time / 0.008) * expf(-time * 60) * 0.22; r = l * 0.6
            case 12: // crash
                ph += 4120 / sr; ph2 += 6270 / sr
                let metal = sinf(2 * .pi * ph) * sinf(2 * .pi * ph2)
                l = (bright() * 0.16 + metal * 0.2) * min(1, time / 0.002) * expf(-time * 2.6); r = l * 0.85
            case 13: // ride
                ph += 5130 / sr; ph2 += 7460 / sr
                let x = noise.next(); let y = x - h1; h1 = x
                l = (sinf(2 * .pi * ph) * sinf(2 * .pi * ph2) * 0.6 + y * 0.25) * expf(-time * 9) * 0.5; r = l * 0.7
            case 14: // open hat
                l = bright() * expf(-time * 16) * 0.2; r = l * 0.85
            default: // closed hat
                l = bright() * expf(-time * 110) * 0.22; r = l * 0.85
            }
            t.l[i] = l; t.r[i] = r
        }
        // A short fade so no sound ends on a click.
        let fade = min(t.frames, Int(0.004 * sampleRate))
        for i in 0..<fade {
            let g = Float(i) / Float(fade)
            t.l[t.frames - 1 - i] *= g; t.r[t.frames - 1 - i] *= g
        }
        return t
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
    var running = false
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
        let cells = DrumMachine.patternCount * DrumMachine.padCount * DrumMachine.maxSteps
        grid = .allocate(capacity: cells)
        grid.initialize(repeating: 0, count: cells)
        lengths = .allocate(capacity: DrumMachine.patternCount)
        lengths.initialize(repeating: Int32(DrumMachine.stepCount), count: DrumMachine.patternCount)
        skip = .allocate(capacity: DrumMachine.padCount)
        skip.initialize(repeating: Int.min, count: DrumMachine.padCount)
        held = .allocate(capacity: DrumMachine.padCount)
        held.initialize(repeating: 0, count: DrumMachine.padCount)
        hits = .allocate(capacity: DrumMachine.padCount)
        hits.initialize(repeating: 0, count: DrumMachine.padCount)
        flashes.initialize(repeating: 0, count: 64)
        voices = .allocate(capacity: DrumMachine.voiceCount)
        voices.initialize(repeating: Voice(), count: DrumMachine.voiceCount)
        immediate = .allocate(capacity: 64)
        timedIn = .allocate(capacity: 256)
        timed = .allocate(capacity: 1024)
        sounds = (0..<DrumMachine.padCount).map { DrumKit.render($0, sampleRate: sr) }
    }

    // MARK: Main thread

    func setSampleRate(_ v: Double) {
        guard v != sr else { return }
        let fresh = (0..<DrumMachine.padCount).map { DrumKit.render($0, sampleRate: v) }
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
        let fresh = buffer ?? DrumKit.render(pad, sampleRate: sr)
        os_unfair_lock_lock(&lock)
        let old = sounds[pad]
        sounds[pad] = fresh
        for i in 0..<DrumMachine.voiceCount where voices[i].pad == pad { voices[i].active = false }
        os_unfair_lock_unlock(&lock)
        _ = old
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
        guard pad >= 0, pad < DrumMachine.padCount else { return }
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

    func render(_ outL: UnsafeMutablePointer<Float>, _ outR: UnsafeMutablePointer<Float>, _ n: Int, clock: BeatClock) {
        memset(outL, 0, n * 4); memset(outR, 0, n * 4)
        guard os_unfair_lock_trylock(&lock) else { return }
        defer { os_unfair_lock_unlock(&lock) }

        let t0 = clock.transport
        let bps = clock.beatsPerSample
        let t1 = t0 + Double(n) * bps
        func offset(_ beat: Double) -> Int { min(n - 1, max(0, Int((beat - t0) / bps))) }

        for i in 0..<immediateCount { start(Int(immediate[i].pad), immediate[i].vel, delay: 0, byHand: true) }
        immediateCount = 0

        if dropScheduled { dropScheduled = false; timedCount = 0; lastStep = Int.min; lastRepeat = Int.min }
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
    }
}
