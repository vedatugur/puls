import SwiftUI

/// The sums behind a synth's sound, the same ones `Synth.render` does, one step at a time so they can be read.
struct WaveMath {
    let p: SynthParams
    var note = 57
    var hz = 220.0
    var velocity = 0.7
    var filterEnv = 0.0
    var lfo = 0.0
    var sampleRate = 48000.0

    var ratio: Double { pow(2, Double(p.osc2Semi + p.osc2Detune / 100) / 12) }
    var mixA: Double { cos(Double(p.oscMix) * .pi / 2) }
    var mixB: Double { sin(Double(p.oscMix) * .pi / 2) }
    var width: Double { min(0.95, max(0.05, Double(p.pulseWidth))) }

    /// One oscillator alone, 0 or 1.
    func osc(_ i: Int, _ t: Double) -> Double {
        Double(Synth.shape(i == 0 ? p.osc1Wave : p.osc2Wave, Float(t), width: Float(width), table: i == 0 ? p.table1 : p.table2, position: i == 0 ? p.pos1 : p.pos2))
    }
    var fm: Double { Double(Synth.fmDepth(p.fm)) }
    /// The sum before the filter, `t` in cycles of the note. The noise is left out: it has no shape to draw.
    func sum(_ t: Double) -> Double {
        0.5 * (mixA * osc(0, t + fm * osc(1, t * ratio)) + mixB * osc(1, t * ratio)) + 0.7 * Double(p.sub) * sin(.pi * t)
    }

    // The cutoff, factor by factor.
    var knobCut: Double { 30 * pow(600, Double(p.cutoff)) }
    var keyFactor: Double { pow(2, Double(note - 60) / 12 * Double(p.keyTrack)) }
    var envFactor: Double { pow(2, Double(p.envAmount) * filterEnv * 7) }
    var lfoFactor: Double { pow(2, lfo * Double(p.lfoCutoff) * 3) }
    var velFactor: Double { pow(2, (velocity - 0.7) * 1.2) }
    var cut: Double { min(min(Double(SynthFilter.top), sampleRate * 0.45), max(20, knobCut * keyFactor * envFactor * lfoFactor * velFactor)) }

    /// What the filter does to a frequency, in dB.
    func filter(_ f: Double, cut: Double) -> Double { SynthFilter.response(f, cut: cut, reso: p.reso, kind: p.filterKind) }

    static let formulas = ["2t − 1", "1 if t < w, else −1", "4·|t − ½| − 1", "sin(2πt)", "table[pos](t)"]
    static let series = ["harmonics 1, 2, 3, 4…  each 1/n as loud", "w = 50%: harmonics 1, 3, 5…  each 1/n", "harmonics 1, 3, 5…  each 1/n²", "the note alone, no harmonics", "sixteen shapes, one flowing into the next"]
}

/// How loud each harmonic of a note is in what the synth sends out, in dB below the loudest.
final class HarmonicMeter {
    static let size = 4096
    private let fft = FFT(n: HarmonicMeter.size)
    private var input = [Float](repeating: 0, count: HarmonicMeter.size)
    private(set) var bins = [Float](repeating: 0, count: HarmonicMeter.size / 2)
    private(set) var peak: Float = 0

    func read(_ mixer: Mixer, instrument: Int) {
        let ring = mixer.synthScope(instrument), from = mixer.synthScopeAt[instrument] - HarmonicMeter.size
        for i in 0..<HarmonicMeter.size { input[i] = ring[(from + i) & Mixer.synthScopeMask] }
        input.withUnsafeBufferPointer { a in bins.withUnsafeMutableBufferPointer { b in fft.magnitudes(a.baseAddress!, b.baseAddress!) } }
        bins[0] = 0
        peak = bins.max() ?? 0
    }
    func db(_ bin: Int) -> Double { peak > 1e-5 && bins.indices.contains(bin) ? max(-90, 20 * log10(Double(max(1e-9, bins[bin] / peak)))) : -90 }
    func db(at hz: Double, sampleRate: Double) -> Double {
        let middle = Int((hz / sampleRate * Double(HarmonicMeter.size)).rounded())
        return (max(1, middle - 1)...max(1, middle + 1)).map { db($0) }.max() ?? -90
    }
}

/// WAVES: how the sound of a synth is made, drawn and worked out while it plays.
struct WavesView: View {
    @Environment(AppModel.self) private var app
    @State private var spectrum = HarmonicMeter()

    var body: some View {
        let synths = app.instruments.filter { $0.kit == nil }
        let shown = synths.first { $0.index == app.wavesOf } ?? synths.first
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Segments(options: synths.map(\.name), selected: synths.firstIndex { $0.index == shown?.index } ?? 0, tint: Zone.synth.color) { app.wavesOf = synths[$0].index }
                    .frame(maxWidth: CGFloat(synths.count) * 130, maxHeight: 24)
                Spacer()
                Text("Play a note: every number follows it").font(Theme.label(11)).foregroundStyle(Theme.dim)
            }
            if let synth = shown?.synth {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { time in
                    Canvas { ctx, size in
                        _ = time.date
                        draw(&ctx, size, synth)
                    }
                }
            }
        }
        .padding(12)
        .background(Color(white: 0.05))
    }

    private func draw(_ ctx: inout GraphicsContext, _ size: CGSize, _ synth: SynthModel) {
        let e = synth.engine, p = e.params, mixer = app.mixer, on = e.watchActive
        let green = Zone.synth.color, blue = Theme.hue(0.55, 0.6), amber = Theme.hue(0.11, 0.7)
        let ctx = ctx
        var m = WaveMath(p: p)
        m.sampleRate = Double(mixer.sr)
        if on {
            m.note = e.watchNote; m.hz = Double(max(8, e.watchFreq)); m.velocity = Double(e.watchVel)
            m.filterEnv = Double(e.watchFenv)
        }
        m.lfo = Double(e.watchLfoValue)
        let plugin = e.silent

        func say(_ s: String, _ at: CGPoint, _ size: CGFloat = 11, _ color: Color = .white, anchor: UnitPoint = .leading, room: CGFloat = .infinity) {
            // A line longer than its box is drawn smaller, never over its neighbour.
            var text = ctx.resolve(Text(s).font(Theme.mono(size)).foregroundStyle(color))
            let wide = text.measure(in: CGSize(width: 4000, height: 100)).width
            if wide > room { text = ctx.resolve(Text(s).font(Theme.mono(size * room / wide)).foregroundStyle(color)) }
            ctx.draw(text, at: at, anchor: anchor)
        }
        func n(_ v: Double, _ digits: Int = 2) -> String { String(format: "%.\(digits)f", v) }
        func hz(_ v: Double) -> String { v < 1000 ? "\(n(v, v < 100 ? 1 : 0)) Hz" : "\(n(v / 1000)) kHz" }
        func ms(_ s: Float) -> String { s < 1 ? "\(Int((s * 1000).rounded())) ms" : "\(n(Double(s))) s" }

        /// A box with its title and lines of sums. Answers the room left for the drawing.
        func box(_ r: CGRect, _ title: String, _ color: Color, _ lines: [String]) -> CGRect {
            ctx.fill(Path(roundedRect: r, cornerRadius: 9), with: .color(Color.black.opacity(0.5)))
            ctx.stroke(Path(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 9), with: .color(Color.white.opacity(0.1)), lineWidth: 1)
            ctx.draw(Text(title).font(Theme.label(11)).foregroundStyle(color), at: CGPoint(x: r.minX + 10, y: r.minY + 14), anchor: .leading)
            for (i, l) in lines.enumerated() {
                say(l, CGPoint(x: r.minX + 10, y: r.minY + 33 + CGFloat(i) * 16), 11, Color.white.opacity(i == 0 ? 0.95 : 0.7), room: r.width - 20)
            }
            let top = r.minY + 33 + CGFloat(lines.count) * 16
            return CGRect(x: r.minX + 10, y: top, width: r.width - 20, height: max(10, r.maxY - top - 10))
        }
        func axis(_ r: CGRect) {
            ctx.stroke(Path { $0.move(to: CGPoint(x: r.minX, y: r.midY)); $0.addLine(to: CGPoint(x: r.maxX, y: r.midY)) }, with: .color(Color.white.opacity(0.12)), lineWidth: 1)
        }
        /// `f` over 0...1 across, −1...1 up.
        func plot(_ r: CGRect, _ color: Color, width: CGFloat = 1.8, _ f: (Double) -> Double) {
            var line = Path()
            let count = max(32, Int(r.width))
            for i in 0..<count {
                let x = Double(i) / Double(count - 1), y = max(-1, min(1, f(x)))
                let pt = CGPoint(x: r.minX + CGFloat(x) * r.width, y: r.midY - CGFloat(y) * r.height * 0.48)
                if i == 0 { line.move(to: pt) } else { line.addLine(to: pt) }
            }
            ctx.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: width, lineJoin: .round))
        }

        let gap: CGFloat = 8
        func row(_ y: CGFloat, _ h: CGFloat, _ shares: [CGFloat]) -> [CGRect] {
            var x: CGFloat = 0
            let room = size.width - gap * CGFloat(shares.count - 1), all = shares.reduce(0, +)
            return shares.map { s in defer { x += room * s / all + gap }; return CGRect(x: x, y: y, width: room * s / all, height: h) }
        }

        // The note.
        let head: CGFloat = 26
        let who = on ? "\(PadsModel.noteName(m.note))   f = 440 · 2^((\(m.note) − 69) / 12) = \(hz(m.hz))   one cycle T = 1/f = \(n(1000 / m.hz)) ms"
                     : "No note is sounding: drawn for A3, f = 220 Hz"
        say(who, CGPoint(x: 2, y: 11), 13, on ? green : Theme.dim, room: size.width - 4)

        let tall = size.height - head
        var bottom = CGRect(x: 0, y: head, width: size.width, height: tall)
        if plugin {
            say("A plug-in plays in this synth's place. Its own sums cannot be seen, only what comes out of it.", CGPoint(x: 2, y: head + 12), 12, amber, room: size.width - 4)
            bottom = CGRect(x: 0, y: head + 28, width: size.width, height: tall - 28)
        } else {
            let h1 = (tall - gap * 2) * 0.31, h2 = (tall - gap * 2) * 0.36
            let top = row(head, h1, [1, 1, 0.8, 1.25]), mid = row(head + h1 + gap, h2, [1.5, 1.3, 0.8])
            bottom = CGRect(x: 0, y: head + h1 + h2 + gap * 2, width: size.width, height: tall - h1 - h2 - gap * 2)
            let cycles = 2.0

            for (i, kind) in [p.osc1Wave, p.osc2Wave].enumerated() {
                let own = i == 0 ? m.hz : m.hz * m.ratio, k = max(0, min(4, kind))
                var lines = ["y = " + WaveMath.formulas[k] + (k == 1 ? "   w = \(Int(m.width * 100))%" : ""), WaveMath.series[k]]
                lines.append(i == 0 ? "t = f · time,   f₁ = \(hz(own))" : "f₂ = f · 2^((\(n(Double(p.osc2Semi), 0)) + \(n(Double(p.osc2Detune), 0))/100)/12) = \(hz(own))")
                if k == 4 { lines[0] = "\(WaveBank.names[i == 0 ? p.table1 : p.table2]) at \(Int((i == 0 ? p.pos1 : p.pos2) * 100))%" }
                if i == 0, m.fm > 0.0001 { lines[1] = "FM: t + \(n(m.fm)) · OSC 2" }
                let r = box(top[i], "OSC \(i + 1)  ·  \(SynthModel.waveNames[k])", green, lines)
                axis(r); plot(r, green) { x in i == 0 ? m.osc(0, x * cycles + m.fm * m.osc(1, x * cycles * m.ratio)) : m.osc(1, x * cycles * m.ratio) }
            }
            do {
                let r = box(top[2], "SUB", green, ["y = sin(πt)", "an octave down: \(hz(m.hz / 2))", "level \(Int(p.sub * 100))%"])
                axis(r); plot(r, green.opacity(p.sub > 0.005 ? 1 : 0.3)) { sin(.pi * $0 * cycles) * max(0.15, Double(p.sub)) }
            }
            do {
                let uni = max(1, min(5, p.unison))
                let r = box(top[3], "SUM", .white, ["x = ½(a·OSC1 + b·OSC2) + 0.7·s·SUB + 0.4·r·noise",
                                                    "a = cos(mix·π/2) = \(n(m.mixA)),  b = sin(mix·π/2) = \(n(m.mixB))",
                                                    "s = \(n(Double(p.sub))),  r = \(n(Double(p.noise)))" + (uni > 1 ? ",  \(uni) voices each, spread apart" : "")])
                var peak = 0.3
                for i in 0..<200 { peak = max(peak, abs(m.sum(Double(i) / 199 * cycles))) }
                axis(r); plot(r, .white) { m.sum($0 * cycles) / peak }
            }
            do {
                let r = box(mid[0], "FILTER  ·  " + ["four poles, −24 dB per octave", "two poles, −12 dB per octave", "a band", "the highs, two poles"][p.filterKind], blue,
                            ["cutoff = 30·600^c · key · env · lfo · touch",
                             "= \(hz(m.knobCut)) × \(n(m.keyFactor)) × \(n(m.envFactor)) × \(n(m.lfoFactor)) × \(n(m.velFactor)) = \(hz(m.cut))",
                             "feedback k = 4.2 · reso = \(n(Double(p.reso * SynthFilter.most)))" + (p.reso * SynthFilter.most > 3.9 ? "   (it sings by itself near 4)" : "")])
                let low = -48.0, high = 18.0
                func x(_ f: Double) -> CGFloat { r.minX + CGFloat(log10(f / 20) / 3) * r.width }
                func y(_ db: Double) -> CGFloat { r.minY + CGFloat((high - max(low, min(high, db))) / (high - low)) * (r.height - 12) }
                for f in [100.0, 1000, 10000] {
                    ctx.stroke(Path { $0.move(to: CGPoint(x: x(f), y: r.minY)); $0.addLine(to: CGPoint(x: x(f), y: r.maxY - 12)) }, with: .color(Color.white.opacity(0.1)), lineWidth: 1)
                    say(f < 1000 ? "100 Hz" : "\(Int(f / 1000)) kHz", CGPoint(x: x(f), y: r.maxY - 4), 9, Theme.dim, anchor: .center)
                }
                ctx.stroke(Path { $0.move(to: CGPoint(x: r.minX, y: y(0))); $0.addLine(to: CGPoint(x: r.maxX, y: y(0))) }, with: .color(Color.white.opacity(0.16)), lineWidth: 1)
                func curve(_ cut: Double) -> Path {
                    Path { path in
                        for i in 0...160 {
                            let f = 20 * pow(1000, Double(i) / 160), pt = CGPoint(x: x(f), y: y(m.filter(f, cut: cut)))
                            if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
                        }
                    }
                }
                ctx.stroke(curve(m.knobCut), with: .color(blue.opacity(0.4)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                ctx.stroke(curve(m.cut), with: .color(blue), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                // The note's harmonics on the same scale: which of them get through.
                var h = 1
                while Double(h) * m.hz < 20000, h <= 40 {
                    let f = Double(h) * m.hz
                    if f > 20 { ctx.fill(Path(ellipseIn: CGRect(x: x(f) - 2, y: y(m.filter(f, cut: m.cut)) - 2, width: 4, height: 4)), with: .color(.white)) }
                    h += 1
                }
            }
            do {
                let r = box(mid[1], "ENVELOPES", amber,
                            ["up: v = 1.3·(1 − e^(−1.47t/A))     down: v = S + (1 − S)·e^(−4t/D)     off: v·e^(−4t/R)",
                             "level   A \(ms(p.aA))  D \(ms(p.aD))  S \(n(Double(p.aS)))  R \(ms(p.aR))   now \(n(on ? Double(e.watchAmp) : 0))",
                             "filter  A \(ms(p.fA))  D \(ms(p.fD))  S \(n(Double(p.fS)))  R \(ms(p.fR))   now \(n(on ? Double(e.watchFenv) : 0))"])
                let hold = max(0.15, Double(max(p.aA + p.aD, p.fA + p.fD)) * 0.3)
                let gate = Double(max(p.aA + p.aD, p.fA + p.fD)) + hold, end = gate + Double(max(p.aR, p.fR))
                func level(_ t: Double, _ a: Float, _ d: Float, _ s: Float, _ r: Float) -> Double {
                    let a = Double(max(0.0005, a)), d = Double(max(0.002, d)), s = Double(s), rel = Double(max(0.004, r))
                    func held(_ t: Double) -> Double { t < a ? 1.3 * (1 - exp(-log(1.3 / 0.3) * t / a)) : s + (1 - s) * exp(-4 * (t - a) / d) }
                    return t < gate ? held(t) : held(gate) * exp(-4 * (t - gate) / rel)
                }
                let off = r.minX + CGFloat(gate / end) * r.width
                ctx.stroke(Path { $0.move(to: CGPoint(x: off, y: r.minY)); $0.addLine(to: CGPoint(x: off, y: r.maxY)) }, with: .color(Color.white.opacity(0.2)), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                say("let go", CGPoint(x: off + 4, y: r.minY + 6), 9, Theme.dim)
                plot(r, blue) { level($0 * end, p.fA, p.fD, p.fS, p.fR) * 2 - 1 }
                plot(r, green) { level($0 * end, p.aA, p.aD, p.aS, p.aR) * 2 - 1 }
                if on {
                    for (v, c) in [(e.watchFenv, blue), (e.watchAmp, green)] {
                        ctx.fill(Path(ellipseIn: CGRect(x: r.minX - 4, y: r.midY - CGFloat(v * 2 - 1) * r.height * 0.48 - 4, width: 8, height: 8)), with: .color(c))
                    }
                }
            }
            do {
                let rate = p.lfoSynced ? mixer.clock.beatsPerSample * m.sampleRate / max(0.03125, p.lfoBeats) : Double(p.lfoRate)
                let r = box(mid[2], "LFO", amber, ["y = \(SynthMod.shapes[p.lfoShape].lowercased())(\(n(rate)) · time)", "now \(n(m.lfo)),  one cycle \(n(1 / max(0.001, rate))) s",
                                                  "cutoff ±\(n(Double(p.lfoCutoff) * 3, 1)) octaves,  pitch ±\(n(Double(p.lfoPitch + p.mod * 0.5), 2)) semitones"])
                axis(r); plot(r, amber) { Double(SynthMod.lfo(p.lfoShape, Float($0), turn: 7)) * (p.lfoShape == 4 ? 0.01 : 1) + (p.lfoShape == 4 ? m.lfo : 0) }
                let at = CGPoint(x: r.minX + CGFloat(e.watchLfo) * r.width, y: r.midY - CGFloat(m.lfo) * r.height * 0.48)
                ctx.fill(Path(ellipseIn: CGRect(x: at.x - 4, y: at.y - 4, width: 8, height: 8)), with: .color(.white))
            }
        }

        // What came out, and what it is made of.
        let out = row(bottom.minY, bottom.height, [1, 1.5])
        spectrum.read(mixer, instrument: synth.index)
        let ring = mixer.synthScope(synth.index), mask = Mixer.synthScopeMask, period = m.sampleRate / m.hz
        let span = Int(min(2400, max(120, period * 3)))
        var start = mixer.synthScopeAt[synth.index] - span - 8, back = 0
        while back < min(1500, Int(period * 2)), !(ring[(start - 1) & mask] < 0 && ring[start & mask] >= 0) { start -= 1; back += 1 }
        var loud: Float = 0, power = 0.0
        for i in 0..<span { let v = ring[(start + i) & mask]; loud = max(loud, abs(v)); power += Double(v * v) }
        let sounds = loud > 0.0005
        do {
            let rms = sqrt(power / Double(max(1, span)))
            let r = box(out[0], "OUTPUT", .white, [plugin ? "the sound itself, three cycles" : "out = tanh(volume · level · filter(x))",
                                                   sounds ? "peak \(n(20 * log10(Double(loud)), 1)) dB,  average \(n(20 * log10(max(1e-6, rms)), 1)) dB,  \(n(Double(span) / m.sampleRate * 1000, 1)) ms shown" : "silent"])
            axis(r)
            let gain = 0.95 / Double(max(0.05, loud))
            plot(r, sounds ? .white : Theme.faint) { Double(ring[(start + Int($0 * Double(span - 1))) & mask]) * gain }
        }
        do {
            let count = 8
            let levels = (1...count).map { spectrum.db(at: Double($0) * m.hz, sampleRate: m.sampleRate) }
            // Under a cycle or two of the lowest notes the measure is too coarse to tell harmonics apart.
            let read = on && sounds && m.hz > 40
            let r = box(out[1], "SPECTRUM", blue, ["each harmonic is n · f:  " + (1...4).map { hz(Double($0) * m.hz) }.joined(separator: ",  ") + " …",
                                                   read ? "dB  " + levels.enumerated().map { "\($0 + 1): \($1 <= -89 ? "–" : n($1, 0))" }.joined(separator: "   ") : "play a note to read its harmonics"])
            func x(_ f: Double) -> CGFloat { r.minX + CGFloat(log10(max(20, f) / 20) / 3) * r.width }
            func y(_ db: Double) -> CGFloat { r.minY + CGFloat(-max(-72, min(0, db)) / 72) * (r.height - 12) }
            for f in [100.0, 1000, 10000] {
                ctx.stroke(Path { $0.move(to: CGPoint(x: x(f), y: r.minY)); $0.addLine(to: CGPoint(x: x(f), y: r.maxY - 12)) }, with: .color(Color.white.opacity(0.1)), lineWidth: 1)
                say(f < 1000 ? "100 Hz" : "\(Int(f / 1000)) kHz", CGPoint(x: x(f), y: r.maxY - 4), 9, Theme.dim, anchor: .center)
            }
            guard sounds else { return }
            var area = Path()
            area.move(to: CGPoint(x: r.minX, y: r.maxY - 12))
            let wide = max(60, Int(r.width / 2))
            for i in 0..<wide {
                // Several bins fall on one point high up: the loudest is drawn.
                let a = 20 * pow(1000, Double(i) / Double(wide)), b = 20 * pow(1000, Double(i + 1) / Double(wide))
                let lo = max(1, Int(a / m.sampleRate * Double(HarmonicMeter.size))), hi = min(HarmonicMeter.size / 2 - 1, max(lo, Int(b / m.sampleRate * Double(HarmonicMeter.size))))
                guard lo <= hi else { continue }
                area.addLine(to: CGPoint(x: x(a), y: y((lo...hi).map { spectrum.db($0) }.max() ?? -90)))
            }
            area.addLine(to: CGPoint(x: r.maxX, y: r.maxY - 12)); area.closeSubpath()
            ctx.fill(area, with: .linearGradient(Gradient(colors: [blue.opacity(0.8), blue.opacity(0.15)]), startPoint: CGPoint(x: 0, y: r.minY), endPoint: CGPoint(x: 0, y: r.maxY)))
            if read {
                for (i, db) in levels.enumerated() where db > -72 && Double(i + 1) * m.hz < 20000 {
                    say("\(i + 1)", CGPoint(x: x(Double(i + 1) * m.hz), y: max(r.minY + 5, y(db) - 7)), 9, .white, anchor: .center)
                }
            }
        }
    }
}

/// WAVES in a window of its own: it can stand beside Puls or on another display while the synth is played.
final class WavesWindow: NSObject, NSWindowDelegate {
    static let shared = WavesWindow()
    private var window: NSWindow?

    func open(_ instrument: Int) {
        AppModel.shared.wavesOf = instrument
        if let window { window.orderFront(nil); return }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1240, height: 780),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        w.title = "Puls — Waves"
        w.isReleasedWhenClosed = false
        w.backgroundColor = NSColor(white: 0.05, alpha: 1)
        w.appearance = NSAppearance(named: .darkAqua)
        w.contentMinSize = NSSize(width: 900, height: 600)
        w.delegate = self
        w.contentView = NSHostingView(rootView: WavesView().environment(AppModel.shared).preferredColorScheme(.dark))
        w.center()
        // The keyboard stays with Puls: the keys go on playing.
        w.orderFront(nil)
        window = w
    }

    func windowWillClose(_ notification: Notification) { window?.contentView = nil; window = nil }
}
