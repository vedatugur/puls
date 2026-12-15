import Foundation
import QuartzCore

/// A one-minute melodic techno piece the app performs by itself, to show what it can do.
///
/// Nothing here is a recording. The show loads two tracks on the decks, plays the synth and
/// then works the same controls a performer would: faders, filters, effects, a loop roll,
/// scene changes. Every move goes through the ordinary control path, so the knobs turn on
/// screen and the stage reacts exactly as it does for a person.
final class Show {
    static let shared = Show()

    private struct Ramp {
        let param: Param
        let from: Double, to: Double
        let v0: Float, v1: Float
    }

    private(set) var running = false
    private var preparing = false
    private var events: [(beat: Double, order: Int, run: () -> Void)] = []
    private var ramps: [Ramp] = []
    private var next = 0
    private var beat = 0.0
    private var lastBeat = -1.0
    private var arpWanted = false
    private var leadKey = 0
    private let endBeat = 136.0

    private var app: AppModel { AppModel.shared }
    private var a: DeckModel { app.decks[0] }
    private var b: DeckModel { app.decks[1] }
    private var beatLength: Double { app.mixer.sr * 60 / ShowStems.bpm }
    /// Where the show is, in beats from its start.
    var currentBeat: Double { beat }

    // MARK: Starting and stopping

    func toggle() {
        if running || preparing { stop() } else { start() }
    }

    /// Writes the two tracks in the background, then begins.
    func start() {
        guard !running, !preparing else { return }
        preparing = true
        app.showButton.isOn = true
        let sr = app.mixer.sr
        DispatchQueue.global(qos: .userInitiated).async {
            let drums = ShowStems.drums(sampleRate: sr)
            let melody = ShowStems.melody(sampleRate: sr)
            DispatchQueue.main.async {
                guard self.preparing else { return }
                self.begin(drums, melody)
            }
        }
    }

    /// Begins at once, for rendering the show to a file.
    func startNow() {
        let sr = app.mixer.sr
        begin(ShowStems.drums(sampleRate: sr), ShowStems.melody(sampleRate: sr))
    }

    func stop() {
        let wasRunning = running
        running = false
        preparing = false
        app.showButton.isOn = false
        guard wasRunning else { return }
        a.deck.playing = false
        b.deck.playing = false
        tidy()
    }

    /// Called every display frame while the show runs. `elapsed` is the time since the last call.
    func tick(elapsed: Double) {
        guard running else { return }
        if b.deck.playing, !b.deck.ended, b.deck.loaded {
            beat = b.deck.position / beatLength
        } else {
            beat += elapsed * ShowStems.bpm / 60
        }
        step()
    }

    private func step() {
        for r in ramps where beat >= r.from && lastBeat < r.to {
            let t = Float(min(1, max(0, (beat - r.from) / (r.to - r.from))))
            r.param.set(r.v0 + (r.v1 - r.v0) * t)
        }
        while next < events.count, events[next].beat <= beat {
            events[next].run()
            next += 1
        }
        lastBeat = beat
        if beat >= endBeat {
            running = false
            app.showButton.isOn = false
            tidy()
        }
    }

    // MARK: Small helpers the score is written with

    private func at(_ beat: Double, _ run: @escaping () -> Void) { events.append((beat, events.count, run)) }

    private func ramp(_ p: Param, _ from: Double, _ to: Double, _ v0: Float, _ v1: Float) {
        ramps.append(Ramp(param: p, from: from, to: to, v0: v0, v1: v1))
    }

    private func want(_ t: Trigger, _ current: Bool, _ on: Bool) {
        if current != on { t.press(); t.release() }
    }

    private func knob(_ key: String) -> Param { app.synth.knobs[key]! }

    private func patch(_ values: [String: Float], waves: [Int]) {
        for (key, k) in app.synth.knobs where key != "volume" && key != "cutoff" { k.set(values[key] ?? k.def) }
        app.synth.setWave(0, waves[0])
        app.synth.setWave(1, waves[1])
    }

    /// Hands the arpeggiator a new chord. With latch on, it keeps playing it after the keys are let go.
    private func chord(_ notes: [Int]) {
        for (i, n) in notes.enumerated() { app.synth.noteDown(key: 800 + i, note: n, velocity: 0.8) }
        for i in notes.indices { app.synth.noteUp(key: 800 + i) }
    }

    private func arp(_ on: Bool) {
        let p = app.synth.engine.params
        want(app.synth.latch, p.arpLatch, on)
        want(app.synth.arp, p.arpOn, on)
        arpWanted = on
        if !on { app.synth.engine.allNotesOff() }
    }

    private func slot(_ unit: Int, _ index: Int, type: FXType, amount: Float, param: Float, on: Bool) {
        let s = app.fx[unit].slots[index]
        if s.type != type { s.setType(type, keepAmount: true) }
        s.amount.set(amount)
        s.param.set(param)
        want(s.on, app.fx[unit].unit.slots[index].on, on)
    }

    private func slotOn(_ unit: Int, _ index: Int, _ on: Bool) {
        want(app.fx[unit].slots[index].on, app.fx[unit].unit.slots[index].on, on)
    }

    private func macro(_ name: String) -> Param { app.stage.macros.first { $0.name == name }!.knob }

    /// A lead note that overlaps the one before it, so the synth glides between them.
    private func lead(_ note: Int, _ beat: Double, _ length: Double) {
        let key = 850 + leadKey
        leadKey += 1
        at(beat) { [unowned self] in self.app.synth.noteDown(key: key, note: note, velocity: 0.9) }
        at(beat + length + 0.06) { [unowned self] in self.app.synth.noteUp(key: key) }
    }

    // MARK: Setting the table

    private static let arpPatch: [String: Float] = [
        "mix": 0.5, "detune": 0.2, "sub": 0.25, "unison": 0, "reso": 0.4, "env": 0.55, "key": 0.4,
        "fa": 0.05, "fd": 0.44, "fs": 0.08, "fr": 0.4, "aa": 0.03, "ad": 0.5, "as": 0.25, "ar": 0.42, "glide": 0,
    ]
    private static let leadPatch: [String: Float] = [
        "mix": 0.5, "detune": 0.3, "sub": 0.2, "unison": 0.5, "spread": 0.55, "reso": 0.15, "env": 0.25, "key": 0.5,
        "fa": 0.3, "fd": 0.6, "fs": 0.6, "fr": 0.6, "aa": 0.35, "ad": 0.6, "as": 0.85, "ar": 0.62,
        "glide": 0.35, "lfoPitch": 0.06, "lfoRate": 0.72,
    ]

    private func begin(_ drums: TrackBuffer, _ melody: TrackBuffer) {
        preparing = false
        events.removeAll(); ramps.removeAll()
        next = 0; beat = 0; lastBeat = -1; leadKey = 0

        // Decks.
        app.synth.engine.allNotesOff()
        a.installStem(drums, title: "Davul ve bas", bpm: ShowStems.bpm)
        b.installStem(melody, title: "Pad ve motif", bpm: ShowStems.bpm)
        a.quantize = true
        want(a.syncButton, a.sync, false)
        want(b.syncButton, b.sync, false)
        a.tempo.set(0.5); b.tempo.set(0.5)
        a.deck.tempo = 1; b.deck.tempo = 1
        app.setManualBPM(ShowStems.bpm)

        // Mixer.
        for s in app.strips {
            s.gain.set(0.5); s.hi.set(0.5); s.mid.set(0.5); s.lo.set(0.5); s.filter.set(0.5)
            s.setFX(0, s.index == Mixer.synthCh)
            s.setFX(1, s.index == Mixer.deckB)
        }
        app.strips[0].fader.set(0.86)
        app.strips[0].filter.set(0.24)
        app.strips[1].fader.set(0)
        app.strips[2].fader.set(0.5)
        app.crossfader.set(0.5)
        app.master.set(0.9)

        // Effects: unit 1 on the synth, unit 2 on the melody deck.
        slot(0, 0, type: .filter, amount: 0.5, param: 0.3, on: false)
        slot(0, 1, type: .delay, amount: 0.3, param: 0.31, on: true)
        slot(0, 2, type: .reverb, amount: 0.25, param: 0.6, on: true)
        slot(1, 0, type: .reverb, amount: 0.45, param: 0.8, on: false)
        slot(1, 1, type: .gater, amount: 0, param: 0.375, on: false)
        slot(1, 2, type: .delay, amount: 0.6, param: 0.44, on: false)
        app.fx.forEach { $0.mix.set(1); want($0.power, $0.unit.on, true) }

        // Synth.
        patch(Show.arpPatch, waves: [1, 0])
        knob("cutoff").set(0.22)
        knob("volume").set(0.95)
        app.synth.setArp(mode: 2, rate: 2, octaves: 2)
        arp(true)

        // Stage.
        app.stage.macros.forEach { $0.knob.reset() }
        app.sceneButtons[2].press()

        score()
        events.sort { $0.beat == $1.beat ? $0.order < $1.order : $0.beat < $1.beat }

        // The melody deck keeps time; the drum deck follows it, so it can loop and come back on the beat.
        want(a.syncButton, a.sync, true)
        b.play.press()
        a.play.press()
        running = true
        app.showButton.isOn = true
    }

    /// Leaves the mixer in a sensible state when the show ends.
    private func tidy() {
        arp(false)
        if a.loopActive { a.loopButton.press() }
        want(a.syncButton, a.sync, false)
        for s in app.strips { s.filter.set(0.5) }
        app.strips[0].fader.set(1); app.strips[1].fader.set(1); app.strips[2].fader.set(0.8)
        slotOn(1, 0, false); slotOn(1, 1, false); slotOn(1, 2, false)
        app.fx[0].slots[1].amount.set(0.3)
        app.fx[0].slots[2].amount.set(0.25)
        knob("cutoff").set(0.55)
        app.stage.macros.forEach { $0.knob.reset() }
        app.crossfader.set(0.5)
    }

    // MARK: The score, in beats (four to a bar, 32 bars)

    private func score() {
        let drumsStrip = app.strips[0], melodyStrip = app.strips[1], synthStrip = app.strips[2]
        let cutoff = knob("cutoff"), reso = knob("reso")
        let synthDelay: Param = app.fx[0].slots[1].amount, synthReverb: Param = app.fx[0].slots[2].amount
        let melodyReverb: Param = app.fx[1].slots[0].amount
        let gater = app.fx[1].slots[1]
        let gaterAmount: Param = gater.amount, gaterRate: Param = gater.param

        // The arpeggio follows the chords for as long as it is running.
        for seg in 0..<16 {
            at(max(0, Double(seg * 8) - 0.08)) { [unowned self] in
                if self.arpWanted { self.chord(ShowStems.arp[seg % 4]) }
            }
        }

        // Bars 1-4: the drums arrive from under a closed filter, the arpeggio far away.
        ramp(drumsStrip.filter, 0, 16, 0.24, 0.5)
        ramp(synthStrip.fader, 0, 16, 0.55, 0.88)
        ramp(cutoff, 0, 16, 0.22, 0.42)

        // Bars 5-8: the pad and the motif fade in.
        ramp(melodyStrip.fader, 16, 30, 0, 0.8)
        ramp(cutoff, 16, 32, 0.42, 0.56)
        ramp(synthDelay, 24, 32, 0.3, 0.42)
        ramp(drumsStrip.filter, 30, 31.6, 0.5, 0.78)
        at(31.9) { drumsStrip.filter.set(0.5) }

        // Bars 9-16: everything together.
        at(32) { [unowned self] in self.app.sceneButtons[0].press() }
        ramp(cutoff, 32, 48, 0.56, 0.66)
        ramp(reso, 32, 48, 0.4, 0.5)
        ramp(app.crossfader, 44, 46, 0.5, 0.3)
        ramp(app.crossfader, 46, 48, 0.3, 0.5)
        ramp(macro("HUE"), 32, 64, 0, 0.25)
        ramp(drumsStrip.filter, 60, 63.9, 0.5, 0.84)

        // Bars 17-20: the break. The drums thin to hats, the pad opens up, a lead sings.
        at(64) { [unowned self] in
            self.app.sceneButtons[1].press()
            self.arp(false)
            self.patch(Show.leadPatch, waves: [0, 0])
            self.slotOn(1, 0, true)
        }
        ramp(drumsStrip.fader, 64, 66, 0.86, 0.38)
        ramp(melodyStrip.fader, 64, 68, 0.8, 0.95)
        ramp(synthStrip.fader, 64, 66, 0.88, 0.92)
        ramp(synthReverb, 64, 66, 0.25, 0.5)
        ramp(synthDelay, 64, 66, 0.42, 0.48)
        ramp(cutoff, 64, 80, 0.5, 0.72)
        ramp(macro("WARP"), 64, 80, 0.3, 0.7)
        ramp(macro("TRAILS"), 64, 72, 0.6, 0.85)
        lead(76, 64.02, 2); lead(74, 66, 2); lead(72, 68, 3); lead(71, 71, 1)
        lead(69, 72, 2); lead(72, 74, 2); lead(76, 76, 2); lead(77, 78, 1); lead(79, 79, 0.8)

        // Bars 21-24: the build. Filters climb, the melody stutters, the drums roll shorter and shorter.
        at(80) { [unowned self] in
            self.patch(Show.arpPatch, waves: [1, 0])
            self.arp(true)
            self.chord(ShowStems.arp[2])
            self.slotOn(1, 1, true)
        }
        ramp(cutoff, 80.1, 95.5, 0.3, 0.8)
        ramp(reso, 80.1, 95.5, 0.4, 0.62)
        ramp(drumsStrip.fader, 80, 82, 0.38, 0.88)
        ramp(drumsStrip.filter, 80, 95.4, 0.62, 0.79)
        ramp(knob("noise"), 80.1, 95.5, 0, 0.5)
        ramp(gaterAmount, 80, 94, 0, 0.85)
        ramp(synthDelay, 88, 95, 0.48, 0.6)
        ramp(macro("STROBE"), 88, 95.5, 0, 0.7)
        ramp(macro("ZOOM"), 88, 95.5, 0.5, 0.85)
        at(88.02) { [unowned self] in
            self.want(self.a.syncButton, self.a.sync, false)
            self.a.loopBeats = 1
            if !self.a.loopActive { self.a.loopButton.press() }
        }
        at(92) { [unowned self] in
            gaterRate.set(0.625)
            self.app.synth.setArp(rate: 3)
        }
        at(92.02) { [unowned self] in self.a.loopHalf.press() }
        at(94.02) { [unowned self] in self.a.loopHalf.press() }
        at(95.02) { [unowned self] in self.a.loopHalf.press() }
        // Half a beat of air before the drop: the drums go quiet, line up with the melody again and wait.
        at(95.5) { [unowned self] in
            drumsStrip.fader.set(0)
            if self.a.loopActive { self.a.loopButton.press() }
            self.a.deck.seek(self.b.deck.position)
            self.want(self.a.syncButton, self.a.sync, true)
            self.a.deck.phaseSyncRequest = true
        }
        at(95.7) { drumsStrip.filter.set(0.5) }
        at(95.94) { drumsStrip.fader.set(0.86) }

        // Bars 25-31: the drop.
        at(96) { [unowned self] in
            self.app.sceneButtons[0].press()
            self.app.synth.setArp(rate: 2)
            self.slotOn(1, 1, false)
            gaterAmount.set(0)
            gaterRate.set(0.375)
            melodyReverb.set(0.25)
            reso.set(0.45)
            self.knob("noise").set(0)
            synthDelay.set(0.4)
            synthReverb.set(0.3)
            synthStrip.fader.set(0.9)
            melodyStrip.fader.set(0.85)
            self.macro("STROBE").set(0.12)
            self.macro("ZOOM").set(0.5)
            self.macro("WARP").set(0.35)
            self.macro("TRAILS").set(0.6)
            self.a.loopBeats = 4
        }
        ramp(cutoff, 96.1, 112, 0.7, 0.8)
        ramp(app.crossfader, 104, 106, 0.5, 0.68)
        ramp(app.crossfader, 106, 108, 0.68, 0.5)
        ramp(drumsStrip.filter, 110, 111.6, 0.5, 0.8)
        at(111.94) { drumsStrip.filter.set(0.5) }
        at(112) { [unowned self] in self.app.synth.setArp(octaves: 3) }

        // Bar 32 and after: close the filters and let the echoes ring out.
        ramp(cutoff, 120, 128, 0.8, 0.3)
        ramp(drumsStrip.filter, 122, 128, 0.5, 0.2)
        ramp(melodyStrip.fader, 124, 128, 0.85, 0.5)
        at(126) { [unowned self] in
            self.slotOn(1, 2, true)
            synthDelay.set(0.65)
        }
        at(128.2) { [unowned self] in
            self.arp(false)
            self.app.sceneButtons[2].press()
        }
    }
}
