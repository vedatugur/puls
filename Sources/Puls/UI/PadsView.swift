import SwiftUI

/// The 4×4 pads. Pad 1 is bottom-left, as on a drum machine; in step mode the grid reads
/// like text instead, step 1 at the top left.
struct PadsView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let _ = Debug.changes ? Self._printChanges() : ()
        let pads = app.pads
        let notesInHand = (pads.mode == .notes || (pads.mode == .split && !pads.splitFX)) && pads.noteKit == nil
        VStack(spacing: 5) {
            // 1. Where the hand goes: one press takes the pads from the drums to a synth and on. Each
            // target wears its own colour, and so do the pads once they play it.
            let all = pads.targets, at = all.firstIndex(of: pads.target) ?? 0
            // With many instruments the row shows the six around the one in hand.
            let from = all.count <= 7 ? 0 : min(max(0, at - 3), all.count - 7)
            HStack(spacing: 3) {
                Pad(trigger: pads.prevTarget, label: "◀").frame(width: 15).help("The pads go to the previous target. MIDI learn gives this to a button.")
                ForEach(Array(all[from..<min(all.count, from + 7)].enumerated()), id: \.offset) { _, target in
                    let tint = PadsView.tint(target)
                    // A key of its own, with almost no margin: seven names have to be read in a narrow block.
                    let on = target == pads.target
                    Button { pads.go(to: target) } label: {
                        Text(all.count > 5 ? PadsView.short(pads.name(of: target)) : pads.name(of: target))
                            .font(Theme.label(9.5)).lineLimit(1).minimumScaleFactor(0.45).allowsTightening(true)
                            .foregroundStyle(on ? Color.black : Theme.text)
                            .padding(.horizontal, 2).frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(KeyFace(on: on, tint: tint)).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).walkable()
                    .overlay(alignment: .bottom) { if !on { Capsule().fill(tint.opacity(0.85)).frame(height: 2).padding(.horizontal, 4).offset(y: -1.5).allowsHitTesting(false) } }
                    // A target left with latched notes still sounding wears a dot.
                    .overlay(alignment: .topTrailing) { if pads.holds(target) { Circle().fill(Color.white).frame(width: 5, height: 5).offset(x: -2, y: 2).allowsHitTesting(false) } }
                    .accessibilityLabel(pads.name(of: target))
                    .modifier(Learnable(id: "pad.to." + pads.key(target)))
                }
                Pad(trigger: pads.nextTarget, label: "▶").frame(width: 15).help("The pads go to the next target. MIDI learn gives this to a button.")
                PadSetMenu().frame(width: 20)
            }
            .frame(height: 24).spot("pads.plays")
            .help("What the pads play: the drums, an instrument's notes (each pad a note, in key), drums and notes split, the effects, or the stage. One press switches; the block being played wears an orange rim. Each target remembers how you left it.")
            let _ = pads.kitVersion
            // 2. How it is played: a few big keys, each saying what it is set to.
            if pads.mode == .steps {
                HStack(spacing: 6) { if pads.bars > 1 { StepBars(pads: pads) } else { Spacer(minLength: 0) } }.frame(height: 16)
                controls.boxed().frame(height: 22)
            } else if pads.mode == .stage {
                controls.boxed().frame(height: 22)
            } else {
                PadPlayRow().frame(height: 32).spot("pads.play")
                // One line that says what a press does here; beside it, the quick changes of the target in hand:
                // the drums' four patterns, or an instrument's four kept moments.
                if pads.mode == .notes, pads.noteKit == nil {
                    // On an instrument the line is its key: the root note and the scale, each a key of its
                    // own that says what it is set to, and the four kept moments beside them.
                    // In a narrow block the line is drawn short (no step keys, no titles, no KEEP menu), so
                    // it never asks for more width than the block has and pushes the pads over the next block.
                    if app.listen.shown { ListenRow().boxed().frame(height: 22) } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 4) { PadKey(); Spacer(minLength: 0); PadSnaps() }
                        HStack(spacing: 4) { PadKey(compact: true); Spacer(minLength: 0); PadSnaps(keep: false) }
                    }
                    .boxed().frame(height: 22)
                    .help(pads.mode.hint)
                    }
                } else {
                    HStack(spacing: 3) {
                        // On LOOPS the line says for a moment what a press kept, or why it kept nothing.
                        let note = pads.mode == .loops ? app.seq.loopNote : ""
                        let hint = pads.inputInHand.map { "● records \($0.name), \($0.loopBars) bar\($0.loopBars == 1 ? "" : "s"). The pads play the drums." } ?? (pads.mode == .notes ? "Each pad is a drum of " + pads.noteInstrument.name + ". ● records them on its own track." : pads.mode.hint)
                        Text(note.isEmpty ? hint : note).font(.system(size: 9, weight: .medium)).foregroundStyle(note.isEmpty ? Theme.dim : Color.yellow).lineLimit(1).minimumScaleFactor(0.6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if pads.mode == .drum { GrooveSteps() }
                    }
                    .frame(height: 16)
                }
            }
            // 3. The pads, with the octave beside them when they are notes and a strip to lean on.
            HStack(spacing: 5) {
                if notesInHand { PadOctaves().frame(width: 22) }
                else if pads.mode == .fx { PadUnits().frame(width: 26) }
                // The pads are drawn in one canvas: redrawing it costs no layout. The hit areas
                // on top never change, so the thirty redraws a second stay cheap.
                ZStack {
                    Drawn(fps: 30) { ctx, size, now in
                        PadsView.draw(&ctx, size, pads, now.timeIntervalSinceReferenceDate)
                        if pads.mode == .split { PadsView.divide(&ctx, size) }
                    }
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
                if pads.mode != .steps, pads.mode != .stage, pads.mode != .loops { PadStrip().frame(width: 24).spot("pads.strip") }
            }
        }
    }

    /// A name that fits a narrow key: "SYNTH 2" is "SYN 2", "VIOLIN" is "VIOLI".
    static func short(_ name: String) -> String {
        guard name.count > 5 else { return name }
        let parts = name.split(separator: " ")
        if parts.count > 1, let last = parts.last, Int(last) != nil { return String(parts[0].prefix(3)) + " " + last }
        return String(name.prefix(5))
    }

    /// The colour a target wears in the row, and on the keys that belong to it.
    static func tint(_ target: PadsModel.Target) -> Color {
        switch target {
        case .drums: Zone.pads.color
        case .instrument(let i): AppModel.shared.instrument(i)?.kit != nil ? Zone.pads.color : Zone.synth.color
        case .input: Zone.input.color
        case .loops: Theme.hue(0.13, 0.75)
        case .split: .white
        case .fx: Zone.effects[0].color
        case .stage: Zone.stage.color
        }
    }

    static let gap: CGFloat = 4

    /// What the pads play, as their header says it.
    static func playing(_ pads: PadsModel) -> String {
        if let input = pads.inputInHand { return input.name + " + DRUMS" }
        return switch pads.mode {
        case .drum, .cue: "DRUMS"
        case .steps: "DRUM STEPS"
        case .notes:
            // The instrument and what it sounds with: "SYNTH 3 · Choir Aa".
            pads.noteInstrument.name + (AppModel.shared.plugins.slot(pads.noteInstrument.pluginSlot).flatMap { $0.loaded ? " · " + $0.name : nil } ?? "")
        case .split: "DRUMS + " + (pads.splitFX ? "EFFECTS" : pads.noteInstrument.name)
        case .fx: "EFFECTS"
        case .stage: "STAGE"
        case .loops: "LOOPS"
        }
    }

    static func draw(_ ctx: inout GraphicsContext, _ size: CGSize, _ pads: PadsModel, _ now: Double) {
        let w = (size.width - gap * 3) / 4, h = (size.height - gap * 3) / 4
        let drums = pads.drums
        let steps = pads.mode == .steps
        // In step mode the grid shows one bar of the pattern: the one the performer turned to.
        let length = max(16, drums.length(drums.editPattern))
        let playing = pads.running && drums.pattern == drums.editPattern
        let bar = pads.stepBar
        // The playhead is drawn only while it is in the bar on the pads.
        let step = playing && drums.currentStep / 16 == bar ? drums.currentStep % 16 : -1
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
                    let (face, sound) = pads.part(pad)
                    // A pad that is holding a note says so; a drum shows for a moment how hard it was hit.
                    if face == .drum, pads.drumLatched.contains(sound) {
                        ctx.draw(ctx.resolve(Text("LATCHED").font(Theme.mono(7.5, .bold)).foregroundStyle(Color.black.opacity(0.7))),
                                 at: CGPoint(x: rect.minX + 6, y: rect.minY + 5), anchor: .topLeading)
                    }
                    if face == .notes, pads.holding(pad) {
                        ctx.draw(ctx.resolve(Text(pads.latch ? "LATCHED" : "HELD").font(Theme.mono(7.5, .bold)).foregroundStyle(Color.black.opacity(0.7))),
                                 at: CGPoint(x: rect.minX + 6, y: rect.minY + 5), anchor: .topLeading)
                    }
                    if face == .drum, glow > 0.03, pads.lastHit[sound] > 0 {
                        let tall = (rect.height - 12) * CGFloat(min(1, pads.lastHit[sound]))
                        ctx.fill(Path(roundedRect: CGRect(x: rect.maxX - 7, y: rect.maxY - 6 - tall, width: 3, height: tall), cornerRadius: 1.5), with: .color(Color.white.opacity(0.85 * glow)))
                    }
                    if face == .fx {
                        // An effect pad says whether it is on, shows how much of it there is, and the one
                        // the strip turns wears a ring. Its unit is named once, at the left of its row.
                        let unit = sound / 4, slot = sound % 4, app = AppModel.shared
                        if pads.mode != .fx {
                            ctx.draw(ctx.resolve(Text("FX \(unit + 1)").font(Theme.mono(8, .bold)).foregroundStyle(ink.opacity(0.7))),
                                     at: CGPoint(x: rect.maxX - 6, y: rect.minY + 5), anchor: .topTrailing)
                        }
                        ctx.draw(ctx.resolve(Text(lit ? "ON" : "off").font(Theme.mono(8, .bold)).foregroundStyle(ink.opacity(lit ? 0.85 : 0.45))),
                                 at: CGPoint(x: rect.minX + 6, y: rect.minY + 5), anchor: .topLeading)
                        if unit < app.fx.count, slot < 3 {
                            let amount = CGFloat(app.fx[unit].slots[slot].amount.value)
                            let track = CGRect(x: rect.minX + 6, y: rect.maxY - 7, width: rect.width - 12, height: 3)
                            ctx.fill(Path(roundedRect: track, cornerRadius: 1.5), with: .color((bright ? Color.black : Color.white).opacity(0.18)))
                            ctx.fill(Path(roundedRect: CGRect(x: track.minX, y: track.minY, width: track.width * amount, height: 3), cornerRadius: 1.5),
                                     with: .color(bright ? Color.black.opacity(0.7) : color))
                            if sound == pads.fxFocus {
                                ctx.stroke(Path(roundedRect: rect.insetBy(dx: 3, dy: 3), cornerRadius: 7, style: .continuous), with: .color(.white.opacity(0.8)), lineWidth: 1.5)
                            }
                        }
                    }
                    // A sound that is not the plain one says which character it has.
                    if face == .drum, pads.custom[sound].isEmpty, drums.variants[sound] != 0 {
                        ctx.draw(ctx.resolve(Text(DrumKit.variants[drums.variants[sound]]).font(Theme.label(8)).foregroundStyle(ink.opacity(0.7))),
                                 at: CGPoint(x: rect.minX + 6, y: rect.minY + 5), anchor: .topLeading)
                    }
                    // In drum mode the sound the step view edits wears a ring.
                    if face == .drum, sound == pads.selected {
                        ctx.stroke(Path(roundedRect: rect.insetBy(dx: 3, dy: 3), cornerRadius: 7, style: .continuous), with: .color(.white.opacity(0.55)), lineWidth: 1)
                    }
                    // On a narrow pad the name is set a little smaller, so FLANGER and OPEN HAT are read whole.
                    let name = pads.label(pad)
                    let text = Text(name).font(Theme.label(w < 64 ? (name.count > 6 ? 7 : 8) : 9.5)).foregroundStyle(ink)
                    ctx.draw(ctx.resolve(text), in: CGRect(x: rect.minX + 6, y: rect.maxY - (face == .fx ? 33 : 27), width: rect.width - 9, height: 23))
                }
            }
        }
    }

    static var families: [Color] { Theme.families }

    /// The line across the split face: drums under it, notes or effects over it.
    static func divide(_ ctx: inout GraphicsContext, _ size: CGSize) {
        let y = size.height / 2
        ctx.fill(Path(roundedRect: CGRect(x: 0, y: y - 1, width: size.width, height: 2), cornerRadius: 1), with: .color(.white.opacity(0.55)))
    }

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
            } else if pads.mode == .notes || pads.mode == .split {
                // Where the bottom-left pad starts and the scale the pads climb. The instrument is picked
                // in the header; on the split face this row also picks what the top rows play.
                let effects = pads.mode == .split && pads.splitFX
                if pads.mode == .notes {
                    // With REPEAT on: how much of each beat the note sounds. Short pulses, or notes that run together.
                    Menu {
                        ForEach(PadsModel.gates, id: \.self) { gate in
                            Button((pads.noteGate == gate ? "✓ " : "   ") + (gate >= 1 ? "Full: the notes run together" : "\(Int(gate * 100))% of the way to the next note")) { pads.noteGate = gate; app.saveSoon() }
                        }
                    } label: { MenuChip(text: "GATE " + (pads.noteGate >= 1 ? "FULL" : "\(Int(pads.noteGate * 100))%")) }
                        .menuStyle(.button).buttonStyle(.plain).walkable().menuIndicator(.hidden).fixedSize().spot("pads.gate")
                        .help("With REPEAT on, how long each repeated note lasts: a short pulse or a long one. LATCH and REPEAT together keep a note pulsing in time after you let go.")
                    Spacer(minLength: 0)
                }
                if pads.mode == .split { Menu {
                    ForEach(app.instruments) { instrument in
                        Button((!effects && instrument.index == pads.noteInstrument.index ? "✓ " : "   ") + instrument.name) {
                            pads.releaseAll(); pads.splitFX = false; pads.noteTarget = instrument.index; app.saveSoon()
                        }
                    }
                    if pads.mode == .split {
                        Divider()
                        Button((effects ? "✓ " : "   ") + "Effects: FX 1 and FX 2") { pads.releaseAll(); pads.splitFX = true; app.saveSoon() }
                    }
                } label: {
                    Text((pads.mode == .split ? "TOP → " : "→ ") + (effects ? "EFFECTS" : pads.noteInstrument.name) + " ▾").font(Theme.label(9.5)).foregroundStyle(.black).lineLimit(1).minimumScaleFactor(0.7)
                        .padding(.horizontal, 6).frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Zone.synth.color)).contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain).walkable().menuIndicator(.hidden)
                .help("What the top two rows play: an instrument's notes, or the effects. The bottom two rows are always the drums.")
                .spot("pads.target")
                }
                Chip(text: "−") { pads.noteRoot = max(0, pads.noteRoot - 12); app.saveSoon() }.frame(width: 22).help("An octave down")
                Menu {
                    ForEach(0..<12, id: \.self) { n in
                        Button(((pads.noteRoot % 12) == n ? "✓ " : "   ") + PadsModel.noteNames[n]) { pads.noteRoot = pads.noteRoot / 12 * 12 + n; app.saveSoon() }
                    }
                } label: {
                    Text(PadsModel.noteName(pads.noteRoot) + " ▾").font(Theme.label(9.5)).foregroundStyle(Theme.text)
                        .padding(.horizontal, 5).frame(maxHeight: .infinity).background(KeyFace()).contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain).walkable().menuIndicator(.hidden).fixedSize()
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
                .menuStyle(.button).buttonStyle(.plain).walkable().menuIndicator(.hidden).fixedSize()
                .help("The scale the pads climb: every pad is in key. White pads are the scale's first note.")
            } else {
            Pad(trigger: pads.run, label: pads.running ? "■ SEQ" : "▶ SEQ").frame(width: 50)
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
                .menuStyle(.button).buttonStyle(.plain).walkable().menuIndicator(.hidden)
                .help("The sound whose steps are shown. Click: pick this sound's character (Classic, Deep, Bright, Hard, Short, Metallic)")
                Chip(text: "▶") { pads.selectSound(1) }.frame(width: 22).help("Next sound")
                Chip(text: "CLEAR") { pads.clear(pads.selected) }.fixedSize().help("Clear this sound's steps")
                Chip(text: "BIG ↗", tint: Zone.pads.color) { app.seq.open = true }.fixedSize()
                    .help("See all the sounds and the synth notes on one screen: opens the sequencer")
            } else {
                Chip(text: "REPEAT", on: pads.repeatOn, tint: Zone.pads.color) { pads.setRepeat(on: !pads.repeatOn) }
                    .help("On, a drum pad held down repeats in time with the tempo")
                // Picking a rate is asking for the repeat: it switches REPEAT on. While it is off no rate is lit.
                Segments(options: PadsModel.repeatNames, selected: pads.repeatOn ? pads.repeatRate : -1, tint: .white) { pads.setRepeat(on: true, rate: $0); app.saveSoon() }
                    .help("Hold a pad and it plays again at this rate, in time with the tempo. Picking a rate switches REPEAT on; REPEAT switches it off.")
            }
            }
        }
    }
}

/// A big key of the pads' play row: what it is and what it is set to. A press switches it; a press
/// that slides up or down goes through its values instead.
struct PlayKey: View {
    /// The value a slide lands on: every twelve points is one value, up for the next and down for the
    /// one before, never past either end.
    static func slide(from: Int, by points: CGFloat, count: Int) -> Int { min(max(0, count - 1), max(0, from + Int((-points / 12).rounded()))) }

    let title: String
    let value: String
    var on = false
    var tint: Color = Zone.pads.color
    /// How many values a slide goes through, and the one it is on.
    var count = 0
    var index = 0
    /// The values by name: with these the key's right half is a menu that says the value and picks another.
    var options: [String] = []
    let tap: () -> Void
    var pick: (Int) -> Void = { _ in }
    @State private var start: Int?
    @State private var sent = 0
    @State private var slid = false

    var body: some View {
        // A plain button takes the press, so a click always lands; the slide is a second gesture beside it.
        VStack(alignment: .leading, spacing: 0) {
            Button {
                if slid { slid = false } else { tap() }
            } label: {
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(Theme.label(10)).foregroundStyle(on ? Color.black : Theme.text).lineLimit(1).minimumScaleFactor(0.6)
                    if options.isEmpty {
                        Text(value).font(Theme.label(8.5)).foregroundStyle(on ? Color.black.opacity(0.7) : Theme.dim).lineLimit(1).minimumScaleFactor(0.6)
                    }
                }
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).walkable()
            if !options.isEmpty {
                // The value, on a line of its own under the name: it says what the key is set to, and a click offers the others.
                Menu {
                    ForEach(options.indices, id: \.self) { i in
                        Button((i == index ? "✓ " : "   ") + options[i]) { pick(i) }
                    }
                } label: {
                    Text(options[min(max(0, index), options.count - 1)] + " ▾").font(Theme.mono(9, .bold)).foregroundStyle(on ? Color.black : Theme.text)
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .padding(.horizontal, 5).frame(maxWidth: .infinity, alignment: .leading).frame(height: 14)
                        .background(RoundedRectangle(cornerRadius: 4).fill((on ? Color.black : Color.white).opacity(0.14)))
                        .contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain).walkable().menuIndicator(.hidden)
                .padding(.horizontal, 3).padding(.bottom, 3)
            }
        }
        .background(KeyFace(on: on, tint: tint))
        .simultaneousGesture(
            DragGesture(minimumDistance: 6)
                .onChanged { g in
                    if start == nil { start = index; sent = index }
                    guard count > 1, let from = start else { return }
                    // Every twelve points of the slide is one value: up for the next, down for the one before.
                    let to = PlayKey.slide(from: from, by: g.translation.height, count: count)
                    if to != sent { sent = to; slid = true; pick(to) }
                }
                .onEnded { _ in
                    start = nil
                    // The press that ends a slide is not a press of the key.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { slid = false }
                }
        )
        .accessibilityLabel(title + ", " + value)
    }
}

/// The play row: the few things that change how the pads answer the hand. What is rarely changed
/// (the scale, the arpeggiator's direction) is behind the gear in the row above.
struct PadPlayRow: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let pads = app.pads
        let rate = PadsModel.repeatNames[min(pads.repeatRate, PadsModel.repeatNames.count - 1)]
        HStack(spacing: 4) {
            if pads.mode == .loops {
                PlayKey(title: "LATCH", value: pads.latch ? "keeps" : "off", on: pads.latch) { pads.latch.toggle(); app.saveSoon() }.modifier(Learnable(id: "pad.latch")).spot("pads.latch")
                    .help("On: a loop stays when you let go of its pad, until you press it again or press another loop of the same track. Off: it plays only while held, and a loop that stays on comes back after it.")
                // Where an empty pad keeps from: the drums or an instrument (the track is made if it has none).
                let sources: [Int?] = [nil] + app.instruments.map { Optional($0.index) }
                let names = sources.map { $0.flatMap { app.instrument($0)?.name } ?? "DRUMS" }
                let current: Int? = {
                    if case .lane(let i) = app.seq.keepTrack, i < app.seq.laneInstruments.count { return app.seq.laneInstruments[i] }
                    return nil
                }()
                let at = sources.firstIndex { $0 == current } ?? 0
                PlayKey(title: "KEEPS FROM", value: names[at].lowercased(), count: names.count, index: at, options: names) {
                    pick(sources[(at + 1) % sources.count])
                } pick: { pick(sources[$0]) }
                    .help("An empty pad keeps the loop of this track, in the pattern it is on. Click for the next track, or the value for the list. Right-click a pad to keep any track's loop on it.")
                Pad(trigger: pads.run, label: pads.running ? "■ SEQ" : "▶ SEQ")
                    .help("Run or stop the sequencer: the same key as PLAY on the sequencer")
            } else if pads.mode == .drum || pads.mode == .cue {
                PlayKey(title: "LATCH", value: pads.latch ? "holds" : "off", on: pads.latch) { pads.latch.toggle(); app.saveSoon() }.modifier(Learnable(id: "pad.latch")).spot("pads.latch")
                    .help("With REPEAT on, a drum pressed once goes on repeating by itself; press its pad again to end it")
                repeatKey(rate)
                Pad(trigger: pads.run, label: pads.running ? "■ SEQ" : "▶ SEQ")
                    .help("Run or stop the sequencer: the same key as PLAY on the sequencer. The pads play the track the sequencer shows; it takes its tempo from the playing deck.")
                // Whole grooves for the pattern on the pads: ready-made, or the performer's own.
                GrooveMenu()
            } else {
                PlayKey(title: "LATCH", value: pads.latch ? "holds" : "off", on: pads.latch) { pads.latch.toggle(); app.saveSoon() }.modifier(Learnable(id: "pad.latch")).spot("pads.latch")
                    .help("On, a note or an effect stays on when you let the pad go; press the pad again to end it")
                if pads.mode == .fx || (pads.mode == .split && pads.splitFX) {
                    PlayKey(title: "ALL OFF", value: "every effect") { for unit in app.fx.indices { for slot in 0..<3 { app.setSlot(unit, slot, on: false) } } }
                        .help("Switch off every effect in the four units")
                    if pads.mode == .split { repeatKey(rate) }
                } else {
                    repeatKey(rate)
                    if pads.mode == .notes, let kit = pads.noteKit {
                        Pad(trigger: pads.run, label: pads.running ? "■ SEQ" : "▶ SEQ")
                            .help("Run or stop the sequencer: the same key as PLAY on the sequencer")
                        KitGrooveMenu(kit: kit)
                    } else if pads.noteKit == nil {
                    let gate = PadsModel.gates.firstIndex(of: pads.noteGate) ?? 1
                    PlayKey(title: "GATE", value: "length", count: PadsModel.gates.count, index: gate, options: PadsModel.gates.map { $0 >= 1 ? "full" : "\(Int($0 * 100))%" }) {
                        pads.noteGate = PadsModel.gates[(gate + 1) % PadsModel.gates.count]; app.saveSoon()
                    } pick: { pads.noteGate = PadsModel.gates[$0]; app.saveSoon() }
                        .spot("pads.gate")
                        .help("With REPEAT on, how long each repeated note lasts. Click the value for the list, or the key for the next length.")
                    let instrument = pads.noteInstrument, synth = instrument.synth
                    // The arpeggiator plays a plug-in too: the notes go through the synth to it.
                    PlayKey(title: "ARP", value: SynthModel.arpModes[min(synth.arpMode, SynthModel.arpModes.count - 1)].lowercased(),
                            on: synth.arp.isOn, tint: Zone.synth.color, count: Synth.arpOrder.count, index: Synth.arpOrder.firstIndex(of: synth.arpRate) ?? 2, options: Synth.arpOrder.map { Synth.arpNames[$0] }) {
                        app.setArp(!synth.arp.isOn, instrument: instrument.index)
                    } pick: { synth.setArp(rate: Synth.arpOrder[$0]); app.saveSoon() }
                        .spot("pads.arp")
                        .help("Arpeggiator: the notes you hold are played one after another, in time. Click the key to switch it and the value for its speed. Its direction is behind the gear.")
                    }
                }
            }
        }
    }

    /// Picks the track empty LOOPS pads keep from; an instrument without a track gets one.
    private func pick(_ instrument: Int?) {
        if let instrument { app.seq.ensureLane(for: instrument) }
        app.seq.keepFrom = .some(instrument)
        app.pads.gridVersion += 1
    }

    private func repeatKey(_ rate: String) -> some View {
        let pads = app.pads
        // On an instrument's notes REPEAT also offers sequences: a bar of sixteen steps played from the pad's note.
        let notes = (pads.mode == .notes || (pads.mode == .split && !pads.splitFX)) && pads.noteKit == nil
        let choices = notes ? pads.repeatChoices : PadsModel.repeatNames
        return PlayKey(title: "REPEAT", value: pads.repeatOn ? "on" : "off", on: pads.repeatOn, count: choices.count, index: notes ? pads.repeatChoice : pads.repeatRate, options: choices) {
            pads.setRepeat(on: !pads.repeatOn); app.saveSoon()
        } pick: { if notes { pads.pickRepeat($0) } else { pads.setRepeat(on: true, rate: $0); app.saveSoon() } }
            .modifier(Learnable(id: "pad.repeat")).spot("pads.repeat")
            .help("On, a held pad strikes again and again in time with the tempo. Click the key to switch it; click the value to pick the speed (1/4 … 1/32) or, on an instrument, a sequence: a bar of steps played from the pad's note (offbeat, gallop, rolling bass, octaves…).")
    }
}

/// The gear of the pads: what is set once and left. The scale and the root, the arpeggiator's
/// direction, what the split's top rows play.
struct PadSetMenu: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let pads = app.pads
        let notes = (pads.mode == .notes || (pads.mode == .split && !pads.splitFX)) && pads.noteKit == nil
        Menu {
            Text(pads.mode.hint)
            Divider()
            if notes {
                Menu("Scale: " + PadsModel.scales[pads.noteScale].name) {
                    ForEach(PadsModel.scales.indices, id: \.self) { i in
                        Button((pads.noteScale == i ? "✓ " : "   ") + PadsModel.scales[i].name) { pads.noteScale = i; app.saveSoon() }
                    }
                }
                Menu("Root note: " + PadsModel.noteNames[pads.noteRoot % 12]) {
                    ForEach(0..<12, id: \.self) { n in
                        Button(((pads.noteRoot % 12) == n ? "✓ " : "   ") + PadsModel.noteNames[n]) { pads.noteRoot = pads.noteRoot / 12 * 12 + n; app.saveSoon() }
                    }
                }
                let synth = pads.noteInstrument.synth
                Menu("Arpeggiator direction: " + SynthModel.arpModes[min(synth.arpMode, SynthModel.arpModes.count - 1)]) {
                    ForEach(SynthModel.arpModes.indices, id: \.self) { i in
                        Button((synth.arpMode == i ? "✓ " : "   ") + SynthModel.arpModes[i]) { synth.setArp(mode: i); app.saveSoon() }
                    }
                }
            }
            if pads.mode == .split {
                Menu("Top rows play: " + (pads.splitFX ? "Effects" : pads.noteInstrument.name)) {
                    ForEach(app.instruments) { instrument in
                        Button((!pads.splitFX && instrument.index == pads.noteInstrument.index ? "✓ " : "   ") + instrument.name) {
                            pads.releaseAll(); pads.splitFX = false; pads.noteTarget = instrument.index; app.saveSoon()
                        }
                    }
                    Divider()
                    Button((pads.splitFX ? "✓ " : "   ") + "Effects: FX 1 and FX 2") { pads.releaseAll(); pads.splitFX = true; app.saveSoon() }
                }
            }
            if pads.mode == .drum || pads.mode == .split {
                Button("Open the DRUMS block: kit, sounds, steps") { app.layout.open(.drums) }
            }
            Divider()
            Button("Stop every latched note, on every instrument") { pads.stopEverything() }.disabled(!pads.anythingParked && !pads.latch)
            Text("Right-click a pad for its own note, chord, level or colour")
            Button("Forget what each target remembers") { pads.memory = [:]; app.saveSoon() }.disabled(pads.memory.isEmpty)
        } label: {
            Text("⚙").font(.system(size: 11)).foregroundStyle(Theme.text).frame(maxWidth: .infinity, maxHeight: .infinity).background(KeyFace()).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).walkable().menuIndicator(.hidden).spot("pads.set")
        .help("What is set once and left: the scale and the root note, the arpeggiator's direction, what the split's top rows play")
    }
}

/// The octave, beside the pads when they are notes: up, the note the bottom-left pad plays, down.
struct PadOctaves: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let pads = app.pads
        VStack(spacing: 4) {
            Chip(text: "+") { pads.noteRoot = min(96, pads.noteRoot + 12); app.saveSoon() }.frame(maxHeight: .infinity).help("An octave up")
            Text(PadsModel.noteName(pads.noteRoot)).font(Theme.mono(8.5, .bold)).foregroundStyle(Theme.dim).lineLimit(1).minimumScaleFactor(0.6)
                .help("The note of the bottom-left pad: the scale starts here")
            Chip(text: "−") { pads.noteRoot = max(0, pads.noteRoot - 12); app.saveSoon() }.frame(maxHeight: .infinity).help("An octave down")
        }
        .spot("pads.octave")
    }
}

/// The four effect units, named once beside their rows of pads. Each is the unit's own power switch.
struct PadUnits: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(spacing: PadsView.gap) {
            ForEach((0..<4).reversed(), id: \.self) { unit in
                if unit < app.fx.count {
                    Pad(trigger: app.fx[unit].power, label: "FX\(unit + 1)", tint: Zone.effects[unit].color).frame(maxHeight: .infinity)
                        .help("FX \(unit + 1): this row of pads. Lit, the unit is on; press to switch the whole unit off or on.")
                } else { Color.clear }
            }
        }
        .spot("pads.units")
    }
}

/// The strip beside the pads: one thing to lean on while playing, and it is whatever the target
/// has to offer. A synth's filter, a plug-in's or the drums' strength of blow, the effects' mix.
struct PadStrip: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let pads = app.pads
        let notes = pads.mode == .notes || (pads.mode == .split && !pads.splitFX)
        if pads.mode == .fx || (pads.mode == .split && pads.splitFX) {
            // The amount of the effect last pressed: the pad that wears the ring.
            let unit = min(app.fx.count - 1, pads.fxFocus / 4), slot = min(2, pads.fxFocus % 4)
            let amount: Param = app.fx[unit].slots[slot].amount
            TouchStrip(label: "AMT", tint: Zone.effects[unit].color, value: { amount.value }, set: { amount.set($0) })
                .id(pads.fxFocus)
                .help("How much of the ringed effect there is: the same control as its AMOUNT knob. Press another effect pad to turn that one.")
        } else if notes {
            let instrument = pads.noteInstrument
            let plugged = app.plugins.slot(instrument.pluginSlot).map { $0.loaded && $0.enabled } ?? false
            if !plugged, instrument.kit == nil, let cutoff = instrument.synth.knobs["cutoff"] {
                TouchStrip(label: "CUT", tint: Zone.synth.color, value: { cutoff.value }, set: { cutoff.set($0) })
                    .help("The filter's cutoff of the synth in hand: down is dark, up is bright. The same control as CUTOFF in the synth panel.")
            } else {
                TouchStrip(label: "VEL", tint: instrument.tint, least: 0.2, value: { pads.noteForce }, set: { pads.noteForce = $0; app.saveSoon() })
                    .help("How hard a press lands on this instrument: down is soft, up is hard")
            }
        } else {
            TouchStrip(label: "HIT", tint: Zone.pads.color, least: 0.2, value: { pads.drumForce }, set: { pads.drumForce = $0; app.saveSoon() })
                .help("How hard a press lands on the drums: down is soft, up is hard")
        }
    }
}

/// A tall strip that fills from the bottom to where the hand is. It reads its value again a few
/// times a second, so a knob turned elsewhere moves it too.
struct TouchStrip: View {
    /// The value a press at `y` points from the top stands for: full at the top, `least` at the bottom.
    static func value(y: CGFloat, height: CGFloat, least: Float) -> Float { min(1, max(least, Float(1 - y / max(1, height)))) }

    let label: String
    var tint: Color = .white
    var least: Float = 0
    let value: () -> Float
    let set: (Float) -> Void

    var body: some View {
        GeometryReader { geo in
            TimelineView(.periodic(from: .now, by: 0.08)) { _ in
                let v = CGFloat(min(1, max(0, value())))
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(0.06))
                    RoundedRectangle(cornerRadius: 7, style: .continuous).fill(tint.opacity(0.55)).frame(height: max(3, geo.size.height * v))
                    RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(tint.opacity(0.6), lineWidth: 1)
                    Text(label).font(Theme.label(8)).foregroundStyle(Theme.text).frame(maxHeight: .infinity, alignment: .top).padding(.top, 5)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2).onChanged { g in
                set(TouchStrip.value(y: g.location.y, height: geo.size.height, least: least))
            })
            // A plain click sets it too: the strip jumps to where it was pressed.
            .simultaneousGesture(SpatialTapGesture().onEnded { tap in
                set(TouchStrip.value(y: tap.location.y, height: geo.size.height, least: least))
            })
        }
    }
}

/// The key the pads play in: the root note and the scale, side by side, each naming what it is set to.
/// The root steps a semitone with its arrows; both open a list on a click.
struct PadKey: View {
    @Environment(AppModel.self) private var app
    /// The short form for a narrow block: the two values alone, the scale's name drawn smaller if it is long.
    var compact = false

    private func face(_ title: String, _ value: String) -> some View {
        HStack(spacing: 4) {
            if !compact { Text(title).font(Theme.label(8)).foregroundStyle(Theme.faint) }
            Text(value + " ▾").font(Theme.label(10.5)).foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(compact ? 0.5 : 0.7)
        }
        .padding(.horizontal, compact ? 4 : 6).frame(maxWidth: compact ? 104 : nil, maxHeight: .infinity)
        .background(KeyFace()).contentShape(Rectangle())
    }

    var body: some View {
        let pads = app.pads
        HStack(spacing: 3) {
            if !compact {
                Chip(text: "‹") { pads.noteRoot = max(0, pads.noteRoot - 1); app.saveSoon() }.frame(width: 16)
                    .help("The key a semitone down")
            }
            Menu {
                ForEach(0..<12, id: \.self) { n in
                    Button(((pads.noteRoot % 12) == n ? "✓ " : "   ") + PadsModel.noteNames[n]) { pads.noteRoot = pads.noteRoot / 12 * 12 + n; app.saveSoon() }
                }
            } label: { face("KEY", PadsModel.noteNames[pads.noteRoot % 12]) }
                .menuStyle(.button).buttonStyle(.plain).walkable().menuIndicator(.hidden).fixedSize(horizontal: true, vertical: false).spot("pads.root")
                .help("The root note: the scale starts here, and the white pads are this note in every octave")
            if !compact {
                Chip(text: "›") { pads.noteRoot = min(108, pads.noteRoot + 1); app.saveSoon() }.frame(width: 16)
                    .help("The key a semitone up")
            }
            Menu {
                ForEach(PadsModel.scales.indices, id: \.self) { i in
                    Button((pads.noteScale == i ? "✓ " : "   ") + PadsModel.scales[i].name) { pads.noteScale = i; app.saveSoon() }
                }
            } label: { face("SCALE", PadsModel.scales[pads.noteScale].name) }
                .menuStyle(.button).buttonStyle(.plain).walkable().menuIndicator(.hidden).fixedSize(horizontal: true, vertical: false).spot("pads.scale")
                .help("The scale the pads climb: every pad is in key, so nothing sounds wrong")
            Menu {
                Text("Find the key and the scale of…")
                ForEach(app.listen.sources(), id: \.source) { s in Button(s.name) { app.listen.start(s.source) } }
            } label: {
                Image(systemName: "ear").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.text)
                    .frame(width: 24).frame(maxHeight: .infinity).background(KeyFace()).contentShape(Rectangle())
            }
                .menuStyle(.button).buttonStyle(.plain).walkable(name: "LISTEN").menuIndicator(.hidden).fixedSize(horizontal: true, vertical: false)
                .modifier(Learnable(id: "pads.listen")).spot("pads.listen").accessibilityLabel("Listen")
                .help("LISTEN: hears a sound from outside or a channel and offers the note it rests on and its scale for the pads")
        }
    }
}

/// While LISTEN hears and once it has something to offer: the offers, best first, in the place of the key.
private struct ListenRow: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let listen = app.listen
        HStack(spacing: 3) {
            Chip(text: listen.listening ? "■" : "✓", on: true, tint: Zone.pads.color) { listen.listening ? listen.stop() : listen.close() }.frame(width: 26)
                .help(listen.listening ? "Stop listening and keep what was found" : "Done: back to the key")
            if listen.guesses.isEmpty {
                Text(listen.message.isEmpty ? "LISTENING… play or sing" : listen.message).font(Theme.label(9.5)).foregroundStyle(Theme.dim).lineLimit(1).minimumScaleFactor(0.7)
            }
            ForEach(Array(listen.guesses.enumerated()), id: \.offset) { i, g in
                Chip(text: listen.short(g), on: listen.isSet(g), tint: Zone.synth.color) { listen.take(g) }
                    .opacity(i == 0 || listen.isSet(g) ? 1 : 0.7)
                    .help("\(listen.name(g)), \(Int((g.sure * 100).rounded())) in 100. Press to set the pads to it. Its chords: \(listen.chords(g))")
            }
        }
    }
}

/// The drums' four patterns, to go between without opening the sequencer. While the sequencer runs
/// the change waits for the end of the pattern that is playing; the one waiting is yellow.
struct PadPatterns: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let seq = app.seq
        let _ = app.pads.gridVersion
        HStack(spacing: 2) {
            ForEach(0..<DrumMachine.patternCount, id: \.self) { p in
                Chip(text: Sequencer.patternNames[p], on: seq.edit == p || seq.queued == p, tint: seq.queued == p ? .yellow : Zone.pads.color) { seq.select(p, track: .drums) }
                    .frame(width: 20)
                    .help("Pattern \(Sequencer.patternNames[p]): the drums go to it. While the sequencer runs it takes over at the end of the bar that is playing.")
            }
        }
        .spot("pads.patterns")
    }
}

/// An instrument's four kept moments: the notes the pads held and how they were played. A press on a
/// full place goes to it; on an empty one, keeps what is playing now there.
struct PadSnaps: View {
    @Environment(AppModel.self) private var app
    /// The KEEP menu beside the four places; a narrow block leaves it out (a right-click on a place does the same).
    var keep = true

    var body: some View {
        let pads = app.pads
        let on = pads.snapOn[pads.key(pads.target)]
        HStack(spacing: 2) {
            ForEach(0..<PadsModel.snapCount, id: \.self) { i in
                let full = pads.hasSnap(i)
                Chip(text: "\(i + 1)", on: full && on == i, tint: Zone.synth.color) { if full { pads.recallSnap(i) } else { pads.saveSnap(i) } }
                    .frame(width: 20).opacity(full ? 1 : 0.45)
                    .contextMenu {
                        Button("Keep what is playing now in \(i + 1)") { pads.saveSnap(i) }
                        Button("Empty \(i + 1)") { pads.clearSnap(i) }.disabled(!full)
                    }
                    .help(full ? "Go to moment \(i + 1): its notes and the way they were played come back at once. Right-click to keep the present one here instead."
                               : "Empty. Press to keep what the pads are doing now on this instrument: the held notes, repeat, sequence, gate, key.")
            }
            if keep {
                Menu {
                    ForEach(0..<PadsModel.snapCount, id: \.self) { i in Button("Keep what is playing now in \(i + 1)") { pads.saveSnap(i) } }
                    Divider()
                    ForEach(0..<PadsModel.snapCount, id: \.self) { i in Button("Empty \(i + 1)") { pads.clearSnap(i) }.disabled(!pads.hasSnap(i)) }
                } label: { MenuChip(text: "KEEP") }
                    .menuStyle(.button).buttonStyle(.plain).walkable().menuIndicator(.hidden).fixedSize()
                    .help("Keep what the pads are doing now in one of the four places, or empty a place")
            }
        }
        .spot("pads.snaps")
    }
}

/// Whole drum patterns to put in the one on show, in folders by style: the ready-made ones, and the
/// folders the performer made. A style is walked through with the two keys beside the pads' line.
struct GrooveMenu: View {
    @Environment(AppModel.self) private var app

    /// Asks for a folder and a name, and keeps the pattern on show there.
    private func keep() {
        let pads = app.pads
        let alert = NSAlert()
        alert.messageText = "Keep this groove"
        alert.informativeText = "The drums of the pattern on show are kept under this name, in a folder of yours. A new folder name makes a new folder."
        let folder = NSTextField(frame: NSRect(x: 0, y: 30, width: 260, height: 24))
        // The folder the groove came from, when it is one of the performer's; else the last one used.
        let mine = pads.myFolders
        folder.stringValue = pads.grooveOrigin.flatMap { mine.contains($0.folder) ? $0.folder : nil } ?? mine.last ?? PadsModel.myFolder
        folder.placeholderString = "Folder, e.g. My set"
        let name = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        name.placeholderString = "Name, e.g. Walk 1"
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 54))
        box.addSubview(folder); box.addSubview(name)
        alert.accessoryView = box
        alert.addButton(withTitle: "Keep")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = name
        if alert.runModal() == .alertFirstButtonReturn { pads.saveGroove(name.stringValue, folder: folder.stringValue) }
    }

    var body: some View {
        let pads = app.pads
        let origin = pads.grooveOrigin
        Menu {
            // A folder to a style; the one the pattern's groove came from, and the groove itself, are ticked.
            ForEach(PadsModel.library.indices, id: \.self) { f in
                let folder = PadsModel.library[f]
                Menu((origin?.folder == folder.folder ? "✓ " : "   ") + folder.folder) {
                    ForEach(folder.grooves.indices, id: \.self) { i in
                        Button((origin?.folder == folder.folder && origin?.name == folder.grooves[i].name ? "✓ " : "   ") + folder.grooves[i].name) { pads.applyGroove(folder: f, i) }
                    }
                }
            }
            Divider()
            if pads.myFolders.isEmpty { Text("Your own folders appear here") } else {
                ForEach(pads.myFolders, id: \.self) { folder in
                    Menu((origin?.folder == folder ? "✓ " : "   ") + folder + "  (yours)") {
                        ForEach(pads.grooves(in: folder), id: \.name) { g in
                            Button((origin?.folder == folder && origin?.name == g.name ? "✓ " : "   ") + g.name) { pads.applyMyGroove(g.name, folder: folder) }
                        }
                        Divider()
                        Menu("Delete from this folder") {
                            ForEach(pads.grooves(in: folder), id: \.name) { g in Button(g.name) { pads.deleteGroove(g.name, folder: folder) } }
                            Divider()
                            Button("The whole folder") { pads.deleteFolder(folder) }
                        }
                    }
                }
            }
            Divider()
            Button("Keep this pattern in a folder of mine…") { keep() }
            Divider()
            Text("The groove that is playing")
            Button("Twice as fast (double time)") { pads.paceGroove(faster: true) }
            Button("Twice as slow (half time)") { pads.paceGroove(faster: false) }
            Button("Undo (⌘Z)") { app.seq.undo() }.disabled(!app.seq.canUndo)
        } label: {
            // A key like its neighbours in the play row: its name, and under it the groove in the pattern.
            VStack(alignment: .leading, spacing: 0) {
                Text("GROOVE").font(Theme.label(10)).foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.6)
                // The groove the pattern was given; a star says its steps were changed by hand since.
                let _ = pads.gridVersion
                Text((pads.grooveName.isEmpty ? "pick" : pads.grooveName) + " ▾").font(Theme.mono(9, .bold)).foregroundStyle(pads.grooveName.isEmpty ? Theme.dim : Theme.text).lineLimit(1).minimumScaleFactor(0.5).truncationMode(.middle)
                    .padding(.horizontal, 5).frame(maxWidth: .infinity, alignment: .leading).frame(height: 14)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.14)))
            }
            .padding(.horizontal, 5).padding(.vertical, 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(KeyFace()).contentShape(Rectangle())
        }
            .menuStyle(.button).buttonStyle(.plain).walkable().menuIndicator(.hidden).spot("pads.groove")
            .help("Put a whole groove in the pattern on show. The grooves are in folders by style, and you can keep your own in folders you name. The two arrows beside the line under the keys walk through the folder the groove came from. Undo brings back what was there. (REPEAT is for a pad you hold, not for the groove.)")
    }
}

/// The walk through a style: the groove before and the groove after, in the folder the pattern's
/// groove came from, with where it stands ("2/4").
struct GrooveSteps: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let pads = app.pads
        let _ = pads.gridVersion
        HStack(spacing: 2) {
            Chip(text: "◀") { pads.stepGroove(-1) }.frame(width: 20)
                .help("The groove before, in the same folder")
            Text(pads.groovePlace.isEmpty ? "–" : pads.groovePlace).font(Theme.mono(8.5, .bold)).foregroundStyle(Theme.dim).frame(minWidth: 22)
                .help(pads.grooveOrigin.map { "Folder: " + $0.folder } ?? "No groove picked yet: the arrows start with the first one")
            Chip(text: "▶") { pads.stepGroove(1) }.frame(width: 20)
                .help("The next groove, in the same folder: a walk through one style")
        }
        .spot("pads.grooveSteps")
    }
}

/// What a drum can be given: its character, its level, its colour. The same menu on a pad and in the drum block.
struct DrumSoundMenu: View {
    let sound: Int
    @Environment(AppModel.self) private var app

    var body: some View {
        let pads = app.pads
        if pads.custom[sound].isEmpty {
            Text(DrumKit.names[sound] + ": character")
            ForEach(DrumKit.variants.indices, id: \.self) { v in
                Button((pads.variants[sound] == v ? "✓ " : "   ") + DrumKit.variants[v]) { pads.setVariant(sound, v) }
            }
        } else {
            Button("Remove my own sound and go back to the built-in one") { pads.resetSound(sound) }
        }
        Divider()
        Menu("Level") {
            ForEach(PadsModel.levels, id: \.self) { level in
                Button((pads.drumLevel[sound] == level ? "✓ " : "   ") + "\(Int(level * 100))%") { pads.drumLevel[sound] = level; app.saveSoon() }
            }
        }
        Menu("Colour") {
            ForEach(PadsModel.tints.indices, id: \.self) { i in
                Button((pads.drumTint[sound] == i ? "✓ " : "   ") + PadsModel.tints[i].name) { pads.drumTint[sound] = i; app.saveSoon() }
            }
        }
    }
}

/// The drum machine as an instrument with a block of its own: the kit, the sixteen sounds and the out.
/// A cell plays its drum whatever the pads are doing, and can be taught to a MIDI pad.
struct DrumsBlock: View {
    @Environment(AppModel.self) private var app
    /// Shown in the instrument block's place because the pads are on the drums: a key takes it back to the synth.
    var inFront = false

    /// Asks for a name and keeps the drums' sounds as they are now.
    private func keepKit() {
        let alert = NSAlert()
        alert.messageText = "Keep this kit"
        alert.informativeText = "All sixteen drum sounds as they are now are kept under this name, your own sounds too. The same name again is written over."
        let name = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        name.placeholderString = "Name, e.g. Kit 1"
        name.stringValue = app.pads.myKit?.name ?? ""
        alert.accessoryView = name
        alert.addButton(withTitle: "Keep")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = name
        if alert.runModal() == .alertFirstButtonReturn { app.pads.keepKit(name.stringValue) }
    }

    var body: some View {
        let pads = app.pads
        let _ = pads.kitVersion
        let onPads = pads.mode == .drum || pads.mode == .split
        Panel("DRUMS", .pads, trailing: AnyView(HStack(spacing: 6) {
            Menu {
                let mine = pads.myKit?.name
                Button("Keep this kit as…") { keepKit() }
                if !pads.myKits.isEmpty {
                    Text("Your kits")
                    ForEach(pads.myKits, id: \.name) { kept in
                        Button((kept.name == mine ? "✓ " : "   ") + kept.name) { pads.useKit(kept) }
                    }
                    Menu("Delete a kit of yours") { ForEach(pads.myKits, id: \.name) { kept in Button(kept.name) { pads.deleteKit(kept.name) } } }
                }
                Divider()
                ForEach(DrumKit.kits.indices, id: \.self) { i in
                    Button((mine == nil && pads.kitInstrument == nil && pads.kit == i ? "✓ " : "   ") + DrumKit.kits[i].name + "  —  " + DrumKit.kits[i].hint) { pads.useBuiltInKit(); pads.setKit(i) }
                }
                Divider()
                // Sampled kits: a saved sound (a kit loaded in a plug-in) plays the drums instead of Puls's own.
                if pads.realKits.isEmpty { Text("Real kits appear here: save a drum kit as a sound (ROUTING tab)") } else {
                    Text("Real kits: sampled drums in a plug-in")
                    ForEach(pads.realKits, id: \.self) { name in
                        Button((pads.kitInstrument != nil && pads.kitSound == name ? "✓ " : "   ") + name) { pads.useRealKit(name) }
                    }
                }
            } label: { MenuChip(text: "KIT: " + pads.kitName.uppercased()) }
                .menuStyle(.button).buttonStyle(.plain).walkable().menuIndicator(.hidden).fixedSize().spot("drums.kit")
                .help("Change all the drum sounds at once: a kit you kept, or a ready-made one (sounds you loaded yourself stay under those). Keep this kit as… saves the sixteen sounds as they are now.")
            OutPicker(out: app.routes[Mixer.routeDrums]) { app.setRoute(Mixer.routeDrums, to: $0) }
            if inFront {
                Chip(text: "SYNTH ▸") { app.drumsInFront = false }.fixedSize().frame(height: 16).spot("drums.back")
                    .help("Show the synth panel here again. The block follows the pads: turn them to an instrument and it shows that one, to the drums and it shows these.")
            }
        })) {
            VStack(spacing: 5) {
                // The sequencer: run it, and write the steps of the sound that is selected below.
                HStack(spacing: 4) {
                    Pad(trigger: pads.run, label: pads.running ? "■ SEQ" : "▶ SEQ").frame(width: 54)
                        .help("Run or stop the sequencer: the same key as PLAY on the sequencer. The pads play the track the sequencer shows; it takes its tempo from the playing deck.")
                    // The sound whose steps are below. Its menu writes a ready rhythm for it: so many strikes to the bar.
                    Menu {
                        Text(DrumKit.names[pads.selected] + ": write a rhythm")
                        ForEach(PadsModel.fills.indices, id: \.self) { i in
                            Button(PadsModel.fills[i].name) { pads.fill(i) }
                        }
                        Divider()
                        Button("Clear " + DrumKit.names[pads.selected] + "'s steps") { app.seq.pushUndo(); pads.clear(pads.selected) }
                        Button("Undo (⌘Z)") { app.seq.undo() }.disabled(!app.seq.canUndo)
                    } label: {
                        Text(DrumKit.names[pads.selected] + " ▾").font(Theme.label(9.5)).foregroundStyle(Theme.families[DrumKit.family(pads.selected)]).lineLimit(1).fixedSize()
                            .padding(.horizontal, 5).frame(maxHeight: .infinity).background(KeyFace()).contentShape(Rectangle())
                    }
                    .menuStyle(.button).buttonStyle(.plain).walkable().menuIndicator(.hidden).fixedSize().spot("drums.fill")
                    .help("The sound whose steps are shown. Click for a ready rhythm: 1, 2, 4, 8 or 16 strikes to the bar, the offbeat, or 2 and 4. It is written over the whole pattern; undo brings back what was there.")
                    if pads.bars > 1 { StepBars(pads: pads, compact: true) } else { Spacer(minLength: 0) }
                    Menu {
                        Button("Clear " + DrumKit.names[pads.selected] + "'s steps") { app.seq.pushUndo(); pads.clear(pads.selected) }
                        Button("Clear all: every drum's steps in this pattern") { app.seq.pushUndo(); pads.clear(nil) }
                        Button("Clear the instruments' notes in this pattern (" + String(app.seq.noteCount) + " recorded)") { app.seq.clearNotes() }.disabled(app.seq.noteCount == 0)
                        Divider()
                        Button("Undo (⌘Z)") { app.seq.undo() }.disabled(!app.seq.canUndo)
                    } label: { MenuChip(text: "CLEAR") }
                        .menuStyle(.button).buttonStyle(.plain).walkable().menuIndicator(.hidden).fixedSize().spot("drums.clear")
                        .help("Clear the selected sound's steps, or every drum's steps in this pattern. Undo brings them back.")
                    Chip(text: "BIG ↗", tint: Zone.pads.color) { app.seq.open = true }.fixedSize()
                        .help("See all the sounds and the synth notes on one screen: opens the sequencer")
                }
                .frame(height: 20)
                if app.seq.noteCount > 0 {
                    // PLAY runs the whole pattern: what was recorded on an instrument sounds with the drums.
                    let _ = pads.gridVersion
                    HStack(spacing: 4) {
                        Text("PLAY also plays \(app.seq.noteCount) recorded instrument notes").font(Theme.label(9)).foregroundStyle(Zone.synth.color).lineLimit(1).minimumScaleFactor(0.7)
                        Spacer(minLength: 0)
                        Chip(text: "CLEAR NOTES") { app.seq.clearNotes() }.fixedSize().spot("drums.clearNotes")
                            .help("Take the recorded instrument notes out of this pattern and keep the drums. ⌘Z brings them back.")
                    }
                    .frame(height: 16)
                }
                DrumSteps(pads: pads).frame(height: 30).spot("drums.steps")
                    .help("The sixteen steps of the selected sound in the bar on show: click a step to switch it, drag to paint. Click a sound below to select it.")
                VStack(spacing: 3) {
                    ForEach(0..<4, id: \.self) { row in
                        HStack(spacing: 3) {
                            ForEach(0..<4, id: \.self) { col in DrumCell(sound: (3 - row) * 4 + col) }
                        }
                    }
                }
                .spot("drums.cells")
                HStack(spacing: 4) {
                    Chip(text: onPads ? "PADS HERE" : "TAKE PADS", on: onPads, tint: Zone.pads.color) { pads.mode = .drum; app.saveSoon() }
                        .fixedSize().spot("drums.pads")
                        .help("Play the drums from the pads: the DRUMS face, or the bottom rows of the SPLIT face")
                    Text("Click a sound to see its steps; its switch turns it off. Right-click: character, level, colour. Drop an audio file on it.")
                        .font(.system(size: 9, weight: .medium)).foregroundStyle(Theme.faint).lineLimit(2).minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 22)
            }
        }
    }
}

/// One sound's sixteen steps in a row, four to a beat. The step that is playing wears a white rim.
struct DrumSteps: View {
    let pads: PadsModel
    private final class Shown { var rect: CGRect = .zero; var painting = true }
    @State private var shown = Shown()

    private func index(at point: CGPoint) -> Int? {
        let r = shown.rect
        guard r.width > 1, point.x >= r.minX, point.x <= r.maxX else { return nil }
        return min(15, max(0, Int((point.x - r.minX) / r.width * 16)))
    }

    var body: some View {
        Drawn(fps: 30) { ctx, size, _ in
            let drums = pads.drums
            let color = Theme.families[DrumKit.family(pads.selected)]
            let beatGap: CGFloat = 5, gap: CGFloat = 2
            let w = (size.width - beatGap * 3 - gap * 12) / 16
            let playing = pads.playingBar == pads.stepBar ? drums.currentStep % 16 : -1
            for i in 0..<16 {
                let x = CGFloat(i) * w + CGFloat(i - i / 4) * gap + CGFloat(i / 4) * beatGap
                let rect = CGRect(x: x, y: 0, width: w, height: size.height)
                let lit = pads.stepLit(i)
                let shape = Path(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 5, style: .continuous)
                ctx.fill(shape, with: .color(color.opacity(lit ? 0.85 : (i % 4 == 0 ? 0.22 : 0.12))))
                ctx.stroke(shape, with: .color(i == playing ? Color.white : color.opacity(0.5)), lineWidth: i == playing ? 2 : 1)
                ctx.draw(ctx.resolve(Text("\(i + 1)").font(Theme.mono(8.5, .bold)).foregroundStyle(lit ? Color.black : Theme.dim)), at: CGPoint(x: rect.midX, y: rect.midY))
            }
        }
        .overlay {
            Island(touch: Touch(down: { p, _, _ in if let i = index(at: p) { shown.painting = !pads.stepLit(i); pads.toggleStep(i) } },
                                move: { p in if let i = index(at: p) { pads.toggleStep(i, to: shown.painting) } },
                                up: { _ in })) { Color.clear }
        }
        .modifier(Placed(key: "s.drumsteps", set: { shown.rect = $0 }, clear: {}))
    }
}

/// One drum of the kit in the drum block: its name and character, and a switch that turns it off.
/// A click picks it, so its steps are the ones shown; the pads are what play it.
struct DrumCell: View {
    let sound: Int
    @Environment(AppModel.self) private var app

    var body: some View {
        let pads = app.pads
        // A kit or a character put back with the session changes the names: the cell reads them again.
        let _ = pads.kitVersion
        let color = pads.drumTint[sound] > 0 ? PadsModel.tints[pads.drumTint[sound]].color : Theme.families[DrumKit.family(sound)]
        let own = !pads.custom[sound].isEmpty
        let off = pads.drumOff[sound]
        // With a real kit the drum is one of its samples: the characters are Puls's own drums'.
        let detail = off ? "off" : (pads.kitInstrument != nil ? "kit" : (own ? "your sound" : DrumKit.variants[pads.variants[sound]]))
        HStack(spacing: 2) {
            Button { pads.selected = sound } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text(own ? pads.custom[sound] : DrumKit.names[sound]).font(Theme.label(9.5)).foregroundStyle(Theme.text.opacity(off ? 0.4 : 1)).lineLimit(1).minimumScaleFactor(0.6)
                    Text(detail + (!off && pads.drumLevel[sound] < 1 ? " · \(Int(pads.drumLevel[sound] * 100))%" : "")).font(Theme.label(8)).foregroundStyle(Theme.dim.opacity(off ? 0.6 : 1)).lineLimit(1).minimumScaleFactor(0.6)
                }
                .padding(.leading, 6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).walkable()
            // The switch: lit, the drum sounds; dark, it is silent in the pattern and under the pads.
            Button { pads.drumOff[sound].toggle(); app.saveSoon() } label: {
                Circle().fill(off ? Color.white.opacity(0.12) : color).frame(width: 9, height: 9)
                    .overlay(Circle().strokeBorder(color.opacity(0.8), lineWidth: 1))
                    .frame(width: 20).frame(maxHeight: .infinity).contentShape(Rectangle())
            }
            .buttonStyle(.plain).walkable()
            .accessibilityLabel(DrumKit.names[sound] + (off ? " off" : " on"))
            .help(off ? "Switch \(DrumKit.names[sound]) back on" : "Switch \(DrumKit.names[sound]) off: it stays in the pattern but makes no sound")
        }
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(color.opacity(off ? 0.05 : 0.16)))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(color.opacity(pads.selected == sound ? 1 : (off ? 0.2 : 0.5)), lineWidth: pads.selected == sound ? 1.5 : 1).allowsHitTesting(false))
        .modifier(Learnable(id: pads.drumTriggers[sound].id))
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            pads.load(url, on: sound)
            return true
        }
        .contextMenu {
            Button(off ? "Switch on" : "Switch off") { pads.drumOff[sound].toggle(); app.saveSoon() }
            Divider()
            DrumSoundMenu(sound: sound)
        }
        .spot("drums.cell\(sound + 1)")
    }
}

/// A pattern longer than a bar: which bar the step pads show. The bar stays where it is put; the one
/// the playhead is in wears a dot, and FOLLOW turns the pads with it.
struct StepBars: View {
    let pads: PadsModel
    /// In a tight row: no "BAR" word, and the dot of the playing bar is a rim instead of a character.
    var compact = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { _ in
            let playing = pads.playingBar
            HStack(spacing: 3) {
                if !compact { Text("BAR").font(Theme.label(8.5)).foregroundStyle(Theme.faint) }
                ForEach(0..<pads.bars, id: \.self) { bar in
                    Chip(text: (playing == bar && !compact ? "● " : "") + "\(bar + 1)", on: pads.stepBar == bar, tint: Zone.pads.color) {
                        pads.shownBar = bar
                        pads.followBar = false
                    }
                    .frame(width: compact ? 24 : nil)
                    .frame(minWidth: 24)
                    .overlay(alignment: .bottom) { if compact, playing == bar { Capsule().fill(Color.white).frame(width: 12, height: 2).offset(y: 3) } }
                    .spot("pads.bar\(bar + 1)")
                    .help("Show bar \(bar + 1) on the pads. It stays there while the pattern plays; the dot is the bar playing now.")
                }
                Chip(text: "FOLLOW", on: pads.followBar, tint: .white) {
                    if pads.followBar { pads.shownBar = pads.stepBar }
                    pads.followBar.toggle()
                    AppModel.shared.saveSoon()
                }
                .fixedSize().spot("pads.follow")
                .help("On, the pads turn to the bar that is playing. Off, they stay on the bar you picked.")
                Spacer(minLength: 0)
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

    /// Hit lower on a pad to play harder, as on the main pads.
    private func velocity(at point: CGPoint) -> Float {
        let h = max(1, shown.rect.height / 4), y = (point.y - shown.rect.minY).truncatingRemainder(dividingBy: h)
        return Float(min(1, max(0.35, 0.4 + y / h * 0.65)))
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
                    .menuStyle(.button).buttonStyle(.plain).walkable().menuIndicator(.hidden)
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
                    .menuStyle(.button).buttonStyle(.plain).walkable().menuIndicator(.hidden).fixedSize()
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
                    .menuStyle(.button).buttonStyle(.plain).walkable().menuIndicator(.hidden).fixedSize()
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
                    Island(touch: Touch(down: { p, _, _ in if let i = index(at: p) { pad.press(i, velocity: velocity(at: p)) } },
                                        move: { p in if let i = index(at: p) { pad.press(i, velocity: velocity(at: p)) } },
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
                        // A hand that slides on a held effect pad turns the effect up and down.
                        guard !down else { pads.pointerMove(pad, by: g.translation.height); return }
                        down = true
                        // Hit lower on the pad to play harder.
                        pads.pointerDown(pad, y: g.location.y, height: pads.triggers[pad].frame.height)
                    }
                    .onEnded { _ in
                        down = false
                        pads.pointerUp(pad)
                    }
            )
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { pads.triggers[pad].frame = $0 }
            .walkable(.press(pads.triggers[pad]))
            .modifier(Learnable(id: pads.triggers[pad].id))
            .dropDestination(for: URL.self) { urls, _ in
                let (face, sound) = pads.part(pad)
                if face == .notes, let kit = pads.noteKit, let url = urls.first { kit.load(url, on: sound); return true }
                guard face == .drum, let url = urls.first else { return false }
                pads.load(url, on: sound)
                return true
            }
            .contextMenu {
                let (face, sound) = pads.part(pad)
                if face == .loops {
                    // What a LOOPS pad keeps: the loop of any track, written over what it held, or nothing.
                    let seq = app.seq
                    Text("Pad \(sound + 1): " + (seq.padLoops[sound]?.name ?? "empty"))
                    Menu("Keep here the loop of") {
                        Button("DRUMS") { seq.keepLoop(at: sound, track: .drums) }
                        ForEach(app.instruments) { instrument in
                            Button(instrument.name) { seq.keepLoop(at: sound, track: .lane(seq.ensureLane(for: instrument.index))) }
                        }
                    }
                    if let loop = seq.padLoops[sound] {
                        Button("Write it into " + (loop.instrument.flatMap { app.instrument($0)?.name } ?? "DRUMS") + "'s pattern for good") { seq.commitLoop(sound) }
                        Button("Empty this pad") { seq.clearLoop(at: sound) }
                    }
                } else if face == .drum {
                    DrumSoundMenu(sound: sound)
                } else if face == .notes, let kit = pads.noteKit {
                    KitSoundMenu(kit: kit, sound: sound)
                } else if face == .notes {
                    let own = pads.scaleNote(of: sound)
                    Text("Pad \(sound + 1): " + pads.label(pad))
                    Menu("Note") {
                        Button((pads.padNote[sound] < 0 ? "✓ " : "   ") + "The scale's note (" + PadsModel.noteName(own) + ")") { pads.padNote[sound] = -1; app.saveSoon() }
                        Divider()
                        ForEach(Array((max(0, own - 12)...min(127, own + 12)).reversed()), id: \.self) { note in
                            Button((pads.padNote[sound] == note ? "✓ " : "   ") + PadsModel.noteName(note)) { pads.padNote[sound] = note; app.saveSoon() }
                        }
                    }
                    Menu("Plays") {
                        ForEach(PadsModel.chords.indices, id: \.self) { i in
                            Button((pads.padChord[sound] == i ? "✓ " : "   ") + PadsModel.chords[i].name) { pads.padChord[sound] = i; app.saveSoon() }
                        }
                    }
                    Menu("Level") {
                        ForEach(PadsModel.levels, id: \.self) { level in
                            Button((pads.noteLevel[sound] == level ? "✓ " : "   ") + "\(Int(level * 100))%") { pads.noteLevel[sound] = level; app.saveSoon() }
                        }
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
