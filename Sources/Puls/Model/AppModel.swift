import Foundation
import AVFoundation
import AppKit
import QuartzCore
import Observation

private func dbText(_ db: Float) -> String { db <= -35 ? "KILL" : String(format: "%+.1f dB", db) }

/// One of the four mixer channels as the performer sees it.
@Observable
final class StripModel {
    let index: Int
    let name: String
    let zone: Zone
    var xfSide: Int
    var fxAssign = [Bool](repeating: false, count: 4)

    @ObservationIgnored let gain: Param
    @ObservationIgnored let hi: Param
    @ObservationIgnored let mid: Param
    @ObservationIgnored let lo: Param
    @ObservationIgnored let filter: Param
    @ObservationIgnored let fader: Param
    @ObservationIgnored private(set) var cue: Trigger!
    @ObservationIgnored private(set) var fxButtons: [Trigger] = []
    @ObservationIgnored let strip: ChannelStrip
    @ObservationIgnored private let units: [FXUnit]

    init(index: Int, mixer: Mixer) {
        self.index = index
        strip = mixer.strips[index]
        units = mixer.fx
        name = ["A", "B", "SYNTH", "INPUT", "PAD"][index]
        zone = [.deckA, .deckB, .synth, .input, .pads][index]
        xfSide = strip.xfSide
        let p = "mixer.\(name.lowercased())"
        let s = strip
        gain = Param("\(p).gain", "GAIN", zone, 0.5, bipolar: true, text: { String(format: "%+.1f dB", ($0 - 0.5) * 24) }) { s.trimDB = ($0 - 0.5) * 24 }
        hi = Param("\(p).hi", "HI", zone, 0.5, bipolar: true, text: { dbText(ChannelStrip.eqDB($0)) }) { s.eqHi = $0 }
        mid = Param("\(p).mid", "MID", zone, 0.5, bipolar: true, text: { dbText(ChannelStrip.eqDB($0)) }) { s.eqMid = $0 }
        lo = Param("\(p).lo", "LO", zone, 0.5, bipolar: true, text: { dbText(ChannelStrip.eqDB($0)) }) { s.eqLo = $0 }
        filter = Param("\(p).filter", "FILTER", zone, 0.5, bipolar: true, text: { v in
            abs(v - 0.5) < 0.02 ? "OFF" : (v < 0.5 ? "LP \(Int((0.5 - v) * 200))" : "HP \(Int((v - 0.5) * 200))")
        }) { s.filter = $0 }
        fader = Param("\(p).fader", "VOL", zone, index < 2 ? 1 : (index == 4 ? 0.85 : 0.8)) { s.fader = $0 }
        s.fader = fader.value
        cue = Trigger("\(p).cue", "CUE", zone) { [unowned self] in
            self.strip.cue.toggle()
            self.cue.isOn = self.strip.cue
        }
        fxButtons = (0..<units.count).map { u in
            Trigger("\(p).fx\(u + 1)", "FX\(u + 1)", Zone.effects[u]) { [unowned self] in self.setFX(u, !self.fxAssign[u]) }
        }
    }

    func setFX(_ unit: Int, _ on: Bool) {
        guard unit < units.count else { return }
        fxAssign[unit] = on
        units[unit].setAssigned(index, on)
        fxButtons[unit].isOn = on
        AppModel.shared.saveSoon()
    }

    func setSide(_ side: Int) {
        xfSide = side
        strip.xfSide = side
        AppModel.shared.saveSoon()
    }
}

@Observable
final class FXSlotModel {
    var type: FXType
    @ObservationIgnored private(set) var on: Trigger!
    @ObservationIgnored private(set) var amount: Param!
    @ObservationIgnored private(set) var param: Param!
    @ObservationIgnored private let unit: FXUnit
    @ObservationIgnored private let slot: Int

    init(unit: FXUnit, unitIndex: Int, slot: Int) {
        self.unit = unit
        self.slot = slot
        type = unit.slots[slot].type
        let zone = Zone.effects[unitIndex]
        let p = "fx\(unitIndex + 1).slot\(slot + 1)"
        amount = Param("\(p).amount", "AMOUNT", zone, unit.slots[slot].amount) { [unowned self] v in self.unit.slots[self.slot].amount = v }
        param = Param("\(p).param", "PARAM", zone, 0.5, text: { [unowned self] v in self.type.paramText(v) }) { [unowned self] v in
            self.unit.slots[self.slot].param = v
        }
        on = Trigger("\(p).on", "ON", zone) { [unowned self] in
            self.unit.slots[self.slot].on.toggle()
            self.on.isOn = self.unit.slots[self.slot].on
        }
    }

    func setType(_ t: FXType, keepAmount: Bool = false) {
        type = t
        unit.slots[slot].type = t
        if !keepAmount { amount.set(t == .filter ? 0.5 : 0.35, quiet: true) }
        AppModel.shared.saveSoon()
    }
}

@Observable
final class FXUnitModel {
    let index: Int
    let zone: Zone
    let slots: [FXSlotModel]
    @ObservationIgnored let mix: Param
    @ObservationIgnored private(set) var power: Trigger!
    @ObservationIgnored let unit: FXUnit

    init(index: Int, unit: FXUnit) {
        self.index = index
        self.unit = unit
        zone = Zone.effects[index]
        slots = (0..<FXUnit.slotCount).map { FXSlotModel(unit: unit, unitIndex: index, slot: $0) }
        mix = Param("fx\(index + 1).mix", "D/W", zone, 1) { unit.mix = $0 }
        power = Trigger("fx\(index + 1).power", "FX\(index + 1)", zone) { [unowned self] in
            self.unit.on.toggle()
            self.power.isOn = self.unit.on
        }
        power.isOn = true
    }
}

/// The synth panel: every knob, the selectors, the presets and the notes being held.
@Observable
final class SynthModel {
    static let waveNames = ["SAW", "SQR", "TRI", "SIN"]
    static let arpModes = ["UP", "DOWN", "UP-DN", "RND"]

    struct Preset {
        let name: String
        let waves: [Int]
        let values: [String: Float]
    }

    var wave1 = 0
    var wave2 = 0
    var arpMode = 0
    var arpRate = 2
    var arpOctaves = 1
    var octave = 0
    var preset = 0
    @ObservationIgnored let engine: Synth
    @ObservationIgnored private(set) var knobs: [String: Param] = [:]
    @ObservationIgnored private(set) var arp: Trigger!
    @ObservationIgnored private(set) var latch: Trigger!
    @ObservationIgnored private var held: [Int: Int] = [:]

    private static func time(_ v: Float, _ lo: Float, _ hi: Float) -> Float { lo * powf(hi / lo, v) }
    private static func timeText(_ s: Float) -> String { s < 1 ? "\(Int(s * 1000)) ms" : String(format: "%.1f s", s) }

    init(engine: Synth) {
        self.engine = engine
        let p = engine.params
        func knob(_ key: String, _ name: String, _ def: Float, bipolar: Bool = false,
                  text: @escaping (Float) -> String = { "\(Int(($0 * 100).rounded()))" }, _ apply: @escaping (Float) -> Void) {
            let k = Param("synth.\(key)", name, .synth, def, bipolar: bipolar, text: text, apply: apply)
            apply(def)
            knobs[key] = k
        }
        knob("mix", "MIX", 0.5, bipolar: true) { p.oscMix = $0 }
        knob("semi", "SEMI", 0.5, bipolar: true, text: { String(format: "%+d", Int((($0 - 0.5) * 48).rounded())) }) { p.osc2Semi = (($0 - 0.5) * 48).rounded() }
        knob("detune", "DETUNE", 0.16, text: { "\(Int($0 * 50)) ct" }) { p.osc2Detune = $0 * 50 }
        knob("pw", "PW", 0.5, bipolar: true) { p.pulseWidth = 0.05 + $0 * 0.9 }
        knob("sub", "SUB", 0.3) { p.sub = $0 }
        knob("noise", "NOISE", 0) { p.noise = $0 }
        knob("unison", "UNISON", 0, text: { "\(1 + Int(($0 * 4).rounded()))" }) { p.unison = 1 + Int(($0 * 4).rounded()) }
        knob("spread", "SPREAD", 0.35) { p.spread = $0 }
        knob("cutoff", "CUTOFF", 0.55, text: { v in
            let hz = 30 * powf(600, v)
            return hz < 1000 ? "\(Int(hz)) Hz" : String(format: "%.1f k", hz / 1000)
        }) { p.cutoff = $0 }
        knob("reso", "RESO", 0.25) { p.reso = $0 }
        knob("env", "ENV", 0.45) { p.envAmount = $0 }
        knob("key", "KEY", 0.5) { p.keyTrack = $0 }
        knob("fa", "A", 0.1, text: { SynthModel.timeText(SynthModel.time($0, 0.001, 5)) }) { p.fA = SynthModel.time($0, 0.001, 5) }
        knob("fd", "D", 0.55, text: { SynthModel.timeText(SynthModel.time($0, 0.005, 5)) }) { p.fD = SynthModel.time($0, 0.005, 5) }
        knob("fs", "S", 0.3) { p.fS = $0 }
        knob("fr", "R", 0.5, text: { SynthModel.timeText(SynthModel.time($0, 0.005, 8)) }) { p.fR = SynthModel.time($0, 0.005, 8) }
        knob("aa", "A", 0.08, text: { SynthModel.timeText(SynthModel.time($0, 0.001, 5)) }) { p.aA = SynthModel.time($0, 0.001, 5) }
        knob("ad", "D", 0.55, text: { SynthModel.timeText(SynthModel.time($0, 0.005, 5)) }) { p.aD = SynthModel.time($0, 0.005, 5) }
        knob("as", "S", 0.8) { p.aS = $0 }
        knob("ar", "R", 0.5, text: { SynthModel.timeText(SynthModel.time($0, 0.005, 8)) }) { p.aR = SynthModel.time($0, 0.005, 8) }
        knob("lfoRate", "RATE", 0.75, text: { String(format: "%.1f Hz", 0.05 * powf(400, $0)) }) { p.lfoRate = 0.05 * powf(400, $0) }
        knob("lfoPitch", "→PITCH", 0) { p.lfoPitch = $0 }
        knob("lfoCut", "→CUT", 0) { p.lfoCutoff = $0 }
        knob("glide", "GLIDE", 0, text: { SynthModel.timeText($0 * $0) }) { p.glide = $0 * $0 }
        knob("volume", "VOLUME", 0.7) { p.volume = $0 }
        arp = Trigger("synth.arp", "ARP", .synth) { [unowned self] in
            p.arpOn.toggle()
            self.arp.isOn = p.arpOn
        }
        latch = Trigger("synth.latch", "LATCH", .synth) { [unowned self] in
            p.arpLatch.toggle()
            self.latch.isOn = p.arpLatch
            if !p.arpLatch { self.engine.allNotesOff() }
        }
    }

    func setWave(_ osc: Int, _ w: Int) {
        if osc == 0 { wave1 = w; engine.params.osc1Wave = w } else { wave2 = w; engine.params.osc2Wave = w }
        AppModel.shared.saveSoon()
    }

    func setArp(mode: Int? = nil, rate: Int? = nil, octaves: Int? = nil) {
        if let mode { arpMode = mode; engine.params.arpMode = mode }
        if let rate { arpRate = rate; engine.params.arpRate = rate }
        if let octaves { arpOctaves = octaves; engine.params.arpOctaves = octaves }
    }

    func shiftOctave(_ d: Int) {
        octave = min(3, max(-3, octave + d))
    }

    /// Plays a note from the screen keyboard or the computer keyboard. `key` identifies the
    /// physical key so releasing it stops the right note even after an octave change.
    func noteDown(key: Int, note: Int, velocity: Float = 0.85) {
        guard held[key] == nil, note >= 0, note <= 127 else { return }
        held[key] = note
        engine.noteOn(note, velocity: velocity)
        AppModel.shared.seq.noteDown(note, velocity: velocity)
    }

    func noteUp(key: Int) {
        guard let note = held.removeValue(forKey: key) else { return }
        engine.noteOff(note)
        AppModel.shared.seq.noteUp(note)
    }

    /// The key id used for the mouse or a finger on the screen keyboard.
    static let pointerKey = 10_000

    /// Sliding across the screen keyboard: let go of the last key and press the new one.
    func glide(to note: Int, velocity: Float) {
        if held[SynthModel.pointerKey] == note { return }
        noteUp(key: SynthModel.pointerKey)
        noteDown(key: SynthModel.pointerKey, note: note, velocity: velocity)
    }

    static let presets: [Preset] = [
        Preset(name: "Init", waves: [0, 0], values: [:]),
        Preset(name: "Analog Bass", waves: [0, 1], values: ["mix": 0.35, "semi": 0.25, "sub": 0.6, "cutoff": 0.32, "reso": 0.3, "env": 0.5, "fd": 0.45, "fs": 0.1, "as": 0.9, "ar": 0.25, "detune": 0.1]),
        Preset(name: "Acid", waves: [0, 0], values: ["mix": 0, "sub": 0, "cutoff": 0.3, "reso": 0.82, "env": 0.62, "fd": 0.4, "fs": 0.05, "as": 1, "ar": 0.2, "glide": 0.3, "key": 0.3]),
        Preset(name: "Super Lead", waves: [0, 0], values: ["unison": 1, "spread": 0.6, "detune": 0.3, "cutoff": 0.72, "reso": 0.15, "env": 0.2, "as": 0.85, "ar": 0.45, "sub": 0.15, "lfoPitch": 0.08]),
        Preset(name: "Pad", waves: [0, 2], values: ["unison": 0.5, "spread": 0.55, "detune": 0.4, "cutoff": 0.45, "reso": 0.1, "env": 0.3, "fa": 0.7, "fd": 0.7, "fs": 0.6, "aa": 0.65, "as": 0.9, "ar": 0.75, "sub": 0.2, "lfoCut": 0.12, "lfoRate": 0.3]),
        Preset(name: "Pluck", waves: [1, 0], values: ["cutoff": 0.38, "reso": 0.35, "env": 0.7, "fd": 0.38, "fs": 0, "ad": 0.45, "as": 0, "ar": 0.4, "sub": 0.1, "detune": 0.2]),
        Preset(name: "Org", waves: [3, 2], values: ["semi": 0.75, "mix": 0.4, "cutoff": 0.8, "env": 0, "as": 1, "ar": 0.2, "sub": 0.4, "reso": 0]),
        Preset(name: "Reese", waves: [0, 0], values: ["detune": 0.7, "mix": 0.5, "sub": 0.5, "cutoff": 0.36, "reso": 0.2, "env": 0.1, "as": 1, "ar": 0.3, "unison": 0.25, "spread": 0.8, "lfoCut": 0.2, "lfoRate": 0.45]),
    ]

    func apply(preset i: Int) {
        guard SynthModel.presets.indices.contains(i) else { return }
        preset = i
        let ps = SynthModel.presets[i]
        for (key, knob) in knobs where key != "volume" { knob.set(ps.values[key] ?? knob.def, quiet: true) }
        setWave(0, ps.waves[0])
        setWave(1, ps.waves[1])
    }
}

/// The instrument input panel.
@Observable
final class InputModel {
    var kind: InputKind = .guitar
    var source = 0
    var enabled = false
    var message = ""
    @ObservationIgnored let strip: InputStrip
    @ObservationIgnored let trim: Param
    @ObservationIgnored let gate: Param
    @ObservationIgnored let comp: Param
    @ObservationIgnored let drive: Param
    @ObservationIgnored let tone: Param
    @ObservationIgnored private(set) var monitor: Trigger!

    init(strip: InputStrip) {
        self.strip = strip
        let s = strip
        trim = Param("input.trim", "TRIM", .input, 12.0 / 42.0, text: { String(format: "%+.0f dB", -12 + $0 * 42) }) { s.trimDB = -12 + $0 * 42 }
        gate = Param("input.gate", "GATE", .input, 0.25) { s.gateAmount = $0 }
        comp = Param("input.comp", "COMP", .input, 0.3) { s.compAmount = $0 }
        drive = Param("input.drive", "DRIVE", .input, 0) { s.drive = $0 }
        tone = Param("input.tone", "TONE", .input, 0.5, bipolar: true) { s.tone = $0 }
        monitor = Trigger("input.monitor", "MONITOR", .input) { [unowned self] in
            self.strip.monitor.toggle()
            self.monitor.isOn = self.strip.monitor
        }
    }

    func setKind(_ k: InputKind) {
        kind = k
        strip.kind = k
        switch k {
        case .guitar: gate.set(0.3, quiet: true); comp.set(0.25, quiet: true)
        case .vocal: gate.set(0.2, quiet: true); comp.set(0.5, quiet: true); drive.set(0, quiet: true)
        case .line: gate.set(0, quiet: true); comp.set(0, quiet: true); drive.set(0, quiet: true)
        }
        AppModel.shared.saveSoon()
    }

    func setSource(_ s: Int) {
        source = s
        strip.source = s
        AppModel.shared.saveSoon()
    }
}

/// The whole instrument, wired together.
@Observable
final class AppModel {
    static let shared = AppModel()

    enum Tab: String, CaseIterable {
        case library = "LIBRARY", stage = "STAGE", code = "CODE", plugins = "PLUG-INS", midi = "MIDI", settings = "SETTINGS"
    }

    @ObservationIgnored let mixer: Mixer
    @ObservationIgnored let io: AudioIO
    @ObservationIgnored let store = Store()
    let midi = MIDIManager()
    let stage = StageModel()
    let library = Library()
    let snapshots = Snapshots()
    let scripts = ScriptFiles()
    let engine = ScriptEngine.shared
    let tutor = Tutor()
    let assistant = Assistant()
    let preview = Preview()
    let seq = Sequencer()
    let link = LinkModel()
    let layout = Arrangement()
    let plugins = PluginsModel()
    @ObservationIgnored private var pluginRate = 0.0
    /// The code panel can open large, over the decks, for writing.
    /// The code panel is open in its own window instead of the small tab.
    var codeExpanded = false { didSet { if codeExpanded != oldValue { CodeWindow.shared.sync(codeExpanded) } } }
    /// The computer keyboard is writing into a text field instead of playing the synth.
    var typing = false
    let decks: [DeckModel]
    let strips: [StripModel]
    let fx: [FXUnitModel]
    let synth: SynthModel
    let input: InputModel
    let pads: PadsModel

    @ObservationIgnored let crossfader: Param
    @ObservationIgnored let master: Param
    @ObservationIgnored let cueMix: Param
    @ObservationIgnored let cueVolume: Param
    @ObservationIgnored private(set) var record: Trigger!
    @ObservationIgnored private(set) var sceneButtons: [Trigger] = []
    @ObservationIgnored private(set) var hideUI: Trigger!
    @ObservationIgnored private(set) var backdropButton: Trigger!
    @ObservationIgnored private(set) var showButton: Trigger!
    @ObservationIgnored private(set) var tutorialButton: Trigger!
    @ObservationIgnored private var lastTick = CACurrentMediaTime()
    @ObservationIgnored private var frames = 0

    var tab: Tab = .library
    var recording = false
    var recordPath = ""
    var audioRunning = false
    var audioSummary = ""
    var audioError = ""
    var cueAvailable = false
    var devices: [AudioDevice] = []
    var bufferFrames = 128
    var outputUID: String?
    var inputUID: String?
    var manualBPM: Double = 120

    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var dirty = false
    @ObservationIgnored private var lastSave = Date()
    @ObservationIgnored private var bpmTaps: [Double] = []

    private init() {
        let m = Mixer(sampleRate: 48000)
        mixer = m
        io = AudioIO(mixer: m)
        decks = [DeckModel(index: 0, deck: m.decks[0]), DeckModel(index: 1, deck: m.decks[1])]
        strips = (0..<Mixer.channelCount).map { StripModel(index: $0, mixer: m) }
        fx = m.fx.indices.map { FXUnitModel(index: $0, unit: m.fx[$0]) }
        synth = SynthModel(engine: m.synth)
        input = InputModel(strip: m.input)
        pads = PadsModel(drums: m.drums)
        crossfader = Param("mixer.xfader", "CROSSFADER", .mixer, 0.5, bipolar: true, text: { v in
            abs(v - 0.5) < 0.01 ? "CENTRE" : (v < 0.5 ? "A \(Int((0.5 - v) * 200))" : "B \(Int((v - 0.5) * 200))")
        }) { m.crossfader = $0 }
        master = Param("master.volume", "MASTER", .master, 0.8) { m.master = $0 }
        cueMix = Param("master.cueMix", "CUE MIX", .master, 0.5, bipolar: true) { m.cueMix = $0 }
        cueVolume = Param("master.cueVol", "CUE VOL", .master, 0.8) { m.cueVolume = $0 }
        record = Trigger("master.rec", "REC", .master) { [unowned self] in self.toggleRecording() }
        sceneButtons = (0..<StageModel.sceneNames.count).map { i in
            Trigger("stage.scene\(i + 1)", StageModel.sceneNames[i], .stage) { [unowned self] in self.stage.scene = i; self.saveSoon() }
        }
        hideUI = Trigger("stage.hideUI", "HIDE CONTROLS", .stage) { [unowned self] in self.stage.uiVisible.toggle() }
        backdropButton = Trigger("stage.backdrop", "BACKDROP", .stage) { [unowned self] in
            self.stage.backdrop.toggle()
            self.backdropButton.isOn = self.stage.backdrop
        }
        backdropButton.isOn = stage.backdrop
        showButton = Trigger("show.run", "SHOW", .stage) { [unowned self] in self.toggleShow() }
        tutorialButton = Trigger("show.tutorial", "TUTORIAL", .stage) { [unowned self] in self.toggleShow(DefaultScripts.tutorialName) }
    }

    // MARK: Startup

    func start() {
        midi.synth = mixer.synth
        midi.octaveShift = { [unowned self] in self.synth.octave }
        midi.onChange = { [unowned self] in self.saveSoon() }
        restore()
        midi.start()
        link.start()
        io.onChange = { [unowned self] in self.refreshAudio() }
        startAudio()
        library.rescan()
        snapshots.refresh()
        scripts.prepare()
        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [unowned self] _ in self.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let elapsed = min(0.25, now - lastTick)
        lastTick = now
        decks.forEach { $0.tick() }
        _ = elapsed
        engine.tick()
        tutor.tick()
        preview.tick()
        seq.tick()
        link.tick()
        IslandPump.shared.run()
        snapshots.tick(transport: mixer.transport)
        frames += 1
        if frames % 45 == 0 { scripts.watch() }
        if recording != mixer.recorder.recording { recording = mixer.recorder.recording }
        if dirty && Date().timeIntervalSince(lastSave) > 4 { saveNow() }
    }

    func startAudio() {
        io.bufferFrames = UInt32(bufferFrames)
        io.outputUID = outputUID
        io.inputUID = inputUID
        io.start()
        refreshAudio()
    }

    private func refreshAudio() {
        // A sound card with another rate: the plug-ins are set up again for it.
        if io.sampleRate > 0, io.sampleRate != pluginRate {
            if pluginRate > 0 { plugins.resample(io.sampleRate) }
            pluginRate = io.sampleRate
        }
        devices = AudioDevices.all()
        audioRunning = io.running
        audioError = io.lastError ?? ""
        cueAvailable = io.cueAvailable
        let ms = Double(io.actualBuffer) / io.sampleRate * 1000
        audioSummary = io.running ? "\(io.outputName) · \(Int(io.sampleRate / 1000)) kHz · \(io.actualBuffer) samples (\(String(format: "%.1f", ms)) ms)" : "Audio off"
        if input.enabled && io.wantsInput { input.message = io.inputName }
    }

    // MARK: The show and switches scripts flip

    /// Starts the built-in show from its file, or stops it if it is running.
    func toggleShow(_ name: String = DefaultScripts.showName) {
        if engine.isRunning(name) {
            engine.stop(name)
            tutor.clear()
            return
        }
        // One of the two at a time: both take the whole surface.
        for other in [DefaultScripts.showName, DefaultScripts.tutorialName] where engine.isRunning(other) { engine.stop(other) }
        // The tutorial is about what it writes on the screen: it turns the captions on.
        if name == DefaultScripts.tutorialName { tutor.guiding = true }
        scripts.open(name)
        scripts.run()
        tab = .code
    }

    private func flip(_ t: Trigger, _ current: Bool, _ on: Bool) {
        if current != on { t.press(); t.release() }
    }

    func setArp(_ on: Bool) { flip(synth.arp, synth.engine.params.arpOn, on) }
    func setLatch(_ on: Bool) { flip(synth.latch, synth.engine.params.arpLatch, on) }
    func setSlot(_ unit: Int, _ index: Int, on: Bool) { flip(fx[unit].slots[index].on, fx[unit].unit.slots[index].on, on) }
    func setPower(_ unit: Int, on: Bool) { flip(fx[unit].power, fx[unit].unit.on, on) }

    // MARK: Input

    func setInputEnabled(_ on: Bool) {
        guard on else {
            io.wantsInput = false
            input.enabled = false
            input.message = ""
            startAudio()
            return
        }
        let open = { [unowned self] in
            self.io.wantsInput = true
            self.input.enabled = true
            self.startAudio()
        }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: open()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { ok in
                DispatchQueue.main.async {
                    if ok { open() } else { self.input.message = "Microphone access was not given" }
                }
            }
        default:
            input.message = "Allow Puls in System Settings › Privacy › Microphone"
        }
    }

    // MARK: Recording

    private func toggleRecording() {
        if mixer.recorder.recording {
            mixer.recorder.stop()
            recording = false
            tutor.show("Recording finished: Music › Puls › " + (recordPath as NSString).lastPathComponent, target: "master.rec", seconds: 6)
        } else if let url = try? mixer.recorder.start(sampleRate: io.sampleRate) {
            recordPath = url.path
            recording = true
            tutor.show("Recording started: everything that comes out is being recorded. Press REC again to finish.", target: "master.rec", seconds: 4)
        }
        record.isOn = recording
    }

    /// Tap tempo for when no deck is playing: the arpeggiator and synced effects follow it.
    func tapTempo() {
        let now = Date().timeIntervalSinceReferenceDate
        if let last = bpmTaps.last, now - last > 2 { bpmTaps.removeAll() }
        bpmTaps.append(now)
        if bpmTaps.count > 6 { bpmTaps.removeFirst() }
        guard bpmTaps.count >= 3 else { return }
        let bpm = 60 / ((bpmTaps.last! - bpmTaps.first!) / Double(bpmTaps.count - 1))
        setManualBPM(bpm.rounded())
    }

    func setManualBPM(_ v: Double) {
        manualBPM = min(220, max(50, v))
        mixer.manualBPM = manualBPM
    }

    // MARK: Session

    func saveSoon() { dirty = true }

    func saveNow() {
        var s = Session()
        for (id, p) in Registry.shared.params where !p.transient { s.params[id] = p.value }
        s.midi = midi.bindings
        s.folders = library.folders.map(\.path)
        s.buffer = bufferFrames
        s.outputUID = outputUID
        s.inputUID = inputUID
        s.fxTypes = fx.map { $0.slots.map { $0.type.rawValue } }
        s.fxAssign = strips.map(\.fxAssign)
        s.inputKind = input.kind.rawValue
        s.inputSource = input.source
        s.scene = stage.scene
        s.mods = stage.macros.map(\.mods)
        s.waves = [synth.wave1, synth.wave2]
        s.preset = synth.preset
        s.keylock = decks.map(\.keylock)
        s.quantize = decks.map(\.quantize)
        s.xfSides = strips.map(\.xfSide)
        s.padSamples = pads.samplePaths
        s.padVariants = pads.variants
        s.plugins = plugins.saved
        s.padGrid = pads.grid
        s.seq = seq.state
        s.padMode = pads.mode.rawValue
        s.padRepeat = pads.repeatRate
        store.save(s)
        dirty = false
        lastSave = Date()
    }

    private func restore() {
        guard let s = store.loadSession() else { return }
        for (ui, types) in s.fxTypes.enumerated() where ui < fx.count {
            for (si, raw) in types.enumerated() where si < fx[ui].slots.count {
                if let t = FXType(rawValue: raw) { fx[ui].slots[si].setType(t, keepAmount: true) }
            }
        }
        for (id, v) in s.params { Registry.shared.params[id]?.set(v, quiet: true) }
        for (ci, a) in s.fxAssign.enumerated() where ci < strips.count {
            for (u, on) in a.enumerated() where u < fx.count { strips[ci].setFX(u, on) }
        }
        for (ci, side) in s.xfSides.enumerated() where ci < strips.count { strips[ci].setSide(side) }
        midi.setBindings(s.midi)
        library.folders = s.folders.map { URL(fileURLWithPath: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
        bufferFrames = s.buffer
        outputUID = s.outputUID
        inputUID = s.inputUID
        input.kind = InputKind(rawValue: s.inputKind) ?? .guitar
        input.strip.kind = input.kind
        input.setSource(s.inputSource)
        stage.scene = min(StageModel.sceneNames.count - 1, max(0, s.scene))
        for (i, mods) in s.mods.enumerated() where i < stage.macros.count && mods.count == 2 { stage.macros[i].mods = mods }
        synth.setWave(0, s.waves.first ?? 0)
        synth.setWave(1, s.waves.last ?? 0)
        synth.preset = s.preset
        for (i, d) in decks.enumerated() {
            if i < s.keylock.count { d.keylock = s.keylock[i]; d.deck.keylock = d.keylock }
            if i < s.quantize.count { d.quantize = s.quantize[i] }
        }
        // A session from before there were patterns kept one bar of steps: it becomes pattern A.
        if let saved = s.seq { seq.state = saved }
        else if s.padGrid.count == DrumMachine.padCount * DrumMachine.stepCount { pads.grid = s.padGrid }
        pads.mode = PadsModel.Mode(rawValue: s.padMode) ?? .drum
        if pads.mode == .cue { pads.mode = .drum }
        pads.setRepeat(rate: min(3, max(0, s.padRepeat)))
        plugins.restore(s.plugins)
        if s.padVariants.count == DrumMachine.padCount { pads.variants = s.padVariants }
        for (i, path) in s.padSamples.enumerated() where i < DrumMachine.padCount && !path.isEmpty && FileManager.default.fileExists(atPath: path) {
            pads.load(URL(fileURLWithPath: path), on: i)
        }
        dirty = false
    }

    /// Loads a track on a deck; with no deck given, on the one that is not playing.
    func load(_ url: URL, deck: Int? = nil) {
        let target = deck ?? (decks[0].playing && !decks[1].playing ? 1 : (decks[0].loaded && !decks[1].loaded ? 1 : 0))
        decks[target].load(url)
    }
}
