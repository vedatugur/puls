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
    /// Not kept: a note the pads are playing right now (held with LATCH), shown in the track but not played
    /// by the sequencer until the pads let go of it.
    var live = false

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
    /// The lane's own pattern: the one on screen in its page and the one it plays, or will play once
    /// the playing one ends. A lane saved before lanes had patterns of their own has none.
    var pattern: Int?
    /// Not kept: the pattern sounding now, and the one waiting for the step the switch happens on.
    var playing = 0
    var queued: Int?
    var switchAt: Int?

    enum CodingKeys: String, CodingKey { case instrument, notes, bars, on, pattern }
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
    /// What the sixteen LOOPS pads keep.
    var loops: [PadLoop?]?
}

/// A loop kept on a pad of the LOOPS face: one track's pattern, the drums' or an instrument's.
struct PadLoop: Codable, Equatable {
    /// The instrument it is of; none for the drums.
    var instrument: Int?
    var name: String
    var bars: Int
    /// The drums' hits as pad, step, velocity one after another.
    var hits: [Int] = []
    /// An instrument's notes.
    var notes: [SeqNote] = []
}

/// The pattern sequencer: a track for the drums and a lane of notes for each instrument, side by
/// side. Every track has four patterns of its own (A to D), its own length (one, two or four bars)
/// and its own switch: the drums can stay on A while the bass goes to C. The inputs' loops follow
/// the drums' pattern.
///
/// The screen shows one track at a time (its page) or all of them at once (ALL). The page and the
/// pads go together: the pads play what the page shows, and the page turns to what the pads play.
///
/// The drum steps live in the drum machine's own memory and are played inside the audio
/// thread. The synth notes are kept here and handed to the synth a third of a beat ahead
/// of time, with their exact beat, so they land on the sample too.
@Observable
final class Sequencer {
    static let patternNames = ["A", "B", "C", "D"]

    /// The big screen is open in place of the lower panels.
    var open = false
    /// What the screen shows: every track at once, the drums, or one instrument's lane.
    enum Page: Equatable { case all, drums, instrument(Int) }
    var page: Page = .drums { didSet { if page != oldValue { pageChanged() } } }
    /// One track: the drums or a lane.
    enum Track: Equatable { case drums, lane(Int) }
    /// Bumped whenever a lane's pattern, switch or length changes, so the rows that show them redraw.
    private(set) var laneVersion = 0
    /// Show all sixteen drum lanes instead of the ones in use.
    var allPads = false
    /// While on, what is played on the pads and the keyboard is written into the playing pattern.
    var recording = false { didSet { if recording != oldValue { recordChanged() } } }
    /// Recording has been asked for and waits for this step, the start of a bar.
    private(set) var recordAt: Int?
    /// Where the recording ends by itself: a track that was empty is recorded once round.
    private(set) var recordEnd: Int?
    @ObservationIgnored private var recordLength = 16
    /// The beats left until the recording starts, or until it ends by itself; 0 when it has no end.
    private(set) var recordCount = 0
    /// What the top bar says beside the tempo: before a recording it blinks with the beat and counts down, while it
    /// records it stays lit, and `done` is how far it has come (none for one that has no end).
    func recordSign(at beat: Double) -> (text: String, light: Double, done: Double?)? {
        if let sign = app.catcher.sign() { return sign }
        if erasing, CACurrentMediaTime() >= clearedUntil { return ("ERASE", 0.2, nil) }
        if !clearedName.isEmpty, CACurrentMediaTime() < clearedUntil { return ("− " + clearedName, 0.2, nil) }
        for input in app.inputs { if let sign = input.sign(at: beat) { return sign } }
        if recordAt != nil {
            let part = beat - beat.rounded(.down)
            return ("REC IN \(max(1, recordCount))", part < 0.5 ? 1 : 0.2, nil)
        }
        if !recording, CACurrentMediaTime() < clearedUntil { return ("CLEARED", 0.2, nil) }
        guard recording else { return nil }
        return ("REC", 1, recordEnd.map { min(1, max(0, 1 - (Double($0) - beat * 4) / Double(max(1, recordLength)))) })
    }

    /// Whether the recording key's light is on: blinking while a recording waits, lit while one runs.
    func recordLight(half: Bool) -> Bool {
        if recording || (recordAt != nil && half) { return true }
        return app.inputs.contains { $0.loop.phase == .recording || $0.loop.phase == .overdub || ($0.loop.phase == .armed && half) }
    }

    /// The click while counting in and while recording without drums to play to. Off unless it is asked for: the top bar counts.
    var click = UserDefaults.standard.object(forKey: "puls.seq.click") as? Bool ?? false {
        didSet { if !Host.testing { UserDefaults.standard.set(click, forKey: "puls.seq.click") }; setClick() }
    }
    /// How loud the click is: quiet, medium or loud.
    static let clickLevels: [(name: String, level: Float)] = [("Quiet", 0.1), ("Medium", 0.2), ("Loud", 0.4)]
    var clickLevel = min(2, max(0, UserDefaults.standard.integer(forKey: "puls.seq.clickLevel"))) {
        didSet { if !Host.testing { UserDefaults.standard.set(clickLevel, forKey: "puls.seq.clickLevel") }; setClick() }
    }
    /// The metronome beside the tempo: a click on every beat, whatever plays. It is off when the app opens.
    var metronome = false { didSet { app.catcher.metronomeKey.isOn = metronome; setClick() } }
    /// The first step that sounds after a start: the ones before it are the count-in.
    @ObservationIgnored private var from = Int.min
    /// The drums' pattern: on screen in the DRUMS page and under the pads.
    private(set) var edit = 0
    /// The drums' pattern that is sounding, and the one waiting for the end of it.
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
    /// The pattern of the lane on screen: the one its page shows and edits.
    var noteEdit: Int { pattern(ofLane: lane) }
    /// A lane's own pattern (on screen in its page), the one sounding, and the one waiting.
    func pattern(ofLane i: Int) -> Int { i >= 0 && i < store.count ? (store[i].pattern ?? edit) : edit }
    func playing(ofLane i: Int) -> Int { i >= 0 && i < store.count ? store[i].playing : playing }
    func queued(ofLane i: Int) -> Int? { i >= 0 && i < store.count ? store[i].queued : nil }
    /// The notes the other lanes hold in a pattern (not each in its own).
    func others(_ pattern: Int) -> [SeqNote] { store.indices.filter { $0 != lane }.flatMap { store[$0].notes[pattern] } }
    /// The notes of a lane in its own pattern.
    func notes(ofLane i: Int) -> [SeqNote] { i >= 0 && i < store.count ? store[i].notes[pattern(ofLane: i)] : [] }

    /// Turns the page to a lane.
    func selectLane(_ index: Int) {
        guard index >= 0, index < store.count else { return }
        if index != lane { clearSelection(); lane = index }
        page = .instrument(store[index].instrument)
    }

    /// The lane an instrument's page shows: its first lane, made if it has none.
    @discardableResult
    func ensureLane(for instrument: Int) -> Int {
        if let i = lane(for: instrument) { return i }
        guard store.count < Sequencer.maxLanes else { return lane }
        var made = SeqLane(instrument: instrument, bars: bars)
        made.pattern = playing; made.playing = playing
        store.append(made)
        publish()
        return store.count - 1
    }

    /// Set while a saved state is read in: the page is put right without moving the pads.
    @ObservationIgnored private var reading = false

    private func pageChanged() {
        clearSelection()
        if reading { return }
        switch page {
        case .instrument(let i):
            if store[lane].instrument != i { lane = ensureLane(for: i) }
            if app.pads.target != .instrument(i), app.instrument(i) != nil { app.pads.go(to: .instrument(i)) }
        case .drums:
            if app.pads.target != .drums { app.pads.go(to: .drums) }
        case .all: break
        }
    }

    /// The pads went to another target: the page follows, so what is on screen is what the pads play.
    /// On ALL the page stays: it shows everything anyway.
    func padsWent(to target: PadsModel.Target) {
        guard page != .all else { return }
        switch target {
        case .drums: page = .drums
        case .instrument(let i): page = .instrument(i)
        case .loops, .split, .fx, .stage, .input: break
        }
    }

    /// What the screen shows of the lanes, after any of them changed.
    private func publish() {
        laneInstruments = store.map(\.instrument)
        laneOn = store.map { $0.on ?? true }
        laneBars = store.indices.map { bars(ofLane: $0, pattern(ofLane: $0)) }
        laneVersion &+= 1
    }

    private func bars(ofLane i: Int, _ pattern: Int) -> Int {
        guard let own = store[i].bars, pattern < own.count, [1, 2, 4].contains(own[pattern]) else { return bars[pattern] }
        return own[pattern]
    }
    /// The length of a lane in a pattern, in sixteenths.
    func steps(lane i: Int, _ pattern: Int) -> Int { bars(ofLane: min(max(0, i), store.count - 1), pattern) * DrumMachine.stepCount }
    /// The length of the lane on screen.
    func noteSteps(_ pattern: Int) -> Int { steps(lane: lane, pattern) }
    /// How wide a page's grid is: the length of the track it shows.
    var pageSteps: Int { page == .drums ? steps(edit) : noteSteps(noteEdit) }

    /// The lane that plays an instrument, if there is one.
    func lane(for instrument: Int) -> Int? { store.firstIndex { $0.instrument == instrument } }

    func setDrumsOn(_ on: Bool) {
        Log.write("seq   the drum track is switched \(on ? "on" : "off")")
        drumsOn = on
        drums.running = running && on
        app.saveSoon()
    }

    func setLaneOn(_ index: Int, _ on: Bool) {
        guard index >= 0, index < store.count else { return }
        Log.write("seq   track \(index + 1) is switched \(on ? "on" : "off")")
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
        var made = SeqLane(instrument: instrument, bars: bars)
        made.pattern = playing; made.playing = playing
        store.append(made)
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

    /// An instrument was removed: its lanes go with it (the page of an instrument shows its own lane,
    /// and a lane moved to another instrument would be a second one there that no page shows).
    func instrumentRemoved(_ instrument: Int) {
        clearSelection()
        // What was heard from it, and what it showed live, go with it: a new instrument that takes its
        // number starts with nothing heard.
        heard[instrument] = nil
        mirroring.remove(instrument)
        latchedSince[instrument] = nil
        store.removeAll { $0.instrument == instrument }
        if store.isEmpty { store = [SeqLane()] }
        lane = min(lane, store.count - 1)
        undoStack = []; canUndo = false
        if page == .instrument(instrument) { page = .drums }
        publish()
    }

    private func engine(_ instrument: Int) -> Synth { (app.instrument(instrument) ?? app.instruments[0]).synth.engine }
    /// Where the grid is in the window, top-left origin, so a press can be turned into a cell.
    @ObservationIgnored var canvasFrame: CGRect = .zero
    /// The grid's size in its own points (the frame above is where it is drawn, which may be smaller).
    @ObservationIgnored var canvasSize: CGSize = .zero
    /// Where ALL's drawing is in the window, and its size in its own points.
    @ObservationIgnored var allFrame: CGRect = .zero
    @ObservationIgnored var allSize: CGSize = .zero

    @ObservationIgnored private var app: AppModel { AppModel.shared }
    @ObservationIgnored private var drums: DrumMachine { app.mixer.drums }
    @ObservationIgnored private var lastStep = Int.min
    @ObservationIgnored private var predicted = 0
    @ObservationIgnored private var pending: (step: Int, to: Int)?
    @ObservationIgnored private var sounding: [Int: (at: Double, vel: Float, lane: Int)] = [:]
    /// One undo step: the drums in a pattern, and every lane in the pattern it was on then.
    private struct Undo {
        var pattern: Int, bars: Int, cells: [UInt8]
        var lanes: [(pattern: Int, notes: [SeqNote], bars: Int)]
    }
    @ObservationIgnored private var undoStack: [Undo] = []
    @ObservationIgnored private var undoPass = Int.min

    var running: Bool { app.pads.running }
    /// The length of the drums in a pattern, in sixteenths.
    func steps(_ pattern: Int) -> Int { bars[pattern] * DrumMachine.stepCount }

    // MARK: Patterns

    /// Puts every track on a pattern, like a scene: at once when stopped; running, all together at the
    /// end of the longest pattern playing, so none is cut off in the middle.
    func select(_ p: Int) {
        guard p >= 0, p < DrumMachine.patternCount else { return }
        var at: Int?
        if running {
            let longest = ([steps(predicted)] + store.indices.map { steps(lane: $0, store[$0].playing) }).max() ?? steps(predicted)
            at = boundary(longest)
        }
        selectDrums(p, at: at)
        for i in store.indices { selectLane(i, p, at: at) }
        publish()
        app.saveSoon()
    }

    /// Puts one track on a pattern: at once when stopped; running, at the end of its own playing pattern.
    func select(_ p: Int, track: Track) {
        guard p >= 0, p < DrumMachine.patternCount else { return }
        switch track {
        case .drums:
            selectDrums(p, at: running ? boundary(steps(predicted)) : nil)
        case .lane(let i):
            guard i >= 0, i < store.count else { return }
            selectLane(i, p, at: running ? boundary(steps(lane: i, store[i].playing)) : nil)
            if i == lane { clearSelection() }
            publish()
        }
        app.saveSoon()
    }

    /// The first step, at least two steps from now so both the audio thread and the notes already
    /// handed to the instruments agree on the moment, where a pattern of `length` steps ends.
    private func boundary(_ length: Int) -> Int {
        let now = Int((app.mixer.transport * 4).rounded(.up))
        var at = (now / max(1, length) + 1) * max(1, length)
        if at - now < 2 { at += length }
        return at
    }

    private func selectDrums(_ p: Int, at: Int?) {
        edit = p
        drums.editPattern = p
        if page != .all { clearSelection() }
        app.pads.gridVersion += 1
        if p == drums.pattern {
            // Back to the one that is playing: a change that was waiting is called off.
            if pending != nil { pending = nil; drums.select(p, atStep: nil) }
            queued = nil
            return
        }
        if let at {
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
    }

    private func selectLane(_ i: Int, _ p: Int, at: Int?) {
        store[i].pattern = p
        if p == store[i].playing {
            store[i].queued = nil; store[i].switchAt = nil
        } else if let at {
            store[i].queued = p; store[i].switchAt = at
        } else {
            store[i].playing = p; store[i].queued = nil; store[i].switchAt = nil
        }
    }

    /// The pattern a lane plays at a step of the transport: the one waiting, once its step has come.
    private func pattern(ofLane i: Int, atStep s: Int) -> Int {
        let l = store[i]
        if let at = l.switchAt, let q = l.queued, s >= at { return q }
        return l.playing
    }

    /// Sets how many bars the pattern on screen has. Going longer repeats what is there into the
    /// new bars, so it sounds the same until those bars are changed.
    func setBars(_ n: Int) {
        let n = [1, 2, 4].contains(n) ? n : 1
        guard n != bars[edit] || store.indices.contains(where: { bars(ofLane: $0, pattern(ofLane: $0)) != n }) else { return }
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
        guard i >= 0, i < store.count, n != bars(ofLane: i, pattern(ofLane: i)) else { return }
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
        let p = pattern(ofLane: i)
        let old = bars(ofLane: i, p)
        if n > old {
            let from = old * DrumMachine.stepCount
            var extra: [SeqNote] = []
            for copy in 1..<(n / old) { for note in store[i].notes[p] where note.step < from { var c = note; c.step += copy * from; extra.append(c) } }
            store[i].notes[p].removeAll { $0.step >= from }
            store[i].notes[p] += extra
        }
        var own = store[i].bars ?? bars
        while own.count < DrumMachine.patternCount { own.append(1) }
        own[p] = n
        store[i].bars = own
    }

    /// Empties every track in the pattern each one is on.
    func clear() {
        Log.write("seq   CLEAR all, pattern \(edit + 1)")
        pushUndo()
        for pad in 0..<DrumMachine.padCount { for s in 0..<DrumMachine.maxSteps { drums.setStep(edit, pad, s, 0) } }
        for i in store.indices { store[i].notes[pattern(ofLane: i)] = [] }
        app.pads.gridVersion += 1
        app.saveSoon()
    }

    /// How many instrument notes the lanes hold, each in its own pattern: what PLAY sounds besides the drums.
    var noteCount: Int { store.indices.reduce(0) { $0 + store[$1].notes[pattern(ofLane: $1)].count } }

    /// Takes the instruments' notes out of every lane, each in its own pattern, and leaves the drums.
    func clearNotes() {
        pushUndo()
        for i in store.indices { store[i].notes[pattern(ofLane: i)] = [] }
        for instrument in app.instruments { instrument.synth.engine.allNotesOff() }
        app.pads.gridVersion += 1
        app.saveSoon()
    }

    /// Copies every track's pattern into another letter (each from the pattern it is on).
    func copy(to target: Int) {
        guard target >= 0, target < DrumMachine.patternCount else { return }
        copy(to: target, track: .drums)
        for i in store.indices { copy(to: target, track: .lane(i)) }
    }

    /// Copies one track's pattern into another letter of the same track.
    func copy(to target: Int, track: Track) {
        guard target >= 0, target < DrumMachine.patternCount else { return }
        switch track {
        case .drums:
            guard target != edit else { return }
            for pad in 0..<DrumMachine.padCount { for s in 0..<DrumMachine.maxSteps { drums.setStep(target, pad, s, drums.step(edit, pad, s)) } }
            bars[target] = bars[edit]
            drums.lengths[target] = drums.lengths[edit]
        case .lane(let i):
            let from = pattern(ofLane: i)
            guard i >= 0, i < store.count, target != from else { return }
            store[i].notes[target] = store[i].notes[from]
            var own = store[i].bars ?? bars
            while own.count < DrumMachine.patternCount { own.append(1) }
            own[target] = bars(ofLane: i, from)
            store[i].bars = own
            publish()
        }
        app.pads.gridVersion += 1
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
        notes[noteEdit].firstIndex { $0.note == note && step >= $0.step && step < $0.step + $0.length }
    }

    @discardableResult
    func addNote(note: Int, step: Int, length: Int, velocity: Float = 0.85, to pattern: Int? = nil) -> Int {
        let p = pattern ?? noteEdit
        notes[p].removeAll { $0.note == note && $0.step == step }
        notes[p].append(SeqNote(step: step, length: max(1, min(length, noteSteps(p))), note: note, vel: velocity))
        app.saveSoon()
        return notes[p].count - 1
    }

    func setLength(_ index: Int, _ length: Int) {
        guard index < notes[noteEdit].count else { return }
        notes[noteEdit][index].length = max(1, min(length, noteSteps(noteEdit) - notes[noteEdit][index].step))
        app.saveSoon()
    }

    /// Moves one note to another step and pitch; answers where it ended up.
    @discardableResult
    func moveNote(_ index: Int, toStep step: Int, note pitch: Int) -> Int {
        guard index < notes[noteEdit].count else { return index }
        var n = notes[noteEdit][index]
        let length = noteSteps(noteEdit)
        n.step = max(0, min(length - 1, step))
        n.note = max(0, min(127, pitch))
        n.length = min(n.length, length - n.step)
        notes[noteEdit].remove(at: index)
        notes[noteEdit].removeAll { $0.note == n.note && $0.step == n.step }
        notes[noteEdit].append(n)
        app.saveSoon()
        return notes[noteEdit].count - 1
    }

    func removeNote(_ index: Int) {
        guard index < notes[noteEdit].count else { return }
        notes[noteEdit].remove(at: index)
        app.saveSoon()
    }

    func clearNotes(_ pattern: Int? = nil) {
        notes[pattern ?? noteEdit] = []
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
    func otherNotes() -> [(lane: Int, note: SeqNote)] {
        store.indices.filter { $0 != lane }.flatMap { i in store[i].notes[pattern(ofLane: i)].map { (i, $0) } }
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

    /// Picks everything the page shows: the drums' hits on the DRUMS page, the lane's notes on an
    /// instrument's (with ACROSS LANES, the other lanes' too). ALL picks nothing: it is not edited.
    func selectAll() {
        switch page {
        case .all: return
        case .drums:
            var hits: Set<Int> = []
            for pad in 0..<DrumMachine.padCount { for step in 0..<steps(edit) where drum(pad, step) > 0 { hits.insert(Sequencer.key(pad, step)) } }
            select(hits: hits, notes: [])
        case .instrument:
            select(hits: [], notes: Set(notes[noteEdit].map { Sequencer.key($0.note, $0.step) }),
                   others: allLanes ? Set(otherNotes().map { Sequencer.key(lane: $0.lane, $0.note.note, $0.note.step) }) : [])
        }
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
        let picked = notes[noteEdit].filter { isSelected($0) }
        // The notes picked in the other lanes, lane by lane.
        let elsewhere = store.indices.filter { $0 != lane }.map { i in (lane: i, notes: store[i].notes[pattern(ofLane: i)].filter { isSelected(lane: i, $0) }) }.filter { !$0.notes.isEmpty }
        // Hits stay within the drums' length and notes within their lane's: the shortest one rules.
        let length = ([hits.isEmpty ? Int.max : steps(edit), picked.isEmpty ? Int.max : noteSteps(noteEdit)] + elsewhere.map { steps(lane: $0.lane, pattern(ofLane: $0.lane)) }).min() ?? Int.max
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
        var rest = notes[noteEdit].filter { !isSelected($0) }
        var moved: [SeqNote] = []
        for var n in picked {
            n.step += dx; n.note += dy
            n.length = min(n.length, length - n.step)
            rest.removeAll { $0.note == n.note && $0.step == n.step }
            moved.append(n)
        }
        notes[noteEdit] = rest + moved
        var others: Set<Int> = []
        for group in elsewhere {
            var stay = store[group.lane].notes[pattern(ofLane: group.lane)].filter { !isSelected(lane: group.lane, $0) }
            var went: [SeqNote] = []
            for var n in group.notes {
                n.step += dx; n.note += dy
                n.length = min(n.length, steps(lane: group.lane, pattern(ofLane: group.lane)) - n.step)
                stay.removeAll { $0.note == n.note && $0.step == n.step }
                went.append(n)
                others.insert(Sequencer.key(lane: group.lane, n.note, n.step))
            }
            store[group.lane].notes[pattern(ofLane: group.lane)] = stay + went
        }
        select(hits: Set(lifted.map { Sequencer.key($0.pad, $0.step + dx) }), notes: Set(moved.map { Sequencer.key($0.note, $0.step) }), others: others)
        app.pads.gridVersion += 1
        app.saveSoon()
        return true
    }

    func deleteSelection() {
        guard hasSelection else { return }
        Log.write("seq   DELETE of \(selectionCount) selected, pattern \(edit + 1)")
        pushUndo()
        for k in selectedHits { drums.setStep(edit, k / 1000, k % 1000, 0) }
        notes[noteEdit].removeAll { isSelected($0) }
        for i in store.indices where i != lane { store[i].notes[pattern(ofLane: i)].removeAll { isSelected(lane: i, $0) } }
        clearSelection()
        app.pads.gridVersion += 1
        app.saveSoon()
    }

    /// Makes the selected notes longer or shorter by a number of steps.
    func stretchSelection(_ d: Int) {
        guard !selectedNotes.isEmpty || !selectedOthers.isEmpty, d != 0 else { return }
        pushUndo()
        let length = noteSteps(noteEdit)
        for i in notes[noteEdit].indices where isSelected(notes[noteEdit][i]) {
            notes[noteEdit][i].length = max(1, min(length - notes[noteEdit][i].step, notes[noteEdit][i].length + d))
        }
        for l in store.indices where l != lane {
            let own = steps(lane: l, pattern(ofLane: l))
            for i in store[l].notes[pattern(ofLane: l)].indices where isSelected(lane: l, store[l].notes[pattern(ofLane: l)][i]) {
                store[l].notes[pattern(ofLane: l)][i].length = max(1, min(own - store[l].notes[pattern(ofLane: l)][i].step, store[l].notes[pattern(ofLane: l)][i].length + d))
            }
        }
        app.pads.gridVersion += 1
        app.saveSoon()
    }

    /// Pulls things onto a coarser grid (`grid` sixteenths: 2 is 1/8, 4 is 1/4, 8 is 1/2): each start goes
    /// to the nearest line. With something picked, only that; with nothing picked, the whole track the
    /// page shows (the drums' hits, or the lane's notes).
    func quantize(to grid: Int) {
        guard [2, 4, 8, 16].contains(grid) else { return }
        pushUndo()
        func snap(_ step: Int, _ length: Int) -> Int {
            let s = Int((Double(step) / Double(grid)).rounded()) * grid
            return s >= length ? max(0, length - grid) : s
        }
        let whole = !hasSelection && page != .drums, wholeDrums = !hasSelection && page == .drums
        var hits: Set<Int> = [], keys: Set<Int> = [], others: Set<Int> = []
        // Drum hits: the picked ones, or all of them on the DRUMS page. Two that land on one step leave the harder one.
        var picked = selectedHits
        if wholeDrums { for pad in 0..<DrumMachine.padCount { for step in 0..<steps(edit) where drum(pad, step) > 0 { picked.insert(Sequencer.key(pad, step)) } } }
        let lifted = picked.map { (pad: $0 / 1000, step: $0 % 1000, vel: drum($0 / 1000, $0 % 1000)) }
        for h in lifted { drums.setStep(edit, h.pad, h.step, 0) }
        for h in lifted {
            let to = snap(h.step, steps(edit))
            drums.setStep(edit, h.pad, to, max(h.vel, drums.step(edit, h.pad, to)))
            hits.insert(Sequencer.key(h.pad, to))
        }
        for l in store.indices {
            let own = steps(lane: l, pattern(ofLane: l))
            var kept: [SeqNote] = [], moved: [SeqNote] = []
            for n in store[l].notes[pattern(ofLane: l)] {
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
            store[l].notes[pattern(ofLane: l)] = kept
        }
        select(hits: wholeDrums ? [] : hits, notes: keys, others: others)
        app.pads.gridVersion += 1
        app.saveSoon()
    }

    /// Makes what is picked softer or harder (with nothing picked, the whole track the page shows).
    func nudgeVelocity(_ d: Float) {
        guard d != 0 else { return }
        pushUndo()
        let whole = !hasSelection && page != .drums
        var picked = selectedHits
        if !hasSelection, page == .drums { for pad in 0..<DrumMachine.padCount { for step in 0..<steps(edit) where drum(pad, step) > 0 { picked.insert(Sequencer.key(pad, step)) } } }
        for k in picked {
            let v = Int(drum(k / 1000, k % 1000))
            if v > 0 { drums.setStep(edit, k / 1000, k % 1000, UInt8(max(30, min(127, v + Int((d * 127).rounded()))))) }
        }
        for l in store.indices {
            for i in store[l].notes[pattern(ofLane: l)].indices {
                let n = store[l].notes[pattern(ofLane: l)][i]
                if l == lane ? (whole || isSelected(n)) : isSelected(lane: l, n) { store[l].notes[pattern(ofLane: l)][i].vel = max(0.15, min(1, n.vel + d)) }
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
        let own = steps(lane: target, pattern(ofLane: target))
        store[target].notes[pattern(ofLane: target)] = store[lane].notes[pattern(ofLane: lane)].filter { $0.step < own }.map { var n = $0; n.length = min(n.length, own - n.step); return n }
        app.pads.gridVersion += 1
        app.saveSoon()
    }

    /// Empties the drums of the pattern on screen and leaves the notes.
    func clearDrums() {
        Log.write("seq   CLEAR drums, pattern \(edit + 1)")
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
        store[i].notes[pattern(ofLane: i)] = []
        engine(store[i].instrument).allNotesOff()
        clearSelection()
        app.pads.gridVersion += 1
        app.saveSoon()
    }

    private func gather() -> (hits: [(pad: Int, step: Int, vel: UInt8)], notes: [SeqNote]) {
        (selectedHits.map { (pad: $0 / 1000, step: $0 % 1000, vel: drum($0 / 1000, $0 % 1000)) }, notes[noteEdit].filter { isSelected($0) })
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
        let drumLength = steps(edit), length = noteSteps(noteEdit), shift = step - first
        var hits: Set<Int> = [], keys: Set<Int> = []
        for h in items.hits where h.step + shift >= 0 && h.step + shift < drumLength {
            drums.setStep(edit, h.pad, h.step + shift, h.vel)
            hits.insert(Sequencer.key(h.pad, h.step + shift))
        }
        for var n in items.notes where n.step + shift >= 0 && n.step + shift < length {
            n.step += shift
            n.length = min(n.length, length - n.step)
            notes[noteEdit].removeAll { $0.note == n.note && $0.step == n.step }
            notes[noteEdit].append(n)
            keys.insert(Sequencer.key(n.note, n.step))
        }
        select(hits: hits, notes: keys)
        app.pads.gridVersion += 1
        app.saveSoon()
    }

    /// Pastes what was copied at the step last pressed on.
    func paste() {
        guard let clipboard else { return }
        put(clipboard, at: min(cursor, pageSteps - 1))
    }

    /// Repeats the selection right after itself, on the next beat line after its end.
    func duplicateSelection() {
        guard hasSelection else { return }
        let items = gather()
        let starts = items.hits.map(\.step) + items.notes.map(\.step)
        let ends = items.hits.map { $0.step + 1 } + items.notes.map { $0.step + $0.length }
        guard let first = starts.min(), let end = ends.max() else { return }
        let span = max(4, ((end - first + 3) / 4) * 4)
        guard first + span < min(items.hits.isEmpty ? Int.max : steps(edit), items.notes.isEmpty ? Int.max : noteSteps(noteEdit)) else { return }
        put(items, at: first + span)
    }

    // MARK: Undo

    /// Moves with every change that can be undone, and with every undo.
    @ObservationIgnored private(set) var undoMark = 0

    /// Remembers the tracks as they are, before a change: the drums in `pattern` (the one on screen
    /// when none is named), and each lane in its own pattern, or with `atStep` in the one it plays then.
    func pushUndo(_ pattern: Int? = nil, atStep: Int? = nil) {
        let p = pattern ?? edit
        let cells = (0..<(DrumMachine.padCount * DrumMachine.maxSteps)).map { drums.step(p, $0 / DrumMachine.maxSteps, $0 % DrumMachine.maxSteps) }
        let lanes = store.indices.map { i -> (pattern: Int, notes: [SeqNote], bars: Int) in
            let lp = atStep.map { self.pattern(ofLane: i, atStep: $0) } ?? self.pattern(ofLane: i)
            return (lp, store[i].notes[lp], bars(ofLane: i, lp))
        }
        keyCleared = false
        undoMark += 1
        undoStack.append(Undo(pattern: p, bars: bars[p], cells: cells, lanes: lanes))
        if undoStack.count > 40 { undoStack.removeFirst() }
        canUndo = true
    }

    func undo() {
        guard let last = undoStack.popLast() else { return }
        undoMark += 1
        keyCleared = false
        Log.write("seq   UNDO, pattern \(last.pattern + 1)")
        for (i, v) in last.cells.enumerated() { drums.setStep(last.pattern, i / DrumMachine.maxSteps, i % DrumMachine.maxSteps, v) }
        for (i, saved) in last.lanes.enumerated() where i < store.count {
            store[i].notes[saved.pattern] = saved.notes
            if bars(ofLane: i, saved.pattern) != saved.bars {
                var own = store[i].bars ?? bars
                while own.count < DrumMachine.patternCount { own.append(1) }
                own[saved.pattern] = saved.bars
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
        if pass != undoPass { undoPass = pass; pushUndo(pattern, atStep: absolute) }
    }

    /// The track REC writes to: what the pads play.
    private var recordTrack: Track {
        if app.pads.mode == .notes { return .lane(ensureLane(for: app.pads.noteTarget)) }
        return .drums
    }

    /// A track that is switched off would take the recording and play nothing back.
    private func switchOn(_ track: Track) {
        switch track {
        case .drums: if !drumsOn { setDrumsOn(true) }
        case .lane(let i): if i < store.count, !(store[i].on ?? true) { setLaneOn(i, true) }
        }
    }

    /// The REC key. Standing still, one bar is counted in; running, the recording waits for the next bar. A track with
    /// nothing in its pattern is recorded once round and then plays; on one that has something the hand plays on top
    /// until REC is pressed again. Pressed while waiting or recording, it ends that.
    func recordPressed() {
        // While a take plays the patterns are the take's: what was written now would go with them.
        if app.takes.playing, !app.takes.applying { Log.write("rec   a take is playing, nothing is recorded"); return }
        if recording || recordAt != nil { Log.write("rec   REC pressed again"); endRecording(); return }
        if let input = app.pads.inputInHand { input.recordPressed(); return }
        let track = recordTrack
        let length: Int, empty: Bool
        switchOn(track)
        switch track {
        case .drums:
            length = steps(edit)
            empty = !(0..<DrumMachine.padCount).contains { pad in (0..<length).contains { drums.step(edit, pad, $0) > 0 } }
        case .lane(let i):
            length = steps(lane: i, pattern(ofLane: i))
            empty = store[i].notes[pattern(ofLane: i)].isEmpty
        }
        undoPass = Int.min
        let at: Int
        if running {
            at = Int((app.mixer.transport / 4).rounded(.up)) * 16
        } else {
            at = start(countIn: 4)
        }
        recordEnd = empty ? at + length : nil
        recordLength = length
        recordAt = at
        Log.write("rec   waits for step \(at), \(recordEnd.map { "ends by itself at \($0)" } ?? "on top, until REC")  track \(track)")
        recordCount = max(1, Int((Double(at) * 0.25 - app.mixer.transport).rounded(.up)))
        if app.mixer.transportReset { recordCount = 4 }
        setClick()
    }

    /// The REC key is held: until it is let go, a pad that is struck loses what it has in the pattern instead of sounding.
    /// `ran` is whether the sequencer was running before the press.
    private(set) var erasing = false
    @ObservationIgnored private var eraseRan = false
    @ObservationIgnored private var erased = false
    func eraseBegins(ran: Bool) { erasing = true; eraseRan = ran; erased = false }

    /// Let go: with no pad struck, and held long enough, the whole pattern of the track the pads play goes.
    func eraseEnds(all: Bool) {
        guard erasing else { return }
        erasing = false
        if all, !erased { emptyPlayed() }
    }

    /// The press that came before the hold has begun or ended a recording; a start it made is taken back.
    private func takeBackPress() {
        if recording || recordAt != nil { endRecording() }
        app.pads.inputInHand?.takeBack()
        if !eraseRan { app.pads.setRunning(false) }
    }

    /// One drum's hits out of the pattern under the pads.
    func erase(drum pad: Int) {
        if !erased { takeBackPress(); erased = true }
        Log.write("seq   REC held: \(DrumKit.names[pad]) erased, pattern \(edit + 1)")
        clearedName = DrumKit.names[pad]; clearedUntil = CACurrentMediaTime() + 1.5
        guard (0..<DrumMachine.maxSteps).contains(where: { drums.step(edit, pad, $0) > 0 }) else { return }
        pushUndo()
        for s in 0..<DrumMachine.maxSteps { drums.setStep(edit, pad, s, 0) }
        keyCleared = true
        app.pads.gridVersion += 1
        app.saveSoon()
    }

    /// The notes a pad plays, out of the pattern of its instrument.
    func erase(notes: [Int], instrument: Int) {
        if !erased { takeBackPress(); erased = true }
        let i = ensureLane(for: instrument), p = pattern(ofLane: i)
        Log.write("seq   REC held: notes \(notes) erased, track \(i + 1)")
        clearedName = notes.first.map { n in app.instrument(instrument)?.kit?.name(DrumMachine.pad(ofNote: n)) ?? PadsModel.noteName(n) } ?? ""; clearedUntil = CACurrentMediaTime() + 1.5
        guard store[i].notes[p].contains(where: { notes.contains($0.note) }) else { return }
        pushUndo()
        store[i].notes[p].removeAll { notes.contains($0.note) }
        clearSelection()
        keyCleared = true
        app.pads.gridVersion += 1
        app.saveSoon()
    }

    /// Empties the pattern of the track the pads play.
    private func emptyPlayed() {
        takeBackPress()
        if let input = app.pads.inputInHand {
            input.emptyLoop()
            clearedName = ""; clearedUntil = CACurrentMediaTime() + 1.5
            return
        }
        guard [.notes, .drum, .split, .steps].contains(app.pads.mode) else { Log.write("rec   REC held: the pads play no track, nothing emptied"); return }
        let track = recordTrack
        Log.write("rec   REC held: empties \(track)")
        switch track {
        case .drums: clearDrums()
        case .lane(let i): clearLane(i)
        }
        keyCleared = true
        clearedName = ""; clearedUntil = CACurrentMediaTime() + 1.5
    }
    /// The last change was a pattern emptied from the REC key: PLAY held brings it back even from a standstill.
    @ObservationIgnored private(set) var keyCleared = false
    @ObservationIgnored private var clearedUntil = 0.0
    @ObservationIgnored private var clearedName = ""

    /// Starts the sequencer from the top of its patterns, after a count-in of some beats; answers the first step. While
    /// a deck, others on Link or a running file set the beat the transport stays where it is, and the start is a bar line of it.
    @discardableResult
    func start(countIn beats: Double = 0) -> Int {
        var first = Int.min
        app.takes.kept(.start, v: Float(beats)) { first = begin(countIn: beats) }
        return first
    }

    private func begin(countIn beats: Double) -> Int {
        let mixer = app.mixer, t = mixer.transport
        let free = !(mixer.masterDeck >= 0 && mixer.decks[mixer.masterDeck].playing) && app.link.peers == 0 && !app.engine.running
        let first: Int
        if free {
            // Beat 16 is the top of every pattern, whatever its length.
            first = 64
            for i in store.indices { for p in store[i].notes.indices { for n in store[i].notes[p].indices { store[i].notes[p][n].skip = Int.min } } }
            mixer.transportStart = 16 - max(0.1, beats)
            mixer.transportReset = true
        } else if beats > 0 {
            first = Int(((t + beats - 0.5) / 4).rounded(.up)) * 16
        } else {
            first = Int.min
        }
        from = first; drums.from = first
        app.pads.setRunning(true, from: first)
        return first
    }

    /// Ends the recording, or the wait for one. A note still held is written as far as it got.
    func endRecording(at beat: Double? = nil) {
        if recording { for note in Array(sounding.keys) { noteUp(note, at: beat) } }
        sounding = [:]
        recordAt = nil
        recording = false
        recordEnd = nil; recordCount = 0
        setClick()
    }

    private func recordChanged() {
        Log.write("rec   \(recording ? "begins" : "ends") at beat \(String(format: "%.2f", app.mixer.transport))")
        if !recording { recordEnd = nil; recordCount = 0 }
        setClick()
    }

    /// Whether what is struck at this step is written: while recording, and just ahead of its start.
    private func takes(_ step: Int) -> Bool {
        guard running, !app.mixer.transportReset, recording || recordAt.map({ step >= $0 }) == true else { return false }
        return recordEnd.map { step < $0 } ?? true
    }

    func setClick() {
        let mixer = app.mixer
        mixer.clickLevel = Sequencer.clickLevels[clickLevel].level
        // Not over a rhythm that is being caught: that one has a tempo of its own.
        if metronome, !app.catcher.listening { mixer.clickFrom = -Double.infinity; mixer.clickTo = Double.infinity; return }
        guard click, recording || recordAt != nil else { mixer.clickTo = -Double.infinity; mixer.clickFrom = Double.infinity; return }
        // Drums that play keep the time themselves; the click is for the count-in then.
        let p = edit
        let drumsPlay = drumsOn && (0..<DrumMachine.padCount).contains { pad in (0..<steps(p)).contains { drums.step(p, pad, $0) > 0 } }
        if drumsPlay, recordAt == nil { mixer.clickTo = -Double.infinity; return }
        mixer.clickTo = drumsPlay ? Double(recordAt ?? 0) * 0.25 : (recordEnd.map { Double($0) * 0.25 } ?? Double.infinity)
        mixer.clickFrom = recordAt.map { Double($0) * 0.25 - 4 } ?? -Double.infinity
    }

    /// Every frame: the wait turns into the recording, and the recording into the loop.
    private func followRecording(_ t: Double) {
        if let at = recordAt, t * 4 >= Double(at) {
            let end = recordEnd
            recordAt = nil
            recording = true
            recordEnd = end
            setClick()
        }
        if recording, let end = recordEnd, t * 4 >= Double(end) {
            // A round in which nothing was played is not the take: the recording waits for the hand.
            if undoPass == Int.min, sounding.isEmpty {
                recordEnd = end + recordLength
                Log.write("rec   nothing played yet, goes on to step \(end + recordLength)")
                setClick()
            } else {
                endRecording(at: Double(end) * 0.25)
            }
        }
        let to = recordAt ?? recordEnd
        let left = to.map { max(1, Int((Double($0) * 0.25 - t).rounded(.up))) } ?? 0
        if left != recordCount { recordCount = left }
    }

    /// A pad was struck by hand. With KAYIT on and the sequencer running it is written to the nearest step.
    func padPlayed(_ pad: Int, velocity: Float, at transport: Double? = nil) {
        app.catcher.struck(pad, velocity: velocity)
        let t = transport ?? app.mixer.transport
        let absolute = Int((t * 4).rounded())
        guard takes(absolute) else {
            if recording || recordAt != nil { Log.write("rec   pad \(pad + 1) at step \(absolute): outside the recording, not written") }
            return
        }
        Log.write("rec   pad \(pad + 1) written at step \(absolute), pattern \(drums.pattern + 1)")
        switchOn(.drums)
        let p = drums.pattern, length = steps(p)
        undoForRecording(absolute, p)
        drums.setStep(p, pad, ((absolute % length) + length) % length, UInt8(max(40, min(127, velocity * 127))))
        // Struck a little early: the step is still to come, and the hand already played it.
        if Double(absolute) * 0.25 > t { drums.skip[pad] = absolute }
        app.pads.gridVersion += 1
        app.saveSoon()
    }

    /// The kit the track on the page plays, when it is a drum kit's.
    var pageKit: KitModel? { if case .instrument(let i) = page { return app.instrument(i)?.kit }; return nil }

    func noteDown(_ note: Int, velocity: Float, at transport: Double? = nil, instrument: Int = 0) {
        if app.catcher.listening, app.instrument(instrument)?.kit != nil { app.catcher.struck(DrumMachine.pad(ofNote: note), velocity: velocity, instrument: instrument) }
        // What is played is written to the lane of the instrument being played, whichever lane is on
        // screen. An instrument that has no lane yet gets one the moment it is recorded.
        guard takes(Int(((transport ?? app.mixer.transport) * 4).rounded())) else { return }
        var target = store[lane].instrument == instrument ? lane : self.lane(for: instrument)
        if target == nil, store.count < Sequencer.maxLanes {
            var made = SeqLane(instrument: instrument, bars: bars)
            made.pattern = playing; made.playing = playing
            store.append(made)
            target = store.count - 1
            publish()
        }
        guard let target else { return }
        sounding[note] = (transport ?? app.mixer.transport, velocity, target)
    }

    func noteUp(_ note: Int, at transport: Double? = nil) {
        guard let began = sounding.removeValue(forKey: note), recording || recordAt != nil, running else { return }
        let t = transport ?? app.mixer.transport
        let absolute = Int((began.at * 4).rounded())
        guard began.lane < store.count else { return }
        switchOn(.lane(began.lane))
        let p = pattern(ofLane: began.lane, atStep: absolute), length = steps(lane: began.lane, p)
        undoForRecording(absolute, drums.pattern)
        let step = ((absolute % length) + length) % length
        var n = SeqNote(step: step, length: max(1, min(length, Int(((t - began.at) * 4).rounded()))), note: note, vel: began.vel)
        // A drum is a strike, however long the pad was held.
        if app.instrument(store[began.lane].instrument)?.kit != nil { n.length = 1 }
        // Still to come within what has not been handed to the synth yet: the hand already played it.
        if absolute > lastStep { n.skip = absolute }
        store[began.lane].notes[p].removeAll { $0.note == note && $0.step == step }
        store[began.lane].notes[p].append(n)
        app.pads.gridVersion += 1
        app.saveSoon()
    }

    // MARK: Playing

    // MARK: What is heard

    /// What every instrument has sounded in the last four bars, a sixteenth at a time, whatever played
    /// it: the sequencer, notes held on the pads, the arpeggiator, a code file, the keyboard. ALL draws it
    /// for a track whose sound does not come from the sequencer, and TO SEQ writes it into the track.
    static let heardSteps = 64
    @ObservationIgnored private var heard: [Int: [(low: UInt64, high: UInt64)]] = [:]
    @ObservationIgnored private var heardStep = Int.min
    @ObservationIgnored private(set) var heardAt = 0
    /// The drum hits heard in the same four bars, a sixteenth at a time: which pads struck.
    @ObservationIgnored private var heardDrums = [UInt16](repeating: 0, count: Sequencer.heardSteps)
    @ObservationIgnored private var drumsSeen = [Int](repeating: 0, count: DrumMachine.padCount)
    /// Since which step the pads have held something latched on an instrument (by its index; -1 the drums).
    @ObservationIgnored private var latchedSince: [Int: Int] = [:]
    /// The instruments whose track shows what the pads hold (live notes), and the drum hits the pads
    /// hold, shown over the drums' pattern: pad to steps.
    @ObservationIgnored private var mirroring: Set<Int> = []
    @ObservationIgnored private(set) var liveDrums: [Int: Set<Int>] = [:]

    private func listen() {
        let step = Int((app.mixer.transport * 4).rounded(.down))
        let n = Sequencer.heardSteps
        for instrument in app.instruments {
            let e = instrument.synth.engine
            var ring = heard[instrument.index] ?? Array(repeating: (0, 0), count: n)
            if heardStep == Int.min || step < heardStep || step - heardStep > n {
                ring = Array(repeating: (0, 0), count: n)
            } else if step > heardStep {
                // New steps start empty; a note still sounding is seen again this very frame.
                for s in (heardStep + 1)...step { ring[((s % n) + n) % n] = (0, 0) }
            }
            let i = ((step % n) + n) % n
            ring[i] = (ring[i].low | e.activeLow, ring[i].high | e.activeHigh)
            heard[instrument.index] = ring
        }
        // The drums: every pad that struck since the last look, on the step it is now (a repeat lands on
        // the grid, so the step it is heard on is the step it belongs to).
        let di = ((step % n) + n) % n
        if heardStep == Int.min || step < heardStep || step - heardStep > n {
            heardDrums = [UInt16](repeating: 0, count: n)
        } else if step > heardStep {
            for s in (heardStep + 1)...step { heardDrums[((s % n) + n) % n] = 0 }
        }
        for pad in 0..<DrumMachine.padCount where drums.hits[pad] != drumsSeen[pad] {
            drumsSeen[pad] = drums.hits[pad]
            if heardStep != Int.min { heardDrums[di] |= UInt16(1) << UInt16(pad) }
        }
        heardStep = step
        heardAt = step
    }

    /// What the pads hold latched is shown in the sequencer while they hold it. They go on playing it
    /// (their octave, repeat and arpeggiator answer at once), and every time a whole length of the track
    /// has been heard the track shows that loop as live notes (the drums' as live hits). When the pads let
    /// go of it, it is gone from the track as well: turning a pad off silences it. KEEP (`keepLive`) is
    /// what writes it into the track for the sequencer to play.
    private func takeOverLatched() {
        func due(_ key: Int, holding: Bool, length: Int) -> Bool {
            guard holding else { latchedSince[key] = nil; return false }
            let since = latchedSince[key] ?? heardAt
            latchedSince[key] = since
            return length > 0 && heardAt % length == 0 && heardAt - since >= length
        }
        var handed = false
        for instrument in app.instruments {
            let i = instrument.index
            let holding = app.pads.latched(instrument: i)
            let length = lane(for: i).map { steps(lane: $0, pattern(ofLane: $0)) } ?? bars[edit] * DrumMachine.stepCount
            if due(i, holding: holding, length: length), lastMirror[i] != heardAt {
                lastMirror[i] = heardAt
                mirror(i)
            }
            if !holding, mirroring.contains(i) {
                mirroring.remove(i)
                if let l = lane(for: i) {
                    for p in 0..<DrumMachine.patternCount { store[l].notes[p].removeAll { $0.live } }
                    publish()
                }
            }
        }
        let drumsHolding = app.pads.drumsLatched
        if due(-1, holding: drumsHolding, length: steps(edit)), lastMirror[-1] != heardAt {
            lastMirror[-1] = heardAt
            mirrorDrums()
        }
        if !drumsHolding, !liveDrums.isEmpty {
            liveDrums = [:]
            app.pads.gridVersion += 1
        }
        _ = handed
    }

    /// KEEP: what the pads hold on an instrument is written into its track, the pads let go of it, and the
    /// sequencer plays it from there (starting if it stood still), in time with what the pads were playing.
    func keepLive(_ instrument: Int) {
        guard mirroring.contains(instrument), let l = lane(for: instrument) else { return }
        mirroring.remove(instrument)
        for p in 0..<DrumMachine.patternCount { for k in store[l].notes[p].indices { store[l].notes[p][k].live = false } }
        if !(store[l].on ?? true) { setLaneOn(l, true) }
        publish()
        app.pads.releaseLatched(instrument: instrument)
        handOver()
        app.saveSoon()
    }

    /// KEEP on the drums: the hits the pads hold go into the drums' pattern, and the sequencer plays them.
    func keepLiveDrums() {
        guard !liveDrums.isEmpty else { return }
        pushUndo()
        for (pad, steps) in liveDrums { for k in steps where drums.step(edit, pad, k) == 0 { drums.setStep(edit, pad, k, 100) } }
        liveDrums = [:]
        if !drumsOn { setDrumsOn(true) }
        app.pads.releaseLatchedDrums()
        handOver()
        app.saveSoon()
    }

    private func handOver() {
        if !running {
            app.pads.setRunning(true)
            // From this very step, in time with what the pads were playing.
            lastStep = heardAt - 1
        } else {
            refill(from: heardAt + 1)
        }
        app.pads.gridVersion += 1
    }
    @ObservationIgnored private var lastMirror: [Int: Int] = [:]

    /// Shows the last loop the pads played on an instrument as live notes in its track: the live notes
    /// of before give way, the track's own notes stay.
    private func mirror(_ instrument: Int) {
        let i = ensureLane(for: instrument)
        guard store[i].instrument == instrument else { return }
        let p = pattern(ofLane: i), length = steps(lane: i, p)
        let own = store[i].notes[p].filter { !$0.live }
        let heard = heardNotes(instrument, length: length).filter { n in !own.contains { $0.note == n.note && $0.step == n.step } }
        if !mirroring.contains(instrument) { pushUndo(); mirroring.insert(instrument) }
        store[i].notes[p] = own + heard.map { var n = $0; n.live = true; return n }
        publish()
        app.pads.gridVersion += 1
    }

    /// Shows the last loop of latched drums over the drums' pattern.
    private func mirrorDrums() {
        let length = steps(edit), n = Sequencer.heardSteps
        guard length <= n else { return }
        let start = (heardAt / length) * length - length
        var live: [Int: Set<Int>] = [:]
        for k in 0..<length {
            let bits = heardDrums[(((start + k) % n) + n) % n]
            for pad in 0..<DrumMachine.padCount where bits & (UInt16(1) << UInt16(pad)) != 0 && drums.step(edit, pad, k) == 0 { live[pad, default: []].insert(k) }
        }
        liveDrums = live
        app.pads.gridVersion += 1
    }

    /// Whether a track shows notes the pads are playing now.
    func showsLive(_ instrument: Int) -> Bool { mirroring.contains(instrument) }

    /// Hands the lanes' notes for the steps from `start` up to what was already scheduled, once more.
    private func refill(from start: Int) {
        guard lastStep >= start else { return }
        let swing = Double(drums.swing)
        for s in start...lastStep {
            let beat = Double(s) * 0.25 + (s & 1 == 1 ? swing * 0.25 : 0)
            for (i, lane) in store.enumerated() where lane.on ?? true {
                let p = pattern(ofLane: i, atStep: s), length = steps(lane: i, p)
                let index = ((s % length) + length) % length
                for n in lane.notes[p] where n.step == index && !n.live {
                    let e = engine(lane.instrument)
                    if !e.isNoteActive(n.note) { e.schedule(note: n.note, velocity: n.vel, at: beat, length: Double(n.length) * 0.25 * 0.92) }
                }
            }
        }
    }

    /// Whether an instrument has sounded anything in the last four bars.
    func hasHeard(_ instrument: Int) -> Bool { heard[instrument]?.contains { $0.low != 0 || $0.high != 0 } ?? false }

    /// Whether what an instrument sounds now comes from somewhere other than the sequencer and is not
    /// shown in its track either: the sequencer is stopped, or the track is empty or switched off.
    func soundsFromElsewhere(_ instrument: Int) -> Bool {
        guard hasHeard(instrument), !mirroring.contains(instrument) else { return false }
        guard running, let i = lane(for: instrument), store[i].on ?? true else { return true }
        return store[i].notes[store[i].playing].isEmpty
    }

    /// What an instrument sounded over the last `length` steps, as notes from the step it starts on:
    /// the last whole stretch of that length that ended on a line of its length, or the one ending now.
    func heardNotes(_ instrument: Int, length: Int) -> [SeqNote] {
        guard let ring = heard[instrument], length > 0, length <= Sequencer.heardSteps else { return [] }
        let n = Sequencer.heardSteps
        func bits(_ s: Int) -> (low: UInt64, high: UInt64) { ring[((s % n) + n) % n] }
        func on(_ b: (low: UInt64, high: UInt64), _ note: Int) -> Bool { note < 64 ? (b.low >> UInt64(note)) & 1 == 1 : (b.high >> UInt64(note - 64)) & 1 == 1 }
        func notes(from start: Int) -> [SeqNote] {
            var out: [SeqNote] = []
            for note in 0..<128 {
                var began: Int?
                for k in 0...length {
                    let sounding = k < length && on(bits(start + k), note)
                    if sounding, began == nil { began = k }
                    if !sounding, let b = began { out.append(SeqNote(step: b, length: k - b, note: note)); began = nil }
                }
            }
            return out.sorted { $0.step < $1.step }
        }
        let lastLine = (heardAt / length) * length
        let whole = notes(from: lastLine - length)
        return whole.isEmpty ? notes(from: heardAt - length + 1) : whole
    }

    /// TO SEQ: writes what an instrument sounded (from the keyboard, a file, an arpeggiator held by the
    /// synth's own latch) into its track, in the pattern on screen for it, replacing what that pattern held.
    @discardableResult
    func writeHeard(_ instrument: Int) -> Int {
        let i = ensureLane(for: instrument)
        guard store[i].instrument == instrument else { return 0 }
        let p = pattern(ofLane: i), length = steps(lane: i, p)
        let notes = heardNotes(instrument, length: length)
        guard !notes.isEmpty else { return 0 }
        pushUndo()
        store[i].notes[p] = notes
        publish()
        app.pads.gridVersion += 1
        app.saveSoon()
        return notes.count
    }

    // MARK: Loops on the pads

    /// The sixteen pads of the LOOPS face: each keeps one track's loop, or nothing.
    private(set) var padLoops: [PadLoop?] = Array(repeating: nil, count: 16)
    /// The loop playing in a lane's place (by lane), or the drums' pattern to go back to, with the pad it is
    /// on; the pads whose loop stays on after they were let go (pressed with LATCH on).
    @ObservationIgnored private var loopInLane: [Int: (notes: [SeqNote], length: Int, pad: Int)] = [:]
    @ObservationIgnored private var drumsBack: (pattern: Int, pad: Int)?
    @ObservationIgnored private var loopLatched: Set<Int> = []
    /// A loop held over a latched one of the same track: the held pad, and the pad to go back to.
    @ObservationIgnored private var loopUnder: [Int: Int] = [:]
    /// The sequencer stood still when a loop pad started it: only the loops play, and when the last one
    /// ends it stands still again. Pressing PLAY makes it an ordinary run.
    var soloFromLoops = false
    /// A line the LOOPS face shows for a moment: what a press kept, or why it kept nothing.
    private(set) var loopNote = ""
    @ObservationIgnored private var loopNoteAt = 0.0

    private func say(_ text: String) {
        loopNote = text
        let at = CACurrentMediaTime()
        loopNoteAt = at
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in if self?.loopNoteAt == at { self?.loopNote = "" } }
    }

    /// Whether a pad's loop is playing now (held down, or on with LATCH).
    func loopPlaying(_ pad: Int) -> Bool { drumsBack?.pad == pad || loopInLane.values.contains { $0.pad == pad } }

    /// The track the LOOPS pads keep from: the one picked on the LOOPS face, else the one on the
    /// sequencer's page (the drums on ALL). By instrument, so it still names the same one when lanes move.
    var keepFrom: Int?? = nil
    var keepTrack: Track {
        switch keepFrom {
        case .some(.none): return .drums
        case .some(.some(let instrument)): return lane(for: instrument).map { .lane($0) } ?? .drums
        case .none: return pageTrack ?? .drums
        }
    }

    /// Keeps on a pad what a track (the KEEPS FROM one when none is named) plays now: its pattern, what the
    /// pads hold on it, and, when neither has anything, the last loop of what was heard from it (notes the
    /// pads, the keyboard or a file played). Keeps nothing, and says so, when nothing plays there.
    func keepLoop(at pad: Int, track: Track? = nil) {
        guard pad >= 0, pad < 16 else { return }
        let t = track ?? keepTrack
        func name(_ base: String) -> String {
            var n = 1
            while padLoops.contains(where: { $0?.name == "\(base) \(n)" }) { n += 1 }
            return "\(base) \(n)"
        }
        switch t {
        case .drums:
            let length = steps(edit)
            var cells: [Int: UInt8] = [:]
            for p in 0..<DrumMachine.padCount { for k in 0..<length where drums.step(edit, p, k) > 0 { cells[p * 1000 + k] = drums.step(edit, p, k) } }
            for (p, steps) in liveDrums { for k in steps where k < length && cells[p * 1000 + k] == nil { cells[p * 1000 + k] = 100 } }
            if cells.isEmpty, length <= Sequencer.heardSteps {
                let n = Sequencer.heardSteps, start = (heardAt / length) * length - length
                for k in 0..<length {
                    let bits = heardDrums[(((start + k) % n) + n) % n]
                    for p in 0..<DrumMachine.padCount where bits & (UInt16(1) << UInt16(p)) != 0 { cells[p * 1000 + k] = 100 }
                }
            }
            guard !cells.isEmpty else { say("Nothing plays on the drums now: write a pattern or play the pads, then keep it."); return }
            let hits = cells.keys.sorted().flatMap { [$0 / 1000, $0 % 1000, Int(cells[$0]!)] }
            padLoops[pad] = PadLoop(instrument: nil, name: name("DRUMS"), bars: bars[edit], hits: hits)
        case .lane(let i):
            guard i >= 0, i < store.count else { return }
            let p = pattern(ofLane: i), instrument = store[i].instrument
            let title = app.instrument(instrument)?.name ?? "SYNTH"
            let length = steps(lane: i, p)
            var notes = store[i].notes[p].map { var n = $0; n.live = false; return n }
            if notes.isEmpty { notes = heardNotes(instrument, length: length) }
            guard !notes.isEmpty else { say("Nothing plays on \(title) now: play it on the pads or the keyboard, or write it in the sequencer, then keep it."); return }
            padLoops[pad] = PadLoop(instrument: instrument, name: name(title), bars: bars(ofLane: i, p), notes: notes)
        }
        say("Kept " + (padLoops[pad]?.name ?? "") + ". Hold the pad to play it.")
        app.pads.gridVersion += 1
        app.saveSoon()
    }

    func clearLoop(at pad: Int) {
        guard pad >= 0, pad < 16 else { return }
        loopUnder = loopUnder.filter { $0.value != pad }
        if loopPlaying(pad) { stopLoop(pad) }
        padLoops[pad] = nil
        app.pads.gridVersion += 1
        app.saveSoon()
    }

    /// Writes a pad's loop into its track's pattern for good (the pad's right-click menu). UNDO takes it back.
    func commitLoop(_ pad: Int) {
        guard pad >= 0, pad < 16, let loop = padLoops[pad] else { return }
        if loopPlaying(pad) { stopLoop(pad) }
        let bars = max(1, min(4, loop.bars))
        if let instrument = loop.instrument {
            let i = ensureLane(for: instrument)
            pushUndo()
            let p = pattern(ofLane: i)
            store[i].notes[p] = loop.notes
            var own = store[i].bars ?? self.bars
            while own.count < DrumMachine.patternCount { own.append(1) }
            own[p] = bars
            store[i].bars = own
            publish()
        } else {
            pushUndo()
            for p in 0..<DrumMachine.padCount { for k in 0..<DrumMachine.maxSteps { drums.setStep(edit, p, k, 0) } }
            var h = 0
            while h + 2 < loop.hits.count { drums.setStep(edit, loop.hits[h], loop.hits[h + 1], UInt8(max(1, min(127, loop.hits[h + 2])))); h += 3 }
            self.bars[edit] = bars
            drums.lengths[edit] = Int32(bars * DrumMachine.stepCount)
        }
        app.pads.gridVersion += 1
        app.saveSoon()
    }

    /// A LOOPS pad goes down. Empty, it keeps what the KEEPS FROM track plays now. Full, its track plays the
    /// loop from the next sixteenth on, in its place in the bar. With LATCH on it stays when the pad is let go,
    /// in the place of any other loop of that track; a press on a loop that stays on ends it. Held over one that
    /// stays on, it gives way to that one again when let go. A sequencer standing still is started for the loops alone.
    func loopDown(_ pad: Int) {
        guard pad >= 0, pad < 16 else { return }
        app.takes.kept(.loopDown, a: pad) { pressLoop(pad) }
    }

    private func pressLoop(_ pad: Int) {
        guard let loop = padLoops[pad] else { keepLoop(at: pad); return }
        if loopLatched.contains(pad) { stopLoop(pad); return }
        let before = loop.instrument.map { i in lane(for: i).flatMap { loopInLane[$0]?.pad } } ?? drumsBack?.pad
        if let before, before != pad {
            let stays = loopLatched.remove(before) != nil ? before : loopUnder.removeValue(forKey: before)
            if !app.pads.latch { loopUnder[pad] = stays }
        }
        if app.pads.latch { loopLatched.insert(pad) }
        playLoop(pad, loop)
    }

    /// Puts a pad's loop in its track's place from the next sixteenth on.
    private func playLoop(_ pad: Int, _ loop: PadLoop) {
        let length = max(1, min(4, loop.bars)) * DrumMachine.stepCount
        if !running {
            app.pads.setRunning(true)
            soloFromLoops = true
        }
        let next = Int((app.mixer.transport * 4).rounded(.up))
        if let instrument = loop.instrument {
            let i = ensureLane(for: instrument)
            loopInLane[i] = (loop.notes, length, pad)
            if !(store[i].on ?? true) { setLaneOn(i, true) }
            takeUp(lane: i)
        } else {
            let slot = DrumMachine.loopSlot
            for p in 0..<DrumMachine.padCount { for k in 0..<DrumMachine.maxSteps { drums.setStep(slot, p, k, 0) } }
            var h = 0
            while h + 2 < loop.hits.count { drums.setStep(slot, loop.hits[h], loop.hits[h + 1], UInt8(max(1, min(127, loop.hits[h + 2])))); h += 3 }
            drums.lengths[slot] = Int32(length)
            if drumsBack == nil { drumsBack = (drums.pattern < DrumMachine.patternCount ? drums.pattern : playing, pad) } else { drumsBack?.pad = pad }
            drums.select(slot, atStep: next)
        }
        // Started for the loops alone: the drums sound only when it is their loop.
        if soloFromLoops { drums.running = drumsBack != nil }
        app.pads.gridVersion += 1
    }

    /// A lane's notes changed under the playhead (a loop came or went): what was on its way to the synth is
    /// forgotten, and the lane plays its new notes from the next sixteenth, a long one that began earlier
    /// included, so a chord held for a bar is heard whenever its pad is pressed.
    private func takeUp(lane i: Int) {
        let synth = engine(store[i].instrument)
        synth.forgetScheduled()
        guard running, store[i].on ?? true else { return }
        let next = Int((app.mixer.transport * 4).rounded(.up))
        play(lane: i, step: next, on: synth, late: true)
        // The steps the synth had been handed already; the ones after them follow as usual.
        if lastStep >= next, lastStep <= next + 4 { for s in next...lastStep { play(lane: i, step: s, on: synth) } }
    }

    /// Writes a whole line into an instrument's track, in the pattern it is on: its notes and its length in
    /// bars. The other tracks stay as they are (a performance file's inst('BASS').line(…)).
    func write(_ notes: [SeqNote], bars n: Int, instrument: Int) {
        let i = ensureLane(for: instrument), p = pattern(ofLane: i)
        var own = store[i].bars ?? bars
        while own.count < DrumMachine.patternCount { own.append(1) }
        own[p] = [1, 2, 4].contains(n) ? n : 1
        store[i].bars = own
        store[i].notes[p] = notes
        publish()
        app.pads.gridVersion += 1
        app.saveSoon()
    }

    /// Hands a lane's notes on a step to its synth. `late`: the notes that began before the step and are
    /// still going on, for what is left of them, instead of the ones that begin on it.
    private func play(lane i: Int, step s: Int, on synth: @autoclosure () -> Synth, late: Bool = false) {
        let p = pattern(ofLane: i, atStep: s)
        // A loop held on the LOOPS pads plays in the lane's place while it is held; a sequencer the
        // loops started plays nothing else.
        let held = loopInLane[i]
        if soloFromLoops, held == nil { return }
        let length = held?.length ?? steps(lane: i, p)
        let index = ((s % length) + length) % length
        let beat = Double(s) * 0.25 + (s & 1 == 1 ? Double(drums.swing) * 0.25 : 0)
        var target: Synth?
        for n in held?.notes ?? store[i].notes[p] where n.skip != s && !n.live {
            let gone = (index - n.step + length) % length
            guard late ? gone > 0 && gone < n.length : gone == 0 else { continue }
            if target == nil { target = synth() }
            target?.schedule(note: n.note, velocity: n.vel, at: beat, length: Double(n.length - gone) * 0.25 * 0.92)
        }
    }

    /// A LOOPS pad comes up: its loop ends and the track goes back to what it played, unless it was
    /// pressed with LATCH on (then a second press ends it).
    func loopUp(_ pad: Int) {
        guard !loopLatched.contains(pad) else { return }
        app.takes.kept(.loopUp, a: pad) { stopLoop(pad) }
    }

    private func stopLoop(_ pad: Int) {
        loopLatched.remove(pad)
        // It was held over a loop that stays on: that one takes its place again.
        if let base = loopUnder.removeValue(forKey: pad), loopPlaying(pad), let loop = padLoops[base] {
            loopLatched.insert(base)
            playLoop(base, loop)
            return
        }
        let next = Int((app.mixer.transport * 4).rounded(.up))
        for (i, held) in loopInLane where held.pad == pad { loopInLane[i] = nil; if i < store.count { takeUp(lane: i) } }
        if let back = drumsBack, back.pad == pad {
            drums.select(back.pattern, atStep: running ? next : nil)
            drumsBack = nil
        }
        if soloFromLoops {
            drums.running = drumsBack != nil
            if loopInLane.isEmpty && drumsBack == nil {
                // The loops started it: with the last one ended it stands still again, and what they started ends.
                app.pads.setRunning(false)
                for lane in store { engine(lane.instrument).allNotesOff() }
            }
        }
        app.pads.gridVersion += 1
    }

    /// Ends every loop the pads play, the ones that stay on too.
    func endLoops() {
        loopUnder = [:]
        for pad in padLoops.indices where loopPlaying(pad) { stopLoop(pad) }
        loopLatched = []
    }

    /// Called every frame: follows the audio thread and hands the coming notes to the synth.
    // MARK: What a take puts in the patterns

    /// The patterns sounding when a take begins, whatever is on screen.
    func sound(drums p: Int, lanes: [Int]) {
        if p >= 0, p < DrumMachine.patternCount { drums.select(p, atStep: nil); playing = p; predicted = p; pending = nil; queued = nil }
        for (i, q) in lanes.enumerated() where i < store.count && q >= 0 && q < DrumMachine.patternCount { store[i].playing = q; store[i].queued = nil; store[i].switchAt = nil }
        publish()
    }

    func replay(hits: [Int], pattern p: Int) {
        guard p >= 0, p < DrumMachine.patternCount else { return }
        var want: [Int: UInt8] = [:]
        for i in stride(from: 0, to: hits.count - 2, by: 3) { want[hits[i] * DrumMachine.maxSteps + hits[i + 1]] = UInt8(max(0, min(127, hits[i + 2]))) }
        for pad in 0..<DrumMachine.padCount { for step in 0..<DrumMachine.maxSteps {
            let v = want[pad * DrumMachine.maxSteps + step] ?? 0
            if drums.step(p, pad, step) != v { drums.setStep(p, pad, step, v) }
        } }
        app.pads.gridVersion += 1
    }

    /// A note that is there already stays the one it is: it may have been told to keep silent once.
    func replay(notes: [SeqNote], lane i: Int, pattern p: Int) {
        guard i >= 0, i < store.count, p >= 0, p < DrumMachine.patternCount else { return }
        let had = store[i].notes[p]
        store[i].notes[p] = notes.map { n in had.first { $0.step == n.step && $0.note == n.note && $0.length == n.length && $0.vel == n.vel && !$0.live } ?? n }
        if i == lane { clearSelection() }
        publish()
    }

    func replay(loops: [PadLoop?]) { if loops.count == 16 { padLoops = loops } }

    func tick() {
        app.catcher.tick()
        listen()
        takeOverLatched()
        // The hidden place a held loop plays from is not a pattern of the screen's.
        if drums.pattern < DrumMachine.patternCount, playing != drums.pattern { playing = drums.pattern }
        if let q = queued, pending == nil, q == drums.pattern { queued = nil }
        guard running else {
            if recordAt != nil { endRecording() }
            lastStep = Int.min
            from = Int.min
            predicted = drums.pattern
            if pending != nil { pending = nil; queued = nil }
            // Stopped, a lane that was waiting goes to its pattern at once.
            var changed = false
            for i in store.indices where store[i].switchAt != nil || store[i].playing != pattern(ofLane: i) {
                store[i].playing = pattern(ofLane: i); store[i].queued = nil; store[i].switchAt = nil
                changed = true
            }
            if changed { publish() }
            return
        }
        // Started this moment: the transport is on its way to the start, and the first notes are handed out from there.
        let t = app.mixer.transportReset ? app.mixer.transportStart : app.mixer.transport
        followRecording(t)
        if from != Int.min, t * 4 >= Double(from) + 1 { from = Int.min; drums.from = Int.min }
        // A lane whose switch step has come is on its new pattern now.
        let now = Int((t * 4).rounded(.down))
        var flipped = false
        for i in store.indices {
            if let at = store[i].switchAt, let q = store[i].queued, now >= at {
                store[i].playing = q; store[i].queued = nil; store[i].switchAt = nil
                flipped = true
            }
        }
        if flipped { publish() }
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
            for (i, lane) in store.enumerated() where s >= from && lane.on ?? true { play(lane: i, step: s, on: engine(lane.instrument)) }
        }
    }

    /// Where the playhead is in a track's pattern on screen, in steps, or nil when that pattern is not sounding.
    func playhead(_ track: Track) -> Double? {
        guard running else { return nil }
        let length: Double
        switch track {
        case .drums:
            guard drums.pattern == edit else { return nil }
            length = Double(steps(edit))
        case .lane(let i):
            guard i >= 0, i < store.count, store[i].playing == pattern(ofLane: i) else { return nil }
            length = Double(steps(lane: i, pattern(ofLane: i)))
        }
        let p = (app.mixer.transport * 4).truncatingRemainder(dividingBy: length)
        return p < 0 ? p + length : p
    }

    /// The track a page shows (ALL shows none in particular).
    var pageTrack: Track? {
        switch page {
        case .all: return nil
        case .drums: return .drums
        case .instrument: return .lane(lane)
        }
    }

    // MARK: Saving

    var state: SeqState {
        get {
            var s = SeqState()
            s.bars = bars
            s.drumsOn = drumsOn
            // What the pads are holding right now is shown, not kept: it is kept once they let go of it.
            let kept = store.map { lane -> SeqLane in var l = lane; l.notes = l.notes.map { $0.filter { !$0.live } }; return l }
            s.notes = kept[0].notes
            s.lanes = kept
            s.lane = lane
            s.edit = edit
            s.base = base
            s.noteLength = noteLength
            s.loops = padLoops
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
                    let pattern = min(DrumMachine.patternCount - 1, max(0, saved.pattern ?? newValue.edit))
                    return SeqLane(instrument: max(0, min(Mixer.maxInstruments - 1, saved.instrument)), notes: clean(saved.notes), bars: own, on: saved.on,
                                   pattern: pattern, playing: pattern)
                }
            } else {
                let pattern = min(DrumMachine.patternCount - 1, max(0, newValue.edit))
                store = [SeqLane(instrument: 0, notes: clean(newValue.notes), pattern: pattern, playing: pattern)]
            }
            lane = min(store.count - 1, max(0, newValue.lane ?? 0))
            // An instrument's page shows that instrument's lane: put the page right for what was read.
            if case .instrument(let i) = page, store[lane].instrument != i {
                reading = true
                if let l = self.lane(for: i) { lane = l } else { page = .instrument(store[lane].instrument) }
                reading = false
            }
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
            if let loops = newValue.loops, loops.count == 16 { padLoops = loops } else if newValue.loops == nil { padLoops = Array(repeating: nil, count: 16) }
            undoStack = []
            canUndo = false
            app.pads.gridVersion += 1
        }
    }
}
