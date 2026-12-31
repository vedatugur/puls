import Foundation
import JavaScriptCore
import Observation

/// One running script: its own JavaScript world and its own beat zero.
private final class ScriptRun {
    let name: String
    let ctx: JSContext
    var tickFn: JSValue?
    var origin: Double
    var waitingReset = false
    var finishRequested = false
    var threw = false
    var pending: (source: String, at: Double)?
    var kind: ScriptKind?
    /// What this run put on the desk, so `desk.undo()` can take it away again.
    var madeInstruments: [Int] = []
    var madeOuts: [Int] = []
    var openedBlocks: [Block] = []
    /// The outs (or the master) this run put an effect plug-in on.
    var madeInserts: [String] = []
    var madeKeypads = 0
    /// How the pads, the patterns, the kit and the knobs stood before this run borrowed them.
    var lent: PadsModel.Lent?

    init(name: String, ctx: JSContext, origin: Double) {
        self.name = name
        self.ctx = ctx
        self.origin = origin
    }
}

/// Runs performances and live code written in JavaScript.
///
/// A script sees the same controls a performer does: every knob and button by its id, the
/// decks, the synth, the pads, the effects, the scenes and the saved snapshots. Several
/// scripts can run at once as layers, each started on a bar line: a beat in one file, a
/// bass line in another, a filter sweep in a third. Time is counted in beats on the mixer's
/// transport, so scripts stay with the music whatever the frame rate. The JavaScript engine
/// is the one that ships with macOS; nothing is downloaded or bundled.
@Observable
final class ScriptEngine {
    static let shared = ScriptEngine()

    /// The scripts running now, in the order they started.
    private(set) var layers: [String] = []
    private(set) var console: [String] = []
    /// The last script that stopped on an error, until it runs cleanly again.
    private(set) var failed = ""

    @ObservationIgnored private var runs: [String: ScriptRun] = [:]
    @ObservationIgnored private var queued: [(source: String, name: String, at: Double)] = []
    @ObservationIgnored private var stems: [Int: TrackBuffer] = [:]
    @ObservationIgnored private var app: AppModel { AppModel.shared }

    var running: Bool { !layers.isEmpty }
    func isRunning(_ name: String) -> Bool { runs[name] != nil }
    func isQueued(_ name: String) -> Bool { queued.contains { $0.name == name } }
    /// Whether a running layer is a show or a tutorial.
    func kind(of name: String) -> ScriptKind? { runs[name]?.kind }

    private func light(_ kind: ScriptKind?) {
        guard let kind else { return }
        let on = runs.values.contains { $0.kind == kind }
        (kind == .show ? app.showButton : app.tutorialButton)?.isOn = on
    }

    /// Where a running script is, in beats from its start.
    func beat(of name: String) -> Double {
        guard let run = runs[name] else { return 0 }
        return app.mixer.transport - run.origin
    }

    // MARK: Running

    /// Starts a script as a layer. If it is already running, the new version takes over on
    /// the next bar line and the old one keeps playing until then: that is live coding.
    /// A new layer also waits for the bar when anything else is playing, so it comes in on time.
    func run(_ source: String, name: String, onTheBar: Bool = true) {
        let transport = app.mixer.transport
        if let run = runs[name] {
            guard onTheBar else {
                stop(name)
                start(source, name: name, origin: transport)
                return
            }
            let t = transport - run.origin
            run.pending = (source, run.origin + (t / 4).rounded(.up) * 4)
            say("⏱ \(name): the new version takes over on the next bar")
            return
        }
        queued.removeAll { $0.name == name }
        let busy = !runs.isEmpty || app.decks.contains { $0.deck.playing } || app.pads.running
        if onTheBar, busy {
            queued.append((source, name, ((transport + 0.02) / 4).rounded(.up) * 4))
            say("⏱ \(name): starts on the next bar")
        } else {
            start(source, name: name, origin: transport)
        }
    }

    /// A file is playing: a show, a tutorial, code of the performer's.
    var plays: Bool { !runs.isEmpty }

    /// A running file has instruments, outs or keypads of its own on the desk. They are not the
    /// performer's, so the session is not saved until the file has taken them away again.
    var holdsDesk: Bool { runs.values.contains { $0.kind != nil && (!$0.madeInstruments.isEmpty || !$0.madeOuts.isEmpty || $0.madeKeypads > 0) || $0.lent != nil } }

    func stop(_ name: String) {
        queued.removeAll { $0.name == name }
        guard let run = runs[name] else { return }
        _ = run.ctx.objectForKeyedSubscript("__runStop")?.call(withArguments: [])
        finish(run)
        say("■ \(name) stopped")
    }

    func stopAll() {
        queued.removeAll()
        for name in layers { stop(name) }
    }

    /// Takes away every block, keypad, instrument and out a run put on the desk.
    private func undoDesk(_ run: ScriptRun) {
        for block in run.openedBlocks { app.layout.close(block) }
        for _ in 0..<run.madeKeypads { app.removeLastKeypad() }
        for slot in run.madeInserts { app.plugins.remove(slot) }
        run.madeInserts = []
        for i in run.madeInstruments { app.removeInstrument(i) }
        for o in run.madeOuts { app.removeOut(o) }
        run.openedBlocks = []; run.madeKeypads = 0; run.madeInstruments = []; run.madeOuts = []
    }

    private func finish(_ run: ScriptRun) {
        // A show or a tutorial, or a file that fell over, leaves nothing of its own behind, whether or
        // not it got as far as tidying up: a show that could not start must not leave half a desk.
        if run.threw || run.kind != nil { undoDesk(run) }
        if let lent = run.lent { run.lent = nil; app.pads.giveBack(lent) }
        runs[run.name] = nil
        layers.removeAll { $0 == run.name }
        light(run.kind)
    }

    private func start(_ source: String, name: String, origin: Double) {
        if let old = runs[name] { finish(old) }
        let c = JSContext()!
        let run = ScriptRun(name: name, ctx: c, origin: origin)
        c.exceptionHandler = { [weak self, weak run] _, error in
            guard let self, let error else { return }
            let line = error.objectForKeyedSubscript("line")?.toInt32() ?? 0
            // The prelude sits above the user's code; report the line as they see it.
            let shown = max(0, Int(line) - ScriptPrelude.lineCount)
            self.say("✕ \(name)\(shown > 0 ? ", line \(shown)" : ""): \(error.toString() ?? "error")")
            run?.threw = true
        }
        runs[name] = run
        layers.append(name)
        bind(c, run)
        c.evaluateScript(ScriptPrelude.source + "\n" + source)
        if run.threw {
            failed = name
            finish(run)
            return
        }
        if failed == name { failed = "" }
        run.tickFn = c.objectForKeyedSubscript("__tick")
        run.kind = ScriptKind.of(name: name, source: source)
        light(run.kind)
        say("▶ \(name)")
    }

    /// Called every frame.
    func tick() {
        if !queued.isEmpty {
            let transport = app.mixer.transport
            let due = queued.filter { transport >= $0.at }
            queued.removeAll { transport >= $0.at }
            for q in due { start(q.source, name: q.name, origin: q.at) }
        }
        for name in layers {
            guard let run = runs[name] else { continue }
            if let p = run.pending, app.mixer.transport >= p.at {
                run.pending = nil
                _ = run.ctx.objectForKeyedSubscript("__runSwap")?.call(withArguments: [])
                start(p.source, name: name, origin: p.at)
                continue
            }
            guard let tickFn = run.tickFn else { continue }
            if run.waitingReset {
                if app.mixer.transportReset { continue }
                run.waitingReset = false
            }
            let t = app.mixer.transport - run.origin
            let limit = run.pending.map { $0.at - run.origin } ?? 1e18
            run.threw = false
            tickFn.call(withArguments: [t, limit])
            if run.threw {
                failed = name
                stop(name)
            } else if run.finishRequested {
                say("■ \(name) bitti")
                finish(run)
            }
        }
    }

    private func say(_ line: String) {
        console.append(line)
        if console.count > 80 { console.removeFirst(console.count - 80) }
    }

    // MARK: What scripts can reach

    /// Performance files speak of a synth's VOLUME on the scale it had before the synth got its makeup
    /// gain: what a file sets is turned down by as much, what it reads turned up, so files sound as written.
    static func scriptScale(_ id: String) -> Float {
        guard id.hasSuffix(".volume"), id.hasPrefix("synth") else { return 1 }
        let head = id.dropLast(".volume".count).dropFirst("synth".count)
        return head.allSatisfy(\.isNumber) ? 1 / Synth.makeup : 1
    }

    private func stem(_ kind: Int) -> TrackBuffer {
        if let t = stems[kind], t.sampleRate == app.mixer.sr { return t }
        let t = kind == 1 ? ShowStems.melody(sampleRate: app.mixer.sr) : ShowStems.drums(sampleRate: app.mixer.sr)
        stems[kind] = t
        return t
    }

    private func bind(_ c: JSContext, _ run: ScriptRun) {
        func put<T>(_ name: String, _ block: T) { c.setObject(unsafeBitCast(block, to: AnyObject.self), forKeyedSubscript: name as NSString) }
        let params = { Registry.shared.params }
        let triggers = { Registry.shared.triggers }
        let layer = run.name

        put("_log", { [weak self] (m: String) in self?.say("\(layer): \(m)") } as @convention(block) (String) -> Void)
        put("_set", { [weak self] (id: String, v: Double) -> Bool in
            guard let p = params()[id] else { self?.say("? \(layer): unknown control \(id)"); return true }
            // The performer's hand is on it: leave it alone and say so, so a ramp can let go.
            if p.inHand { return false }
            p.set(Float(v) * ScriptEngine.scriptScale(id))
            return true
        } as @convention(block) (String, Double) -> Bool)
        put("_get", { (id: String) in Double((params()[id]?.value ?? 0) / ScriptEngine.scriptScale(id)) } as @convention(block) (String) -> Double)
        put("_reset", { (id: String) in params()[id]?.reset() } as @convention(block) (String) -> Void)
        put("_press", { [weak self] (id: String) in
            if let t = triggers()[id] { t.press() } else { self?.say("? \(layer): unknown control \(id)") }
        } as @convention(block) (String) -> Void)
        put("_release", { (id: String) in triggers()[id]?.release() } as @convention(block) (String) -> Void)
        put("_isOn", { (id: String) in triggers()[id]?.isOn ?? false } as @convention(block) (String) -> Bool)
        put("_ids", { () -> [String] in Registry.shared.paramOrder + triggers().keys.sorted() } as @convention(block) () -> [String])

        // Time.
        put("_bpm", { [weak self] (v: Double) in self?.app.setManualBPM(v) } as @convention(block) (Double) -> Void)
        put("_tempo", { [weak self] () in Double(self?.app.mixer.clock.bpm ?? 120) } as @convention(block) () -> Double)
        put("_resetClock", { [weak self, weak run] () in
            guard let self, let run else { return }
            // The transport starts again from zero; every other layer keeps its own place.
            let now = self.app.mixer.transport
            for other in self.runs.values where other !== run { other.origin -= now }
            self.queued = self.queued.map { ($0.source, $0.name, $0.at - now) }
            self.app.mixer.transportReset = true
            run.origin = 0
            run.waitingReset = true
        } as @convention(block) () -> Void)
        put("_done", { [weak run] () in run?.finishRequested = true } as @convention(block) () -> Void)

        // Teaching: a caption on screen, optionally pointing at a control.
        put("_say", { [weak self] (text: String, target: String, beats: Double) in
            guard let self, self.app.tutor.guiding else { return }
            let seconds = beats > 0 ? beats * 60 / Double(max(40, self.app.mixer.clock.bpm)) : 6
            self.app.tutor.show(text, target: target, seconds: seconds, fromFile: true)
        } as @convention(block) (String, String, Double) -> Void)
        put("_title", { [weak self] (text: String) in
            guard let self, self.app.tutor.guiding else { return }
            self.app.tutor.title = text
        } as @convention(block) (String) -> Void)

        // Instruments. Every call names the instrument by its place; `synth` in a file is the first.
        func model(_ i: Double) -> InstrumentModel { self.app.instrument(Int(i)) ?? self.app.instruments[0] }
        put("_note", { [weak self, weak run] (i: Double, note: Double, vel: Double, beat: Double, length: Double) in
            guard self != nil, let run else { return }
            let n = min(127, max(0, Int(note.rounded())))
            model(i).synth.engine.schedule(note: n, velocity: Float(vel), at: run.origin + beat, length: length)
        } as @convention(block) (Double, Double, Double, Double, Double) -> Void)
        put("_bend", { [weak self, weak run] (i: Double, semitones: Double, beat: Double) in
            guard self != nil, let run else { return }
            model(i).synth.engine.scheduleBend(Float(semitones / 2), at: run.origin + beat)
        } as @convention(block) (Double, Double, Double) -> Void)
        put("_chord", { [weak self] (i: Double, notes: [Double]) in
            guard self != nil else { return }
            let synth = model(i).synth
            for (k, n) in notes.enumerated() { synth.noteDown(key: 800 + k, note: Int(n), velocity: 0.8) }
            for k in notes.indices { synth.noteUp(key: 800 + k) }
        } as @convention(block) (Double, [Double]) -> Void)
        put("_allOff", { [weak self] (i: Double) in if self != nil { model(i).synth.engine.allNotesOff() } } as @convention(block) (Double) -> Void)
        put("_arp", { [weak self] (i: Double, on: Bool) in self?.app.setArp(on, instrument: Int(i)) } as @convention(block) (Double, Bool) -> Void)
        put("_latch", { [weak self] (i: Double, on: Bool) in self?.app.setLatch(on, instrument: Int(i)) } as @convention(block) (Double, Bool) -> Void)
        put("_arpSet", { [weak self] (i: Double, mode: Double, rate: Double, octaves: Double) in
            guard self != nil else { return }
            model(i).synth.setArp(mode: mode < 0 ? nil : Int(mode), rate: rate < 0 ? nil : Int(rate), octaves: octaves < 0 ? nil : Int(octaves))
        } as @convention(block) (Double, Double, Double, Double) -> Void)
        put("_wave", { [weak self] (i: Double, osc: Double, wave: Double) in if self != nil { model(i).synth.setWave(Int(osc), Int(wave)) } } as @convention(block) (Double, Double, Double) -> Void)
        put("_synthPreset", { [weak self] (i: Double, name: String) in
            guard let self else { return }
            if !self.app.presets.useSynth(named: name, on: model(i).synth) { self.say("? \(layer): no such synth preset: \(name)") }
        } as @convention(block) (Double, String) -> Void)
        put("_fxPreset", { [weak self] (unit: Double, name: String) in
            guard let self else { return }
            if !self.app.presets.useFX(named: name, on: Int(unit) - 1) { self.say("? \(layer): no such effect preset: \(name)") }
        } as @convention(block) (Double, String) -> Void)
        put("_patch", { [weak self] (i: Double, values: JSValue) in
            guard self != nil, let dict = values.toDictionary() as? [String: Any] else { return }
            // A patch names what it cares about; everything else goes back to its default.
            for (key, k) in model(i).synth.knobs where key != "volume" && key != "cutoff" {
                k.set((dict[key] as? NSNumber)?.floatValue ?? k.def)
            }
        } as @convention(block) (Double, JSValue) -> Void)
        // An instrument by name or number; with `make`, one of that name is added when there is none. -1: no such instrument.
        put("_inst", { [weak self, weak run] (which: JSValue, make: Bool) -> Double in
            guard let self else { return -1 }
            if which.isNumber { let i = Int(which.toInt32()) - 1; return self.app.instrument(i) != nil ? Double(i) : -1 }
            let name = (which.toString() ?? "").uppercased()
            if let found = self.app.instruments.first(where: { $0.name == name }) { return Double(found.index) }
            guard make, let added = self.app.addInstrument(name: name) else { return -1 }
            // A file that never sets its new instrument's VOLUME gets the loudness it was written for.
            added.synth.knobs["volume"].map { $0.set($0.def * ScriptEngine.scriptScale("synth.volume"), quiet: true) }
            run?.madeInstruments.append(added.index)
            return Double(added.index)
        } as @convention(block) (JSValue, Bool) -> Double)
        // Another drum machine by name, added when there is none; -1 when that name is a synth's or there is no room.
        put("_kitInst", { [weak self, weak run] (name: String) -> Double in
            guard let self else { return -1 }
            let name = name.uppercased()
            if let found = self.app.instruments.first(where: { $0.name == name }) { return found.kit != nil ? Double(found.index) : -1 }
            guard let added = self.app.addDrums(name: name) else { return -1 }
            run?.madeInstruments.append(added.index)
            return Double(added.index)
        } as @convention(block) (String) -> Double)
        put("_kitSet", { [weak self] (i: Double, name: String) in
            guard let self, let kit = model(i).kit else { return }
            if !kit.setKit(named: name) { self.say("? \(layer): no such drum kit: \(name)") }
        } as @convention(block) (Double, String) -> Void)
        put("_kitSound", { [weak self] (i: Double, pad: Double, character: String) in
            guard let self, let kit = model(i).kit, pad >= 0, pad < 16 else { return }
            guard let v = DrumKit.variants.firstIndex(where: { $0.lowercased() == character.lowercased() }) else { self.say("? \(layer): no such character: \(character)"); return }
            kit.setVariant(Int(pad), v, audition: false)
        } as @convention(block) (Double, Double, String) -> Void)
        put("_kitSteps", { [weak self] (i: Double, pad: Double, row: String) in if self != nil, pad >= 0, pad < 16 { model(i).kit?.setSteps(Int(pad), row) } } as @convention(block) (Double, Double, String) -> Void)
        // An out by name; with `make`, one of that name is added when there is none. Answers the part of its
        // controls' ids that names it ("synth", "out6"), or "" when there is no such out.
        put("_out", { [weak self, weak run] (name: String, make: Bool) -> String in
            guard let self else { return "" }
            let wanted = name.uppercased()
            if let found = self.app.strips.first(where: { $0.name == wanted || $0.key == name.lowercased() }) { return found.key }
            guard make, let added = self.app.addOut(name: wanted) else { return "" }
            run?.madeOuts.append(added.index)
            return added.key
        } as @convention(block) (String, Bool) -> String)
        // Sends an instrument (a number), a deck ("a", "b"), the drums or the input to an out.
        put("_send", { [weak self] (what: JSValue, out: String) in
            guard let self, let strip = self.app.strips.first(where: { $0.key == out }) else { return }
            if what.isNumber { self.app.setOut(of: Int(what.toInt32()), to: strip.index); return }
            switch (what.toString() ?? "").lowercased() {
            case "a", "decka": self.app.setRoute(Mixer.routeDeckA, to: strip.index)
            case "b", "deckb": self.app.setRoute(Mixer.routeDeckB, to: strip.index)
            case "drums", "pads", "pad": self.app.setRoute(Mixer.routeDrums, to: strip.index)
            case "input": self.app.setRoute(Mixer.routeInput, to: strip.index)
            default: self.say("? \(layer): nothing called \(what.toString() ?? "") to send")
            }
        } as @convention(block) (JSValue, String) -> Void)
        // A sampled sound that is on this Mac in an instrument's place: 'violin', 'piano', 'strings', any name of
        // the list; 'synth' (or nothing) puts Puls's own synth back. Answers whether there was such a sound.
        put("_sound", { [weak self] (i: Double, name: String) -> Bool in
            guard let self else { return false }
            let slot = model(i).pluginSlot
            if name.isEmpty || name.lowercased() == "synth" { self.app.plugins.remove(slot); return true }
            // A sound the performer saved under that name wins over the Mac's own of the same name.
            if self.app.plugins.loadSavedSound(slot, name) { return true }
            guard let sound = ReadySounds.find(name), self.app.plugins.loadSound(slot, sound) else {
                self.say("? \(layer): no such sound on this Mac: \(name)")
                return false
            }
            return true
        } as @convention(block) (Double, String) -> Bool)
        // An effect plug-in on an out or on the master, by the name of a saved sound: mixer.insert('master', 'Master
        // Compressor'). A place that already holds the performer's own plug-in is left alone. It goes again
        // when the run that put it there ends.
        put("_insert", { [weak self, weak run] (channel: String, name: String) -> Bool in
            guard let self, let run else { return false }
            let slot: String
            if channel.lowercased() == "master" { slot = "master" }
            else if let ch = self.channel(channel) { slot = self.app.strips[ch].key } else { return false }
            if self.app.plugins.slot(slot)?.loaded == true { self.say("\(layer): \(channel) already has a plug-in; left as it is"); return false }
            guard self.app.plugins.loadSavedSound(slot, name) else { self.say("? \(layer): no such saved effect on this Mac: \(name)"); return false }
            run.madeInserts.append(slot)
            return true
        } as @convention(block) (String, String) -> Bool)
        put("_instPrefix", { (i: Double) -> String in SynthModel.prefix(Int(i)) } as @convention(block) (Double) -> String)

        // Drums.
        put("_drum", { [weak self, weak run] (pad: Double, vel: Double, beat: Double) in
            guard let self, let run else { return }
            self.app.mixer.drums.schedule(Int(pad), velocity: Float(vel), at: run.origin + beat)
        } as @convention(block) (Double, Double, Double) -> Void)
        // A row written as one bar repeats into every bar of the pattern; `period` is how many steps the row had.
        put("_drumStep", { [weak self] (pad: Double, step: Double, vel: Double, period: Double) in
            let every = max(16, Int(period))
            guard let self, pad >= 0, pad < 16, step >= 0, Int(step) < every else { return }
            var s = Int(step)
            while s < DrumMachine.maxSteps {
                self.app.mixer.drums.setStep(Int(pad), s, UInt8(max(0, min(127, vel))))
                s += every
            }
            self.app.pads.gridVersion += 1
        } as @convention(block) (Double, Double, Double, Double) -> Void)
        put("_seqSelect", { [weak self] (p: Double) in self?.app.seq.select(Int(p)) } as @convention(block) (Double) -> Void)
        put("_seqBars", { [weak self] (n: Double) in self?.app.seq.setBars(Int(n)) } as @convention(block) (Double) -> Void)
        put("_seqNote", { [weak self] (note: Double, step: Double, length: Double, vel: Double) in
            guard let self, step >= 0, Int(step) < self.app.seq.noteSteps(self.app.seq.noteEdit) else { return }
            self.app.seq.addNote(note: min(127, max(0, Int(note.rounded()))), step: Int(step), length: max(1, Int(length)), velocity: Float(vel))
        } as @convention(block) (Double, Double, Double, Double) -> Void)
        put("_seqLine", { [weak self] (instrument: Double, cells: [[Double]], bars: Double) in
            guard let self, self.app.instrument(Int(instrument)) != nil else { return }
            let steps = Int(bars) * DrumMachine.stepCount
            let notes = cells.compactMap { c -> SeqNote? in
                guard c.count == 4, c[0] >= 0, c[0] <= 127, c[1] >= 0, Int(c[1]) < steps else { return nil }
                return SeqNote(step: Int(c[1]), length: max(1, min(Int(c[2]), steps - Int(c[1]))), note: Int(c[0].rounded()), vel: Float(c[3]))
            }
            self.app.seq.write(notes, bars: Int(bars), instrument: Int(instrument))
        } as @convention(block) (Double, [[Double]], Double) -> Void)
        put("_seqClearNotes", { [weak self] in self?.app.seq.clearNotes() } as @convention(block) () -> Void)
        // The sequencer's page: 'all', 'drums', or an instrument's name (the pads go there too).
        put("_seqPage", { [weak self] (name: String) in
            guard let self else { return }
            let key = name.uppercased()
            if key == "ALL" { self.app.seq.page = .all }
            else if key == "DRUMS" { self.app.seq.page = .drums }
            else if let instrument = self.app.instruments.first(where: { $0.name.uppercased() == key }) { self.app.seq.page = .instrument(instrument.index) }
        } as @convention(block) (String) -> Void)
        put("_seqOpen", { [weak self] (on: Bool) in
            guard let self, self.app.tutor.guiding else { return }
            self.app.seq.open = on
        } as @convention(block) (Bool) -> Void)
        put("_drumRun", { [weak self] (on: Bool) in self?.app.pads.setRunning(on) } as @convention(block) (Bool) -> Void)
        put("_drumClear", { [weak self] (pad: Double) in self?.app.pads.clear(pad < 0 ? nil : Int(pad)) } as @convention(block) (Double) -> Void)
        put("_drumNames", { () -> [String: Int] in DrumKit.aliases } as @convention(block) () -> [String: Int])
        // Kits and characters by name, in any letter case: drums.kit('Hard'), drums.sound('hat', 'Metallic').
        put("_drumKit", { [weak self] (name: String) in
            guard let self else { return }
            if let i = DrumKit.kits.firstIndex(where: { $0.name.lowercased() == DrumKit.plain(name) }) { self.app.pads.setKit(i) }
            else if let kept = self.app.pads.myKits.first(where: { $0.name.lowercased() == name.lowercased() }) { self.app.pads.useKit(kept) }
            else { self.say("? \(layer): no such drum kit: \(name)") }
        } as @convention(block) (String) -> Void)
        put("_keepKit", { [weak self] (name: String) in _ = self?.app.pads.keepKit(name) } as @convention(block) (String) -> Void)
        // The LOOPS pads, by number from the bottom left, whatever face the pads show.
        put("_loop", { [weak self] (what: String, pad: Double, from: String) in
            guard let self else { return }
            let seq = self.app.seq
            if what == "latch" { self.app.pads.latch = pad > 0.5; return }
            guard pad >= 0, pad < 16 else { self.say("? \(layer): the LOOPS pads are 1 to 16"); return }
            switch what {
            case "keep":
                if from.uppercased() == "DRUMS" { seq.keepFrom = .some(nil) }
                else if let i = self.app.instruments.first(where: { $0.name == from.uppercased() }) { _ = seq.ensureLane(for: i.index); seq.keepFrom = .some(i.index) }
                else if !from.isEmpty { self.say("? \(layer): no such instrument: \(from)"); return }
                seq.keepLoop(at: Int(pad))
            // A script's hold on an empty pad keeps nothing: that is what keep is for.
            case "hold": if seq.padLoops[Int(pad)] != nil { seq.loopDown(Int(pad)) }
            case "release": seq.loopUp(Int(pad))
            default: seq.clearLoop(at: Int(pad))
            }
        } as @convention(block) (String, Double, String) -> Void)
        put("_drumSound", { [weak self] (pad: Double, name: String) in
            guard let self, pad >= 0, pad < 16 else { return }
            if let v = DrumKit.variants.firstIndex(where: { $0.lowercased() == DrumKit.plain(name) }) { self.app.pads.setVariant(Int(pad), v, audition: false) }
            else { self.say("? \(layer): no such sound character: \(name)") }
        } as @convention(block) (Double, String) -> Void)
        put("_padMode", { [weak self] (mode: String) in
            // Which face the pads show is the performer's screen: a file only changes it while it is allowed to guide.
            guard let self, self.app.tutor.guiding else { return }
            let wanted = ["drum": PadsModel.Mode.drum, "davul": .drum, "cue": .drum, "fx": .fx, "stage": .stage, "sahne": .stage, "steps": .steps, "dizi": .steps, "notes": .notes, "keys": .notes, "loops": .loops, "split": .split]
            if let m = wanted[mode.lowercased()] { self.app.pads.mode = m }
        } as @convention(block) (String) -> Void)

        // Stage and snapshots.
        put("_scene", { [weak self] (which: JSValue) in
            guard let self else { return }
            let scenes = StageRenderer.shared.scenes
            var wanted = which.toString()?.uppercased() ?? ""
            // The scene called FLOW went by AKIŞ while the app was in Turkish.
            if wanted == "AKIŞ" || wanted == "AKIS" { wanted = "FLOW" }
            let index = which.isNumber ? Int(which.toInt32()) : (scenes.firstIndex { $0.name.uppercased() == wanted } ?? -1)
            guard index >= 0, index < max(scenes.count, self.app.sceneButtons.count) else { self.say("? \(layer): unknown scene \(wanted)"); return }
            if index < self.app.sceneButtons.count { self.app.sceneButtons[index].press() } else { self.app.stage.scene = index }
        } as @convention(block) (JSValue) -> Void)
        put("_recall", { [weak self] (name: String, beats: Double) in
            guard let self else { return }
            if !self.app.snapshots.recall(name, beats: beats < 0 ? nil : beats) { self.say("? \(layer): snapshot not found: \(name)") }
        } as @convention(block) (String, Double) -> Void)
        put("_save", { [weak self] (name: String) in _ = self?.app.snapshots.save(name) } as @convention(block) (String) -> Void)
        put("_forget", { [weak self] (name: String) in self?.app.snapshots.delete(name) } as @convention(block) (String) -> Void)
        put("_tab", { [weak self] (name: String) in
            guard let self, self.app.tutor.guiding else { return }
            let wanted = ["library": AppModel.Tab.library, "routing": .plugins, "plugins": .plugins, "kitaplik": .library, "stage": .stage, "sahne": .stage, "code": .code, "kod": .code, "midi": .midi, "settings": .settings, "ayar": .settings]
            if let t = wanted[name.lowercased()] { self.app.tab = t }
        } as @convention(block) (String) -> Void)

        // The blocks on the surface. Like tabs, they are the performer's screen: a file only moves them
        // while it is allowed to guide. `undo` takes away everything this run added to the desk.
        put("_desk", { [weak self, weak run] (what: String, n: Double) in
            guard let self, let run else { return }
            if what == "borrow" { if run.lent == nil { run.lent = self.app.pads.lend() }; return }
            if what == "undo" { self.undoDesk(run); self.app.layout.arranging = false; return }
            guard self.app.tutor.guiding else { return }
            switch what {
            case "keys", "synth":
                let block = what == "keys" ? Block.keys(of: Int(n)) : Block.synth(of: Int(n))
                guard self.app.instrument(Int(n)) != nil, self.app.layout.frames[block] == nil else { return }
                self.app.layout.open(block)
                run.openedBlocks.append(block)
            case "keypad":
                if self.app.keypads.isEmpty, self.app.addKeypad(show: true) != nil { run.madeKeypads += 1 }
            case "arrange": self.app.layout.arranging = n > 0.5
            default: self.say("? \(layer): no such block: \(what)")
            }
        } as @convention(block) (String, Double) -> Void)

        // Layers: one script can start and stop others.
        put("_layer", { [weak self] (name: String, on: Bool) in
            guard let self else { return }
            if on {
                if let source = self.app.scripts.source(of: name) { self.run(source, name: name) } else { self.say("? \(layer): no such file: \(name)") }
            } else if name != layer {
                self.stop(name)
            }
        } as @convention(block) (String, Bool) -> Void)

        // Effects and routing.
        put("_fxSlot", { [weak self] (unit: Double, slot: Double, type: String, amount: Double, param: Double, on: Double) in
            guard let self, let u = self.unit(unit), let i = self.slotIndex(slot) else { return }
            let s = self.app.fx[u].slots[i]
            if !type.isEmpty {
                guard let t = ScriptEngine.fxTypes[type.lowercased()] else { self.say("? \(layer): unknown effect \(type)"); return }
                if s.type != t { s.setType(t, keepAmount: true) }
            }
            if amount >= 0 { s.amount.set(Float(amount)) }
            if param >= 0 { s.param.set(Float(param)) }
            if on >= 0 { self.app.setSlot(u, i, on: on > 0.5) }
        } as @convention(block) (Double, Double, String, Double, Double, Double) -> Void)
        put("_fxPower", { [weak self] (unit: Double, on: Bool) in
            guard let self, let u = self.unit(unit) else { return }
            self.app.setPower(u, on: on)
        } as @convention(block) (Double, Bool) -> Void)
        put("_fxAssign", { [weak self] (unit: Double, channel: String, on: Bool) in
            guard let self, let u = self.unit(unit), let ch = self.channel(channel) else { return }
            self.app.strips[ch].setFX(u, on)
        } as @convention(block) (Double, String, Bool) -> Void)
        put("_side", { [weak self] (channel: String, side: Double) in
            guard let self, let ch = self.channel(channel) else { return }
            self.app.strips[ch].setSide(Int(side))
        } as @convention(block) (String, Double) -> Void)

        // Decks.
        put("_deckLoad", { [weak self] (index: Double, path: String) in
            guard let self else { return }
            self.app.decks[index > 0.5 ? 1 : 0].load(URL(fileURLWithPath: (path as NSString).expandingTildeInPath))
        } as @convention(block) (Double, String) -> Void)
        put("_deckCue", { [weak self] (index: Double, number: Double, beat: Double) in
            self?.setCue(deck: index > 0.5 ? 1 : 0, number: Int(number), beat: beat)
        } as @convention(block) (Double, Double, Double) -> Void)
        put("_deck", { [weak self] (index: Double, command: String, arg: Double) -> Double in
            guard let self else { return 0 }
            return self.deck(index > 0.5 ? 1 : 0, command, arg)
        } as @convention(block) (Double, String, Double) -> Double)
    }

    private static let fxTypes: [String: FXType] = [
        "filter": .filter, "delay": .delay, "reverb": .reverb, "flanger": .flanger, "phaser": .phaser,
        "chorus": .chorus, "gater": .gater, "crush": .crush, "repeat": .beatRepeat, "beatrepeat": .beatRepeat, "drive": .drive, "pitch": .pitch,
        "eq": .eq, "compressor": .compressor, "comp": .compressor, "limiter": .limiter, "limit": .limiter, "duck": .duck,
        "wah": .wah, "talk": .talk, "vowel": .vowel, "wobble": .wobble, "strings": .strings, "shimmer": .shimmer, "climb": .climb, "freeze": .freeze,
        "brake": .brake, "reverse": .reverse, "scatter": .scatter, "tape": .tape, "orbit": .orbit,
    ]

    private func unit(_ n: Double) -> Int? {
        let i = Int(n) - 1
        if i < 0 || i >= app.fx.count { say("? no such effect unit: \(Int(n))"); return nil }
        return i
    }

    private func slotIndex(_ n: Double) -> Int? {
        let i = Int(n) - 1
        if i < 0 || i >= FXUnit.slotCount { say("? no such effect slot: \(Int(n))"); return nil }
        return i
    }

    private func channel(_ name: String) -> Int? {
        if let i = app.strips.firstIndex(where: { $0.name.lowercased() == name.lowercased() || $0.key == name.lowercased() }) { return i }
        say("? no such channel: \(name)")
        return nil
    }

    private func deck(_ i: Int, _ command: String, _ arg: Double) -> Double {
        let m = app.decks[i]
        let d = m.deck
        let beatLength = d.beatLength
        func tap(_ t: Trigger) { t.press(); t.release() }
        switch command {
        case "loadStem":
            m.installStem(stem(arg > 0.5 ? 1 : 0), title: arg > 0.5 ? "Pad and motif" : "Drums and bass", bpm: ShowStems.bpm, kind: arg > 0.5 ? 1 : 0)
        case "play": if !d.playing { tap(m.play) }
        case "pause": if d.playing { tap(m.play) }
        case "isPlaying": return d.playing ? 1 : 0
        case "loaded": return d.loaded ? 1 : 0
        case "bpm": return d.effectiveBPM
        case "beat": return beatLength > 0 ? (d.position - d.gridOffset) / beatLength : 0
        case "seekBeat": if beatLength > 0 { d.seek(max(0, d.gridOffset + arg * beatLength)) }
        case "gridBPM": m.setGrid(bpm: arg, offset: nil)
        case "gridAt": m.setGrid(bpm: nil, offset: arg)
        case "sync": if m.sync != (arg > 0.5) { tap(m.syncButton) }
        case "keylock": if m.keylock != (arg > 0.5) { tap(m.keyButton) }
        case "quantize": if m.quantize != (arg > 0.5) { tap(m.quantButton) }
        case "loopBeats": m.loopBeats = arg
        case "loop": if d.loopActive != (arg > 0.5) { tap(m.loopButton) }
        case "isLooping": return d.loopActive ? 1 : 0
        case "halve": tap(m.loopHalf)
        case "double": tap(m.loopDouble)
        case "jump": tap(arg < 0 ? m.jumpBack : m.jumpForward)
        case "cue":
            let n = Int(arg) - 1
            if n >= 0 && n < 8 { tap(m.hot[n]) }
        case "alignTo":
            // Come back from a loop or a jump exactly where the other deck is.
            let other = app.decks[arg > 0.5 ? 1 : 0].deck
            d.seek(other.position)
            if !m.sync { tap(m.syncButton) }
            d.phaseSyncRequest = true
        default:
            say("? unknown deck command: \(command)")
        }
        return 0
    }

    /// Sets a hot cue at a beat of the track.
    private func setCue(deck i: Int, number: Int, beat: Double) {
        let m = app.decks[i]
        guard number >= 1, number <= 8, m.deck.beatLength > 0 else { return }
        m.hotCues[number - 1] = m.deck.gridOffset + beat * m.deck.beatLength
    }
}

/// The JavaScript every script starts with: the friendly names over the raw bindings, the
/// timeline (`at`, `ramp`, `every`) and the pattern notation.
enum ScriptPrelude {
    static let lineCount = source.components(separatedBy: "\n").count

    static let source = #"""
    const __names = { c: 0, d: 2, e: 4, f: 5, g: 7, a: 9, b: 11 };
    function midi(n) {
      if (typeof n === 'number') return n;
      const m = /^([a-g])([#b]?)(-?\d+)$/i.exec(String(n).trim());
      if (!m) { const v = Number(n); if (!isNaN(v)) return v; throw new Error('not a note: ' + n); }
      return 12 * (parseInt(m[3]) + 1) + __names[m[1].toLowerCase()] + (m[2] === '#' ? 1 : m[2] === 'b' ? -1 : 0);
    }
    let __now = 0, __last = -1, __order = 0, __stop = null;
    let __due = [], __ramps = [], __everies = [];
    const __patterns = {};
    const log = (...a) => _log(a.map(x => typeof x === 'object' ? JSON.stringify(x) : String(x)).join(' '));
    const now = () => __now;
    const set = (id, v) => _set(id, v);
    const get = id => _get(id);
    const reset = id => _reset(id);
    const press = id => _press(id);
    const release = id => _release(id);
    const tap = id => { _press(id); _release(id); };
    const want = (id, on) => { if (_isOn(id) !== !!on) tap(id); };
    const controls = () => _ids();
    const bpm = v => v === undefined ? _tempo() : _bpm(v);
    const clock = { reset: () => { _resetClock(); __now = 0; __last = -1; } };
    const done = () => _done();
    const onStop = fn => { __stop = fn; };
    /// A caption on screen for the audience and for learners; `on` points at a control, `for` is beats.
    const say = (text, o = {}) => _say(String(text), o.on ?? '', o.for ?? 0);
    const title = text => _title(String(text));
    /// Starts or stops another file as a layer: layer('davul', true).
    const layer = (name, on) => _layer(String(name), on !== false);
    const tab = name => _tab(String(name));
    const scene = x => _scene(x);
    const recall = (name, o) => _recall(name, o && o.over !== undefined ? o.over : -1);
    const snapshot = { save: name => _save(name), recall, delete: name => _forget(name) };

    function at(beat, fn) { __due.push({ beat, fn, order: __order++ }); }
    function ramp(id, from, to, v0, v1) { __ramps.push({ id, from, to, v0, v1 }); }
    function every(period, fn) {
      const e = { period, fn, next: Math.ceil(Math.max(0, __now) / period - 1e-9) * period };
      __everies.push(e);
      return e;
    }

    // Pattern notation: steps separated by spaces share one cycle evenly. "~" is a rest,
    // "x*4" plays x four times in its step, "[a b]" squeezes a group into one step,
    // "<a b>" takes the next one each cycle, and "," stacks layers.
    function __parse(src) {
      let i = 0;
      function seq(close) {
        const items = [];
        while (i < src.length) {
          const ch = src[i];
          if (ch === ' ' || ch === '\n' || ch === '\t') { i++; continue; }
          if (ch === close) { i++; break; }
          let node;
          if (ch === '[') { i++; node = { type: 'seq', items: seq(']') }; }
          else if (ch === '<') { i++; node = { type: 'alt', items: seq('>') }; }
          else {
            let j = i;
            while (j < src.length && !' \n\t[]<>*'.includes(src[j])) j++;
            const word = src.slice(i, j); i = j;
            node = word === '~' ? { type: 'rest' } : { type: 'atom', value: word };
          }
          if (src[i] === '*') {
            let j = i + 1;
            while (j < src.length && /[0-9]/.test(src[j])) j++;
            const rep = parseInt(src.slice(i + 1, j)) || 1; i = j;
            node = { type: 'seq', items: Array(rep).fill(node) };
          }
          items.push(node);
        }
        return items;
      }
      return { type: 'seq', items: seq(null) };
    }
    function __walk(node, start, dur, cycle, out) {
      if (node.type === 'rest') return;
      if (node.type === 'atom') { out.push({ start, dur, value: node.value }); return; }
      if (node.type === 'alt') { if (node.items.length) __walk(node.items[cycle % node.items.length], start, dur, cycle, out); return; }
      const n = node.items.length;
      for (let k = 0; k < n; k++) __walk(node.items[k], start + dur * k / n, dur / n, cycle, out);
    }
    /// Parses a pattern; the result's events(cycle) gives {start, dur, value} with start and dur in cycles.
    function pattern(src) {
      const layers = String(src).split(',').map(__parse);
      return { events: c => { const out = []; for (const l of layers) __walk(l, 0, 1, c, out); return out; } };
    }
    function __loop(name, pat, cycle, emit) {
      __patterns[name] = { pat, cycle, emit, until: Math.ceil(Math.max(0, __now) / cycle - 1e-9) * cycle };
    }

    const __waves = { saw: 0, sqr: 1, square: 1, tri: 2, sin: 3, sine: 3, wt: 4, table: 4 };
    const __rates = { '1/4': 0, '1/8': 1, '1/16': 2, '1/32': 3, '1/2': 4, '1/1': 5 };
    const __modes = { up: 0, down: 1, updown: 2, random: 3 };
    /// What a file can do with an instrument. `synth` is the first one; inst('BASS') is one by name
    /// (added when there is none), inst(2) the second.
    function __instrument(i) {
      const loop = 'synth' + (i === 0 ? '' : i + 1);
      return {
        /// One note. `at` is a beat on the timeline (default: now), `length` in beats.
        note: (n, o = {}) => _note(i, midi(n), o.velocity ?? 0.85, o.at ?? __now, o.length ?? 0.5),
        // The pitch wheel, in semitones (-2 to 2), at a beat: a string slid or pushed. 0 puts it back.
        bend: (semitones, o = {}) => _bend(i, semitones, o.at ?? __now),
        /// A looping line: synth.seq('a3 c4 [e4 g4] ~', { cycle: 4 }) repeats every four beats.
        seq: (src, o = {}) => {
          const cycle = o.cycle ?? 4, gate = o.gate ?? 0.8, vel = o.velocity ?? 0.85, shift = 12 * (o.octave ?? 0);
          __loop(o.name ?? loop, pattern(src), cycle, (e, beat) => _note(i, midi(e.value) + shift, vel, beat, e.dur * cycle * gate));
        },
        stop: name => { delete __patterns[name ?? loop]; },
        /// Writes its whole track in the sequencer, one entry per sixteenth: bass.line('a1 _ ~ a1 ~ g1,d2 ~ ~').
        /// '_' holds the note before it; up to 16 entries make one bar, up to 32 two, more four. line('') empties it.
        line: (src, o = {}) => {
          const cells = String(src).trim().split(/\s+/).filter(x => x), out = [];
          for (let k = 0; k < cells.length; k++) {
            if (cells[k] === '~' || cells[k] === '_' || cells[k] === '.') continue;
            let length = 1;
            while (k + length < cells.length && cells[k + length] === '_') length++;
            for (const n of cells[k].split(',')) out.push([midi(n), k, length, o.velocity ?? 0.85]);
          }
          _seqLine(i, out, cells.length > 32 ? 4 : (cells.length > 16 ? 2 : 1));
        },
        chord: notes => _chord(i, notes.map(midi)),
        allOff: () => _allOff(i),
        arp: on => _arp(i, !!on),
        latch: on => _latch(i, !!on),
        arpSet: (o = {}) => _arpSet(i, o.mode === undefined ? -1 : __modes[o.mode] ?? o.mode, o.rate === undefined ? -1 : __rates[o.rate] ?? o.rate, o.octaves ?? -1),
        preset: name => _synthPreset(i, String(name)),
        patch: (values, waves) => { _patch(i, values || {}); if (waves) { _wave(i, 0, __waves[waves[0]] ?? 0); _wave(i, 1, __waves[waves[1]] ?? 0); } },
        wave: (osc, w) => _wave(i, osc - 1, __waves[w] ?? 0),
        /// The id of one of its knobs, for set() and ramp(): inst('BASS').id('cutoff')
        id: knob => _instPrefix(i) + '.' + knob,
        set: (knob, v) => _set(_instPrefix(i) + '.' + knob, v),
        /// Sends its sound to an out, by name (added when there is none): inst('BASS').to('LOW')
        to: name => { const key = _out(String(name), true); if (key) _send(i, key); },
        /// A sampled sound of this Mac in place of the synth: inst('VIOLIN').sound('violin'); sound('synth') puts the synth back.
        sound: name => _sound(i, name === undefined || name === null ? '' : String(name)),
        index: i,
      };
    }
    const synth = __instrument(0);
    const inst = which => {
      const i = _inst(which, typeof which === 'string');
      if (i < 0) throw new Error('no such instrument: ' + which);
      return __instrument(i);
    };
    /// An out of the mixer by name (added when there is none): out('LOW').set('fader', 0.8), out('LOW').id('filter')
    const out = name => {
      const key = _out(String(name), true);
      if (!key) throw new Error('no room for another out: ' + name);
      return {
        id: knob => 'mixer.' + key + '.' + knob,
        set: (knob, v) => _set('mixer.' + key + '.' + knob, v),
        /// Sends a deck ('a', 'b'), the drums or the input here: out('DRUMS BUS').take('drums')
        take: what => _send(String(what), key),
      };
    };
    const __drumNames = _drumNames();
    function __pad(x) {
      if (typeof x === 'number') return x - 1;
      const p = __drumNames[String(x).toLowerCase()];
      if (p === undefined) throw new Error('no such drum sound: ' + x);
      return p;
    }
    const drums = {
      /// One hit: drums.hit('kick'), or at a beat on the timeline with { at }.
      hit: (name, o = {}) => _drum(__pad(name), o.velocity ?? 0.9, o.at ?? __now),
      /// A looping beat: drums.seq('kick*4, ~ clap ~ clap, hat*8') repeats every four beats.
      seq: (src, o = {}) => {
        const cycle = o.cycle ?? 4, vel = o.velocity ?? 0.9;
        __loop(o.name ?? 'drums', pattern(src), cycle, (e, beat) => _drum(__pad(e.value), vel, beat));
      },
      stop: name => { delete __patterns[name ?? 'drums']; },
      /// Writes one row of the step sequencer: drums.steps('kick', 'x...x...x...x...'); X is an accent.
      steps: (name, row) => {
        const p = __pad(name), s = String(row).replace(/\s/g, '');
        const n = s.length > 32 ? 64 : (s.length > 16 ? 32 : 16);
        for (let i = 0; i < n; i++) _drumStep(p, i, i < s.length && s[i] !== '.' && s[i] !== '-' ? (s[i] === 'X' ? 127 : 100) : 0, n);
      },
      run: on => _drumRun(on !== false),
      /// A ready-made kit, or another character for one sound: drums.kit('Hard'), drums.sound('hat', 'Metallic').
      kit: name => _drumKit(String(name)),
      /// Keeps the sixteen sounds as they are now under a name of your own: drums.keepKit('Kit 1'), then drums.kit('Kit 1').
      keepKit: name => _keepKit(String(name)),
      sound: (name, character) => _drumSound(__pad(name), String(character)),
      clear: name => _drumClear(name === undefined ? -1 : __pad(name)),
      /// What the pads on screen do: 'drum', 'loops', 'split', 'fx', 'stage' or 'steps'.
      mode: m => _padMode(String(m)),
      /// Another drum machine beside this one, by name (added when there is none): const two = drums.more('DRUMS 2');
      /// two.kit('Ethnic'); two.hit('perc'); two.seq('~ rim ~ rim'); two.steps('shaker', '..x...x.'); two.to('PERC').
      more: (name = 'DRUMS 2') => {
        const i = _kitInst(String(name));
        if (i < 0) throw new Error('no drum machine called ' + name);
        const note = n => 36 + __pad(n), loop = 'drums' + (i + 1);
        return Object.assign(__instrument(i), {
          hit: (n, o = {}) => _note(i, note(n), o.velocity ?? 0.9, o.at ?? __now, 0.1),
          seq: (src, o = {}) => { const cycle = o.cycle ?? 4, vel = o.velocity ?? 0.9; __loop(o.name ?? loop, pattern(src), cycle, (e, beat) => _note(i, note(e.value), vel, beat, 0.1)); },
          stop: n => { delete __patterns[n ?? loop]; },
          steps: (n, row) => _kitSteps(i, __pad(n), String(row)),
          kit: n => _kitSet(i, String(n)),
          sound: (n, character) => _kitSound(i, __pad(n), String(character)),
        });
      },
    };
    function deck(x) {
      const i = (x === 'B' || x === 'b' || x === 1) ? 1 : 0, id = 'deck' + 'AB'[i];
      const cmd = (c, a = 0) => _deck(i, c, a);
      return {
        index: i,
        load: path => _deckLoad(i, path),
        loadStem: name => cmd('loadStem', name === 'melody' ? 1 : 0),
        play: () => cmd('play'), pause: () => cmd('pause'),
        isPlaying: () => cmd('isPlaying') > 0, loaded: () => cmd('loaded') > 0,
        beat: () => cmd('beat'), bpm: () => cmd('bpm'), seek: beat => cmd('seekBeat', beat),
        sync: on => cmd('sync', on ? 1 : 0), keylock: on => cmd('keylock', on ? 1 : 0), quantize: on => cmd('quantize', on ? 1 : 0),
        loop: on => cmd('loop', on ? 1 : 0), loopBeats: n => cmd('loopBeats', n), isLooping: () => cmd('isLooping') > 0,
        halve: () => cmd('halve'), double: () => cmd('double'), jump: dir => cmd('jump', dir),
        cue: n => cmd('cue', n), setCue: (n, beat) => _deckCue(i, n, beat), alignTo: other => cmd('alignTo', other.index),
        tempo: v => set(id + '.tempo', v),
        /// The file's true tempo and where its first beat is, in seconds, when they are known: deck('A').grid(117, 0).
        /// The desk follows the grid of the deck that plays. It holds until another file is loaded; nothing is kept.
        grid: (bpm, at = 0) => { cmd('gridBPM', bpm); cmd('gridAt', at); },
      };
    }
    function fx(unit) {
      return {
        slot: (n, o = {}) => _fxSlot(unit, n, o.type ?? '', o.amount ?? -1, o.param ?? -1, o.on === undefined ? -1 : (o.on ? 1 : 0)),
        on: (n, on) => _fxSlot(unit, n, '', -1, -1, on ? 1 : 0),
        power: on => _fxPower(unit, !!on),
        preset: name => _fxPreset(unit, String(name)),
        assign: (channel, on) => _fxAssign(unit, channel, !!on),
        mix: v => set('fx' + unit + '.mix', v),
      };
    }
    /// The blocks on the surface, for tutorials: desk.keys(inst('LEAD')) puts a keyboard block for it there,
    /// desk.keypad() a keypad, desk.arrange(true) turns ARRANGE on; desk.undo() takes away again every
    /// instrument, out and block this file added.
    const desk = {
      keys: x => _desk('keys', x && x.index !== undefined ? x.index : 0),
      panel: x => _desk('synth', x && x.index !== undefined ? x.index : 0),
      keypad: () => _desk('keypad', 0),
      arrange: on => _desk('arrange', on === false ? 0 : 1),
      undo: () => _desk('undo', 0),
      /// Borrows the pads, the patterns, the drum kit, the tempo and every knob: the file starts on empty
      /// ones, and all of it is put back as it was when the file ends or is stopped.
      borrow: () => _desk('borrow', 0),
    };
    const mixer = {
      side: (channel, side) => _side(channel, side === 'A' ? -1 : side === 'B' ? 1 : 0),
      /// An effect plug-in saved as a sound, on an out or on the master: mixer.insert('master', 'Master Compressor').
      insert: (channel, name) => _insert(String(channel), String(name)),
    };
    /// The pattern sequencer: a track for the drums and one for each instrument, each with patterns A to D.
    const seq = {
      /// Puts every track on a pattern, played from the end of the current one: seq.pattern('B').
      pattern: name => _seqSelect(Math.max(0, 'ABCD'.indexOf(String(name).toUpperCase()))),
      bars: n => _seqBars(n),
      /// A synth note in the pattern on screen: seq.note('a2', 0, 2) starts on step 0 and lasts 2 sixteenths.
      note: (n, step, length = 2, o = {}) => _seqNote(midi(n), step, length, o.velocity ?? 0.85),
      /// A whole line at once, one entry per sixteenth: seq.line('a2 ~ ~ a2 ~ g2 ~ ~'); '_' holds the note before it.
      line: src => {
        _seqClearNotes();
        const cells = String(src).trim().split(/\s+/);
        for (let i = 0; i < cells.length; i++) {
          if (cells[i] === '~' || cells[i] === '_' || cells[i] === '.') continue;
          let length = 1;
          while (i + length < cells.length && cells[i + length] === '_') length++;
          for (const n of cells[i].split(',')) _seqNote(midi(n), i, length, 0.85);
        }
      },
      clearNotes: () => _seqClearNotes(),
      run: on => _drumRun(on !== false),
      show: on => _seqOpen(on !== false),
      /// Turns the sequencer to a page: seq.page('all'), seq.page('drums'), seq.page('SYNTH').
      page: name => _seqPage(String(name)),
      /// The LOOPS pads, 1 (bottom left) to 16: seq.loops.keep(1, 'DRUMS') keeps what that track plays now,
      /// seq.loops.hold(1) plays it in the track's place, seq.loops.release(1) lets go of it.
      loops: {
        keep: (n, from) => _loop('keep', n - 1, from === undefined ? '' : String(from)),
        hold: n => _loop('hold', n - 1, ''),
        release: n => _loop('release', n - 1, ''),
        clear: n => _loop('clear', n - 1, ''),
        /// With LATCH on a loop stays when its pad is let go.
        latch: on => _loop('latch', on === false ? 0 : 1, ''),
      },
    };

    function __tick(t, limit) {
      __now = t;
      for (const r of __ramps) {
        if (t >= r.from && __last < r.to) {
          const k = Math.min(1, Math.max(0, (t - r.from) / (r.to - r.from)));
          // A knob the performer took hold of stays theirs: this ramp lets go of it for good.
          if (_set(r.id, r.v0 + (r.v1 - r.v0) * k) === false) r.dropped = true;
        }
      }
      __ramps = __ramps.filter(r => r.to > t && !r.dropped);
      if (__due.length) {
        const ready = __due.filter(e => e.beat <= t).sort((a, b) => a.beat - b.beat || a.order - b.order);
        if (ready.length) {
          __due = __due.filter(e => e.beat > t);
          for (const e of ready) e.fn();
        }
      }
      for (const e of __everies) {
        while (e.next <= t) { const i = Math.round(e.next / e.period); e.next += e.period; e.fn(i); }
      }
      // Notes are handed to the audio engine a little ahead of time, so they land on the sample.
      const horizon = Math.min(t + 0.35, limit);
      for (const key in __patterns) {
        const p = __patterns[key];
        if (p.until >= horizon) continue;
        const first = Math.floor(p.until / p.cycle), lastCycle = Math.floor(horizon / p.cycle);
        for (let c = first; c <= lastCycle; c++) {
          for (const e of p.pat.events(c)) {
            const beat = (c + e.start) * p.cycle;
            if (beat >= p.until - 1e-9 && beat < horizon - 1e-9) p.emit(e, beat);
          }
        }
        p.until = horizon;
      }
      __last = t;
    }
    function __runStop() { if (__stop) __stop(); }
    function __runSwap() { }
    """#
}
