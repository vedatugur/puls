import Foundation
import SwiftUI
import Observation

/// The sixteen pads beside the keyboard. One grid, five jobs: play drums, jump to hot cues,
/// punch effects in, change scene or snapshot, or program the step sequencer.
/// A keypad of its own: sixteen pads that play the notes of one instrument, beside the main pads.
/// Several can be on the surface, each turned to its own instrument, root and scale.
@Observable
final class KeypadModel: Identifiable {
    let index: Int
    var target = 0
    var root = 48
    var scale = 2
    /// Bumped when a pad goes down or up, so the block redraws at once.
    @ObservationIgnored private var playing: [Int: Int] = [:]
    var id: Int { index }

    init(index: Int) { self.index = index }

    var instrument: InstrumentModel { AppModel.shared.instrument(target) ?? AppModel.shared.instruments[0] }

    func note(of pad: Int) -> Int {
        let steps = PadsModel.scales[min(max(0, scale), PadsModel.scales.count - 1)].steps
        return min(127, root + 12 * (pad / steps.count) + steps[pad % steps.count])
    }

    func lit(_ pad: Int) -> Bool { instrument.synth.engine.isNoteActive(note(of: pad)) }

    /// A pad is held: its note sounds on the instrument until `release`. Sliding to another pad lets the first go.
    func press(_ pad: Int, velocity: Float = 0.85) {
        guard pad >= 0, pad < 16, playing[pad] == nil else { return }
        for other in Array(playing.keys) { release(other) }
        instrument.synth.noteDown(key: 30_000 + index * 100 + pad, note: note(of: pad), velocity: velocity)
        playing[pad] = instrument.index
    }

    func release(_ pad: Int) {
        guard let on = playing.removeValue(forKey: pad) else { return }
        AppModel.shared.instrument(on)?.synth.noteUp(key: 30_000 + index * 100 + pad)
    }

    func releaseAll() { for pad in Array(playing.keys) { release(pad) } }
}

extension PadsModel.Target {
    var isInput: Bool { if case .input = self { true } else { false } }
}

@Observable
final class PadsModel {
    enum Mode: Int, CaseIterable {
        case drum, cue, fx, stage, steps, notes, split, loops

        /// The faces the pads offer. Hot cues have their own row of buttons on each deck, so the
        /// pads no longer double them; `cue` stays only so an older session still reads.
        static let shown: [Mode] = [.steps, .drum, .notes, .loops, .split, .fx, .stage]

        /// One line under the selector saying what the pads do in this face.
        var hint: String {
            switch self {
            case .steps: "The selected sound's 16 steps: a lit step plays, each row is a beat"
            case .drum: "REPEAT is for a pad you hold. GROOVE changes the pattern."
            case .fx: "Press an effect: on while held. The strip is the ringed one's amount."
            case .stage: "Top row: scenes; below: saved snapshots. Press and the desk goes to that state"
            case .notes: "Each pad is a note, in key."
            case .split: "Top rows: notes or effects. Bottom rows: drums."
            case .loops: "Empty pad: keeps what KEEPS FROM plays now. Hold a full pad: it plays. LATCH: press on, press off."
            case .cue: ""
            }
        }

        var title: String {
            switch self {
            case .drum: "DRUMS"
            case .cue: "CUE"
            case .fx: "FX"
            case .stage: "STAGE"
            case .steps: "STEPS"
            case .notes: "NOTES"
            case .split: "SPLIT"
            case .loops: "LOOPS"
            }
        }
    }

    /// How often a held pad strikes again, said the way it is counted: strikes to the bar.
    static let repeatBeats: [Double] = [4, 2, 1, 0.5, 0.25, 0.125]
    static let repeatNames = ["1/bar", "2/bar", "4/bar", "8/bar", "16/bar", "32/bar"]

    var mode: Mode = .drum { didSet { if mode != .drum { inputHand = nil }; if mode != oldValue, !switching { releaseAll(); clearDrumLatch(); syncDrumRepeat() } } }
    /// The drum sound the step sequencer is editing.
    var selected = 0
    var running = false
    var repeatOn = false
    var repeatRate = 1
    /// File names of sounds the user dropped on pads; empty = the built-in sound.
    var custom = [String](repeating: "", count: DrumMachine.padCount)
    /// Bumped whenever a step changes, so the grid redraws.
    var gridVersion = 0
    /// The NOTES face: the instrument the pads play, the note of the bottom-left pad, and the scale
    /// the sixteen pads climb.
    var noteTarget = 0
    var noteRoot = 48 { didSet { if noteRoot != oldValue { retune() } } }
    var noteScale = 2 { didSet { if noteScale != oldValue { retune() } } }
    static let scales: [(name: String, steps: [Int])] = [
        ("Chromatic", [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]), ("Major", [0, 2, 4, 5, 7, 9, 11]), ("Minor", [0, 2, 3, 5, 7, 8, 10]),
        ("Minor pentatonic", [0, 3, 5, 7, 10]), ("Major pentatonic", [0, 2, 4, 7, 9]), ("Dorian", [0, 2, 3, 5, 7, 9, 10]), ("Harmonic minor", [0, 2, 3, 5, 7, 8, 11]),
        ("Lydian", [0, 2, 4, 6, 7, 9, 11]),     // new ones go last: a session keeps a scale by its place
        ("Hicaz", [0, 1, 4, 5, 7, 8, 10]), ("Phrygian · Kürdi", [0, 1, 3, 5, 7, 8, 10]), ("Nikriz", [0, 2, 3, 6, 7, 9, 10]), ("Mixolydian", [0, 2, 4, 5, 7, 9, 10]),
    ]
    /// The SPLIT face: the bottom two rows are drums; the top two are the instrument's notes, or effects.
    var splitFX = false
    /// LATCH: a note or an effect stays on when the pad is let go; pressing the pad again ends it.
    /// A sequence for the notes in hand: instead of striking the same note again and again, REPEAT
    /// plays a bar of sixteen steps from it. A step is how far above the pad's note it sounds, or a rest.
    /// 0 is none: plain repeat at the chosen speed.
    var notePattern = 0
    static let patterns: [(name: String, steps: [Int?])] = [
        ("Offbeat", [nil, nil, 0, nil, nil, nil, 0, nil, nil, nil, 0, nil, nil, nil, 0, nil]),
        ("Gallop", [0, nil, 0, 0, 0, nil, 0, 0, 0, nil, 0, 0, 0, nil, 0, 0]),
        ("Rolling bass", [nil, 0, 0, 0, nil, 0, 0, 0, nil, 0, 0, 0, nil, 0, 0, 0]),
        ("Octaves", [0, nil, 12, nil, 0, nil, 12, nil, 0, nil, 12, nil, 0, nil, 12, nil]),
        ("Octave run", [0, 0, 12, 0, 0, 12, 0, 12, 0, 0, 12, 0, 0, 12, 0, 12]),
        ("Fifth and octave", [0, 7, 12, 7, 0, 7, 12, 7, 0, 7, 12, 7, 0, 7, 12, 7]),
        ("Bass line", [0, nil, nil, 0, nil, nil, 0, nil, 0, nil, nil, 0, nil, nil, 12, nil]),
        ("Minor climb", [0, 3, 7, 12, 7, 3, 0, 3, 7, 12, 15, 12, 7, 3, 0, nil]),
    ]

    /// REPEAT's choices as the key lists them: the four speeds, then the sequences.
    var repeatChoices: [String] { PadsModel.repeatNames + PadsModel.patterns.map(\.name) }
    var repeatChoice: Int { notePattern > 0 ? PadsModel.repeatNames.count - 1 + notePattern : repeatRate }
    func pickRepeat(_ choice: Int) {
        if choice < PadsModel.repeatNames.count { notePattern = 0; setRepeat(on: true, rate: choice) }
        else { notePattern = min(PadsModel.patterns.count, choice - PadsModel.repeatNames.count + 1); setRepeat(on: true) }
        app.saveSoon()
    }

    /// How long each repeated note lasts, as a part of the way to the next one: 1 runs them together.
    var noteGate: Float = 0.5
    static let gates: [Float] = [0.25, 0.5, 0.75, 1]
    var latch = false { didSet { if !latch, oldValue { releaseAll(); if mode == .drum || mode == .split { clearDrumLatch() } } } }
    /// What a single pad was given from its own menu. A note of -1 is the scale's own note.
    var padNote = [Int](repeating: -1, count: 16)
    var padChord = [Int](repeating: 0, count: 16)
    var noteLevel = [Float](repeating: 1, count: 16)
    var drumLevel = [Float](repeating: 1, count: 16)
    /// The drums that are switched off in the drum block: silent in the pattern and under the hand.
    var drumOff = [Bool](repeating: false, count: 16) { didSet { for i in 0..<min(16, DrumMachine.padCount) { drums.muted[i] = drumOff[i] } } }

    /// A drum pad's own colour: 0 is its family's.
    var drumTint = [Int](repeating: 0, count: 16)
    static let chords: [(name: String, steps: [Int])] = [("Single note", [0]), ("Fifth", [0, 7]), ("Major chord", [0, 4, 7]), ("Minor chord", [0, 3, 7]), ("Octave", [0, 12])]
    static let levels: [Float] = [1, 0.85, 0.7, 0.5, 0.35]
    static let tints: [(name: String, color: Color)] = [("Its own", .clear), ("Red", Theme.hue(0.0, 0.75)), ("Orange", Theme.hue(0.08, 0.8)), ("Yellow", Theme.hue(0.15, 0.8)),
                                                        ("Green", Theme.hue(0.36, 0.7)), ("Blue", Theme.hue(0.6, 0.7)), ("Violet", Theme.hue(0.78, 0.6))]

    /// What is kept of all this with the session.
    struct Setup: Codable {
        var splitFX = false, latch = false, follow = false, drumsShown = false
        var gate: Float = 0.5, drumForce: Float = 1, noteForce: Float = 1
        var pattern = 0
        var off: [Bool] = []
        var grooves: [Groove] = []
        var grooveNames: [String] = []
        var kitInstrument: Int?
        var kitSound = ""
        var kits: [OwnKit] = []
        var snaps: [String: [Snap?]] = [:]
        var memory: [String: Memory] = [:]
        var notes: [Int] = [], chords: [Int] = [], noteLevels: [Float] = [], drumLevels: [Float] = [], tints: [Int] = []

        init() {}
        /// Every field is optional in the file: a session from an older build still reads.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            func get<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
            splitFX = get(.splitFX, false); latch = get(.latch, false); follow = get(.follow, false); drumsShown = get(.drumsShown, false); gate = get(.gate, 0.5)
            drumForce = get(.drumForce, 1); noteForce = get(.noteForce, 1); memory = get(.memory, [:]); pattern = get(.pattern, 0); off = get(.off, []); grooves = get(.grooves, []); grooveNames = get(.grooveNames, []); kitInstrument = try? c.decodeIfPresent(Int.self, forKey: .kitInstrument); kitSound = get(.kitSound, ""); snaps = get(.snaps, [:]); kits = get(.kits, [])
            notes = get(.notes, []); chords = get(.chords, []); noteLevels = get(.noteLevels, []); drumLevels = get(.drumLevels, []); tints = get(.tints, [])
        }
    }
    /// The drum block was put on the surface once; after that it is the performer's to close.
    var drumsShown = false
    var setup: Setup {
        get {
            var s = Setup()
            s.splitFX = splitFX; s.latch = latch; s.follow = followBar; s.drumsShown = drumsShown; s.gate = noteGate; s.drumForce = drumForce; s.noteForce = noteForce; s.memory = memory; s.pattern = notePattern; s.off = drumOff; s.grooves = myGrooves; s.grooveNames = grooveNames; s.kitInstrument = kitInstrument; s.kitSound = kitSound; s.snaps = snaps; s.kits = myKits
            s.notes = padNote; s.chords = padChord; s.noteLevels = noteLevel; s.drumLevels = drumLevel; s.tints = drumTint
            return s
        }
        set {
            splitFX = newValue.splitFX; latch = newValue.latch; followBar = newValue.follow; drumsShown = newValue.drumsShown; noteGate = min(1, max(0.1, newValue.gate))
            drumForce = min(1, max(0.2, newValue.drumForce)); noteForce = min(1, max(0.2, newValue.noteForce)); memory = newValue.memory; notePattern = min(PadsModel.patterns.count, max(0, newValue.pattern))
            if newValue.off.count == 16 { drumOff = newValue.off }
            myGrooves = newValue.grooves; snaps = newValue.snaps
            myKits = newValue.kits.filter { $0.variants.count == DrumMachine.padCount && $0.samples.count == DrumMachine.padCount }
            if newValue.grooveNames.count == DrumMachine.patternCount { grooveNames = newValue.grooveNames }
            // The kit's instrument is there only if the session put it back.
            if let i = newValue.kitInstrument, app.instrument(i) != nil { kitSound = newValue.kitSound; kitInstrument = i }
            if newValue.notes.count == 16 { padNote = newValue.notes.map { min(127, max(-1, $0)) } }
            if newValue.chords.count == 16 { padChord = newValue.chords.map { min(PadsModel.chords.count - 1, max(0, $0)) } }
            if newValue.noteLevels.count == 16 { noteLevel = newValue.noteLevels.map { min(1, max(0.1, $0)) } }
            if newValue.drumLevels.count == 16 { drumLevel = newValue.drumLevels.map { min(1, max(0.1, $0)) } }
            if newValue.tints.count == 16 { drumTint = newValue.tints.map { min(PadsModel.tints.count - 1, max(0, $0)) } }
        }
    }

    /// The face a pad wears and the pad of that face it stands for. Only SPLIT differs from the mode:
    /// its bottom two rows are the first eight drums, its top two the first eight notes or the first two effect units.
    func part(_ pad: Int) -> (face: Mode, pad: Int) {
        guard mode == .split else { return (mode, pad) }
        return pad < 8 ? (.drum, pad) : (splitFX ? .fx : .notes, pad - 8)
    }

    /// The colour of a loop kept on a LOOPS pad: the drums' own, or one for each instrument, so the
    /// pads of one instrument are seen together.
    static func loopColor(_ instrument: Int?) -> Color {
        guard let i = instrument else { return Zone.pads.color }
        return i == 0 ? Zone.synth.color : Theme.hue(Double((i * 37) % 100) / 100, 0.65)
    }

    static let noteNames = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
    static func noteName(_ note: Int) -> String { noteNames[((note % 12) + 12) % 12] + "\(note / 12 - 1)" }

    var padsInKeyForTest: [Int] { (0..<7).map { note(of: $0) } }
    /// The note a pad plays on the NOTES face: the pads climb the scale from the bottom-left one,
    /// unless the pad was given a note of its own.
    func note(of pad: Int) -> Int {
        // On a drum kit the pads are its sixteen drums, whatever the scale.
        if noteKit != nil { return DrumMachine.note(ofPad: min(15, max(0, pad))) }
        if pad >= 0, pad < 16, padNote[pad] >= 0 { return padNote[pad] }
        return scaleNote(of: pad)
    }

    func scaleNote(of pad: Int) -> Int {
        let steps = PadsModel.scales[min(max(0, noteScale), PadsModel.scales.count - 1)].steps
        return min(127, noteRoot + 12 * (pad / steps.count) + steps[pad % steps.count])
    }

    /// The drum kit the NOTES face plays, when the instrument in hand is one.
    var noteKit: KitModel? { noteInstrument.kit }
    /// The instrument the NOTES face plays (the first, if the one picked is gone).
    var noteInstrument: InstrumentModel { app.instrument(noteTarget) ?? app.instruments[0] }

    @ObservationIgnored let drums: DrumMachine
    @ObservationIgnored private(set) var triggers: [Trigger] = []
    /// The sixteen drums themselves, whatever face the pads wear: the drum block's cells, and what a
    /// MIDI pad is taught to play a drum that stays a drum.
    @ObservationIgnored private(set) var drumTriggers: [Trigger] = []
    @ObservationIgnored private(set) var run: Trigger!
    /// The next and the previous thing the pads can play: on screen beside the row of targets, and for a
    /// MIDI button, so the hand goes from the drums to a synth and on without the mouse.
    @ObservationIgnored private(set) var nextTarget: Trigger!
    @ObservationIgnored private(set) var prevTarget: Trigger!
    @ObservationIgnored private(set) var latchKey: Trigger!
    @ObservationIgnored private(set) var repeatKey: Trigger!
    @ObservationIgnored private(set) var recordKey: Trigger!
    @ObservationIgnored private(set) var actKey: Trigger!
    @ObservationIgnored private(set) var playKey: Trigger!
    @ObservationIgnored private var undoHold: DispatchWorkItem?
    @ObservationIgnored private var playKeyAt = -Double.infinity
    @ObservationIgnored private var playKeyLetsGo = false
    @ObservationIgnored private(set) var stopKey: Trigger!
    @ObservationIgnored private(set) var prevKey: Trigger!
    @ObservationIgnored private(set) var nextKey: Trigger!

    /// What the pads can be a hand on. On an input the pads play the drums, and REC and the knobs are the input's.
    enum Target: Equatable { case drums, instrument(Int), input(Int), loops, split, fx, stage }

    private var inputHand: Int?
    /// The input the pads are on.
    var inputInHand: InputModel? { mode == .drum ? inputHand.flatMap { i in app.inputs.first { $0.index == i } } : nil }

    /// Every target there is now, in the order the row shows them.
    var targets: [Target] { [.drums] + app.instruments.map { .instrument($0.index) } + app.inputs.map { .input($0.index) } + [.loops, .split, .fx, .stage] }

    var target: Target {
        if let input = inputInHand { return .input(input.index) }
        return switch mode {
        case .drum, .steps, .cue: .drums
        case .notes: .instrument(noteInstrument.index)
        case .split: .split
        case .fx: .fx
        case .stage: .stage
        case .loops: .loops
        }
    }

    func name(of target: Target) -> String {
        switch target {
        case .drums: "DRUMS"
        case .instrument(let index): app.instrument(index)?.name ?? "SYNTH"
        case .input(let index): app.inputs.first { $0.index == index }?.name ?? "INPUT"
        case .loops: "LOOPS"
        case .split: "SPLIT"
        case .fx: "FX"
        case .stage: "STAGE"
        }
    }

    func go(to target: Target) {
        guard target != self.target else { return }
        // Between the drums and an input the pads go on as they are: they play the drums on both.
        if mode == .drum, target == .drums || target.isInput {
            if case .input(let i) = target { inputHand = i } else { inputHand = nil }
            app.padsWent(to: target)
            app.saveSoon()
            return
        }
        // What the hand is holding lets go. What is latched stays: it goes on sounding on its
        // instrument while the pads play something else, and is found again on coming back.
        if latch, !playing.isEmpty {
            // They take their own repeat with them: the speed, the sequence and the gate they were left with.
            parked[key(self.target)] = (playing, Pulse(on: repeatOn, rate: repeatRate, pattern: notePattern, gate: noteGate))
            playing = [:]
        }
        // Latched drums go on too, with the speed they have now.
        if !drumLatched.isEmpty, mode == .drum || mode == .split { drumPulse = Pulse(on: repeatOn, rate: repeatRate, pattern: 0, gate: 1) }
        releaseAll()
        switching = true
        defer { switching = false }
        if case .instrument = self.target { lastPlayed = self.target } else if self.target == .drums || self.target.isInput { lastPlayed = .drums }
        // Each target keeps the way it was left: the drums their repeat, a synth its latch, key and scale.
        memory[self.target.isInput ? "drums" : key(self.target)] = Memory(latch: latch, repeatOn: repeatOn, rate: repeatRate, gate: noteGate, root: noteRoot, scale: noteScale, pattern: notePattern, v: 2)
        switch target {
        case .drums: mode = .drum; inputHand = nil
        case .input(let index): mode = .drum; inputHand = index
        case .instrument(let index): noteTarget = index; mode = .notes
        case .split: mode = .split
        case .fx: mode = .fx
        case .stage: mode = .stage
        case .loops: mode = .loops
        }
        if let m = memory[target.isInput ? "drums" : key(target)] {
            latch = m.latch
            notePattern = min(PadsModel.patterns.count, max(0, m.pattern ?? 0))
            setRepeat(on: m.repeatOn, rate: min(PadsModel.repeatNames.count - 1, max(0, m.rate + (m.v == 2 ? 0 : 2))))
            noteGate = min(1, max(0.1, m.gate))
            noteRoot = min(108, max(0, m.root))
            noteScale = min(PadsModel.scales.count - 1, max(0, m.scale))
        }
        if let back = parked.removeValue(forKey: key(target)) { playing = back.notes }
        if pulsing { startRepeater() }
        syncDrumRepeat()
        app.padsWent(to: target)
        app.saveSoon()
    }

    /// Latched notes left sounding on a target the pads have moved away from, by the target's key.
    /// How a group of held notes repeats: on or not, how often, which sequence, how long each note.
    struct Pulse { var on: Bool; var rate: Int; var pattern: Int; var gate: Float }
    typealias Held = (instrument: Int, keys: [Int], notes: [Int], velocity: Float)
    private(set) var parked: [String: (notes: [Int: Held], pulse: Pulse)] = [:]
    /// Whether anything the pads hold, here or left behind, is repeating.
    private var pulsing: Bool { (repeatOn && !playing.isEmpty) || parked.values.contains { $0.pulse.on && !$0.notes.isEmpty } }
    @ObservationIgnored private var switching = false

    /// Whether a target the pads are not on still holds latched notes.
    func holds(_ target: Target) -> Bool { !(parked[key(target)]?.notes.isEmpty ?? true) || (target == .drums && self.target != .drums && !self.target.isInput && !drumLatched.isEmpty) }
    var anythingParked: Bool { parked.values.contains { !$0.notes.isEmpty } || !drumLatched.isEmpty }

    /// Ends every note the pads hold anywhere: here, and on the targets they left latched.
    func stopEverything() {
        for (_, group) in parked { for (_, held) in group.notes { for key in held.keys { app.instrument(held.instrument)?.synth.noteUp(key: key) } } }
        parked = [:]
        releaseAll()
        clearDrumLatch()
        syncDrumRepeat()
    }

    /// What a target was left with, to be found again on coming back to it.
    struct Memory: Codable { var latch: Bool; var repeatOn: Bool; var rate: Int; var gate: Float; var root: Int; var scale: Int; var pattern: Int?
        /// 2 since the speeds start at one strike to the bar; an older memory counted from four.
        var v: Int? }
    var memory: [String: Memory] = [:]

    func key(_ target: Target) -> String {
        switch target {
        case .drums: "drums"
        case .instrument(let index): "inst\(index)"
        case .input(let index): "input\(index)"
        case .split: "split"
        case .fx: "fx"
        case .stage: "stage"
        case .loops: "loops"
        }
    }

    /// The effect the strip beside the pads turns: the one last pressed (unit * 4 + slot).
    var fxFocus = 0

    /// How hard a press with the mouse lands, set on the strip beside the pads: for the drums, and for
    /// the notes of an instrument that has no filter of Puls's to turn instead.
    var drumForce: Float = 1
    var noteForce: Float = 1
    /// How hard each drum was last hit, for the bar a pad shows.
    @ObservationIgnored private(set) var lastHit = [Float](repeating: 0, count: DrumMachine.padCount)

    /// Whether a pad is holding a note now: held down, or latched.
    func holding(_ pad: Int) -> Bool { playing[pad] != nil }

    /// Straight to a target, and a second press goes back to the one before: LOOPS for a fill, then
    /// back to the synth, with one key of a device.
    func jump(to target: Target) {
        let here = self.target
        if target == here { if let back = cameFrom, back != here, targets.contains(back) { cameFrom = here; go(to: back) }; return }
        guard targets.contains(target) else { return }
        cameFrom = here
        go(to: target)
    }
    @ObservationIgnored private var cameFrom: Target?
    /// The keys a device can be given: one for each target, by the target's own key.
    @ObservationIgnored private(set) var targetKeys: [String: Trigger] = [:]

    /// The pause key of a device: the sequencer, its recording, the loops and every latched note end.
    func stopAll() {
        // Stopped by hand, a take that plays is over.
        if app.takes.playing, !app.takes.applying { app.takes.stop(); return }
        app.seq.endRecording()
        app.seq.endLoops()
        stopEverything()
        setRunning(false)
    }

    private func tapOrHold(_ id: String, _ name: String, tap: @escaping () -> Void, hold: @escaping () -> Void) -> Trigger {
        var waiting: DispatchWorkItem?
        return Trigger(id, name, .pads, down: {
            waiting?.cancel()
            let held = DispatchWorkItem { waiting = nil; hold() }
            waiting = held
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: held)
        }, up: {
            guard let held = waiting else { return }
            held.cancel()
            waiting = nil
            tap()
        })
    }

    // MARK: Knobs that go with the hand

    /// Four knobs of a device that turn what the pads play now (`hand.1` … `hand.4`): the synth in hand, or the
    /// drums, or the effects. Four more are levels (`level.1` … `level.4`): the drums and the first three instruments.
    static let handKnobs = 4
    private static func knob(_ id: String, _ kind: String) -> Int? {
        guard id.hasPrefix(kind), let n = Int(id.dropFirst(kind.count)), n >= 1, n <= handKnobs else { return nil }
        return n - 1
    }
    static func knobTitle(_ id: String) -> String? {
        if id == channelFilter { return "FILTER of the channel the pads play into" }
        if let n = knob(id, "hand.") { return "Knob \(n + 1) of what the pads play" }
        if let n = knob(id, "level.") { return n == 0 ? "Level of the drums" : "Level of instrument \(n)" }
        return more[id] ?? steps[id]
    }
    /// One knob is always the filter of the mixer channel that what the pads play goes to.
    static let channelFilter = "hand.filter"
    /// On LOOPS, SPLIT, FX and STAGE that is the channel of what was played last.
    var channelInHand: StripModel? {
        if let input = inputInHand { return app.strip(at: input.out) }
        var source = target
        if source == .loops || source == .stage || source == .split || source == .fx { source = lastPlayed }
        if case .instrument(let i) = source, let instrument = app.instrument(i) { return app.strip(at: instrument.out) }
        return app.strip(at: app.routes[Mixer.routeDrums])
    }
    func param(ofKnob id: String) -> Param? {
        if id == PadsModel.channelFilter { return channelInHand?.filter }
        if let input = inputInHand, id != "level.1" { return input.param(ofKnob: id) }
        if let n = PadsModel.knob(id, "hand.") { return handParam(n) }
        if PadsModel.more[id] != nil {
            var source = target
            if source == .loops || source == .stage || source == .split || source == .fx { source = lastPlayed }
            guard case .instrument(let i) = source, let instrument = app.instrument(i), instrument.kit == nil else {
                return id == "hand.level" ? channelInHand?.fader : nil
            }
            let synth = instrument.synth
            return synth.knobs[["hand.level": "volume", "hand.attack": "aa", "hand.lfo": "lfoCut", "hand.detune": "detune", "hand.rate": "lfoRate"][id]!]
        }
        guard let n = PadsModel.knob(id, "level.") else { return nil }
        if n == 0 { return app.strip(at: app.routes[Mixer.routeDrums])?.fader }
        return n <= app.instruments.count ? app.instruments[n - 1].synth.knobs["volume"] : nil
    }

    /// More knobs that go with the hand, for a second bank.
    private static let more = ["hand.level": "Level of what the pads play", "hand.attack": "Attack of the synth in hand", "hand.lfo": "LFO to cutoff of the synth in hand",
                               "hand.detune": "Detune of the synth in hand", "hand.rate": "LFO rate of the synth in hand"]
    /// Knobs that go through a list, or walk the screen: a notch is a step, wherever the knob stands.
    static let steps = ["step.speed": "REPEAT's hits per bar, or the ARP's speed while it runs", "step.gate": "GATE: how long a repeated note lasts",
                        "step.arp": "ARP direction", "walk.x": "Walk the screen: left and right", "walk.y": "Walk the screen: up and down"]
    @ObservationIgnored private var notches: [String: Int] = [:]

    /// A knob of `steps` was turned by some notches.
    func turn(_ id: String, by ticks: Int) {
        guard ticks != 0 else { return }
        let each = id.hasPrefix("walk.") ? 2 : 6
        var sum = notches[id] ?? 0
        if sum.signum() != ticks.signum() { sum = 0 }
        sum += ticks
        let by = sum / each
        notches[id] = sum - by * each
        guard by != 0 else { return }
        func moved(_ index: Int, _ count: Int) -> Int { min(count - 1, max(0, index + by)) }
        let onNotes = (mode == .notes || (mode == .split && !splitFX)) && noteKit == nil, synth = noteInstrument.synth
        switch id {
        case "walk.x": Walk.shared.move(across: by)
        case "walk.y": Walk.shared.move(down: by)
        case "step.speed":
            if let input = inputInHand {
                let bars = [1, 2, 4]
                input.loopBars = bars[moved(bars.firstIndex(of: input.loopBars) ?? 1, bars.count)]
            } else if onNotes, synth.arp.isOn {
                synth.setArp(rate: Synth.arpOrder[moved(Synth.arpOrder.firstIndex(of: synth.arpRate) ?? 2, Synth.arpOrder.count)])
            } else if onNotes {
                // The speeds, and after the fastest one the ready sequences, as in REPEAT's list. It does not switch REPEAT on.
                let choice = moved(repeatChoice, repeatChoices.count), names = PadsModel.repeatNames.count
                notePattern = max(0, choice - names + 1)
                setRepeat(on: repeatOn, rate: choice < names ? choice : nil)
            } else { setRepeat(on: repeatOn, rate: moved(repeatRate, PadsModel.repeatNames.count)) }
        case "step.gate": noteGate = PadsModel.gates[moved(PadsModel.gates.firstIndex(of: noteGate) ?? 1, PadsModel.gates.count)]
        case "step.arp": synth.setArp(mode: moved(synth.arpMode, SynthModel.arpModes.count))
        default: return
        }
        if !id.hasPrefix("walk.") { app.saveSoon() }
    }

    /// The control such a knob turns now. On LOOPS, SPLIT and STAGE it stays with the instrument last in hand.
    func handParam(_ n: Int) -> Param? {
        guard n >= 0, n < PadsModel.handKnobs else { return nil }
        if let input = inputInHand { return input.param(ofKnob: "hand.\(n + 1)") }
        if target == .fx { return n < app.fx.count ? app.fx[n].mix : nil }
        var source = target
        if source == .loops || source == .stage || source == .split { source = lastPlayed }
        if case .instrument(let i) = source, let instrument = app.instrument(i), instrument.kit == nil {
            return instrument.synth.knobs[["cutoff", "reso", "env", "ar"][n]]
        }
        guard let out = channelInHand else { return nil }
        // With the filter on a knob of its own, these are the level and, in a column, low, mid and high.
        let own = app.midi.bindings.contains { $0.target == PadsModel.channelFilter }
        return own ? [out.fader, out.hi, out.lo, out.mid][n] : [out.filter, out.lo, out.mid, out.hi][n]
    }
    /// The drums or the instrument the pads played last.
    @ObservationIgnored private var lastPlayed: Target = .drums

    func step(_ by: Int) {
        let all = targets
        let at = all.firstIndex(of: target) ?? 0
        go(to: all[(at + by + all.count) % all.count])
    }
    @ObservationIgnored var samplePaths = [String](repeating: "", count: DrumMachine.padCount)
    @ObservationIgnored private var punched: [Int: [(unit: Int, slot: Int)]] = [:]
    /// The instrument each held pad of the NOTES face is sounding on.
    @ObservationIgnored private var playing: [Int: Held] = [:]
    /// The amounts the effects of a held pad had before the hand slid: they come back when it lets go.
    @ObservationIgnored private var slid: [Int: [(unit: Int, slot: Int, amount: Float)]] = [:]
    @ObservationIgnored private var repeater: DispatchSourceTimer?
    @ObservationIgnored private var drumRepeater: DispatchSourceTimer?
    @ObservationIgnored private var seen = [Int](repeating: 0, count: DrumMachine.padCount)
    @ObservationIgnored private var struck = [Double](repeating: -10, count: DrumMachine.padCount)
    @ObservationIgnored private var app: AppModel { AppModel.shared }

    init(drums: DrumMachine) {
        self.drums = drums
        triggers = (0..<DrumMachine.padCount).map { i in
            Trigger("pad.\(i + 1)", "\(i + 1)", .pads, down: { [unowned self] in self.press(i) }, up: { [unowned self] in self.release(i) })
        }
        drumTriggers = (0..<DrumMachine.padCount).map { i in
            Trigger("drum.\(i + 1)", DrumKit.names[i], .pads, down: { [unowned self] in
                if self.app.midi.recordKeyErases { self.selected = i; self.app.seq.erase(drum: i); return }
                self.strike(i, velocity: self.drumTriggers[i].velocity); self.drumTriggers[i].velocity = 1 },
                    up: { [unowned self] in self.drums.held[i] = 0 })
        }
        nextTarget = Trigger("pad.next", "PADS ▶", .pads) { [unowned self] in self.step(1) }
        prevTarget = Trigger("pad.prev", "PADS ◀", .pads) { [unowned self] in self.step(-1) }
        run = Trigger("pad.run", "RUN STEPS", .pads) { [unowned self] in if self.running { self.setRunning(false) } else { self.app.seq.start() } }
        latchKey = Trigger("pad.latch", "PADS LATCH", .pads) { [unowned self] in self.latch.toggle(); self.app.saveSoon() }
        repeatKey = Trigger("pad.repeat", "PADS REPEAT", .pads) { [unowned self] in self.setRepeat(on: !self.repeatOn); self.app.saveSoon() }
        // A device's own repeat key: REPEAT when tapped, the ARP when held; while the frame of the walk is up it presses what is in it.
        actKey = tapOrHold("pad.act", "PADS REPEAT (hold: ARP), or press what the walk is on", tap: { [unowned self] in
            if Walk.shared.press() { return }
            self.setRepeat(on: !self.repeatOn); self.app.saveSoon()
        }, hold: { [unowned self] in
            if Walk.shared.other() { return }
            guard self.mode == .notes || (self.mode == .split && !self.splitFX) else { return }
            self.app.setArp(!self.noteInstrument.synth.arp.isOn, instrument: self.noteInstrument.index)
        })
        recordKey = Trigger("seq.rec", "SEQUENCER REC", .pads) { [unowned self] in
            self.app.seq.recordPressed()
        }
        // Keys for a device, doing what is printed on them: play starts, pause stops everything that sounds.
        // Play while it plays has nothing to start: held, it takes back the last recording.
        playKey = Trigger("seq.play", "SEQUENCER PLAY (hold: UNDO)", .pads, down: { [unowned self] in
            self.playKeyAt = CACurrentMediaTime()
            let ran = self.running
            if !ran { self.app.seq.start(); guard self.app.seq.keyCleared || self.inputInHand?.justCleared == true else { return } }
            if ran, self.app.seq.soloFromLoops { self.setRunning(true) }
            // Only a key that is known to say when it is let go: on one that stays lit nothing tells a hold.
            guard self.playKeyLetsGo || self.app.midi.tellsLetGo else { return }
            let held = DispatchWorkItem { [unowned self] in
                Log.write("seq   PLAY held: undo")
                if let input = self.inputInHand, input.canUndoLoop { input.undoLoop() } else { self.app.seq.undo() }
            }
            self.undoHold = held
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: held)
        }, up: { [unowned self] in self.undoHold?.cancel(); self.undoHold = nil
            if CACurrentMediaTime() - self.playKeyAt < 0.45 { self.playKeyLetsGo = true }
        })
        stopKey = Trigger("seq.stop", "SEQUENCER STOP", .pads) { [unowned self] in self.stopAll() }
        // Two keys that do one thing when tapped and another when held.
        prevKey = tapOrHold("pad.prevKey", "PADS ◀ (hold: LOOPS)", tap: { [unowned self] in self.step(-1) }, hold: { [unowned self] in self.jump(to: .loops) })
        nextKey = tapOrHold("pad.nextKey", "PADS ▶ (hold: LATCH)", tap: { [unowned self] in self.step(1) }, hold: { [unowned self] in self.latch.toggle(); self.app.saveSoon() })
        let fixed: [(String, String, Target)] = [("drums", "DRUMS", .drums), ("loops", "LOOPS", .loops), ("split", "SPLIT", .split), ("fx", "FX", .fx), ("stage", "STAGE", .stage)]
        let instruments = (0..<8).map { ("inst\($0)", "INSTRUMENT \($0 + 1)", Target.instrument($0)) }
        let inputs = (0..<Mixer.maxInputs).map { ("input\($0)", "INPUT \($0 + 1)", Target.input($0)) }
        for (id, name, target) in fixed + instruments + inputs {
            targetKeys[id] = Trigger("pad.to.\(id)", "PADS: \(name)", .pads) { [unowned self] in self.jump(to: target) }
        }
    }

    // MARK: What a pad is, in the current mode

    /// Steps read like text: the top-left pad is step 1.
    private func stepIndex(_ pad: Int) -> Int { (3 - pad / 4) * 4 + pad % 4 }

    /// Which saved snapshot a pad of the stage face stands for: they read like text from the
    /// second row down, under the row of scenes.
    private func snapshotIndex(_ pad: Int) -> Int { (2 - pad / 4) * 4 + pad % 4 }

    /// The bar of the pattern the step pads show.
    var stepBar: Int { followBar ? (playingBar ?? min(shownBar, bars - 1)) : min(shownBar, bars - 1) }
    /// The bar the performer turned the step pads to. It stays put while the pattern plays on, so the
    /// steps being marked do not slide away; FOLLOW lets the pads turn with the playhead instead.
    var shownBar = 0
    var followBar = false
    /// How many bars the pattern being edited has.
    var bars: Int { max(1, (drums.length(drums.editPattern) + DrumMachine.stepCount - 1) / DrumMachine.stepCount) }
    /// The bar the playhead is in, when the pattern on the pads is the one playing.
    var playingBar: Int? { running && drums.pattern == drums.editPattern ? drums.currentStep / DrumMachine.stepCount : nil }

    func label(_ pad: Int) -> String {
        let (face, pad) = part(pad)
        switch face {
        case .drum: return custom[pad].isEmpty ? DrumKit.names[pad] : custom[pad]
        case .cue: return "\(pad < 8 ? "A" : "B") \(pad % 8 + 1)"
        case .fx:
            let unit = pad / 4, col = pad % 4
            guard unit < app.fx.count else { return "" }
            return col < 3 ? app.fx[unit].slots[col].type.name : "ALL"
        case .stage:
            if pad >= 12 {
                let scenes = StageRenderer.shared.scenes
                return pad - 12 < scenes.count ? scenes[pad - 12].name : ""
            }
            let k = snapshotIndex(pad), count = app.snapshots.names.count
            // The first free pad offers to keep the surface as it is now.
            return k < count ? app.snapshots.names[k] : (k == count ? "+ SAVE" : "")
        case .steps: return "\(stepIndex(pad) + 1)"
        case .notes:
            if let kit = noteKit { return kit.name(pad) }
            return PadsModel.noteName(note(of: pad)) + (padChord[pad] == 0 ? "" : " " + ["", "5", "maj", "min", "8"][padChord[pad]])
        case .split: return ""
        case .loops: return app.seq.padLoops[pad]?.name ?? "+ KEEP"
        }
    }

    func color(_ pad: Int) -> Color {
        let (face, pad) = part(pad)
        switch face {
        case .drum, .steps:
            if face == .drum, drumTint[pad] > 0 { return PadsModel.tints[drumTint[pad]].color }
            let family = DrumKit.family(face == .steps ? selected : pad)
            return Theme.families[family]
        case .cue: return pad < 8 ? Zone.deckA.color : Zone.deckB.color
        // The scale's own first note stands out in every octave.
        case .notes:
            if noteKit != nil { return Theme.families[DrumKit.family(pad)] }
            return (note(of: pad) - noteRoot) % 12 == 0 ? Color.white : Zone.synth.color
        case .fx: return pad / 4 < Zone.effects.count ? Zone.effects[pad / 4].color : .gray
        case .stage: return pad >= 12 ? Zone.stage.color : Theme.hue(0.62, 0.5)
        case .split: return .gray
        case .loops:
            guard let loop = app.seq.padLoops[pad] else { return .gray }
            return PadsModel.loopColor(loop.instrument)
        }
    }

    /// Whether the pad shows as switched on (as opposed to flashing when hit).
    func lit(_ pad: Int) -> Bool {
        let physical = pad
        let (face, pad) = part(pad)
        switch face {
        case .drum: return drumLatched.contains(pad)
        case .cue: return app.decks[pad < 8 ? 0 : 1].hotCues[pad % 8] != nil
        case .fx:
            let unit = pad / 4, col = pad % 4
            guard unit < app.fx.count else { return false }
            if col < 3 { return app.fx[unit].unit.slots[col].on }
            return (0..<3).allSatisfy { app.fx[unit].unit.slots[$0].on }
        case .stage:
            if pad >= 12 { return app.stage.scene == pad - 12 }
            let k = snapshotIndex(pad)
            return k < app.snapshots.names.count && app.snapshots.names[k] == app.snapshots.last
        case .steps: return drums.step(selected, stepIndex(pad)) > 0
        case .notes:
            // A drum flashes when it is struck; only one that is held repeating stays lit.
            if noteKit != nil { return latch && repeatOn && playing[physical] != nil }
            return playing[physical] != nil || noteInstrument.synth.engine.isNoteActive(note(of: pad))
        case .split: return false
        case .loops: return app.seq.loopPlaying(pad)
        }
    }

    /// How brightly a pad is flashing, 0...1: when its drum sounds (sequencer and scripts
    /// included) and, in the other modes, when it is pressed.
    func glow(_ pad: Int, now: Double) -> Double {
        let (face, sound) = part(pad)
        if face == .drum, drums.hits[sound] != seen[pad] {
            seen[pad] = drums.hits[sound]
            struck[pad] = now
        }
        if face == .notes, let kit = noteKit, kit.machine.hits[sound] != seen[pad] {
            seen[pad] = kit.machine.hits[sound]
            struck[pad] = now
        }
        return max(0, min(1, exp(-(now - struck[pad]) * 7)))
    }

    func enabled(_ pad: Int) -> Bool { [.drum, .steps, .cue, .notes].contains(part(pad).face) || !label(pad).isEmpty }

    // MARK: Pressing

    private func press(_ physical: Int) {
        let velocity = triggers[physical].velocity
        let (face, pad) = part(physical)
        if app.midi.recordKeyErases {
            // The REC key is held: the pad takes its sound out of the pattern and stays silent.
            if face == .drum { selected = pad; app.seq.erase(drum: pad) }
            if face == .notes {
                let root = note(of: pad)
                noteKit?.selected = pad
                app.seq.erase(notes: chord(pad).map { root + $0 }, instrument: noteTarget)
            }
            if face == .drum || face == .notes { triggers[physical].velocity = 1; return }
        }
        if face != .drum { struck[physical] = Date().timeIntervalSinceReferenceDate }
        switch face {
        case .loops:
            app.seq.loopDown(pad)
        case .drum:
            // Latched and repeating: the drum goes on by itself until its pad is pressed again.
            if latch, repeatOn {
                if drumLatched.contains(pad) { drumLatched.remove(pad); drums.held[pad] = 0; break }
                drumLatched.insert(pad)
            }
            strike(pad, velocity: velocity * drumForce)
        case .cue:
            app.decks[pad < 8 ? 0 : 1].hotCue(pad % 8)
        case .fx:
            let unit = pad / 4, col = pad % 4
            guard unit < app.fx.count else { return }
            let slots = col < 3 ? [col] : [0, 1, 2]
            if col < 3 { fxFocus = pad }
            if latch {
                // Latched, a pad is a switch: a press turns its effect on, the next one off.
                let on = !slots.allSatisfy { app.fx[unit].unit.slots[$0].on }
                for s in slots { app.setSlot(unit, s, on: on) }
                break
            }
            // Hold to punch an effect in; whatever was off before goes off again on release.
            var turned: [(unit: Int, slot: Int)] = []
            for s in slots where !app.fx[unit].unit.slots[s].on {
                app.setSlot(unit, s, on: true)
                turned.append((unit, s))
            }
            punched[physical] = turned
            slid[physical] = slots.map { (unit, $0, app.fx[unit].slots[$0].amount.value) }
        case .stage:
            if pad >= 12 {
                let i = pad - 12
                guard i < StageRenderer.shared.scenes.count else { return }
                if i < app.sceneButtons.count { app.sceneButtons[i].press() } else { app.stage.scene = i }
            } else {
                let k = snapshotIndex(pad), names = app.snapshots.names
                if k < names.count {
                    app.snapshots.recall(names[k])
                } else if k == names.count {
                    var n = names.count + 1
                    while names.contains("An \(n)") { n += 1 }
                    _ = app.snapshots.save("An \(n)")
                }
            }
        case .notes:
            // Latched and already sounding: this press lets it go.
            if playing[physical] != nil { endNotes(physical); if latch { break } }
            // A pad is a key of the instrument, or a chord of it: held as long as the pad is.
            // On a kit the level is the drum's own, and a light touch is a light strike.
            noteKit?.selected = pad
            let root = note(of: pad), hit = noteKit != nil ? max(0.05, velocity * noteForce) : max(0.15, max(0.3, velocity) * noteLevel[pad] * noteForce)
            let notes = chord(pad).map { root + $0 }.filter { $0 <= 127 }
            let keys = notes.indices.map { 20_000 + physical * 8 + $0 }
            let instrument = noteInstrument
            for (key, note) in zip(keys, notes) { instrument.synth.noteDown(key: key, note: note, velocity: hit) }
            playing[physical] = (instrument.index, keys, notes, hit)
            if repeatOn { startRepeater() }
        case .steps:
            toggleStep(stepIndex(pad), velocity: velocity)
        case .split: break
        }
        triggers[physical].velocity = 1
    }

    /// A drum is hit: from a pad, from the drum block or from MIDI. Its own level scales the blow.
    func strike(_ sound: Int, velocity: Float) {
        let hit = max(0.05, velocity * drumLevel[sound])
        lastHit[sound] = hit
        if TakeModel.listening { app.takes.struck(sound, hit: hit) }
        drums.hit(sound, velocity: hit)
        app.seq.padPlayed(sound, velocity: hit)
        drums.held[sound] = UInt8(max(1, min(127, hit * 127)))
        selected = sound
        if repeatOn { writeRepeats() }
    }

    /// A strike of a take: as loud as it was, whatever the pads are on now.
    func replay(drum sound: Int, hit: Float) {
        lastHit[sound] = hit
        drums.hit(sound, velocity: hit)
        app.seq.padPlayed(sound, velocity: hit)
        drums.held[sound] = UInt8(max(1, min(127, hit * 127)))
        if mode == .drum { selected = sound; VisualBus.shared.hit(frame: triggers[sound].frame, hue: Float(Zone.pads.hue), strength: 1) }
        if repeatOn { writeRepeats() }
    }

    /// REPEAT strikes a held drum again and again inside the sound engine. While the sequencer is
    /// recording, those strikes are written to the pattern too, not only the first one: this follows
    /// the same grid from here and writes each strike as it passes.
    private func writeRepeats() {
        guard drumRepeater == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        var last = Int((app.mixer.transport / max(0.0625, drums.repeatBeats)).rounded(.down))
        timer.schedule(deadline: .now() + 0.015, repeating: 0.015, leeway: .milliseconds(2))
        timer.setEventHandler { [unowned self] in
            let held = (0..<DrumMachine.padCount).filter { drums.held[$0] > 0 }
            guard repeatOn, !held.isEmpty else { drumRepeater?.cancel(); drumRepeater = nil; return }
            let period = max(0.0625, drums.repeatBeats)
            let now = Int((app.mixer.transport / period).rounded(.down))
            // After a jump of the transport there is nothing to catch up on.
            if now < last || now > last + 8 { last = now; return }
            while last < now {
                last += 1
                for pad in held { app.seq.padPlayed(pad, velocity: Float(drums.held[pad]) / 127, at: Double(last) * period) }
            }
        }
        drumRepeater = timer
        timer.resume()
    }

    private func release(_ physical: Int) {
        if part(physical).face == .loops { app.seq.loopUp(physical); return }
        // A drum is held under its own number, whichever pad of the face it sits on. A latched one stays held.
        if !drumLatched.contains(physical) { drums.held[physical] = 0 }
        // Latched, a drum is kept only while it repeats: without REPEAT there is nothing to keep.
        if !latch || (noteKit != nil && !repeatOn) { endNotes(physical) }
        if let turned = punched.removeValue(forKey: physical) {
            for t in turned { app.setSlot(t.unit, t.slot, on: false) }
        }
        if let before = slid.removeValue(forKey: physical) {
            for b in before { app.fx[b.unit].slots[b.slot].amount.set(b.amount) }
        }
    }

    /// The octave, the root or the scale changed under notes that are sounding: what is held or
    /// latched moves to its pad's new note at once, instead of ringing on at the old pitch.
    private func retune() {
        for (physical, held) in playing {
            let (face, pad) = part(physical)
            guard face == .notes, let synth = app.instrument(held.instrument)?.synth else { continue }
            let root = note(of: pad)
            let notes = chord(pad).map { root + $0 }.filter { $0 <= 127 }
            guard notes != held.notes else { continue }
            for key in held.keys { synth.noteUp(key: key) }
            let keys = notes.indices.map { 20_000 + physical * 8 + $0 }
            for (key, note) in zip(keys, notes) { synth.noteDown(key: key, note: note, velocity: held.velocity) }
            playing[physical] = (held.instrument, keys, notes, held.velocity)
        }
    }

    /// How far above its note a pad's notes are: its chord, or the one drum of a kit.
    private func chord(_ pad: Int) -> [Int] { noteKit != nil ? [0] : PadsModel.chords[padChord[pad]].steps }

    private func endNotes(_ physical: Int) {
        guard let held = playing.removeValue(forKey: physical) else { return }
        for key in held.keys { app.instrument(held.instrument)?.synth.noteUp(key: key) }
        if playing.isEmpty { repeater?.cancel(); repeater = nil }
    }

    /// Lets go of everything the pads hold: latched notes too. Called when the face changes.
    func releaseAll() {
        for pad in Array(playing.keys) { endNotes(pad) }
        for pad in Array(punched.keys) + Array(slid.keys) { release(pad) }
    }

    // MARK: The pointer on a pad
    // What the pad's gesture on screen calls. Kept here, apart from the gesture, so it can be tested:
    // an event made inside the process does not reach a SwiftUI gesture, but it can call these.

    /// How hard a press lands by where on the pad it falls: soft at the top, hard at the bottom.
    static func pressure(y: CGFloat, height: CGFloat) -> Float { Float(min(1, max(0.35, 0.4 + y / max(1, height) * 0.65))) }

    /// The pointer comes down on a pad, `y` points from its top.
    func pointerDown(_ pad: Int, y: CGFloat, height: CGFloat) {
        guard pad >= 0, pad < triggers.count else { return }
        triggers[pad].velocity = PadsModel.pressure(y: y, height: height)
        triggers[pad].press()
    }

    /// The pointer moves while the pad is held: on an effect pad it turns the effect up and down.
    func pointerMove(_ pad: Int, by points: CGFloat) { slide(pad, by: points) }

    /// The pointer lets the pad go.
    func pointerUp(_ pad: Int) {
        guard pad >= 0, pad < triggers.count else { return }
        triggers[pad].release()
    }

    /// The hand slides on a held effect pad: up for more of the effect, down for less. Letting go
    /// puts the amount back where it was.
    func slide(_ physical: Int, by points: CGFloat) {
        guard let before = slid[physical] else { return }
        for b in before { app.fx[b.unit].slots[b.slot].amount.set(min(1, max(0, b.amount - Float(points / 110)))) }
    }

    /// REPEAT on the notes: the pads that are held, or latched, strike again on the tempo's own grid
    /// (the one the drums repeat on), and each strike lasts its gate of the way to the next. The notes
    /// in hand follow the controls; a latched group left on another target keeps the repeat it was
    /// left with, so several instruments go on turning while the pads play something else.
    private func startRepeater() {
        guard repeater == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        var state: [String: (last: Int, open: Bool)] = [:]
        func each(_ notes: [Int: Held], _ body: (SynthModel, Int, Int, Float) -> Void) {
            for held in notes.values {
                guard let synth = app.instrument(held.instrument)?.synth else { continue }
                for (key, note) in zip(held.keys, held.notes) { body(synth, key, note, held.velocity) }
            }
        }
        timer.schedule(deadline: .now() + 0.004, repeating: 0.004, leeway: .milliseconds(1))
        timer.setEventHandler { [unowned self] in
            // "" is what the pads hold now, with the controls as they stand; the rest are the groups left behind.
            var groups: [(key: String, notes: [Int: Held], pulse: Pulse)] = parked.map { ($0.key, $0.value.notes, $0.value.pulse) }
            groups.append(("", playing, Pulse(on: repeatOn, rate: repeatRate, pattern: notePattern, gate: noteGate)))
            for group in groups where !group.notes.isEmpty {
                guard group.pulse.on else {
                    // Its repeat went off between two strikes: what is still held sounds on.
                    if state[group.key]?.open == false { each(group.notes) { synth, key, note, velocity in synth.noteDown(key: key, note: note, velocity: velocity) } }
                    state[group.key] = nil
                    continue
                }
                // A sequence runs on sixteenths; plain repeat on the chosen speed.
                // The sequences move notes up the scale, which on a drum kit would be another drum: a kit repeats plainly.
                let drums = group.notes.values.first.map { app.instrument($0.instrument)?.kit != nil } ?? false
                let pattern = drums ? 0 : min(max(0, group.pulse.pattern), PadsModel.patterns.count)
                let period = pattern > 0 ? 0.25 : max(0.0625, PadsModel.repeatBeats[min(max(0, group.pulse.rate), PadsModel.repeatBeats.count - 1)])
                let place = app.mixer.transport / period, now = Int(place.rounded(.down))
                var st = state[group.key] ?? (now, true)
                if now != st.last {
                    st.last = now
                    if pattern > 0 {
                        // The step of the bar the transport is on: a rest lets the notes go, a number moves them up.
                        let steps = PadsModel.patterns[pattern - 1].steps
                        if let up = steps[((now % steps.count) + steps.count) % steps.count] {
                            each(group.notes) { synth, key, note, velocity in synth.noteUp(key: key); if note + up <= 127 { synth.noteDown(key: key, note: note + up, velocity: velocity) } }
                            st.open = true
                        } else {
                            each(group.notes) { synth, key, _, _ in synth.noteUp(key: key) }
                            st.open = false
                        }
                    } else {
                        each(group.notes) { synth, key, note, velocity in synth.noteUp(key: key); synth.noteDown(key: key, note: note, velocity: velocity) }
                        st.open = true
                    }
                } else if st.open, group.pulse.gate < 0.99, place - Double(now) >= Double(group.pulse.gate) {
                    each(group.notes) { synth, key, _, _ in synth.noteUp(key: key) }
                    st.open = false
                }
                state[group.key] = st
            }
            for key in Array(state.keys) where !groups.contains(where: { $0.key == key && !$0.notes.isEmpty }) { state[key] = nil }
            if !pulsing { repeater?.cancel(); repeater = nil }
        }
        repeater = timer
        timer.resume()
    }

    /// A step of the bar on show is switched, for the sound the steps belong to: from a step pad or
    /// from the drum block's row. `number` counts from the left, 0...15.
    func toggleStep(_ number: Int, velocity: Float = 0.8, to on: Bool? = nil) {
        let step = min(drums.length(drums.editPattern) - 1, number + stepBar * DrumMachine.stepCount)
        let lit = drums.step(selected, step) > 0
        guard on == nil || on != lit else { return }
        drums.setStep(selected, step, lit ? 0 : UInt8(max(40, min(127, velocity * 127))))
        grooveEdited()
        gridVersion += 1
        app.saveSoon()
    }

    func stepLit(_ number: Int) -> Bool { drums.step(selected, min(drums.length(drums.editPattern) - 1, number + stepBar * DrumMachine.stepCount)) > 0 }

    /// Ready-made rhythms for one drum: so many strikes to the bar, or a place between them.
    static let fills: [(name: String, every: Int, at: Int)] = [
        ("1 to the bar", 16, 0), ("2 to the bar", 8, 0), ("4 to the bar: on every beat", 4, 0), ("8 to the bar", 2, 0), ("16 to the bar", 1, 0),
        ("Offbeat: between the beats", 4, 2), ("Backbeat: on 2 and 4", 8, 4),
    ]

    /// Writes one of them for the selected sound, over the whole pattern. Undo brings back what was there.
    func fill(_ index: Int) {
        guard index >= 0, index < PadsModel.fills.count else { return }
        let f = PadsModel.fills[index]
        app.seq.pushUndo()
        for s in 0..<drums.length(drums.editPattern) { drums.setStep(selected, s, s % f.every == f.at ? 100 : 0) }
        grooveEdited()
        gridVersion += 1
        app.saveSoon()
    }

    // MARK: Grooves: whole drum patterns in folders by style, ready-made and the performer's own

    typealias Rows = [(pad: Int, steps: String)]
    /// The ready-made grooves, a folder to a style. In a row x strikes, o strikes softly and g is a ghost.
    /// Pads: 0 kick, 1 kick 2, 2 bass, 4 snare, 5 clap, 6 snare 2, 7 perc, 8 tom 1, 9 tom 2, 10 rim,
    /// 11 shaker, 13 ride, 14 open hat, 15 hat.
    static let library: [(folder: String, grooves: [(name: String, rows: Rows)])] = [
        ("House", [
            ("House 1", [(0, "x...x...x...x..."), (5, "....x.......x..."), (14, "..x...x...x...x."), (11, "o.o.o.o.o.o.o.o.")]),
            ("House 2 · shuffled hats", [(0, "x...x...x...x..."), (5, "....x.......x..."), (15, "o.xoo.xoo.xoo.xo"), (7, "......o......o..")]),
            ("House 3 · deep", [(0, "x...x...x...x.x."), (6, "....x.......x..."), (14, "..x...x...x...x."), (10, "...o......o....."), (11, "oooooooooooooooo")]),
            ("House 4 · fill", [(0, "x...x...x...x..."), (5, "....x.......x.xx"), (14, "..x...x...x....."), (4, "............oooo")]),
        ]),
        ("Techno", [
            ("Techno 1", [(0, "x...x...x...x..."), (15, "..x...x...x...x."), (10, "...o..o...o..o.."), (5, "....x.......x..."), (7, "......o.......o.")]),
            ("Techno 2 · driving", [(0, "x...x...x...x..."), (15, "oooooooooooooooo"), (14, "..x...x...x...x."), (9, ".......o......o.")]),
            ("Techno 3 · broken", [(0, "x...x..x..x.x..."), (5, "....x.......x..."), (15, "..x...x...x...x."), (13, "o.o.o.o.o.o.o.o.")]),
            ("Techno 4 · minimal", [(0, "x...x...x...x..."), (10, "....o.......o..o"), (11, "..o...o...o...o.")]),
        ]),
        ("Psy", [
            ("Psy 1", [(0, "x...x...x...x..."), (2, ".ggg.ggg.ggg.ggg"), (15, "..x...x...x...x."), (4, "....x.......x...")]),
            ("Psy 2 · open", [(0, "x...x...x...x..."), (2, ".ggg.ggg.ggg.ggg"), (14, "..x...x...x...x."), (5, "....x.......x..."), (15, "oooooooooooooooo")]),
            ("Psy 3 · roll", [(0, "x...x...x...x..."), (2, ".ggg.ggg.ggg.ggg"), (4, "....x.......xxxx"), (15, "..x...x...x...x.")]),
        ]),
        ("Breaks", [
            ("Breakbeat 1", [(0, "x......x..x....."), (4, "....x.......x..."), (15, "x.o.x.o.x.o.x.o."), (14, "..............x.")]),
            ("Breakbeat 2", [(0, "x.x.......x..x.."), (4, "....x..x....x..."), (15, "x.x.x.x.x.x.x.x.")]),
            ("Breakbeat 3 · busy", [(0, "x.x.......xx...."), (4, "....x..o.o..x..o"), (13, "x.x.x.x.x.x.x.x.")]),
        ]),
        ("Hip hop", [
            ("Boom bap 1", [(0, "x.......x.x....."), (4, "....x.......x..."), (15, "x.x.x.x.x.x.x.x.")]),
            ("Boom bap 2", [(0, "x......x.x......"), (4, "....x.......x..."), (15, "x.xxx.x.x.xxx.x.")]),
            ("Half time", [(0, "x.........x....."), (4, "........x......."), (15, "x.x.x.x.x.x.x.x."), (14, "......o.......o.")]),
            ("Trap", [(0, "x.....x...x....."), (5, "........x......."), (15, "x.x.x.xxx.x.xxxx"), (14, "..............o.")]),
        ]),
        ("Latin", [
            ("Dembow 1", [(0, "x...x...x...x..."), (4, "...x..x....x..x."), (15, "x.x.x.x.x.x.x.x.")]),
            ("Dembow 2", [(0, "x...x...x...x..."), (10, "...x..x....x..x."), (11, "oooooooooooooooo"), (5, "....x.......x...")]),
            ("Afro", [(0, "x.....x...x....."), (7, "..x..x....x..x.."), (11, "o.o.o.o.o.o.o.o."), (10, "....x.......x...")]),
        ]),
        ("Hand drums (Ethnic kit)", [
            // Doum is TOM 1, tek is PERC, ka is RIM; the jingles keep the eighths. No kick: the doum is the low stroke.
            ("Maksum", [(8, "x.......x......."), (7, "..x...x.....x..."), (10, "....o.....o...o."), (11, "o.o.o.o.o.o.o.o.")]),
            ("Baladi", [(8, "x.x.....x......."), (7, "......x.....x..."), (10, "....o.....o...o."), (11, "o.o.o.o.o.o.o.o.")]),
            ("Saidi", [(8, "x.....x.x......."), (7, "..x.........x..."), (10, "....o.....o...o."), (11, "o.o.o.o.o.o.o.o.")]),
            ("Ayoub", [(8, "x...x...x...x..."), (7, "...x..x....x..x."), (11, "o.o.o.o.o.o.o.o.")]),
            ("Maksum with bendir", [(8, "x.......x......."), (7, "..x...x.....x..."), (4, "....o.......o..."), (9, "..........o....."), (11, "o.o.o.o.o.o.o.o.")]),
        ]),
        ("Basics", [
            ("Four on the floor", [(0, "x...x...x...x...")]),
            ("Kick and clap", [(0, "x...x...x...x..."), (5, "....x.......x...")]),
            ("Kick and offbeat hat", [(0, "x...x...x...x..."), (14, "..x...x...x...x.")]),
            ("Backbeat", [(0, "x.......x......."), (4, "....x.......x..."), (15, "x.x.x.x.x.x.x.x.")]),
        ]),
    ]

    /// A groove the performer kept: the drum steps of a pattern, by pad, in a folder of their own naming.
    struct Groove: Codable { var name: String; var bars: Int; var cells: [[Int]]; var folder: String? }
    var myGrooves: [Groove] = []
    /// The kit the drums had before a hand-drum groove brought the Ethnic one.
    @ObservationIgnored private var kitBefore: Int?
    static let myFolder = "Mine"
    /// The performer's folders, in the order they were first used.
    var myFolders: [String] {
        var seen: [String] = []
        for g in myGrooves { let f = g.folder ?? PadsModel.myFolder; if !seen.contains(f) { seen.append(f) } }
        return seen
    }
    func grooves(in folder: String) -> [Groove] { myGrooves.filter { ($0.folder ?? PadsModel.myFolder) == folder } }

    /// The groove each of the four patterns was given, as "folder/name", to show on the key; empty when
    /// none was. A star after it says its steps were changed by hand since; ×2 and ÷2 its pace.
    var grooveNames = [String](repeating: "", count: DrumMachine.patternCount)
    private var grooveID: String { grooveNames[min(max(0, drums.editPattern), grooveNames.count - 1)] }
    func nameGroove(_ name: String) { grooveNames[min(max(0, drums.editPattern), grooveNames.count - 1)] = name }
    /// The steps were changed by hand: the pattern is no longer exactly the groove it was given.
    private func grooveEdited() { let n = grooveID; if !n.isEmpty, !n.hasSuffix("*") { nameGroove(n + "*") } }
    /// The folder and the name the pattern's groove was taken from, without the marks after it.
    var grooveOrigin: (folder: String, name: String)? {
        var id = grooveID
        for mark in ["*", " ×2", " ÷2", "*"] where id.hasSuffix(mark) { id.removeLast(mark.count) }
        guard let slash = id.firstIndex(of: "/") else { return nil }
        return (String(id[..<slash]), String(id[id.index(after: slash)...]))
    }
    /// What the key shows: the groove's name with its marks.
    var grooveName: String { grooveID.firstIndex(of: "/").map { String(grooveID[grooveID.index(after: $0)...]) } ?? grooveID }
    /// Where the groove stands in its folder, as "2/4", for the keys that step through it.
    var groovePlace: String {
        guard let o = grooveOrigin else { return "" }
        let names = folderNames(o.folder)
        guard let at = names.firstIndex(of: o.name) else { return "" }
        return "\(at + 1)/\(names.count)"
    }
    private func folderNames(_ folder: String) -> [String] {
        if let ready = PadsModel.library.first(where: { $0.folder == folder }) { return ready.grooves.map(\.name) }
        return grooves(in: folder).map(\.name)
    }

    /// Writes a ready-made groove over the drums of the pattern on the pads, in every bar. Undo brings back what was there.
    func applyGroove(folder: Int, _ index: Int) {
        guard folder >= 0, folder < PadsModel.library.count, index >= 0, index < PadsModel.library[folder].grooves.count else { return }
        let groove = PadsModel.library[folder].grooves[index]
        app.seq.pushUndo()
        let length = drums.length(drums.editPattern)
        for pad in 0..<DrumMachine.padCount { for s in 0..<length { drums.setStep(pad, s, 0) } }
        for row in groove.rows {
            let steps = Array(row.steps)
            for s in 0..<length {
                let c = steps[s % steps.count]
                // x a full strike, o a softer one, g a ghost under the others.
                if c != "." { drums.setStep(row.pad, s, c == "o" ? 70 : (c == "g" ? 46 : 105)) }
            }
        }
        nameGroove(PadsModel.library[folder].folder + "/" + groove.name)
        // The hand-drum grooves are written for the hand drums: they bring the Ethnic kit with them, and a
        // groove of another style puts back the kit that was there before.
        let ethnic = DrumKit.kits.firstIndex { $0.name == "Ethnic" }
        if PadsModel.library[folder].folder.hasPrefix("Hand drums") {
            if let ethnic, kit != ethnic { kitBefore = kit; setKit(ethnic) }
        } else if let before = kitBefore {
            if kit == ethnic { setKit(before) }
            kitBefore = nil
        }
        gridVersion += 1
        app.saveSoon()
    }

    /// Keeps the drums of the pattern on the pads as a groove of the performer's own, in a folder.
    func saveGroove(_ name: String, folder: String = PadsModel.myFolder) {
        let clean = name.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "/", with: "-")
        var place = folder.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "/", with: "-")
        guard !clean.isEmpty else { return }
        // A folder of the performer's never takes the name of a ready-made one.
        if place.isEmpty { place = PadsModel.myFolder }
        if PadsModel.library.contains(where: { $0.folder == place }) { place += " (mine)" }
        let length = drums.length(drums.editPattern)
        let cells = (0..<DrumMachine.padCount).map { pad in (0..<length).map { Int(drums.step(pad, $0)) } }
        myGrooves.removeAll { $0.name == clean && ($0.folder ?? PadsModel.myFolder) == place }
        myGrooves.append(Groove(name: clean, bars: max(1, length / DrumMachine.stepCount), cells: cells, folder: place))
        nameGroove(place + "/" + clean)
        app.saveSoon()
    }

    func applyMyGroove(_ name: String, folder: String = PadsModel.myFolder) {
        guard let g = grooves(in: folder).first(where: { $0.name == name }), g.cells.count == DrumMachine.padCount else { return }
        app.seq.pushUndo()
        if app.seq.steps(app.seq.edit) != g.bars * DrumMachine.stepCount, [1, 2, 4].contains(g.bars) { app.seq.setDrumBars(g.bars) }
        let length = drums.length(drums.editPattern)
        for pad in 0..<DrumMachine.padCount {
            for s in 0..<length { drums.setStep(pad, s, UInt8(max(0, min(127, g.cells[pad].isEmpty ? 0 : g.cells[pad][s % g.cells[pad].count])))) }
        }
        nameGroove(folder + "/" + g.name)
        gridVersion += 1
        app.saveSoon()
    }

    /// The next or the previous groove of the folder the pattern's groove came from: a walk through one style.
    func stepGroove(_ by: Int) {
        guard let o = grooveOrigin else { applyGroove(folder: 0, 0); return }
        let names = folderNames(o.folder)
        guard !names.isEmpty else { return }
        let to = ((names.firstIndex(of: o.name) ?? -1) + by + names.count) % names.count
        if let f = PadsModel.library.firstIndex(where: { $0.folder == o.folder }) { applyGroove(folder: f, to) } else { applyMyGroove(names[to], folder: o.folder) }
    }

    /// The groove on the pads at another pace. Twice as fast: every second step is kept and the bar
    /// is played twice in the room of one. Twice as slow: the steps move apart, and the pattern grows
    /// to twice its bars when there is room (up to four). Undo brings back what was there.
    func paceGroove(faster: Bool) {
        app.seq.pushUndo()
        let length = drums.length(drums.editPattern)
        let old = (0..<DrumMachine.padCount).map { pad in (0..<length).map { drums.step(pad, $0) } }
        if !faster {
            let bars = max(1, length / DrumMachine.stepCount)
            if bars * 2 <= 4 { app.seq.setDrumBars(bars * 2) }
        }
        let now = drums.length(drums.editPattern)
        for pad in 0..<DrumMachine.padCount {
            for s in 0..<now {
                let v: UInt8 = faster ? old[pad][(s * 2) % length] : (s % 2 == 0 && s / 2 < length ? old[pad][s / 2] : 0)
                drums.setStep(pad, s, v)
            }
        }
        // The name says the pace it is played at now.
        let id = grooveID
        let base = id.replacingOccurrences(of: " ×2", with: "").replacingOccurrences(of: " ÷2", with: "")
        if !base.isEmpty {
            let was = id.hasSuffix(" ×2") ? 1 : (id.hasSuffix(" ÷2") ? -1 : 0), pace = was + (faster ? 1 : -1)
            nameGroove(base + (pace > 0 ? " ×2" : (pace < 0 ? " ÷2" : "")))
        }
        gridVersion += 1
        app.saveSoon()
    }

    func deleteGroove(_ name: String, folder: String = PadsModel.myFolder) {
        myGrooves.removeAll { $0.name == name && ($0.folder ?? PadsModel.myFolder) == folder }
        app.saveSoon()
    }

    func deleteFolder(_ folder: String) { myGrooves.removeAll { ($0.folder ?? PadsModel.myFolder) == folder }; app.saveSoon() }

    // MARK: Snaps: four moments of an instrument's pads, to go between with one press

    /// What the pads were doing on an instrument: the notes they held and how they were played.
    struct Snap: Codable { var latch: Bool; var repeatOn: Bool; var rate: Int; var pattern: Int; var gate: Float; var root: Int; var scale: Int; var pads: [Int] }
    static let snapCount = 4
    /// By target, four places; nil is an empty one.
    var snaps: [String: [Snap?]] = [:]
    /// The snap each target was last put to.
    var snapOn: [String: Int] = [:]

    func hasSnap(_ slot: Int) -> Bool { (snaps[key(target)] ?? []).indices.contains(slot) && snaps[key(target)]?[slot] != nil }

    /// Keeps what the pads are doing now in one of the four places of the instrument in hand.
    func saveSnap(_ slot: Int) {
        guard case .instrument = target, slot >= 0, slot < PadsModel.snapCount else { return }
        var list = snaps[key(target)] ?? [Snap?](repeating: nil, count: PadsModel.snapCount)
        while list.count < PadsModel.snapCount { list.append(nil) }
        list[slot] = Snap(latch: latch, repeatOn: repeatOn, rate: repeatRate, pattern: notePattern, gate: noteGate, root: noteRoot, scale: noteScale, pads: playing.keys.sorted())
        snaps[key(target)] = list
        snapOn[key(target)] = slot
        app.saveSoon()
    }

    /// Goes to a kept moment: what is held now lets go, the settings come back, and its pads are pressed again.
    func recallSnap(_ slot: Int) {
        guard case .instrument = target, let snap = (snaps[key(target)] ?? []).indices.contains(slot) ? snaps[key(target)]?[slot] : nil else { return }
        for pad in Array(playing.keys) { endNotes(pad) }
        noteRoot = min(108, max(0, snap.root))
        noteScale = min(PadsModel.scales.count - 1, max(0, snap.scale))
        notePattern = min(PadsModel.patterns.count, max(0, snap.pattern))
        noteGate = min(1, max(0.1, snap.gate))
        latch = snap.latch || !snap.pads.isEmpty
        setRepeat(on: snap.repeatOn, rate: min(PadsModel.repeatNames.count - 1, max(0, snap.rate)))
        for pad in snap.pads where pad >= 0 && pad < 16 { triggers[pad].velocity = 0.85; press(pad) }
        snapOn[key(target)] = slot
        app.saveSoon()
    }

    func clearSnap(_ slot: Int) {
        guard var list = snaps[key(target)], list.indices.contains(slot) else { return }
        list[slot] = nil
        snaps[key(target)] = list
        if snapOn[key(target)] == slot { snapOn[key(target)] = nil }
        app.saveSoon()
    }

    // MARK: Sequencer and repeat

    func setRunning(_ on: Bool, from: Int = Int.min) {
        if TakeModel.listening { app.takes.ran(on, was: running) }
        if on != running { Log.write("seq   \(on ? "starts" : "stops") at beat \(String(format: "%.2f", app.mixer.transport))") }
        if !on { app.seq.endRecording() }
        drums.from = from
        running = on
        // PLAY pressed: an ordinary run, whatever started it before.
        app.seq.soloFromLoops = false
        // The sequencer runs; the drums follow it unless their own channel is switched off.
        app.mixer.seqRunning = on
        drums.running = on && app.seq.drumsOn
        run.isOn = on
    }

    func setRepeat(on: Bool? = nil, rate: Int? = nil) {
        if let on { repeatOn = on; if pulsing { startRepeater() } }
        if let rate { repeatRate = rate }
        syncDrumRepeat()
    }

    /// The drums repeat by the controls while the pads are on them, and by what they were left with
    /// while latched drums go on turning under another target.
    private func syncDrumRepeat() {
        let onDrums = mode == .drum || mode == .split || mode == .steps || mode == .cue
        let pulse = onDrums || drumLatched.isEmpty ? Pulse(on: repeatOn, rate: repeatRate, pattern: 0, gate: 1) : (drumPulse ?? Pulse(on: false, rate: repeatRate, pattern: 0, gate: 1))
        drums.repeatOn = pulse.on
        drums.repeatBeats = PadsModel.repeatBeats[min(max(0, pulse.rate), PadsModel.repeatBeats.count - 1)]
        // A latched drum whose repeat went off has nothing left to do.
        if onDrums, !repeatOn { clearDrumLatch() }
    }

    /// The drums that go on repeating without a hand on them: pressed once with LATCH and REPEAT on.
    private(set) var drumLatched: Set<Int> = []
    @ObservationIgnored private var drumPulse: Pulse?

    private func clearDrumLatch() {
        for pad in drumLatched { drums.held[pad] = 0 }
        if !drumLatched.isEmpty { drumLatched = [] }
    }

    // MARK: What the pads hold, for the sequencer

    /// Whether the pads hold latched notes on an instrument: on the target in hand, or left on another.
    func latched(instrument: Int) -> Bool {
        if latch, playing.values.contains(where: { $0.instrument == instrument }) { return true }
        return parked.values.contains { group in group.notes.values.contains { $0.instrument == instrument } }
    }

    /// Whether drums are latched (going on repeating with no hand on them).
    var drumsLatched: Bool { !drumLatched.isEmpty }

    /// Lets go of the notes the pads hold on an instrument (latched, or left on another target): the
    /// sequencer has taken them over with KEEP.
    func releaseLatched(instrument: Int) {
        for (pad, held) in playing where held.instrument == instrument { endNotes(pad) }
        for (key, group) in parked {
            let mine = group.notes.filter { $0.value.instrument == instrument }
            guard !mine.isEmpty else { continue }
            for held in mine.values { for k in held.keys { app.instrument(instrument)?.synth.noteUp(key: k) } }
            var left = group
            for pad in mine.keys { left.notes[pad] = nil }
            parked[key] = left.notes.isEmpty ? nil : left
        }
        gridVersion += 1
    }

    /// Lets go of the latched drums: the sequencer has taken them over with KEEP.
    func releaseLatchedDrums() { clearDrumLatch(); gridVersion += 1 }

    /// A control of an instrument changed under notes the pads hold on it: they are struck again so
    /// the change is heard at once. Groups that repeat strike again by themselves and are left alone.
    func restrike(instrument: Int) {
        var groups: [[Int: Held]] = []
        if !repeatOn { groups.append(playing) }
        groups += parked.values.filter { !$0.pulse.on }.map(\.notes)
        for notes in groups {
            for held in notes.values where held.instrument == instrument {
                guard let synth = app.instrument(instrument)?.synth else { continue }
                for key in held.keys { synth.noteUp(key: key) }
                for (key, note) in zip(held.keys, held.notes) { synth.noteDown(key: key, note: note, velocity: held.velocity) }
            }
        }
    }

    func selectSound(_ delta: Int) {
        selected = (selected + delta + DrumMachine.padCount) % DrumMachine.padCount
        drums.hit(selected, velocity: 0.7)
    }

    /// Clears one sound's steps, or with nil the whole pattern.
    func clear(_ pad: Int?) {
        for p in 0..<DrumMachine.padCount where pad == nil || pad == p {
            for s in 0..<DrumMachine.maxSteps { drums.setStep(p, s, 0) }
        }
        if pad == nil { nameGroove("") } else { grooveEdited() }
        gridVersion += 1
        app.saveSoon()
    }

    /// The first bar of pattern A, as sessions saved before there were patterns kept it (pad * 16 + step).
    var grid: [Int] {
        get { (0..<(DrumMachine.padCount * DrumMachine.stepCount)).map { Int(drums.step(0, $0 / DrumMachine.stepCount, $0 % DrumMachine.stepCount)) } }
        set {
            for (i, v) in newValue.enumerated() where i < DrumMachine.padCount * DrumMachine.stepCount {
                drums.setStep(0, i / DrumMachine.stepCount, i % DrumMachine.stepCount, UInt8(max(0, min(127, v))))
            }
            gridVersion += 1
        }
    }

    // MARK: The user's own sounds

    /// Replaces a pad's sound with an audio file (the first ten seconds of it).
    func load(_ url: URL, on pad: Int) {
        let rate = app.mixer.sr
        loading[pad] += 1
        let turn = loading[pad]
        // A sound read before is put on at once, so a change of kit in the middle of a beat is heard on the next hit.
        if let ready = read[url.path], ready.sampleRate == rate { put(ready, url, on: pad); return }
        DispatchQueue.global(qos: .userInitiated).async {
            guard let track = try? TrackLoader.load(url: url, sampleRate: rate) else { return }
            let frames = min(track.frames, Int(rate * 10))
            let cut = TrackBuffer(frames: frames, sampleRate: rate)
            memcpy(cut.l, track.l, frames * 4)
            memcpy(cut.r, track.r, frames * 4)
            DispatchQueue.main.async {
                self.read[url.path] = cut
                // The pad was given something else while this one was being read.
                if self.loading[pad] == turn { self.put(cut, url, on: pad) }
            }
        }
    }

    /// The sounds of the performer's own read since the app started, by their file, and how many times each
    /// pad was given a sound (only the last one counts).
    @ObservationIgnored private var read: [String: TrackBuffer] = [:]
    @ObservationIgnored private var loading = [Int](repeating: 0, count: DrumMachine.padCount)

    private func put(_ sound: TrackBuffer, _ url: URL, on pad: Int) {
        drums.setSound(pad, sound)
        samplePaths[pad] = url.path
        custom[pad] = String(url.deletingPathExtension().lastPathComponent.prefix(10)).uppercased()
        kitVersion += 1
        app.saveSoon()
    }

    func resetSound(_ pad: Int) {
        loading[pad] += 1
        drums.setSound(pad, nil)
        samplePaths[pad] = ""
        custom[pad] = ""
        app.saveSoon()
    }

    // MARK: Kits and characters

    /// Bumped whenever a pad's character changes, so the screen shows the new names.
    var kitVersion = 0

    /// The character of each pad's built-in sound.
    var variants: [Int] {
        get { drums.variants }
        set {
            for (pad, v) in newValue.enumerated() where pad < DrumMachine.padCount { drums.setVariant(pad, v, install: samplePaths[pad].isEmpty) }
            kitVersion += 1
        }
    }

    /// The kit the pads make up right now, or nil when the performer mixed their own.
    var kit: Int? { DrumKit.kits.firstIndex { $0.pads == drums.variants } }
    var kitName: String { myKit?.name ?? (kitInstrument != nil ? kitSound : (kit.map { DrumKit.kits[$0].name } ?? "Your own mix")) }

    // MARK: The performer's own kits

    /// A kit kept by name: the character of each drum, the performer's own sounds (by their file), and the
    /// real kit that played, if one did.
    struct OwnKit: Codable, Equatable { var name: String; var variants: [Int]; var samples: [String]; var sound = "" }
    var myKits: [OwnKit] = []

    /// The kept kit the drums are exactly on now.
    var myKit: OwnKit? {
        let now = kitNow("")
        return myKits.first { $0.variants == now.variants && $0.samples == now.samples && $0.sound == now.sound }
    }
    func kitNow(_ name: String) -> OwnKit { OwnKit(name: name, variants: drums.variants, samples: samplePaths, sound: kitInstrument != nil ? kitSound : "") }

    /// Keeps the drums' sounds as they are now under a name; the same name again is written over. Answers the
    /// name it was kept under (a ready-made kit's name is never taken).
    @discardableResult
    func keepKit(_ name: String) -> String? {
        var clean = name.trimmingCharacters(in: .whitespaces)
        guard !clean.isEmpty else { return nil }
        if DrumKit.kits.contains(where: { $0.name.lowercased() == clean.lowercased() }) { clean += " (mine)" }
        let made = kitNow(clean)
        if let i = myKits.firstIndex(where: { $0.name.lowercased() == clean.lowercased() }) { myKits[i] = made } else { myKits.append(made) }
        kitVersion += 1
        app.saveSoon()
        return clean
    }

    func deleteKit(_ name: String) {
        myKits.removeAll { $0.name == name }
        kitVersion += 1
        app.saveSoon()
    }

    /// Puts the drums on a kept kit. Only the drums that differ change, so the beat goes on under it.
    func useKit(_ kept: OwnKit) {
        if kept.sound.isEmpty { useBuiltInKit() } else if kitInstrument == nil || kitSound != kept.sound { useRealKit(kept.sound) }
        for pad in 0..<DrumMachine.padCount {
            let file = kept.samples[pad]
            // A file that is gone leaves the drum on its character.
            let there = !file.isEmpty && FileManager.default.fileExists(atPath: file)
            let had = !samplePaths[pad].isEmpty
            if drums.variants[pad] != kept.variants[pad] { drums.setVariant(pad, kept.variants[pad], install: !had && !there) }
            if there { if samplePaths[pad] != file { load(URL(fileURLWithPath: file), on: pad) } } else if had { resetSound(pad) }
        }
        kitVersion += 1
        app.saveSoon()
    }

    // MARK: Lending the pads to a file

    /// Everything of the pads, the sequencer and the tempo, to put back after a file borrowed them.
    struct Lent {
        var setup: Setup, seq: SeqState, mode: Mode, notes: (Int, Int, Int), repeats: (Bool, Int), kit: OwnKit, kitInstrument: Int?
        var page: Sequencer.Page, keepFrom: Int??, open: Bool, bpm: Double, surface: Snapshot, last: String
        var block: (page: Int, drums: Bool, keys: Int)
    }

    /// Takes note of how everything stands and clears the pads for a file: no loops, Puls's own Classic kit.
    func lend() -> Lent {
        setRunning(false)
        app.seq.endLoops()
        let lent = Lent(setup: setup, seq: app.seq.state, mode: mode, notes: (noteTarget, noteRoot, noteScale), repeats: (repeatOn, repeatRate), kit: kitNow(""), kitInstrument: kitInstrument,
                        page: app.seq.page, keepFrom: app.seq.keepFrom, open: app.seq.open, bpm: app.manualBPM, surface: app.snapshots.capture(), last: app.snapshots.last,
                        block: (app.synthPage, app.drumsInFront, app.keys))
        releaseAll()
        clearDrumLatch()
        latch = false
        drumOff = [Bool](repeating: false, count: 16)
        kitInstrument = nil
        useKit(OwnKit(name: "", variants: DrumKit.kits[0].pads, samples: [String](repeating: "", count: DrumMachine.padCount)))
        app.seq.state = SeqState()
        app.seq.keepFrom = nil
        return lent
    }

    /// Puts it all back.
    func giveBack(_ lent: Lent) {
        setRunning(false)
        app.seq.endLoops()
        releaseAll()
        mode = lent.mode
        noteTarget = lent.notes.0; noteRoot = lent.notes.1; noteScale = lent.notes.2
        app.seq.state = lent.seq
        app.seq.page = lent.page
        app.seq.keepFrom = lent.keepFrom
        app.seq.open = lent.open
        var kit = lent.kit
        kit.sound = ""
        useKit(kit)
        kitSound = lent.setup.kitSound
        kitInstrument = lent.kitInstrument
        mode = lent.mode
        setRepeat(on: lent.repeats.0, rate: lent.repeats.1)
        setup = lent.setup
        app.setManualBPM(lent.bpm)
        app.snapshots.apply(lent.surface, beats: 0)
        app.snapshots.last = lent.last
        app.synthPage = lent.block.page
        app.drumsInFront = lent.block.drums
        app.setKeys(lent.block.keys)
        kitVersion += 1
        gridVersion += 1
    }

    // MARK: A real kit: sampled drums in a plug-in

    /// The instrument that holds the drums' real kit, when one was picked; nil is the built-in kit.
    /// The drum machine's strikes then go to that instrument's plug-in as the notes of a kit.
    var kitInstrument: Int? { didSet { app.mixer.setKitNotes(PadsModel.kitNotes(for: kitSound)); app.mixer.drumKit = kitInstrument ?? -1 } }
    /// The notes a kit's sixteen drums sit on. Most kits follow General MIDI; the orchestral drums of
    /// the factory library are laid out their own way (measured with --sound-level … --kit-notes).
    static func kitNotes(for sound: String) -> [UInt8] {
        let n = sound.lowercased()
        // Bass drum 84, field drum 86, low toms 88 and 89.
        if n.contains("epic drums low") { return [84, 89, 88, 89, 86, 86, 86, 88, 88, 89, 86, 86, 84, 86, 86, 86] }
        // Low conga 57, high strokes 55, 52 and 59, a high snare on 48.
        if n.contains("epic drums high") { return [57, 57, 57, 57, 48, 48, 59, 55, 57, 55, 52, 52, 59, 59, 55, 52] }
        return Mixer.kitNotes
    }
    /// The saved sound that kit is.
    var kitSound = ""
    static let kitInstrumentName = "DRUM KIT"
    /// The saved sounds that look like drum kits, for the kit menu.
    var realKits: [String] { app.plugins.savedSounds.filter { let n = $0.lowercased(); return n.contains("kit") || n.contains("drum") } }

    /// The drums are played by a saved sound from now on: an instrument is made for it (or the one that
    /// already holds the kit is given the new sound), and it goes to the out the drums go to.
    @discardableResult
    func useRealKit(_ sound: String) -> Bool {
        let had = kitInstrument.flatMap { app.instrument($0) }
        guard let instrument = had ?? app.addInstrument(name: PadsModel.kitInstrumentName, out: app.routes[Mixer.routeDrums]) else { return false }
        guard app.plugins.loadSavedSound(instrument.pluginSlot, sound) else {
            if had == nil { app.removeInstrument(instrument.index) }
            return false
        }
        // A sampled kit comes out hot: it starts near the level of Puls's own drums; LEVEL in its panel changes it.
        app.plugins.setGain(instrument.pluginSlot, min(app.plugins.gain(instrument.pluginSlot), 1.4))
        kitSound = sound
        kitInstrument = instrument.index
        kitVersion += 1
        app.saveSoon()
        return true
    }

    /// Back to the drums Puls makes itself; the instrument that held the real kit goes.
    func useBuiltInKit() {
        guard let index = kitInstrument else { return }
        kitInstrument = nil
        kitSound = ""
        app.removeInstrument(index)
        kitVersion += 1
        app.saveSoon()
    }

    /// Changes every pad to a ready-made kit. Pads that carry the performer's own sound keep it.
    func setKit(_ index: Int) {
        guard index >= 0, index < DrumKit.kits.count else { return }
        variants = DrumKit.kits[index].pads
        app.saveSoon()
    }

    /// Gives one pad another character and plays it once.
    func setVariant(_ pad: Int, _ variant: Int, audition: Bool = true) {
        guard pad >= 0, pad < DrumMachine.padCount else { return }
        drums.setVariant(pad, variant, install: samplePaths[pad].isEmpty)
        kitVersion += 1
        if audition { drums.hit(pad, velocity: 0.8) }
        app.saveSoon()
    }
}
