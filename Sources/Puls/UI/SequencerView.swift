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
    let steps: Int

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

    func place(_ p: CGPoint) -> Place {
        if p.y >= drumsTop, p.y < drumsTop + CGFloat(pads.count) * rowH {
            let pad = pads[min(pads.count - 1, Int((p.y - drumsTop) / rowH))]
            return p.x < SeqLayout.labelW ? .drumLabel(pad: pad) : .drum(pad: pad, step: step(at: p.x))
        }
        if p.y >= rollTop, p.y < rollTop + CGFloat(rollRows) * rowH {
            let note = base + rollRows - 1 - min(rollRows - 1, Int((p.y - rollTop) / rowH))
            return p.x < SeqLayout.labelW ? .keyLabel(note: note) : .key(note: note, step: step(at: p.x))
        }
        return .none
    }

    func drumRect(row: Int, step: Int) -> CGRect {
        CGRect(x: SeqLayout.labelW + CGFloat(step) * cellW, y: drumsTop + CGFloat(row) * rowH, width: cellW, height: rowH)
    }

    func noteRect(_ n: SeqNote) -> CGRect? {
        guard n.note >= base, n.note < base + rollRows else { return nil }
        return CGRect(x: SeqLayout.labelW + CGFloat(n.step) * cellW, y: rollTop + CGFloat(base + rollRows - 1 - n.note) * rowH,
                      width: CGFloat(min(n.length, steps - n.step)) * cellW, height: rowH)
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
        case note(index: Int, fresh: Bool, moved: Bool)
    }

    private static let noteNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    private static let families = [Color(hue: 0.02, saturation: 0.85, brightness: 1), Color(hue: 0.13, saturation: 0.85, brightness: 1),
                                   Color(hue: 0.33, saturation: 0.7, brightness: 0.95), Color(hue: 0.55, saturation: 0.75, brightness: 1)]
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
        return SeqLayout(size: size, pads: pads, rollRows: max(6, min(25, fit - pads.count)), base: seq.base, steps: seq.steps(seq.edit))
    }

    var body: some View {
        let seq = app.seq
        Panel("DİZİ", .pads, trailing: AnyView(Chip(text: "KAPAT") { seq.open = false }.fixedSize().help("Diziyi kapat, synth ve pad'lere dön"))) {
            VStack(spacing: 6) {
                header.boxed().frame(height: 24)
                Island(touch: Touch(down: { p, _, shift in press(p, accent: shift) }, move: { drag($0) }, up: { _ in release() })) {
                    SequencerCanvas(seq: seq, drums: app.mixer.drums)
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { seq.canvasFrame = $0 }
            }
        }
    }

    private var header: some View {
        let seq = app.seq
        return HStack(spacing: 5) {
            Pad(trigger: app.pads.run, label: seq.running ? "■ DUR" : "▶ ÇAL").frame(width: 58)
                .help("Deseni döndür ya da durdur")
            Chip(text: seq.recording ? "● KAYIT" : "○ KAYIT", on: seq.recording, tint: .red) { seq.recording.toggle() }
                .fixedSize().spot("seq.rec").help("Açıkken, dizi dönerken pad'lerden ve klavyeden çaldığın her şey en yakın adıma yazılır")
            Text("DESEN").font(Theme.label(8.5)).foregroundStyle(Theme.faint).padding(.leading, 6)
            HStack(spacing: 5) {
            ForEach(0..<DrumMachine.patternCount, id: \.self) { p in
                let name = Sequencer.patternNames[p]
                Chip(text: seq.playing == p && seq.running ? "▶ " + name : (seq.queued == p ? "… " + name : name),
                     on: seq.edit == p, tint: seq.queued == p ? .yellow : Zone.pads.color) { seq.select(p) }
                    .frame(width: 38)
                    .help("Desen \(name): çalarken basarsan çalan desenin sonunda buna geçer")
            }
            }
            .spot("seq.patterns")
            Text("ÖLÇÜ").font(Theme.label(8.5)).foregroundStyle(Theme.faint).padding(.leading, 6)
            ForEach([1, 2, 4], id: \.self) { n in
                Chip(text: "\(n)", on: seq.steps(seq.edit) == n * 16) { seq.setBars(n) }.frame(width: 24)
                    .help("Desen \(n) ölçü olsun; uzatınca var olan ölçü yeni ölçülere kopyalanır")
            }
            Text("NOTA").font(Theme.label(8.5)).foregroundStyle(Theme.faint).padding(.leading, 6)
            ForEach([(1, "1/16"), (2, "1/8"), (4, "1/4"), (8, "1/2")], id: \.0) { length, name in
                Chip(text: name, on: seq.noteLength == length, tint: Zone.synth.color) { seq.noteLength = length }.frame(width: 32)
                    .help("Yeni koyduğun notanın uzunluğu; bir notayı sağa sürükleyerek de uzatırsın")
            }
            Text("OKTAV").font(Theme.label(8.5)).foregroundStyle(Theme.faint).padding(.leading, 6)
            Chip(text: "−") { seq.base = max(12, seq.base - 12) }.frame(width: 22).help("Nota ızgarasını bir oktav aşağı kaydır")
            Chip(text: "+") { seq.base = min(96, seq.base + 12) }.frame(width: 22).help("Nota ızgarasını bir oktav yukarı kaydır")
            Spacer(minLength: 4)
            Chip(text: "TÜM PADLER", on: seq.allPads) { seq.allPads.toggle() }.fixedSize()
                .help("Kapalı: sık kullanılan sekiz davul ve vuruşu olanlar. Açık: on altı pad'in hepsi.")
            Menu {
                ForEach(0..<DrumMachine.patternCount, id: \.self) { p in
                    if p != seq.edit { Button("Desen \(Sequencer.patternNames[p])'ye kopyala") { seq.copy(to: p) } }
                }
            } label: { MenuChip(text: "KOPYALA") }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .help("Ekrandaki deseni başka bir desene kopyala")
            Chip(text: "GERİ AL") { seq.undo() }.fixedSize().opacity(seq.canUndo ? 1 : 0.4).help("Son değişikliği ya da son kayıt turunu geri al")
            Chip(text: "SİL") { seq.clear() }.fixedSize().help("Ekrandaki deseni boşalt (GERİ AL ile döner)")
        }
    }

    // MARK: The hand on the grid

    private func local(_ window: CGPoint) -> (SeqLayout, CGPoint)? {
        let seq = app.seq, frame = seq.canvasFrame
        guard frame.width > 0, frame.height > 0 else { return nil }
        // The surface may be drawn scaled to the window; the grid is laid out in its own points.
        let scale = min(1, (NSApp.windows.first { $0.contentView != nil && $0.frame.width > 600 }?.contentView?.bounds.width ?? RootView.designWidth) / RootView.designWidth)
        let size = CGSize(width: frame.width / scale, height: frame.height / scale)
        return (SequencerView.layout(seq, size: size), CGPoint(x: (window.x - frame.minX) / scale, y: (window.y - frame.minY) / scale))
    }

    private func press(_ window: CGPoint, accent: Bool) {
        guard let (layout, p) = local(window) else { return }
        let seq = app.seq
        switch layout.place(p) {
        case .drumLabel(let pad):
            app.mixer.drums.hit(pad, velocity: 0.8)
        case .keyLabel(let note):
            seq.audition(note: note)
        case .drum(let pad, let step):
            seq.pushUndo()
            let value: UInt8 = seq.drum(pad, step) > 0 ? 0 : (accent ? 127 : 100)
            seq.setDrum(pad, step, value)
            if value > 0, !seq.running { app.mixer.drums.hit(pad, velocity: Float(value) / 127) }
            gesture = .paint(pad: pad, value: value)
        case .key(let note, let step):
            if let index = seq.noteIndex(note: note, step: step) {
                gesture = .note(index: index, fresh: false, moved: false)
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

    private func drag(_ window: CGPoint) {
        guard let (layout, p) = local(window) else { return }
        let seq = app.seq
        switch gesture {
        case .paint(let pad, let value):
            // Dragging along a lane paints it (or wipes it), whatever lane the pointer strays into.
            let step = layout.step(at: p.x)
            if seq.drum(pad, step) != value { seq.setDrum(pad, step, value) }
        case .note(let index, let fresh, let moved):
            guard index < seq.notes[seq.edit].count else { return }
            let note = seq.notes[seq.edit][index]
            let length = max(1, layout.step(at: p.x) - note.step + 1)
            if length != note.length {
                if !fresh && !moved { seq.pushUndo() }
                seq.setLength(index, length)
                seq.noteLength = min(16, length)
                gesture = .note(index: index, fresh: fresh, moved: true)
            }
        case .none: break
        }
    }

    private func release() {
        // A click on a note that was already there, without dragging it, takes it away.
        if case .note(let index, false, false) = gesture {
            app.seq.pushUndo()
            app.seq.removeNote(index)
        }
        gesture = .none
    }
}

/// The grid itself. It redraws on its own clock inside an island, so the playhead moving
/// across it costs the rest of the window nothing.
struct SequencerCanvas: View {
    let seq: Sequencer
    let drums: DrumMachine

    private static let families = [Color(hue: 0.02, saturation: 0.85, brightness: 1), Color(hue: 0.13, saturation: 0.85, brightness: 1),
                                   Color(hue: 0.33, saturation: 0.7, brightness: 0.95), Color(hue: 0.55, saturation: 0.75, brightness: 1)]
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
                        let v = seq.drum(pad, step)
                        guard v > 0 else { continue }
                        let r = l.drumRect(row: row, step: step).insetBy(dx: 1.5, dy: 1.5)
                        ctx.fill(Path(roundedRect: r, cornerRadius: 2.5), with: .color(color.opacity(v > 110 ? 1 : 0.72)))
                    }
                }
                for n in seq.notes[seq.edit] {
                    guard let r = l.noteRect(n) else { continue }
                    let box = r.insetBy(dx: 1, dy: 1.5)
                    ctx.fill(Path(roundedRect: box, cornerRadius: 2.5), with: .color(synth.opacity(0.85)))
                    ctx.fill(Path(CGRect(x: box.minX, y: box.minY, width: 2.5, height: box.height)), with: .color(.white.opacity(0.9)))
                }
                // Notes above or below what the roll shows: a mark at the edge, so nothing plays unseen.
                let above = seq.notes[seq.edit].filter { $0.note >= l.base + l.rollRows }, below = seq.notes[seq.edit].filter { $0.note < l.base }
                for n in above { ctx.fill(Path(CGRect(x: left + CGFloat(n.step) * cellW + 1, y: l.rollTop - 3, width: max(2, cellW - 2), height: 2)), with: .color(synth)) }
                for n in below { ctx.fill(Path(CGRect(x: left + CGFloat(n.step) * cellW + 1, y: size.height - 2, width: max(2, cellW - 2), height: 2)), with: .color(synth)) }

                // The playhead, only over the pattern that is sounding.
                if let p = seq.playhead() {
                    let x = left + CGFloat(p) * cellW
                    ctx.fill(Path(CGRect(x: left + CGFloat(Int(p)) * cellW, y: l.drumsTop, width: cellW, height: size.height - l.drumsTop)), with: .color(.white.opacity(0.08)))
                    var line = Path()
                    line.move(to: CGPoint(x: x, y: 0))
                    line.addLine(to: CGPoint(x: x, y: size.height))
                    ctx.stroke(line, with: .color(.white.opacity(0.9)), lineWidth: 1.5)
                } else if seq.running {
                    ctx.draw(Text("Desen \(Sequencer.patternNames[seq.playing]) çalıyor; bu desen sırada değil")
                        .font(Theme.label(9)).foregroundStyle(Theme.faint), at: CGPoint(x: size.width - 6, y: SeqLayout.rulerH / 2), anchor: .trailing)
                }
            }
        }
    }
}
