import SwiftUI

/// The 4×4 pads. Pad 1 is bottom-left, as on a drum machine; in step mode the grid reads
/// like text instead, step 1 at the top left.
struct PadsView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let _ = Debug.changes ? Self._printChanges() : ()
        let pads = app.pads
        VStack(spacing: 5) {
            // The pads are a hand on something else, and this row is where it goes: one press takes them
            // from the drums to a synth and on. The drums themselves, their kit and steps, are the DRUMS block's.
            let all = pads.targets, at = all.firstIndex(of: pads.target) ?? 0
            // With many instruments the row shows the six around the one in hand.
            let from = all.count <= 7 ? 0 : min(max(0, at - 3), all.count - 7)
            HStack(spacing: 3) {
                Pad(trigger: pads.prevTarget, label: "◀").frame(width: 20).help("The pads go to the previous target. MIDI learn gives this to a button.")
                ForEach(Array(all[from..<min(all.count, from + 7)].enumerated()), id: \.offset) { _, target in
                    Chip(text: pads.name(of: target), on: target == pads.target, tint: Zone.pads.color) { pads.go(to: target) }
                        .frame(maxWidth: .infinity)
                }
                Pad(trigger: pads.nextTarget, label: "▶").frame(width: 20).help("The pads go to the next target. MIDI learn gives this to a button.")
            }
            .frame(height: 20).spot("pads.plays")
            .help("What the pads play: the drums, an instrument's notes (each pad a note, in key), drums and notes split, the effects, or the stage. One press switches; the block being played wears an orange rim.")
            let _ = pads.kitVersion
            HStack(spacing: 6) {
                if pads.mode == .steps, pads.bars > 1 {
                    StepBars(pads: pads)
                } else {
                    Text(pads.mode.hint).font(.system(size: 9.5, weight: .medium)).foregroundStyle(Theme.dim).lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if [.notes, .split, .fx].contains(pads.mode) {
                    Chip(text: "LATCH", on: pads.latch, tint: Zone.pads.color) { pads.latch.toggle(); app.saveSoon() }
                        .fixedSize().spot("pads.latch")
                        .help("On, a note or an effect stays on when you let the pad go; press the pad again to end it")
                }
                if [.notes, .split].contains(pads.mode) {
                    Chip(text: "REPEAT", on: pads.repeatOn, tint: Zone.pads.color) { pads.setRepeat(on: !pads.repeatOn) }
                        .fixedSize().spot("pads.repeat")
                        .help("On, a held pad strikes again and again in time with the tempo: drums and notes alike. With LATCH on too, the note goes on pulsing after you let go; press the pad again to end it.")
                    Menu {
                        ForEach(PadsModel.repeatNames.indices, id: \.self) { i in
                            Button((pads.repeatRate == i ? "✓ " : "   ") + PadsModel.repeatNames[i]) { pads.setRepeat(on: true, rate: i); app.saveSoon() }
                        }
                    } label: { MenuChip(text: PadsModel.repeatNames[pads.repeatRate]) }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                        .help("How fast a held pad repeats")
                }
                if pads.mode == .drum || pads.mode == .split {
                    // The kit, each sound and the out are the drum block's.
                    Chip(text: "SOUNDS ↗", tint: Zone.pads.color) { app.layout.open(.drums) }.fixedSize().spot("pads.sounds")
                        .help("Open the DRUMS block: the kit, every sound's character, level and colour, your own samples, and the out the drums go to")
                }
            }
            .frame(height: 16)
            controls.boxed().frame(height: 22)
            if pads.mode == .notes || (pads.mode == .split && !pads.splitFX) {
                PadSynthRow(instrument: pads.noteInstrument).frame(height: 22).id(pads.noteInstrument.index)
            }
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
        }
    }

    static let gap: CGFloat = 4

    /// What the pads play, as their header says it.
    static func playing(_ pads: PadsModel) -> String {
        switch pads.mode {
        case .drum, .cue: "DRUMS"
        case .steps: "DRUM STEPS"
        case .notes:
            // The instrument and what it sounds with: "SYNTH 3 · Choir Aa".
            pads.noteInstrument.name + (AppModel.shared.plugins.slot(pads.noteInstrument.pluginSlot).flatMap { $0.loaded ? " · " + $0.name : nil } ?? "")
        case .split: "DRUMS + " + (pads.splitFX ? "EFFECTS" : pads.noteInstrument.name)
        case .fx: "EFFECTS"
        case .stage: "STAGE"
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
                    if face == .fx {
                        ctx.draw(ctx.resolve(Text("FX \(sound / 4 + 1)").font(Theme.mono(8.5, .bold)).foregroundStyle(ink.opacity(0.75))),
                                 at: CGPoint(x: rect.minX + 6, y: rect.minY + 5), anchor: .topLeading)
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
                    let text = Text(pads.label(pad)).font(Theme.label(9.5)).foregroundStyle(ink)
                    ctx.draw(ctx.resolve(text), in: CGRect(x: rect.minX + 6, y: rect.maxY - 27, width: rect.width - 9, height: 23))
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
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().spot("pads.gate")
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
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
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
                // Picking a rate is asking for the repeat: it switches REPEAT on. While it is off no rate is lit.
                Segments(options: PadsModel.repeatNames, selected: pads.repeatOn ? pads.repeatRate : -1, tint: .white) { pads.setRepeat(on: true, rate: $0); app.saveSoon() }
                    .help("Hold a pad and it plays again at this rate, in time with the tempo. Picking a rate switches REPEAT on; REPEAT switches it off.")
            }
            }
        }
    }
}

/// The few things of the instrument in hand that are turned while playing it from the pads: its
/// arpeggiator and its filter. They are the synth panel's own controls, here under the fingers.
struct PadSynthRow: View {
    let instrument: InstrumentModel
    @Environment(AppModel.self) private var app

    var body: some View {
        let synth = instrument.synth
        HStack(spacing: 4) {
            if let plug = app.plugins.slot(instrument.pluginSlot), plug.loaded, plug.enabled {
                // A plug-in sounds here: the Puls synth's filter and arpeggiator are not heard.
                Text(plug.name + " has its own controls").font(Theme.label(9)).foregroundStyle(Theme.dim).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                Chip(text: "WINDOW") { app.plugins.openWindow(plug.id) }.fixedSize()
                    .help("Open the plug-in's own window: its sounds and its controls")
            } else {
                Pad(trigger: synth.arp).frame(width: 36)
                    .help("Arpeggiator: the notes you hold are played one after another, in time")
                Menu {
                    ForEach(SynthModel.arpModes.indices, id: \.self) { i in
                        Button((synth.arpMode == i ? "✓ " : "   ") + SynthModel.arpModes[i]) { synth.setArp(mode: i); app.saveSoon() }
                    }
                } label: { MenuChip(text: SynthModel.arpModes[min(synth.arpMode, SynthModel.arpModes.count - 1)]) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    .help("The order the arpeggiator plays the held notes in")
                Menu {
                    ForEach(Synth.arpNames.indices, id: \.self) { i in
                        Button((synth.arpRate == i ? "✓ " : "   ") + Synth.arpNames[i]) { synth.setArp(rate: i); app.saveSoon() }
                    }
                } label: { MenuChip(text: Synth.arpNames[min(synth.arpRate, Synth.arpNames.count - 1)]) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    .help("How fast the arpeggiator runs")
                Text("CUT").font(Theme.label(8.5)).foregroundStyle(Theme.faint)
                if let cutoff = synth.knobs["cutoff"] {
                    HFader(param: cutoff, cap: 22).frame(maxWidth: .infinity)
                        .help("The filter's cutoff: left is dark, right is bright. The same control as CUTOFF in the synth panel.")
                }
            }
        }
        .spot("pads.synth")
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

    var body: some View {
        let pads = app.pads
        let _ = pads.kitVersion
        let onPads = pads.mode == .drum || pads.mode == .split
        Panel("DRUMS", .pads, trailing: AnyView(HStack(spacing: 6) {
            Menu {
                ForEach(DrumKit.kits.indices, id: \.self) { i in
                    Button((pads.kit == i ? "✓ " : "   ") + DrumKit.kits[i].name + "  —  " + DrumKit.kits[i].hint) { pads.setKit(i) }
                }
            } label: { MenuChip(text: "KIT: " + pads.kitName.uppercased()) }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().spot("drums.kit")
                .help("Replace all the drum sounds with a ready-made kit. Sounds you loaded yourself stay.")
            OutPicker(out: app.routes[Mixer.routeDrums]) { app.setRoute(Mixer.routeDrums, to: $0) }
        })) {
            VStack(spacing: 5) {
                // The sequencer: run it, and write the steps of the sound that is selected below.
                HStack(spacing: 4) {
                    Pad(trigger: pads.run, label: pads.running ? "■ STOP" : "▶ PLAY").frame(width: 54)
                        .help("Run or stop the drum sequencer; it takes its tempo from the playing deck")
                    Chip(text: app.seq.recording ? "● REC" : "○ REC", on: app.seq.recording, tint: .red) { app.seq.recording.toggle() }
                        .fixedSize().spot("drums.rec")
                        .help("Record what you play: while the sequencer runs, every pad you hit is written to the nearest 1/16 and keeps playing. Press again to stop writing; the pattern plays on until STOP. ⌘Z undoes the last pass.")
                    Text(DrumKit.names[pads.selected]).font(Theme.label(9.5)).foregroundStyle(Theme.families[DrumKit.family(pads.selected)]).lineLimit(1).fixedSize()
                    if pads.bars > 1 { StepBars(pads: pads, compact: true) } else { Spacer(minLength: 0) }
                    Menu {
                        Button("Clear " + DrumKit.names[pads.selected] + "'s steps") { app.seq.pushUndo(); pads.clear(pads.selected) }
                        Button("Clear all: every drum's steps in this pattern") { app.seq.pushUndo(); pads.clear(nil) }
                        Button("Clear the instruments' notes in this pattern (" + String(app.seq.noteCount) + " recorded)") { app.seq.clearNotes() }.disabled(app.seq.noteCount == 0)
                        Divider()
                        Button("Undo (⌘Z)") { app.seq.undo() }.disabled(!app.seq.canUndo)
                    } label: { MenuChip(text: "CLEAR") }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().spot("drums.clear")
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
                    Text("Click a sound to hear it; right-click for its character, level and colour; drop an audio file on it. MIDI learn teaches it to a pad.")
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

struct DrumCell: View {
    let sound: Int
    @Environment(AppModel.self) private var app
    @State private var down = false

    var body: some View {
        let pads = app.pads
        // A kit or a character put back with the session changes the names: the cell reads them again.
        let _ = pads.kitVersion
        let color = pads.drumTint[sound] > 0 ? PadsModel.tints[pads.drumTint[sound]].color : Theme.families[DrumKit.family(sound)]
        let own = !pads.custom[sound].isEmpty
        let detail = own ? "your sound" : DrumKit.variants[pads.variants[sound]]
        VStack(alignment: .leading, spacing: 1) {
            Text(own ? pads.custom[sound] : DrumKit.names[sound]).font(Theme.label(9.5)).foregroundStyle(down ? Color.black : Theme.text).lineLimit(1).minimumScaleFactor(0.7)
            Text(detail + (pads.drumLevel[sound] < 1 ? " · \(Int(pads.drumLevel[sound] * 100))%" : "")).font(Theme.label(8)).foregroundStyle(down ? Color.black.opacity(0.7) : Theme.dim).lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(color.opacity(down ? 0.9 : 0.16)))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(color.opacity(pads.selected == sound ? 1 : 0.5), lineWidth: pads.selected == sound ? 1.5 : 1))
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard !down else { return }
                    down = true
                    pads.drumTriggers[sound].velocity = 0.85
                    pads.drumTriggers[sound].press()
                }
                .onEnded { _ in down = false; pads.drumTriggers[sound].release() }
        )
        .modifier(Learnable(id: pads.drumTriggers[sound].id))
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            pads.load(url, on: sound)
            return true
        }
        .contextMenu { DrumSoundMenu(sound: sound) }
        .help(DrumKit.names[sound] + ": click to hear it, right-click to change it")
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
                        guard !down else { pads.slide(pad, by: g.translation.height); return }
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
                let (face, sound) = pads.part(pad)
                guard face == .drum, let url = urls.first else { return false }
                pads.load(url, on: sound)
                return true
            }
            .contextMenu {
                let (face, sound) = pads.part(pad)
                if face == .drum {
                    DrumSoundMenu(sound: sound)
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
