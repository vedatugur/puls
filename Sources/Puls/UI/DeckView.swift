import SwiftUI

/// The colours of a waveform, the same in the scrolling view and in the strip of the whole
/// track: three shapes laid over each other, one for each part of the sound. The red one is the
/// bass, the green one the middle, the blue one the top. How tall each is says how much of it
/// there is at that moment, so a breakdown is where the red shrinks away and a build is where
/// the blue grows.
enum Spectrum {
    // In a look of one hue the three are told apart by brightness: the bass the fullest, the top the palest.
    static var low: Color { Theme.skin.oneHue.map { Color(hue: $0, saturation: 0.95, brightness: 0.75) } ?? Color(red: 0.95, green: 0.22, blue: 0.24) }
    static var mid: Color { Theme.skin.oneHue.map { Color(hue: $0, saturation: 0.7, brightness: 0.95) } ?? Color(red: 0.36, green: 0.92, blue: 0.42) }
    static var high: Color { Theme.skin.oneHue.map { Color(hue: $0, saturation: 0.25, brightness: 1) } ?? Color(red: 0.62, green: 0.86, blue: 1.0) }
    /// How much of the half-height each band's shape may take: nested, so all three stay visible.
    static let reach: (low: CGFloat, mid: CGFloat, high: CGFloat) = (0.96, 0.74, 0.52)

    /// A band's level, measured against its usual level in the track, as a share of its reach (0...1).
    /// As strong as usual comes out a little over half; twice the usual fills it.
    @inline(__always) static func height(_ relative: Float) -> CGFloat { CGFloat(min(1, sqrtf(max(0, relative) * 0.45))) }
}

enum CueColors {
    static let all: [Color] = [
        Color(hue: 0.00, saturation: 0.8, brightness: 1), Color(hue: 0.08, saturation: 0.85, brightness: 1),
        Color(hue: 0.15, saturation: 0.85, brightness: 1), Color(hue: 0.33, saturation: 0.75, brightness: 0.95),
        Color(hue: 0.50, saturation: 0.8, brightness: 1), Color(hue: 0.60, saturation: 0.75, brightness: 1),
        Color(hue: 0.75, saturation: 0.65, brightness: 1), Color(hue: 0.90, saturation: 0.7, brightness: 1),
    ]
}

/// Holds the pointer still while the waveform is dragged: it is put on the needle in the middle and
/// stays there, and the hand's travel is read from the mouse itself, so a drag is not stopped by
/// the edge of the screen and can go on to the end of the track.
final class PointerHold {
    static let real = !CommandLine.arguments.contains("--uitest")
    private(set) var held = false
    private var monitor: Any?
    private var resign: NSObjectProtocol?
    private var moved = 0.0

    func begin(over spot: String, _ onMove: @escaping (Double) -> Void) {
        // Only for a real mouse: made-up events (the tests) carry no travel of their own.
        guard !held, PointerHold.real, let window = NSApp.keyWindow, window.title == "Puls", let content = window.contentView, let screen = NSScreen.screens.first,
              let f = Spots.shared.frames[spot], f.width > 0 else { return }
        held = true; moved = 0
        // Spots are in the window's own space from its top left; the pointer is placed in the screen's.
        let x = window.frame.minX + f.midX
        let y = screen.frame.height - (window.frame.minY + content.bounds.height - f.midY)
        CGWarpMouseCursorPosition(CGPoint(x: x, y: y))
        CGAssociateMouseAndMouseCursorPosition(0)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged]) { [weak self] e in
            guard let self, self.held else { return e }
            self.moved += Double(e.deltaX)
            onMove(self.moved)
            return e
        }
        resign = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.end() }
    }

    func end() {
        guard held else { return }
        held = false
        CGAssociateMouseAndMouseCursorPosition(1)
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let resign { NotificationCenter.default.removeObserver(resign) }
        monitor = nil; resign = nil
    }

    deinit { if held { CGAssociateMouseAndMouseCursorPosition(1) } }
}

/// The scrolling waveform: the playhead stays in the middle and the track moves under it.
/// Dragging it scratches the track.
struct WaveformView: View {
    let model: DeckModel
    @State private var dragStart: Double?
    @State private var hold = PointerHold()

    var body: some View {
        let _ = Debug.changes ? Self._printChanges() : ()
        GeometryReader { geo in
            // Sixty times a second while the track moves (playing, or dragged by hand); a stopped deck
            // only needs to keep up with a jump or a change of zoom.
            Drawn(fps: model.playing || dragStart != nil ? 60 : 10) { ctx, size, _ in Debug.drew(); draw(&ctx, size) }
            .spot(model.index == 0 ? "deckA.wave" : "deckB.wave")
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        guard model.loaded else { return }
                        if dragStart == nil {
                            dragStart = model.gridEdit ? model.deck.gridOffset : model.deck.position
                            if !model.gridEdit { model.beginScratch() }
                            hold.begin(over: model.index == 0 ? "deckA.wave" : "deckB.wave") { moved in move(moved, geo.size.width) }
                        }
                        // With the pointer held in place the hand's travel comes from the mouse itself
                        // (`hold`); without that (a test's made-up events) it is the gesture's own distance.
                        if !hold.held { move(Double(g.translation.width), geo.size.width) }
                    }
                    .onEnded { _ in
                        hold.end()
                        dragStart = nil
                        if model.gridEdit { model.shiftGrid(ms: 0) } else { model.endScratch(free: NSEvent.modifierFlags.contains(.option)) }
                    }
            )
        }
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.55)))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.stroke, lineWidth: 1))
    }

    /// The hand has travelled `points` since it took hold: the track (or, correcting the grid, the
    /// beat lines) goes with it.
    private func move(_ points: Double, _ width: CGFloat) {
        guard let from = dragStart else { return }
        let framesPerPoint = model.zoom * model.deck.sr / Double(max(1, width))
        if model.gridEdit {
            let fine = NSEvent.modifierFlags.contains(.shift) ? 0.2 : 1.0
            model.deck.gridOffset = from + points * framesPerPoint * fine
            model.analysis?.gridOffset = model.deck.gridOffset
        } else {
            model.scratch(to: from - points * framesPerPoint)
        }
    }

    private func draw(_ ctx: inout GraphicsContext, _ size: CGSize) {
        let w = size.width, h = size.height, mid = h / 2
        guard let an = model.analysis, !an.low.isEmpty else {
            ctx.draw(Text(model.loading ? "Loading…" : "Drag a track here").font(Theme.label(12)).foregroundStyle(Theme.dim),
                     at: CGPoint(x: w / 2, y: mid - 8))
            if !model.loading {
                ctx.draw(Text("or pick one from the LIBRARY · to try things out, DEMO TRACK at the top right").font(Theme.label(9)).foregroundStyle(Theme.faint),
                         at: CGPoint(x: w / 2, y: mid + 10))
            }
            return
        }
        let deck = model.deck
        let sr = deck.sr
        let pos = deck.position
        let span = model.zoom * sr
        let framesPerPx = span / Double(w)
        let start = pos - span / 2
        let binF = Double(an.binFrames)
        let count = an.low.count
        let hue = model.zone.hue

        // Slices are anchored to the track, not the screen, so the shape does not shimmer as it scrolls.
        // Three shapes, bass at the back, each joined slice to slice into a smooth outline.
        let group = max(1, Int((framesPerPx * 1.5 / binF).rounded()))
        let colW = CGFloat(Double(group) * binF / framesPerPx)
        var lowShape = Path(), midShape = Path(), highShape = Path()
        var col = Int((start / binF / Double(group)).rounded(.down))
        let lastCol = Int(((start + span) / binF / Double(group)).rounded(.up))
        // The three heights of a slice; nothing outside the track.
        func slice(_ c: Int) -> (CGFloat, CGFloat, CGFloat) {
            let b0 = c * group
            guard b0 + group > 0, b0 < count else { return (0, 0, 0) }
            var l: Float = 0, m: Float = 0, hi: Float = 0
            for b in max(0, b0)..<min(count, b0 + group) {
                if an.low[b] > l { l = an.low[b] }
                if an.mid[b] > m { m = an.mid[b] }
                if an.high[b] > hi { hi = an.high[b] }
            }
            // A single slice holds peaks, which run well above the usual level: scaled down to match the strip below.
            return (Spectrum.height(l * an.balance.low * 0.5) * mid * Spectrum.reach.low,
                    Spectrum.height(m * an.balance.mid * 0.5) * mid * Spectrum.reach.mid,
                    Spectrum.height(hi * an.balance.high * 0.5) * mid * Spectrum.reach.high)
        }
        func strip(_ shape: inout Path, _ x0: CGFloat, _ x1: CGFloat, _ a: CGFloat, _ b: CGFloat) {
            guard a > 0.3 || b > 0.3 else { return }
            shape.move(to: CGPoint(x: x0, y: mid - a))
            shape.addLine(to: CGPoint(x: x1, y: mid - b))
            shape.addLine(to: CGPoint(x: x1, y: mid + b))
            shape.addLine(to: CGPoint(x: x0, y: mid + a))
            shape.closeSubpath()
        }
        var here = slice(col)
        while col <= lastCol {
            let next = slice(col + 1)
            let x0 = CGFloat((Double(col * group) * binF - start) / framesPerPx), x1 = x0 + colW + 0.3
            strip(&lowShape, x0, x1, here.0, next.0)
            strip(&midShape, x0, x1, here.1, next.1)
            strip(&highShape, x0, x1, here.2, next.2)
            here = next
            col += 1
        }
        ctx.fill(lowShape, with: .color(Spectrum.low))
        ctx.fill(midShape, with: .color(Spectrum.mid.opacity(0.92)))
        ctx.fill(highShape, with: .color(Spectrum.high))
        // What the colours mean, small in the corner.
        ctx.draw(Text("● bass").font(Theme.label(8)).foregroundStyle(Spectrum.low), at: CGPoint(x: w - 96, y: h - 8), anchor: .leading)
        ctx.draw(Text("● mid").font(Theme.label(8)).foregroundStyle(Spectrum.mid), at: CGPoint(x: w - 64, y: h - 8), anchor: .leading)
        ctx.draw(Text("● high").font(Theme.label(8)).foregroundStyle(Spectrum.high), at: CGPoint(x: w - 28, y: h - 8), anchor: .leading)

        func x(_ frame: Double) -> CGFloat { CGFloat((frame - start) / framesPerPx) }

        // Beat grid.
        let beat = deck.beatLength
        if beat > 0 {
            let pxPerBeat = beat / framesPerPx
            var k = Int(((start - deck.gridOffset) / beat).rounded(.up))
            var beats = Path(), bars = Path()
            let editing = model.gridEdit
            while true {
                let f = deck.gridOffset + Double(k) * beat
                if f > start + span { break }
                let px = x(f)
                if k % 4 == 0 { bars.addRect(CGRect(x: px - (editing ? 1.25 : 0.75), y: 0, width: editing ? 2.5 : 1.5, height: h)) }
                else if pxPerBeat > 7 { beats.addRect(CGRect(x: px - 0.5, y: h * 0.12, width: 1, height: h * 0.76)) }
                // While the grid is being corrected every beat wears its number, so the "1" is plain to see.
                if editing, pxPerBeat > 18 {
                    let number = ((k % 4) + 4) % 4 + 1
                    ctx.draw(Text("\(number)").font(Theme.mono(number == 1 ? 12 : 9.5, .bold))
                        .foregroundStyle(number == 1 ? Color.yellow : Color.white.opacity(0.75)), at: CGPoint(x: px + 4, y: 3), anchor: .topLeading)
                }
                k += 1
            }
            ctx.fill(beats, with: .color(editing ? Color.yellow.opacity(0.45) : Color.white.opacity(0.2)))
            ctx.fill(bars, with: .color(editing ? Color.yellow : Color.white.opacity(0.5)))
        }

        // Loop.
        if deck.loopActive, deck.loopEnd > deck.loopStart {
            let rect = CGRect(x: x(deck.loopStart), y: 0, width: x(deck.loopEnd) - x(deck.loopStart), height: h)
            ctx.fill(Path(rect), with: .color(Color.green.opacity(0.2)))
            ctx.stroke(Path(rect), with: .color(Color.green.opacity(0.9)), lineWidth: 1.5)
        }

        // Hot cues and the cue point.
        for (i, cue) in model.hotCues.enumerated() {
            guard let cue else { continue }
            let px = x(cue)
            guard px > -20, px < w + 20 else { continue }
            let c = CueColors.all[i]
            ctx.fill(Path(CGRect(x: px - 1, y: 0, width: 2, height: h)), with: .color(c))
            ctx.fill(Path(roundedRect: CGRect(x: px, y: 2, width: 14, height: 14), cornerRadius: 3), with: .color(c))
            ctx.draw(Text("\(i + 1)").font(Theme.label(9)).foregroundStyle(.black), at: CGPoint(x: px + 7, y: 9))
        }
        let cx = x(model.cuePoint)
        if cx > -10, cx < w + 10 {
            var tri = Path()
            tri.move(to: CGPoint(x: cx, y: h - 9)); tri.addLine(to: CGPoint(x: cx - 6, y: h)); tri.addLine(to: CGPoint(x: cx + 6, y: h))
            tri.closeSubpath()
            ctx.fill(tri, with: .color(.white))
        }

        // Playhead.
        ctx.fill(Path(CGRect(x: w / 2 - 3, y: 0, width: 6, height: h)), with: .color(model.zone.color.opacity(0.25)))
        ctx.fill(Path(CGRect(x: w / 2 - 1, y: 0, width: 2, height: h)), with: .color(.white))
    }
}

/// The whole track at a glance. Click or drag to move through it.
struct OverviewView: View {
    let model: DeckModel

    var body: some View {
        let _ = Debug.changes ? Self._printChanges() : ()
        GeometryReader { geo in
            Drawn(fps: 30) { ctx, size, _ in
                    guard let an = model.analysis, !an.overview.isEmpty, model.deck.frames > 0 else { return }
                    let w = size.width, h = size.height
                    let n = an.overview.count
                    let frac = CGFloat(model.deck.position / Double(model.deck.frames))
                    // The whole track in the same three shapes and colours as the waveform above: where the
                    // red is tall there is bass, where it is gone there is a break. What has been played is dimmed.
                    var lowShape = Path(), midShape = Path(), highShape = Path()
                    let half = h / 2, step = w / CGFloat(n) + 0.3
                    if an.overviewLow.count == n {
                        for i in 0..<n {
                            let x = CGFloat(i) / CGFloat(n) * w
                            let l = Spectrum.height(an.overviewLow[i]) * half * Spectrum.reach.low
                            let m = Spectrum.height(an.overviewMid[i]) * half * Spectrum.reach.mid
                            let t = Spectrum.height(an.overviewHigh[i]) * half * Spectrum.reach.high
                            if l > 0.2 { lowShape.addRect(CGRect(x: x, y: half - l, width: step, height: l * 2)) }
                            if m > 0.2 { midShape.addRect(CGRect(x: x, y: half - m, width: step, height: m * 2)) }
                            if t > 0.2 { highShape.addRect(CGRect(x: x, y: half - t, width: step, height: t * 2)) }
                        }
                    }
                    ctx.fill(lowShape, with: .color(Spectrum.low))
                    ctx.fill(midShape, with: .color(Spectrum.mid.opacity(0.92)))
                    ctx.fill(highShape, with: .color(Spectrum.high))
                    ctx.fill(Path(CGRect(x: 0, y: 0, width: frac * w, height: h)), with: .color(.black.opacity(0.62)))
                    let total = Double(model.deck.frames)
                    if model.deck.loopActive {
                        let r = CGRect(x: CGFloat(model.deck.loopStart / total) * w, y: 0,
                                       width: max(2, CGFloat((model.deck.loopEnd - model.deck.loopStart) / total) * w), height: h)
                        ctx.fill(Path(r), with: .color(Color.green.opacity(0.5)))
                    }
                    for (i, cue) in model.hotCues.enumerated() {
                        guard let cue else { continue }
                        ctx.fill(Path(CGRect(x: CGFloat(cue / total) * w - 1, y: 0, width: 2, height: h)), with: .color(CueColors.all[i]))
                    }
                    ctx.fill(Path(CGRect(x: frac * w - 1, y: 0, width: 2, height: h)), with: .color(.white))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                guard model.loaded else { return }
                let f = min(1, max(0, g.location.x / max(1, geo.size.width)))
                model.deck.seek(Double(f) * Double(model.deck.frames))
            }.onEnded { g in
                guard model.loaded else { return }
                let f = min(1, max(0, g.location.x / max(1, geo.size.width)))
                model.land(at: Double(f) * Double(model.deck.frames), free: NSEvent.modifierFlags.contains(.option))
            })
        }
        .background(RoundedRectangle(cornerRadius: 5).fill(Color.black.opacity(0.5)))
        .clipShape(RoundedRectangle(cornerRadius: 5))
    }
}

struct DeckView: View {
    let model: DeckModel

    var body: some View {
        let _ = Debug.changes ? Self._printChanges() : ()
        Panel("DECK \(model.letter)", model.zone, trailing: AnyView(headerButtons)) {
            HStack(spacing: 8) {
                if model.index == 0 { tempoColumn.boxed().frame(width: 40) }
                VStack(spacing: 6) {
                    info.boxed().frame(height: 34)
                    WaveformView(model: model).frame(minHeight: 56, maxHeight: .infinity)
                    OverviewView(model: model).frame(height: 24)
                    transport.boxed().frame(height: 32)
                    cues.boxed().frame(height: 28)
                    gridRow.boxed().frame(height: 20)
                }
                if model.index == 1 { tempoColumn.boxed().frame(width: 40) }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            model.load(url)
            return true
        }
    }

    private var headerButtons: some View {
        HStack(spacing: 4) {
            if let e = model.error { Text(e).font(Theme.label(9)).foregroundStyle(.red).lineLimit(1) }
            if model.loaded {
                Chip(text: "EJECT") { model.eject() }.frame(height: 18)
            } else {
                Chip(text: "DEMO TRACK") { model.loadDemo() }.frame(height: 18)
            }
        }
    }

    private var info: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(model.title.isEmpty ? "Empty" : model.title)
                    .font(.system(size: 14, weight: .semibold, design: .rounded)).foregroundStyle(Theme.text).lineLimit(1)
                if model.drifting {
                    Text("Tempo differs from the other deck and will drift: press SYNC").font(Theme.label(10)).foregroundStyle(.orange).lineLimit(1)
                } else {
                    Text(model.artist.isEmpty ? " " : model.artist).font(Theme.label(10)).foregroundStyle(Theme.dim).lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            if !model.key.isEmpty {
                Text(model.key).font(Theme.mono(12, .bold)).foregroundStyle(Theme.text)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Theme.well))
            }
            Drawn(fps: 10) { ctx, size, _ in
                    let deck = model.deck
                    // Nothing loaded: no time left and no tempo to show.
                    guard model.loaded else { return }
                    let remain = max(0, (Double(deck.frames) - deck.position) / deck.sr / max(0.01, deck.tempo))
                    let bpm = Text(deck.bpm > 0 ? String(format: "%.2f", deck.effectiveBPM) : "—")
                        .font(Theme.mono(19, .bold)).foregroundStyle(model.zone.color)
                    ctx.draw(ctx.resolve(bpm), at: CGPoint(x: size.width, y: size.height / 2), anchor: .trailing)
                    let time = Text(String(format: "-%d:%02d", Int(remain) / 60, Int(remain) % 60)).font(Theme.mono(12)).foregroundStyle(Theme.dim)
                    ctx.draw(ctx.resolve(time), at: CGPoint(x: size.width - 92, y: size.height / 2 + 2), anchor: .trailing)
            }
            .frame(width: 140, height: 24)
        }
    }

    private var tempoColumn: some View {
        VStack(spacing: 4) {
            Chip(text: "±\(Int(model.tempoRange * 100))") {
                model.setTempoRange(model.tempoRange == 0.08 ? 0.16 : (model.tempoRange == 0.16 ? 0.5 : 0.08))
            }
            .frame(height: 18)
            .help("Tempo range")
            VFader(param: model.tempo, inverted: true).frame(maxHeight: .infinity)
            Island {
                Text(model.tempo.display).font(Theme.mono(9)).foregroundStyle(Theme.dim).lineLimit(1).minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(height: 12)
            Pad(trigger: model.nudgeUp, symbol: "plus").frame(height: 24)
            Pad(trigger: model.nudgeDown, symbol: "minus").frame(height: 24)
        }
    }

    private var transport: some View {
        HStack(spacing: 4) {
            Pad(trigger: model.play, symbol: model.playing ? "pause.fill" : "play.fill").frame(width: 58)
            Pad(trigger: model.cue, tint: .orange).frame(width: 46)
            Pad(trigger: model.syncButton)
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.orange, lineWidth: 1.5).opacity(model.drifting ? 1 : 0).allowsHitTesting(false))
                .help("Matches this deck's tempo and beat to the other deck. With two tracks at different tempos and SYNC off, the beats drift over each other.")
            Pad(trigger: model.keyButton)
            Pad(trigger: model.quantButton)
            Spacer(minLength: 2)
            Pad(trigger: model.jumpBack, symbol: "backward.fill").frame(width: 30)
            Pad(trigger: model.jumpForward, symbol: "forward.fill").frame(width: 30)
            Spacer(minLength: 2)
            Pad(trigger: model.loopHalf, label: "/2").frame(width: 28)
            Pad(trigger: model.loopButton, label: "LOOP \(loopText)", tint: .green).frame(width: 70)
            Pad(trigger: model.loopDouble, label: "×2").frame(width: 28)
        }
    }

    private var loopText: String {
        let b = model.loopBeats
        return b >= 1 ? "\(Int(b))" : "1/\(Int(1 / b))"
    }

    private var cues: some View {
        HStack(spacing: 4) {
            ForEach(0..<8, id: \.self) { i in
                Pad(trigger: model.hot[i], label: "\(i + 1)", tint: CueColors.all[i])
                    .help(model.hotCues[i] == nil ? "Empty: press to save where you are under this number" : "Jumps to the saved point. If the deck is stopped it starts playing from there. Pressed while DEL is on, the point is deleted.")
            }
            Pad(trigger: model.deleteButton, label: "DEL", tint: .red).frame(width: 34)
        }
    }

    private var gridRow: some View {
        HStack(spacing: 4) {
            Chip(text: model.gridEdit ? "✓ DONE" : "FIX GRID", on: model.gridEdit, tint: .yellow) { model.gridEdit.toggle() }
                .fixedSize()
                .help("Switch on if the beat lines do not sit on the track: dragging the waveform then moves the lines (not the track), and every beat shows its number. The correction is kept for this track.")
            if model.gridEdit {
                Chip(text: "1 HERE", tint: .yellow) { model.downbeatHere() }.fixedSize()
                    .help("Make where the needle is the first beat of the bar (1). Stop on the first kick and press.")
                Chip(text: "◀1") { model.shiftBar(-1) }.fixedSize().help("Move the start of the bar (1) one beat back; the beat lines stay where they are")
                Chip(text: "1▶") { model.shiftBar(1) }.fixedSize().help("Move the start of the bar (1) one beat forward")
                Chip(text: "BPM −") { model.nudgeBPM(-0.01) }.fixedSize().help("Tempo down by 0.01. Use it if the lines fall behind as the track goes on. Dragging with Shift is the fine adjustment.")
                Chip(text: "BPM +") { model.nudgeBPM(0.01) }.fixedSize().help("Tempo up by 0.01. Use it if the lines run ahead as the track goes on.")
                Chip(text: "/2") { model.scaleBPM(0.5) }.help("Halve the tempo (if the analysis found double)")
                Chip(text: "×2") { model.scaleBPM(2) }.help("Double the tempo (if the analysis found half)")
                Chip(text: "TAP") { model.tap() }.fixedSize().help("Tap four times along with the track: tempo and beat are set from your taps")
                Chip(text: "RESET") { model.resetGrid() }.fixedSize().opacity(model.gridEdited ? 1 : 0.4)
                    .help("Drop your own corrections and go back to the tempo and grid the analysis found")
                Spacer(minLength: 0)
            } else {
                Chip(text: "◀") { model.nudgeGrid(-1) }.help("Move the grid 5 ms back")
                Chip(text: "▶") { model.nudgeGrid(1) }.help("Move the grid 5 ms forward")
                Spacer()
                Text("ZOOM").font(Theme.label(8.5)).foregroundStyle(Theme.faint)
            }
            Chip(text: "−") { model.zoom = min(32, model.zoom * 2) }.help("Zoom the waveform out")
            Chip(text: "+") { model.zoom = max(1, model.zoom / 2) }.help("Zoom the waveform in: useful when fine-tuning the beat")
        }
    }
}
