import SwiftUI

/// The colours of a waveform. Each slice of a track is coloured by what it is made of: bass is
/// warm red, the middle is green, the top is blue, and mixtures fall in between (a kick with a hat
/// on it turns violet, a full chord yellow-white). Heights show loudness, colours show content.
enum Spectrum {
    /// The shares of bass, middle and top are rounded to sixths, which gives this many mixtures.
    static let levels = 6
    static let count = (levels + 1) * (levels + 2) / 2

    /// The mixture a slice belongs to, from its three band levels, each already measured against the
    /// track's usual level for that band (1 = as usual).
    static func bucket(_ low: Float, _ mid: Float, _ high: Float) -> Int {
        // Raised to a power so that the band that stands out wins clearly.
        let l = powf(low, 2), m = powf(mid, 2), h = powf(high, 2)
        let sum = l + m + h
        guard sum > 1e-6 else { return index(levels, 0) }
        let a = Int((l / sum * Float(levels)).rounded()), b = min(levels - a, Int((m / sum * Float(levels)).rounded()))
        return index(a, b)
    }

    /// `a` sixths of bass and `b` sixths of middle (the rest is top) as a place in the list.
    private static func index(_ a: Int, _ b: Int) -> Int { a * (levels + 1) - a * (a - 1) / 2 + b }

    static let colors: [Color] = {
        var out: [Color] = []
        for a in 0...levels {
            for b in 0...(levels - a) {
                let l = Double(a) / Double(levels), m = Double(b) / Double(levels), h = 1 - l - m
                var r = l * 1.0 + m * 0.30 + h * 0.25, g = l * 0.24 + m * 0.95 + h * 0.62, bl = l * 0.14 + m * 0.34 + h * 1.0
                // Kept vivid: the strongest of the three is always full.
                let top = max(r, g, bl)
                r /= top; g /= top; bl /= top
                out.append(Color(red: r, green: g, blue: bl))
            }
        }
        return out
    }()
}

enum CueColors {
    static let all: [Color] = [
        Color(hue: 0.00, saturation: 0.8, brightness: 1), Color(hue: 0.08, saturation: 0.85, brightness: 1),
        Color(hue: 0.15, saturation: 0.85, brightness: 1), Color(hue: 0.33, saturation: 0.75, brightness: 0.95),
        Color(hue: 0.50, saturation: 0.8, brightness: 1), Color(hue: 0.60, saturation: 0.75, brightness: 1),
        Color(hue: 0.75, saturation: 0.65, brightness: 1), Color(hue: 0.90, saturation: 0.7, brightness: 1),
    ]
}

/// The scrolling waveform: the playhead stays in the middle and the track moves under it.
/// Dragging it scratches the track.
struct WaveformView: View {
    let model: DeckModel
    @State private var dragStart: Double?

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
                        let framesPerPoint = model.zoom * model.deck.sr / Double(max(1, geo.size.width))
                        if model.gridEdit {
                            // Correcting the grid: the beat lines follow the hand, the track stays put.
                            if dragStart == nil { dragStart = model.deck.gridOffset }
                            let fine = NSEvent.modifierFlags.contains(.shift) ? 0.2 : 1.0
                            model.deck.gridOffset = (dragStart ?? 0) + Double(g.translation.width) * framesPerPoint * fine
                            model.analysis?.gridOffset = model.deck.gridOffset
                            return
                        }
                        if dragStart == nil {
                            dragStart = model.deck.position
                            model.beginScratch()
                        }
                        model.scratch(to: (dragStart ?? 0) - Double(g.translation.width) * framesPerPoint)
                    }
                    .onEnded { _ in
                        dragStart = nil
                        if model.gridEdit { model.shiftGrid(ms: 0) } else { model.endScratch() }
                    }
            )
        }
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.55)))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.stroke, lineWidth: 1))
    }

    private func draw(_ ctx: inout GraphicsContext, _ size: CGSize) {
        let w = size.width, h = size.height, mid = h / 2
        guard let an = model.analysis, !an.low.isEmpty else {
            ctx.draw(Text(model.loading ? "Yükleniyor…" : "Parçayı buraya sürükle").font(Theme.label(12)).foregroundStyle(Theme.dim),
                     at: CGPoint(x: w / 2, y: mid - 8))
            if !model.loading {
                ctx.draw(Text("ya da KİTAPLIK'tan seç · denemek için sağ üstteki DEMO PARÇA").font(Theme.label(9)).foregroundStyle(Theme.faint),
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
        // Each is drawn as a strip joining its height to the next one's, which gives a smooth outline
        // instead of steps, and is filled in the colour of what it is made of.
        let group = max(1, Int((framesPerPx * 1.5 / binF).rounded()))
        let colW = CGFloat(Double(group) * binF / framesPerPx)
        var strips = [Path](repeating: Path(), count: Spectrum.count)
        var cores = Path()
        var col = Int((start / binF / Double(group)).rounded(.down))
        let lastCol = Int(((start + span) / binF / Double(group)).rounded(.up))
        // The loudness and mixture of a slice; nothing outside the track.
        func slice(_ c: Int) -> (height: CGFloat, bucket: Int) {
            let b0 = c * group
            guard b0 + group > 0, b0 < count else { return (0, 0) }
            var l: Float = 0, m: Float = 0, hi: Float = 0
            for b in max(0, b0)..<min(count, b0 + group) {
                if an.low[b] > l { l = an.low[b] }
                if an.mid[b] > m { m = an.mid[b] }
                if an.high[b] > hi { hi = an.high[b] }
            }
            return (CGFloat(sqrtf(max(l, m * 0.95, hi * 0.9))) * mid * 0.96, Spectrum.bucket(l * an.balance.low, m * an.balance.mid, hi * an.balance.high))
        }
        var here = slice(col)
        while col <= lastCol {
            let next = slice(col + 1)
            if here.height > 0.3 || next.height > 0.3 {
                let x0 = CGFloat((Double(col * group) * binF - start) / framesPerPx), x1 = x0 + colW + 0.3
                var p = Path()
                p.move(to: CGPoint(x: x0, y: mid - here.height))
                p.addLine(to: CGPoint(x: x1, y: mid - next.height))
                p.addLine(to: CGPoint(x: x1, y: mid + next.height))
                p.addLine(to: CGPoint(x: x0, y: mid + here.height))
                p.closeSubpath()
                strips[here.bucket].addPath(p)
                // A brighter core through the middle gives the shape some depth.
                cores.addRect(CGRect(x: x0, y: mid - here.height * 0.32, width: colW + 0.3, height: here.height * 0.64))
            }
            here = next
            col += 1
        }
        for (i, strip) in strips.enumerated() where !strip.isEmpty { ctx.fill(strip, with: .color(Spectrum.colors[i])) }
        ctx.fill(cores, with: .color(.white.opacity(0.16)))
        // A hair of the deck's own colour along the middle keeps the two decks told apart.
        ctx.fill(Path(CGRect(x: 0, y: mid - 0.5, width: w, height: 1)), with: .color(Color(hue: hue, saturation: 0.8, brightness: 1).opacity(0.55)))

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
                    // The whole track in the same colours as the waveform above; what has been played is dimmed.
                    var strips = [Path](repeating: Path(), count: Spectrum.count)
                    let mixtures = an.overviewMix
                    for i in 0..<n {
                        let x = CGFloat(i) / CGFloat(n) * w
                        let amp = CGFloat(sqrtf(an.overview[i])) * h * 0.5
                        strips[i < mixtures.count ? Int(mixtures[i]) : 0].addRect(CGRect(x: x, y: h / 2 - amp, width: w / CGFloat(n) + 0.3, height: max(1, amp * 2)))
                    }
                    for (i, strip) in strips.enumerated() where !strip.isEmpty { ctx.fill(strip, with: .color(Spectrum.colors[i])) }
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
                Chip(text: "ÇIKAR") { model.eject() }.frame(height: 18)
            } else {
                Chip(text: "DEMO PARÇA") { model.loadDemo() }.frame(height: 18)
            }
        }
    }

    private var info: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(model.title.isEmpty ? "Boş" : model.title)
                    .font(.system(size: 14, weight: .semibold, design: .rounded)).foregroundStyle(Theme.text).lineLimit(1)
                Text(model.artist.isEmpty ? " " : model.artist).font(Theme.label(10)).foregroundStyle(Theme.dim).lineLimit(1)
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
            .help("Tempo aralığı")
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
                    .help(model.hotCues[i] == nil ? "Boş: basınca bulunduğun yeri bu numaraya kaydeder" : "Kayıtlı noktaya atlar. Deck duruyorsa oradan çalmaya başlar. SİL açıkken basarsan nokta silinir.")
            }
            Pad(trigger: model.deleteButton, label: "SİL", tint: .red).frame(width: 34)
        }
    }

    private var gridRow: some View {
        HStack(spacing: 4) {
            Chip(text: model.gridEdit ? "✓ BİTTİ" : "IZGARAYI DÜZELT", on: model.gridEdit, tint: .yellow) { model.gridEdit.toggle() }
                .fixedSize()
                .help("Vuruş çizgileri parçayla örtüşmüyorsa aç: dalga formunu sürükleyince çizgiler kayar (parça değil), her vuruş numarasını gösterir. Düzeltme bu parça için saklanır.")
            if model.gridEdit {
                Chip(text: "1 BURADA", tint: .yellow) { model.downbeatHere() }.fixedSize()
                    .help("İğnenin durduğu yeri ölçünün ilk vuruşu (1) yap. İlk kick'in üstünde dur ve bas.")
                Chip(text: "◀1") { model.shiftBar(-1) }.fixedSize().help("Ölçü başını (1) bir vuruş geri al; vuruş çizgileri yerinde kalır")
                Chip(text: "1▶") { model.shiftBar(1) }.fixedSize().help("Ölçü başını (1) bir vuruş ileri al")
                Chip(text: "BPM −") { model.nudgeBPM(-0.01) }.fixedSize().help("Tempoyu 0,01 düşür. Çizgiler parça ilerledikçe geriye kayıyorsa kullan. Shift ile sürükleme ince ayardır.")
                Chip(text: "BPM +") { model.nudgeBPM(0.01) }.fixedSize().help("Tempoyu 0,01 artır. Çizgiler parça ilerledikçe öne kayıyorsa kullan.")
                Chip(text: "/2") { model.scaleBPM(0.5) }.help("Tempoyu yarıya indir (analiz iki katını bulduysa)")
                Chip(text: "×2") { model.scaleBPM(2) }.help("Tempoyu ikiye katla (analiz yarısını bulduysa)")
                Chip(text: "TAP") { model.tap() }.fixedSize().help("Parçayla birlikte dört kez vur: tempo ve vuruş senin vuruşuna göre kurulur")
                Chip(text: "SIFIRLA") { model.resetGrid() }.fixedSize().opacity(model.gridEdited ? 1 : 0.4)
                    .help("Elle yaptığın düzeltmeleri at, analizin bulduğu tempo ve ızgaraya dön")
                Spacer(minLength: 0)
            } else {
                Chip(text: "◀") { model.nudgeGrid(-1) }.help("Izgarayı 5 ms geri al")
                Chip(text: "▶") { model.nudgeGrid(1) }.help("Izgarayı 5 ms ileri al")
                Spacer()
                Text("YAKINLIK").font(Theme.label(8.5)).foregroundStyle(Theme.faint)
            }
            Chip(text: "−") { model.zoom = min(32, model.zoom * 2) }.help("Dalga formunu uzaklaştır")
            Chip(text: "+") { model.zoom = max(1, model.zoom / 2) }.help("Dalga formunu yakınlaştır: vuruşu ince ayarlarken işe yarar")
        }
    }
}
