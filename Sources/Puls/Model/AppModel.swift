import Foundation
import AVFoundation
import AppKit
import QuartzCore
import Observation

private func dbText(_ db: Float) -> String { db <= -35 ? "KILL" : String(format: "%+.1f dB", db) }

/// One out of the mixer as the performer sees it: a channel strip. The first five (A, B, SYNTH,
/// INPUT, PAD) are always there; more are added and removed.
@Observable
final class StripModel: Identifiable {
    /// The strip's place in the mixer, 0...11.
    let index: Int
    /// The part of its controls' ids that names it: `mixer.<key>.fader`. Never changes.
    let key: String
    /// What the strip is called on screen; an added out can be renamed.
    var name: String
    let zone: Zone
    var xfSide: Int
    var fxAssign = [Bool](repeating: false, count: 4)
    /// An out that was added can be removed again; the first five stay.
    var removable: Bool { index >= Mixer.channelCount }
    var id: Int { index }

    @ObservationIgnored let gain: Param
    @ObservationIgnored let hi: Param
    @ObservationIgnored let mid: Param
    @ObservationIgnored let lo: Param
    @ObservationIgnored let filter: Param
    @ObservationIgnored let fader: Param
    @ObservationIgnored private(set) var cue: Trigger!
    @ObservationIgnored private(set) var solo: Trigger!
    @ObservationIgnored private(set) var fxButtons: [Trigger] = []
    @ObservationIgnored let strip: ChannelStrip
    @ObservationIgnored private let units: [FXUnit]

    static let firstKeys = ["a", "b", "synth", "input", "pad"]

    init(index: Int, mixer: Mixer, name: String? = nil) {
        self.index = index
        strip = mixer.strips[index]
        units = mixer.fx
        let first = index < Mixer.channelCount
        key = first ? StripModel.firstKeys[index] : "out\(index + 1)"
        self.name = name ?? (first ? key.uppercased() : "OUT \(index + 1)")
        zone = first ? [.deckA, .deckB, .synth, .input, .pads][index] : .mixer
        xfSide = strip.xfSide
        let p = "mixer.\(key)"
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
        solo = Trigger("\(p).solo", "SOLO", zone) { [unowned self] in self.setSolo(!self.strip.solo) }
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

    /// Soloed, this out and the other soloed ones are all the master plays. Not kept with the session:
    /// a solo is a moment of the set, and an app opened with everything else silent would seem broken.
    func setSolo(_ on: Bool) {
        strip.solo = on
        solo.isOn = on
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
        amount = Param("\(p).amount", "AMOUNT", zone, unit.slots[slot].amount, text: { [unowned self] v in self.type.amountText(v) }) { [unowned self] v in self.unit.slots[self.slot].amount = v }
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
        // A filter and an EQ do nothing in the middle: they start there. A limiter starts with no gain and its
        // ceiling at the top, so choosing it changes nothing until it is turned. The others start a little in.
        if !keepAmount {
            let start: Float = switch t {
            case .filter, .eq, .duck, .scatter: 0.5
            case .limiter: 0
            case .brake, .reverse, .freeze: 1
            case .vowel: 0.9
            case .wah, .talk, .wobble, .strings, .orbit: 0.7
            default: 0.35
            }
            amount.set(start, quiet: true)
            // The strings are tuned to the note the pads start on.
            if t == .strings { param.set((Float(((AppModel.shared.pads.noteRoot % 12) + 12) % 12) + 0.5) / 12, quiet: true) }
            if t == .limiter { param.set(1, quiet: true) }
            if t == .vowel { param.set(0, quiet: true) }
            if t == .brake { param.set(4.5 / 7, quiet: true) }   // one bar
        }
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

/// Something that is played with notes, as the performer sees it: a Puls synth with its own
/// settings, or a plug-in in its place. Each goes to an out of the mixer.
@Observable
final class InstrumentModel: Identifiable {
    /// Its place in the mixer, 0...7. The first is always there.
    let index: Int
    var name: String
    /// The out (the strip's place) its sound goes to.
    var out: Int
    let synth: SynthModel
    /// The drum kit it is, when it is one: its notes strike these drums instead of sounding on the synth.
    let kit: KitModel?
    var id: Int { index }
    var removable: Bool { index > 0 }
    /// The id its plug-in is kept under in `PluginsModel`.
    var pluginSlot: String { "inst\(index)" }

    init(index: Int, engine: Synth, name: String? = nil, out: Int = Mixer.synthCh, kit: DrumMachine? = nil) {
        self.index = index
        self.kit = kit.map { KitModel(index: index, machine: $0) }
        self.name = name ?? "SYNTH \(index + 1)"
        self.out = out
        synth = SynthModel(engine: engine, index: index)
    }
}

/// The synth panel: every knob, the selectors, the presets and the notes being held.
@Observable
final class SynthModel {
    static let waveNames = ["SAW", "SQR", "TRI", "SIN", "WT"]
    static let arpModes = ["UP", "DOWN", "UP-DN", "RND"]

    struct Preset {
        let name: String
        let waves: [Int]
        let values: [String: Float]
    }

    var wave1 = 0
    var wave2 = 0
    /// The block shows the second page of the sound: tables, FM, the second LFO and the modulation.
    var deep = false
    var arpMode = 0
    var arpRate = 2
    var arpOctaves = 1
    var octave = 0
    var preset = 0
    /// The performer's own preset it was given last, while that is what it wears.
    var own: String?
    @ObservationIgnored let engine: Synth
    @ObservationIgnored private(set) var knobs: [String: Param] = [:]
    @ObservationIgnored private(set) var arp: Trigger!
    @ObservationIgnored private(set) var latch: Trigger!
    @ObservationIgnored private var held: [Int: Int] = [:]

    private static func time(_ v: Float, _ lo: Float, _ hi: Float) -> Float { lo * powf(hi / lo, v) }
    private static func timeText(_ s: Float) -> String { s < 1 ? "\(Int(s * 1000)) ms" : String(format: "%.1f s", s) }

    /// The instrument this is the synth of: 0 for the first, whose controls are `synth.*`; the
    /// others' are `synth2.*`, `synth3.*`.
    let index: Int
    static func prefix(_ index: Int) -> String { index == 0 ? "synth" : "synth\(index + 1)" }

    init(engine: Synth, index: Int = 0) {
        self.engine = engine
        self.index = index
        let prefix = SynthModel.prefix(index)
        let p = engine.params
        func knob(_ key: String, _ name: String, _ def: Float, bipolar: Bool = false,
                  text: @escaping (Float) -> String = { "\(Int(($0 * 100).rounded()))" }, _ apply: @escaping (Float) -> Void) {
            let k = Param("\(prefix).\(key)", name, .synth, def, bipolar: bipolar, text: text, apply: apply)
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
        knob("drive", "DRIVE", 0) { p.drive = $0 }
        knob("analog", "ANALOG", 0.3) { p.analog = $0 }
        knob("table1", "TABLE 1", 0, text: { WaveBank.names[WaveBank.index($0, WaveBank.names.count)] }) { p.table1 = WaveBank.index($0, WaveBank.names.count) }
        knob("table2", "TABLE 2", 0, text: { WaveBank.names[WaveBank.index($0, WaveBank.names.count)] }) { p.table2 = WaveBank.index($0, WaveBank.names.count) }
        knob("pos1", "POS 1", 0) { p.pos1 = $0 }
        knob("pos2", "POS 2", 0) { p.pos2 = $0 }
        knob("fm", "FM", 0) { p.fm = $0 }
        knob("chorus", "CHORUS", 0) { p.chorus = $0 }
        knob("lfoShape", "LFO 1", 0, text: { SynthMod.shapes[WaveBank.index($0, SynthMod.shapes.count)] }) { p.lfoShape = WaveBank.index($0, SynthMod.shapes.count) }
        knob("lfo2Shape", "LFO 2", 0, text: { SynthMod.shapes[WaveBank.index($0, SynthMod.shapes.count)] }) { p.lfo2Shape = WaveBank.index($0, SynthMod.shapes.count) }
        knob("lfo2Rate", "RATE 2", 0.4, text: { v in p.lfoSynced ? Synth.lfoDivisions[Synth.lfoDivision(v)].name : String(format: "%.1f Hz", 0.05 * powf(400, v)) }) { v in
            p.lfo2Rate = 0.05 * powf(400, v)
            p.lfo2Beats = Synth.lfoDivisions[Synth.lfoDivision(v)].beats
        }
        for i in 0..<SynthMod.slots {
            knob("m\(i + 1)src", "MOD \(i + 1) FROM", 0, text: { SynthMod.sources[WaveBank.index($0, SynthMod.sources.count)] }) { p.mods[i].source = WaveBank.index($0, SynthMod.sources.count) }
            knob("m\(i + 1)dst", "MOD \(i + 1) TO", WaveBank.value(8), text: { SynthMod.targets[WaveBank.index($0, SynthMod.targets.count)] }) { p.mods[i].target = WaveBank.index($0, SynthMod.targets.count) }
            knob("m\(i + 1)amt", "MOD \(i + 1)", 0.5, bipolar: true, text: { String(format: "%+d", Int((($0 - 0.5) * 200).rounded())) }) { p.mods[i].amount = abs($0 - 0.5) < 0.004 ? 0 : ($0 - 0.5) * 2 }
        }
        knob("ftype", "FILTER TYPE", 0, text: { SynthFilter.names[SynthFilter.kind($0)] }) { p.filterKind = SynthFilter.kind($0) }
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
        // RATE is in hertz while the LFO runs freely, and a length of the bar while it is synced.
        knob("lfoRate", "RATE", 0.75, text: { v in p.lfoSynced ? Synth.lfoDivisions[Synth.lfoDivision(v)].name : String(format: "%.1f Hz", 0.05 * powf(400, v)) }) { v in
            p.lfoRate = 0.05 * powf(400, v)
            p.lfoBeats = Synth.lfoDivisions[Synth.lfoDivision(v)].beats
        }
        knob("lfoSync", "SYNC", 0, text: { $0 > 0.5 ? "SYNC" : "FREE" }) { p.lfoSynced = $0 > 0.5 }
        knob("lfoPitch", "→PITCH", 0) { p.lfoPitch = $0 }
        knob("lfoCut", "→CUT", 0) { p.lfoCutoff = $0 }
        knob("glide", "GLIDE", 0, text: { SynthModel.timeText($0 * $0) }) { p.glide = $0 * $0 }
        knob("body", "BODY", 0) { p.body = $0 }
        knob("volume", "VOLUME", 0.7) { p.volume = $0 }
        arp = Trigger("\(prefix).arp", "ARP", .synth) { [unowned self] in
            p.arpOn.toggle()
            self.arp.isOn = p.arpOn
            // The arpeggiator takes notes as they are struck: what the pads are already holding on this
            // instrument is struck again, so it joins in (or leaves) at once.
            AppModel.shared.pads.restrike(instrument: self.index)
        }
        latch = Trigger("\(prefix).latch", "LATCH", .synth) { [unowned self] in
            p.arpLatch.toggle()
            self.latch.isOn = p.arpLatch
            if !p.arpLatch { self.engine.allNotesOff() }
        }
    }

    func setWave(_ osc: Int, _ w: Int) {
        let w = min(SynthModel.waveNames.count - 1, max(0, w))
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
    /// Tells the engine which notes a hand holds, so a note the sequencer ends does not end the hand's.
    private func handsChanged() {
        var low: UInt64 = 0, high: UInt64 = 0
        for note in held.values { if note < 64 { low |= 1 << UInt64(note) } else { high |= 1 << UInt64(note - 64) } }
        engine.handLow = low; engine.handHigh = high
    }

    /// The keys held now and their notes.
    var heldKeys: [Int: Int] { held }

    func noteDown(key: Int, note: Int, velocity: Float = 0.85) {
        guard held[key] == nil, note >= 0, note <= 127 else { return }
        // On a drum kit every key is one of its sixteen drums, written where the sequencer has its row.
        let note = AppModel.shared.instrument(index)?.kit == nil ? note : DrumMachine.note(ofPad: DrumMachine.pad(ofNote: note))
        held[key] = note
        handsChanged()
        engine.noteOn(note, velocity: velocity)
        AppModel.shared.seq.noteDown(note, velocity: velocity, instrument: index)
        if TakeModel.listening { AppModel.shared.takes.note(true, instrument: index, key: key, note: note, velocity: velocity) }
    }

    func noteUp(key: Int) {
        guard let note = held.removeValue(forKey: key) else { return }
        handsChanged()
        engine.noteOff(note)
        AppModel.shared.seq.noteUp(note)
        if TakeModel.listening { AppModel.shared.takes.note(false, instrument: index, key: key, note: note) }
    }

    /// Lets every held key go: the keyboard is being handed to another instrument.
    func releaseAll() {
        for (key, note) in held {
            engine.noteOff(note); AppModel.shared.seq.noteUp(note)
            if TakeModel.listening { AppModel.shared.takes.note(false, instrument: index, key: key, note: note) }
        }
        held = [:]
        handsChanged()
    }

    /// Lets go of what the keyboard holds (the computer's keys, the screen keyboard), and leaves what the
    /// pads and keypads hold: their notes go on sounding when the keyboard is handed to another instrument.
    func releaseKeyboard() {
        for (key, note) in held where key < SynthModel.padKeys {
            engine.noteOff(note); AppModel.shared.seq.noteUp(note)
            if TakeModel.listening { AppModel.shared.takes.note(false, instrument: index, key: key, note: note) }
        }
        held = held.filter { $0.key >= SynthModel.padKeys }
        handsChanged()
    }

    /// Key ids from here up belong to the pads (20 000…) and the keypads (30 000…).
    static let padKeys = 20_000

    /// The key id used for the mouse or a finger on the screen keyboard.
    static let pointerKey = 10_000

    /// Sliding across the screen keyboard: let go of the last key and press the new one.
    func glide(to note: Int, velocity: Float) {
        if held[SynthModel.pointerKey] == note { return }
        noteUp(key: SynthModel.pointerKey)
        noteDown(key: SynthModel.pointerKey, note: note, velocity: velocity)
    }

    /// Adds a modulation to a preset's knobs: `slot` 1...6, from and to by their names on screen, −1...1.
    private static func mod(_ values: [String: Float], _ ways: (String, String, Float)...) -> [String: Float] {
        var v = values
        for (i, w) in ways.enumerated() {
            v["m\(i + 1)src"] = WaveBank.value(SynthMod.sources.firstIndex(of: w.0) ?? 0)
            v["m\(i + 1)dst"] = WaveBank.value(SynthMod.targets.firstIndex(of: w.1) ?? 8)
            v["m\(i + 1)amt"] = 0.5 + w.2 / 2
        }
        return v
    }
    private static func table(_ name: String) -> Float { WaveBank.value(WaveBank.names.firstIndex(of: name) ?? 0) }
    private static func semi(_ n: Float) -> Float { 0.5 + n / 48 }
    /// Where the menu says what comes next.
    static let presetGroups: [(from: Int, name: String)] = [(0, "Basics"), (8, "Analog"), (15, "FM"), (18, "Wavetable")]

    static let presets: [Preset] = [
        Preset(name: "Init", waves: [0, 0], values: [:]),
        Preset(name: "Analog Bass", waves: [0, 1], values: ["mix": 0.35, "semi": 0.25, "sub": 0.6, "cutoff": 0.32, "reso": 0.3, "env": 0.5, "fd": 0.45, "fs": 0.1, "as": 0.9, "ar": 0.25, "detune": 0.1]),
        Preset(name: "Acid", waves: [0, 0], values: ["mix": 0, "sub": 0, "cutoff": 0.3, "reso": 0.82, "env": 0.62, "fd": 0.4, "fs": 0.05, "as": 1, "ar": 0.2, "glide": 0.3, "key": 0.3]),
        Preset(name: "Super Lead", waves: [0, 0], values: ["unison": 1, "spread": 0.6, "detune": 0.3, "cutoff": 0.72, "reso": 0.15, "env": 0.2, "as": 0.85, "ar": 0.45, "sub": 0.15, "lfoPitch": 0.08]),
        Preset(name: "Pad", waves: [0, 2], values: ["unison": 0.5, "spread": 0.55, "detune": 0.4, "cutoff": 0.45, "reso": 0.1, "env": 0.3, "fa": 0.7, "fd": 0.7, "fs": 0.6, "aa": 0.65, "as": 0.9, "ar": 0.75, "sub": 0.2, "lfoCut": 0.12, "lfoRate": 0.3]),
        Preset(name: "Pluck", waves: [1, 0], values: ["cutoff": 0.38, "reso": 0.35, "env": 0.7, "fd": 0.38, "fs": 0, "ad": 0.45, "as": 0, "ar": 0.4, "sub": 0.1, "detune": 0.2]),
        Preset(name: "Org", waves: [3, 2], values: ["semi": 0.75, "mix": 0.4, "cutoff": 0.8, "env": 0, "as": 1, "ar": 0.2, "sub": 0.4, "reso": 0]),
        Preset(name: "Reese", waves: [0, 0], values: ["detune": 0.7, "mix": 0.5, "sub": 0.5, "cutoff": 0.36, "reso": 0.2, "env": 0.1, "as": 1, "ar": 0.3, "unison": 0.25, "spread": 0.8, "lfoCut": 0.2, "lfoRate": 0.45]),
        // Analog.
        Preset(name: "Ladder Bass", waves: [0, 1], values: ["mix": 0.42, "semi": semi(0), "detune": 0.12, "sub": 0.45, "cutoff": 0.24, "reso": 0.42, "drive": 0.45, "env": 0.42, "fa": 0.05, "fd": 0.48, "fs": 0.12, "as": 0.9, "ar": 0.3, "analog": 0.5]),
        Preset(name: "Chorus Pad", waves: [0, 1], values: mod(["mix": 0.5, "detune": 0.14, "pw": 0.4, "sub": 0.2, "cutoff": 0.46, "reso": 0.18, "env": 0.18, "fa": 0.72, "fd": 0.75, "fs": 0.7, "aa": 0.7, "as": 0.9, "ar": 0.8, "analog": 0.6, "chorus": 0.75, "lfoRate": 0.35, "lfo2Rate": 0.25], ("LFO 1", "PW", 0.5), ("LFO 2", "CUTOFF", 0.08))),
        Preset(name: "Brass", waves: [0, 0], values: mod(["detune": 0.18, "sub": 0.1, "cutoff": 0.34, "reso": 0.12, "env": 0.42, "fa": 0.55, "fd": 0.6, "fs": 0.62, "aa": 0.42, "as": 0.95, "ar": 0.45, "drive": 0.2, "analog": 0.6, "chorus": 0.25], ("VELO", "CUTOFF", 0.2), ("F ENV", "PITCH", -0.08))),
        Preset(name: "Soft Strings", waves: [0, 0], values: ["unison": 0.5, "spread": 0.5, "detune": 0.2, "sub": 0, "cutoff": 0.6, "reso": 0.05, "env": 0.1, "aa": 0.66, "as": 0.95, "ar": 0.72, "analog": 0.7, "chorus": 0.6, "lfoPitch": 0.06]),
        Preset(name: "Drift Lead", waves: [0, 1], values: ["mix": 0.4, "semi": semi(-12), "detune": 0.15, "sub": 0.15, "cutoff": 0.52, "reso": 0.35, "drive": 0.4, "env": 0.3, "fd": 0.6, "fs": 0.4, "as": 0.9, "ar": 0.4, "glide": 0.28, "analog": 0.7, "lfoPitch": 0.1]),
        Preset(name: "Wah Clav", waves: [1, 1], values: mod(["mix": 0.3, "semi": semi(12), "pw": 0.2, "sub": 0, "ftype": 2.0 / 3, "cutoff": 0.42, "reso": 0.45, "drive": 0.35, "env": 0.4, "fd": 0.42, "fs": 0.05, "ad": 0.55, "as": 0.25, "ar": 0.25], ("VELO", "CUTOFF", 0.25))),
        Preset(name: "Random Steps", waves: [1, 0], values: mod(["mix": 0.35, "semi": semi(12), "sub": 0.3, "cutoff": 0.45, "reso": 0.55, "env": 0.1, "as": 0.9, "ar": 0.35, "lfoSync": 1, "lfo2Rate": 12.0 / 14, "lfo2Shape": WaveBank.value(4), "drive": 0.25], ("LFO 2", "CUTOFF", 0.4), ("LFO 2", "PAN", 0.4))),
        // FM: oscillator 2 bends the phase of oscillator 1, its interval sets the colour.
        Preset(name: "E-Piano", waves: [3, 3], values: mod(["mix": 0, "semi": semi(0), "detune": 0.04, "sub": 0, "fm": 0.12, "cutoff": 0.86, "reso": 0, "env": 0, "fd": 0.6, "fs": 0.1, "ad": 0.82, "as": 0.12, "ar": 0.5, "chorus": 0.45, "analog": 0.2, "lfo2Rate": 0.75], ("F ENV", "FM", 0.26), ("VELO", "FM", 0.16), ("LFO 2", "PAN", 0.35))),
        Preset(name: "FM Bell", waves: [3, 3], values: mod(["mix": 0.08, "semi": semi(19), "detune": 0.3, "sub": 0, "fm": 0.1, "cutoff": 1, "reso": 0, "env": 0, "fd": 0.78, "fs": 0, "ad": 0.88, "as": 0, "ar": 0.8, "chorus": 0.3, "analog": 0.1], ("F ENV", "FM", 0.5), ("RANDOM", "PAN", 0.5))),
        Preset(name: "FM Bass", waves: [3, 3], values: mod(["mix": 0, "semi": semi(0), "detune": 0, "sub": 0.35, "fm": 0.16, "cutoff": 0.7, "reso": 0.05, "env": 0.1, "drive": 0.3, "fd": 0.42, "fs": 0.1, "as": 0.85, "ar": 0.25, "analog": 0.15], ("F ENV", "FM", 0.5), ("VELO", "FM", 0.15))),
        // Wavetable: a position that moves.
        Preset(name: "Sync Lead", waves: [4, 0], values: mod(["mix": 0.2, "table1": table("SYNC"), "pos1": 0.15, "sub": 0.1, "cutoff": 0.78, "reso": 0.1, "env": 0.1, "fd": 0.68, "fs": 0.15, "as": 0.9, "ar": 0.4, "glide": 0.2, "drive": 0.25, "lfoPitch": 0.08], ("F ENV", "POS 1", 0.7), ("WHEEL", "POS 1", 0.6))),
        Preset(name: "Vowel Choir", waves: [4, 4], values: mod(["mix": 0.5, "table1": table("VOICE"), "table2": table("VOICE"), "pos1": 0.1, "pos2": 0.4, "detune": 0.2, "unison": 0.25, "sub": 0.1, "cutoff": 0.75, "reso": 0, "env": 0, "aa": 0.6, "as": 0.95, "ar": 0.7, "chorus": 0.6, "analog": 0.6, "lfo2Rate": 0.2, "lfoPitch": 0.08], ("LFO 2", "POS 1", 0.4), ("LFO 2", "POS 2", -0.4))),
        Preset(name: "Glass Keys", waves: [4, 3], values: mod(["mix": 0.35, "table1": table("GLASS"), "pos1": 0.25, "semi": semi(12), "sub": 0.05, "cutoff": 0.85, "reso": 0, "env": 0.1, "fd": 0.65, "fs": 0.1, "ad": 0.8, "as": 0.1, "ar": 0.7, "chorus": 0.5], ("F ENV", "POS 1", 0.45), ("VELO", "POS 1", 0.2), ("RANDOM", "PAN", 0.4))),
        Preset(name: "Growl Bass", waves: [4, 0], values: mod(["mix": 0.25, "table1": table("GROWL"), "pos1": 0.4, "sub": 0.55, "cutoff": 0.55, "reso": 0.25, "drive": 0.5, "env": 0.1, "as": 1, "ar": 0.2, "lfoSync": 1, "lfoRate": 10.0 / 14, "lfoShape": 0], ("LFO 1", "POS 1", 0.6), ("LFO 1", "CUTOFF", 0.2))),
        Preset(name: "Drawbars", waves: [4, 3], values: mod(["mix": 0.15, "table1": table("ORGAN"), "pos1": 0.45, "semi": semi(0), "detune": 0, "sub": 0.35, "cutoff": 0.88, "reso": 0, "env": 0, "aa": 0.03, "as": 1, "ar": 0.15, "drive": 0.35, "chorus": 0.8, "lfoRate": 0.8], ("WHEEL", "POS 1", 0.5))),
        Preset(name: "Moving Air", waves: [4, 4], values: mod(["mix": 0.5, "table1": table("MORPH"), "table2": table("PULSE"), "pos1": 0.3, "pos2": 0.3, "semi": semi(12), "detune": 0.25, "unison": 0.5, "spread": 0.7, "noise": 0.05, "cutoff": 0.55, "reso": 0.2, "env": 0.1, "aa": 0.75, "as": 0.95, "ar": 0.85, "chorus": 0.6, "analog": 0.7, "lfoRate": 0.15, "lfo2Rate": 0.22, "lfoCut": 0.15], ("LFO 1", "POS 1", 0.5), ("LFO 2", "POS 2", 0.6), ("LFO 2", "PAN", 0.25))),
    ]

    func apply(preset i: Int) {
        guard SynthModel.presets.indices.contains(i) else { return }
        preset = i
        own = nil
        let ps = SynthModel.presets[i]
        for (key, knob) in knobs where key != "volume" { knob.set(ps.values[key] ?? knob.def, quiet: true) }
        setWave(0, ps.waves[0])
        setWave(1, ps.waves[1])
    }
}

/// The instrument input panel.
@Observable
final class InputModel: Identifiable {
    /// Its place among the input strips, 0...3. The first is always there; its controls are
    /// `input.*`, the others' `input2.*`, `input3.*`.
    let index: Int
    var name: String
    var kind: InputKind = .guitar
    /// The input of the sound card it listens to (0 is the first).
    var source = 0
    var enabled = false
    var message = ""
    /// The out its sound goes to.
    var out = Mixer.inputCh
    var id: Int { index }
    var removable: Bool { index > 0 }
    @ObservationIgnored let strip: InputStrip
    @ObservationIgnored let trim: Param
    @ObservationIgnored let gate: Param
    @ObservationIgnored let comp: Param
    @ObservationIgnored let drive: Param
    @ObservationIgnored let tone: Param
    @ObservationIgnored private(set) var monitor: Trigger!
    @ObservationIgnored private(set) var loopKey: Trigger!

    // MARK: The loop
    // What the input plays is recorded for a few bars and goes round on the sequencer's bars: a
    // channel of the sequencer like the drums and the note lanes. Each pattern has its own loop.

    /// What the loop recorder is doing, for the screen. Kept current by the app's tick.
    var loop = Looper.Status()
    /// How many bars the next recording takes.
    var loopBars = 2
    @ObservationIgnored var looper: Looper { AppModel.shared.mixer.loopers[index] }
    /// The pattern whose loop sounds and is recorded: the one that is playing.
    private var loopSlot: Int { AppModel.shared.mixer.drums.pattern }
    var hasLoop: Bool { loop.has[loopSlot] }

    /// The one key of the looper. Nothing recorded: waits for the bar line and records. Waiting or
    /// recording: calls it off. A loop playing: lays more on top until pressed again.
    func loopPress() {
        let app = AppModel.shared
        switch looper.status(transport: app.mixer.transport).phase {
        case .armed, .recording: looper.cancel(); began = false
        case .overdub: looper.setOverdub(false); began = false
        case .idle:
            if looper.status(transport: app.mixer.transport).has[loopSlot] {
                keepUndo()
                if !app.pads.running { app.seq.start(countIn: 4) }
                looper.setOverdub(true)
                began = true
            } else { loopRecord() }
        }
        Log.write("input \(name): \(looper.status(transport: app.mixer.transport).phase)  pattern \(loopSlot + 1)")
        refreshLoop()
    }

    /// Records a new loop into the playing pattern, replacing the one there. The sequencer is
    /// started if it stands still: a loop is recorded against its bars.
    func loopRecord() {
        let app = AppModel.shared
        keepUndo()
        // Standing still, a bar is counted in; the recording begins with the pattern.
        let first = app.pads.running ? nil : Double(app.seq.start(countIn: 4)) / 4
        looper.arm(slot: loopSlot, bars: loopBars, transport: app.mixer.transport, beatsPerSample: app.mixer.clock.beatsPerSample, at: first)
        began = true
        refreshLoop()
    }

    // MARK: From the pads
    // With the pads on an input, REC records its loop while the pads go on playing the drums.

    /// The loop as it was before the last recording, layer or emptying.
    @ObservationIgnored private var before: (slot: Int, loop: (left: [Float], right: [Float], bars: Int)?)?
    /// The last press of the key began something, so a hold has it to take back.
    @ObservationIgnored private var began = false
    /// The loop was emptied last: PLAY held brings it back even from a standstill.
    @ObservationIgnored private(set) var justCleared = false
    /// Why a press could not record, for the top bar.
    @ObservationIgnored private(set) var closedUntil = 0.0
    var canUndoLoop: Bool { before != nil }

    private func keepUndo() { before = (loopSlot, looper.copy(slot: loopSlot)); justCleared = false }

    func recordPressed() {
        let app = AppModel.shared
        if !enabled, !Host.testing {
            // The first press opens the input; the first time ever macOS asks for the microphone.
            app.setInputEnabled(true)
            guard enabled else { closedUntil = CACurrentMediaTime() + 3; Log.write("input \(name): closed, \(message)"); return }
        }
        loopPress()
    }

    /// The loop goes back to what it was before the last change.
    func undoLoop() {
        guard let was = before else { return }
        before = nil; began = false; justCleared = false
        looper.cancel()
        Log.write("input \(name): UNDO, pattern \(was.slot + 1)")
        if let loop = was.loop {
            looper.load(slot: was.slot, left: loop.left, right: loop.right, bars: loop.bars, playing: true)
            saveLoop(slot: was.slot)
            refreshLoop()
            AppModel.shared.saveSoon()
        } else { clearLoop(slot: was.slot) }
    }

    /// The press before a hold is taken back.
    func takeBack() { if began { undoLoop() } }

    func emptyLoop() {
        keepUndo()
        clearLoop()
        justCleared = true
        Log.write("input \(name): emptied, pattern \(loopSlot + 1)")
    }

    /// The top bar's sign while the loop is recorded.
    func sign(at beat: Double) -> (text: String, light: Double, done: Double?)? {
        if CACurrentMediaTime() < closedUntil { return ("NO INPUT", 0.2, nil) }
        switch loop.phase {
        case .idle: return nil
        case .armed: return ("REC IN \(max(1, Int(loop.beatsLeft.rounded(.up))))", beat - beat.rounded(.down) < 0.5 ? 1 : 0.2, nil)
        case .recording: return ("REC", 1, 1 - loop.beatsLeft / Double(max(1, loop.bars[loop.slot]) * 4))
        case .overdub: return ("OVERDUB", 1, nil)
        }
    }

    /// The knobs of a device while the pads are on this input.
    func param(ofKnob id: String) -> Param? {
        switch id {
        case "hand.1": tone
        case "hand.2": trim
        case "hand.3": comp
        case "hand.4": drive
        case "hand.rate": gate
        case "hand.level": AppModel.shared.strip(at: out)?.fader
        default: nil
        }
    }

    func setLoopPlaying(_ on: Bool, slot: Int? = nil) {
        looper.setPlaying(on, slot: slot ?? loopSlot)
        refreshLoop()
        AppModel.shared.saveSoon()
    }

    func clearLoop(slot: Int? = nil) {
        let s = slot ?? loopSlot
        looper.clear(slot: s)
        try? FileManager.default.removeItem(at: InputModel.loopFile(index, s))
        refreshLoop()
        AppModel.shared.saveSoon()
    }

    func refreshLoop() {
        let mixer = AppModel.shared.mixer
        let now = looper.status(transport: mixer.transportReset ? mixer.transportStart : mixer.transport)
        if now != loop { loop = now }
        loopKey?.isOn = now.phase != .idle
    }

    static func loopFile(_ input: Int, _ slot: Int) -> URL {
        AppModel.shared.store.folder("Donguler").appendingPathComponent("input\(input + 1)-\(Sequencer.patternNames[min(3, max(0, slot))]).wav")
    }

    /// Loop files are written one after another; a project waits for them before it copies them.
    static let loopWrites = DispatchQueue(label: "puls.loops", qos: .utility)

    /// Writes a pattern's loop to its file, off the main thread.
    func saveLoop(slot: Int) {
        guard let copy = looper.copy(slot: slot) else { return }
        let url = InputModel.loopFile(index, slot), rate = AppModel.shared.mixer.sr
        InputModel.loopWrites.async {
            let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2,
                                           AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false]
            try? FileManager.default.removeItem(at: url)
            guard let file = try? AVAudioFile(forWriting: url, settings: settings),
                  let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(copy.left.count)),
                  let ch = buf.floatChannelData else { return }
            copy.left.withUnsafeBufferPointer { memcpy(ch[0], $0.baseAddress!, copy.left.count * 4) }
            copy.right.withUnsafeBufferPointer { memcpy(ch[1], $0.baseAddress!, copy.right.count * 4) }
            buf.frameLength = AVAudioFrameCount(copy.left.count)
            try? file.write(from: buf)
        }
    }

    /// Brings a saved loop back from its file.
    func restoreLoop(_ saved: SavedLoop) {
        guard saved.slot >= 0, saved.slot < Looper.slots,
              let file = try? AVAudioFile(forReading: InputModel.loopFile(index, saved.slot)), file.length >= 64, file.length < 48_000 * 120,
              let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: buf)) != nil, let ch = buf.floatChannelData else { return }
        let count = Int(buf.frameLength)
        let left = Array(UnsafeBufferPointer(start: ch[0], count: count))
        let right = file.processingFormat.channelCount > 1 ? Array(UnsafeBufferPointer(start: ch[1], count: count)) : left
        looper.load(slot: saved.slot, left: left, right: right, bars: saved.bars, playing: saved.on)
        refreshLoop()
    }

    static func prefix(_ index: Int) -> String { index == 0 ? "input" : "input\(index + 1)" }

    init(strip: InputStrip, index: Int = 0, name: String? = nil) {
        self.strip = strip
        self.index = index
        self.name = name ?? (index == 0 ? "INPUT" : "INPUT \(index + 1)")
        let s = strip
        let p = InputModel.prefix(index)
        trim = Param("\(p).trim", "TRIM", .input, 12.0 / 42.0, text: { String(format: "%+.0f dB", -12 + $0 * 42) }) { s.trimDB = -12 + $0 * 42 }
        gate = Param("\(p).gate", "GATE", .input, 0.25) { s.gateAmount = $0 }
        comp = Param("\(p).comp", "COMP", .input, 0.3) { s.compAmount = $0 }
        drive = Param("\(p).drive", "DRIVE", .input, 0) { s.drive = $0 }
        tone = Param("\(p).tone", "TONE", .input, 0.5, bipolar: true) { s.tone = $0 }
        monitor = Trigger("\(p).monitor", "MONITOR", .input) { [unowned self] in
            self.strip.monitor.toggle()
            self.monitor.isOn = self.strip.monitor
        }
        loopKey = Trigger("\(p).loop", "LOOP", .input) { [unowned self] in self.loopPress() }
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
        source = max(0, min(Mixer.maxInputChannels - 1, s))
        strip.channel = source
        AppModel.shared.saveSoon()
    }
}

/// The whole instrument, wired together.
@Observable
final class AppModel {
    static let shared = AppModel()

    enum Tab: String, CaseIterable {
        case library = "LIBRARY", stage = "STAGE", code = "CODE", plugins = "ROUTING", midi = "MIDI", settings = "SETTINGS"
    }

    @ObservationIgnored let mixer: Mixer
    @ObservationIgnored let io: AudioIO
    @ObservationIgnored let store = Store()
    let midi = MIDIManager()
    let stage = StageModel()
    let library = Library()
    let snapshots = Snapshots()
    let projects = Projects()
    let scripts = ScriptFiles()
    let engine = ScriptEngine.shared
    let tutor = Tutor()
    let assistant = Assistant()
    let preview = Preview()
    let seq = Sequencer()
    let link = LinkModel()
    let layout = Arrangement()
    let plugins = PluginsModel()
    let presets = PresetsModel()
    let catcher = CatchModel()
    let takes = TakeModel()
    let listen = ListenModel()
    @ObservationIgnored private var pluginRate = 0.0
    /// The code panel can open large, over the decks, for writing.
    /// The code panel is open in its own window instead of the small tab.
    /// The piano keyboard in the synth panel. With the pads playing the instruments it can be put away:
    /// the panel's drawing of the sound takes its room. The computer keyboard plays either way.
    var keyboardShown = true
    /// The synth the WAVES window shows.
    var wavesOf = 0
    var codeExpanded = false { didSet { if codeExpanded != oldValue { CodeWindow.shared.sync(codeExpanded) } } }
    /// The computer keyboard is writing into a text field instead of playing the synth.
    var typing = false
    let decks: [DeckModel]
    /// The outs of the mixer, in the order of their places.
    private(set) var strips: [StripModel]
    let fx: [FXUnitModel]
    /// The first instrument's synth; every instrument's is in `instruments`.
    let synth: SynthModel
    private(set) var instruments: [InstrumentModel]
    /// Where the sources that are not instruments go (the place of an out): deck A, deck B, the input, the drums.
    private(set) var routes = [Mixer.deckA, Mixer.deckB, Mixer.inputCh, Mixer.padCh]
    static let routeNames = ["DECK A", "DECK B", "INPUT", "DRUMS"]
    /// The look of the surface in use: its place in `Skin.all`.
    private(set) var skin = 0

    /// Changes the look of the whole surface, and remembers it for the next time the app opens.
    func setSkin(_ index: Int, remember: Bool = true) {
        guard Skin.all.indices.contains(index) else { return }
        Theme.skin = Skin.all[index]
        skin = index
        if remember, !Host.testing { UserDefaults.standard.set(Skin.all[index].name, forKey: "puls.skin") }
    }

    /// The instrument the keyboard (computer and MIDI) plays.
    private(set) var keys = 0
    /// The instrument the main synth block shows and the input the main input block shows: with
    /// several of them the block has a page for each. (A block of its own can be added for any.)
    var synthPage = 0 { didSet { if synthPage != oldValue, instrument(synthPage) != nil { setKeys(synthPage); drumsInFront = false } } }
    var inputPage = 0
    /// Keypads beside the main pads: each plays an instrument of its own choice.
    private(set) var keypads: [KeypadModel] = []
    static let maxKeypads = 4

    /// Adds a keypad block: sixteen pads that play an instrument.
    @discardableResult
    func addKeypad(show: Bool = false) -> KeypadModel? {
        guard keypads.count < AppModel.maxKeypads else { return nil }
        let model = KeypadModel(index: keypads.count)
        model.target = keys
        keypads.append(model)
        if show { layout.open(.keypad(of: model.index)) }
        saveSoon()
        return model
    }

    /// Takes the last keypad away (they are numbered in the order they were added).
    func removeLastKeypad() {
        guard let last = keypads.last else { return }
        last.releaseAll()
        layout.forget(.keypad(of: last.index))
        keypads.removeLast()
        saveSoon()
    }

    /// The first input; every input is in `inputs`.
    let input: InputModel
    private(set) var inputs: [InputModel]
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
    @ObservationIgnored private(set) var frames = 0

    var tab: Tab = .library { didSet { if tab != oldValue, tabsInDrawer { drawerOpen = true } } }
    /// The drawer at the right edge: the tabs (library, stage, code, routing, MIDI, settings) once they
    /// are taken off the surface, so the whole surface is left to decks, instruments and pads.
    var drawerOpen = false
    var tabsInDrawer: Bool { !layout.shown.contains(.tabs) }
    static let drawerWidth: CGFloat = 440

    /// The instrument block follows the pads: turned to an instrument, the block shows that synth; turned
    /// to the drums, it shows the drums in the same place. One block for whatever the hand is on.
    var drumsInFront = false
    /// Off while the app tests itself, so a test that turns the pads does not take the synth panel away.
    var blockFollowsPads = !Host.underXCTest && !CommandLine.arguments.contains("--uitest") && !CommandLine.arguments.contains("--selftest")

    func padsWent(to target: PadsModel.Target) {
        // The sequencer turns to what the pads play: the same track on both.
        seq.padsWent(to: target)
        guard blockFollowsPads, layout.shown.contains(.synth) else { return }
        switch target {
        case .drums:
            drumsInFront = true
            // The drums are in the instrument block now: a drum block of their own beside it would say the same twice.
            if layout.shown.contains(.drums) { layout.close(.drums) }
        case .instrument(let index):
            drumsInFront = false
            // An instrument with a block of its own is already on the surface; the main block turns to the others.
            // A second kit looks the same in both, so the main block leaves it to its own block when that is open.
            if let hand = instrument(index), hand.kit == nil || !layout.shown.contains(.synth(of: index)) { synthPage = index }
        case .loops, .split, .fx, .stage, .input: break
        }
    }

    /// The blocks the pads are playing right now, so the surface can show where the hand goes.
    var padTargets: [Block] {
        func block(of instrument: Int) -> Block? {
            if instrument > 0, layout.shown.contains(.synth(of: instrument)) { return .synth(of: instrument) }
            return synthPage == instrument && layout.shown.contains(.synth) ? .synth : nil
        }
        if pads.inputInHand != nil { return [.input] }
        switch pads.mode {
        case .drum, .steps, .cue: return [drumsInFront && !layout.shown.contains(.drums) ? .synth : .drums]
        case .notes: return [block(of: pads.noteInstrument.index)].compactMap { $0 }
        case .split: return [drumsInFront && !layout.shown.contains(.drums) ? .synth : .drums] + (pads.splitFX ? [.fxLeft] : [block(of: pads.noteInstrument.index)].compactMap { $0 })
        case .fx: return [.fxLeft, .fxRight]
        case .stage, .loops: return []
        }
    }

    /// The DRAWER button: the first press takes the tabs off the surface into the drawer; after that it opens and shuts it.
    func toggleDrawer() {
        if tabsInDrawer { drawerOpen.toggle() } else {
            // The row the tabs leave is shared out again among the blocks that stay.
            let neighbour = layout.shown.first { $0 != .tabs && [.pads, .synth, .input, .drums].contains($0) }
            layout.close(.tabs)
            if let neighbour { layout.balanceRow(of: neighbour) }
            drawerOpen = true
        }
    }

    /// Puts the tabs back on the surface as a block.
    func dockTabs() {
        drawerOpen = false
        layout.open(.tabs)
    }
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
        let first = InstrumentModel(index: 0, engine: m.synth, name: "SYNTH")
        instruments = [first]
        synth = first.synth
        input = InputModel(strip: m.input)
        inputs = [input]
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
        showButton = Trigger("show.run", "SHOW", .stage) { [unowned self] in self.toggleShow(kind: .show) }
        tutorialButton = Trigger("show.tutorial", "TUTORIAL", .stage) { [unowned self] in self.toggleShow(kind: .tutorial) }
    }

    // MARK: Startup

    func start() {
        ReadySounds.warm()
        plugins.refreshSounds()
        presets.refresh()
        midi.synth = mixer.synth
        midi.octaveShift = { [unowned self] in self.keysSynth.octave }
        midi.onChange = { [unowned self] in self.saveSoon() }
        plugins.outsChanged()
        if let name = UserDefaults.standard.string(forKey: "puls.skin"), let index = Skin.all.firstIndex(where: { $0.name == name }),
           !Host.testing { setSkin(index, remember: false) }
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
        midi.sendLights()
        for input in inputs {
            input.refreshLoop()
            if let done = input.looper.takeFinished() { input.saveLoop(slot: done); projects.loopRecorded = true; saveSoon() }
        }
        link.tick()
        IslandPump.shared.run()
        snapshots.tick(transport: mixer.transport)
        frames += 1
        projects.tick()
        takes.tick()
        Walk.shared.tick()
        listen.tick()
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
        if input.enabled && io.wantsInput { for input in inputs { input.message = io.inputName } }
    }

    // MARK: The show and switches scripts flip

    /// The show and the tutorial the chips start with a plain click: the ones picked last.
    var showPick: String = UserDefaults.standard.string(forKey: "puls.pick.show") ?? DefaultScripts.showName {
        didSet { UserDefaults.standard.set(showPick, forKey: "puls.pick.show") }
    }
    var tutorialPick: String = UserDefaults.standard.string(forKey: "puls.pick.tutorial") ?? DefaultScripts.tutorialName {
        didSet { UserDefaults.standard.set(tutorialPick, forKey: "puls.pick.tutorial") }
    }

    /// The file a chip starts: the one picked last, or the built-in one when that file is gone.
    func picked(_ kind: ScriptKind) -> String {
        let pick = kind == .show ? showPick : tutorialPick
        let list = scripts.list(kind)
        if list.isEmpty || list.contains(pick) { return pick }
        return list[0]
    }

    /// The show or tutorial that is playing, if one is.
    func playing(_ kind: ScriptKind) -> String? { engine.layers.first { engine.kind(of: $0) == kind } }

    /// What the SHOW and TUTORIAL chips (and whatever MIDI control or key was taught to them) do:
    /// stop the one that is playing, or start the one picked last.
    func toggleShow(kind: ScriptKind) {
        if let running = playing(kind) {
            engine.stop(running)
            tutor.clear()
            return
        }
        toggleShow(picked(kind))
    }

    /// Picks a show or tutorial from a chip's menu: it is remembered, and it starts.
    func pick(_ name: String) {
        guard let kind = scripts.kind(of: name) else { return }
        if kind == .show { showPick = name } else { tutorialPick = name }
        if !engine.isRunning(name) { toggleShow(name) }
    }

    /// Starts a show or tutorial from its file, or stops it if it is running.
    func toggleShow(_ name: String = DefaultScripts.showName) {
        if engine.isRunning(name) {
            engine.stop(name)
            tutor.clear()
            return
        }
        // A show or a tutorial points at the synth panel: it is put back in its place.
        drumsInFront = false
        // One at a time: each takes the whole surface.
        for other in engine.layers where engine.kind(of: other) != nil { engine.stop(other) }
        // A tutorial is about what it shows on the screen: it may steer the screen.
        if scripts.kind(of: name) == .tutorial { tutor.guiding = true }
        scripts.open(name)
        scripts.run()
        tab = .code
    }

    private func flip(_ t: Trigger, _ current: Bool, _ on: Bool) {
        if current != on { t.press(); t.release() }
    }

    /// A drum kit has no arpeggiator and no latch of its own: its drums repeat with the pads' REPEAT.
    func setArp(_ on: Bool, instrument: Int = 0) { if on, self.instrument(instrument)?.kit != nil { return }; let s = (self.instrument(instrument) ?? instruments[0]).synth; flip(s.arp, s.engine.params.arpOn, on) }
    func setLatch(_ on: Bool, instrument: Int = 0) { if on, self.instrument(instrument)?.kit != nil { return }; let s = (self.instrument(instrument) ?? instruments[0]).synth; flip(s.latch, s.engine.params.arpLatch, on) }
    func setSlot(_ unit: Int, _ index: Int, on: Bool) { flip(fx[unit].slots[index].on, fx[unit].unit.slots[index].on, on) }
    func setPower(_ unit: Int, on: Bool) { flip(fx[unit].power, fx[unit].unit.on, on) }

    // MARK: Input

    func setInputEnabled(_ on: Bool) {
        guard on else {
            io.wantsInput = false
            for input in inputs { input.enabled = false; input.message = "" }
            startAudio()
            return
        }
        let open = { [unowned self] in
            self.io.wantsInput = true
            for input in self.inputs { input.enabled = true }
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

    /// REC: everything at once. The sound that comes out goes to a file, and what is done, with what the inputs play,
    /// becomes a performance that ▶ plays live again.
    private func toggleRecording() {
        if mixer.recorder.recording || takes.recording { endRecording(); return }
        let url = try? mixer.recorder.start(sampleRate: io.sampleRate)
        if let url { recordPath = url.path }
        recording = url != nil
        // A file that plays makes moves of its own, and a performance that plays is recorded already: then the sound alone.
        let sound = engine.plays || takes.playing
        if !sound { takes.press() }
        let deaf = inputs.first { mixer.inputLive && !$0.strip.monitor && !$0.looper.busy }
        tutor.show(url == nil ? "The sound file could not be made: the performance is recorded without it."
                   : sound ? "Recording the sound. Press REC again to finish."
                   : deaf.map { "Recording everything. \($0.name) is not heard: turn MONITOR on to have it in the performance." } ?? "Recording everything: your moves and the sound. Press REC again to finish.",
                   target: "master.rec", seconds: 5)
        record.isOn = recording || takes.recording
    }

    func endRecording() {
        guard mixer.recorder.recording || takes.recording else { return }
        let file = mixer.recorder.recording ? recordPath : nil, had = takes.saved.count
        if file != nil { mixer.recorder.stop() }
        takes.finish(file: file)
        recording = false
        record.isOn = false
        let name = file.map { "Music › Puls › " + ($0 as NSString).lastPathComponent }
        tutor.show(takes.saved.count > had ? "Press ▶ beside REC to play it live again." + (name.map { " Sound file: " + $0 } ?? "") : "Recording finished" + (name.map { ": " + $0 } ?? "."),
                   target: "master.rec", seconds: 6)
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
        saveSoon()
    }

    // MARK: Session

    func saveSoon() { dirty = true }

    func saveNow() {
        // What a show put on the desk is not saved with the session: if Puls closes in the middle of
        // one, the next start is the desk as the performer left it. `dirty` stays, so it is saved after.
        guard !engine.holdsDesk, !takes.playing else { lastSave = Date(); return }
        let s = sessionNow()
        store.save(s)
        projects.noted(s)
        dirty = false
        lastSave = Date()
    }

    /// Everything a session keeps, as it stands now: what `saveNow` writes to the file.
    func sessionNow() -> Session {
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
        s.outs = strips.filter(\.removable).map { SavedOut(index: $0.index, name: $0.name) }
        s.instruments = instruments.map {
            SavedInstrument(index: $0.index, name: $0.name, out: $0.out, waves: [$0.synth.wave1, $0.synth.wave2], preset: $0.synth.preset,
                            arp: [$0.synth.arpMode, $0.synth.arpRate, $0.synth.arpOctaves], octave: $0.synth.octave, kit: $0.kit?.saved, own: $0.synth.own)
        }
        s.routes = routes
        s.inputs = inputs.filter(\.removable).map { SavedInput(index: $0.index, name: $0.name, kind: $0.kind.rawValue, source: $0.source, out: $0.out) }
        s.loops = inputs.flatMap { input -> [SavedLoop] in
            let status = input.looper.status(transport: 0)
            return (0..<Looper.slots).filter { status.has[$0] }.map { SavedLoop(input: input.index, slot: $0, bars: status.bars[$0], on: status.playing[$0]) }
        }
        s.keys = keys
        s.bpm = manualBPM
        s.keyMap = midi.keyBindings
        s.pages = [synthPage, inputPage]
        s.keyboardShown = keyboardShown
        s.keypads = keypads.map { [$0.target, $0.root, $0.scale] }
        s.keylock = decks.map(\.keylock)
        s.quantize = decks.map(\.quantize)
        s.xfSides = strips.map(\.xfSide)
        s.padSamples = pads.samplePaths
        s.padVariants = pads.variants
        s.plugins = plugins.saved
        s.padGrid = pads.grid
        s.seq = seq.state
        s.padMode = pads.mode.rawValue
        s.padRepeat = min(3, max(0, pads.repeatRate - 2))
        s.padRate = pads.repeatRate
        s.padNotes = [pads.noteTarget, pads.noteRoot, pads.noteScale]
        s.padSetup = pads.setup
        s.takes = takes.saved.isEmpty ? nil : takes.saved
        return s
    }

    private func restore() {
        guard let (s, settingsOnly) = projects.begin() else { projects.opened([]); return }
        defer { projects.opened(settingsOnly ? [] : s.plugins) }
        if settingsOnly {
            restoreSettings(s)
            keyboardShown = s.keyboardShown ?? true
            if let mine = s.padSetup {
                var setup = pads.setup
                setup.kits = mine.kits; setup.grooves = mine.grooves
                setup.drumForce = mine.drumForce; setup.noteForce = mine.noteForce; setup.drumsShown = mine.drumsShown
                pads.setup = setup
            }
            layout.reconcile()
            dirty = false
            return
        }
        takes.restore(s.takes)
        if let bpm = s.bpm { setManualBPM(bpm) }
        // Outs and instruments first: their controls have to exist before their values are put back.
        for out in s.outs { addOut(at: out.index, name: out.name) }
        for saved in s.instruments {
            let model = saved.index == 0 ? instruments[0] : addInstrument(at: saved.index, name: saved.name, out: saved.out, kit: saved.kit != nil)
            guard let model else { continue }
            model.synth.own = saved.own
            if saved.index == 0 { model.name = saved.name; setOut(of: 0, to: saved.out) }
            if saved.index > 0 {
                if saved.waves.count == 2 { model.synth.setWave(0, saved.waves[0]); model.synth.setWave(1, saved.waves[1]) }
                model.synth.preset = saved.preset
                if saved.arp.count == 3 { model.synth.setArp(mode: saved.arp[0], rate: saved.arp[1], octaves: saved.arp[2]) }
                model.synth.octave = saved.octave
                if let kit = saved.kit { model.kit?.restore(kit) }
            }
        }
        for (i, out) in s.routes.enumerated() where i < routes.count { setRoute(i, to: out) }
        for saved in s.inputs {
            guard let model = addInput(at: saved.index, name: saved.name) else { continue }
            model.kind = InputKind(rawValue: saved.kind) ?? .vocal
            model.strip.kind = model.kind
            model.setSource(saved.source)
            setOut(ofInput: saved.index, to: saved.out)
        }
        for saved in s.loops { input(at: saved.input)?.restoreLoop(saved) }
        setKeys(s.keys)
        for saved in s.keypads where saved.count == 3 {
            guard let pad = addKeypad() else { break }
            pad.target = saved[0]; pad.root = min(108, max(0, saved[1])); pad.scale = min(PadsModel.scales.count - 1, max(0, saved[2]))
        }
        if s.pages.count == 2 {
            if instrument(s.pages[0]) != nil { synthPage = s.pages[0]; setKeys(s.keys) }
            keyboardShown = s.keyboardShown ?? true
            if input(at: s.pages[1]) != nil { inputPage = s.pages[1] }
        }
        for (ui, types) in s.fxTypes.enumerated() where ui < fx.count {
            for (si, raw) in types.enumerated() where si < fx[ui].slots.count {
                if let t = FXType(rawValue: raw) { fx[ui].slots[si].setType(t, keepAmount: true) }
            }
        }
        for (id, v) in s.params { Registry.shared.params[id]?.set(v, quiet: true) }
        // Kept in the order of the strips as they were saved: the five first, then the added ones.
        for (ci, a) in s.fxAssign.enumerated() where ci < strips.count {
            for (u, on) in a.enumerated() where u < fx.count { strips[ci].setFX(u, on) }
        }
        for (ci, side) in s.xfSides.enumerated() where ci < strips.count { strips[ci].setSide(side) }
        restoreSettings(s)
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
        pads.setRepeat(rate: min(PadsModel.repeatNames.count - 1, max(0, s.padRate ?? s.padRepeat + 2)))
        if s.padNotes.count == 3 { pads.noteTarget = s.padNotes[0]; pads.noteRoot = min(108, max(0, s.padNotes[1])); pads.noteScale = min(PadsModel.scales.count - 1, max(0, s.padNotes[2])) }
        if let setup = s.padSetup { pads.setup = setup }
        plugins.restore(s.plugins)
        layout.reconcile()
        if s.padVariants.count == DrumMachine.padCount { pads.variants = s.padVariants }
        for (i, path) in s.padSamples.enumerated() where i < DrumMachine.padCount && !path.isEmpty && FileManager.default.fileExists(atPath: path) {
            pads.load(URL(fileURLWithPath: path), on: i)
        }
        dirty = false
    }

    /// What belongs to the performer and the room, not to a project.
    private func restoreSettings(_ s: Session) {
        midi.setBindings(s.midi)
        midi.renewSMCPad()
        midi.setKeyBindings(s.keyMap)
        library.folders = s.folders.map { URL(fileURLWithPath: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
        bufferFrames = s.buffer
        outputUID = s.outputUID
        inputUID = s.inputUID
        input.kind = InputKind(rawValue: s.inputKind) ?? .guitar
        input.strip.kind = input.kind
        input.setSource(s.inputSource)
        stage.scene = min(StageModel.sceneNames.count - 1, max(0, s.scene))
    }

    // MARK: Outs, instruments and where things go

    /// The strip in a place of the mixer, if that out is in use.
    func strip(at index: Int) -> StripModel? { strips.first { $0.index == index } }
    func instrument(_ index: Int) -> InstrumentModel? { instruments.first { $0.index == index } }
    /// The instrument the keyboard is on, and its synth.
    var keysInstrument: InstrumentModel { instrument(keys) ?? instruments[0] }
    var keysSynth: SynthModel { keysInstrument.synth }
    var canAddOut: Bool { strips.count < Mixer.maxOuts }
    var canAddInstrument: Bool { instruments.count < Mixer.maxInstruments }

    /// The names of everything that plays into an out.
    func sources(of out: Int) -> [String] {
        var names: [String] = []
        for (i, route) in routes.enumerated() where route == out && i != Mixer.routeInput { names.append(AppModel.routeNames[i]) }
        for input in inputs where input.out == out { names.append(input.name) }
        for instrument in instruments where instrument.out == out { names.append(instrument.name) }
        return names
    }

    /// Adds an out to the mixer: a new strip with its own EQ, filter, effect sends and fader.
    @discardableResult
    func addOut(at place: Int? = nil, name: String? = nil) -> StripModel? {
        guard let index = place ?? (Mixer.channelCount..<Mixer.maxOuts).first(where: { strip(at: $0) == nil }),
              index >= Mixer.channelCount, index < Mixer.maxOuts, strip(at: index) == nil else { return nil }
        mixer.setOut(index, active: true)
        let model = StripModel(index: index, mixer: mixer, name: name)
        strips.append(model)
        strips.sort { $0.index < $1.index }
        plugins.outsChanged()
        saveSoon()
        return model
    }

    /// Removes an out that was added. What was sent to it goes back to where it goes by default.
    func removeOut(_ index: Int) {
        guard index >= Mixer.channelCount, let model = strip(at: index) else { return }
        for (i, route) in routes.enumerated() where route == index { setRoute(i, to: [Mixer.deckA, Mixer.deckB, Mixer.inputCh, Mixer.padCh][i]) }
        for instrument in instruments where instrument.out == index { setOut(of: instrument.index, to: Mixer.synthCh) }
        for input in inputs where input.out == index { setOut(ofInput: input.index, to: Mixer.inputCh) }
        for unit in 0..<fx.count { model.setFX(unit, false) }
        plugins.remove(model.key)
        mixer.setOut(index, active: false)
        strips.removeAll { $0.index == index }
        Registry.shared.remove(prefix: "mixer.\(model.key).")
        plugins.outsChanged()
        saveSoon()
    }

    func renameOut(_ index: Int, _ name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, let model = strip(at: index), model.removable else { return }
        model.name = String(name.prefix(12)).uppercased()
        plugins.outsChanged()
        saveSoon()
    }

    /// Sends deck A, deck B, the input or the drums to an out.
    func setRoute(_ source: Int, to out: Int) {
        guard source >= 0, source < routes.count, strip(at: out) != nil else { return }
        routes[source] = out
        if source == Mixer.routeInput { mixer.inputOut[0] = out; input.out = out } else { mixer.routes[source] = out }
        saveSoon()
    }

    func input(at index: Int) -> InputModel? { inputs.first { $0.index == index } }
    var canAddInput: Bool { inputs.count < Mixer.maxInputs }

    /// Adds an input: another strip that listens to an input of the sound card (a microphone
    /// beside a guitar), with its own gate, compressor, drive and tone, sent to an out of its own choice.
    @discardableResult
    func addInput(at place: Int? = nil, name: String? = nil, show: Bool = false) -> InputModel? {
        guard let index = place ?? (1..<Mixer.maxInputs).first(where: { input(at: $0) == nil }),
              index > 0, index < Mixer.maxInputs, input(at: index) == nil else { return nil }
        let model = InputModel(strip: mixer.inputStrips[index], index: index, name: name)
        // The next input of the sound card by default, and a voice: the first input is usually the instrument.
        model.setSource(index)
        model.setKind(.vocal)
        model.enabled = input.enabled
        mixer.inputOut[index] = Mixer.inputCh
        mixer.inputActive[index] = true
        inputs.append(model)
        inputs.sort { $0.index < $1.index }
        if show { inputPage = index }
        saveSoon()
        return model
    }

    func removeInput(_ index: Int) {
        guard index > 0, input(at: index) != nil else { return }
        if inputPage == index { inputPage = 0 }
        mixer.inputActive[index] = false
        for slot in 0..<Looper.slots { input(at: index)?.clearLoop(slot: slot) }
        inputs.removeAll { $0.index == index }
        Registry.shared.remove(prefix: InputModel.prefix(index) + ".")
        layout.forget(.input(of: index))
        saveSoon()
    }

    func renameInput(_ index: Int, _ name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, let model = input(at: index) else { return }
        model.name = String(name.prefix(14)).uppercased()
        saveSoon()
    }

    /// Sends an input to an out.
    func setOut(ofInput index: Int, to out: Int) {
        guard let model = input(at: index), strip(at: out) != nil else { return }
        if index == 0 { setRoute(Mixer.routeInput, to: out); return }
        model.out = out
        mixer.inputOut[index] = out
        saveSoon()
    }

    /// Adds an instrument: a Puls synth with settings of its own (a plug-in can then take its place).
    @discardableResult
    func addInstrument(at place: Int? = nil, name: String? = nil, out: Int? = nil, show: Bool = false, kit: Bool = false) -> InstrumentModel? {
        guard let index = place ?? (1..<Mixer.maxInstruments).first(where: { instrument($0) == nil }),
              index > 0, index < Mixer.maxInstruments, instrument(index) == nil else { return nil }
        let engine = Synth(sr: Float(mixer.sr))
        let target = out.flatMap { strip(at: $0) != nil ? $0 : nil } ?? Mixer.synthCh
        let drums = kit ? DrumMachine(sr: mixer.sr) : nil
        let model = InstrumentModel(index: index, engine: engine, name: name, out: target, kit: drums)
        mixer.setInstrument(index, Mixer.Instrument(engine: engine, out: target, kit: drums))
        instruments.append(model)
        instruments.sort { $0.index < $1.index }
        plugins.outsChanged()
        // Added by hand: it gets a block of its own on the surface, so it can be seen and played at once.
        if show { layout.open(.synth(of: index)) }
        saveSoon()
        return model
    }

    /// Another drum machine beside the drums: an instrument that is a kit, on the out the drums go to. `DRUMS 2` and on.
    @discardableResult
    func addDrums(name: String? = nil, show: Bool = false) -> InstrumentModel? {
        var n = 2
        while instruments.contains(where: { $0.name == "DRUMS \(n)" }) { n += 1 }
        guard let added = addInstrument(name: name ?? "DRUMS \(n)", out: routes[Mixer.routeDrums], kit: true) else { return nil }
        seq.ensureLane(for: added.index)
        if show {
            // It shows in the main instrument block, like the drums themselves, and takes no place of its own.
            // Side by side with another is there for whoever wants it: LAYOUT lists its block.
            if layout.shown.contains(.synth) { drumsInFront = false; synthPage = added.index } else { layout.open(.synth(of: added.index)) }
            pads.go(to: .instrument(added.index))
        }
        return added
    }

    func removeInstrument(_ index: Int) {
        guard index > 0, let model = instrument(index) else { return }
        if synthPage == index { synthPage = 0 }
        if keys == index { setKeys(0) }
        model.synth.releaseAll()
        plugins.remove(model.pluginSlot)
        mixer.setInstrument(index, nil)
        instruments.removeAll { $0.index == index }
        layout.forget(.synth(of: index)); layout.forget(.keys(of: index))
        seq.instrumentRemoved(index)
        if pads.noteTarget == index { pads.noteTarget = 0 }
        // The instrument that held the drums' real kit is gone: the drums are Puls's own again.
        if pads.kitInstrument == index { pads.kitInstrument = nil; pads.kitSound = ""; pads.kitVersion += 1 }
        for pad in keypads where pad.target == index { pad.releaseAll(); pad.target = 0 }
        Registry.shared.remove(prefix: SynthModel.prefix(index) + ".")
        plugins.outsChanged()
        saveSoon()
    }

    func renameInstrument(_ index: Int, _ name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, let model = instrument(index) else { return }
        model.name = String(name.prefix(14)).uppercased()
        plugins.outsChanged()
        saveSoon()
    }

    /// Sends an instrument's sound to an out.
    func setOut(of instrument: Int, to out: Int) {
        guard let model = self.instrument(instrument), strip(at: out) != nil else { return }
        model.out = out
        mixer.instrument(instrument)?.out = out
        saveSoon()
    }

    /// Hands the keyboard (computer and MIDI) and the synth panel to an instrument.
    func setKeys(_ index: Int) {
        guard let model = instrument(index), index != keys else { return }
        keysSynth.releaseKeyboard()
        keys = index
        midi.synth = model.synth.engine
        saveSoon()
    }

    /// Loads a track on a deck; with no deck given, on the one that is not playing.
    func load(_ url: URL, deck: Int? = nil) {
        let target = deck ?? (decks[0].playing && !decks[1].playing ? 1 : (decks[0].loaded && !decks[1].loaded ? 1 : 0))
        decks[target].load(url)
    }
}
