import Foundation
import JavaScriptCore
import Observation

/// Runs performances and live code written in JavaScript.
///
/// A script sees the same controls a performer does: every knob and button by its id, the
/// decks, the synth, the effects, the scenes and the saved snapshots. Time is counted in
/// beats on the mixer's transport, so a script stays with the music whatever the frame rate.
/// The JavaScript engine is the one that ships with macOS; nothing is downloaded or bundled.
@Observable
final class ScriptEngine {
    static let shared = ScriptEngine()

    private(set) var running = false
    private(set) var name = ""
    private(set) var console: [String] = []
    private(set) var failed = false

    @ObservationIgnored private var ctx: JSContext?
    @ObservationIgnored private var tickFn: JSValue?
    @ObservationIgnored private var origin = 0.0
    @ObservationIgnored private var waitingReset = false
    @ObservationIgnored private var pending: (source: String, name: String, at: Double)?
    @ObservationIgnored private var threw = false
    @ObservationIgnored private var finishRequested = false
    @ObservationIgnored private var stems: [Int: TrackBuffer] = [:]
    @ObservationIgnored private var app: AppModel { AppModel.shared }

    /// Where the running script is, in beats from its start.
    var beat: Double { running ? app.mixer.transport - origin : 0 }

    // MARK: Running

    /// Starts a script. With `onTheBar`, and a script already running, the old one keeps
    /// playing until the next bar line and the new one takes over there: that is live coding.
    func run(_ source: String, name: String, onTheBar: Bool = false) {
        if onTheBar, running {
            let t = app.mixer.transport - origin
            pending = (source, name, origin + (t / 4).rounded(.up) * 4)
            say("⏱ \(name): bir sonraki ölçüde devreye girecek")
            return
        }
        start(source, name: name, origin: app.mixer.transport)
    }

    func stop() {
        pending = nil
        guard running else { return }
        _ = ctx?.objectForKeyedSubscript("__runStop")?.call(withArguments: [])
        finish()
    }

    private func finish() {
        running = false
        ctx = nil
        tickFn = nil
        app.showButton.isOn = false
    }

    private func start(_ source: String, name: String, origin: Double) {
        if running { _ = ctx?.objectForKeyedSubscript("__runSwap")?.call(withArguments: []) }
        let c = JSContext()!
        threw = false
        failed = false
        c.exceptionHandler = { [weak self] _, error in
            guard let self, let error else { return }
            let line = error.objectForKeyedSubscript("line")?.toInt32() ?? 0
            // The prelude sits above the user's code; report the line as they see it.
            let shown = max(0, Int(line) - ScriptPrelude.lineCount)
            self.say("✕ \(shown > 0 ? "satır \(shown): " : "")\(error.toString() ?? "hata")")
            self.threw = true
        }
        self.origin = origin
        self.name = name
        waitingReset = false
        finishRequested = false
        ctx = c
        bind(c)
        running = true
        c.evaluateScript(ScriptPrelude.source + "\n" + source)
        if threw {
            failed = true
            finish()
            return
        }
        tickFn = c.objectForKeyedSubscript("__tick")
        say("▶ \(name)")
    }

    /// Called every frame.
    func tick() {
        let transport = app.mixer.transport
        if let p = pending, transport >= p.at {
            pending = nil
            start(p.source, name: p.name, origin: p.at)
        }
        guard running, let tickFn else { return }
        if waitingReset {
            if app.mixer.transportReset { return }
            waitingReset = false
        }
        let t = app.mixer.transport - origin
        let limit = pending.map { $0.at - origin } ?? 1e18
        threw = false
        tickFn.call(withArguments: [t, limit])
        if threw {
            failed = true
            stop()
        } else if finishRequested {
            say("■ \(name) bitti")
            finish()
        }
    }

    private func say(_ line: String) {
        console.append(line)
        if console.count > 60 { console.removeFirst(console.count - 60) }
    }

    // MARK: What scripts can reach

    private func stem(_ kind: Int) -> TrackBuffer {
        if let t = stems[kind], t.sampleRate == app.mixer.sr { return t }
        let t = kind == 1 ? ShowStems.melody(sampleRate: app.mixer.sr) : ShowStems.drums(sampleRate: app.mixer.sr)
        stems[kind] = t
        return t
    }

    private func bind(_ c: JSContext) {
        func put<T>(_ name: String, _ block: T) { c.setObject(unsafeBitCast(block, to: AnyObject.self), forKeyedSubscript: name as NSString) }
        let params = { Registry.shared.params }
        let triggers = { Registry.shared.triggers }

        put("_log", { [weak self] (m: String) in self?.say(m) } as @convention(block) (String) -> Void)
        put("_set", { [weak self] (id: String, v: Double) in
            if let p = params()[id] { p.set(Float(v)) } else { self?.say("? bilinmeyen kontrol: \(id)") }
        } as @convention(block) (String, Double) -> Void)
        put("_get", { (id: String) in Double(params()[id]?.value ?? 0) } as @convention(block) (String) -> Double)
        put("_reset", { (id: String) in params()[id]?.reset() } as @convention(block) (String) -> Void)
        put("_press", { [weak self] (id: String) in
            if let t = triggers()[id] { t.press() } else { self?.say("? bilinmeyen düğme: \(id)") }
        } as @convention(block) (String) -> Void)
        put("_release", { (id: String) in triggers()[id]?.release() } as @convention(block) (String) -> Void)
        put("_isOn", { (id: String) in triggers()[id]?.isOn ?? false } as @convention(block) (String) -> Bool)
        put("_ids", { () -> [String] in Registry.shared.paramOrder + triggers().keys.sorted() } as @convention(block) () -> [String])

        // Time.
        put("_bpm", { [weak self] (v: Double) in self?.app.setManualBPM(v) } as @convention(block) (Double) -> Void)
        put("_tempo", { [weak self] () in Double(self?.app.mixer.clock.bpm ?? 120) } as @convention(block) () -> Double)
        put("_resetClock", { [weak self] () in
            guard let self else { return }
            self.app.mixer.transportReset = true
            self.origin = 0
            self.waitingReset = true
        } as @convention(block) () -> Void)
        put("_done", { [weak self] () in self?.finishRequested = true } as @convention(block) () -> Void)

        // Synth.
        put("_note", { [weak self] (note: Double, vel: Double, beat: Double, length: Double) in
            guard let self else { return }
            let n = min(127, max(0, Int(note.rounded())))
            self.app.mixer.synth.schedule(note: n, velocity: Float(vel), at: self.origin + beat, length: length)
        } as @convention(block) (Double, Double, Double, Double) -> Void)
        put("_chord", { [weak self] (notes: [Double]) in
            guard let self else { return }
            for (i, n) in notes.enumerated() { self.app.synth.noteDown(key: 800 + i, note: Int(n), velocity: 0.8) }
            for i in notes.indices { self.app.synth.noteUp(key: 800 + i) }
        } as @convention(block) ([Double]) -> Void)
        put("_allOff", { [weak self] () in self?.app.synth.engine.allNotesOff() } as @convention(block) () -> Void)
        put("_arp", { [weak self] (on: Bool) in self?.app.setArp(on) } as @convention(block) (Bool) -> Void)
        put("_latch", { [weak self] (on: Bool) in self?.app.setLatch(on) } as @convention(block) (Bool) -> Void)
        put("_arpSet", { [weak self] (mode: Double, rate: Double, octaves: Double) in
            self?.app.synth.setArp(mode: mode < 0 ? nil : Int(mode), rate: rate < 0 ? nil : Int(rate), octaves: octaves < 0 ? nil : Int(octaves))
        } as @convention(block) (Double, Double, Double) -> Void)
        put("_wave", { [weak self] (osc: Double, wave: Double) in self?.app.synth.setWave(Int(osc), Int(wave)) } as @convention(block) (Double, Double) -> Void)
        put("_patch", { [weak self] (values: JSValue) in
            guard let self, let dict = values.toDictionary() as? [String: Any] else { return }
            // A patch names what it cares about; everything else goes back to its default.
            for (key, k) in self.app.synth.knobs where key != "volume" && key != "cutoff" {
                k.set((dict[key] as? NSNumber)?.floatValue ?? k.def)
            }
        } as @convention(block) (JSValue) -> Void)

        // Drums.
        put("_drum", { [weak self] (pad: Double, vel: Double, beat: Double) in
            guard let self else { return }
            self.app.mixer.drums.schedule(Int(pad), velocity: Float(vel), at: self.origin + beat)
        } as @convention(block) (Double, Double, Double) -> Void)
        put("_drumStep", { [weak self] (pad: Double, step: Double, vel: Double) in
            guard let self, pad >= 0, pad < 16, step >= 0, step < 16 else { return }
            self.app.mixer.drums.setStep(Int(pad), Int(step), UInt8(max(0, min(127, vel))))
            self.app.pads.gridVersion += 1
        } as @convention(block) (Double, Double, Double) -> Void)
        put("_drumRun", { [weak self] (on: Bool) in self?.app.pads.setRunning(on) } as @convention(block) (Bool) -> Void)
        put("_drumClear", { [weak self] (pad: Double) in self?.app.pads.clear(pad < 0 ? nil : Int(pad)) } as @convention(block) (Double) -> Void)
        put("_drumNames", { () -> [String: Int] in DrumKit.aliases } as @convention(block) () -> [String: Int])

        // Stage and snapshots.
        put("_scene", { [weak self] (which: JSValue) in
            guard let self else { return }
            let scenes = StageRenderer.shared.scenes
            let wanted = which.toString()?.uppercased() ?? ""
            let index = which.isNumber ? Int(which.toInt32()) : (scenes.firstIndex { $0.name.uppercased() == wanted } ?? -1)
            guard index >= 0, index < max(scenes.count, self.app.sceneButtons.count) else { self.say("? bilinmeyen sahne: \(wanted)"); return }
            if index < self.app.sceneButtons.count { self.app.sceneButtons[index].press() } else { self.app.stage.scene = index }
        } as @convention(block) (JSValue) -> Void)
        put("_recall", { [weak self] (name: String, beats: Double) in
            guard let self else { return }
            if !self.app.snapshots.recall(name, beats: beats < 0 ? nil : beats) { self.say("? ayar anı bulunamadı: \(name)") }
        } as @convention(block) (String, Double) -> Void)
        put("_save", { [weak self] (name: String) in _ = self?.app.snapshots.save(name) } as @convention(block) (String) -> Void)

        // Effects and routing.
        put("_fxSlot", { [weak self] (unit: Double, slot: Double, type: String, amount: Double, param: Double, on: Double) in
            guard let self, let u = self.unit(unit), let i = self.slotIndex(slot) else { return }
            let s = self.app.fx[u].slots[i]
            if !type.isEmpty {
                guard let t = ScriptEngine.fxTypes[type.lowercased()] else { self.say("? bilinmeyen efekt: \(type)"); return }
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
        put("_deck", { [weak self] (index: Double, command: String, arg: Double) -> Double in
            guard let self else { return 0 }
            return self.deck(index > 0.5 ? 1 : 0, command, arg)
        } as @convention(block) (Double, String, Double) -> Double)
    }

    private static let fxTypes: [String: FXType] = [
        "filter": .filter, "delay": .delay, "reverb": .reverb, "flanger": .flanger, "phaser": .phaser,
        "chorus": .chorus, "gater": .gater, "crush": .crush, "repeat": .beatRepeat, "beatrepeat": .beatRepeat, "drive": .drive,
    ]

    private func unit(_ n: Double) -> Int? {
        let i = Int(n) - 1
        if i < 0 || i >= app.fx.count { say("? efekt ünitesi yok: \(Int(n))"); return nil }
        return i
    }

    private func slotIndex(_ n: Double) -> Int? {
        let i = Int(n) - 1
        if i < 0 || i >= FXUnit.slotCount { say("? efekt yuvası yok: \(Int(n))"); return nil }
        return i
    }

    private func channel(_ name: String) -> Int? {
        if let i = app.strips.firstIndex(where: { $0.name.lowercased() == name.lowercased() }) { return i }
        say("? kanal yok: \(name)")
        return nil
    }

    private func deck(_ i: Int, _ command: String, _ arg: Double) -> Double {
        let m = app.decks[i]
        let d = m.deck
        let beatLength = d.beatLength
        func tap(_ t: Trigger) { t.press(); t.release() }
        switch command {
        case "loadStem":
            m.installStem(stem(arg > 0.5 ? 1 : 0), title: arg > 0.5 ? "Pad ve motif" : "Davul ve bas", bpm: ShowStems.bpm)
        case "play": if !d.playing { tap(m.play) }
        case "pause": if d.playing { tap(m.play) }
        case "isPlaying": return d.playing ? 1 : 0
        case "loaded": return d.loaded ? 1 : 0
        case "bpm": return d.effectiveBPM
        case "beat": return beatLength > 0 ? (d.position - d.gridOffset) / beatLength : 0
        case "seekBeat": if beatLength > 0 { d.seek(max(0, d.gridOffset + arg * beatLength)) }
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
            say("? bilinmeyen deck komutu: \(command)")
        }
        return 0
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
      if (!m) { const v = Number(n); if (!isNaN(v)) return v; throw new Error('nota anlaşılmadı: ' + n); }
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
    const scene = x => _scene(x);
    const recall = (name, o) => _recall(name, o && o.over !== undefined ? o.over : -1);
    const snapshot = { save: name => _save(name), recall };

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

    const __waves = { saw: 0, sqr: 1, square: 1, tri: 2, sin: 3, sine: 3 };
    const __rates = { '1/4': 0, '1/8': 1, '1/16': 2, '1/32': 3 };
    const __modes = { up: 0, down: 1, updown: 2, random: 3 };
    const synth = {
      /// One note. `at` is a beat on the timeline (default: now), `length` in beats.
      note: (n, o = {}) => _note(midi(n), o.velocity ?? 0.85, o.at ?? __now, o.length ?? 0.5),
      /// A looping line: synth.seq('a3 c4 [e4 g4] ~', { cycle: 4 }) repeats every four beats.
      seq: (src, o = {}) => {
        const cycle = o.cycle ?? 4, gate = o.gate ?? 0.8, vel = o.velocity ?? 0.85, shift = 12 * (o.octave ?? 0);
        __loop(o.name ?? 'synth', pattern(src), cycle, (e, beat) => _note(midi(e.value) + shift, vel, beat, e.dur * cycle * gate));
      },
      stop: name => { delete __patterns[name ?? 'synth']; },
      chord: notes => _chord(notes.map(midi)),
      allOff: () => _allOff(),
      arp: on => _arp(!!on),
      latch: on => _latch(!!on),
      arpSet: (o = {}) => _arpSet(o.mode === undefined ? -1 : __modes[o.mode] ?? o.mode, o.rate === undefined ? -1 : __rates[o.rate] ?? o.rate, o.octaves ?? -1),
      patch: (values, waves) => { _patch(values || {}); if (waves) { _wave(0, __waves[waves[0]] ?? 0); _wave(1, __waves[waves[1]] ?? 0); } },
      wave: (osc, w) => _wave(osc - 1, __waves[w] ?? 0),
    };
    const __drumNames = _drumNames();
    function __pad(x) {
      if (typeof x === 'number') return x - 1;
      const p = __drumNames[String(x).toLowerCase()];
      if (p === undefined) throw new Error('davul sesi yok: ' + x);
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
        for (let i = 0; i < 16; i++) _drumStep(p, i, i < s.length && s[i] !== '.' && s[i] !== '-' ? (s[i] === 'X' ? 127 : 100) : 0);
      },
      run: on => _drumRun(on !== false),
      clear: name => _drumClear(name === undefined ? -1 : __pad(name)),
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
        cue: n => cmd('cue', n), alignTo: other => cmd('alignTo', other.index),
        tempo: v => set(id + '.tempo', v),
      };
    }
    function fx(unit) {
      return {
        slot: (n, o = {}) => _fxSlot(unit, n, o.type ?? '', o.amount ?? -1, o.param ?? -1, o.on === undefined ? -1 : (o.on ? 1 : 0)),
        on: (n, on) => _fxSlot(unit, n, '', -1, -1, on ? 1 : 0),
        power: on => _fxPower(unit, !!on),
        assign: (channel, on) => _fxAssign(unit, channel, !!on),
        mix: v => set('fx' + unit + '.mix', v),
      };
    }
    const mixer = { side: (channel, side) => _side(channel, side === 'A' ? -1 : side === 'B' ? 1 : 0) };

    function __tick(t, limit) {
      __now = t;
      for (const r of __ramps) {
        if (t >= r.from && __last < r.to) {
          const k = Math.min(1, Math.max(0, (t - r.from) / (r.to - r.from)));
          _set(r.id, r.v0 + (r.v1 - r.v0) * k);
        }
      }
      __ramps = __ramps.filter(r => r.to > t);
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
