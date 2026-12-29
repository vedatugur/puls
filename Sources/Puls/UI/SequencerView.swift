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
    /// How many steps the grid is wide: the length of the track the page shows.
    let steps: Int
    /// The drums' own length and the lane's (on a page both are the track's length).
    var drumSteps = 16
    var noteSteps = 16
    /// The tallest a row is drawn: a page with few drum rows does not blow them up to fill the height.
    var maxRowH: CGFloat = .infinity

    static let labelW: CGFloat = 62
    static let rulerH: CGFloat = 15
    static let gap: CGFloat = 7

    /// The room between the drum rows and the roll, when a grid has both.
    private var middle: CGFloat { !pads.isEmpty && rollRows > 0 ? SeqLayout.gap : 0 }
    var rowH: CGFloat { min(maxRowH, max(6, (size.height - SeqLayout.rulerH - middle) / CGFloat(max(1, pads.count + rollRows)))) }
    var cellW: CGFloat { max(1, (size.width - SeqLayout.labelW) / CGFloat(steps)) }
    var drumsTop: CGFloat { SeqLayout.rulerH }
    var rollTop: CGFloat { SeqLayout.rulerH + CGFloat(pads.count) * rowH + middle }
    /// Where the rows end: below it the page is empty.
    var bottom: CGFloat { rollTop + CGFloat(rollRows) * rowH }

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

/// The big sequencer. A row of pages on top: ALL, where every track is a row of its own, and a page
/// for each track (the drums, every instrument), where that track alone fills the grid. The page and
/// the pads go together: turning the page sends the pads there, and the pads turn the page.
/// Click to put a hit or a note, click again to take it away, drag a note to make it longer; with
/// REC on, what is played on the pads and the keyboard is written as it loops.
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
    static let usual = [15, 14, 10, 7, 5, 4, 2, 0]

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

    /// The grid of the page: the drum rows on the DRUMS page, a piano roll of about twelve points a
    /// row on an instrument's page (OCTAVE moves it).
    static func layout(_ seq: Sequencer, size: CGSize) -> SeqLayout {
        if case .instrument = seq.page {
            let fit = Int((size.height - SeqLayout.rulerH) / 12)
            let steps = seq.noteSteps(seq.noteEdit)
            // A drum kit's page has a row for each of its sixteen drums.
            if seq.pageKit != nil {
                return SeqLayout(size: size, pads: [], rollRows: DrumMachine.padCount, base: DrumMachine.firstNote, steps: steps, drumSteps: steps, noteSteps: steps, maxRowH: 26)
            }
            return SeqLayout(size: size, pads: [], rollRows: max(6, min(48, fit)), base: seq.base, steps: steps, drumSteps: steps, noteSteps: steps)
        }
        let steps = seq.steps(seq.edit)
        return SeqLayout(size: size, pads: lanes(seq), rollRows: 0, base: seq.base, steps: steps, drumSteps: steps, noteSteps: steps, maxRowH: 26)
    }

    var body: some View {
        let seq = app.seq
        Panel("SEQUENCER", .pads, trailing: AnyView(Chip(text: "CLOSE") { seq.open = false }.fixedSize().help("Close the sequencer and go back to the synth and pads"))) {
            VStack(spacing: 6) {
                header.boxed().frame(height: 22)
                if seq.page == .all {
                    sceneRow.boxed().frame(height: 22)
                    SeqAllView()
                } else {
                    trackRow.boxed().frame(height: 22)
                    tools.boxed().frame(height: 22)
                    Island(touch: Touch(down: { p, _, shift in press(p, accent: shift) }, move: { drag($0) }, up: { _ in release() }), inside: true) {
                        SequencerCanvas(seq: seq, drums: app.mixer.drums)
                    }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { seq.canvasFrame = $0 }
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { seq.canvasSize = $0 }
                }
            }
        }
    }

    /// The top row: the transport, recording, and the pages.
    private var header: some View {
        let seq = app.seq
        return HStack(spacing: 5) {
            Pad(trigger: app.pads.run, label: seq.running ? "■ STOP" : "▶ PLAY").frame(width: 58)
                .help("Run or stop every track. The same key as ▶ SEQ on the pads.")
            Chip(text: recordText + recordTarget, on: seq.recording || seq.recordAt != nil || (app.pads.inputInHand?.loop.phase ?? .idle) != .idle, tint: seq.recordAt != nil ? .yellow : .red) { app.pads.recordKey.press() }
                .fixedSize().modifier(Learnable(id: "seq.rec")).spot("seq.rec").help("Records what you play into the track you play. Standing still, it counts one bar in; running, it waits for the next bar. An empty pattern is recorded once round and then plays by itself; on one that has something you play on top until you press REC again.")
            Chip(text: "CLICK", on: seq.click) { seq.click.toggle() }.fixedSize().spot("seq.click")
                .help("Off, the top bar counts silently beside the tempo. On, a click while counting in, and while recording when no drums play. With spare outputs it goes to the headphones only.")
            Rectangle().fill(Theme.stroke).frame(width: 1, height: 16).padding(.horizontal, 3)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 3) {
                    pageKey("ALL", on: seq.page == .all, tint: .white) { seq.page = .all }
                        .spot("seq.page.all").help("Every track at once, one row each: its pattern, its switch, its length, and what it plays. Click a row to open its page.")
                    pageKey("DRUMS", on: seq.page == .drums, tint: Zone.pads.color) { seq.page = .drums }
                        .spot("seq.page.drums").help("The drums alone, every drum a row. The pads go to the drums too.")
                    ForEach(app.instruments) { instrument in
                        pageKey(instrument.name, on: seq.page == .instrument(instrument.index), tint: instrument.tint) { seq.page = .instrument(instrument.index) }
                            .spot("seq.page.inst\(instrument.index)")
                            .help("\(instrument.name) alone, \(instrument.kit != nil ? "a row for each drum" : "in a piano roll"). The pads go to \(instrument.name) too.")
                    }
                }
            }
            .spot("seq.pages")
        }
    }

    private func pageKey(_ text: String, on: Bool, tint: Color, _ action: @escaping () -> Void) -> some View {
        Chip(text: text, on: on, tint: tint, action: action).fixedSize()
    }

    private var recordText: String {
        let seq = app.seq
        if let input = app.pads.inputInHand, input.loop.phase != .idle { return LoopChannel.keyText(input.loop, has: input.hasLoop) }
        if seq.recordAt != nil { return "● IN \(seq.recordCount)" }
        guard seq.recording else { return "○ REC" }
        return seq.recordCount > 0 ? "● REC \(seq.recordCount)" : "● REC"
    }

    /// Where a recording goes right now: the track the pads are playing.
    private var recordTarget: String {
        let pads = app.pads
        let name = app.instrument(pads.noteTarget)?.name ?? "SYNTH"
        if let input = pads.inputInHand { return " → " + input.name }
        switch pads.mode {
        case .drum, .steps, .cue: return " → DRUMS"
        case .split: return " → DRUMS + " + name
        case .notes: return " → " + name
        default: return ""
        }
    }

    /// A track's four patterns: the one on screen is lit, ▶ marks the one sounding, … the one waiting.
    static func patternKeys(_ seq: Sequencer, _ track: Sequencer.Track, width: CGFloat = 32) -> some View {
        let _ = seq.laneVersion
        let shown: Int, sounding: Int, waiting: Int?
        switch track {
        case .drums: shown = seq.edit; sounding = seq.playing; waiting = seq.queued
        case .lane(let i): shown = seq.pattern(ofLane: i); sounding = seq.playing(ofLane: i); waiting = seq.queued(ofLane: i)
        }
        let tint: Color
        switch track {
        case .drums: tint = Zone.pads.color
        case .lane(let i): tint = (i < seq.laneInstruments.count ? AppModel.shared.instrument(seq.laneInstruments[i])?.tint : nil) ?? Zone.synth.color
        }
        return HStack(spacing: 3) {
            ForEach(0..<DrumMachine.patternCount, id: \.self) { p in
                let name = Sequencer.patternNames[p]
                Chip(text: sounding == p && seq.running && waiting == nil ? "▶ " + name : (waiting == p ? "… " + name : name),
                     on: shown == p, tint: waiting == p ? .yellow : tint) { seq.select(p, track: track) }
                    .frame(width: width)
                    .help("Pattern \(name) of this track: pressed while playing, it takes over at the end of the track's playing pattern; the other tracks stay where they are")
            }
        }
    }

    /// The track's own row: its switch, its pattern, its length, and what only this kind of track has.
    private var trackRow: some View {
        let seq = app.seq
        let _ = seq.laneVersion
        let _ = app.pads.gridVersion
        let drums = seq.page == .drums
        let track: Sequencer.Track = drums ? .drums : .lane(seq.lane)
        let on = drums ? seq.drumsOn : (seq.lane < seq.laneOn.count ? seq.laneOn[seq.lane] : true)
        let length = drums ? seq.steps(seq.edit) / 16 : (seq.lane < seq.laneBars.count ? seq.laneBars[seq.lane] : 1)
        return HStack(spacing: 5) {
            Chip(text: on ? "▶ ON" : "■ OFF", on: on, tint: drums || seq.pageKit != nil ? Zone.pads.color : Zone.synth.color) {
                if drums { seq.setDrumsOn(!on) } else { seq.setLaneOn(seq.lane, !on) }
            }
            .frame(width: 50).spot("seq.track.on")
            .help("This track's own switch: off, it keeps its pattern and stays silent while the others go on")
            Text("PATTERN").font(Theme.label(8.5)).foregroundStyle(Theme.faint).fixedSize().padding(.leading, 4)
            SequencerView.patternKeys(seq, track).spot("seq.patterns")
            Text("BARS").font(Theme.label(8.5)).foregroundStyle(Theme.faint).fixedSize().padding(.leading, 4)
            ForEach([1, 2, 4], id: \.self) { n in
                Chip(text: "\(n)", on: length == n) { if drums { seq.setDrumBars(n) } else { seq.setLaneBars(n) } }.frame(width: 22)
                    .help("Make this track \(n) bars long in this pattern; the other tracks keep their own length")
            }
            Rectangle().fill(Theme.stroke).frame(width: 1, height: 16).padding(.horizontal, 3)
            if drums {
                // Whole grooves for the drums, the same menu as on the pads.
                GrooveMenu().frame(maxWidth: 260)
                LiveDrumsKeepKey()
                Chip(text: "ALL PADS", on: seq.allPads) { seq.allPads.toggle() }.fixedSize()
                    .help("Off: the eight most used drums and any that have hits. On: all sixteen pads.")
            } else if let kit = seq.pageKit {
                KitGrooveMenu(kit: kit, small: true).fixedSize()
            } else {
                Text("NOTE").font(Theme.label(8.5)).foregroundStyle(Theme.faint).fixedSize()
                ForEach([(1, "1/16"), (2, "1/8"), (4, "1/4"), (8, "1/2")], id: \.0) { length, name in
                    Chip(text: name, on: seq.noteLength == length, tint: Zone.synth.color) { seq.noteLength = length }.frame(width: 32)
                        .help("The length of a note you put; you can also lengthen a note by dragging to the right")
                }
                Text("OCTAVE").font(Theme.label(8.5)).foregroundStyle(Theme.faint).fixedSize().padding(.leading, 4)
                Chip(text: "−") { seq.base = max(12, seq.base - 12) }.frame(width: 22).help("Move the note grid down an octave")
                Chip(text: "+") { seq.base = min(96, seq.base + 12) }.frame(width: 22).help("Move the note grid up an octave")
                if case .instrument(let index) = seq.page {
                    LiveCaptureKey(index: index)
                }
            }
            Spacer(minLength: 0)
        }
    }

    /// ALL's own row: every track to one pattern at once, like a scene, and what applies to all of them.
    private var sceneRow: some View {
        let seq = app.seq
        let _ = seq.laneVersion
        let lanes = seq.laneInstruments.indices
        return HStack(spacing: 5) {
            Text("EVERY TRACK").font(Theme.label(8.5)).foregroundStyle(Theme.faint).fixedSize().padding(.leading, 4)
            HStack(spacing: 3) {
                ForEach(0..<DrumMachine.patternCount, id: \.self) { p in
                    let name = Sequencer.patternNames[p]
                    let all = seq.edit == p && lanes.allSatisfy { seq.pattern(ofLane: $0) == p }
                    let waiting = seq.queued == p || lanes.contains { seq.queued(ofLane: $0) == p }
                    Chip(text: waiting ? "… " + name : name, on: all, tint: waiting ? .yellow : .white) { seq.select(p) }
                        .frame(width: 38)
                        .help("Every track to pattern \(name) at once, like a scene. While playing they all change together at the end of the longest pattern.")
                }
            }
            .spot("seq.scenes")
            Spacer(minLength: 4)
            Menu {
                ForEach(0..<DrumMachine.patternCount, id: \.self) { p in
                    Button("Copy every track to pattern \(Sequencer.patternNames[p])") { seq.copy(to: p) }
                }
            } label: { MenuChip(text: "COPY") }
                .menuStyle(.button).buttonStyle(.plain).walkable().menuIndicator(.hidden).fixedSize()
                .help("Copy every track's pattern (each the one it is on) to another letter")
            Chip(text: "UNDO") { seq.undo() }.fixedSize().opacity(seq.canUndo ? 1 : 0.4).help("Undo the last change or the last recording pass")
            Menu {
                Button("The drums") { seq.clearDrums() }
                Button("Every instrument's notes") { seq.clearNotes() }
                Divider()
                Button("Every track") { seq.clear() }
            } label: { MenuChip(text: "CLEAR") }
                .menuStyle(.button).buttonStyle(.plain).walkable().menuIndicator(.hidden).fixedSize().spot("seq.clearAll")
                .help("Empty the drums, every instrument, or all of it, each in the pattern it is on (UNDO brings it back)")
        }
    }

    /// The editing row of a page: draw or select, and what can be done with what is picked, or to the track.
    private var tools: some View {
        let seq = app.seq
        let drums = seq.page == .drums
        let name = app.instrument(seq.laneInstruments[min(seq.lane, seq.laneInstruments.count - 1)])?.name ?? "SYNTH"
        return HStack(spacing: 5) {
            Segments(options: ["DRAW", "SELECT"], selected: seq.tool == .draw ? 0 : 1, tint: .yellow) { seq.tool = $0 == 0 ? .draw : .select; if $0 == 0 { seq.clearSelection() } }
                .frame(width: 104)
                .help("DRAW: click to put, click to remove; move a note by its body, lengthen it by its right end. SELECT: drag a frame around things or click them one by one (Shift adds), then move, duplicate or delete them together.")
            Spacer(minLength: 4)
            if seq.hasSelection {
                // What can be done with what is picked. The same from the keyboard: arrows, Delete, ⌘C ⌘V ⌘D.
                Text("\(seq.selectionCount) selected").font(Theme.label(9)).foregroundStyle(.yellow).fixedSize()
                Chip(text: "◀") { seq.pushUndo(); seq.moveSelection(steps: -1) }.frame(width: 22).help("Move the selection one step back (← key; a beat with Shift)")
                Chip(text: "▶") { seq.pushUndo(); seq.moveSelection(steps: 1) }.frame(width: 22).help("Move the selection one step forward (→ key)")
                if !drums {
                    Chip(text: "▲") { seq.pushUndo(); seq.moveSelection(steps: 0, semitones: 1) }.frame(width: 22).help("Raise the selected notes a semitone (↑ key; an octave with Shift)")
                    Chip(text: "▼") { seq.pushUndo(); seq.moveSelection(steps: 0, semitones: -1) }.frame(width: 22).help("Lower the selected notes a semitone (↓ key)")
                    Chip(text: "SHORTER") { seq.stretchSelection(-1) }.fixedSize().help("Shorten the selected notes by a step")
                    Chip(text: "LONGER") { seq.stretchSelection(1) }.fixedSize().help("Lengthen the selected notes by a step")
                }
                Chip(text: "SOFTER") { seq.nudgeVelocity(-0.12) }.fixedSize().help("Make what is selected softer")
                Chip(text: "HARDER") { seq.nudgeVelocity(0.12) }.fixedSize().help("Make what is selected harder; a harder note is drawn fuller")
                Chip(text: "DUPLICATE", tint: .yellow) { seq.duplicateSelection() }.fixedSize().help("Put the selection once more right after itself (⌘D). ⌘C copies, ⌘V pastes at the step you last clicked.")
                Chip(text: "DELETE", tint: .red) { seq.deleteSelection() }.fixedSize().help("Delete what is selected (Delete key)")
                Rectangle().fill(Theme.stroke).frame(width: 1, height: 16)
            }
            Menu {
                ForEach([(2, "1/8"), (4, "1/4"), (8, "1/2")], id: \.0) { grid, name in
                    Button("To the nearest \(name)") { seq.quantize(to: grid) }
                }
            } label: { MenuChip(text: "QUANTIZE") }
                .menuStyle(.button).buttonStyle(.plain).walkable().menuIndicator(.hidden).fixedSize().spot("seq.quantize")
                .help(drums ? "Pull the selected hits onto a coarser grid" : "Pull starts onto a coarser grid. With notes selected, only those; with nothing selected, every note of this instrument.")
            if !drums {
                Chip(text: "ACROSS LANES", on: seq.allLanes, tint: .yellow) { seq.allLanes.toggle() }.fixedSize()
                    .help("On: the other instruments' notes are drawn pale behind this one, and a selection frame and ⌘A take them too, so the parts of several instruments move, stretch and go together")
            }
            Menu {
                let track: Sequencer.Track = drums ? .drums : .lane(seq.lane)
                let shown = drums ? seq.edit : seq.noteEdit
                ForEach(0..<DrumMachine.patternCount, id: \.self) { p in
                    if p != shown { Button("Copy to this track's pattern \(Sequencer.patternNames[p])") { seq.copy(to: p, track: track) } }
                }
                if !drums, seq.laneInstruments.count > 1 {
                    Section("Copy these notes to") {
                        ForEach(seq.laneInstruments.indices, id: \.self) { i in
                            if i != seq.lane { Button(app.instrument(seq.laneInstruments[i])?.name ?? "SYNTH") { seq.copyLane(to: i) } }
                        }
                    }
                }
            } label: { MenuChip(text: "COPY") }
                .menuStyle(.button).buttonStyle(.plain).walkable().menuIndicator(.hidden).fixedSize().spot("seq.copy")
                .help(drums ? "Copy the drums' pattern to another letter" : "Copy this pattern to another letter, or the same notes to another instrument")
            Chip(text: "UNDO") { seq.undo() }.fixedSize().opacity(seq.canUndo ? 1 : 0.4).help("Undo the last change or the last recording pass")
            Menu {
                if drums { Button("The drums") { seq.clearDrums() } } else { Button(name + "'s notes") { seq.clearLane() } }
                Divider()
                Button("Every track") { seq.clear() }
            } label: { MenuChip(text: "CLEAR") }
                .menuStyle(.button).buttonStyle(.plain).walkable().menuIndicator(.hidden).fixedSize().spot("seq.clear")
                .help("Empty this track's pattern, or every track (UNDO brings it back)")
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
            if seq.pageKit != nil, let index = seq.noteIndex(note: note, step: step), let n = Optional(seq.notes[seq.noteEdit][index]) {
                // A strike has no length to stretch: it is carried, or taken away by a plain click.
                gesture = .carry(index: index, grabStep: step - n.step, grabNote: note, moved: false)
            } else if let index = seq.noteIndex(note: note, step: step) {
                // By its right end a note is stretched; by its body it is carried.
                let n = seq.notes[seq.noteEdit][index]
                let end = SeqLayout.labelW + CGFloat(n.step + n.length) * layout.cellW
                if p.x > end - min(8, max(4, layout.cellW * 0.45)) {
                    gesture = .note(index: index, fresh: false, moved: false)
                } else {
                    gesture = .carry(index: index, grabStep: step - n.step, grabNote: note, moved: false)
                }
            } else {
                seq.pushUndo()
                let index = seq.addNote(note: note, step: step, length: seq.pageKit != nil ? 1 : seq.noteLength)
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
                let n = seq.notes[seq.noteEdit][index]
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
            guard index < seq.notes[seq.noteEdit].count else { return }
            let note = seq.notes[seq.noteEdit][index]
            let length = max(1, layout.noteStep(at: p.x) - note.step + 1)
            if length != note.length {
                if !fresh && !moved { seq.pushUndo() }
                seq.setLength(index, length)
                seq.noteLength = min(16, length)
                gesture = .note(index: index, fresh: fresh, moved: true)
            }
        case .carry(let index, let grabStep, let grabNote, let moved):
            guard index < seq.notes[seq.noteEdit].count else { return }
            let n = seq.notes[seq.noteEdit][index]
            let toStep = layout.noteStep(at: p.x) - grabStep
            var toNote = n.note
            if case .key(let note, _) = layout.place(p) { toNote = n.note + (note - grabNote) }
            if toStep != n.step || toNote != n.note {
                if !moved { seq.pushUndo() }
                let now = seq.moveNote(index, toStep: toStep, note: toNote)
                if toNote != n.note, !seq.running { seq.audition(note: seq.notes[seq.noteEdit][now].note) }
                gesture = .carry(index: now, grabStep: grabStep, grabNote: grabNote + (seq.notes[seq.noteEdit][now].note - n.note), moved: true)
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
            for n in seq.notes[seq.noteEdit] { if let r = layout.noteRect(n), r.intersects(rect) { notes.insert(Sequencer.key(n.note, n.step)) } }
            var others: Set<Int> = []
            if seq.allLanes {
                for o in seq.otherNotes() { if let r = layout.noteRect(o.note), r.intersects(rect) { others.insert(Sequencer.key(lane: o.lane, o.note.note, o.note.step)) } }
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
                    if let kit = seq.pageKit {
                        let pad = DrumMachine.pad(ofNote: note)
                        ctx.fill(Path(CGRect(x: left, y: y, width: gridW, height: rowH - 1)), with: .color(.white.opacity(i % 2 == 0 ? 0.055 : 0.035)))
                        ctx.draw(Text(kit.name(pad)).font(Theme.label(min(9, rowH * 0.62))).foregroundStyle(SequencerCanvas.families[DrumKit.family(pad)].opacity(0.95)),
                                 at: CGPoint(x: left - 6, y: y + rowH / 2), anchor: .trailing)
                        continue
                    }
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

                // Bar, beat and step lines, and the ruler. Below the last row the page is left empty.
                let bottom = min(size.height, l.bottom)
                for s in 0...l.steps {
                    let x = left + CGFloat(s) * cellW
                    let strength: Double = s % 16 == 0 ? 0.55 : (s % 4 == 0 ? 0.22 : 0.07)
                    var line = Path()
                    line.move(to: CGPoint(x: x, y: s % 16 == 0 ? 0 : l.drumsTop))
                    line.addLine(to: CGPoint(x: x, y: bottom))
                    ctx.stroke(line, with: .color(.white.opacity(strength)), lineWidth: s % 16 == 0 ? 1.2 : 1)
                    if s < l.steps, s % 4 == 0 {
                        let label = s % 16 == 0 ? "\(s / 16 + 1)" : "\(s / 16 + 1).\(s % 16 / 4 + 1)"
                        ctx.draw(Text(label).font(Theme.label(s % 16 == 0 ? 9.5 : 8)).foregroundStyle(s % 16 == 0 ? Theme.text : Theme.faint),
                                 at: CGPoint(x: x + 4, y: SeqLayout.rulerH / 2), anchor: .leading)
                    }
                }

                // Hits; the ones the pads are holding right now are drawn as outlines, with a word on the ruler.
                if !l.pads.isEmpty, !seq.liveDrums.isEmpty {
                    for (row, pad) in l.pads.enumerated() {
                        for step in seq.liveDrums[pad] ?? [] where step < l.drumSteps {
                            let r = l.drumRect(row: row, step: step).insetBy(dx: 2, dy: 2)
                            ctx.stroke(Path(roundedRect: r, cornerRadius: 2.5), with: .color(.white.opacity(0.85)), lineWidth: 1.5)
                        }
                    }
                    ctx.draw(Text("LIVE · the drums the pads hold · ⤓ KEEP writes them in; turning the pads off clears them").font(Theme.label(8.5)).foregroundStyle(Color.white.opacity(0.85)),
                             at: CGPoint(x: size.width - 6, y: SeqLayout.rulerH / 2), anchor: .trailing)
                }
                for (row, pad) in l.pads.enumerated() {
                    let color = SequencerCanvas.families[DrumKit.family(pad)]
                    for step in 0..<l.drumSteps {
                        let v = seq.drum(pad, step)
                        guard v > 0 else { continue }
                        let r = l.drumRect(row: row, step: step).insetBy(dx: 1.5, dy: 1.5)
                        ctx.fill(Path(roundedRect: r, cornerRadius: 2.5), with: .color(color.opacity(v > 110 ? 1 : 0.72)))
                        if seq.isSelected(hit: pad, step) { ctx.stroke(Path(roundedRect: r.insetBy(dx: -1, dy: -1), cornerRadius: 3), with: .color(.white), lineWidth: 1.5) }
                    }
                }
                if l.rollRows > 0 {
                    // With ACROSS LANES, what the other instruments play, pale, behind this one.
                    if seq.allLanes {
                        for o in seq.otherNotes() where o.note.step < l.steps {
                            guard let r = l.noteRect(o.note) else { continue }
                            let box = r.insetBy(dx: 1, dy: 2.5)
                            ctx.fill(Path(roundedRect: box, cornerRadius: 2), with: .color(Color.white.opacity(0.28)))
                            if seq.isSelected(lane: o.lane, o.note) { ctx.stroke(Path(roundedRect: box.insetBy(dx: -1, dy: -1), cornerRadius: 3), with: .color(.white), lineWidth: 1.5) }
                        }
                    }
                    let notes = seq.notes[seq.noteEdit]
                    // Played from outside the sequencer: what was heard, pale, so it can be seen before TO SEQ writes it in.
                    if case .instrument(let index) = seq.page, seq.soundsFromElsewhere(index) {
                        for n in seq.heardNotes(index, length: l.steps) {
                            guard let r = l.noteRect(n) else { continue }
                            ctx.fill(Path(roundedRect: r.insetBy(dx: 1, dy: 2), cornerRadius: 2), with: .color(.white.opacity(0.3)))
                        }
                        ctx.draw(Text("LIVE · " + SeqAllView.source(AppModel.shared, index) + ": not in the sequencer yet. ⤓ TO SEQ writes it in.")
                            .font(Theme.label(9)).foregroundStyle(Color.white.opacity(0.85)), at: CGPoint(x: left + 6, y: l.rollTop + 8), anchor: .leading)
                    }
                    if notes.contains(where: \.live) {
                        ctx.draw(Text("LIVE · what the pads hold · ⤓ KEEP writes it in; turning the pad off clears it").font(Theme.label(8.5)).foregroundStyle(Color.white.opacity(0.85)),
                                 at: CGPoint(x: size.width - 6, y: SeqLayout.rulerH / 2), anchor: .trailing)
                    }
                    for n in notes where n.live {
                        guard let r = l.noteRect(n) else { continue }
                        ctx.stroke(Path(roundedRect: r.insetBy(dx: 1.5, dy: 2), cornerRadius: 2.5), with: .color(.white.opacity(0.9)), lineWidth: 1.5)
                    }
                    for n in notes where !n.live {
                        guard let r = l.noteRect(n) else { continue }
                        let box = r.insetBy(dx: 1, dy: 1.5)
                        // A harder note is drawn fuller. A drum wears the colour of its family.
                        let ink = seq.pageKit != nil ? SequencerCanvas.families[DrumKit.family(DrumMachine.pad(ofNote: n.note))] : synth
                        ctx.fill(Path(roundedRect: box, cornerRadius: 2.5), with: .color(ink.opacity(0.4 + 0.55 * Double(n.vel))))
                        ctx.fill(Path(CGRect(x: box.minX, y: box.minY, width: 2.5, height: box.height)), with: .color(.white.opacity(0.9)))
                        // The right end is the handle that stretches the note.
                        if box.width > 10 { ctx.fill(Path(CGRect(x: box.maxX - 2.5, y: box.minY + 2, width: 1.5, height: box.height - 4)), with: .color(.black.opacity(0.35))) }
                        if seq.isSelected(n) { ctx.stroke(Path(roundedRect: box.insetBy(dx: -1, dy: -1), cornerRadius: 3), with: .color(.white), lineWidth: 1.5) }
                    }
                    // Notes above or below what the roll shows: a mark at the edge, so nothing plays unseen.
                    let above = notes.filter { $0.note >= l.base + l.rollRows }, below = notes.filter { $0.note < l.base }
                    for n in above { ctx.fill(Path(CGRect(x: left + CGFloat(n.step) * cellW + 1, y: l.rollTop, width: max(2, cellW - 2), height: 2)), with: .color(synth)) }
                    for n in below { ctx.fill(Path(CGRect(x: left + CGFloat(n.step) * cellW + 1, y: bottom - 2, width: max(2, cellW - 2), height: 2)), with: .color(synth)) }
                }

                if let band = seq.marquee {
                    ctx.fill(Path(band), with: .color(.yellow.opacity(0.12)))
                    ctx.stroke(Path(band), with: .color(.yellow.opacity(0.9)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }

                // The playhead, only over the pattern that is sounding.
                let track = seq.pageTrack ?? .drums
                if let p = seq.playhead(track) {
                    let x = left + CGFloat(p) * cellW
                    ctx.fill(Path(CGRect(x: left + CGFloat(Int(p)) * cellW, y: l.drumsTop, width: cellW, height: bottom - l.drumsTop)), with: .color(.white.opacity(0.08)))
                    var line = Path()
                    line.move(to: CGPoint(x: x, y: 0))
                    line.addLine(to: CGPoint(x: x, y: bottom))
                    ctx.stroke(line, with: .color(.white.opacity(0.9)), lineWidth: 1.5)
                } else if seq.running {
                    let sounding: Int
                    if case .lane(let i) = track { sounding = seq.playing(ofLane: i) } else { sounding = seq.playing }
                    ctx.draw(Text("This track is playing pattern \(Sequencer.patternNames[sounding]); press its letter to play this one")
                        .font(Theme.label(9)).foregroundStyle(Theme.faint), at: CGPoint(x: size.width - 6, y: SeqLayout.rulerH / 2), anchor: .trailing)
                }
            }
        }
    }
}


/// TO SEQ on an instrument's page: shown while the instrument plays from outside the sequencer (notes
/// held on the pads, the arpeggiator, a file); it writes what was heard into the pattern on screen.
struct LiveCaptureKey: View {
    @Environment(AppModel.self) private var app
    let index: Int

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            if app.seq.showsLive(index) {
                Chip(text: "⤓ KEEP", tint: .yellow) { app.seq.keepLive(index) }.fixedSize()
                    .help("Write what the pads are holding on this instrument into this pattern: the pads let go of it and the sequencer plays it from here. Without KEEP, turning the pad off silences it and clears it from here.")
            } else if app.seq.soundsFromElsewhere(index) {
                Chip(text: "⤓ TO SEQ", tint: Zone.synth.color) { app.seq.writeHeard(index) }.fixedSize()
                    .help("This instrument is playing from outside the sequencer (" + SeqAllView.source(app, index) + "). Write what it played in the last pattern's length into this pattern, so the sequencer plays it. UNDO takes it back.")
            }
        }
        .fixedSize()
    }
}

/// KEEP on the DRUMS page: shown while the pads hold latched drums, which the page draws as outlines.
struct LiveDrumsKeepKey: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            if !app.seq.liveDrums.isEmpty {
                Chip(text: "⤓ KEEP", tint: .yellow) { app.seq.keepLiveDrums() }.fixedSize()
                    .help("Write the drums the pads are holding into this pattern: the pads let go of them and the sequencer plays them. Without KEEP, turning the pads off silences them and clears them from here.")
            }
        }
        .fixedSize()
    }
}

/// ALL: every track at once, a row each. On the left what can be set on the track (its switch, its
/// pattern, its length; an input's loop keys); on the right what it plays, all on one ruler, the
/// shorter ones repeating faintly the way they sound. A click on a row opens that track's page.
struct SeqAllView: View {
    @Environment(AppModel.self) private var app

    /// The width of the TO SEQ key drawn at the right end of a row that plays from outside the sequencer.
    static let captureW: CGFloat = 92

    /// Where an instrument's sound comes from when it is not the sequencer, in a few words.
    static func source(_ app: AppModel, _ index: Int) -> String {
        var from: [String] = []
        if app.pads.latched(instrument: index) { from.append("held on the pads") }
        if app.instrument(index)?.synth.arp.isOn == true { from.append("arpeggiator") }
        if from.isEmpty { from.append(app.engine.running ? "a code file or the keyboard" : "the keyboard or the pads") }
        return from.joined(separator: " · ")
    }

    enum Row: Hashable { case drums, instrument(Int), input(Int) }
    static let controlsW: CGFloat = 292
    static let spacing: CGFloat = 4

    static func rows(_ app: AppModel) -> [Row] {
        [.drums] + app.instruments.map { .instrument($0.index) } + app.inputs.map { .input($0.index) }
    }
    static func rowHeight(_ height: CGFloat, _ count: Int) -> CGFloat {
        min(46, max(18, (height - CGFloat(max(0, count - 1)) * spacing) / CGFloat(max(1, count))))
    }

    var body: some View {
        let seq = app.seq
        let _ = seq.laneVersion
        let _ = app.pads.gridVersion
        let rows = SeqAllView.rows(app)
        GeometryReader { geo in
            let h = SeqAllView.rowHeight(geo.size.height, rows.count)
            HStack(alignment: .top, spacing: 6) {
                VStack(spacing: SeqAllView.spacing) {
                    // The keys keep their usual height in the middle of a taller row.
                    ForEach(rows, id: \.self) { row in controls(row).frame(height: min(22, h)).frame(height: h) }
                }
                .frame(width: SeqAllView.controlsW, alignment: .topLeading)
                Island(touch: Touch(down: { p, _, _ in open(at: p, rowH: h, rows: rows) }, move: { _ in }, up: { _ in }), inside: true) {
                    SeqAllCanvas(app: app, rowH: h)
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { seq.allFrame = $0 }
                .onGeometryChange(for: CGSize.self) { $0.size } action: { seq.allSize = $0 }
                .spot("seq.all")
            }
        }
    }

    /// A press on a row of the drawing opens that track's page; on the TO SEQ key of a row that plays
    /// from outside the sequencer, it writes what was heard into that track instead.
    private func open(at window: CGPoint, rowH: CGFloat, rows: [Row]) {
        let seq = app.seq, frame = seq.allFrame
        guard frame.height > 0 else { return }
        let size = seq.allSize.height > 1 ? seq.allSize : frame.size
        let y = (window.y - frame.minY) / (frame.height / size.height)
        let x = (window.x - frame.minX) / (frame.width / size.width)
        let r = Int(y / (rowH + SeqAllView.spacing))
        guard r >= 0, r < rows.count else { return }
        if x > size.width - SeqAllView.captureW {
            switch rows[r] {
            case .instrument(let i) where seq.showsLive(i): seq.keepLive(i); return
            case .instrument(let i) where seq.soundsFromElsewhere(i): seq.writeHeard(i); return
            case .drums where !seq.liveDrums.isEmpty: seq.keepLiveDrums(); return
            default: break
            }
        }
        switch rows[r] {
        case .drums: seq.page = .drums
        case .instrument(let i): seq.page = .instrument(i)
        case .input: break
        }
    }

    private func nameKey(_ text: String, tint: Color, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text).font(Theme.label(9.5)).lineLimit(1).minimumScaleFactor(0.55).foregroundStyle(tint)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).padding(.leading, 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).walkable().frame(width: 64)
        .help("Open this track's page")
    }

    @ViewBuilder private func controls(_ row: Row) -> some View {
        let seq = app.seq
        switch row {
        case .drums:
            HStack(spacing: 3) {
                nameKey("DRUMS", tint: Zone.pads.color) { seq.page = .drums }
                Chip(text: seq.drumsOn ? "▶" : "■", on: seq.drumsOn, tint: Zone.pads.color) { seq.setDrumsOn(!seq.drumsOn) }.frame(width: 22)
                    .help("The drums' own switch")
                SequencerView.patternKeys(seq, .drums, width: 26)
                ForEach([1, 2, 4], id: \.self) { n in
                    Chip(text: "\(n)", on: seq.steps(seq.edit) == n * 16) { seq.setDrumBars(n) }.frame(width: 20)
                        .help("Make the drums \(n) bars long in this pattern")
                }
            }
            .spot("seq.row.drums")
        case .instrument(let index):
            let name = app.instrument(index)?.name ?? "SYNTH", tint = app.instrument(index)?.tint ?? Zone.synth.color
            if let lane = seq.lane(for: index) {
                let on = lane < seq.laneOn.count ? seq.laneOn[lane] : true
                HStack(spacing: 3) {
                    nameKey(name, tint: tint) { seq.page = .instrument(index) }
                    Chip(text: on ? "▶" : "■", on: on, tint: tint) { seq.setLaneOn(lane, !on) }.frame(width: 22)
                        .help("\(name)'s own switch")
                    SequencerView.patternKeys(seq, .lane(lane), width: 26)
                    ForEach([1, 2, 4], id: \.self) { n in
                        Chip(text: "\(n)", on: lane < seq.laneBars.count && seq.laneBars[lane] == n) { seq.setLaneBars(n, lane: lane) }.frame(width: 20)
                            .help("Make \(name) \(n) bars long in this pattern")
                    }
                }
            } else {
                HStack(spacing: 3) {
                    nameKey(name, tint: tint) { seq.page = .instrument(index) }
                    Text("no notes yet: open its page").font(Theme.label(8.5)).foregroundStyle(Theme.faint).lineLimit(1)
                    Spacer(minLength: 0)
                }
            }
        case .input(let index):
            if let input = app.inputs.first(where: { $0.index == index }) {
                LoopChannel(input: input).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// What every track plays, a row each on one ruler of bars, with the playhead over the rows that are
/// sounding the pattern they show.
struct SeqAllCanvas: View {
    let app: AppModel
    let rowH: CGFloat

    /// A key drawn at the right end of a row; a press there is taken by `SeqAllView.open`.
    static func key(_ ctx: inout GraphicsContext, _ text: String, _ tint: Color, size: CGSize, y: CGFloat, rowH: CGFloat) {
        let key = CGRect(x: size.width - SeqAllView.captureW + 4, y: y + rowH / 2 - 10, width: SeqAllView.captureW - 8, height: 20)
        ctx.fill(Path(roundedRect: key, cornerRadius: 5), with: .color(tint))
        ctx.draw(Text(text).font(Theme.label(9.5)).foregroundStyle(.black), at: CGPoint(x: key.midX, y: key.midY), anchor: .center)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
            Canvas { ctx, size in
                _ = timeline.date
                let seq = app.seq
                let rows = SeqAllView.rows(app)
                let slot = seq.playing
                // The ruler is as long as the longest pattern on screen; the shorter ones come round again.
                var longest = seq.steps(seq.edit)
                for i in seq.laneInstruments.indices { longest = max(longest, seq.steps(lane: i, seq.pattern(ofLane: i))) }
                for input in app.inputs where input.loop.has[slot] { longest = max(longest, input.loop.bars[slot] * DrumMachine.stepCount) }
                longest = min(DrumMachine.maxSteps, max(16, longest))
                let cell = size.width / CGFloat(longest)
                let t = app.mixer.transport * 4
                let head = CGFloat(t.truncatingRemainder(dividingBy: Double(longest))) * cell
                for (r, row) in rows.enumerated() {
                    let y = CGFloat(r) * (rowH + SeqAllView.spacing)
                    let box = CGRect(x: 0, y: y, width: size.width, height: rowH)
                    ctx.fill(Path(roundedRect: box, cornerRadius: 4), with: .color(.white.opacity(0.045)))
                    for s in stride(from: 0, through: longest, by: 4) {
                        let x = CGFloat(s) * cell
                        ctx.fill(Path(CGRect(x: x, y: y, width: 1, height: rowH)), with: .color(.white.opacity(s % 16 == 0 ? 0.3 : 0.08)))
                    }
                    var sounding = false
                    switch row {
                    case .drums:
                        let length = seq.steps(seq.edit)
                        let pads = SequencerView.lanes(seq).filter { pad in (0..<length).contains { seq.drum(pad, $0) > 0 } }
                        let sub = rowH / CGFloat(max(4, pads.count))
                        for turn in 0..<max(1, longest / length) {
                            for (k, pad) in pads.enumerated() {
                                let color = Theme.families[DrumKit.family(pad)]
                                for step in 0..<length where seq.drum(pad, step) > 0 {
                                    let r = CGRect(x: CGFloat(turn * length + step) * cell + 0.5, y: y + CGFloat(k) * sub + 0.5, width: max(1.5, cell - 1), height: max(1, sub - 1))
                                    ctx.fill(Path(r), with: .color(color.opacity(turn == 0 ? 0.95 : 0.35)))
                                }
                            }
                        }
                        // What the pads hold on the drums, outlined over their row.
                        if !seq.liveDrums.isEmpty {
                            let held = seq.liveDrums.keys.sorted(by: >)
                            let liveSub = rowH / CGFloat(max(4, pads.count + held.filter { !pads.contains($0) }.count))
                            for (k, pad) in held.enumerated() {
                                let rowIndex = pads.firstIndex(of: pad) ?? (pads.count + k)
                                for step in seq.liveDrums[pad] ?? [] {
                                    let r = CGRect(x: CGFloat(step) * cell + 0.5, y: y + CGFloat(rowIndex) * liveSub + 0.5, width: max(1.5, cell - 1), height: max(1, liveSub - 1))
                                    ctx.stroke(Path(r), with: .color(.white.opacity(0.85)), lineWidth: 1)
                                }
                            }
                            ctx.draw(Text("LIVE · held on the pads").font(Theme.label(8.5)).foregroundStyle(Color.white.opacity(0.85)), at: CGPoint(x: size.width - SeqAllView.captureW - 4, y: y + 8), anchor: .trailing)
                            SeqAllCanvas.key(&ctx, "⤓ KEEP", .yellow, size: size, y: y, rowH: rowH)
                        }
                        if !seq.drumsOn { ctx.fill(Path(roundedRect: box, cornerRadius: 4), with: .color(.black.opacity(0.45))) }
                        sounding = seq.playhead(.drums) != nil
                    case .instrument(let index):
                        // Played from outside the sequencer (notes held on the pads, the arpeggiator, a
                        // file): what was heard is drawn pale over the row, with the key that writes it in.
                        if seq.soundsFromElsewhere(index) {
                            let length = seq.lane(for: index).map { seq.steps(lane: $0, seq.pattern(ofLane: $0)) } ?? 16
                            let live = seq.heardNotes(index, length: length)
                            if let lo = live.map(\.note).min(), let hi = live.map(\.note).max() {
                                let span = max(12, hi - lo + 1), bottomNote = lo - (span - (hi - lo + 1)) / 2
                                let unit = (rowH - 4) / CGFloat(span)
                                for turn in 0..<max(1, longest / length) {
                                    for n in live {
                                        let r = CGRect(x: CGFloat(turn * length + n.step) * cell + 0.5, y: y + 2 + CGFloat(bottomNote + span - 1 - n.note) * unit,
                                                       width: max(2, CGFloat(n.length) * cell - 1), height: max(1.5, unit))
                                        ctx.fill(Path(roundedRect: r, cornerRadius: 1), with: .color(.white.opacity(turn == 0 ? 0.55 : 0.25)))
                                    }
                                }
                            }
                            ctx.draw(Text("LIVE · " + SeqAllView.source(app, index) + " · not in the sequencer").font(Theme.label(8.5)).foregroundStyle(Color.white.opacity(0.85)),
                                     at: CGPoint(x: 8, y: y + 8), anchor: .leading)
                            SeqAllCanvas.key(&ctx, "⤓ TO SEQ", Zone.synth.color, size: size, y: y, rowH: rowH)
                            break
                        }
                        guard let lane = seq.lane(for: index) else { break }
                        let isKit = app.instrument(index)?.kit != nil
                        let notes = seq.notes(ofLane: lane), length = seq.steps(lane: lane, seq.pattern(ofLane: lane))
                        if let lo = notes.map(\.note).min(), let hi = notes.map(\.note).max() {
                            // The notes' own range fills the row, never less than an octave so a line of one note stays flat in the middle.
                            let span = max(12, hi - lo + 1), bottomNote = lo - (span - (hi - lo + 1)) / 2
                            let unit = (rowH - 4) / CGFloat(span)
                            for turn in 0..<max(1, longest / length) {
                                for n in notes {
                                    let r = CGRect(x: CGFloat(turn * length + n.step) * cell + 0.5, y: y + 2 + CGFloat(bottomNote + span - 1 - n.note) * unit,
                                                   width: max(2, CGFloat(n.length) * cell - 1), height: max(1.5, unit))
                                    if n.live { ctx.stroke(Path(roundedRect: r, cornerRadius: 1), with: .color(.white.opacity(turn == 0 ? 0.9 : 0.4)), lineWidth: 1) }
                                    else { ctx.fill(Path(roundedRect: r, cornerRadius: 1), with: .color((isKit ? Theme.families[DrumKit.family(DrumMachine.pad(ofNote: n.note))] : Zone.synth.color).opacity((turn == 0 ? 0.45 + 0.5 * Double(n.vel) : 0.3)))) }
                                }
                            }
                        }
                        if seq.showsLive(index) {
                            ctx.draw(Text("LIVE · held on the pads").font(Theme.label(8.5)).foregroundStyle(Color.white.opacity(0.85)), at: CGPoint(x: size.width - SeqAllView.captureW - 4, y: y + 8), anchor: .trailing)
                            SeqAllCanvas.key(&ctx, "⤓ KEEP", .yellow, size: size, y: y, rowH: rowH)
                        }
                        if lane < seq.laneOn.count, !seq.laneOn[lane] { ctx.fill(Path(roundedRect: box, cornerRadius: 4), with: .color(.black.opacity(0.45))) }
                        sounding = seq.playhead(.lane(lane)) != nil
                    case .input(let index):
                        guard let input = app.inputs.first(where: { $0.index == index }) else { break }
                        let loop = input.loop
                        if loop.has[slot] {
                            let length = loop.bars[slot] * DrumMachine.stepCount
                            for turn in 0..<max(1, longest / max(1, length)) {
                                let r = CGRect(x: CGFloat(turn * length) * cell + 1, y: y + rowH * 0.3, width: CGFloat(length) * cell - 2, height: rowH * 0.4)
                                ctx.fill(Path(roundedRect: r, cornerRadius: 3), with: .color(Zone.input.color.opacity(loop.playing[slot] ? (turn == 0 ? 0.7 : 0.35) : 0.15)))
                            }
                            sounding = seq.running && loop.playing[slot]
                        } else {
                            ctx.draw(Text("no loop in pattern \(Sequencer.patternNames[slot]) yet: the input's loop follows the drums' pattern").font(Theme.label(8.5)).foregroundStyle(Theme.faint),
                                     at: CGPoint(x: 8, y: y + rowH / 2), anchor: .leading)
                        }
                    }
                    if sounding {
                        ctx.fill(Path(CGRect(x: head - 0.75, y: y, width: 1.5, height: rowH)), with: .color(.white.opacity(0.9)))
                    }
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
