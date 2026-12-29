import Foundation
import AVFoundation
import Accelerate
import os

/// One mixer channel: trim, three-band EQ, filter, fader and crossfader side.
final class ChannelStrip {
    var trimDB: Float = 0
    var eqHi: Float = 0.5
    var eqMid: Float = 0.5
    var eqLo: Float = 0.5
    var filter: Float = 0.5
    var fader: Float = 1
    /// -1 = left side of the crossfader, 0 = not on the crossfader, 1 = right side.
    var xfSide = 0
    var cue = false
    /// While any out is soloed, only the soloed ones reach the master (the headphones still hear what is cued).
    var solo = false

    /// Pre-fader level, already decayed for a meter.
    private(set) var peak: Float = 0

    private var lo = [Biquad(), Biquad()], mid = [Biquad(), Biquad()], hi = [Biquad(), Biquad()]
    private var svf = [SVF(), SVF()]
    private var lastLo: Float = -1, lastMid: Float = -1, lastHi: Float = -1
    private var filt = Smooth(0.5, ms: 20)
    private var lastTrim: Float = 1
    fileprivate var lastGain: Float = 0

    /// Knob position to dB: the centre is flat, fully left removes the band, fully right adds 6 dB.
    /// Back to the state of a strip nobody has touched, for an out that is brought into use.
    func restart() {
        trimDB = 0; eqHi = 0.5; eqMid = 0.5; eqLo = 0.5; filter = 0.5; fader = 0.8
        xfSide = 0; cue = false; solo = false; peak = 0; lastGain = 0; lastTrim = 1
        lo = [Biquad(), Biquad()]; mid = [Biquad(), Biquad()]; hi = [Biquad(), Biquad()]
        svf = [SVF(), SVF()]
        lastLo = -1; lastMid = -1; lastHi = -1
        filt = Smooth(0.5, ms: 20)
    }

    static func eqDB(_ k: Float) -> Float {
        k >= 0.5 ? (k - 0.5) * 12 : -powf((0.5 - k) * 2, 1.6) * 36
    }

    func process(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int, sr: Float) {
        let trim = dbToLin(trimDB)
        rampGain(l, r, n, from: lastTrim, to: trim)
        lastTrim = trim

        if eqLo != lastLo { for c in 0..<2 { lo[c].setLowShelf(200, gainDB: ChannelStrip.eqDB(eqLo), sr: sr) }; lastLo = eqLo }
        if eqMid != lastMid { for c in 0..<2 { mid[c].setPeak(1000, q: 0.6, gainDB: ChannelStrip.eqDB(eqMid), sr: sr) }; lastMid = eqMid }
        if eqHi != lastHi { for c in 0..<2 { hi[c].setHighShelf(4000, gainDB: ChannelStrip.eqDB(eqHi), sr: sr) }; lastHi = eqHi }
        let flat = eqLo == 0.5 && eqMid == 0.5 && eqHi == 0.5
        if !flat {
            for i in 0..<n {
                l[i] = hi[0].process(mid[0].process(lo[0].process(l[i])))
                r[i] = hi[1].process(mid[1].process(lo[1].process(r[i])))
            }
        }

        var done = 0
        while done < n {
            let m = min(64, n - done)
            var f = filt.y
            for _ in 0..<m { f = filt.next(filter) }
            let d = f - 0.5
            if abs(d) > 0.02 {
                let pl = l + done, pr = r + done
                if d < 0 {
                    let cut = 20000 * powf(60.0 / 20000.0, min(1, -d / 0.48))
                    svf[0].set(cut, q: 1.3, sr: sr); svf[1].set(cut, q: 1.3, sr: sr)
                    for i in 0..<m { pl[i] = svf[0].lowpass(pl[i]); pr[i] = svf[1].lowpass(pr[i]) }
                } else {
                    let cut = 20 * powf(9000.0 / 20.0, min(1, d / 0.48))
                    svf[0].set(cut, q: 1.3, sr: sr); svf[1].set(cut, q: 1.3, sr: sr)
                    for i in 0..<m { pl[i] = svf[0].highpass(pl[i]); pr[i] = svf[1].highpass(pr[i]) }
                }
            }
            done += m
        }
    }

    fileprivate func meter(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, _ n: Int, decay: Float) {
        peak = max(blockPeak(l, r, n), peak * decay)
    }
}

/// Writes the master output to a WAV file from a background queue.
final class Recorder {
    private let ring = StereoRing(capacityPow2: 1 << 19)
    private var read = 0
    private var file: AVAudioFile?
    private var timer: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "puls.recorder")
    private(set) var recording = false
    private(set) var url: URL?
    private(set) var seconds: Double = 0
    private var sr: Double = 48000

    /// Called on the audio thread.
    @inline(__always) func push(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, _ n: Int) {
        guard recording else { return }
        for i in 0..<n { ring.write(l[i], r[i]) }
    }

    func start(sampleRate: Double) throws -> URL {
        let dir = FileManager.default.urls(for: .musicDirectory, in: .userDomainMask)[0].appendingPathComponent("Puls", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let target = dir.appendingPathComponent("Set \(fmt.string(from: Date())).wav")
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
        ]
        let f = try AVAudioFile(forWriting: target, settings: settings)
        sr = sampleRate
        queue.sync {
            file = f
            read = ring.written
            seconds = 0
        }
        url = target
        recording = true
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 0.1, repeating: 0.1)
        t.setEventHandler { [weak self] in self?.drain() }
        t.resume()
        timer = t
        return target
    }

    func stop() {
        recording = false
        timer?.cancel(); timer = nil
        queue.sync {
            drain()
            file = nil
        }
    }

    private func drain() {
        guard let file else { return }
        let available = ring.written - read
        guard available > 0 else { return }
        let count = min(available, ring.capacity)
        if available > ring.capacity { read = ring.written - count }
        guard let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(count)),
              let ch = buf.floatChannelData else { return }
        for i in 0..<count {
            let idx = (read + i) & ring.mask
            ch[0][i] = ring.l[idx]; ch[1][i] = ring.r[idx]
        }
        buf.frameLength = AVAudioFrameCount(count)
        try? file.write(from: buf)
        read += count
        seconds += Double(count) / sr
    }
}

/// Renders the whole instrument: two decks, the synth and the live input through four
/// channel strips and two effect units into the master (and a headphone cue bus).
final class Mixer {
    static let deckA = 0, deckB = 1, synthCh = 2, inputCh = 3, padCh = 4
    /// The outs the mixer starts with (A, B, SYNTH, INPUT, PAD); more can be added, up to `maxOuts`.
    static let channelCount = 5
    /// Room is set aside for this many outs and instruments, so adding one never allocates while sound runs.
    static let maxOuts = 16
    /// Room for the performer's own and for a show's on top: the psy show brings six.
    static let maxInstruments = 16
    /// Inputs of the sound card that are read, and input strips that can listen to them.
    static let maxInputChannels = 8
    static let maxInputs = 4

    /// Something that makes sound from notes: a synth engine, which also keeps the notes (held keys,
    /// the arpeggiator, notes scheduled ahead), and optionally a plug-in that sounds in its place.
    final class Instrument {
        let engine: Synth
        fileprivate(set) var plugin: PluginUnit?
        /// The out its sound goes to.
        var out: Int
        /// The instrument is a drum kit: the engine's notes strike these drums and the synth itself is silent.
        let kit: DrumMachine?
        /// The notes that kit is played with when a plug-in sounds in its place.
        let kitMap = UnsafeMutablePointer<UInt8>.allocate(capacity: 16)
        fileprivate let kitOffs = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
        fileprivate var kitOffCount = 0
        init(engine: Synth, out: Int, kit: DrumMachine? = nil) {
            self.engine = engine; self.out = out; self.kit = kit
            setKitNotes(Mixer.kitNotes)
        }
        deinit { kitMap.deallocate(); kitOffs.deallocate() }
        func setKitNotes(_ notes: [UInt8]) { for i in 0..<16 { kitMap[i] = i < notes.count ? notes[i] : Mixer.kitNotes[i] } }
    }
    /// Where an instrument's VOLUME knob starts: there a kit sounds as loud as the drums.
    static let kitVolume: Float = 0.7
    static let maxFrames = 4096

    private(set) var sr: Double
    let decks: [Deck]
    let synth: Synth
    let input: InputStrip
    let drums: DrumMachine
    /// Audio Unit plug-ins: an insert on every channel and the master, and an instrument for the synth channel.
    let plugins = PluginRack()
    /// The last 4096 samples the synth channel's instrument produced, for the synth panel's scope.
    /// The last 4096 samples every instrument produced, one ring each, for the synth panels' scopes.
    static let synthScopeMask = 4095
    let synthScopes = allocFloats(4096 * Mixer.maxInstruments)
    let synthScopeAt: UnsafeMutablePointer<Int> = { let p = UnsafeMutablePointer<Int>.allocate(capacity: Mixer.maxInstruments); p.initialize(repeating: 0, count: Mixer.maxInstruments); return p }()
    @inline(__always) func synthScope(_ instrument: Int) -> UnsafeMutablePointer<Float> { synthScopes + 4096 * min(max(0, instrument), Mixer.maxInstruments - 1) }
    /// One strip for every out there is room for; `outActive` says which are in use.
    let strips: [ChannelStrip]
    let outActive: UnsafeMutablePointer<Bool>
    /// Where the sources that are not instruments go: deck A, deck B, (the first input: see `inputOut`), the drums.
    let routes: UnsafeMutablePointer<Int>
    static let routeDeckA = 0, routeDeckB = 1, routeInput = 2, routeDrums = 3
    private var instrumentLock = os_unfair_lock_s()
    private var instruments = [Instrument?](repeating: nil, count: Mixer.maxInstruments)
    /// The instrument whose plug-in is the drums' kit, or -1: the drum machine's strikes go to it as notes.
    var drumKit = -1
    /// The sixteen drums as the notes of a General MIDI kit: kick, kick, low toms, snare, clap, second
    /// snare, a tom, two toms, side stick, pedal hat, crash, ride, open hat, closed hat.
    static let kitNotes: [UInt8] = [36, 36, 41, 43, 38, 39, 40, 47, 45, 48, 37, 44, 49, 51, 46, 42]
    /// The notes the kit in use is played with: General MIDI unless the kit is laid out otherwise.
    let kitMap: UnsafeMutablePointer<UInt8> = {
        let p = UnsafeMutablePointer<UInt8>.allocate(capacity: 16)
        for i in 0..<16 { p[i] = Mixer.kitNotes[i] }
        return p
    }()
    func setKitNotes(_ notes: [UInt8]) { for i in 0..<16 { kitMap[i] = i < notes.count ? notes[i] : Mixer.kitNotes[i] } }
    private let drumOffs = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
    private var drumOffCount = 0
    let fx: [FXUnit]
    let recorder = Recorder()
    /// What the inputs play in a performance, recorded and played back.
    let tape = InputTape()
    private let ownL = allocFloats(Mixer.maxFrames), ownR = allocFloats(Mixer.maxFrames)

    var crossfader: Float = 0.5
    var master: Float = 0.8
    var cueMix: Float = 0.5
    var cueVolume: Float = 0.8
    /// Tempo used when no deck is playing.
    var manualBPM: Double = 120

    // Read by the UI and the visuals.
    private(set) var masterPeakL: Float = 0
    private(set) var masterPeakR: Float = 0
    private(set) var limiting: Float = 0
    private(set) var clock = BeatClock()
    private(set) var masterDeck = -1
    /// Set by Link while no deck is playing: how far the transport is from the shared bar, in beats.
    /// The audio thread walks the transport onto it a little every block.
    var linkOffset: Double = 0
    /// True while Puls follows a Link session rather than setting its beat.
    var linkFollowing = false
    /// A beat counter that only ever moves forward at the current tempo, kept in step with
    /// the master deck's beat. Scripts and scheduled notes are timed against it.
    private(set) var transport: Double = 0
    /// Set to start the transport again from zero at the next block.
    var transportReset = false
    /// Where that start is, in beats: the sequencer starts a little ahead of a bar, or a count-in ahead of it.
    var transportStart: Double = 0
    /// The click: heard on every beat from one beat up to (not including) another.
    var clickLevel: Float = 0.1
    var clickFrom = Double.infinity, clickTo = -Double.infinity
    private var clickBeat = Double.nan, clickPos = Int.max, clickHigh = false
    private(set) var renderLoad: Float = 0
    let scope = StereoRing(capacityPow2: 16384)
    /// What LISTEN hears: 0 and 1 the decks, 2 everything, from 10 the inputs as they come in, from 100 the instruments.
    let ear = StereoRing(capacityPow2: 1 << 18)
    var earSource = -1
    private func hear(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, _ n: Int) { for k in 0..<n { ear.write(l[k], r[k]) } }

    // The audio I/O layer fills these before calling render.
    let inBuf = allocFloats(Mixer.maxInputChannels * Mixer.maxFrames)
    @inline(__always) func input(channel: Int) -> UnsafeMutablePointer<Float> { inBuf + min(max(0, channel), Mixer.maxInputChannels - 1) * Mixer.maxFrames }
    var inputLive = false
    /// How late the input is against what is heard, in samples: the sound card's way out and in, and the buffers between.
    var inputLag = 0
    /// The input strips: the first is always there (`input`), the others are brought into use as
    /// inputs are added. Each listens to one input of the sound card and goes to an out.
    let inputStrips: [InputStrip]
    /// A loop recorder for each input, playing and recording on the transport's bars.
    let loopers: [Looper] = (0..<Mixer.maxInputs).map { _ in Looper() }
    /// The sequencer runs: its channels (the drums, the note lanes, the loops) play. The drums
    /// have their own switch on top of it (`drums.running`).
    var seqRunning = false
    let inputActive: UnsafeMutablePointer<Bool>
    let inputOut: UnsafeMutablePointer<Int>

    private let chL = allocFloats(Mixer.maxFrames), chR = allocFloats(Mixer.maxFrames)
    /// One stereo bus per out: the sources sent to an out are added up here before its strip.
    private let bus = allocFloats(Mixer.maxOuts * 2 * Mixer.maxFrames)
    private let filled: UnsafeMutablePointer<Bool> = { let p = UnsafeMutablePointer<Bool>.allocate(capacity: Mixer.maxOuts); p.initialize(repeating: false, count: Mixer.maxOuts); return p }()
    private let sumL = allocFloats(Mixer.maxFrames), sumR = allocFloats(Mixer.maxFrames)
    private let cueSumL = allocFloats(Mixer.maxFrames), cueSumR = allocFloats(Mixer.maxFrames)
    private var freeBeat: Double = 0
    private var previewLock = os_unfair_lock_s()
    private var previewTrack: TrackBuffer?
    private var previewPos = 0
    /// True while a pre-listen is playing.
    private(set) var previewPlaying = false
    private var lastMaster: Float = 0
    private var limEnv: Float = 0

    init(sampleRate: Double) {
        sr = sampleRate
        decks = [Deck(index: 0, sr: sampleRate), Deck(index: 1, sr: sampleRate)]
        synth = Synth(sr: Float(sampleRate))
        inputStrips = (0..<Mixer.maxInputs).map { _ in InputStrip(sr: Float(sampleRate)) }
        input = inputStrips[0]
        inputActive = .allocate(capacity: Mixer.maxInputs)
        inputActive.initialize(repeating: false, count: Mixer.maxInputs)
        inputActive[0] = true
        inputOut = .allocate(capacity: Mixer.maxInputs)
        inputOut.initialize(repeating: Mixer.inputCh, count: Mixer.maxInputs)
        drums = DrumMachine(sr: sampleRate)
        strips = (0..<Mixer.maxOuts).map { _ in ChannelStrip() }
        outActive = .allocate(capacity: Mixer.maxOuts)
        outActive.initialize(repeating: false, count: Mixer.maxOuts)
        for i in 0..<Mixer.channelCount { outActive[i] = true }
        routes = .allocate(capacity: 4)
        routes[Mixer.routeDeckA] = Mixer.deckA; routes[Mixer.routeDeckB] = Mixer.deckB
        routes[Mixer.routeInput] = Mixer.inputCh; routes[Mixer.routeDrums] = Mixer.padCh
        instruments[0] = Instrument(engine: synth, out: Mixer.synthCh)
        strips[0].xfSide = -1
        strips[1].xfSide = 1
        strips[2].fader = 0.8
        strips[3].fader = 0.8
        strips[4].fader = 0.85
        fx = [FXUnit(sr: Float(sampleRate), defaults: [.filter, .delay, .reverb]),
              FXUnit(sr: Float(sampleRate), defaults: [.flanger, .gater, .beatRepeat]),
              FXUnit(sr: Float(sampleRate), defaults: [.phaser, .chorus, .drive]),
              FXUnit(sr: Float(sampleRate), defaults: [.crush, .delay, .reverb])]
    }

    // MARK: Outs and instruments (main thread)

    /// Brings an out into use, with a strip in its starting state, or takes it out of use.
    func setOut(_ index: Int, active: Bool) {
        guard index >= 0, index < Mixer.maxOuts else { return }
        if active, !outActive[index] { strips[index].restart() }
        outActive[index] = active
    }

    func instrument(_ index: Int) -> Instrument? {
        guard index >= 0, index < Mixer.maxInstruments else { return nil }
        os_unfair_lock_lock(&instrumentLock)
        defer { os_unfair_lock_unlock(&instrumentLock) }
        return instruments[index]
    }

    /// Puts an instrument in a place, or empties the place. The first place always holds the first synth.
    func setInstrument(_ index: Int, _ instrument: Instrument?) {
        guard index > 0, index < Mixer.maxInstruments else { return }
        os_unfair_lock_lock(&instrumentLock)
        let old = instruments[index]
        instruments[index] = instrument
        os_unfair_lock_unlock(&instrumentLock)
        _ = old
    }

    /// Gives an instrument a plug-in that sounds in its synth's place, or takes it away.
    func setPlugin(_ unit: PluginUnit?, instrument index: Int) {
        guard index >= 0, index < Mixer.maxInstruments else { return }
        os_unfair_lock_lock(&instrumentLock)
        let old = instruments[index]?.plugin
        instruments[index]?.plugin = unit
        os_unfair_lock_unlock(&instrumentLock)
        _ = old
    }

    /// A drum machine's strikes, as the notes of a kit in a plug-in. Each is let go at the start of the
    /// next block: a drum sample plays itself out.
    private func strike(_ plugin: PluginUnit, _ drums: DrumMachine, _ map: UnsafeMutablePointer<UInt8>, _ offs: UnsafeMutablePointer<UInt8>, _ offCount: inout Int) {
        for k in 0..<offCount { plugin.note(offs[k], velocity: 0, offset: 0) }
        offCount = 0
        for k in 0..<drums.hitsOutCount {
            let h = drums.hitsOut[k]
            let note = map[Int((h >> 16) & 0x7F) % 16]
            plugin.note(note, velocity: UInt8((h >> 24) & 0x7F), offset: Int(h & 0xFFFF))
            if offCount < 64 { offs[offCount] = note; offCount += 1 }
        }
    }

    /// Another kit's kicks join the drums' own for DUCK, while there is room among the four of a block.
    private func addKicks(_ more: (Int, Int, Int, Int)) {
        func add(_ at: Int) {
            guard at >= 0 else { return }
            if clock.kicks.0 < 0 { clock.kicks.0 = at } else if clock.kicks.1 < 0 { clock.kicks.1 = at }
            else if clock.kicks.2 < 0 { clock.kicks.2 = at } else if clock.kicks.3 < 0 { clock.kicks.3 = at }
        }
        add(more.0); add(more.1); add(more.2); add(more.3)
    }

    func setSampleRate(_ v: Double) {
        sr = v
        decks.forEach { $0.setSampleRate(v) }
        for i in 0..<Mixer.maxInstruments { instrument(i)?.engine.setSampleRate(Float(v)); instrument(i)?.kit?.setSampleRate(v) }
        inputStrips.forEach { $0.setSampleRate(Float(v)) }
        drums.setSampleRate(v)
    }

    /// Plays a rendered pre-listen once, to the headphones when the device has them; nil stops it.
    func playPreview(_ track: TrackBuffer?) {
        os_unfair_lock_lock(&previewLock)
        previewTrack = track
        previewPos = 0
        previewPlaying = track != nil
        os_unfair_lock_unlock(&previewLock)
    }

    private func updateSync() {
        let a = decks[0], b = decks[1]
        // The master is the playing deck that is not following the other one.
        let cur = masterDeck
        let curOK = cur >= 0 && decks[cur].playing && decks[cur].bpm > 0
        if !curOK || (decks[cur].sync && decks[1 - cur].playing && !decks[1 - cur].sync) {
            if a.playing && a.bpm > 0 && !(a.sync && b.playing && b.bpm > 0) { masterDeck = 0 }
            else if b.playing && b.bpm > 0 { masterDeck = 1 }
            else if a.playing && a.bpm > 0 { masterDeck = 0 }
            else if !curOK { masterDeck = -1 }
        }
        // How far a deck must step to land on the other's beat: the short way round, but never off
        // either end of the track (a deck at its very start steps forward instead of back).
        func step(_ d: Deck, onto o: Deck) -> Double? {
            guard let pd = d.beatPhase(at: d.position), let po = o.beatPhase(at: o.position) else { return nil }
            var e = po - pd
            if e > 0.5 { e -= 1 } else if e < -0.5 { e += 1 }
            var shift = e * d.beatLength
            if d.position + shift < 0 { shift += d.beatLength }
            if d.position + shift > Double(d.frames - 2) { shift -= d.beatLength }
            return shift
        }
        for d in decks {
            let o = decks[1 - d.index]
            let follows = d.sync && d.bpm > 0 && o.loaded && o.bpm > 0 && !(o.sync && masterDeck == d.index)
            guard follows else {
                d.syncTrim = 0
                // This deck was just started while the other, which follows it, is already playing: it
                // steps onto that deck's beat now, before anything of it has been heard, rather than
                // leave the playing deck to creep over. (The request waits until the deck is seen
                // playing and has made any jump it was asked for; PLAY sets the two a moment apart.)
                if d.phaseSyncRequest, d.playing, !d.seekPending {
                    d.phaseSyncRequest = false
                    if o.playing, o.sync, d.bpm > 0, o.bpm > 0, let shift = step(d, onto: o) { d.pendingShift = shift }
                }
                continue
            }
            d.tempo = o.bpm * o.tempo / d.bpm
            guard d.playing, o.playing, let pd = d.beatPhase(at: d.position), let po = o.beatPhase(at: o.position) else {
                d.syncTrim = 0
                // Playing alone there is no beat to step onto, and the request must not wait for the
                // other deck: when that one starts, it is the one that steps (see above).
                if d.playing, !o.playing { d.phaseSyncRequest = false }
                continue
            }
            var e = po - pd
            if e > 0.5 { e -= 1 } else if e < -0.5 { e += 1 }
            if d.seekPending {
                // The deck is about to jump; its phase is only worth measuring once it has landed.
                d.syncTrim = 0
            } else if d.phaseSyncRequest {
                d.phaseSyncRequest = false
                d.pendingShift = step(d, onto: o) ?? 0
                d.syncTrim = 0
            } else if !d.scratching {
                d.syncTrim = min(0.03, max(-0.03, e * 1.5))
            }
        }
    }

    private func updateClock(_ n: Int) {
        var c = BeatClock()
        c.sr = Float(sr)
        if masterDeck >= 0, decks[masterDeck].playing, decks[masterDeck].bpm > 0 {
            let d = decks[masterDeck]
            let bpm = d.bpm * d.tempo * (1 + d.bend)
            c.bpm = Float(bpm)
            c.beat = (d.position - d.gridOffset) / d.beatLength
            c.beatsPerSample = bpm / 60 / sr
            freeBeat = c.beat
        } else {
            c.bpm = Float(manualBPM)
            c.beatsPerSample = manualBPM / 60 / sr
            c.beat = freeBeat
            freeBeat += Double(n) * c.beatsPerSample
        }
        PluginUnit.tempo = Double(c.bpm)
        if transportReset {
            transport = transportStart
            transportReset = false
            transportStart = 0
            synth.dropScheduled = true
            drums.dropScheduled = true
        }
        if masterDeck >= 0, decks[masterDeck].playing, decks[masterDeck].bpm > 0 {
            // Lean toward the master deck's beat so scheduled notes land on it.
            var e = (c.beat - c.beat.rounded(.down)) - (transport - transport.rounded(.down))
            if e > 0.5 { e -= 1 } else if e < -0.5 { e += 1 }
            transport += e * 0.15
        } else if linkOffset != 0 {
            // Free of any deck: walk toward the bar the Link session is on. A large gap (just joined)
            // is taken quickly, a small one gently so notes already scheduled stay in place.
            let step = abs(linkOffset) > 0.25 ? linkOffset * 0.25 : linkOffset * 0.06
            transport += step
            linkOffset -= step
        }
        if linkFollowing, masterDeck < 0 {
            // The beat the lights, the arpeggiator and the synced effects count is kept on the same bar.
            var e = (transport - freeBeat).truncatingRemainder(dividingBy: 4)
            if e > 2 { e -= 4 } else if e < -2 { e += 4 }
            freeBeat += e * 0.2
        }
        c.transport = transport
        transport += Double(n) * c.beatsPerSample
        clock = c
    }

    /// Adds what a source just played (in `chL`/`chR`) to the bus of an out; to the fallback when
    /// that out is not in use. The first source into a bus is copied, so one source alone arrives untouched.
    @inline(__always) private func deliver(_ out: Int, _ n: Int, fallback: Int) {
        let o = out >= 0 && out < Mixer.maxOuts && outActive[out] ? out : fallback
        let l = bus + o * 2 * Mixer.maxFrames, r = l + Mixer.maxFrames
        if filled[o] {
            vDSP_vadd(l, 1, chL, 1, l, 1, vDSP_Length(n))
            vDSP_vadd(r, 1, chR, 1, r, 1, vDSP_Length(n))
        } else {
            memcpy(l, chL, n * 4); memcpy(r, chR, n * 4)
            filled[o] = true
        }
    }

    /// The click for counting in and recording: to the headphones when there are spare outputs, and never into the
    /// recording of the performance.
    private func click(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int, _ fsr: Float) {
        let beat = clock.transport.rounded(.up)
        var from = 0
        if beat >= clickFrom, beat < clickTo, beat != clickBeat, beat < clock.transport + Double(n) * clock.beatsPerSample {
            clickBeat = beat
            clickPos = 0
            clickHigh = Int(beat) % 4 == 0
            from = min(n - 1, max(0, Int((beat - clock.transport) / clock.beatsPerSample)))
        }
        let length = Int(fsr * 0.05)
        guard clickPos < length else { return }
        let w = 2 * Float.pi * (clickHigh ? 1760 : 1175) / fsr
        for i in from..<n where clickPos < length {
            let v = sinf(Float(clickPos) * w) * expf(-Float(clickPos) / (0.009 * fsr)) * clickLevel
            l[i] = clampf(l[i] + v, -1, 1); r[i] = clampf(r[i] + v, -1, 1)
            clickPos += 1
        }
    }

    /// Renders `n` frames of master output and, when the device has spare outputs, the cue bus.
    func render(_ n: Int, _ outL: UnsafeMutablePointer<Float>, _ outR: UnsafeMutablePointer<Float>,
                cueL: UnsafeMutablePointer<Float>?, cueR: UnsafeMutablePointer<Float>?) {
        let started = mach_absolute_time()
        let bytes = n * 4
        memset(sumL, 0, bytes); memset(sumR, 0, bytes)
        memset(cueSumL, 0, bytes); memset(cueSumR, 0, bytes)
        updateSync()
        updateClock(n)
        let fsr = Float(sr)
        let decay = expf(-Float(n) / (0.35 * fsr))
        let x = crossfader
        let gA: Float = x <= 0.5 ? 1 : cosf((x - 0.5) * .pi)
        let gB: Float = x >= 0.5 ? 1 : cosf((0.5 - x) * .pi)

        // 1. Every source plays into the bus of the out it is sent to.
        for o in 0..<Mixer.maxOuts { filled[o] = false }
        decks[0].render(chL, chR, n)
        if earSource == 0 { hear(chL, chR, n) }
        deliver(routes[Mixer.routeDeckA], n, fallback: Mixer.deckA)
        decks[1].render(chL, chR, n)
        if earSource == 1 { hear(chL, chR, n) }
        deliver(routes[Mixer.routeDeckB], n, fallback: Mixer.deckB)
        // The drums come before the instruments: when a real kit in a plug-in plays them, this block's
        // strikes have to be known by the time that instrument is rendered.
        drums.render(chL, chR, n, clock: clock)
        // The kicks of this block, for every DUCK that follows them.
        clock.kicks = drums.kicks
        deliver(routes[Mixer.routeDrums], n, fallback: Mixer.padCh)
        if os_unfair_lock_trylock(&instrumentLock) {
            // The drum machine is silent itself only while the kit it is sent to is really there.
            drums.external = drumKit > 0 && drumKit < Mixer.maxInstruments && instruments[drumKit]?.plugin?.enabled == true
            for i in 0..<Mixer.maxInstruments {
                guard let instrument = instruments[i] else { continue }
                let engine = instrument.engine
                engine.silent = instrument.plugin?.enabled == true || instrument.kit != nil
                engine.render(chL, chR, n, clock: clock)
                if let kit = instrument.kit {
                    // A kit of its own: the notes strike its drums, here or in a plug-in.
                    kit.external = instrument.plugin?.enabled == true
                    kit.render(chL, chR, n, clock: clock, notes: engine.notesOut, noteCount: engine.notesOutCount,
                               level: engine.params.volume / Mixer.kitVolume)
                    addKicks(kit.kicks)
                }
                // A plug-in, when the instrument has one, plays the same notes in the synth's place.
                if let plugin = instrument.plugin, plugin.enabled {
                    if let kit = instrument.kit { strike(plugin, kit, instrument.kitMap, instrument.kitOffs, &instrument.kitOffCount) }
                    for k in 0..<(instrument.kit == nil ? engine.notesOutCount : 0) {
                        let e = engine.notesOut[k]
                        plugin.note(UInt8((e >> 16) & 0x7F), velocity: UInt8((e >> 24) & 0x7F), offset: Int(e & 0xFFFF))
                    }
                    for k in 0..<engine.bendsOutCount { plugin.bend(engine.bendsOut[k].value, offset: Int(engine.bendsOut[k].offset)) }
                    if i == drumKit {
                        strike(plugin, drums, kitMap, drumOffs, &drumOffCount)
                    }
                    plugin.generate(chL, chR, n)
                }
                let ring = synthScope(i)
                var at = synthScopeAt[i]
                for k in 0..<n { ring[at & Mixer.synthScopeMask] = (chL[k] + chR[k]) * 0.5; at &+= 1 }
                synthScopeAt[i] = at
                if earSource == 100 + i { hear(chL, chR, n) }
                deliver(instrument.out, n, fallback: Mixer.synthCh)
            }
            os_unfair_lock_unlock(&instrumentLock)
        }
        let taping = tape.recording, taped = tape.playing
        if taping || taped { tape.begin(transport: clock.transport, beatsPerSample: clock.beatsPerSample, sampleRate: sr, n) }
        for k in 0..<Mixer.maxInputs {
            let live = inputLive && inputActive[k], looper = loopers[k]
            // The loops of a performance are on its tape: the desk's own wait until it is over.
            let loops = looper.busy && !taped
            // An input with a loop goes on playing it when the sound card's input is off.
            guard live || loops || taping || taped else { continue }
            if live {
                let strip = inputStrips[k]
                if earSource == 10 + k { let c = input(channel: strip.channel); hear(c, c, n) }
                strip.process(input(channel: strip.channel), input(channel: strip.channel + 1), chL, chR, n, keep: loops)
            } else {
                memset(chL, 0, n * 4); memset(chR, 0, n * 4)
            }
            // On the tape the input and its loops are told apart: only the input comes in late.
            let monitored = live && inputStrips[k].monitor
            if taping {
                let bytes = n * MemoryLayout<Float>.size
                if monitored { memcpy(ownL, chL, bytes); memcpy(ownR, chR, bytes) } else { memset(ownL, 0, bytes); memset(ownR, 0, bytes) }
                if !loops { memset(chL, 0, bytes); memset(chR, 0, bytes) }
            }
            if loops {
                looper.run = seqRunning && clock.transport >= Double(drums.from) * 0.25
                looper.counting = seqRunning && !looper.run
                looper.heard = !taping && (!live || inputStrips[k].monitor)
                looper.lag = live ? inputLag : 0
                looper.pattern = drums.pattern
                looper.process(chL, chR, n, transport: clock.transport, beatsPerSample: clock.beatsPerSample)
            }
            if taping {
                tape.push(k, live: (ownL, ownR), loops: (chL, chR), n)
                vDSP_vadd(chL, 1, ownL, 1, chL, 1, vDSP_Length(n))
                vDSP_vadd(chR, 1, ownR, 1, chR, 1, vDSP_Length(n))
            }
            if taped { tape.add(k, chL, chR, n, sampleRate: sr) }
            deliver(inputOut[k], n, fallback: Mixer.inputCh)
        }
        if taped { tape.end() }

        // 2. Every out in use: its insert, its strip, the effect units it is sent to, its fader. While
        // any out is soloed the others are faded out at their fader, with what their effects add.
        var soloing = false
        for ch in 0..<Mixer.maxOuts where outActive[ch] && strips[ch].solo { soloing = true; break }
        for ch in 0..<Mixer.maxOuts where outActive[ch] {
            let chL = bus + ch * 2 * Mixer.maxFrames, chR = chL + Mixer.maxFrames
            if !filled[ch] { memset(chL, 0, bytes); memset(chR, 0, bytes) }
            plugins.process(insert: ch, chL, chR, n)
            let strip = strips[ch]
            strip.process(chL, chR, n, sr: fsr)
            for unit in fx { unit.process(channel: ch, chL, chR, n, clock: clock) }
            strip.meter(chL, chR, n, decay: decay)
            if strip.cue {
                vDSP_vadd(cueSumL, 1, chL, 1, cueSumL, 1, vDSP_Length(n))
                vDSP_vadd(cueSumR, 1, chR, 1, cueSumR, 1, vDSP_Length(n))
            }
            let side: Float = strip.xfSide < 0 ? gA : (strip.xfSide > 0 ? gB : 1)
            let gain = strip.fader * strip.fader * side * (soloing && !strip.solo ? 0 : 1)
            rampGain(chL, chR, n, from: strip.lastGain, to: gain)
            strip.lastGain = gain
            vDSP_vadd(sumL, 1, chL, 1, sumL, 1, vDSP_Length(n))
            vDSP_vadd(sumR, 1, chR, 1, sumR, 1, vDSP_Length(n))
        }

        plugins.process(insert: PluginRack.masterInsert, sumL, sumR, n)
        let mg = master * master * 1.1
        rampGain(sumL, sumR, n, from: lastMaster, to: mg)
        lastMaster = mg
        // Limiter: instant attack, slow release, so the output never clips.
        let rel = 1 - expf(-1 / (0.15 * fsr))
        var minGain: Float = 1
        for i in 0..<n {
            let m = max(abs(sumL[i]), abs(sumR[i]))
            limEnv = m > limEnv ? m : limEnv + (m - limEnv) * rel
            let g: Float = limEnv > 0.95 ? 0.95 / limEnv : 1
            if g < minGain { minGain = g }
            let a = sumL[i] * g, b = sumR[i] * g
            outL[i] = a; outR[i] = b
            scope.write(a, b)
        }
        limiting = 1 - minGain
        if earSource == 2 { hear(outL, outR, n) }
        var pl: Float = 0, pr: Float = 0
        vDSP_maxmgv(outL, 1, &pl, vDSP_Length(n))
        vDSP_maxmgv(outR, 1, &pr, vDSP_Length(n))
        masterPeakL = max(pl, masterPeakL * decay)
        masterPeakR = max(pr, masterPeakR * decay)
        recorder.push(outL, outR, n)

        if let cueL, let cueR {
            let mixv = cueMix, vol = cueVolume * cueVolume * 1.4
            for i in 0..<n {
                cueL[i] = clampf((cueSumL[i] * (1 - mixv) + outL[i] * mixv) * vol, -1, 1)
                cueR[i] = clampf((cueSumR[i] * (1 - mixv) + outR[i] * mixv) * vol, -1, 1)
            }
        }

        click(cueL ?? outL, cueR ?? outR, n, fsr)

        if previewPlaying, os_unfair_lock_trylock(&previewLock) {
            if let t = previewTrack {
                let count = min(n, t.frames - previewPos)
                if count > 0 {
                    var g: Float = 0.8
                    // With spare outputs the pre-listen goes to the headphones only; without, it has to share the speakers.
                    let dl = cueL ?? outL, dr = cueR ?? outR
                    vDSP_vsma(t.l + previewPos, 1, &g, dl, 1, dl, 1, vDSP_Length(count))
                    vDSP_vsma(t.r + previewPos, 1, &g, dr, 1, dr, 1, vDSP_Length(count))
                    var lo: Float = -1, hi: Float = 1
                    vDSP_vclip(dl, 1, &lo, &hi, dl, 1, vDSP_Length(count))
                    vDSP_vclip(dr, 1, &lo, &hi, dr, 1, vDSP_Length(count))
                    previewPos += count
                }
                if previewPos >= t.frames { previewPlaying = false; previewTrack = nil }
            }
            os_unfair_lock_unlock(&previewLock)
        }

        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        let ns = Double(mach_absolute_time() - started) * Double(tb.numer) / Double(tb.denom)
        let budget = Double(n) / sr * 1e9
        renderLoad = renderLoad * 0.95 + Float(ns / budget) * 0.05
    }
}
