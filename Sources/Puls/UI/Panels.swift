import SwiftUI

extension StripModel: Identifiable { var id: Int { index } }
extension FXSlotModel: Identifiable { var id: ObjectIdentifier { ObjectIdentifier(self) } }

// MARK: Mixer

struct StripView: View {
    let strip: StripModel

    var body: some View {
        let _ = Debug.changes ? Self._printChanges() : ()
        VStack(spacing: 3) {
            Text(strip.name).font(Theme.label(10)).foregroundStyle(strip.zone.color)
            Knob(param: strip.gain, size: 28)
            Knob(param: strip.hi, size: 28)
            Knob(param: strip.mid, size: 28)
            Knob(param: strip.lo, size: 28)
            Knob(param: strip.filter, size: 28)
            VStack(spacing: 2) {
                HStack(spacing: 2) {
                    Pad(trigger: strip.fxButtons[0], label: "FX1")
                    Pad(trigger: strip.fxButtons[1], label: "FX2")
                }
                HStack(spacing: 2) {
                    Pad(trigger: strip.fxButtons[2], label: "FX3")
                    Pad(trigger: strip.fxButtons[3], label: "FX4")
                }
            }
            .frame(height: 34)
            Pad(trigger: strip.cue, symbol: "headphones", tint: .white).frame(height: 19)
            HStack(spacing: 5) {
                VFader(param: strip.fader).frame(width: 26)
                Meter(level: { strip.strip.peak }, color: strip.zone.color).frame(width: 6)
            }
            .frame(maxHeight: .infinity)
            Segments(options: ["A", "•", "B"], selected: strip.xfSide + 1, tint: Zone.mixer.color) { strip.setSide($0 - 1) }
                .frame(height: 17)
                .help("Crossfader tarafı")
        }
    }
}

struct MixerView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let _ = Debug.changes ? Self._printChanges() : ()
        Panel("MIXER", .mixer) {
            VStack(spacing: 8) {
                HStack(alignment: .top, spacing: 6) {
                    // The pads sit between the synth and the input, where they are on the surface below.
                    ForEach([0, 1, 2, 4, 3], id: \.self) { StripView(strip: app.strips[$0]).boxed() }
                    Rectangle().fill(Theme.stroke).frame(width: 1)
                    masterColumn.boxed().frame(width: 54)
                }
                HStack(spacing: 8) {
                    Text("A").font(Theme.label(12)).foregroundStyle(Zone.deckA.color)
                    HFader(param: app.crossfader).frame(height: 26)
                    Text("B").font(Theme.label(12)).foregroundStyle(Zone.deckB.color)
                }
            }
        }
    }

    private var masterColumn: some View {
        VStack(spacing: 4) {
            Text("MASTER").font(Theme.label(9)).foregroundStyle(Theme.dim)
            Knob(param: app.master, size: 38)
            HStack(spacing: 3) {
                Meter(level: { app.mixer.masterPeakL }, color: .green).frame(width: 9)
                Meter(level: { app.mixer.masterPeakR }, color: .green).frame(width: 9)
            }
            .frame(maxHeight: .infinity)
            Island { TimelineView(.animation(minimumInterval: 0.1)) { timeline in
                Canvas { ctx, size in
                    // Reading the time is what makes this drawing new each tick: without it the system takes
                    // the canvas for unchanged and never draws it again.
                    _ = timeline.date
                    let on = app.mixer.limiting > 0.02
                    ctx.draw(ctx.resolve(Text("LIMIT").font(Theme.label(8)).foregroundStyle(on ? Color.red : Theme.faint)),
                             at: CGPoint(x: size.width / 2, y: size.height / 2))
                }
            } }
            .frame(height: 12)
            Group {
                Knob(param: app.cueMix, size: 30)
                Knob(param: app.cueVolume, size: 30)
            }
            .opacity(app.cueAvailable ? 1 : 0.35)
            .help(app.cueAvailable ? "Kulaklık ön dinleme" : "Ön dinleme için en az 4 çıkışlı ses kartı gerekir")
            Pad(trigger: app.record, label: app.recording ? "● KAYIT" : "REC", tint: .red).frame(height: 22)
        }
    }
}

// MARK: Effects

struct FXUnitView: View {
    /// The units this panel can show; the header switches between them.
    let units: [FXUnitModel]
    @State private var page = 0

    private var unit: FXUnitModel { units[min(page, units.count - 1)] }

    var body: some View {
        let _ = Debug.changes ? Self._printChanges() : ()
        Panel("FX \(unit.index + 1)", unit.zone, trailing: AnyView(
            Segments(options: units.map { "FX \($0.index + 1)" }, selected: page, tint: unit.zone.color) { page = $0 }
                .frame(height: 17)
                .help("Bu panelde hangi efekt ünitesi görünsün")
        )) {
            HStack(spacing: 4) {
                VStack(spacing: 4) {
                    Pad(trigger: unit.power, label: "AÇIK").frame(width: 40, height: 20)
                    Knob(param: unit.mix, size: 32)
                }
                ForEach(unit.slots) { slot in
                    Rectangle().fill(Theme.stroke).frame(width: 1)
                    slotView(slot).boxed()
                }
            }
            .frame(maxWidth: .infinity)
            .id(unit.index)
        }
    }

    private func slotView(_ slot: FXSlotModel) -> some View {
        HStack(spacing: 2) {
            VStack(spacing: 4) {
                Menu {
                    ForEach(FXType.allCases, id: \.rawValue) { t in
                        Button(t.name) { slot.setType(t) }
                    }
                } label: {
                    Text(slot.type.name).font(Theme.label(9.5)).foregroundStyle(unit.zone.color).lineLimit(1)
                        .frame(maxWidth: .infinity)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(height: 20)
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.well))
                .help("Efekti değiştir")
                Pad(trigger: slot.on, label: "ON").frame(height: 22)
            }
            .frame(width: 60)
            Knob(param: slot.amount, size: 32, label: "AMOUNT")
            Knob(param: slot.param, size: 32, label: slot.type.paramName)
        }
    }
}

// MARK: Synth

struct KeyboardView: View {
    let synth: SynthModel
    static let whiteOffsets = [0, 2, 4, 5, 7, 9, 11]
    static let blackAfter: Set<Int> = [0, 1, 3, 4, 5]
    static let octaves = 2
    /// Computer keys for the middle octave of the on-screen keyboard.
    static let letters: [Int: String] = [0: "A", 1: "W", 2: "S", 3: "E", 4: "D", 5: "F", 6: "T", 7: "G", 8: "Y", 9: "H", 10: "U", 11: "J", 12: "K", 13: "O", 14: "L", 15: "P"]

    private var low: Int { 48 + synth.octave * 12 }
    private var whiteCount: Int { KeyboardView.octaves * 7 + 1 }

    private func note(at p: CGPoint, _ size: CGSize) -> Int {
        let ww = size.width / CGFloat(whiteCount)
        let wi = min(whiteCount - 1, max(0, Int(p.x / ww)))
        if p.y < size.height * 0.6 {
            // Black keys sit on the boundary between two white keys.
            let boundary = Int((p.x / ww).rounded())
            let left = boundary - 1
            if left >= 0, left < whiteCount - 1, KeyboardView.blackAfter.contains(left % 7), abs(p.x - CGFloat(boundary) * ww) < ww * 0.3 {
                return low + (left / 7) * 12 + KeyboardView.whiteOffsets[left % 7] + 1
            }
        }
        return low + (wi / 7) * 12 + KeyboardView.whiteOffsets[wi % 7]
    }

    var body: some View {
        let _ = Debug.changes ? Self._printChanges() : ()
        GeometryReader { geo in
            Island { TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
                Canvas { ctx, size in
                    // Reading the time is what makes this drawing new each tick: without it the system takes
                    // the canvas for unchanged and never draws it again.
                    _ = timeline.date
                    let ww = size.width / CGFloat(whiteCount)
                    let accent = Zone.synth.color
                    let typingBase = 48 + synth.octave * 12
                    for i in 0..<whiteCount {
                        let n = low + (i / 7) * 12 + KeyboardView.whiteOffsets[i % 7]
                        let on = synth.engine.isNoteActive(n)
                        let r = CGRect(x: CGFloat(i) * ww + 1, y: 0, width: ww - 2, height: size.height)
                        ctx.fill(Path(roundedRect: r, cornerRadius: 4), with: .color(on ? accent : Color(white: 0.88)))
                        if i % 7 == 0 {
                            ctx.draw(Text("C\(n / 12 - 1)").font(Theme.label(8)).foregroundStyle(Color.black.opacity(0.55)),
                                     at: CGPoint(x: r.midX, y: size.height - 9))
                        }
                        if let letter = KeyboardView.letters[n - typingBase] {
                            ctx.draw(Text(letter).font(Theme.label(9)).foregroundStyle(Color.black.opacity(0.45)),
                                     at: CGPoint(x: r.midX, y: size.height - 22))
                        }
                    }
                    for i in 0..<(whiteCount - 1) where KeyboardView.blackAfter.contains(i % 7) {
                        let n = low + (i / 7) * 12 + KeyboardView.whiteOffsets[i % 7] + 1
                        let on = synth.engine.isNoteActive(n)
                        let r = CGRect(x: CGFloat(i + 1) * ww - ww * 0.3, y: 0, width: ww * 0.6, height: size.height * 0.6)
                        ctx.fill(Path(roundedRect: r, cornerRadius: 3), with: .color(on ? accent : Color(white: 0.08)))
                        if let letter = KeyboardView.letters[n - typingBase] {
                            ctx.draw(Text(letter).font(Theme.label(8)).foregroundStyle(Color.white.opacity(0.55)),
                                     at: CGPoint(x: r.midX, y: r.maxY - 9))
                        }
                    }
                }
            } }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        let n = note(at: g.location, geo.size)
                        let velocity = Float(min(1, max(0.3, 0.35 + g.location.y / max(1, geo.size.height) * 0.65)))
                        synth.glide(to: n, velocity: velocity)
                    }
                    .onEnded { _ in synth.noteUp(key: SynthModel.pointerKey) }
            )
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                VisualBus.shared.keyboardFrame = frame
            }
            .onChange(of: synth.octave, initial: true) { _, _ in
                VisualBus.shared.keyboardLow = low
                VisualBus.shared.keyboardCount = KeyboardView.octaves * 12 + 1
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

struct SynthView: View {
    let synth: SynthModel

    private func group(_ title: String, _ keys: [String]) -> some View {
        VStack(spacing: 2) {
            Text(title).font(Theme.label(8)).tracking(0.8).foregroundStyle(Theme.faint)
            HStack(spacing: 2) {
                ForEach(keys, id: \.self) { key in
                    if let p = synth.knobs[key] { Knob(param: p, size: 32) }
                }
            }
        }
    }

    var body: some View {
        let _ = Debug.changes ? Self._printChanges() : ()
        Panel("SYNTH + PAD", .synth, trailing: AnyView(HStack(spacing: 8) { KeyboardOwner(); presetMenu })) {
            HStack(spacing: 10) {
                VStack(spacing: 6) {
                    selectors.frame(height: 20)
                    arpRow.frame(height: 20)
                    HStack(alignment: .top, spacing: 8) {
                        group("OSİLATÖR", ["mix", "semi", "detune", "pw", "sub", "noise", "unison", "spread"])
                        Spacer(minLength: 0)
                        group("FİLTRE", ["cutoff", "reso", "env", "key"])
                    }
                    HStack(alignment: .top, spacing: 8) {
                        group("FİLTRE ZARFI", ["fa", "fd", "fs", "fr"])
                        Spacer(minLength: 0)
                        group("SES ZARFI", ["aa", "ad", "as", "ar"])
                        Spacer(minLength: 0)
                        group("LFO", ["lfoRate", "lfoPitch", "lfoCut"])
                        Spacer(minLength: 0)
                        group("ÇIKIŞ", ["glide", "volume"])
                    }
                    KeyboardView(synth: synth).frame(minHeight: 60, maxHeight: .infinity).spot("keyboard")
                }
                Rectangle().fill(Theme.stroke).frame(width: 1)
                PadsView().boxed().frame(width: 248)
            }
        }
    }

    private var presetMenu: some View {
        Menu {
            ForEach(SynthModel.presets.indices, id: \.self) { i in
                Button(SynthModel.presets[i].name) { synth.apply(preset: i); AppModel.shared.saveSoon() }
            }
        } label: {
            Text(SynthModel.presets[min(synth.preset, SynthModel.presets.count - 1)].name)
                .font(Theme.label(10)).foregroundStyle(Zone.synth.color)
        }
        .menuStyle(.borderlessButton)
        .frame(width: 110, height: 18)
    }

    private var selectors: some View {
        HStack(spacing: 6) {
            Text("OSC 1").font(Theme.label(8.5)).foregroundStyle(Theme.faint).fixedSize()
            Segments(options: SynthModel.waveNames, selected: synth.wave1, tint: Zone.synth.color) { synth.setWave(0, $0) }
            Text("OSC 2").font(Theme.label(8.5)).foregroundStyle(Theme.faint).fixedSize()
            Segments(options: SynthModel.waveNames, selected: synth.wave2, tint: Zone.synth.color) { synth.setWave(1, $0) }
            Spacer(minLength: 4)
            Chip(text: "−") { synth.shiftOctave(-1) }
            Text("OKTAV \(synth.octave >= 0 ? "+" : "")\(synth.octave)").font(Theme.mono(9)).foregroundStyle(Theme.dim).fixedSize()
            Chip(text: "+") { synth.shiftOctave(1) }
        }
    }

    private var arpRow: some View {
        HStack(spacing: 6) {
            Pad(trigger: synth.arp).frame(width: 40)
            Segments(options: SynthModel.arpModes, selected: synth.arpMode, tint: Zone.synth.color) { synth.setArp(mode: $0) }
            Segments(options: Synth.arpNames, selected: synth.arpRate, tint: Zone.synth.color) { synth.setArp(rate: $0) }
            Chip(text: "\(synth.arpOctaves) OKTAV") { synth.setArp(octaves: synth.arpOctaves % 3 + 1) }
            Pad(trigger: synth.latch).frame(width: 52)
            Spacer(minLength: 0)
        }
    }
}

// MARK: Instrument input

struct InputView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let _ = Debug.changes ? Self._printChanges() : ()
        let input = app.input
        Panel("ENSTRÜMAN GİRİŞİ", .input) {
            VStack(spacing: 7) {
                Segments(options: InputKind.allCases.map(\.title), selected: input.kind.rawValue, tint: Zone.input.color) {
                    input.setKind(InputKind(rawValue: $0) ?? .guitar)
                }
                .frame(height: 22)
                HStack(spacing: 4) {
                    Chip(text: input.enabled ? "GİRİŞ AÇIK" : "GİRİŞİ AÇ", on: input.enabled, tint: Zone.input.color) {
                        app.setInputEnabled(!input.enabled)
                    }
                    Pad(trigger: input.monitor, label: "DUY").frame(width: 46)
                        .help("Girişi hoparlöre ver. Mikrofon hoparlöre yakınsa ötme yapar; kulaklıkla aç.")
                    if input.kind != .line {
                        Segments(options: ["1", "2"], selected: min(1, input.source), tint: Zone.input.color) { input.setSource($0) }
                            .help("Enstrümanın takılı olduğu giriş")
                    }
                }
                .frame(height: 22)
                HStack(spacing: 2) {
                    Knob(param: input.trim, size: 28)
                    Knob(param: input.gate, size: 28)
                    Knob(param: input.comp, size: 28)
                    Knob(param: input.drive, size: 28)
                    Knob(param: input.tone, size: 28)
                }
                levelRow.frame(height: 10)
                tuner.frame(maxHeight: .infinity)
                if !input.message.isEmpty {
                    Text(input.message).font(Theme.label(9)).foregroundStyle(Theme.dim).lineLimit(2).multilineTextAlignment(.center)
                }
            }
        }
    }

    private var levelRow: some View {
        Island { TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
            Canvas { ctx, size in
                // Reading the time is what makes this drawing new each tick: without it the system takes
                // the canvas for unchanged and never draws it again.
                _ = timeline.date
                let db = linToDb(app.input.strip.level)
                let v = CGFloat(min(1, max(0, (db + 54) / 54)))
                ctx.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 3), with: .color(Theme.well))
                ctx.fill(Path(roundedRect: CGRect(x: 0, y: 0, width: size.width * v, height: size.height), cornerRadius: 3),
                         with: .color(db > -3 ? .red : Zone.input.color))
                let gr = CGFloat(min(1, -app.input.strip.reduction / 18))
                if gr > 0.01 {
                    ctx.fill(Path(CGRect(x: size.width * (1 - gr), y: size.height - 3, width: size.width * gr, height: 3)), with: .color(.yellow))
                }
            }
        } }
    }

    /// The tuner listens only while the input is open, and draws in a canvas.
    private var tuner: some View {
        Island { TimelineView(.periodic(from: .now, by: app.input.enabled ? 0.1 : 2)) { timeline in
            Canvas { ctx, size in
                // Reading the time is what makes this drawing new each tick: without it the system takes
                // the canvas for unchanged and never draws it again.
                _ = timeline.date
                let reading = app.input.enabled ? PitchDetector.detect(ring: app.input.strip.tunerRing, sr: Float(app.mixer.sr)) : nil
                let inTune = reading.map { abs($0.cents) < 5 } ?? false
                let midY = size.height / 2
                let note = Text(reading?.note ?? "—").font(.system(size: 26, weight: .bold, design: .rounded))
                    .foregroundStyle(inTune ? Color.green : Theme.text)
                ctx.draw(ctx.resolve(note), at: CGPoint(x: size.width / 2 - 8, y: midY - 12), anchor: .trailing)
                let cents = Text(reading.map { String(format: "%+.0f cent", $0.cents) } ?? "akort").font(Theme.mono(10)).foregroundStyle(Theme.dim)
                ctx.draw(ctx.resolve(cents), at: CGPoint(x: size.width / 2, y: midY - 8), anchor: .leading)
                let bar = CGRect(x: 0, y: midY + 12, width: size.width, height: 10)
                ctx.fill(Path(roundedRect: bar, cornerRadius: 5), with: .color(Theme.well))
                ctx.fill(Path(CGRect(x: bar.midX, y: bar.minY, width: 1, height: bar.height)), with: .color(Color.white.opacity(0.4)))
                if let r = reading {
                    let x = (CGFloat(min(50, max(-50, r.cents))) / 100 + 0.5) * (size.width - 10)
                    ctx.fill(Path(ellipseIn: CGRect(x: x, y: bar.minY, width: 10, height: 10)), with: .color(inTune ? Color.green : Zone.input.color))
                }
            }
        } }
    }
}

/// Says where the computer keyboard goes right now: to the synth, or into a text field.
struct KeyboardOwner: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Text(app.typing ? "KLAVYE: YAZI · Esc ile synth'e dön" : "KLAVYE: SYNTH")
            .font(Theme.label(8.5))
            .foregroundStyle(app.typing ? Color.orange : Zone.synth.color.opacity(0.8))
            .lineLimit(1)
            .fixedSize()
            .help("A S D F G H J K L beyaz tuşlar, W E T Y U O P siyah tuşlar, Z ve X oktav. Bir yazı alanındayken Esc ya da dışarı tık klavyeyi synth'e geri verir.")
    }
}
