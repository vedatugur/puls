import Foundation
import os

/// Everything the synth panel can change. Written on the main thread, read on the audio thread.
final class SynthParams {
    var osc1Wave = 0            // 0 saw, 1 square, 2 triangle, 3 sine, 4 a table
    var osc2Wave = 0
    var osc2Semi: Float = 0     // -24...24
    var osc2Detune: Float = 8   // cents
    var oscMix: Float = 0.5     // 0 = osc1 only, 1 = osc2 only
    var pulseWidth: Float = 0.5
    var sub: Float = 0.3
    var noise: Float = 0
    var unison = 1              // 1...5
    var spread: Float = 0.35
    var cutoff: Float = 0.55    // normalized, 30 Hz ... 18 kHz
    var reso: Float = 0.25
    var drive: Float = 0        // how hard the sound is pushed into the filter
    var filterKind = 0          // SynthFilter.names
    var envAmount: Float = 0.45
    var keyTrack: Float = 0.5
    var fA: Float = 0.005, fD: Float = 0.25, fS: Float = 0.3, fR: Float = 0.3
    var aA: Float = 0.004, aD: Float = 0.3, aS: Float = 0.8, aR: Float = 0.25
    var lfoRate: Float = 5      // Hz
    /// On: the LFO keeps time with the transport, one cycle every `lfoBeats` beats, and starts its
    /// cycle on the bar line. Off: it runs freely at `lfoRate`.
    var lfoSynced = false
    var lfoBeats: Double = 0.5
    var lfoPitch: Float = 0     // 0...1 => up to one semitone
    var lfoCutoff: Float = 0    // 0...1 => up to three octaves
    var glide: Float = 0        // seconds
    var body: Float = 0         // 0 = none; up to 1 = the sound passes through the wooden body of a violin
    var volume: Float = 0.7
    var bend: Float = 0         // -1...1 => two semitones
    var mod: Float = 0          // mod wheel, adds vibrato
    var table1 = 0, table2 = 0  // WaveBank.names
    var pos1: Float = 0, pos2: Float = 0
    var fm: Float = 0           // how far oscillator 2 pushes the phase of oscillator 1
    /// How far the parts of an analog instrument stray: tuning, filters and envelopes of each voice.
    var analog: Float = 0
    var chorus: Float = 0
    var lfoShape = 0, lfo2Shape = 0
    var lfo2Rate: Float = 0.5
    var lfo2Beats: Double = 4
    let mods: UnsafeMutablePointer<SynthMod.Slot> = {
        let m = UnsafeMutablePointer<SynthMod.Slot>.allocate(capacity: SynthMod.slots)
        m.initialize(repeating: SynthMod.Slot(), count: SynthMod.slots)
        return m
    }()
    var arpOn = false
    var arpMode = 0             // 0 up, 1 down, 2 up-down, 3 random
    var arpRate = 2             // index into Synth.arpBeats
    var arpOctaves = 1
    var arpLatch = false

    deinit { mods.deallocate() }
}

/// The filter: a ladder of four poles with feedback round them, solved without the sample of delay that puts a digital
/// one out of tune (Zavalishin's topology-preserving transform), at twice the sample rate, saturating where a transistor
/// ladder does. The other kinds are read from the same ladder, between its poles.
enum SynthFilter {
    static let names = ["LP 24", "LP 12", "BAND", "HIGH"]
    static let kinds = names.count
    static func kind(_ v: Float) -> Int { min(kinds - 1, max(0, Int((v * Float(kinds - 1)).rounded()))) }
    /// The feedback at the top of RESO: just past 4, where it sings by itself.
    static let most: Float = 4.2
    static let top: Float = 20_000
    /// A ladder takes the bass away as it resonates; part of that is given back on the way in.
    static func gain(_ kind: Int, _ k: Float) -> Float { kind < 2 ? 1 + 0.45 * k : 1 }

    /// What it does to a frequency, in dB, while nothing saturates.
    static func response(_ f: Double, cut: Double, reso: Float, kind: Int) -> Double {
        let w = f / cut, m = 1 / (1 + w * w), k = Double(reso * most)
        func times(_ a: (Double, Double), _ b: (Double, Double)) -> (Double, Double) { (a.0 * b.0 - a.1 * b.1, a.0 * b.1 + a.1 * b.0) }
        let one = (m, -w * m), two = times(one, one), four = times(two, two)
        let up: (Double, Double) = switch kind {
        case 0: four
        case 1: two
        case 2: (2 * (one.0 - two.0), 2 * (one.1 - two.1))
        default: (1 - 2 * one.0 + two.0, -2 * one.1 + two.1)
        }
        let down = (1 + k * four.0, k * four.1)
        return 20 * log10(max(1e-6, sqrt((up.0 * up.0 + up.1 * up.1) / (down.0 * down.0 + down.1 * down.1)) * Double(gain(kind, reso * most))))
    }
}

final class Synth {
    static let voiceCount = 16
    /// The two slow speeds were added after the four fast ones: they stand at the end so a saved
    /// speed keeps its number, and `arpOrder` lists them slow to fast for the screen.
    static let arpBeats: [Double] = [1, 0.5, 0.25, 0.125, 2, 4]
    static let arpNames = ["1/4", "1/8", "1/16", "1/32", "1/2", "1/1"]
    static let arpOrder = [5, 4, 0, 1, 2, 3]
    /// How much louder the synth comes out than it did before 2026-12-20 (+9.5 dB): at the desk's own levels
    /// a chord sat about 22 dB under the drums and disappeared when they came in. Performance files keep
    /// the old scale for VOLUME (see `ScriptEngine.scriptScale`), so every file sounds as it did.
    static let makeup: Float = 3
    /// The lengths a synced LFO can take, slow to fast, in beats: bars, straight, dotted (.) and triplet (T).
    static let lfoDivisions: [(beats: Double, name: String)] = [
        (16, "4 BARS"), (8, "2 BARS"), (4, "1 BAR"), (3, "1/2."), (2, "1/2"), (1.5, "1/4."), (4.0 / 3, "1/2T"), (1, "1/4"),
        (0.75, "1/8."), (2.0 / 3, "1/4T"), (0.5, "1/8"), (1.0 / 3, "1/8T"), (0.25, "1/16"), (1.0 / 6, "1/16T"), (0.125, "1/32"),
    ]
    /// The division a RATE knob position stands for while the LFO is synced.
    static func lfoDivision(_ v: Float) -> Int { min(lfoDivisions.count - 1, max(0, Int((v * Float(lfoDivisions.count - 1)).rounded()))) }

    struct Voice {
        var active = false
        var gate = false
        var note = 60
        var vel: Float = 1
        var freq: Float = 440
        var target: Float = 440
        var subPh: Float = 0
        var amp: Float = 0
        var ampStage = 0
        var fenv: Float = 0
        var fStage = 0
        var s1: Float = 0, s2: Float = 0, s3: Float = 0, s4: Float = 0
        /// The filter's coefficient where the last piece ended; below 0 on a fresh voice.
        var g: Float = -1
        var age = 0
        var pan: Float = 0
        /// What is this voice's own, like the parts of one card in an analog synth; −1...1.
        var tuneOff: Float = 0, cutOff: Float = 0, timeOff: Float = 0
        /// Where its two oscillators and its filter have wandered to.
        var drift1: Float = 0, drift2: Float = 0, drift3: Float = 0
        var random: Float = 0
        /// The loudness left and right where the last piece ended; below 0 on a fresh voice.
        var gl: Float = -1, gr: Float = -1
        var pos1: Float = -1, pos2: Float = -1, fm: Float = -1
    }

    private struct Event {
        var kind: UInt8      // 0 off, 1 on, 2 all off
        var note: Int32
        var vel: Float
    }

    let params = SynthParams()
    /// Set while a plug-in sounds in this synth's place: the notes are still kept and handed on
    /// (held keys, arpeggiator, schedule), but no voice is computed, so nothing is spent on a
    /// sound nobody hears.
    var silent = false
    /// What the newest sounding voice is doing right now, for the panel's display: written by the
    /// audio thread once a block, read by the screen.
    private(set) var watchActive = false
    private(set) var watchCut: Float = 0
    private(set) var watchFreq: Float = 0
    private(set) var watchAmp: Float = 0
    private(set) var watchFenv: Float = 0
    private(set) var watchAmpStage = 0
    private(set) var watchFStage = 0
    private(set) var watchNote = 57
    private(set) var watchVel: Float = 0.7
    /// Where the LFO is in its cycle, 0...1.
    private(set) var watchLfo: Float = 0
    private(set) var watchLfoValue: Float = 0
    private var sr: Float
    /// The filter's knobs where the sound has them now, on their way to where they were turned.
    private var nowCut: Float = -1, nowReso: Float = 0, nowDrive: Float = 0
    private let voices: UnsafeMutablePointer<Voice>
    private let phases: UnsafeMutablePointer<Float>   // voice * 10: five unison phases per oscillator
    private var noise = Noise()
    /// The resonances of a violin's body: where the wood and the air inside ring, how narrowly, how strongly.
    /// A string alone is a plain buzz; these peaks, fixed whatever note is played, are what makes it a violin
    /// (and what turns vibrato into the shimmer in loudness a bowed note has).
    private static let bodyModes: [(hz: Float, q: Float, gain: Float)] = [
        (278, 9, 1.0), (455, 11, 0.95), (552, 10, 0.8), (735, 6, 0.5), (1040, 5, 0.5), (1650, 3, 0.35), (2550, 2.2, 0.75), (3350, 3, 0.5),
    ]
    private var bodyL = [SVF](repeating: SVF(), count: Synth.bodyModes.count)
    private var bodyR = [SVF](repeating: SVF(), count: Synth.bodyModes.count)
    private var bodyTopL = SVF(), bodyTopR = SVF()
    private var bodyRate: Float = 0
    private var chorus = SynthChorus()
    private let bank = WaveBank.shared
    private var dcL: Float = 0, dcR: Float = 0
    private var stray = Noise(s: 0x51F1_77A3)
    private var lfoTurn = 0, lfo2Phase: Float = 0, lfo2Turn = 0
    private var lfoPhase: Float = 0
    /// Where the LFO is in its cycle (0 to 1), for the self-test and the screen.
    var lfoAt: Float { lfoPhase }
    private var lastFreq: Float = 440
    private var counter = 0

    private var lock = os_unfair_lock_s()
    private let events: UnsafeMutablePointer<Event>
    private var eventCount = 0
    private let local: UnsafeMutablePointer<Event>

    /// A note start or end that is due at a transport beat, so it lands on the sample.
    private struct Timed {
        var beat: Double
        var note: Int32
        var vel: Float      // 0 = note off
    }
    /// The mark of a pitch wheel move among the timed notes; its `vel` is where the wheel goes, -1...1.
    private static let wheel: Int32 = -1
    private let timedIn = UnsafeMutablePointer<Timed>.allocate(capacity: 256)
    private var timedInCount = 0
    private let timed = UnsafeMutablePointer<Timed>.allocate(capacity: 1024)
    private var timedCount = 0
    /// Set by the mixer when the transport restarts: anything still waiting is out of date.
    var dropScheduled = false

    // Arpeggiator state, owned by the audio thread.
    private var held = [Int](repeating: 0, count: 32)
    private var heldCount = 0
    private var physicalDown = 0
    private var arpStep = -1
    private var arpIndex = 0
    private var arpDir = 1
    private var arpNote = -1

    /// Notes currently sounding, one bit per MIDI note. Read by the keyboard view.
    private(set) var activeLow: UInt64 = 0
    private(set) var activeHigh: UInt64 = 0
    /// Notes the audio thread started (arpeggiator included), for the visuals.
    let flashes = UnsafeMutablePointer<Int32>.allocate(capacity: 64)
    private(set) var flashCount = 0

    init(sr: Float) {
        self.sr = sr
        voices = .allocate(capacity: Synth.voiceCount)
        voices.initialize(repeating: Voice(), count: Synth.voiceCount)
        for i in 0..<Synth.voiceCount { voices[i].pan = (i % 2 == 0 ? -1 : 1) * Float(i / 2 % 4 + 1) * 0.12 }
        for i in 0..<Synth.voiceCount { voices[i].tuneOff = stray.next(); voices[i].cutOff = stray.next(); voices[i].timeOff = stray.next() }
        phases = allocFloats(Synth.voiceCount * 10)
        for i in 0..<(Synth.voiceCount * 10) { phases[i] = Float(i) * 0.137 - Float(Int(Float(i) * 0.137)) }
        events = .allocate(capacity: 256)
        local = .allocate(capacity: 256)
        flashes.initialize(repeating: 0, count: 64)
    }

    deinit { chorus.free() }

    func setSampleRate(_ v: Float) { sr = v }

    /// FM's knob in cycles of oscillator 1.
    @inline(__always) static func fmDepth(_ v: Float) -> Float { v * v * 1.6 }
    /// An envelope rises as a capacitor charges, towards a level above the top: quick at first, then slower.
    static let overshoot: Float = 1.3

    /// One cycle of an oscillator as it is before any note, for the screen.
    static func shape(_ wave: Int, _ t: Float, width: Float, table: Int, position: Float) -> Float {
        let f = t - t.rounded(.down)
        switch wave {
        case 0: return 2 * f - 1
        case 1: return f < width ? 1 : -1
        case 2: return 4 * abs(f - 0.5) - 1
        case 4: return WaveBank.shared.look(table, position, f)
        default: return sinf(2 * .pi * f)
        }
    }

    // MARK: Events (any thread)

    private func push(_ e: Event) {
        os_unfair_lock_lock(&lock)
        if eventCount < 256 { events[eventCount] = e; eventCount += 1 }
        os_unfair_lock_unlock(&lock)
    }

    /// Plays a note at a transport beat, sample-accurately, whatever the caller's own timing.
    func schedule(note: Int, velocity: Float, at beat: Double, length: Double) {
        os_unfair_lock_lock(&lock)
        if timedInCount < 254 {
            timedIn[timedInCount] = Timed(beat: beat, note: Int32(note), vel: max(0.01, velocity))
            timedIn[timedInCount + 1] = Timed(beat: beat + max(0.02, length), note: Int32(note), vel: 0)
            timedInCount += 2
        }
        os_unfair_lock_unlock(&lock)
    }

    /// Moves the pitch wheel at a transport beat: a slide or a push of the string, -1...1 (two semitones).
    func scheduleBend(_ value: Float, at beat: Double) {
        os_unfair_lock_lock(&lock)
        if timedInCount < 256 {
            timedIn[timedInCount] = Timed(beat: beat, note: Synth.wheel, vel: min(1, max(-1, value)))
            timedInCount += 1
        }
        os_unfair_lock_unlock(&lock)
    }

    /// Forgets every scheduled note that has not sounded yet and ends the scheduled ones that are sounding:
    /// what is scheduled after this is all that plays.
    func forgetScheduled() {
        os_unfair_lock_lock(&lock)
        timedInCount = 0
        dropScheduled = true
        os_unfair_lock_unlock(&lock)
    }

    private func fireTimed(until beat: Double) {
        var i = 0
        while i < timedCount {
            if timed[i].beat <= beat {
                let e = timed[i]
                timedCount -= 1
                timed[i] = timed[timedCount]
                if e.note == Synth.wheel { moveWheel(e.vel); continue }
                // A note the sequencer ends is let go only if no hand holds the same note (a key, a pad):
                // the sequencer's note and the hand's are one voice, and the hand's must go on.
                if e.vel > 0 { startVoice(Int(e.note), e.vel) } else if !isHeldByHand(Int(e.note)) { releaseVoice(Int(e.note)) }
            } else {
                i += 1
            }
        }
    }

    func noteOn(_ note: Int, velocity: Float) { push(Event(kind: 1, note: Int32(note), vel: velocity)) }
    func noteOff(_ note: Int) { push(Event(kind: 0, note: Int32(note), vel: 0)) }
    func allNotesOff() { push(Event(kind: 2, note: 0, vel: 0)) }

    /// The notes a hand holds now (keys, pads), one bit each: written on the main thread, read here.
    var handLow: UInt64 = 0, handHigh: UInt64 = 0
    @inline(__always) private func isHeldByHand(_ note: Int) -> Bool {
        note < 64 ? (handLow >> UInt64(note)) & 1 == 1 : (handHigh >> UInt64(note - 64)) & 1 == 1
    }

    func isNoteActive(_ note: Int) -> Bool {
        note < 64 ? (activeLow >> UInt64(note)) & 1 == 1 : (activeHigh >> UInt64(note - 64)) & 1 == 1
    }

    // MARK: Voice handling (audio thread)

    @inline(__always) private func hz(_ note: Float) -> Float { 440 * powf(2, (note - 69) / 12) }

    /// The notes started and let go in the block just rendered, for an instrument plug-in to play:
    /// offset in samples | note << 16 | velocity << 24 (velocity 0 lets the note go).
    let notesOut = UnsafeMutablePointer<UInt32>.allocate(capacity: 256)
    private(set) var notesOutCount = 0
    private var blockOffset = 0

    private func noteOut(_ note: Int, _ velocity: Int) {
        guard notesOutCount < 256 else { return }
        notesOut[notesOutCount] = UInt32(blockOffset & 0xFFFF) | UInt32(note & 0x7F) << 16 | UInt32(velocity & 0x7F) << 24
        notesOutCount += 1
    }

    /// The wheel's moves in the block just rendered, for an instrument plug-in to follow.
    let bendsOut = UnsafeMutablePointer<(offset: Int32, value: Float)>.allocate(capacity: 64)
    private(set) var bendsOutCount = 0
    /// Where the scheduled wheel stands. Apart from `params.bend`, which is the hand's own wheel.
    private var wheelAt: Float = 0
    private func moveWheel(_ value: Float) {
        wheelAt = value
        guard bendsOutCount < 64 else { return }
        bendsOut[bendsOutCount] = (Int32(blockOffset), value)
        bendsOutCount += 1
    }

    private func startVoice(_ note: Int, _ vel: Float) {
        noteOut(note, max(1, Int(vel * 127)))
        var pick = -1
        var oldest = -1, oldestAge = Int.max
        var oldestReleased = -1, oldestReleasedAge = Int.max
        for i in 0..<Synth.voiceCount {
            let v = voices[i]
            if !v.active { pick = i; break }
            if v.age < oldestAge { oldestAge = v.age; oldest = i }
            if !v.gate && v.age < oldestReleasedAge { oldestReleasedAge = v.age; oldestReleased = i }
        }
        if pick < 0 { pick = oldestReleased >= 0 ? oldestReleased : oldest }
        counter += 1
        let f = hz(Float(note))
        let wasActive = voices[pick].active
        voices[pick].active = true
        voices[pick].gate = true
        voices[pick].note = note
        voices[pick].vel = vel
        voices[pick].target = f
        voices[pick].freq = params.glide > 0.001 ? lastFreq : f
        voices[pick].ampStage = 1
        voices[pick].fStage = 1
        voices[pick].age = counter
        if !wasActive {
            voices[pick].amp = 0; voices[pick].fenv = 0
            voices[pick].s1 = 0; voices[pick].s2 = 0; voices[pick].s3 = 0; voices[pick].s4 = 0; voices[pick].g = -1
            voices[pick].gl = -1; voices[pick].pos1 = -1
        }
        voices[pick].random = stray.next()
        lastFreq = f
        flashes[flashCount & 63] = Int32(note) | (Int32(vel * 127) << 8)
        flashCount &+= 1
    }

    private func releaseVoice(_ note: Int) {
        noteOut(note, 0)
        for i in 0..<Synth.voiceCount where voices[i].active && voices[i].gate && voices[i].note == note {
            voices[i].gate = false
            voices[i].ampStage = 4
            voices[i].fStage = 4
        }
    }

    private func handle(_ e: Event) {
        let arp = params.arpOn
        switch e.kind {
        case 1:
            let n = Int(e.note)
            if arp {
                if physicalDown == 0 && params.arpLatch { heldCount = 0 }
                physicalDown += 1
                if heldCount < 32 && !held[0..<heldCount].contains(n) {
                    held[heldCount] = n; heldCount += 1
                    held[0..<heldCount].sort()
                }
            } else {
                startVoice(n, e.vel)
            }
        case 0:
            let n = Int(e.note)
            if arp {
                physicalDown = max(0, physicalDown - 1)
                if !params.arpLatch, let idx = held[0..<heldCount].firstIndex(of: n) {
                    for j in idx..<(heldCount - 1) { held[j] = held[j + 1] }
                    heldCount -= 1
                }
            } else {
                releaseVoice(n)
            }
        default:
            for i in 0..<Synth.voiceCount where voices[i].gate {
                voices[i].gate = false; voices[i].ampStage = 4; voices[i].fStage = 4
            }
            heldCount = 0; physicalDown = 0
        }
    }

    private func runArp(beat: Double) {
        guard params.arpOn else {
            if arpNote >= 0 { releaseVoice(arpNote); arpNote = -1 }
            if heldCount > 0 { heldCount = 0; physicalDown = 0 }
            arpStep = -1
            return
        }
        let len = Synth.arpBeats[min(Synth.arpBeats.count - 1, max(0, params.arpRate))]
        let pos = beat / len
        let step = Int(pos.rounded(.down))
        let frac = pos - Double(step)
        if arpNote >= 0 && (frac > 0.6 || heldCount == 0) { releaseVoice(arpNote); arpNote = -1 }
        guard step != arpStep else { return }
        arpStep = step
        guard heldCount > 0 else { arpIndex = 0; return }
        if arpNote >= 0 { releaseVoice(arpNote); arpNote = -1 }
        let total = heldCount * max(1, params.arpOctaves)
        switch params.arpMode {
        case 0: arpIndex = (arpIndex + 1) % total
        case 1: arpIndex = (arpIndex - 1 + total) % total
        case 2:
            if total == 1 { arpIndex = 0 } else {
                if arpIndex + arpDir >= total || arpIndex + arpDir < 0 { arpDir = -arpDir }
                arpIndex = min(total - 1, max(0, arpIndex + arpDir))
            }
        default: arpIndex = Int((noise.next() * 0.5 + 0.5) * Float(total)) % total
        }
        let idx = min(arpIndex, total - 1)
        let n = held[idx % heldCount] + 12 * (idx / heldCount)
        arpNote = min(127, n)
        startVoice(arpNote, 0.85)
    }

    // MARK: Render

    /// What an oscillator reads for a piece of a note.
    private struct Reader {
        var wave: Int, a: UnsafeMutablePointer<Float>, table: Int, level: Int, width: Float
    }
    @inline(__always) private func reader(_ wave: Int, _ dt: Float, _ table: Int, _ width: Float) -> Reader {
        let level = WaveBank.level(dt)
        return Reader(wave: wave, a: wave == 2 ? bank.triangle(level) : bank.saw(level), table: table, level: level, width: width)
    }
    /// `at` is the place among a table's frames.
    @inline(__always) private func osc(_ r: Reader, _ t: Float, _ at: Float) -> Float {
        switch r.wave {
        case 0, 2: return WaveBank.read(r.a, t)
        case 1:
            // A square is one saw less another, moved by the width: free of folding at every width.
            var t2 = t - r.width; if t2 < 0 { t2 += 1 }
            return WaveBank.read(r.a, t2) - WaveBank.read(r.a, t) + 2 * r.width - 1
        case 4:
            let k = min(WaveBank.frames - 2, Int(at)), f = at - Float(k)
            let w = bank.frame(r.table, k, r.level), x = t * Float(WaveBank.size), i = min(WaveBank.size - 1, Int(x)), g = x - Float(i)
            let next = w + (WaveBank.size + 1) * WaveBank.levels
            let one = w[i] + (w[i + 1] - w[i]) * g, two = next[i] + (next[i + 1] - next[i]) * g
            return one + (two - one) * f
        default: return sinf(2 * .pi * t)
        }
    }

    func render(_ outL: UnsafeMutablePointer<Float>, _ outR: UnsafeMutablePointer<Float>, _ n: Int, clock: BeatClock) {
        memset(outL, 0, n * 4); memset(outR, 0, n * 4)
        notesOutCount = 0
        bendsOutCount = 0
        blockOffset = 0
        var count = 0
        if os_unfair_lock_trylock(&lock) {
            count = eventCount
            if count > 0 { memcpy(local, events, count * MemoryLayout<Event>.stride) }
            eventCount = 0
            if dropScheduled {
                dropScheduled = false
                for i in 0..<timedCount where timed[i].vel == 0 && timed[i].note != Synth.wheel { releaseVoice(Int(timed[i].note)) }
                timedCount = 0
                if wheelAt != 0 { moveWheel(0) }
            }
            let incoming = min(timedInCount, 1024 - timedCount)
            if incoming > 0 { memcpy(timed + timedCount, timedIn, incoming * MemoryLayout<Timed>.stride) }
            timedCount += incoming
            timedInCount = 0
            os_unfair_lock_unlock(&lock)
        }
        for i in 0..<count { handle(local[i]) }

        let p = params
        let w1 = p.osc1Wave, w2 = p.osc2Wave
        let uni = min(5, max(1, p.unison))
        let uniGain = 1 / sqrtf(Float(uni))
        let aInc = 1 - expf(-logf(Synth.overshoot / (Synth.overshoot - 1)) / (max(0.0005, p.aA) * sr))
        let aDec = 1 - expf(-4 / (max(0.002, p.aD) * sr))
        let aRel = 1 - expf(-4 / (max(0.004, p.aR) * sr))
        let fInc = 1 - expf(-logf(Synth.overshoot / (Synth.overshoot - 1)) / (max(0.0005, p.fA) * sr))
        let fDec = 1 - expf(-4 / (max(0.002, p.fD) * sr))
        let fRel = 1 - expf(-4 / (max(0.004, p.fR) * sr))
        // A knob of a device comes in steps of a semitone or more: the filter glides over them.
        let ease = 1 - expf(-16 / (0.012 * sr))
        if nowCut < 0 || silent { nowCut = p.cutoff; nowReso = p.reso; nowDrive = p.drive }
        let kind = p.filterKind
        let analog = p.analog, wander = sqrtf(96 / (1.5 * sr)), settle = 16 / (1.5 * sr)
        let bias = 0.22 * analog
        let glideCoef: Float = p.glide > 0.001 ? 1 - expf(-16 / (p.glide * sr)) : 1
        let mods = p.mods
        var anyMod = false
        for i in 0..<SynthMod.slots where mods[i].source > 0 && mods[i].amount != 0 { anyMod = true }

        var done = 0
        var lowBits: UInt64 = 0, highBits: UInt64 = 0
        while done < n {
            let m = min(16, n - done)
            blockOffset = done
            runArp(beat: clock.beat + Double(done) * clock.beatsPerSample)
            if timedCount > 0 { fireTimed(until: clock.transport + Double(done) * clock.beatsPerSample) }
            if p.lfoSynced {
                // Where the transport is, in cycles: the same beat always finds the LFO at the same place.
                let cycles = (clock.transport + Double(done) * clock.beatsPerSample) / max(0.03125, p.lfoBeats)
                lfoPhase = Float(cycles - cycles.rounded(.down)); lfoTurn = Int(cycles.rounded(.down))
                let second = (clock.transport + Double(done) * clock.beatsPerSample) / max(0.03125, p.lfo2Beats)
                lfo2Phase = Float(second - second.rounded(.down)); lfo2Turn = Int(second.rounded(.down))
            } else {
                lfoPhase += p.lfoRate / sr * Float(m)
                if lfoPhase >= 1 { lfoPhase -= 1; lfoTurn &+= 1 }
                lfo2Phase += p.lfo2Rate / sr * Float(m)
                if lfo2Phase >= 1 { lfo2Phase -= 1; lfo2Turn &+= 1 }
            }
            let lfo = SynthMod.lfo(p.lfoShape, lfoPhase, turn: lfoTurn), lfo2 = SynthMod.lfo(p.lfo2Shape, lfo2Phase, turn: lfo2Turn)
            let bendRatio = powf(2, (p.bend + wheelAt) * 2 / 12)
            let vib = powf(2, lfo * (p.lfoPitch + p.mod * 0.5) / 12)
            nowCut += (p.cutoff - nowCut) * ease; nowReso += (p.reso - nowReso) * ease; nowDrive += (p.drive - nowDrive) * ease
            let baseCut = 30 * powf(600, nowCut)
            for vi in 0..<Synth.voiceCount where voices[vi].active {
                var v = voices[vi]
                if silent {
                    // Only what the keyboard and the display read: a released voice is over at once.
                    if v.ampStage == 4 || v.ampStage == 0 { v.active = false; v.ampStage = 0; v.amp = 0 } else { v.amp = 1; v.ampStage = 2 }
                    voices[vi] = v
                    continue
                }
                v.freq += (v.target - v.freq) * glideCoef
                // What the modulation adds, in each target's own measure.
                var mPitch: Float = 0, mOsc2: Float = 0, mPos1: Float = 0, mPos2: Float = 0, mFM: Float = 0, mPW: Float = 0, mMix: Float = 0
                var mNoise: Float = 0, mCut: Float = 0, mReso: Float = 0, mDrive: Float = 0, mLevel: Float = 1, mPan: Float = 0
                if anyMod {
                    for i in 0..<SynthMod.slots {
                        let slot = mods[i]
                        guard slot.source > 0, slot.amount != 0 else { continue }
                        let from: Float = switch slot.source {
                        case 1: lfo
                        case 2: lfo2
                        case 3: v.fenv
                        case 4: v.amp
                        case 5: v.vel
                        case 6: Float(v.note - 60) / 36
                        case 7: p.mod
                        default: v.random
                        }
                        let a = slot.amount, x = from * a
                        switch slot.target {
                        case 0: mPitch += x * abs(a) * 24
                        case 1: mOsc2 += x * abs(a) * 24
                        case 2: mPos1 += x
                        case 3: mPos2 += x
                        case 4: mFM += x
                        case 5: mPW += x * 0.45
                        case 6: mMix += x
                        case 7: mNoise += x
                        case 8: mCut += x * 5
                        case 9: mReso += x
                        case 10: mDrive += x
                        case 11: mLevel *= max(0, a > 0 ? 1 - a + a * (slot.source < 3 ? 0.5 + 0.5 * from : from) : 1 + a * (slot.source < 3 ? 0.5 + 0.5 * from : from))
                        default: mPan += x
                        }
                    }
                }
                if analog > 0 {
                    v.drift1 += stray.next() * wander - v.drift1 * settle
                    v.drift2 += stray.next() * wander - v.drift2 * settle
                    v.drift3 += stray.next() * wander - v.drift3 * settle
                }
                let f = v.freq * bendRatio * vib * powf(2, (mPitch + analog * (0.05 * v.tuneOff + 0.05 * v.drift1)) / 12)
                let ratio = powf(2, (p.osc2Semi + p.osc2Detune / 100 + mOsc2 + analog * (0.05 * v.drift2 - 0.05 * v.drift1 + 0.03 * v.cutOff)) / 12)
                let track = powf(2, Float(v.note - 60) / 12 * p.keyTrack)
                var cut = baseCut * track * powf(2, p.envAmount * v.fenv * 7 + lfo * p.lfoCutoff * 3 + (v.vel - 0.7) * 1.2 + mCut + analog * (0.2 * v.cutOff + 0.08 * v.drift3))
                cut = clampf(cut, 20, min(SynthFilter.top, sr * 0.45))
                let toG = tanf(.pi * cut / (2 * sr))
                if v.g < 0 { v.g = toG }
                let stepG = (toG - v.g) / Float(m)
                let fb = clampf(nowReso + mReso, 0, 1) * SynthFilter.most, drive = clampf(nowDrive + mDrive, 0, 1)
                let push = SynthFilter.gain(kind, fb) * (1 + 7 * drive * drive), pull = 1 / (1 + 1.3 * drive), lean = fastTanh(bias)
                let dt1 = min(0.45, f / sr), dt2 = min(0.45, f * ratio / sr)
                let ph = phases + vi * 10
                let place = clampf(v.pan * p.spread + mPan, -1, 1), loud = mLevel * (0.35 + 0.65 * v.vel) * 0.5 * pull
                let toL = cosf((place + 1) * .pi / 4) * loud, toR = sinf((place + 1) * .pi / 4) * loud
                if v.gl < 0 { v.gl = toL; v.gr = toR }
                let stepL = (toL - v.gl) / Float(m), stepR = (toR - v.gr) / Float(m)
                let mix = clampf(p.oscMix + mMix, 0, 1), mixA = cosf(mix * .pi / 2), mixB = sinf(mix * .pi / 2), hiss = max(0, p.noise + mNoise) * 0.4
                let width = clampf(p.pulseWidth + mPW + analog * 0.02 * v.timeOff, 0.05, 0.95)
                let frames = Float(WaveBank.frames - 1)
                let toP1 = clampf(p.pos1 + mPos1, 0, 1) * frames, toP2 = clampf(p.pos2 + mPos2, 0, 1) * frames, toFM = Synth.fmDepth(clampf(p.fm + mFM, 0, 1))
                if v.pos1 < 0 { v.pos1 = toP1; v.pos2 = toP2; v.fm = toFM }
                let stepP1 = (toP1 - v.pos1) / Float(m), stepP2 = (toP2 - v.pos2) / Float(m), stepFM = (toFM - v.fm) / Float(m)
                let bent = v.fm > 0.0001 || toFM > 0.0001
                let r1 = reader(w1, dt1 * 1.02, p.table1, width), r2 = reader(w2, dt2 * 1.02, p.table2, width)
                let pace = 1 + analog * 0.16 * v.timeOff
                let ol = outL + done, orr = outR + done
                for i in 0..<m {
                    switch v.ampStage {
                    case 1: v.amp += (Synth.overshoot - v.amp) * aInc * pace; if v.amp >= 1 { v.amp = 1; v.ampStage = 2 }
                    case 2: v.amp += (p.aS - v.amp) * aDec * pace
                    case 4: v.amp -= v.amp * aRel * pace; if v.amp < 0.0004 { v.amp = 0; v.ampStage = 0; v.active = false }
                    default: break
                    }
                    switch v.fStage {
                    case 1: v.fenv += (Synth.overshoot - v.fenv) * fInc * pace; if v.fenv >= 1 { v.fenv = 1; v.fStage = 2 }
                    case 2: v.fenv += (p.fS - v.fenv) * fDec * pace
                    case 4: v.fenv -= v.fenv * fRel * pace
                    default: break
                    }
                    var a: Float = 0, b: Float = 0
                    v.pos1 += stepP1; v.pos2 += stepP2; v.fm += stepFM
                    for u in 0..<uni {
                        let det: Float = uni == 1 ? 1 : 1 + (Float(u) / Float(uni - 1) - 0.5) * p.spread * 0.035
                        var t2 = ph[5 + u] + dt2 * det; if t2 >= 1 { t2 -= 1 }
                        ph[5 + u] = t2
                        let second = osc(r2, t2, v.pos2)
                        b += second
                        var t1 = ph[u] + dt1 * det; if t1 >= 1 { t1 -= 1 }
                        ph[u] = t1
                        if bent { t1 += v.fm * second; t1 -= t1.rounded(.down); if t1 >= 1 { t1 = 0 } }
                        a += osc(r1, t1, v.pos1)
                    }
                    v.subPh += dt1 * 0.5; if v.subPh >= 1 { v.subPh -= 1 }
                    var x = (a * mixA + b * mixB) * uniGain * 0.5
                    x += sinf(2 * .pi * v.subPh) * p.sub * 0.7
                    x += noise.next() * hiss
                    x *= push
                    v.g += stepG
                    let one = 1 / (1 + v.g), G = v.g * one, G4 = G * G * G * G, solve = 1 / (1 + fb * G4)
                    var out: Float = 0
                    for _ in 0..<2 {
                        let held = (((v.s1 * G + v.s2) * G + v.s3) * G + v.s4) * one
                        let u = fastTanh(x - fb * (G4 * x + held) * solve + bias) - lean
                        let d1 = (u - v.s1) * G, y1 = v.s1 + d1; v.s1 = y1 + d1
                        let d2 = (y1 - v.s2) * G, y2 = v.s2 + d2; v.s2 = y2 + d2
                        let d3 = (y2 - v.s3) * G, y3 = v.s3 + d3; v.s3 = y3 + d3
                        let d4 = (y3 - v.s4) * G, y4 = v.s4 + d4; v.s4 = y4 + d4
                        switch kind {
                        case 0: out += y4
                        case 1: out += y2
                        case 2: out += 2 * (y1 - y2)
                        default: out += u - 2 * y1 + y2
                        }
                    }
                    let y = out * v.amp
                    v.gl += stepL; v.gr += stepR
                    ol[i] += y * v.gl
                    orr[i] += y * v.gr
                }
                voices[vi] = v
            }
            done += m
        }
        if analog > 0 {
            // A filter that leans to one side leaves a standing offset: taken out here.
            let k = 2 * .pi * 6 / sr
            for i in 0..<n {
                dcL += (outL[i] - dcL) * k; dcR += (outR[i] - dcR) * k
                outL[i] -= dcL; outR[i] -= dcR
            }
        }
        chorus.run(outL, outR, n, amount: p.chorus, sr: sr)
        if p.body > 0.001 {
            if bodyRate != sr {
                bodyRate = sr
                for (i, m) in Synth.bodyModes.enumerated() { bodyL[i].set(m.hz, q: m.q, sr: sr); bodyR[i].set(m.hz, q: m.q, sr: sr) }
                bodyTopL.set(5200, q: 0.7, sr: sr); bodyTopR.set(5200, q: 0.7, sr: sr)
            }
            let wet = p.body, dry = 1 - 0.88 * wet
            for i in 0..<n {
                let xl = outL[i], xr = outR[i]
                var sl: Float = 0, sr2: Float = 0
                for k in 0..<Synth.bodyModes.count {
                    let g = Synth.bodyModes[k].gain
                    sl += bodyL[k].bandpass(xl) * g
                    sr2 += bodyR[k].bandpass(xr) * g
                }
                outL[i] = xl * dry + bodyTopL.lowpass(sl) * wet * 1.5
                outR[i] = xr * dry + bodyTopR.lowpass(sr2) * wet * 1.5
            }
        }
        let vol = p.volume * 0.8 * Synth.makeup
        for i in 0..<n {
            outL[i] = fastTanh(outL[i] * vol)
            outR[i] = fastTanh(outR[i] * vol)
        }
        for vi in 0..<Synth.voiceCount where voices[vi].active && voices[vi].gate {
            let nn = voices[vi].note
            if nn < 64 { lowBits |= 1 << UInt64(nn) } else if nn < 128 { highBits |= 1 << UInt64(nn - 64) }
        }
        activeLow = lowBits; activeHigh = highBits
        var newest = -1
        for vi in 0..<Synth.voiceCount where voices[vi].active { if newest < 0 || voices[vi].age > voices[newest].age { newest = vi } }
        if newest >= 0 {
            let v = voices[newest]
            let track = powf(2, Float(v.note - 60) / 12 * p.keyTrack)
            watchCut = clampf(30 * powf(600, p.cutoff) * track * powf(2, p.envAmount * v.fenv * 7 + (v.vel - 0.7) * 1.2), 20, min(SynthFilter.top, sr * 0.45))
            watchFreq = v.freq
            watchAmp = v.amp; watchFenv = v.fenv
            watchAmpStage = v.ampStage; watchFStage = v.fStage
            watchNote = v.note; watchVel = v.vel
        }
        watchLfo = lfoPhase; watchLfoValue = SynthMod.lfo(p.lfoShape, lfoPhase, turn: lfoTurn)
        watchActive = newest >= 0
    }
}
