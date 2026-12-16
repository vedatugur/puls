import SwiftUI

/// The 4×4 pads. Pad 1 is bottom-left, as on a drum machine; in step mode the grid reads
/// like text instead, step 1 at the top left.
struct PadsView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let _ = Debug.changes ? Self._printChanges() : ()
        let pads = app.pads
        VStack(spacing: 5) {
            Segments(options: PadsModel.Mode.shown.map(\.title), selected: PadsModel.Mode.shown.firstIndex(of: pads.mode) ?? 0, tint: Zone.pads.color) {
                pads.mode = PadsModel.Mode.shown[$0]
                app.saveSoon()
            }
            .frame(height: 20)
            let _ = pads.kitVersion
            HStack(spacing: 6) {
                Text(pads.mode.hint).font(.system(size: 9.5, weight: .medium)).foregroundStyle(Theme.dim).lineLimit(1).minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if pads.mode == .drum {
                    // The whole kit at once; a single pad is changed from its own menu.
                    Menu {
                        ForEach(DrumKit.kits.indices, id: \.self) { i in
                            Button((pads.kit == i ? "✓ " : "   ") + DrumKit.kits[i].name + "  —  " + DrumKit.kits[i].hint) { pads.setKit(i) }
                        }
                    } label: { MenuChip(text: "KIT: " + pads.kitName.uppercased()) }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                        .help("Replace all the drum sounds with a ready-made kit. Sounds you loaded yourself stay.")
                    OutPicker(out: app.routes[Mixer.routeDrums]) { app.setRoute(Mixer.routeDrums, to: $0) }
                }
            }
            .frame(height: 16)
            controls.boxed().frame(height: 22)
            // The pads are drawn in one canvas: redrawing it costs no layout. The hit areas
            // on top never change, so the thirty redraws a second stay cheap.
            ZStack {
                Drawn(fps: 30) { ctx, size, now in PadsView.draw(&ctx, size, pads, now.timeIntervalSinceReferenceDate) }
                VStack(spacing: PadsView.gap) {
                    ForEach(0..<4, id: \.self) { row in
                        HStack(spacing: PadsView.gap) {
                            ForEach(0..<4, id: \.self) { col in
                                PadCell(pad: (3 - row) * 4 + col)
                            }
                        }
                    }
                }
            }
            .spot("pads")
        }
    }

    static let gap: CGFloat = 4

    static func draw(_ ctx: inout GraphicsContext, _ size: CGSize, _ pads: PadsModel, _ now: Double) {
        let w = (size.width - gap * 3) / 4, h = (size.height - gap * 3) / 4
        let drums = pads.drums
        let steps = pads.mode == .steps
        // In step mode the grid shows the bar the playhead is in, so a longer pattern can be followed.
        let length = max(16, drums.length(drums.editPattern))
        let playing = pads.running && drums.pattern == drums.editPattern
        let bar = pads.stepBar
        let step = playing ? drums.currentStep % 16 : -1
        for row in 0..<4 {
            for col in 0..<4 {
                let pad = (3 - row) * 4 + col
                let rect = CGRect(x: CGFloat(col) * (w + gap), y: CGFloat(row) * (h + gap), width: w, height: h)
                let color = pads.color(pad)
                let number = row * 4 + col
                let at = min(length - 1, bar * 16 + number)
                let lit = steps ? drums.step(pads.selected, at) > 0 : pads.lit(pad)
                let glow = pads.glow(pad, now: now)
                let playhead = steps && step == number
                let base: Double = lit ? 0.78 : (steps && col == 0 ? 0.2 : 0.12)
                let enabled = pads.enabled(pad)
                let shape = Path(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 9, style: .continuous)
                // A pad is a rubber key lit from above: brighter towards the top, a light rim along the
                // top edge, a gloss across the upper half when it is lit.
                let level = min(1, base + glow * 0.8 + (playhead ? 0.18 : 0))
                ctx.fill(shape, with: .linearGradient(Gradient(colors: [color.opacity(min(1, level * 1.18 + 0.05)), color.opacity(level * 0.8)]),
                                                      startPoint: CGPoint(x: rect.midX, y: rect.minY), endPoint: CGPoint(x: rect.midX, y: rect.maxY)))
                ctx.fill(shape, with: .linearGradient(Gradient(colors: [Color.white.opacity(level > 0.5 ? 0.3 : 0.07), .clear]),
                                                      startPoint: CGPoint(x: rect.midX, y: rect.minY), endPoint: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.55)))
                ctx.stroke(shape, with: playhead ? .color(Color.white)
                           : .linearGradient(Gradient(colors: [Color.white.opacity(enabled ? 0.45 : 0.12), color.opacity(enabled ? 0.7 : 0.2)]),
                                             startPoint: CGPoint(x: rect.midX, y: rect.minY), endPoint: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.5)),
                           lineWidth: playhead ? 2.5 : 1)
                let bright = lit || glow > 0.45
                let ink = bright ? Color.black : Theme.text.opacity(enabled ? 1 : 0.3)
                if steps {
                    // The step's number, and under it a dot for every other sound that plays on this step:
                    // the whole beat can be read without leaving the pads.
                    ctx.draw(ctx.resolve(Text("\(number + 1)").font(Theme.mono(11, .bold)).foregroundStyle(ink)),
                             at: CGPoint(x: rect.minX + 7, y: rect.minY + 6), anchor: .topLeading)
                    var x = rect.minX + 7
                    for other in (0..<DrumMachine.padCount).reversed() where other != pads.selected && drums.step(other, at) > 0 {
                        guard x + 6 <= rect.maxX - 4 else { break }
                        let dot = CGRect(x: x, y: rect.maxY - 11, width: 5, height: 5)
                        ctx.fill(Path(ellipseIn: dot), with: .color(PadsView.families[DrumKit.family(other)].opacity(bright ? 1 : 0.85)))
                        if bright { ctx.stroke(Path(ellipseIn: dot), with: .color(.black.opacity(0.5)), lineWidth: 0.5) }
                        x += 7
                    }
                } else {
                    // On the effects face every pad says which unit it belongs to.
                    if pads.mode == .fx {
                        ctx.draw(ctx.resolve(Text("FX \(pad / 4 + 1)").font(Theme.mono(8.5, .bold)).foregroundStyle(ink.opacity(0.75))),
                                 at: CGPoint(x: rect.minX + 6, y: rect.minY + 5), anchor: .topLeading)
                    }
                    // A sound that is not the plain one says which character it has.
                    if pads.mode == .drum, pads.custom[pad].isEmpty, drums.variants[pad] != 0 {
                        ctx.draw(ctx.resolve(Text(DrumKit.variants[drums.variants[pad]]).font(Theme.label(8)).foregroundStyle(ink.opacity(0.7))),
                                 at: CGPoint(x: rect.minX + 6, y: rect.minY + 5), anchor: .topLeading)
                    }
                    // In drum mode the sound the step view edits wears a ring.
                    if pads.mode == .drum, pad == pads.selected {
                        ctx.stroke(Path(roundedRect: rect.insetBy(dx: 3, dy: 3), cornerRadius: 7, style: .continuous), with: .color(.white.opacity(0.55)), lineWidth: 1)
                    }
                    let text = Text(pads.label(pad)).font(Theme.label(9.5)).foregroundStyle(ink)
                    ctx.draw(ctx.resolve(text), in: CGRect(x: rect.minX + 6, y: rect.maxY - 27, width: rect.width - 9, height: 23))
                }
            }
        }
    }

    static var families: [Color] { Theme.families }

    @ViewBuilder private var controls: some View {
        let pads = app.pads
        HStack(spacing: 4) {
            if pads.mode == .fx {
                // Nothing here plays: the row holds what is useful on this face instead.
                Chip(text: "ALL OFF") {
                    for unit in app.fx.indices { for slot in 0..<3 { app.setSlot(unit, slot, on: false) } }
                }
                .fixedSize().help("Switch off every effect in the four units")
                Text("settings are in the FX panels").font(.system(size: 9.5, weight: .medium)).foregroundStyle(Theme.faint).lineLimit(1)
                Spacer(minLength: 0)
            } else if pads.mode == .stage {
                Text("MORPH").font(Theme.label(8.5)).foregroundStyle(Theme.faint)
                Segments(options: ["0", "1", "2", "4", "8", "16"], selected: [0, 1, 2, 4, 8, 16].firstIndex(of: Int(app.snapshots.morphBeats)) ?? 2, tint: .white) {
                    app.snapshots.morphBeats = Double([0, 1, 2, 4, 8, 16][$0])
                }
                .help("How many beats a change of snapshot takes: 0 at once, 8 gliding over two bars")
                Text("beats").font(.system(size: 9.5, weight: .medium)).foregroundStyle(Theme.faint)
            } else if pads.mode == .notes {
                // Which instrument the pads play, where the bottom-left pad starts, and the scale they climb.
                Menu {
                    ForEach(app.instruments) { instrument in
                        Button((instrument.index == pads.noteInstrument.index ? "✓ " : "   ") + instrument.name) { pads.noteTarget = instrument.index; app.saveSoon() }
                    }
                } label: {
                    Text("→ " + pads.noteInstrument.name + " ▾").font(Theme.label(9.5)).foregroundStyle(.black).lineLimit(1).minimumScaleFactor(0.7)
                        .padding(.horizontal, 6).frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Zone.synth.color)).contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                .help("The instrument the pads play. Each instrument has its own sound and its own out (ROUTING tab).")
                Chip(text: "−") { pads.noteRoot = max(0, pads.noteRoot - 12); app.saveSoon() }.frame(width: 22).help("An octave down")
                Menu {
                    ForEach(0..<12, id: \.self) { n in
                        Button(((pads.noteRoot % 12) == n ? "✓ " : "   ") + PadsModel.noteNames[n]) { pads.noteRoot = pads.noteRoot / 12 * 12 + n; app.saveSoon() }
                    }
                } label: {
                    Text(PadsModel.noteName(pads.noteRoot) + " ▾").font(Theme.label(9.5)).foregroundStyle(Theme.text)
                        .padding(.horizontal, 5).frame(maxHeight: .infinity).background(KeyFace()).contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .help("The note of the bottom-left pad: the scale starts here")
                Chip(text: "+") { pads.noteRoot = min(96, pads.noteRoot + 12); app.saveSoon() }.frame(width: 22).help("An octave up")
                Menu {
                    ForEach(PadsModel.scales.indices, id: \.self) { i in
                        Button((pads.noteScale == i ? "✓ " : "   ") + PadsModel.scales[i].name) { pads.noteScale = i; app.saveSoon() }
                    }
                } label: {
                    Text(PadsModel.scales[pads.noteScale].name + " ▾").font(Theme.label(9.5)).foregroundStyle(Theme.text).lineLimit(1)
                        .padding(.horizontal, 5).frame(maxHeight: .infinity).background(KeyFace()).contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .help("The scale the pads climb: every pad is in key. White pads are the scale's first note.")
            } else {
            Pad(trigger: pads.run, label: pads.running ? "■ STOP" : "▶ PLAY").frame(width: 50)
                .help("Run or stop the sequencer; it takes its tempo from the playing deck")
            if pads.mode == .steps {
                Chip(text: "◀") { pads.selectSound(-1) }.frame(width: 22).help("Previous sound")
                // The sound whose steps are shown; press it to give that sound another character.
                Menu {
                    ForEach(DrumKit.variants.indices, id: \.self) { v in
                        Button((pads.variants[pads.selected] == v ? "✓ " : "   ") + DrumKit.variants[v]) { pads.setVariant(pads.selected, v) }
                    }
                } label: {
                    Text(DrumKit.names[pads.selected] + (pads.variants[pads.selected] == 0 ? "" : " · " + DrumKit.variants[pads.variants[pads.selected]]) + " ▾")
                        .font(.system(size: 10.5, weight: .heavy, design: .rounded)).foregroundStyle(.black).lineLimit(1)
                        .minimumScaleFactor(0.6).frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(RoundedRectangle(cornerRadius: 6).fill(pads.color(0)))
                        .contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                .help("The sound whose steps are shown. Click: pick this sound's character (Classic, Deep, Bright, Hard, Short, Metallic)")
                Chip(text: "▶") { pads.selectSound(1) }.frame(width: 22).help("Next sound")
                Chip(text: "CLEAR") { pads.clear(pads.selected) }.fixedSize().help("Clear this sound's steps")
                Chip(text: "BIG ↗", tint: Zone.pads.color) { app.seq.open = true }.fixedSize()
                    .help("See all the sounds and the synth notes on one screen: opens the sequencer")
            } else {
                Chip(text: "REPEAT", on: pads.repeatOn, tint: Zone.pads.color) { pads.setRepeat(on: !pads.repeatOn) }
                    .help("On, a drum pad held down repeats in time with the tempo")
                Segments(options: PadsModel.repeatNames, selected: pads.repeatRate, tint: .white) { pads.setRepeat(rate: $0) }
                    .help("How fast it repeats")
            }
            }
        }
    }
}

/// The pads as a block of their own.
/// A keypad block: sixteen pads that hold the notes of one instrument, in a scale.
struct KeypadBlock: View {
    let pad: KeypadModel
    @Environment(AppModel.self) private var app
    private final class Shown { var rect: CGRect = .zero }
    @State private var shown = Shown()

    private func index(at point: CGPoint) -> Int? {
        let r = shown.rect
        guard r.width > 1, r.contains(point) else { return nil }
        let col = min(3, Int((point.x - r.minX) / r.width * 4)), row = min(3, Int((point.y - r.minY) / r.height * 4))
        return (3 - row) * 4 + col
    }

    var body: some View {
        Panel("KEYPAD \(pad.index + 1)", .pads) {
            VStack(spacing: 5) {
                HStack(spacing: 4) {
                    Menu {
                        ForEach(app.instruments) { instrument in
                            Button((instrument.index == pad.instrument.index ? "✓ " : "   ") + instrument.name) { pad.releaseAll(); pad.target = instrument.index; app.saveSoon() }
                        }
                    } label: {
                        Text("→ " + pad.instrument.name + " ▾").font(Theme.label(9.5)).foregroundStyle(.black).lineLimit(1).minimumScaleFactor(0.7)
                            .padding(.horizontal, 6).frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Zone.synth.color)).contentShape(Rectangle())
                    }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                    .help("The instrument these pads play")
                    Chip(text: "−") { pad.releaseAll(); pad.root = max(0, pad.root - 12); app.saveSoon() }.frame(width: 22).help("An octave down")
                    Menu {
                        ForEach(0..<12, id: \.self) { n in
                            Button(((pad.root % 12) == n ? "✓ " : "   ") + PadsModel.noteNames[n]) { pad.releaseAll(); pad.root = pad.root / 12 * 12 + n; app.saveSoon() }
                        }
                    } label: {
                        Text(PadsModel.noteName(pad.root) + " ▾").font(Theme.label(9.5)).foregroundStyle(Theme.text)
                            .padding(.horizontal, 5).frame(maxHeight: .infinity).background(KeyFace()).contentShape(Rectangle())
                    }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    .help("The note of the bottom-left pad")
                    Chip(text: "+") { pad.releaseAll(); pad.root = min(96, pad.root + 12); app.saveSoon() }.frame(width: 22).help("An octave up")
                    Menu {
                        ForEach(PadsModel.scales.indices, id: \.self) { i in
                            Button((pad.scale == i ? "✓ " : "   ") + PadsModel.scales[i].name) { pad.releaseAll(); pad.scale = i; app.saveSoon() }
                        }
                    } label: {
                        Text(PadsModel.scales[pad.scale].name + " ▾").font(Theme.label(9.5)).foregroundStyle(Theme.text).lineLimit(1)
                            .padding(.horizontal, 5).frame(maxHeight: .infinity).background(KeyFace()).contentShape(Rectangle())
                    }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    .help("The scale the pads climb: every pad is in key")
                }
                .frame(height: 22)
                Drawn(fps: 30) { ctx, size, _ in
                    let gap = PadsView.gap
                    let w = (size.width - gap * 3) / 4, h = (size.height - gap * 3) / 4
                    for row in 0..<4 {
                        for col in 0..<4 {
                            let i = (3 - row) * 4 + col
                            let rect = CGRect(x: CGFloat(col) * (w + gap), y: CGFloat(row) * (h + gap), width: w, height: h)
                            let note = pad.note(of: i)
                            let color = (note - pad.root) % 12 == 0 ? Color.white : Zone.synth.color
                            let level: Double = pad.lit(i) ? 0.85 : 0.14
                            let shape = Path(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 9, style: .continuous)
                            ctx.fill(shape, with: .linearGradient(Gradient(colors: [color.opacity(min(1, level * 1.18 + 0.05)), color.opacity(level * 0.8)]),
                                                                  startPoint: CGPoint(x: rect.midX, y: rect.minY), endPoint: CGPoint(x: rect.midX, y: rect.maxY)))
                            ctx.stroke(shape, with: .color(color.opacity(0.6)), lineWidth: 1)
                            ctx.draw(ctx.resolve(Text(PadsModel.noteName(note)).font(Theme.label(9.5)).foregroundStyle(level > 0.5 ? Color.black : Theme.text)),
                                     at: CGPoint(x: rect.minX + 7, y: rect.maxY - 12), anchor: .leading)
                        }
                    }
                }
                .overlay {
                    Island(touch: Touch(down: { p, _, _ in if let i = index(at: p) { pad.press(i) } },
                                        move: { p in if let i = index(at: p) { pad.press(i) } },
                                        up: { _ in pad.releaseAll() })) { Color.clear }
                }
                .modifier(Placed(key: "s.keypad\(pad.index)", set: { shown.rect = $0; Spots.shared.frames["keypad\(pad.index)"] = $0 }, clear: { Spots.shared.frames["keypad\(pad.index)"] = nil }))
            }
        }
    }
}

struct PadsPanel: View {
    var body: some View {
        Panel("PAD", .pads) { PadsView() }
    }
}

/// The part of a pad that takes the hand: presses, drops, MIDI learn. It draws nothing.
struct PadCell: View {
    let pad: Int
    @Environment(AppModel.self) private var app
    @State private var down = false

    var body: some View {
        let _ = Debug.changes ? Self._printChanges() : ()
        let pads = app.pads
        Color.clear
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        guard !down else { return }
                        down = true
                        // Hit lower on the pad to play harder.
                        let t = pads.triggers[pad]
                        t.velocity = Float(min(1, max(0.35, 0.4 + g.location.y / max(1, t.frame.height) * 0.65)))
                        t.press()
                    }
                    .onEnded { _ in
                        down = false
                        pads.triggers[pad].release()
                    }
            )
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { pads.triggers[pad].frame = $0 }
            .modifier(Learnable(id: pads.triggers[pad].id))
            .dropDestination(for: URL.self) { urls, _ in
                guard pads.mode == .drum, let url = urls.first else { return false }
                pads.load(url, on: pad)
                return true
            }
            .contextMenu {
                if pads.mode == .drum {
                    if pads.custom[pad].isEmpty {
                        Text(DrumKit.names[pad] + ": character")
                        ForEach(DrumKit.variants.indices, id: \.self) { v in
                            Button((pads.variants[pad] == v ? "✓ " : "   ") + DrumKit.variants[v]) { pads.setVariant(pad, v) }
                        }
                    } else {
                        Button("Remove my own sound and go back to the built-in one") { pads.resetSound(pad) }
                    }
                }
            }
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Pad \(pad + 1)")
            .accessibilityAction {
                pads.triggers[pad].press()
                pads.triggers[pad].release()
            }
    }
}
