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

@Observable
final class PadsModel {
    enum Mode: Int, CaseIterable {
        case drum, cue, fx, stage, steps, notes

        /// The faces the pads offer. Hot cues have their own row of buttons on each deck, so the
        /// pads no longer double them; `cue` stays only so an older session still reads.
        static let shown: [Mode] = [.steps, .drum, .notes, .fx, .stage]

        /// One line under the selector saying what the pads do in this face.
        var hint: String {
            switch self {
            case .steps: "The selected sound's 16 steps: a lit step plays, each row is a beat"
            case .drum: "Each pad is a sound. Right-click: change the sound's character"
            case .fx: "Each row is an effect unit: press to switch an effect on or off"
            case .stage: "Top row: scenes; below: saved snapshots. Press and the desk goes to that state"
            case .notes: "Each pad is a note of the instrument picked below: the pads are a keyboard for it"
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
            }
        }
    }

    static let repeatBeats: [Double] = [1, 0.5, 0.25, 0.125]
    static let repeatNames = ["1/4", "1/8", "1/16", "1/32"]

    var mode: Mode = .drum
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
    var noteRoot = 48
    var noteScale = 2
    static let scales: [(name: String, steps: [Int])] = [
        ("Chromatic", [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]), ("Major", [0, 2, 4, 5, 7, 9, 11]), ("Minor", [0, 2, 3, 5, 7, 8, 10]),
        ("Minor pentatonic", [0, 3, 5, 7, 10]), ("Major pentatonic", [0, 2, 4, 7, 9]), ("Dorian", [0, 2, 3, 5, 7, 9, 10]), ("Harmonic minor", [0, 2, 3, 5, 7, 8, 11]),
    ]
    static let noteNames = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
    static func noteName(_ note: Int) -> String { noteNames[((note % 12) + 12) % 12] + "\(note / 12 - 1)" }

    /// The note a pad plays on the NOTES face: the pads climb the scale from the bottom-left one.
    func note(of pad: Int) -> Int {
        let steps = PadsModel.scales[min(max(0, noteScale), PadsModel.scales.count - 1)].steps
        return min(127, noteRoot + 12 * (pad / steps.count) + steps[pad % steps.count])
    }

    /// The instrument the NOTES face plays (the first, if the one picked is gone).
    var noteInstrument: InstrumentModel { app.instrument(noteTarget) ?? app.instruments[0] }

    @ObservationIgnored let drums: DrumMachine
    @ObservationIgnored private(set) var triggers: [Trigger] = []
    @ObservationIgnored private(set) var run: Trigger!
    @ObservationIgnored var samplePaths = [String](repeating: "", count: DrumMachine.padCount)
    @ObservationIgnored private var punched: [Int: [(unit: Int, slot: Int)]] = [:]
    /// The instrument each held pad of the NOTES face is sounding on.
    @ObservationIgnored private var playing: [Int: Int] = [:]
    @ObservationIgnored private var seen = [Int](repeating: 0, count: DrumMachine.padCount)
    @ObservationIgnored private var struck = [Double](repeating: -10, count: DrumMachine.padCount)
    @ObservationIgnored private var app: AppModel { AppModel.shared }

    init(drums: DrumMachine) {
        self.drums = drums
        triggers = (0..<DrumMachine.padCount).map { i in
            Trigger("pad.\(i + 1)", "\(i + 1)", .pads, down: { [unowned self] in self.press(i) }, up: { [unowned self] in self.release(i) })
        }
        run = Trigger("pad.run", "RUN STEPS", .pads) { [unowned self] in self.setRunning(!self.running) }
    }

    // MARK: What a pad is, in the current mode

    /// Steps read like text: the top-left pad is step 1.
    private func stepIndex(_ pad: Int) -> Int { (3 - pad / 4) * 4 + pad % 4 }

    /// Which saved snapshot a pad of the stage face stands for: they read like text from the
    /// second row down, under the row of scenes.
    private func snapshotIndex(_ pad: Int) -> Int { (2 - pad / 4) * 4 + pad % 4 }

    /// The bar of the pattern the step pads show: the one the playhead is in, so a pattern
    /// longer than a bar can be followed and changed from the pads.
    var stepBar: Int { running && drums.pattern == drums.editPattern ? drums.currentStep / DrumMachine.stepCount : 0 }

    func label(_ pad: Int) -> String {
        switch mode {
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
        case .notes: return PadsModel.noteName(note(of: pad))
        }
    }

    func color(_ pad: Int) -> Color {
        switch mode {
        case .drum, .steps:
            let family = DrumKit.family(mode == .steps ? selected : pad)
            return Theme.families[family]
        case .cue: return pad < 8 ? Zone.deckA.color : Zone.deckB.color
        // The scale's own first note stands out in every octave.
        case .notes: return (note(of: pad) - noteRoot) % 12 == 0 ? Color.white : Zone.synth.color
        case .fx: return pad / 4 < Zone.effects.count ? Zone.effects[pad / 4].color : .gray
        case .stage: return pad >= 12 ? Zone.stage.color : Theme.hue(0.62, 0.5)
        }
    }

    /// Whether the pad shows as switched on (as opposed to flashing when hit).
    func lit(_ pad: Int) -> Bool {
        switch mode {
        case .drum: return false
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
        case .notes: return noteInstrument.synth.engine.isNoteActive(note(of: pad))
        }
    }

    /// How brightly a pad is flashing, 0...1: when its drum sounds (sequencer and scripts
    /// included) and, in the other modes, when it is pressed.
    func glow(_ pad: Int, now: Double) -> Double {
        if mode == .drum, drums.hits[pad] != seen[pad] {
            seen[pad] = drums.hits[pad]
            struck[pad] = now
        }
        return max(0, min(1, exp(-(now - struck[pad]) * 7)))
    }

    func enabled(_ pad: Int) -> Bool { mode == .drum || mode == .steps || mode == .cue || mode == .notes || !label(pad).isEmpty }

    // MARK: Pressing

    private func press(_ pad: Int) {
        let velocity = triggers[pad].velocity
        if mode != .drum { struck[pad] = Date().timeIntervalSinceReferenceDate }
        switch mode {
        case .drum:
            drums.hit(pad, velocity: velocity)
            app.seq.padPlayed(pad, velocity: velocity)
            drums.held[pad] = UInt8(max(1, min(127, velocity * 127)))
            selected = pad
        case .cue:
            app.decks[pad < 8 ? 0 : 1].hotCue(pad % 8)
        case .fx:
            // Hold to punch an effect in; whatever was off before goes off again on release.
            let unit = pad / 4, col = pad % 4
            guard unit < app.fx.count else { return }
            var turned: [(unit: Int, slot: Int)] = []
            for s in (col < 3 ? [col] : [0, 1, 2]) where !app.fx[unit].unit.slots[s].on {
                app.setSlot(unit, s, on: true)
                turned.append((unit, s))
            }
            punched[pad] = turned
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
            // A pad is a key of the instrument: held as long as the pad is.
            noteInstrument.synth.noteDown(key: 20_000 + pad, note: note(of: pad), velocity: max(0.3, velocity))
            playing[pad] = noteInstrument.index
        case .steps:
            let step = min(drums.length(drums.editPattern) - 1, stepIndex(pad) + stepBar * DrumMachine.stepCount)
            drums.setStep(selected, step, drums.step(selected, step) > 0 ? 0 : UInt8(max(40, min(127, velocity * 127))))
            gridVersion += 1
            app.saveSoon()
        }
        triggers[pad].velocity = 1
    }

    private func release(_ pad: Int) {
        drums.held[pad] = 0
        if let index = playing.removeValue(forKey: pad) { app.instrument(index)?.synth.noteUp(key: 20_000 + pad) }
        if let turned = punched.removeValue(forKey: pad) {
            for t in turned { app.setSlot(t.unit, t.slot, on: false) }
        }
    }

    // MARK: Sequencer and repeat

    func setRunning(_ on: Bool) {
        running = on
        drums.running = on
        run.isOn = on
    }

    func setRepeat(on: Bool? = nil, rate: Int? = nil) {
        if let on { repeatOn = on; drums.repeatOn = on }
        if let rate { repeatRate = rate; drums.repeatBeats = PadsModel.repeatBeats[rate] }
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
        DispatchQueue.global(qos: .userInitiated).async {
            guard let track = try? TrackLoader.load(url: url, sampleRate: rate) else { return }
            let frames = min(track.frames, Int(rate * 10))
            let cut = TrackBuffer(frames: frames, sampleRate: rate)
            memcpy(cut.l, track.l, frames * 4)
            memcpy(cut.r, track.r, frames * 4)
            DispatchQueue.main.async {
                self.drums.setSound(pad, cut)
                self.samplePaths[pad] = url.path
                self.custom[pad] = String(url.deletingPathExtension().lastPathComponent.prefix(10)).uppercased()
                self.app.saveSoon()
            }
        }
    }

    func resetSound(_ pad: Int) {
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
    var kitName: String { kit.map { DrumKit.kits[$0].name } ?? "Your own mix" }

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
