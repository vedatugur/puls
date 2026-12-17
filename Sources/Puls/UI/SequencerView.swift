import SwiftUI
import AppKit

/// Where everything on the sequencer's grid is, worked out once from its size and used both
/// to draw it and to turn a press into a cell.
struct SeqLayout {
    let size: CGSize
    /// Drum lanes, top to bottom, as pad numbers.
    let pads: [Int]
    /// How many rows the piano roll shows, and its lowest note.
    let rollRows: Int
    let base: Int
    /// How many steps the grid is wide: the longer of the drums and the lane on screen.
    let steps: Int
    /// The drums' own length and the lane's. The shorter one is drawn again across the grid, and a
    /// press on a repeat lands on the step it repeats.
    var drumSteps = 16
    var noteSteps = 16

    static let labelW: CGFloat = 62
    static let rulerH: CGFloat = 15
    static let gap: CGFloat = 7

    var rowH: CGFloat { max(6, (size.height - SeqLayout.rulerH - SeqLayout.gap) / CGFloat(pads.count + rollRows)) }
    var cellW: CGFloat { max(1, (size.width - SeqLayout.labelW) / CGFloat(steps)) }
    var drumsTop: CGFloat { SeqLayout.rulerH }
    var rollTop: CGFloat { SeqLayout.rulerH + CGFloat(pads.count) * rowH + SeqLayout.gap }

    enum Place: Equatable {
        case drumLabel(pad: Int)
        case drum(pad: Int, step: Int)
        case keyLabel(note: Int)
        case key(note: Int, step: Int)
        case none
    }

    func step(at x: CGFloat) -> Int { min(steps - 1, max(0, Int((x - SeqLayout.labelW) / cellW))) }
    func drumStep(at x: CGFloat) -> Int { step(at: x) % max(1, drumSteps) }
    func noteStep(at x: CGFloat) -> Int { step(at: x) % max(1, noteSteps) }

    func place(_ p: CGPoint) -> Place {
        if p.y >= drumsTop, p.y < drumsTop + CGFloat(pads.count) * rowH {
            let pad = pads[min(pads.count - 1, Int((p.y - drumsTop) / rowH))]
            return p.x < SeqLayout.labelW ? .drumLabel(pad: pad) : .drum(pad: pad, step: drumStep(at: p.x))
        }
        if p.y >= rollTop, p.y < rollTop + CGFloat(rollRows) * rowH {
            let note = base + rollRows - 1 - min(rollRows - 1, Int((p.y - rollTop) / rowH))
            return p.x < SeqLayout.labelW ? .keyLabel(note: note) : .key(note: note, step: noteStep(at: p.x))
        }
        return .none
    }

    func drumRect(row: Int, step: Int) -> CGRect {
        CGRect(x: SeqLayout.labelW + CGFloat(step) * cellW, y: drumsTop + CGFloat(row) * rowH, width: cellW, height: rowH)
    }

    func noteRect(_ n: SeqNote) -> CGRect? {
        guard n.note >= base, n.note < base + rollRows else { return nil }
        return CGRect(x: SeqLayout.labelW + CGFloat(n.step) * cellW, y: rollTop + CGFloat(base + rollRows - 1 - n.note) * rowH,
                      width: CGFloat(min(n.length, max(1, noteSteps - n.step))) * cellW, height: rowH)
    }
}

/// The big sequencer: drum lanes above, the synth's notes below, on one ruler of bars.
/// Click to put a hit or a note, click again to take it away, drag a note to make it longer;
/// with KAYIT on, what is played on the pads and the keyboard is written as it loops.
struct SequencerView: View {
    @Environment(AppModel.self) private var app
    @State private var gesture = Gesture.none

    private enum Gesture: Equatable {
        case none
        case paint(pad: Int, value: UInt8)
        /// Stretching a note by its right end.
        case note(index: Int, fresh: Bool, moved: Bool)
        /// Carrying one note by its body: where the hand took it, and whether it has moved yet.
        case carry(index: Int, grabStep: Int, grabNote: Int, moved: Bool)
        /// Carrying the selection: the step and pitch the hand is over, and whether it has moved yet.
        case move(step: Int, note: Int?, moved: Bool)
        case band(from: CGPoint)
    }

    private static let noteNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    private static var families: [Color] { Theme.families }
    /// The lanes shown when not all sixteen are: hat, open hat, rim, perc, clap, snare, bass, kick.
    private static let usual = [15, 14, 10, 7, 5, 4, 2, 0]

    static func name(of note: Int) -> String { noteNames[note % 12] + "\(note / 12 - 1)" }

    /// Which drum lanes to show, top to bottom: all of them, or the usual eight with any other lane that has hits.
    static func lanes(_ seq: Sequencer) -> [Int] {
        if seq.allPads { return Array((0..<DrumMachine.padCount).reversed()) }
        var used: [Int] = []
        for pad in 0..<DrumMachine.padCount where !usual.contains(pad) {
            if (0..<seq.steps(seq.edit)).contains(where: { seq.drum(pad, $0) > 0 }) { used.append(pad) }
        }
        return (usual + used).sorted(by: >)
    }

    static func layout(_ seq: Sequencer, size: CGSize) -> SeqLayout {
        // Rows are kept about 12 points tall: the drum lanes take what they need, the piano roll
        // takes the rest, never fewer than six notes (scroll or OKTAV moves it).
        let pads = lanes(seq)
        let fit = Int((size.height - SeqLayout.rulerH - SeqLayout.gap) / 11.8)
        return SeqLayout(size: size, pads: pads, rollRows: max(6, min(25, fit - pads.count)), base: seq.base, steps: seq.gridSteps(seq.edit),
                         drumSteps: seq.steps(seq.edit), noteSteps: seq.noteSteps(seq.edit))
    }

    var body: some View {
        let seq = app.seq
        Panel("SEQUENCER", .pads, trailing: AnyView(Chip(text: "CLOSE") { seq.open = false }.fixedSize().help("Close the sequencer and go back to the synth and pads"))) {
            VStack(spacing: 6) {
                // Two short rows rather than one long one, so the sequencer fits a narrow place without being drawn small.
                header.boxed().frame(height: 22)
                channels.boxed().frame(height: 22)
                tools.boxed().frame(height: 22)
                Island(touch: Touch(down: { p, _, shift in press(p, accent: shift) }, move: { drag($0) }, up: { _ in release() }), inside: true) {
                    SequencerCanvas(seq: seq, drums: app.mixer.drums)
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { seq.canvasFrame = $0 }
                .onGeometryChange(for: CGSize.self) { $0.size } action: { seq.canvasSize = $0 }
            }
        }
    }

    /// The top row: transport, tool, pattern, length and lane.
    private var header: some View {
        let seq = app.seq
        return HStack(spacing: 5) {
            Pad(trigger: app.pads.run, label: seq.running ? "■ STOP" : "▶ PLAY").frame(width: 58)
                .help("Loop the pattern or stop it")
            Chip(text: (seq.recording ? "● REC" : "○ REC") + recordTarget, on: seq.recording, tint: .red) { seq.recording.toggle() }
                .fixedSize().spot("seq.rec").help("On: while the sequencer runs, what you play is written to the nearest step of the channel you play: drums to DRUMS, notes to the lane of the instrument the pads or the keyboard are playing (a lane is made if it has none)")
            Segments(options: ["DRAW", "SELECT"], selected: seq.tool == .draw ? 0 : 1, tint: .yellow) { seq.tool = $0 == 0 ? .draw : .select; if $0 == 0 { seq.clearSelection() } }
                .frame(width: 104)
                .help("DRAW: click to put, click to remove; move a note by its body, lengthen it by its right end. SELECT: drag a frame around things or click them one by one (Shift adds), then move, duplicate or delete them together.")
            Text("PATTERN").font(Theme.label(8.5)).foregroundStyle(Theme.faint).fixedSize().padding(.leading, 6)
            HStack(spacing: 5) {
            ForEach(0..<DrumMachine.patternCount, id: \.self) { p in
                let name = Sequencer.patternNames[p]
                Chip(text: seq.playing == p && seq.running ? "▶ " + name : (seq.queued == p ? "… " + name : name),
                     on: seq.edit == p, tint: seq.queued == p ? .yellow : Zone.pads.color) { seq.select(p) }
                    .frame(width: 38)
                    .help("Pattern \(name): pressed while playing, it takes over at the end of the playing pattern")
            }
            }
            .spot("seq.patterns")
            // The note lanes: which one the roll shows, and the instrument it plays.
            Menu {
                Section("Lane on screen") {
                    ForEach(seq.laneInstruments.indices, id: \.self) { i in
                        Button((i == seq.lane ? "✓ " : "   ") + "Lane \(i + 1)  →  " + (app.instrument(seq.laneInstruments[i])?.name ?? "SYNTH")) { seq.selectLane(i) }
                    }
                }
                Section("This lane plays") {
                    ForEach(app.instruments) { instrument in
                        Button((instrument.index == seq.laneInstruments[seq.lane] ? "✓ " : "   ") + instrument.name) { seq.setLaneInstrument(instrument.index) }
                    }
                }
                Section("Add a lane for") {
                    ForEach(app.instruments) { instrument in
                        Button(instrument.name) { seq.addLane(instrument: instrument.index) }.disabled(seq.laneInstruments.count >= Sequencer.maxLanes)
                    }
                }
                if seq.laneInstruments.count > 1 {
                    Section("Copy this lane's notes to") {
                        ForEach(seq.laneInstruments.indices, id: \.self) { i in
                            if i != seq.lane { Button("Lane \(i + 1)  →  " + (app.instrument(seq.laneInstruments[i])?.name ?? "SYNTH")) { seq.copyLane(to: i) } }
                        }
                    }
                    Button("Remove this lane and its notes") { seq.removeLane() }
                }
            } label: {
                Text("LANES ▾")
                    .font(Theme.label(9.5)).foregroundStyle(.black).lineLimit(1)
                    .padding(.horizontal, 7).frame(maxHeight: .infinity)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Zone.synth.color)).contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().padding(.leading, 6)
            .spot("seq.lanes")
            .help("The note lanes. Each lane plays one instrument, so the sequencer can play a bass on one synth and chords on another while you play a third by hand. The roll shows one lane; the others' notes are faint behind it.")
            Spacer(minLength: 0)
        }
    }

    /// Where a recording goes right now: the channel the pads are playing.
    private var recordTarget: String {
        let pads = app.pads
        let name = app.instrument(pads.noteTarget)?.name ?? "SYNTH"
        switch pads.mode {
        case .drum, .steps, .cue: return " → DRUMS"
        case .split: return " → DRUMS + " + name
        case .notes: return " → " + name
        default: return ""
        }
    }

    /// The channels: everything that runs side by side in this pattern. The drums, a lane of notes
    /// for each instrument that has one, and the loop of each input. Each has its own switch and
    /// its own length.
    private var channels: some View {
        let seq = app.seq
        let _ = app.pads.gridVersion
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                HStack(spacing: 2) {
                    Chip(text: (seq.drumsOn ? "▶ " : "■ ") + "DRUMS", on: seq.drumsOn, tint: Zone.pads.color) { seq.setDrumsOn(!seq.drumsOn) }
                        .fixedSize().spot("seq.channel.drums").help("The drums' own switch: off, the other channels go on without them")
                    ForEach([1, 2, 4], id: \.self) { n in
                        Chip(text: "\(n)", on: seq.steps(seq.edit) == n * 16) { seq.setDrumBars(n) }.frame(width: 20)
                            .help("Make the drums \(n) bars long in this pattern; the note lanes keep their own length")
                    }
                }
                ForEach(seq.laneInstruments.indices, id: \.self) { i in
                    let name = app.instrument(seq.laneInstruments[i])?.name ?? "SYNTH"
                    HStack(spacing: 2) {
                        Chip(text: seq.laneOn[i] ? "▶" : "■", on: seq.laneOn[i], tint: Zone.synth.color) { seq.setLaneOn(i, !seq.laneOn[i]) }
                            .frame(width: 20).help("This lane's own switch: off, it keeps its notes and stays silent")
                        Chip(text: name, on: i == seq.lane, tint: Zone.synth.color) { seq.selectLane(i) }
                            .fixedSize().help("Show this lane in the roll below")
                        ForEach([1, 2, 4], id: \.self) { n in
                            Chip(text: "\(n)", on: seq.laneBars[i] == n) { seq.setLaneBars(n, lane: i) }.frame(width: 20)
                                .help("Make this lane \(n) bars long in this pattern, whatever the drums' length")
                        }
                    }
                }
                ForEach(app.inputs) { input in LoopChannel(input: input) }
            }
            .padding(.horizontal, 2)
        }
        .spot("seq.channels")
    }

    /// The second row: what a new note is like (or, while things are picked, what can be done
    /// with them), and what applies to the whole pattern.
    private var tools: some View {
        let seq = app.seq
        return HStack(spacing: 5) {
            // While things are picked the row is theirs: the length and octave buttons step aside.
            if !seq.hasSelection {
                Text("NOTE").font(Theme.label(8.5)).foregroundStyle(Theme.faint).fixedSize().padding(.leading, 6)
                ForEach([(1, "1/16"), (2, "1/8"), (4, "1/4"), (8, "1/2")], id: \.0) { length, name in
                    Chip(text: name, on: seq.noteLength == length, tint: Zone.synth.color) { seq.noteLength = length }.frame(width: 32)
                        .help("The length of a note you put; you can also lengthen a note by dragging to the right")
                }
                Text("OCTAVE").font(Theme.label(8.5)).foregroundStyle(Theme.faint).fixedSize().padding(.leading, 6)
                Chip(text: "−") { seq.base = max(12, seq.base - 12) }.frame(width: 22).help("Move the note grid down an octave")
                Chip(text: "+") { seq.base = min(96, seq.base + 12) }.frame(width: 22).help("Move the note grid up an octave")
            }
            Spacer(minLength: 4)
            if seq.hasSelection {
                // What can be done with what is picked. The same from the keyboard: arrows, Delete, ⌘C ⌘V ⌘D.
                Text("\(seq.selectionCount) selected").font(Theme.label(9)).foregroundStyle(.yellow).fixedSize()
                Chip(text: "◀") { seq.pushUndo(); seq.moveSelection(steps: -1) }.frame(width: 22).help("Move the selection one step back (← key; a beat with Shift)")
                Chip(text: "▶") { seq.pushUndo(); seq.moveSelection(steps: 1) }.frame(width: 22).help("Move the selection one step forward (→ key)")
                Chip(text: "▲") { seq.pushUndo(); seq.moveSelection(steps: 0, semitones: 1) }.frame(width: 22).help("Raise the selected notes a semitone (↑ key; an octave with Shift)")
                Chip(text: "▼") { seq.pushUndo(); seq.moveSelection(steps: 0, semitones: -1) }.frame(width: 22).help("Lower the selected notes a semitone (↓ key)")
                Chip(text: "SHORTER") { seq.stretchSelection(-1) }.fixedSize().help("Shorten the selected notes by a step")
                Chip(text: "LONGER") { seq.stretchSelection(1) }.fixedSize().help("Lengthen the selected notes by a step")
                Chip(text: "SOFTER") { seq.nudgeVelocity(-0.12) }.fixedSize().help("Make what is selected softer")
                Chip(text: "HARDER") { seq.nudgeVelocity(0.12) }.fixedSize().help("Make what is selected harder; a harder note is drawn fuller")
                Chip(text: "DUPLICATE", tint: .yellow) { seq.duplicateSelection() }.fixedSize().help("Put the selection once more right after itself (⌘D). ⌘C copies, ⌘V pastes at the step you last clicked. Copying takes the drums and the lane on screen.")
                Chip(text: "DELETE SELECTION", tint: .red) { seq.deleteSelection() }.fixedSize().help("Delete the selected hits and notes (Delete key)")
                Rectangle().fill(Theme.stroke).frame(width: 1, height: 16)
            }
            Menu {
                ForEach([(2, "1/8"), (4, "1/4"), (8, "1/2")], id: \.0) { grid, name in
                    Button("To the nearest \(name)") { seq.quantize(to: grid) }
                }
            } label: { MenuChip(text: "QUANTIZE") }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().spot("seq.quantize")
                .help("Pull starts onto a coarser grid. With things selected, only those; with nothing selected, every note of the lane on screen.")
            Chip(text: "ACROSS LANES", on: seq.allLanes, tint: .yellow) { seq.allLanes.toggle() }.fixedSize()
                .help("On: a selection frame and ⌘A also take the notes of the other lanes (drawn pale), so the parts of several instruments move, stretch and go together")
            Chip(text: "ALL PADS", on: seq.allPads) { seq.allPads.toggle() }.fixedSize()
                .help("Off: the eight most used drums and any that have hits. On: all sixteen pads.")
            Menu {
                ForEach(0..<DrumMachine.patternCount, id: \.self) { p in
                    if p != seq.edit { Button("Copy to pattern \(Sequencer.patternNames[p])") { seq.copy(to: p) } }
                }
            } label: { MenuChip(text: "COPY PATTERN") }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .help("Copy the pattern on screen to another pattern")
            Chip(text: "UNDO") { seq.undo() }.fixedSize().opacity(seq.canUndo ? 1 : 0.4).help("Undo the last change or the last recording pass")
            Menu {
                Button("The drums") { seq.clearDrums() }
                Button("This lane: " + (app.instrument(seq.laneInstruments[seq.lane])?.name ?? "SYNTH")) { seq.clearLane() }
                if seq.laneInstruments.count > 1 { Button("Every note lane") { seq.clearNotes() } }
                Divider()
                Button("The whole pattern") { seq.clear() }
            } label: { MenuChip(text: "CLEAR") }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().spot("seq.clear")
                .help("Empty one channel of the pattern on screen, or all of it (UNDO brings it back)")
        }
    }

    // MARK: The hand on the grid

    private func local(_ window: CGPoint) -> (SeqLayout, CGPoint)? {
        let seq = app.seq, frame = seq.canvasFrame
        guard frame.width > 0, frame.height > 0 else { return nil }
        // The grid is laid out in its own points and may be drawn smaller (the surface scaled to the
        // window, the block scaled to its place): a press is taken back to the grid's own points.
        let size = seq.canvasSize.width > 1 ? seq.canvasSize : frame.size
        let scale = frame.width / size.width
        return (SequencerView.layout(seq, size: size), CGPoint(x: (window.x - frame.minX) / scale, y: (window.y - frame.minY) / scale))
    }

    private func press(_ window: CGPoint, accent: Bool) {
        guard let (layout, p) = local(window) else { return }
        let seq = app.seq
        let place = layout.place(p)
        if case .drum(_, let step) = place { seq.cursor = step }
        if case .key(_, let step) = place { seq.cursor = step }
        if seq.tool == .select { pressToSelect(place, p, add: accent); return }
        switch place {
        case .drumLabel(let pad):
            app.mixer.drums.hit(pad, velocity: 0.8)
        case .keyLabel(let note):
            seq.audition(note: note)
        case .drum(let pad, let step):
            seq.pushUndo()
            seq.clearSelection()
            let value: UInt8 = seq.drum(pad, step) > 0 ? 0 : (accent ? 127 : 100)
            seq.setDrum(pad, step, value)
            if value > 0, !seq.running { app.mixer.drums.hit(pad, velocity: Float(value) / 127) }
            gesture = .paint(pad: pad, value: value)
        case .key(let note, let step):
            seq.clearSelection()
            if let index = seq.noteIndex(note: note, step: step) {
                // By its right end a note is stretched; by its body it is carried.
                let n = seq.notes[seq.edit][index]
                let end = SeqLayout.labelW + CGFloat(n.step + n.length) * layout.cellW
                if p.x > end - min(8, max(4, layout.cellW * 0.45)) {
                    gesture = .note(index: index, fresh: false, moved: false)
                } else {
                    gesture = .carry(index: index, grabStep: step - n.step, grabNote: note, moved: false)
                }
            } else {
                seq.pushUndo()
                let index = seq.addNote(note: note, step: step, length: seq.noteLength)
                if !seq.running { seq.audition(note: note) }
                gesture = .note(index: index, fresh: true, moved: false)
            }
        case .none:
            gesture = .none
        }
    }

    /// The select tool: a press on something picks it (Shift adds to what is picked) and a drag carries
    /// everything picked; a press on empty grid starts a rubber band.
    private func pressToSelect(_ place: SeqLayout.Place, _ p: CGPoint, add: Bool) {
        let seq = app.seq
        switch place {
        case .drumLabel(let pad): app.mixer.drums.hit(pad, velocity: 0.8)
        case .keyLabel(let note): seq.audition(note: note)
        case .drum(let pad, let step) where seq.drum(pad, step) > 0:
            if !seq.isSelected(hit: pad, step) { seq.pick(hit: pad, step, only: !add) }
            gesture = .move(step: step, note: nil, moved: false)
        case .key(let note, let step):
            if let index = seq.noteIndex(note: note, step: step) {
                let n = seq.notes[seq.edit][index]
                if !seq.isSelected(n) { seq.pick(note: n, only: !add) }
                gesture = .move(step: step, note: note, moved: false)
            } else {
                if !add { seq.clearSelection() }
                gesture = .band(from: p)
            }
        default:
            if !add { seq.clearSelection() }
            gesture = .band(from: p)
        }
    }

    private func drag(_ window: CGPoint) {
        guard let (layout, p) = local(window) else { return }
        let seq = app.seq
        switch gesture {
        case .paint(let pad, let value):
            // Dragging along a lane paints it (or wipes it), whatever lane the pointer strays into.
            let step = layout.drumStep(at: p.x)
            if seq.drum(pad, step) != value { seq.setDrum(pad, step, value) }
        case .note(let index, let fresh, let moved):
            guard index < seq.notes[seq.edit].count else { return }
            let note = seq.notes[seq.edit][index]
            let length = max(1, layout.noteStep(at: p.x) - note.step + 1)
            if length != note.length {
                if !fresh && !moved { seq.pushUndo() }
                seq.setLength(index, length)
                seq.noteLength = min(16, length)
                gesture = .note(index: index, fresh: fresh, moved: true)
            }
        case .carry(let index, let grabStep, let grabNote, let moved):
            guard index < seq.notes[seq.edit].count else { return }
            let n = seq.notes[seq.edit][index]
            let toStep = layout.noteStep(at: p.x) - grabStep
            var toNote = n.note
            if case .key(let note, _) = layout.place(p) { toNote = n.note + (note - grabNote) }
            if toStep != n.step || toNote != n.note {
                if !moved { seq.pushUndo() }
                let now = seq.moveNote(index, toStep: toStep, note: toNote)
                if toNote != n.note, !seq.running { seq.audition(note: seq.notes[seq.edit][now].note) }
                gesture = .carry(index: now, grabStep: grabStep, grabNote: grabNote + (seq.notes[seq.edit][now].note - n.note), moved: true)
            }
        case .move(let step, let note, let moved):
            let toStep = layout.step(at: p.x)
            var toNote = note
            if note != nil, case .key(let over, _) = layout.place(p) { toNote = over }
            let dx = toStep - step, dy = (toNote ?? 0) - (note ?? 0)
            if dx != 0 || dy != 0 {
                if !moved { seq.pushUndo() }
                // Only as far as the selection could really go: the hand keeps hold of the same spot on it.
                let before = (seq.selectedHits, seq.selectedNotes)
                if seq.moveSelection(steps: dx, semitones: dy) {
                    let wentX = shift(before.0, before.1, seq.selectedHits, seq.selectedNotes).steps
                    let wentY = shift(before.0, before.1, seq.selectedHits, seq.selectedNotes).semitones
                    gesture = .move(step: step + wentX, note: note.map { $0 + wentY }, moved: true)
                }
            }
        case .band(let from):
            let rect = CGRect(x: min(from.x, p.x), y: min(from.y, p.y), width: abs(p.x - from.x), height: abs(p.y - from.y))
            seq.marquee = rect
            var hits: Set<Int> = [], notes: Set<Int> = []
            for (row, pad) in layout.pads.enumerated() {
                for step in 0..<layout.drumSteps where seq.drum(pad, step) > 0 && layout.drumRect(row: row, step: step).intersects(rect) {
                    hits.insert(Sequencer.key(pad, step))
                }
            }
            for n in seq.notes[seq.edit] { if let r = layout.noteRect(n), r.intersects(rect) { notes.insert(Sequencer.key(n.note, n.step)) } }
            var others: Set<Int> = []
            if seq.allLanes {
                for o in seq.otherNotes(seq.edit) { if let r = layout.noteRect(o.note), r.intersects(rect) { others.insert(Sequencer.key(lane: o.lane, o.note.note, o.note.step)) } }
            }
            seq.select(hits: hits, notes: notes, others: others)
        case .none: break
        }
    }

    /// How far a selection went, read from where its first item was and is.
    private func shift(_ hitsBefore: Set<Int>, _ notesBefore: Set<Int>, _ hitsAfter: Set<Int>, _ notesAfter: Set<Int>) -> (steps: Int, semitones: Int) {
        if let a = notesBefore.min(), let b = notesAfter.min() { return (b % 1000 - a % 1000, b / 1000 - a / 1000) }
        if let a = hitsBefore.min(), let b = hitsAfter.min() { return (b % 1000 - a % 1000, 0) }
        return (0, 0)
    }

    private func release() {
        // A click on a note that was already there, without dragging it, takes it away.
        switch gesture {
        case .note(let index, false, false), .carry(let index, _, _, false):
            app.seq.pushUndo()
            app.seq.removeNote(index)
        default: break
        }
        app.seq.marquee = nil
        gesture = .none
    }
}

/// The grid itself. It redraws on its own clock inside an island, so the playhead moving
/// across it costs the rest of the window nothing.
struct SequencerCanvas: View {
    let seq: Sequencer
    let drums: DrumMachine

    private static var families: [Color] { Theme.families }
    private static let black: Set<Int> = [1, 3, 6, 8, 10]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
            Canvas { ctx, size in
                // Reading the time is what makes this drawing new each tick: without it the system takes
                // the canvas for unchanged and never draws it again.
                _ = timeline.date
                let l = SequencerView.layout(seq, size: size)
                let left = SeqLayout.labelW, rowH = l.rowH, cellW = l.cellW
                let gridW = size.width - left
                let synth = Zone.synth.color

                // Lanes.
                for (row, pad) in l.pads.enumerated() {
                    let y = l.drumsTop + CGFloat(row) * rowH
                    ctx.fill(Path(CGRect(x: left, y: y, width: gridW, height: rowH - 1)), with: .color(.white.opacity(row % 2 == 0 ? 0.055 : 0.035)))
                    let color = SequencerCanvas.families[DrumKit.family(pad)]
                    ctx.draw(Text(DrumKit.names[pad]).font(Theme.label(min(9, rowH * 0.62))).foregroundStyle(color.opacity(0.95)),
                             at: CGPoint(x: left - 6, y: y + rowH / 2), anchor: .trailing)
                }
                for i in 0..<l.rollRows {
                    let note = l.base + l.rollRows - 1 - i
                    let y = l.rollTop + CGFloat(i) * rowH
                    let dark = SequencerCanvas.black.contains(note % 12)
                    ctx.fill(Path(CGRect(x: left, y: y, width: gridW, height: rowH - 1)), with: .color(.white.opacity(dark ? 0.025 : 0.06)))
                    // The piano down the side: white and black keys, with the name on every C and A.
                    ctx.fill(Path(CGRect(x: left - 22, y: y, width: 18, height: rowH - 1)), with: .color(dark ? Color(white: 0.12) : Color(white: 0.82)))
                    // Every white key is named when the rows are tall enough to read it.
                    if note % 12 == 0 || note % 12 == 9 || (rowH >= 11 && !dark) {
                        ctx.draw(Text(SequencerView.name(of: note)).font(Theme.label(min(9, rowH * 0.62))).foregroundStyle(Theme.dim),
                                 at: CGPoint(x: left - 27, y: y + rowH / 2), anchor: .trailing)
                    }
                }

                // Bar, beat and step lines, and the ruler.
                for s in 0...l.steps {
                    let x = left + CGFloat(s) * cellW
                    let strength: Double = s % 16 == 0 ? 0.55 : (s % 4 == 0 ? 0.22 : 0.07)
                    var line = Path()
                    line.move(to: CGPoint(x: x, y: s % 16 == 0 ? 0 : l.drumsTop))
                    line.addLine(to: CGPoint(x: x, y: size.height))
                    ctx.stroke(line, with: .color(.white.opacity(strength)), lineWidth: s % 16 == 0 ? 1.2 : 1)
                    if s < l.steps, s % 4 == 0 {
                        let label = s % 16 == 0 ? "\(s / 16 + 1)" : "\(s / 16 + 1).\(s % 16 / 4 + 1)"
                        ctx.draw(Text(label).font(Theme.label(s % 16 == 0 ? 9.5 : 8)).foregroundStyle(s % 16 == 0 ? Theme.text : Theme.faint),
                                 at: CGPoint(x: x + 4, y: SeqLayout.rulerH / 2), anchor: .leading)
                    }
                }

                // Hits and notes.
                for (row, pad) in l.pads.enumerated() {
                    let color = SequencerCanvas.families[DrumKit.family(pad)]
                    for step in 0..<l.steps {
                        // Past the drums' own length the same steps come round again: drawn faint.
                        let own = step < l.drumSteps
                        let v = seq.drum(pad, step % l.drumSteps)
                        guard v > 0 else { continue }
                        let r = l.drumRect(row: row, step: step).insetBy(dx: 1.5, dy: 1.5)
                        ctx.fill(Path(roundedRect: r, cornerRadius: 2.5), with: .color(color.opacity((v > 110 ? 1 : 0.72) * (own ? 1 : 0.32))))
                        if own, seq.isSelected(hit: pad, step) { ctx.stroke(Path(roundedRect: r.insetBy(dx: -1, dy: -1), cornerRadius: 3), with: .color(.white), lineWidth: 1.5) }
                    }
                }
                // What the other lanes play in this pattern, faint, behind the lane being edited.
                for o in seq.otherNotes(seq.edit) {
                    guard let r = l.noteRect(o.note) else { continue }
                    let box = r.insetBy(dx: 1, dy: 2.5)
                    ctx.fill(Path(roundedRect: box, cornerRadius: 2), with: .color(Color.white.opacity(seq.allLanes ? 0.3 : 0.16)))
                    if seq.isSelected(lane: o.lane, o.note) { ctx.stroke(Path(roundedRect: box.insetBy(dx: -1, dy: -1), cornerRadius: 3), with: .color(.white), lineWidth: 1.5) }
                }
                // The lane's notes coming round again where the grid is longer than the lane: faint.
                if l.noteSteps < l.steps {
                    for n in seq.notes[seq.edit] {
                        guard let r = l.noteRect(n) else { continue }
                        for turn in 1..<max(2, l.steps / l.noteSteps) {
                            ctx.fill(Path(roundedRect: r.offsetBy(dx: CGFloat(turn * l.noteSteps) * cellW, dy: 0).insetBy(dx: 1, dy: 1.5), cornerRadius: 2.5), with: .color(synth.opacity(0.28)))
                        }
                    }
                }
                // Where each part ends and starts over.
                for (length, top, bottom) in [(l.drumSteps, l.drumsTop, l.rollTop - SeqLayout.gap), (l.noteSteps, l.rollTop, size.height)] where length < l.steps {
                    let x = left + CGFloat(length) * cellW
                    ctx.fill(Path(CGRect(x: x, y: top, width: gridW - CGFloat(length) * cellW, height: bottom - top)), with: .color(.black.opacity(0.22)))
                    ctx.draw(Text("↻ repeats").font(Theme.label(8)).foregroundStyle(Theme.faint), at: CGPoint(x: x + 5, y: top + 6), anchor: .leading)
                }
                for n in seq.notes[seq.edit] {
                    guard let r = l.noteRect(n) else { continue }
                    let box = r.insetBy(dx: 1, dy: 1.5)
                    // A harder note is drawn fuller.
                    ctx.fill(Path(roundedRect: box, cornerRadius: 2.5), with: .color(synth.opacity(0.4 + 0.55 * Double(n.vel))))
                    ctx.fill(Path(CGRect(x: box.minX, y: box.minY, width: 2.5, height: box.height)), with: .color(.white.opacity(0.9)))
                    // The right end is the handle that stretches the note.
                    if box.width > 10 { ctx.fill(Path(CGRect(x: box.maxX - 2.5, y: box.minY + 2, width: 1.5, height: box.height - 4)), with: .color(.black.opacity(0.35))) }
                    if seq.isSelected(n) { ctx.stroke(Path(roundedRect: box.insetBy(dx: -1, dy: -1), cornerRadius: 3), with: .color(.white), lineWidth: 1.5) }
                }
                // Notes above or below what the roll shows: a mark at the edge, so nothing plays unseen.
                let above = seq.notes[seq.edit].filter { $0.note >= l.base + l.rollRows }, below = seq.notes[seq.edit].filter { $0.note < l.base }
                for n in above { ctx.fill(Path(CGRect(x: left + CGFloat(n.step) * cellW + 1, y: l.rollTop - 3, width: max(2, cellW - 2), height: 2)), with: .color(synth)) }
                for n in below { ctx.fill(Path(CGRect(x: left + CGFloat(n.step) * cellW + 1, y: size.height - 2, width: max(2, cellW - 2), height: 2)), with: .color(synth)) }

                if let band = seq.marquee {
                    ctx.fill(Path(band), with: .color(.yellow.opacity(0.12)))
                    ctx.stroke(Path(band), with: .color(.yellow.opacity(0.9)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }

                // The playhead, only over the pattern that is sounding.
                if let p = seq.playhead() {
                    let x = left + CGFloat(p) * cellW
                    ctx.fill(Path(CGRect(x: left + CGFloat(Int(p)) * cellW, y: l.drumsTop, width: cellW, height: size.height - l.drumsTop)), with: .color(.white.opacity(0.08)))
                    var line = Path()
                    line.move(to: CGPoint(x: x, y: 0))
                    line.addLine(to: CGPoint(x: x, y: size.height))
                    ctx.stroke(line, with: .color(.white.opacity(0.9)), lineWidth: 1.5)
                } else if seq.running {
                    ctx.draw(Text("Pattern \(Sequencer.patternNames[seq.playing]) is playing; this one is not queued")
                        .font(Theme.label(9)).foregroundStyle(Theme.faint), at: CGPoint(x: size.width - 6, y: SeqLayout.rulerH / 2), anchor: .trailing)
                }
            }
        }
    }
}


/// An input's loop as a channel of the sequencer: its switch, the one key that records and lays
/// more on top, how many bars the next recording takes, and a way to empty it.
struct LoopChannel: View {
    @Environment(AppModel.self) private var app
    let input: InputModel

    static func keyText(_ loop: Looper.Status, has: Bool) -> String {
        switch loop.phase {
        case .armed: return String(format: "● IN %.0f", max(1, loop.beatsLeft.rounded(.up)))
        case .recording: return String(format: "● REC %.0f", max(1, loop.beatsLeft.rounded(.up)))
        case .overdub: return "● OVERDUB"
        case .idle: return has ? "+ OVERDUB" : "● LOOP"
        }
    }

    var body: some View {
        let loop = input.loop, slot = app.seq.playing
        let has = loop.has[slot], on = loop.playing[slot]
        HStack(spacing: 2) {
            Chip(text: (has && on ? "↻ " : "■ ") + (input.index == 0 ? "INPUT" : input.name), on: has && on, tint: Zone.input.color) { input.setLoopPlaying(!on) }
                .fixedSize().opacity(has ? 1 : 0.55)
                .help(has ? "This input's loop in the playing pattern: its own switch" : "This input has no loop in the playing pattern yet")
            Chip(text: LoopChannel.keyText(loop, has: has), on: loop.phase != .idle, tint: .red) { input.loopPress() }
                .fixedSize()
                .help("Nothing recorded: waits for the next bar line, records the chosen bars of what this input plays, then loops it. A loop playing: lays more on top until pressed again. Waiting or recording: calls it off.")
            ForEach([1, 2, 4], id: \.self) { n in
                Chip(text: "\(n)", on: has ? loop.bars[slot] == n : input.loopBars == n) { input.loopBars = n }.frame(width: 20)
                    .opacity(has ? 0.6 : 1)
                    .help("How many bars the next recording takes")
            }
            if has {
                Chip(text: "NEW") { input.loopRecord() }.fixedSize().help("Record this loop again from the next bar line, replacing it")
                Chip(text: "✕") { input.clearLoop() }.frame(width: 20).help("Empty this input's loop in the playing pattern")
            }
        }
    }
}
