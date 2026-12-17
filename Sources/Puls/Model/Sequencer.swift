import Foundation
import Observation
import QuartzCore

/// One note of the synth lane.
struct SeqNote: Codable, Equatable {
    /// Where it starts in the pattern, in sixteenths.
    var step: Int
    /// How long it sounds, in sixteenths.
    var length: Int
    /// MIDI note number.
    var note: Int
    var vel: Float = 0.85
    /// One step of the transport to stay silent on: the performer just played this note by hand.
    var skip = Int.min

    enum CodingKeys: String, CodingKey { case step, length, note, vel }
}

/// What a session keeps of the patterns.
/// A lane of notes: which instrument it plays, and its notes in each of the four patterns.
struct SeqLane: Codable {
    var instrument = 0
    var notes: [[SeqNote]] = [[], [], [], []]
    /// How many bars the lane has in each pattern: its own length, apart from the drums'.
    /// A lane saved before lanes had their own length has none and takes the pattern's.
    var bars: [Int]?
    /// Off: the lane keeps its notes and stays silent.
    var on: Bool?
}

struct SeqState: Codable {
    /// Every note lane. A state saved before there were several has none: its `notes` are the one lane.
    var lanes: [SeqLane]?
    var lane: Int?
    var bars = [1, 1, 1, 1]
    /// Off: the drums keep their steps and stay silent while the other channels run.
    var drumsOn: Bool?
    /// Per pattern: the drum hits as pad, step, velocity, one after another.
    var drums: [[Int]] = [[], [], [], []]
    var notes: [[SeqNote]] = [[], [], [], []]
    var edit = 0
    var base = 33
    var noteLength = 2
}

/// The pattern sequencer: four patterns (A to D), each a set of channels that run side by side:
/// the drums, a lane of notes for each instrument that has one, and the loops of the inputs.
/// Every channel has its own length (one, two or four bars) and its own switch.
///
/// The drum steps live in the drum machine's own memory and are played inside the audio
/// thread. The synth notes are kept here and handed to the synth a third of a beat ahead
/// of time, with their exact beat, so they land on the sample too.
@Observable
final class Sequencer {
    static let patternNames = ["A", "B", "C", "D"]

    /// The big screen is open in place of the lower panels.
    var open = false
    /// Show all sixteen drum lanes instead of the ones in use.
    var allPads = false
    /// While on, what is played on the pads and the keyboard is written into the playing pattern.
    var recording = false
    /// The pattern on screen and under the pads.
    private(set) var edit = 0
    /// The pattern that is sounding, and the one waiting for the end of it.
    private(set) var playing = 0
    private(set) var queued: Int?
    private(set) var bars = [1, 1, 1, 1]
    /// The lowest note of the piano roll.
    var base = 33
    /// The length a new note gets, in sixteenths.
    var noteLength = 2
    private(set) var canUndo = false

    /// The note lanes. Each plays one instrument; all of them sound, one is on screen (`lane`).
    static let maxLanes = Mixer.maxInstruments
    /// The drums' own switch. Off, the other channels go on without them.
    private(set) var drumsOn = true
    /// Each lane's switch and its length in the pattern on screen, for the screen to draw.
    private(set) var laneOn = [true]
    private(set) var laneBars = [1]
    @ObservationIgnored private var store: [SeqLane] = [SeqLane()]
    /// The lane the piano roll shows and edits, and which instrument each lane plays.
    private(set) var lane = 0
    private(set) var laneInstruments = [0]
    /// The notes of the lane on screen, by pattern.
    private(set) var notes: [[SeqNote]] {
        get { store[lane].notes }
        set { store[lane].notes = newValue }
    }
    /// The notes the other lanes hold in a pattern, drawn faintly behind the lane on screen.
    func others(_ pattern: Int) -> [SeqNote] { store.indices.filter { $0 != lane }.flatMap { store[$0].notes[pattern] } }

    func selectLane(_ index: Int) {
        guard index >= 0, index < store.count, index != lane else { return }
        clearSelection()
        lane = index
    }

    /// What the screen shows of the lanes, after any of them changed.
    private func publish() {
        laneInstruments = store.map(\.instrument)
        laneOn = store.map { $0.on ?? true }
        laneBars = store.indices.map { bars(ofLane: $0, edit) }
    }

    private func bars(ofLane i: Int, _ pattern: Int) -> Int {
        guard let own = store[i].bars, pattern < own.count, [1, 2, 4].contains(own[pattern]) else { return bars[pattern] }
        return own[pattern]
    }
    /// The length of a lane in a pattern, in sixteenths.
    func steps(lane i: Int, _ pattern: Int) -> Int { bars(ofLane: min(max(0, i), store.count - 1), pattern) * DrumMachine.stepCount }
    /// The length of the lane on screen.
    func noteSteps(_ pattern: Int) -> Int { steps(lane: lane, pattern) }
    /// How wide the grid is: the longer of the drums and the lane on screen. The shorter one is
    /// drawn again and again across it, the way it sounds.
    func gridSteps(_ pattern: Int) -> Int { max(steps(pattern), noteSteps(pattern)) }

    /// The lane that plays an instrument, if there is one.
    func lane(for instrument: Int) -> Int? { store.firstIndex { $0.instrument == instrument } }

    func setDrumsOn(_ on: Bool) {
        drumsOn = on
        drums.running = running && on
        app.saveSoon()
    }

    func setLaneOn(_ index: Int, _ on: Bool) {
        guard index >= 0, index < store.count else { return }
        store[index].on = on
        // Switched off: what was already handed to the instrument for the next third of a beat goes too.
        if !on { let e = engine(store[index].instrument); e.dropScheduled = true; e.allNotesOff() }
        publish()
        app.saveSoon()
    }

    /// Adds a lane for an instrument and turns the roll to it.
    func addLane(instrument: Int) {
        guard store.count < Sequencer.maxLanes else { return }
        clearSelection()
        store.append(SeqLane(instrument: instrument, bars: bars))
        lane = store.count - 1
        publish()
        app.saveSoon()
    }

    /// Removes the lane on screen with its notes. The last lane stays.
    func removeLane() {
        guard store.count > 1 else { return }
        clearSelection()
        store.remove(at: lane)
        lane = min(lane, store.count - 1)
        publish()
        undoStack = []; canUndo = false
        app.saveSoon()
    }

    /// Turns the lane on screen to another instrument: the same notes, another sound.
    func setLaneInstrument(_ instrument: Int) {
        store[lane].instrument = instrument
        publish()
        app.saveSoon()
    }

    /// An instrument was removed: lanes that played it play the first one.
    func instrumentRemoved(_ instrument: Int) {
        for i in store.indices where store[i].instrument == instrument { store[i].instrument = 0 }
        publish()
    }

    private func engine(_ instrument: Int) -> Synth { (app.instrument(instrument) ?? app.instruments[0]).synth.engine }
    /// Where the grid is in the window, top-left origin, so a press can be turned into a cell.
    @ObservationIgnored var canvasFrame: CGRect = .zero
    /// The grid's size in its own points (the frame above is where it is drawn, which may be smaller).
    @ObservationIgnored var canvasSize: CGSize = .zero

    @ObservationIgnored private var app: AppModel { AppModel.shared }
    @ObservationIgnored private var drums: DrumMachine { app.mixer.drums }
    @ObservationIgnored private var lastStep = Int.min
    @ObservationIgnored private var predicted = 0
    @ObservationIgnored private var pending: (step: Int, to: Int)?
    @ObservationIgnored private var sounding: [Int: (at: Double, vel: Float, lane: Int)] = [:]
    @ObservationIgnored private var undoStack: [(pattern: Int, bars: Int, cells: [UInt8], notes: [[SeqNote]], laneBars: [Int])] = []
    @ObservationIgnored private var undoPass = Int.min

    var running: Bool { app.pads.running }
    /// The length of the drums in a pattern, in sixteenths.
    func steps(_ pattern: Int) -> Int { bars[pattern] * DrumMachine.stepCount }

    // MARK: Patterns

    /// Shows a pattern and makes it the one that plays: at once when stopped, at the end of
    /// the current pattern when running.
    func select(_ p: Int) {
        guard p >= 0, p < DrumMachine.patternCount else { return }
        edit = p
        drums.editPattern = p
        publish()
        clearSelection()
        app.pads.gridVersion += 1
        if p == drums.pattern {
            // Back to the one that is playing: a change that was waiting is called off.
            if pending != nil { pending = nil; drums.select(p, atStep: nil) }
            queued = nil
            return
        }
        if running {
            // The end of the pattern that is playing, at least two steps away so both the audio
            // thread and the notes already handed to the synth agree on the moment.
            let length = steps(predicted)
            let now = Int((app.mixer.transport * 4).rounded(.up))
            var at = (now / length + 1) * length
            if at - now < 2 { at += length }
            pending = (at, p)
            queued = p
            drums.select(p, atStep: at)
        } else {
            pending = nil
            queued = nil
            predicted = p
            playing = p
            drums.select(p, atStep: nil)
        }
        app.saveSoon()
    }

    /// Sets how many bars the pattern on screen has. Going longer repeats what is there into the
    /// new bars, so it sounds the same until those bars are changed.
    func setBars(_ n: Int) {
        let n = [1, 2, 4].contains(n) ? n : 1
        guard n != bars[edit] || store.indices.contains(where: { bars(ofLane: $0, edit) != n }) else { return }
        pushUndo()
        stretchDrums(to: n)
        for i in store.indices { stretchLane(i, to: n) }
        publish()
        app.saveSoon()
    }

    /// Sets the length of the drums alone: the note lanes keep theirs.
    func setDrumBars(_ n: Int) {
        let n = [1, 2, 4].contains(n) ? n : 1
        guard n != bars[edit] else { return }
        pushUndo()
        // Lanes that had no length of their own were following the drums: they keep what they had.
        for i in store.indices where store[i].bars == nil { store[i].bars = bars }
        stretchDrums(to: n)
        publish()
        app.saveSoon()
    }

    /// Sets the length of one lane alone (the lane on screen when none is named).
    func setLaneBars(_ n: Int, lane index: Int? = nil) {
        let n = [1, 2, 4].contains(n) ? n : 1, i = index ?? lane
        guard i >= 0, i < store.count, n != bars(ofLane: i, edit) else { return }
        pushUndo()
        stretchLane(i, to: n)
        publish()
        app.saveSoon()
    }

    private func stretchDrums(to n: Int) {
        let old = bars[edit]
        if n > old {
            let from = old * DrumMachine.stepCount
            for pad in 0..<DrumMachine.padCount {
                for s in from..<(n * DrumMachine.stepCount) { drums.setStep(edit, pad, s, drums.step(edit, pad, s % from)) }
            }
        }
        bars[edit] = n
        drums.lengths[edit] = Int32(n * DrumMachine.stepCount)
    }

    private func stretchLane(_ i: Int, to n: Int) {
        let old = bars(ofLane: i, edit)
        if n > old {
            let from = old * DrumMachine.stepCount
            var extra: [SeqNote] = []
            for copy in 1..<(n / old) { for note in store[i].notes[edit] where note.step < from { var c = note; c.step += copy * from; extra.append(c) } }
            store[i].notes[edit].removeAll { $0.step >= from }
            store[i].notes[edit] += extra
        }
        var own = store[i].bars ?? bars
        while own.count < DrumMachine.patternCount { own.append(1) }
        own[edit] = n
        store[i].bars = own
    }

    /// Empties the pattern on screen.
    func clear() {
        pushUndo()
        for pad in 0..<DrumMachine.padCount { for s in 0..<DrumMachine.maxSteps { drums.setStep(edit, pad, s, 0) } }
        for i in store.indices { store[i].notes[edit] = [] }
        app.pads.gridVersion += 1
        app.saveSoon()
    }

    /// How many instrument notes the pattern on screen holds: what PLAY sounds besides the drums.
    var noteCount: Int { store.reduce(0) { $0 + $1.notes[edit].count } }

    /// Takes the instruments' notes out of the pattern on screen and leaves the drums.
    func clearNotes() {
        pushUndo()
        for i in store.indices { store[i].notes[edit] = [] }
        for instrument in app.instruments { instrument.synth.engine.allNotesOff() }
        app.pads.gridVersion += 1
        app.saveSoon()
    }

    /// Copies the pattern on screen into another one.
    func copy(to target: Int) {
        guard target != edit, target >= 0, target < DrumMachine.patternCount else { return }
        for pad in 0..<DrumMachine.padCount { for s in 0..<DrumMachine.maxSteps { drums.setStep(target, pad, s, drums.step(edit, pad, s)) } }
        for i in store.indices {
            store[i].notes[target] = store[i].notes[edit]
            if var own = store[i].bars, target < own.count { own[target] = bars(ofLane: i, edit); store[i].bars = own }
        }
        bars[target] = bars[edit]
        drums.lengths[target] = drums.lengths[edit]
        app.saveSoon()
    }

    // MARK: Editing

    func drum(_ pad: Int, _ step: Int) -> UInt8 { drums.step(edit, pad, step) }

    func setDrum(_ pad: Int, _ step: Int, _ velocity: UInt8) {
        guard pad >= 0, pad < DrumMachine.padCount, step >= 0, step < steps(edit) else { return }
        drums.setStep(edit, pad, step, velocity)
        app.pads.gridVersion += 1
        app.saveSoon()
    }

    /// The note covering a cell of the piano roll, if any.
    func noteIndex(note: Int, step: Int) -> Int? {
        notes[edit].firstIndex { $0.note == note && step >= $0.step && step < $0.step + $0.length }
    }

    @discardableResult
    func addNote(note: Int, step: Int, length: Int, velocity: Float = 0.85, to pattern: Int? = nil) -> Int {
        let p = pattern ?? edit
        notes[p].removeAll { $0.note == note && $0.step == step }
        notes[p].append(SeqNote(step: step, length: max(1, min(length, noteSteps(p))), note: note, vel: velocity))
        app.saveSoon()
        return notes[p].count - 1
    }

    func setLength(_ index: Int, _ length: Int) {
        guard index < notes[edit].count else { return }
        notes[edit][index].length = max(1, min(length, noteSteps(edit) - notes[edit][index].step))
        app.saveSoon()
    }

    /// Moves one note to another step and pitch; answers where it ended up.
    @discardableResult
    func moveNote(_ index: Int, toStep step: Int, note pitch: Int) -> Int {
        guard index < notes[edit].count else { return index }
        var n = notes[edit][index]
        let length = noteSteps(edit)
        n.step = max(0, min(length - 1, step))
        n.note = max(0, min(127, pitch))
        n.length = min(n.length, length - n.step)
        notes[edit].remove(at: index)
        notes[edit].removeAll { $0.note == n.note && $0.step == n.step }
        notes[edit].append(n)
        app.saveSoon()
        return notes[edit].count - 1
    }

    func removeNote(_ index: Int) {
        guard index < notes[edit].count else { return }
        notes[edit].remove(at: index)
        app.saveSoon()
    }

    func clearNotes(_ pattern: Int? = nil) {
        notes[pattern ?? edit] = []
        app.saveSoon()
    }

    /// Plays a note once, to hear what a row of the roll is.
    func audition(note: Int) {
        engine(store[lane].instrument).schedule(note: note, velocity: 0.8, at: app.mixer.transport, length: 0.4)
    }

    // MARK: Selection

    /// What a press on the grid does: put and take away (draw), or pick things to move, copy and delete (select).
    enum Tool { case draw, select }
    var tool = Tool.draw
    /// Bumped whenever the selection changes, so the buttons that act on it show and hide.
    private(set) var selectionCount = 0
    /// Selected drum hits (pad * 1000 + step) and synth notes (note * 1000 + step) of the pattern on screen.
    @ObservationIgnored private(set) var selectedHits: Set<Int> = []
    @ObservationIgnored private(set) var selectedNotes: Set<Int> = []
    /// The rubber band being dragged, in the grid's own points.
    @ObservationIgnored var marquee: CGRect?
    /// The step last pressed on: where a paste lands.
    @ObservationIgnored var cursor = 0
    @ObservationIgnored private var clipboard: (hits: [(pad: Int, step: Int, vel: UInt8)], notes: [SeqNote])?

    /// Notes picked in lanes other than the one on screen (only while ACROSS LANES is on).
    @ObservationIgnored private(set) var selectedOthers: Set<Int> = []
    /// On: a frame, ⌘A and what is done to the selection reach the notes of every lane, not only the one on screen.
    var allLanes = false { didSet { if !allLanes, !selectedOthers.isEmpty { select(hits: selectedHits, notes: selectedNotes) } } }

    static func key(_ row: Int, _ step: Int) -> Int { row * 1000 + step }
    static func key(lane: Int, _ note: Int, _ step: Int) -> Int { lane * 10_000_000 + note * 1000 + step }
    func isSelected(lane i: Int, _ n: SeqNote) -> Bool { selectedOthers.contains(Sequencer.key(lane: i, n.note, n.step)) }
    /// The notes of the lanes that are not on screen, each with its lane.
    func otherNotes(_ pattern: Int) -> [(lane: Int, note: SeqNote)] {
        store.indices.filter { $0 != lane }.flatMap { i in store[i].notes[pattern].map { (i, $0) } }
    }
    func isSelected(hit pad: Int, _ step: Int) -> Bool { selectedHits.contains(Sequencer.key(pad, step)) }
    func isSelected(_ n: SeqNote) -> Bool { selectedNotes.contains(Sequencer.key(n.note, n.step)) }
    var hasSelection: Bool { selectionCount > 0 }
    var canPaste: Bool { clipboard != nil }

    func select(hits: Set<Int>, notes: Set<Int>, others: Set<Int> = []) {
        selectedHits = hits
        selectedNotes = notes
        selectedOthers = others
        let count = hits.count + notes.count + others.count
        if count != selectionCount { selectionCount = count }
    }

    func clearSelection() { select(hits: [], notes: []) }

    func selectAll() {
        var hits: Set<Int> = []
        for pad in 0..<DrumMachine.padCount { for step in 0..<steps(edit) where drum(pad, step) > 0 { hits.insert(Sequencer.key(pad, step)) } }
        select(hits: hits, notes: Set(notes[edit].map { Sequencer.key($0.note, $0.step) }),
               others: allLanes ? Set(otherNotes(edit).map { Sequencer.key(lane: $0.lane, $0.note.note, $0.note.step) }) : [])
    }

    /// Adds one thing to the selection, or with `only` makes it the whole selection.
    func pick(hit pad: Int, _ step: Int, only: Bool) {
        let k = Sequencer.key(pad, step)
        select(hits: only ? [k] : selectedHits.union([k]), notes: only ? [] : selectedNotes, others: only ? [] : selectedOthers)
    }

    func pick(note: SeqNote, only: Bool) {
        let k = Sequencer.key(note.note, note.step)
        select(hits: only ? [] : selectedHits, notes: only ? [k] : selectedNotes.union([k]), others: only ? [] : selectedOthers)
    }

    /// Moves everything selected by a number of steps, and the notes by a number of semitones. The
    /// move is cut short where something would leave the pattern, so the selection keeps its shape.
    @discardableResult
    func moveSelection(steps dx: Int, semitones dy: Int = 0) -> Bool {
        guard hasSelection, dx != 0 || dy != 0 else { return false }
        let hits = selectedHits.map { (pad: $0 / 1000, step: $0 % 1000) }
        let picked = notes[edit].filter { isSelected($0) }
        // The notes picked in the other lanes, lane by lane.
        let elsewhere = store.indices.filter { $0 != lane }.map { i in (lane: i, notes: store[i].notes[edit].filter { isSelected(lane: i, $0) }) }.filter { !$0.notes.isEmpty }
        // Hits stay within the drums' length and notes within their lane's: the shortest one rules.
        let length = ([hits.isEmpty ? Int.max : steps(edit), picked.isEmpty ? Int.max : noteSteps(edit)] + elsewhere.map { steps(lane: $0.lane, edit) }).min() ?? Int.max
        let every = picked + elsewhere.flatMap(\.notes)
        let lows = hits.map(\.step) + every.map(\.step), highs = hits.map(\.step) + every.map(\.step)
        guard let lowest = lows.min(), let highest = highs.max() else { return false }
        let dx = max(-lowest, min(length - 1 - highest, dx))
        let dy = every.isEmpty ? 0 : max(-(every.map(\.note).min() ?? 0), min(127 - (every.map(\.note).max() ?? 127), dy))
        guard dx != 0 || dy != 0 else { return false }
        // Drum hits: lift them all, then put them down, so they can pass through each other.
        let lifted = hits.map { (pad: $0.pad, step: $0.step, vel: drum($0.pad, $0.step)) }
        for h in lifted { drums.setStep(edit, h.pad, h.step, 0) }
        for h in lifted { drums.setStep(edit, h.pad, h.step + dx, h.vel) }
        // Notes: the same, and a note already sitting where one lands gives way.
        var rest = notes[edit].filter { !isSelected($0) }
        var moved: [SeqNote] = []
        for var n in picked {
            n.step += dx; n.note += dy
            n.length = min(n.length, length - n.step)
            rest.removeAll { $0.note == n.note && $0.step == n.step }
            moved.append(n)
        }
        notes[edit] = rest + moved
        var others: Set<Int> = []
        for group in elsewhere {
            var stay = store[group.lane].notes[edit].filter { !isSelected(lane: group.lane, $0) }
            var went: [SeqNote] = []
            for var n in group.notes {
                n.step += dx; n.note += dy
                n.length = min(n.length, steps(lane: group.lane, edit) - n.step)
                stay.removeAll { $0.note == n.note && $0.step == n.step }
                went.append(n)
                others.insert(Sequencer.key(lane: group.lane, n.note, n.step))
            }
            store[group.lane].notes[edit] = stay + went
        }
        select(hits: Set(lifted.map { Sequencer.key($0.pad, $0.step + dx) }), notes: Set(moved.map { Sequencer.key($0.note, $0.step) }), others: others)
        app.pads.gridVersion += 1
        app.saveSoon()
        return true
    }

    func deleteSelection() {
        guard hasSelection else { return }
        pushUndo()
        for k in selectedHits { drums.setStep(edit, k / 1000, k % 1000, 0) }
        notes[edit].removeAll { isSelected($0) }
        for i in store.indices where i != lane { store[i].notes[edit].removeAll { isSelected(lane: i, $0) } }
        clearSelection()
        app.pads.gridVersion += 1
        app.saveSoon()
    }

    /// Makes the selected notes longer or shorter by a number of steps.
    func stretchSelection(_ d: Int) {
        guard !selectedNotes.isEmpty || !selectedOthers.isEmpty, d != 0 else { return }
        pushUndo()
        let length = noteSteps(edit)
        for i in notes[edit].indices where isSelected(notes[edit][i]) {
            notes[edit][i].length = max(1, min(length - notes[edit][i].step, notes[edit][i].length + d))
        }
        for l in store.indices where l != lane {
            let own = steps(lane: l, edit)
            for i in store[l].notes[edit].indices where isSelected(lane: l, store[l].notes[edit][i]) {
                store[l].notes[edit][i].length = max(1, min(own - store[l].notes[edit][i].step, store[l].notes[edit][i].length + d))
            }
        }
        app.pads.gridVersion += 1
        app.saveSoon()
    }

    /// Pulls things onto a coarser grid (`grid` sixteenths: 2 is 1/8, 4 is 1/4, 8 is 1/2): each start goes
    /// to the nearest line. With something picked, only that; with nothing picked, the lane on screen.
    func quantize(to grid: Int) {
        guard [2, 4, 8, 16].contains(grid) else { return }
        pushUndo()
        func snap(_ step: Int, _ length: Int) -> Int {
            let s = Int((Double(step) / Double(grid)).rounded()) * grid
            return s >= length ? max(0, length - grid) : s
        }
        let whole = !hasSelection
        var hits: Set<Int> = [], keys: Set<Int> = [], others: Set<Int> = []
        // Drum hits: only when picked. Two that land on one step leave the harder one.
        let lifted = selectedHits.map { (pad: $0 / 1000, step: $0 % 1000, vel: drum($0 / 1000, $0 % 1000)) }
        for h in lifted { drums.setStep(edit, h.pad, h.step, 0) }
        for h in lifted {
            let to = snap(h.step, steps(edit))
            drums.setStep(edit, h.pad, to, max(h.vel, drums.step(edit, h.pad, to)))
            hits.insert(Sequencer.key(h.pad, to))
        }
        for l in store.indices {
            let own = steps(lane: l, edit)
            var kept: [SeqNote] = [], moved: [SeqNote] = []
            for n in store[l].notes[edit] {
                let chosen = l == lane ? (whole || isSelected(n)) : isSelected(lane: l, n)
                if chosen { var m = n; m.step = snap(n.step, own); m.length = min(m.length, own - m.step); moved.append(m) } else { kept.append(n) }
            }
            guard !moved.isEmpty else { continue }
            for m in moved { kept.removeAll { $0.note == m.note && $0.step == m.step } }
            var seen: Set<Int> = []
            for m in moved where seen.insert(Sequencer.key(m.note, m.step)).inserted {
                kept.append(m)
                if !whole { if l == lane { keys.insert(Sequencer.key(m.note, m.step)) } else { others.insert(Sequencer.key(lane: l, m.note, m.step)) } }
            }
            store[l].notes[edit] = kept
        }
        select(hits: hits, notes: keys, others: others)
        app.pads.gridVersion += 1
        app.saveSoon()
    }

    /// Makes what is picked softer or harder (with nothing picked, the notes of the lane on screen).
    func nudgeVelocity(_ d: Float) {
        guard d != 0 else { return }
        pushUndo()
        let whole = !hasSelection
        for k in selectedHits {
            let v = Int(drum(k / 1000, k % 1000))
            if v > 0 { drums.setStep(edit, k / 1000, k % 1000, UInt8(max(30, min(127, v + Int((d * 127).rounded()))))) }
        }
        for l in store.indices {
            for i in store[l].notes[edit].indices {
                let n = store[l].notes[edit][i]
                if l == lane ? (whole || isSelected(n)) : isSelected(lane: l, n) { store[l].notes[edit][i].vel = max(0.15, min(1, n.vel + d)) }
            }
        }
        app.pads.gridVersion += 1
        app.saveSoon()
    }

    /// Copies the notes of the lane on screen, in this pattern, into another lane: the same line on
    /// another instrument. What that lane held in this pattern is replaced; notes past its length are left out.
    func copyLane(to target: Int) {
        guard target >= 0, target < store.count, target != lane else { return }
        pushUndo()
        let own = steps(lane: target, edit)
        store[target].notes[edit] = store[lane].notes[edit].filter { $0.step < own }.map { var n = $0; n.length = min(n.length, own - n.step); return n }
        app.pads.gridVersion += 1
        app.saveSoon()
    }

    /// Empties the drums of the pattern on screen and leaves the notes.
    func clearDrums() {
        pushUndo()
        for pad in 0..<DrumMachine.padCount { for s in 0..<DrumMachine.maxSteps { drums.setStep(edit, pad, s, 0) } }
        clearSelection()
        app.pads.gridVersion += 1
        app.saveSoon()
    }

    /// Empties one lane (the one on screen when none is named) in the pattern on screen.
    func clearLane(_ index: Int? = nil) {
        let i = index ?? lane
        guard i >= 0, i < store.count else { return }
        pushUndo()
        store[i].notes[edit] = []
        engine(store[i].instrument).allNotesOff()
        clearSelection()
        app.pads.gridVersion += 1
        app.saveSoon()
    }

    private func gather() -> (hits: [(pad: Int, step: Int, vel: UInt8)], notes: [SeqNote]) {
        (selectedHits.map { (pad: $0 / 1000, step: $0 % 1000, vel: drum($0 / 1000, $0 % 1000)) }, notes[edit].filter { isSelected($0) })
    }

    func copySelection() {
        guard hasSelection else { return }
        clipboard = gather()
    }

    /// Puts copied things down so that the earliest of them starts at a step; what would fall past the
    /// end of the pattern is left out. What was put down becomes the selection.
    private func put(_ items: (hits: [(pad: Int, step: Int, vel: UInt8)], notes: [SeqNote]), at step: Int) {
        guard let first = (items.hits.map(\.step) + items.notes.map(\.step)).min() else { return }
        pushUndo()
        let drumLength = steps(edit), length = noteSteps(edit), shift = step - first
        var hits: Set<Int> = [], keys: Set<Int> = []
        for h in items.hits where h.step + shift >= 0 && h.step + shift < drumLength {
            drums.setStep(edit, h.pad, h.step + shift, h.vel)
            hits.insert(Sequencer.key(h.pad, h.step + shift))
        }
        for var n in items.notes where n.step + shift >= 0 && n.step + shift < length {
            n.step += shift
            n.length = min(n.length, length - n.step)
            notes[edit].removeAll { $0.note == n.note && $0.step == n.step }
            notes[edit].append(n)
            keys.insert(Sequencer.key(n.note, n.step))
        }
        select(hits: hits, notes: keys)
        app.pads.gridVersion += 1
        app.saveSoon()
    }

    /// Pastes what was copied at the step last pressed on.
    func paste() {
        guard let clipboard else { return }
        put(clipboard, at: min(cursor, gridSteps(edit) - 1))
    }

    /// Repeats the selection right after itself, on the next beat line after its end.
    func duplicateSelection() {
        guard hasSelection else { return }
        let items = gather()
        let starts = items.hits.map(\.step) + items.notes.map(\.step)
        let ends = items.hits.map { $0.step + 1 } + items.notes.map { $0.step + $0.length }
        guard let first = starts.min(), let end = ends.max() else { return }
        let span = max(4, ((end - first + 3) / 4) * 4)
        guard first + span < min(items.hits.isEmpty ? Int.max : steps(edit), items.notes.isEmpty ? Int.max : noteSteps(edit)) else { return }
        put(items, at: first + span)
    }

    // MARK: Undo

    /// Remembers the pattern as it is, before a change.
    func pushUndo(_ pattern: Int? = nil) {
        let p = pattern ?? edit
        let cells = (0..<(DrumMachine.padCount * DrumMachine.maxSteps)).map { drums.step(p, $0 / DrumMachine.maxSteps, $0 % DrumMachine.maxSteps) }
        undoStack.append((p, bars[p], cells, store.map { $0.notes[p] }, store.indices.map { bars(ofLane: $0, p) }))
        if undoStack.count > 40 { undoStack.removeFirst() }
        canUndo = true
    }

    func undo() {
        guard let last = undoStack.popLast() else { return }
        for (i, v) in last.cells.enumerated() { drums.setStep(last.pattern, i / DrumMachine.maxSteps, i % DrumMachine.maxSteps, v) }
        for (i, saved) in last.notes.enumerated() where i < store.count {
            store[i].notes[last.pattern] = saved
            if i < last.laneBars.count, bars(ofLane: i, last.pattern) != last.laneBars[i] {
                var own = store[i].bars ?? bars
                own[last.pattern] = last.laneBars[i]
                store[i].bars = own
            }
        }
        bars[last.pattern] = last.bars
        publish()
        drums.lengths[last.pattern] = Int32(last.bars * DrumMachine.stepCount)
        canUndo = !undoStack.isEmpty
        clearSelection()
        app.pads.gridVersion += 1
        app.saveSoon()
    }

    // MARK: Recording what is played

    /// One undo step per turn of the loop, so UNDO takes back the last pass.
    private func undoForRecording(_ absolute: Int, _ pattern: Int) {
        let pass = absolute / max(1, steps(pattern))
        if pass != undoPass { undoPass = pass; pushUndo(pattern) }
    }

    /// A pad was struck by hand. With KAYIT on and the sequencer running it is written to the nearest step.
    func padPlayed(_ pad: Int, velocity: Float, at transport: Double? = nil) {
        guard recording, running else { return }
        let t = transport ?? app.mixer.transport
        let absolute = Int((t * 4).rounded())
        let p = drums.pattern, length = steps(p)
        undoForRecording(absolute, p)
        drums.setStep(p, pad, ((absolute % length) + length) % length, UInt8(max(40, min(127, velocity * 127))))
        // Struck a little early: the step is still to come, and the hand already played it.
        if Double(absolute) * 0.25 > t { drums.skip[pad] = absolute }
        app.pads.gridVersion += 1
        app.saveSoon()
    }

    func noteDown(_ note: Int, velocity: Float, at transport: Double? = nil, instrument: Int = 0) {
        // What is played is written to the lane of the instrument being played, whichever lane is on
        // screen. An instrument that has no lane yet gets one the moment it is recorded.
        guard recording, running else { return }
        var target = store[lane].instrument == instrument ? lane : self.lane(for: instrument)
        if target == nil, store.count < Sequencer.maxLanes {
            store.append(SeqLane(instrument: instrument, bars: bars))
            target = store.count - 1
            publish()
        }
        guard let target else { return }
        sounding[note] = (transport ?? app.mixer.transport, velocity, target)
    }

    func noteUp(_ note: Int, at transport: Double? = nil) {
        guard let began = sounding.removeValue(forKey: note), recording, running else { return }
        let t = transport ?? app.mixer.transport
        let absolute = Int((began.at * 4).rounded())
        guard began.lane < store.count else { return }
        let p = predicted, length = steps(lane: began.lane, p)
        undoForRecording(absolute, p)
        let step = ((absolute % length) + length) % length
        var n = SeqNote(step: step, length: max(1, min(length, Int(((t - began.at) * 4).rounded()))), note: note, vel: began.vel)
        // Still to come within what has not been handed to the synth yet: the hand already played it.
        if absolute > lastStep { n.skip = absolute }
        store[began.lane].notes[p].removeAll { $0.note == note && $0.step == step }
        store[began.lane].notes[p].append(n)
        app.pads.gridVersion += 1
        app.saveSoon()
    }

    // MARK: Playing

    /// Called every frame: follows the audio thread and hands the coming notes to the synth.
    func tick() {
        if playing != drums.pattern { playing = drums.pattern }
        if let q = queued, pending == nil, q == drums.pattern { queued = nil }
        guard running else {
            lastStep = Int.min
            predicted = drums.pattern
            if pending != nil { pending = nil; queued = nil }
            return
        }
        let t = app.mixer.transport
        let first = Int((t * 4).rounded(.up))
        if lastStep == Int.min || lastStep < first - 8 || lastStep > first + 4 { lastStep = first - 1 }
        let horizon = t + 0.35
        let swing = Double(drums.swing)
        while true {
            let s = lastStep + 1
            let beat = Double(s) * 0.25 + (s & 1 == 1 ? swing * 0.25 : 0)
            if beat >= horizon { break }
            lastStep = s
            if let sw = pending, s >= sw.step { predicted = sw.to; pending = nil }
            for (i, lane) in store.enumerated() where lane.on ?? true {
                let length = steps(lane: i, predicted)
                let index = ((s % length) + length) % length
                var target: Synth?
                for n in lane.notes[predicted] where n.step == index && n.skip != s {
                    if target == nil { target = engine(lane.instrument) }
                    target?.schedule(note: n.note, velocity: n.vel, at: beat, length: Double(n.length) * 0.25 * 0.92)
                }
            }
        }
    }

    /// Where the playhead is in the pattern on screen, in steps, or nil when that pattern is not sounding.
    func playhead() -> Double? {
        guard running, drums.pattern == edit else { return nil }
        let length = Double(gridSteps(edit))
        let p = (app.mixer.transport * 4).truncatingRemainder(dividingBy: length)
        return p < 0 ? p + length : p
    }

    // MARK: Saving

    var state: SeqState {
        get {
            var s = SeqState()
            s.bars = bars
            s.drumsOn = drumsOn
            s.notes = store[0].notes
            s.lanes = store
            s.lane = lane
            s.edit = edit
            s.base = base
            s.noteLength = noteLength
            s.drums = (0..<DrumMachine.patternCount).map { p in
                var hits: [Int] = []
                for pad in 0..<DrumMachine.padCount {
                    for step in 0..<DrumMachine.maxSteps where drums.step(p, pad, step) > 0 { hits += [pad, step, Int(drums.step(p, pad, step))] }
                }
                return hits
            }
            return s
        }
        set {
            func clean(_ list: [[SeqNote]]) -> [[SeqNote]] {
                (0..<DrumMachine.patternCount).map { p in
                    p < list.count ? list[p].filter { $0.step >= 0 && $0.step < DrumMachine.maxSteps && $0.note >= 0 && $0.note <= 127 } : []
                }
            }
            if let lanes = newValue.lanes, !lanes.isEmpty {
                store = lanes.prefix(Sequencer.maxLanes).map { saved in
                    let own = saved.bars.map { list in (0..<DrumMachine.patternCount).map { $0 < list.count && [1, 2, 4].contains(list[$0]) ? list[$0] : 1 } }
                    return SeqLane(instrument: max(0, min(Mixer.maxInstruments - 1, saved.instrument)), notes: clean(saved.notes), bars: own, on: saved.on)
                }
            } else {
                store = [SeqLane(instrument: 0, notes: clean(newValue.notes))]
            }
            lane = min(store.count - 1, max(0, newValue.lane ?? 0))
            drumsOn = newValue.drumsOn ?? true
            drums.running = running && drumsOn
            for p in 0..<DrumMachine.patternCount {
                bars[p] = p < newValue.bars.count && [1, 2, 4].contains(newValue.bars[p]) ? newValue.bars[p] : 1
                drums.lengths[p] = Int32(bars[p] * DrumMachine.stepCount)
                for pad in 0..<DrumMachine.padCount { for s in 0..<DrumMachine.maxSteps { drums.setStep(p, pad, s, 0) } }
                if p < newValue.drums.count {
                    let hits = newValue.drums[p]
                    var i = 0
                    while i + 2 < hits.count {
                        if hits[i] >= 0, hits[i] < DrumMachine.padCount, hits[i + 1] >= 0, hits[i + 1] < DrumMachine.maxSteps {
                            drums.setStep(p, hits[i], hits[i + 1], UInt8(max(0, min(127, hits[i + 2]))))
                        }
                        i += 3
                    }
                }
            }
            edit = min(DrumMachine.patternCount - 1, max(0, newValue.edit))
            drums.editPattern = edit
            publish()
            if !running { drums.select(edit, atStep: nil); playing = edit; predicted = edit }
            base = min(96, max(12, newValue.base))
            noteLength = max(1, min(16, newValue.noteLength))
            undoStack = []
            canUndo = false
            app.pads.gridVersion += 1
        }
    }
}
