import AppKit

/// CATCH: a rhythm is played on the pads as it comes, with no click, and Puls finds its tempo and its first
/// beat, writes it into the pattern and plays it on. What it heard wrong is put right with a key: half or
/// double the tempo, a step earlier or later in the bar.
@Observable
final class CatchModel {
    private(set) var listening = false
    /// What was found, while its keys are on screen: until something else changes the pattern, or ✓.
    private(set) var found: BeatFinder.Found?
    private(set) var count = 0
    @ObservationIgnored private var hits: [BeatFinder.Hit] = []
    @ObservationIgnored private var kit: Int?
    @ObservationIgnored private var began = 0.0
    @ObservationIgnored private var before = 120.0
    @ObservationIgnored private var near: Double?
    @ObservationIgnored private var shift = 0
    @ObservationIgnored private var mark = 0
    @ObservationIgnored private var words = ""
    @ObservationIgnored private var wordsUntil = 0.0
    @ObservationIgnored private(set) var key: Trigger!
    @ObservationIgnored private(set) var metronomeKey: Trigger!
    /// The clock of the hand; a test has its own.
    @ObservationIgnored var now: () -> Double = { CACurrentMediaTime() }
    private var app: AppModel { .shared }

    /// This long without a strike, and the rhythm is over.
    static let silence = 2.2

    init() {
        key = Trigger("seq.catch", "CATCH THE BEAT", .pads) { [unowned self] in self.press() }
        metronomeKey = Trigger("seq.metronome", "METRONOME", .pads) { [unowned self] in self.app.seq.metronome.toggle() }
    }

    private func tell(_ text: String) { words = text; wordsUntil = now() + 2.5 }

    /// What the top bar says beside the tempo.
    func sign() -> (text: String, light: Double, done: Double?)? {
        if listening { return (count == 0 ? "PLAY IT" : "HEARD \(count)", 0.75, nil) }
        return !words.isEmpty && now() < wordsUntil ? (words, 0.3, nil) : nil
    }

    func press() { if listening { finish() } else { begin() } }

    private func begin() {
        let mixer = app.mixer
        if mixer.masterDeck >= 0, mixer.decks[mixer.masterDeck].playing { tell("DECK LEADS"); return }
        // The rhythm is for the drums the pads play: a second kit's when they are on one, the drums' otherwise.
        kit = app.pads.mode == .notes && app.pads.noteKit != nil ? app.pads.noteInstrument.index : nil
        app.pads.stopAll()
        if kit == nil, app.pads.target != .drums { app.pads.go(to: .drums) }
        if app.pads.repeatOn { app.pads.setRepeat(on: false) }
        hits = []; count = 0; found = nil; near = nil; shift = 0; words = ""
        began = now()
        listening = true
        key.isOn = true
        app.seq.setClick()
        Log.write("catch listens")
    }

    func cancel() {
        guard listening else { return }
        listening = false
        key.isOn = false
        app.seq.setClick()
    }

    /// A drum was struck by hand; `instrument` is the second kit it belongs to.
    func struck(_ pad: Int, velocity: Float, instrument: Int? = nil) {
        guard listening, instrument == kit else { return }
        hits.append(BeatFinder.Hit(t: now(), pad: pad, vel: velocity))
        if hits.count > 400 { hits.removeFirst() }
        count = hits.count
    }

    /// Every frame.
    func tick() {
        if found != nil, app.seq.undoMark != mark { found = nil }
        guard listening else { return }
        if app.pads.running { cancel(); return }
        if let last = hits.last {
            if hits.count >= 4, now() - last.t > CatchModel.silence { finish() } else if now() - last.t > 8 { cancel() }
        } else if now() - began > 20 { cancel() }
    }

    private func finish() {
        cancel()
        guard let heard = BeatFinder.find(hits) else {
            tell("TRY AGAIN")
            Log.write("catch \(hits.count) strikes: not enough to find a beat")
            return
        }
        before = app.manualBPM
        put(heard, restart: true)
    }

    private func put(_ f: BeatFinder.Found, restart: Bool) {
        let seq = app.seq
        if let kit {
            seq.pushUndo()
            seq.write(f.cells.flatMap { pad, row in row.map { SeqNote(step: $0.key, length: 1, note: DrumMachine.note(ofPad: pad), vel: min(1, max(0.1, $0.value))) } },
                      bars: f.bars, instrument: kit)
            app.instrument(kit)?.kit?.groove = ""
        } else {
            // A new length is an undo step of its own; one is enough to go back.
            if seq.steps(seq.edit) != f.bars * DrumMachine.stepCount { seq.setDrumBars(f.bars) } else { seq.pushUndo() }
            for pad in 0..<DrumMachine.padCount {
                for step in 0..<DrumMachine.maxSteps { app.mixer.drums.setStep(seq.edit, pad, step, UInt8(max(0, min(127, (f.cells[pad]?[step] ?? 0) * 127)))) }
            }
            app.pads.nameGroove("")
            app.pads.gridVersion += 1
            seq.setDrumsOn(true)
        }
        app.setManualBPM(f.bpm.rounded())
        found = f
        mark = seq.undoMark
        Log.write("catch \(hits.count) strikes: \(String(format: "%.1f", f.bpm)) BPM, \(f.bars) bar(s), \(Int(f.loose * 1000)) ms loose")
        app.saveSoon()
        if restart || !app.pads.running { seq.start() }
    }

    /// The same strikes heard at another tempo, or moved in the bar.
    private func again(restart: Bool) {
        guard found != nil, app.seq.undoMark == mark, let f = BeatFinder.find(hits, near: near, shift: shift) else { return }
        app.seq.undo()
        put(f, restart: restart)
    }

    func scale(_ by: Double) {
        guard let f = found, (40...230).contains(f.bpm * by) else { return }
        near = f.bpm * by; shift = 0
        again(restart: true)
    }

    func move(_ steps: Int) {
        guard let f = found else { return }
        if near == nil { near = f.bpm }
        shift += steps
        // A tempo set by hand since then stays: only the place in the bar changes.
        let tempo = app.manualBPM
        again(restart: false)
        app.setManualBPM(tempo)
    }

    func undo() {
        guard found != nil, app.seq.undoMark == mark else { found = nil; return }
        app.pads.stopAll()
        app.seq.undo()
        app.setManualBPM(before)
        found = nil
    }

    func keep() { found = nil }
}
