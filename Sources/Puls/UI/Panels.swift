import SwiftUI

extension FXSlotModel: Identifiable { var id: ObjectIdentifier { ObjectIdentifier(self) } }

// MARK: Mixer

struct StripView: View {
    let strip: StripModel

    var body: some View {
        let _ = Debug.changes ? Self._printChanges() : ()
        VStack(spacing: 3) {
            StripHeader(strip: strip).frame(height: 13)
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
            HStack(spacing: 2) {
                Pad(trigger: strip.cue, symbol: "headphones", tint: .white)
                    .help("Cue: hear this out in the headphones, before its fader")
                Pad(trigger: strip.solo, label: "S", tint: .yellow)
                    .help("Solo: only this out (and any other soloed one) goes to the master. Click again to hear everything.")
            }
            .frame(height: 19)
            HStack(spacing: 5) {
                VFader(param: strip.fader).frame(width: 26)
                Meter(level: { strip.strip.peak }, color: strip.zone.color).frame(width: 6)
            }
            .frame(maxHeight: .infinity)
            Segments(options: ["A", "•", "B"], selected: strip.xfSide + 1, tint: Zone.mixer.color) { strip.setSide($0 - 1) }
                .frame(height: 17)
                .help("Crossfader side")
        }
    }
}

/// The name on top of a strip. Clicked, it says what plays into this out; an out that was added
/// can be renamed or removed from here.
struct StripHeader: View {
    let strip: StripModel
    @Environment(AppModel.self) private var app

    var body: some View {
        Menu {
            let sources = app.sources(of: strip.index)
            Section(sources.isEmpty ? "Nothing is sent to this out" : "Plays into this out") {
                ForEach(sources, id: \.self) { Text($0) }
            }
            if strip.removable {
                Button("Rename…") {
                    if let name = TextPrompt.ask(title: "Rename out", info: "The name shown on top of the strip.", value: strip.name) { app.renameOut(strip.index, name) }
                }
                Button("Remove this out") { app.removeOut(strip.index) }
            }
        } label: {
            Text(strip.name).font(Theme.label(10)).foregroundStyle(strip.zone == .mixer ? Theme.text : strip.zone.color)
                .lineLimit(1).minimumScaleFactor(0.6).frame(maxWidth: .infinity)
                .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).walkable().menuIndicator(.hidden)
        .help("\(strip.name): click to see what plays into this out" + (strip.removable ? ", to rename it or to remove it" : ""))
    }
}

/// The LFO's SYNC switch: a small key that says SYNC, lit while the LFO keeps time with the bar.
/// It is a parameter, so it is kept with the sound, in presets, and can be given to a MIDI button.
/// A parameter that is one of a list, as a small menu.
struct ChoiceKey: View {
    let param: Param
    let names: [String]

    var body: some View {
        let at = WaveBank.index(param.value, names.count)
        Menu {
            ForEach(names.indices, id: \.self) { i in Button((i == at ? "✓ " : "   ") + names[i]) { param.set(WaveBank.value(i)) } }
        } label: {
            Text(names[at]).font(Theme.label(8)).lineLimit(1).minimumScaleFactor(0.6).foregroundStyle(Theme.text)
                .padding(.horizontal, 3).frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(KeyFace()).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).walkable().menuIndicator(.hidden)
        .accessibilityLabel(param.name + " " + names[at])
    }
}

struct FilterKindKey: View {
    let param: Param

    var body: some View {
        let kind = SynthFilter.kind(param.value)
        Button { param.set(Float((kind + 1) % SynthFilter.kinds) / Float(SynthFilter.kinds - 1)) } label: {
            Text(SynthFilter.names[kind]).font(Theme.label(7.5)).lineLimit(1).minimumScaleFactor(0.6)
                .foregroundStyle(kind > 0 ? Color.black : Theme.text)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(KeyFace(on: kind > 0, tint: Zone.synth.color))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).walkable()
        .help("What the filter lets through. LP 24: the lows, steep and round, for basses. LP 12: the lows, softer and brighter. BAND: only what is round CUTOFF, nasal, for wah. HIGH: the highs. Click for the next one.")
        .accessibilityLabel("Filter type " + SynthFilter.names[kind])
    }
}

struct LFOSyncKey: View {
    let param: Param

    var body: some View {
        let on = param.value > 0.5
        Button { param.set(on ? 0 : 1) } label: {
            Text("SYNC").font(Theme.label(7.5)).lineLimit(1).minimumScaleFactor(0.6)
                .foregroundStyle(on ? Color.black : Theme.faint)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(KeyFace(on: on, tint: Zone.synth.color))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).walkable()
        .help(on ? "The LFO keeps time with the tempo: RATE is a length of the bar (1/4, 1/8T, 1 BAR…) and each cycle starts on the bar line. Click to let it run freely in hertz."
                 : "The LFO runs freely: RATE is in hertz. Click to make it keep time with the tempo, so RATE becomes a length of the bar.")
        .accessibilityLabel("LFO sync")
    }
}

/// A one-line question with a text field, for naming things.
enum TextPrompt {
    static func ask(title: String, info: String, value: String = "", placeholder: String = "") -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = info
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = value
        field.placeholderString = placeholder
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        return alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil
    }
}

struct MixerView: View {
    @Environment(AppModel.self) private var app
    /// With more outs than fit side by side, the strips are shown a page at a time.
    @State private var page = 0

    var body: some View {
        let _ = Debug.changes ? Self._printChanges() : ()
        Panel("MIXER", .mixer, trailing: AnyView(addOut)) {
            VStack(spacing: 8) {
                GeometryReader { geo in
                    // The pads sit between the synth and the input, where they are on the surface below;
                    // outs that were added follow.
                    let all = app.strips.sorted { MixerView.rank($0.index) < MixerView.rank($1.index) }
                    let room = geo.size.width - 54 - 6 - 1 - 6
                    let narrowest: CGFloat = 42, gap: CGFloat = 6
                    let fits = max(1, Int((room + gap) / (narrowest + gap)))
                    let paged = all.count > fits
                    let perPage = paged ? max(1, Int((room - 22 + gap) / (narrowest + gap))) : all.count
                    let pages = max(1, Int((Double(all.count) / Double(perPage)).rounded(.up)))
                    let current = min(page, pages - 1)
                    let shown = Array(all[(current * perPage)..<min(all.count, (current + 1) * perPage)])
                    HStack(alignment: .top, spacing: gap) {
                        ForEach(shown) { StripView(strip: $0).boxed() }
                        if paged {
                            VStack(spacing: 4) {
                                Chip(text: "▲") { page = max(0, current - 1) }.frame(height: 22).opacity(current > 0 ? 1 : 0.3)
                                Text("\(current + 1)/\(pages)").font(Theme.mono(8)).foregroundStyle(Theme.dim)
                                Chip(text: "▼") { page = min(pages - 1, current + 1) }.frame(height: 22).opacity(current < pages - 1 ? 1 : 0.3)
                                Spacer(minLength: 0)
                            }
                            .frame(width: 22)
                            .help("More outs than fit: the other strips are on the next page")
                        }
                        Rectangle().fill(Theme.stroke).frame(width: 1)
                        masterColumn.boxed().frame(width: 54)
                    }
                }
                HStack(spacing: 8) {
                    Text("A").font(Theme.label(12)).foregroundStyle(Zone.deckA.color)
                    HFader(param: app.crossfader).frame(height: 26)
                    Text("B").font(Theme.label(12)).foregroundStyle(Zone.deckB.color)
                }
                .frame(height: 26)
            }
        }
    }

    private static func rank(_ index: Int) -> Double { index == Mixer.inputCh ? 4.5 : Double(index) }

    private var addOut: some View {
        Chip(text: "+ OUT") { if let out = app.addOut() { app.tutor.show("\(out.name) added. Send an instrument or a deck to it in the ROUTING tab.", target: "mixer", seconds: 5) } }
            .fixedSize().frame(height: 18).opacity(app.canAddOut ? 1 : 0.35)
            .spot("mixer.addOut")
            .help(app.canAddOut ? "Add an out: a new channel with its own EQ, filter, effect sends and fader. Instruments, decks and the input are sent to outs in the ROUTING tab."
                                : "The mixer has room for \(Mixer.maxOuts) outs")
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
            Drawn(fps: 10) { ctx, size, _ in
                    let on = app.mixer.limiting > 0.02
                    ctx.draw(ctx.resolve(Text("LIMIT").font(Theme.label(8)).foregroundStyle(on ? Color.red : Theme.faint)),
                             at: CGPoint(x: size.width / 2, y: size.height / 2))
            }
            .frame(height: 12)
            Group {
                Knob(param: app.cueMix, size: 30)
                Knob(param: app.cueVolume, size: 30)
            }
            .opacity(app.cueAvailable ? 1 : 0.35)
            .help(app.cueAvailable ? "Headphone cue" : "Headphone cue needs a sound card with at least 4 outputs")
            Pad(trigger: app.record, label: app.recording ? "● REC" : "REC", tint: .red).frame(height: 22)
        }
    }
}

// MARK: Effects

/// The performer's own effect units: kept under a name, and put on any of the four.
private struct FXPresetMenu: View {
    let unit: FXUnitModel
    @Environment(AppModel.self) private var app

    var body: some View {
        let mine = app.presets, now = mine.unitName[unit.index]
        Menu {
            Button("Save this unit as…") {
                if let name = TextPrompt.ask(title: "Save FX \(unit.index + 1)", info: "The three effects, their knobs, which of them are on, and D/W are kept under this name. It can be put on any effect unit. The same name again is written over.",
                                             value: now ?? "", placeholder: "Name, e.g. Wide Room") { mine.keep(unit: unit, as: name) }
            }
            if mine.effects.isEmpty { Text("No presets of yours yet") } else {
                Text("Your presets")
                ForEach(mine.effects, id: \.name) { p in Button((now == p.name ? "✓ " : "   ") + p.name) { mine.use(p, on: unit) } }
                Menu("Delete a preset of yours") { ForEach(mine.effects, id: \.name) { p in Button(p.name) { mine.deleteFX(p.name) } } }
            }
        } label: { MenuChip(text: (now ?? "Preset").uppercased()) }
            .menuStyle(.button).buttonStyle(.plain).walkable().menuIndicator(.hidden).fixedSize().frame(height: 17)
            .spot("fx\(unit.index + 1).preset")
            .help("Your effect presets: keep this unit as it is now, or put a kept one here. The unit's own ON stays as it is.")
    }
}

struct FXUnitView: View {
    /// The units this panel can show; the header switches between them.
    let units: [FXUnitModel]
    @State private var page = 0

    private var unit: FXUnitModel { units[min(page, units.count - 1)] }

    var body: some View {
        let _ = Debug.changes ? Self._printChanges() : ()
        Panel("FX \(unit.index + 1)", unit.zone, trailing: AnyView(
            HStack(spacing: 6) {
                FXPresetMenu(unit: unit)
                Segments(options: units.map { "FX \($0.index + 1)" }, selected: page, tint: unit.zone.color) { page = $0 }
                    .frame(height: 17)
                    .help("Which effect unit this panel shows")
            }
        )) {
            HStack(spacing: 4) {
                VStack(spacing: 4) {
                    Pad(trigger: unit.power, label: "ON").frame(width: 40, height: 20)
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
        VStack(spacing: 3) {
            slotControls(slot)
            if slot.type == .vowel { VowelKeys(param: slot.param, tint: unit.zone.color) }
        }
    }

    private func slotControls(_ slot: FXSlotModel) -> some View {
        HStack(spacing: 2) {
            VStack(spacing: 4) {
                Menu {
                    ForEach(FXType.groups, id: \.0) { name, types in
                        Section(name) { ForEach(types, id: \.rawValue) { t in Button((slot.type == t ? "✓ " : "   ") + t.name) { slot.setType(t) }.help(t.hint) } }
                    }
                } label: {
                    Text(slot.type.name).font(Theme.label(9.5)).foregroundStyle(unit.zone.color).lineLimit(1)
                        .frame(maxWidth: .infinity)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(height: 20)
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.well))
                .help(slot.type.hint + " Click: pick another effect.")
                Pad(trigger: slot.on, label: slot.type.holds ? "HOLD" : "ON").frame(height: 22)
                    .help(slot.type.holds ? "On, it takes hold of the moment that just played; off, the music carries on from where it was" : "Switch this effect on or off")
            }
            .frame(width: 60)
            Knob(param: slot.amount, size: 32, label: "AMOUNT")
            Knob(param: slot.param, size: 32, label: slot.type.paramName)
        }
    }
}

/// A E I O U under VOWEL's knobs: a press goes straight there, and the sound slides to it.
private struct VowelKeys: View {
    let param: Param
    let tint: Color

    var body: some View {
        let near = (param.value * 4).rounded(), there = abs(param.value * 4 - near) < 0.2 ? Int(near) : -1
        HStack(spacing: 3) { ForEach(0..<5, id: \.self) { key($0, $0 == there) } }
    }

    private func key(_ i: Int, _ on: Bool) -> some View {
        Button { param.set(Float(i) / 4) } label: {
            Text(FXTables.vowelNames[i]).font(Theme.label(10)).foregroundStyle(on ? Color.black : Theme.text)
                .frame(maxWidth: .infinity).frame(height: 17)
                .background(KeyFace(on: on, tint: tint, radius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).walkable()
        .accessibilityLabel("Vowel " + FXTables.vowelNames[i])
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

    /// Where this keyboard is on screen, in window points (it may be drawn smaller than laid out).
    private final class Shown { var rect: CGRect = .zero }
    @State private var shown = Shown()

    /// A press or a slide at a point of the window: plays the key under it, and hands this
    /// instrument the computer keyboard.
    private func press(_ point: CGPoint) {
        let rect = shown.rect
        guard rect.width > 1, rect.height > 1 else { return }
        let local = CGPoint(x: point.x - rect.minX, y: point.y - rect.minY)
        let n = note(at: local, rect.size)
        let velocity = Float(min(1, max(0.3, 0.35 + local.y / rect.height * 0.65)))
        if AppModel.shared.keys != synth.index { AppModel.shared.setKeys(synth.index) }
        synth.glide(to: n, velocity: velocity)
    }

    var body: some View {
        let _ = Debug.changes ? Self._printChanges() : ()
        GeometryReader { geo in
            Drawn(fps: 30) { ctx, size, _ in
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
            // The keys take the mouse the way knobs do (straight from the window), so a press never
            // waits on the layout around it. Where it lands is worked out from where the keyboard is on screen.
            .overlay {
                Island(touch: Touch(down: { point, _, _ in press(point) }, move: { point in press(point) },
                                    up: { _ in synth.noteUp(key: SynthModel.pointerKey) })) { Color.clear }
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                shown.rect = frame
                if AppModel.shared.keys == synth.index { VisualBus.shared.keyboardFrame = frame }
            }
            .onChange(of: synth.octave, initial: true) { _, _ in
                VisualBus.shared.keyboardLow = low
                VisualBus.shared.keyboardCount = KeyboardView.octaves * 12 + 1
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

/// Turns the main synth block to another instrument, or adds one.
struct InstrumentPager: View {
    let index: Int

    var body: some View {
        let app = AppModel.shared
        return Menu {
            ForEach(app.instruments) { instrument in
                Button((instrument.index == index ? "✓ " : "   ") + instrument.name + "  →  " + (app.strip(at: instrument.out)?.name ?? "?")) { app.synthPage = instrument.index }
            }
            Divider()
            Button("Add an instrument") { app.addInstrument(show: true) }.disabled(!app.canAddInstrument)
            Button("Add a drum machine") { app.addDrums(show: true) }.disabled(!app.canAddInstrument)
            Button("Give every instrument a block of its own") { for instrument in app.instruments where instrument.index > 0 { app.layout.open(.synth(of: instrument.index)) } }
                .disabled(app.instruments.allSatisfy { $0.index == 0 || app.layout.shown.contains(.synth(of: $0.index)) })
        } label: {
            Text("\(app.instruments.firstIndex { $0.index == index }.map { $0 + 1 } ?? 1) / \(app.instruments.count) ▾").font(Theme.label(9.5)).foregroundStyle(Theme.text).lineLimit(1)
                .padding(.horizontal, 6).frame(height: 16).background(KeyFace())
                .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).walkable().menuIndicator(.hidden).fixedSize()
        .help("Turn this block to another instrument, or add one. Each instrument has its own settings and its own out (see the ROUTING tab), and can have a small block of its own.")
    }
}

struct SynthView: View {
    let synth: SynthModel
    /// The main synth block: its header turns it to any of the instruments.
    var pages = false

    private func group(_ title: String, _ keys: [String]) -> some View {
        VStack(spacing: 2) {
            Text(title).font(Theme.label(8)).tracking(0.8).foregroundStyle(Theme.faint)
            HStack(spacing: 2) {
                ForEach(keys, id: \.self) { key in
                    if let p = synth.knobs[key] { Knob(param: p, size: 28) }
                }
            }
        }
    }

    /// The filter's knobs, with its kind beside the title: a click takes the next one.
    private var filterGroup: some View {
        VStack(spacing: 2) {
            HStack(spacing: 4) {
                Text("FILTER").font(Theme.label(8)).tracking(0.8).foregroundStyle(Theme.faint)
                if let kind = synth.knobs["ftype"] { FilterKindKey(param: kind).frame(width: 36, height: 11) }
            }
            HStack(spacing: 2) {
                ForEach(["cutoff", "reso", "drive", "env", "key"], id: \.self) { key in
                    if let p = synth.knobs[key] { Knob(param: p, size: 28) }
                }
            }
        }
    }

    private func titled(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 2) {
            Text(title).font(Theme.label(8)).tracking(0.8).foregroundStyle(Theme.faint)
            HStack(spacing: 2) { content() }
        }
    }

    @ViewBuilder private func knob(_ key: String) -> some View { if let p = synth.knobs[key] { Knob(param: p, size: 28) } }
    @ViewBuilder private func choice(_ key: String, _ names: [String], _ help: String) -> some View {
        if let p = synth.knobs[key] { ChoiceKey(param: p, names: names).frame(width: 46, height: 17).help(help) }
    }

    /// The second page: the tables and where each is read, FM, the LFOs' shapes, the chorus.
    @ViewBuilder private var deepRow: some View {
        let wave = "The table an oscillator reads when its wave is WT. POS is where in it: from the first of its sixteen shapes to the last."
        titled("TABLE 1") { choice("table1", WaveBank.names, wave); knob("pos1") }.opacity(synth.wave1 == 4 ? 1 : 0.4)
        Spacer(minLength: 0)
        titled("TABLE 2") { choice("table2", WaveBank.names, wave); knob("pos2") }.opacity(synth.wave2 == 4 ? 1 : 0.4)
        Spacer(minLength: 0)
        titled("2 → 1") { knob("fm") }
        Spacer(minLength: 0)
        titled("LFO SHAPES") {
            VStack(spacing: 3) {
                choice("lfoShape", SynthMod.shapes, "The shape of LFO 1. S&H holds a new random level in each cycle.")
                choice("lfo2Shape", SynthMod.shapes, "The shape of LFO 2. S&H holds a new random level in each cycle.")
            }
            knob("lfo2Rate")
        }
        Spacer(minLength: 0)
        titled("WIDE") { knob("chorus") }
        Spacer(minLength: 36)
    }

    /// Six ways one thing moves another.
    private var modRow: some View {
        HStack(alignment: .top, spacing: 2) {
            ForEach(1...SynthMod.slots, id: \.self) { i in
                if i > 1 { Spacer(minLength: 0) }
                let on = (synth.knobs["m\(i)src"]?.value ?? 0) > 0.01
                titled("MOD \(i)") {
                    knob("m\(i)amt").opacity(on ? 1 : 0.4)
                    VStack(spacing: 3) {
                        choice("m\(i)src", SynthMod.sources, "What moves it. F ENV and A ENV are the filter's and the level's envelopes, VELO how hard the key was struck, KEY how high it is, RANDOM a new value for each note.")
                        choice("m\(i)dst", SynthMod.targets, "What is moved. The knob beside it says how far, and to the left the other way.").opacity(on ? 1 : 0.4)
                    }
                }
            }
        }
    }

    /// The LFO's knobs, with its SYNC switch beside the title: on, RATE is a length of the bar.
    private var lfoGroup: some View {
        VStack(spacing: 2) {
            HStack(spacing: 4) {
                Text("LFO").font(Theme.label(8)).tracking(0.8).foregroundStyle(Theme.faint)
                if let sync = synth.knobs["lfoSync"] {
                    LFOSyncKey(param: sync).frame(width: 32, height: 11)
                }
            }
            HStack(spacing: 2) {
                ForEach(["lfoRate", "lfoPitch", "lfoCut"], id: \.self) { key in
                    if let p = synth.knobs[key] { Knob(param: p, size: 28) }
                }
            }
        }
    }

    var body: some View {
        let _ = Debug.changes ? Self._printChanges() : ()
        Panel(AppModel.shared.instrument(synth.index)?.name ?? "SYNTH", .synth, trailing: AnyView(HStack(spacing: 6) { if pages { InstrumentPager(index: synth.index) }; if let instrument = AppModel.shared.instrument(synth.index) { SoundPicker(instrument: instrument) }; OutPicker(out: AppModel.shared.instrument(synth.index)?.out ?? 0, name: pages ? "synth.out" : nil) { AppModel.shared.setOut(of: synth.index, to: $0) }; KeyboardOwner(index: synth.index); presetMenu })) {
                VStack(spacing: 6) {
                    selectors.frame(height: 20)
                    arpRow.frame(height: 20)
                    // A plug-in sounds in this synth's place: the synth's own sound controls rest. The
                    // arpeggiator, LATCH, OCTAVE and the keyboard still play the plug-in.
                    let plugged = AppModel.shared.plugins.slot("inst\(synth.index)").map { $0.loaded && $0.enabled } ?? false
                    HStack(alignment: .top, spacing: 4) {
                        if synth.deep { deepRow } else {
                            group("OSCILLATORS", ["mix", "semi", "detune", "pw", "sub", "noise", "unison", "spread", "analog"])
                            Spacer(minLength: 0)
                            filterGroup
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .topTrailing) {
                        Chip(text: synth.deep ? "BACK" : "MORE", on: synth.deep, tint: Zone.synth.color) { synth.deep.toggle() }
                            .frame(width: 34, height: 11).spot("synth.more\(synth.index)")
                            .help(synth.deep ? "Back to the oscillators, the filter and the envelopes." : "The second page of the sound: the wavetables, FM, the second LFO, the chorus, and what moves what.")
                    }
                    .modifier(Resting(on: plugged))
                    // Fourteen knobs, each six points wider than its size: at 28 with 4 between the
                    // groups the row is 508 wide, inside the 512 the block's least width leaves.
                    if synth.deep { modRow.modifier(Resting(on: plugged)) } else {
                    HStack(alignment: .top, spacing: 4) {
                        group("FILTER ENVELOPE", ["fa", "fd", "fs", "fr"])
                        Spacer(minLength: 0)
                        group("AMP ENVELOPE", ["aa", "ad", "as", "ar"])
                        Spacer(minLength: 0)
                        lfoGroup
                        Spacer(minLength: 0)
                        group("OUTPUT", ["glide", "body", "volume"])
                    }
                    .modifier(Resting(on: plugged))
                    }
                    if let plug = AppModel.shared.plugins.slot("inst\(synth.index)"), plug.loaded, plug.enabled {
                        // A plug-in sounds in this synth's place: the knobs above are not what is heard.
                        HStack(spacing: 8) {
                            Text("Sounds with \(plug.name). The arpeggiator, LATCH and OCTAVE still play it; the dimmed knobs are the synth's own.")
                                .font(Theme.label(9.5)).foregroundStyle(.orange).lineLimit(2)
                            Spacer(minLength: 0)
                            PluginLevel(id: plug.id)
                            Chip(text: "WINDOW") { AppModel.shared.plugins.openWindow(plug.id) }.fixedSize().frame(height: 20)
                        }
                        .frame(height: 24)
                    }
                    SynthScope(synth: synth).frame(minHeight: 44, maxHeight: AppModel.shared.keyboardShown ? 120 : .infinity).spot("synth.scope")
                        .modifier(Resting(on: plugged))
                        .overlay(alignment: .topTrailing) {
                            Chip(text: "WAVES") { WavesWindow.shared.open(synth.index) }.fixedSize().frame(height: 15).padding(3)
                                .help("Open the wave functions of this synth in a window: each oscillator, their sum, the filter, the envelopes, the output and its harmonics, with the sums worked out for the note you play")
                        }
                        .help("How the sound is made, left to right: the wave the oscillators produce, what the filter lets through (it moves with the filter envelope while a note sounds), the two envelopes with a dot where the note is, and the sound that comes out.")
                    if AppModel.shared.keyboardShown { KeyboardView(synth: synth).frame(minHeight: 52, maxHeight: .infinity).spot("keyboard") }
                }
        }
    }

    private var presetMenu: some View {
        let mine = AppModel.shared.presets
        return Menu {
            Button("Save this sound as…") {
                if let name = TextPrompt.ask(title: "Save this sound", info: "The waves, every knob and the arpeggiator are kept under this name; VOLUME stays with the instrument. The same name again is written over.",
                                             value: synth.own ?? "", placeholder: "Name, e.g. Night Pluck") { mine.keep(synth: synth, as: name) }
            }
            if !mine.synths.isEmpty {
                Text("Your presets")
                ForEach(mine.synths, id: \.name) { p in Button((synth.own == p.name ? "✓ " : "   ") + p.name) { mine.use(p, on: synth) } }
                Menu("Delete a preset of yours") { ForEach(mine.synths, id: \.name) { p in Button(p.name) { mine.deleteSynth(p.name) } } }
            }
            Divider()
            ForEach(SynthModel.presets.indices, id: \.self) { i in
                if let group = SynthModel.presetGroups.first(where: { $0.from == i }) { Text(group.name) }
                Button((synth.own == nil && synth.preset == i ? "✓ " : "   ") + SynthModel.presets[i].name) { synth.apply(preset: i); AppModel.shared.saveSoon() }
            }
        } label: {
            Text(synth.own ?? SynthModel.presets[min(synth.preset, SynthModel.presets.count - 1)].name)
                .font(Theme.label(10)).foregroundStyle(Zone.synth.color)
        }
        .menuStyle(.borderlessButton)
        .frame(width: 84, height: 18)
        .spot("synth.preset\(synth.index)")
        .help("Presets: your own and the ready ones. Save this sound as… keeps the synth as it is now.")
    }

    private var selectors: some View {
        HStack(spacing: 6) {
            // The waves are the synth's own sound: they rest while a plug-in sounds in its place.
            let plugged = AppModel.shared.plugins.slot("inst\(synth.index)").map { $0.loaded && $0.enabled } ?? false
            Group {
                Text("OSC 1").font(Theme.label(8.5)).foregroundStyle(Theme.faint).fixedSize()
                Segments(options: SynthModel.waveNames, selected: synth.wave1, tint: Zone.synth.color) { synth.setWave(0, $0) }
                Text("OSC 2").font(Theme.label(8.5)).foregroundStyle(Theme.faint).fixedSize()
                Segments(options: SynthModel.waveNames, selected: synth.wave2, tint: Zone.synth.color) { synth.setWave(1, $0) }
            }
            .opacity(plugged ? 0.28 : 1).disabled(plugged)
            Spacer(minLength: 4)
            Chip(text: "PIANO", on: AppModel.shared.keyboardShown, tint: Zone.synth.color) { AppModel.shared.keyboardShown.toggle(); AppModel.shared.saveSoon() }
                .fixedSize().spot("synth.piano")
                .help("Show or put away the piano keyboard in this panel. With the pads playing the instrument it is not needed; the computer keyboard and MIDI play either way.")
            Chip(text: "−") { synth.shiftOctave(-1) }
            Text("OCT \(synth.octave >= 0 ? "+" : "")\(synth.octave)").font(Theme.mono(9)).foregroundStyle(Theme.dim).fixedSize()
            Chip(text: "+") { synth.shiftOctave(1) }
        }
    }

    private var arpRow: some View {
        HStack(spacing: 6) {
            Pad(trigger: synth.arp).frame(width: 40)
            Segments(options: SynthModel.arpModes, selected: synth.arpMode, tint: Zone.synth.color) { synth.setArp(mode: $0) }
            // Slow to fast: a whole bar, half a bar, then the quarter down to the thirty-second.
            Segments(options: Synth.arpOrder.map { Synth.arpNames[$0] }, selected: Synth.arpOrder.firstIndex(of: synth.arpRate) ?? 2, tint: Zone.synth.color) { synth.setArp(rate: Synth.arpOrder[$0]) }
            Chip(text: "\(synth.arpOctaves) OCT") { synth.setArp(octaves: synth.arpOctaves % 3 + 1) }
            Pad(trigger: synth.latch).frame(width: 52)
            Spacer(minLength: 0)
        }
    }
}

/// The synth, drawn: the path a note takes from the oscillators through the filter and the
/// envelopes to what is heard. Everything here is read from the same numbers the sound is made
/// from, so turning a knob shows at once what it does.
struct SynthScope: View {
    let synth: SynthModel

    var body: some View {
        Drawn(fps: 30) { ctx, size, _ in
            let p = synth.engine.params, e = synth.engine
            let gap: CGFloat = 6
            let shares: [CGFloat] = [0.2, 0.27, 0.27, 0.26]
            let room = size.width - gap * 3
            var x: CGFloat = 0
            var cells: [CGRect] = []
            for share in shares { cells.append(CGRect(x: x, y: 0, width: room * share, height: size.height)); x += room * share + gap }
            let green = Zone.synth.color, blue = Theme.hue(0.55, 0.6)
            let names = ["OSC", "FILTER", "ENVELOPES", "OUTPUT"]
            for (i, cell) in cells.enumerated() {
                ctx.fill(Path(roundedRect: cell, cornerRadius: 7), with: .linearGradient(Gradient(colors: [Color.black.opacity(0.55), Color.black.opacity(0.3)]),
                                                                                         startPoint: CGPoint(x: 0, y: cell.minY), endPoint: CGPoint(x: 0, y: cell.maxY)))
                ctx.stroke(Path(roundedRect: cell.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 7), with: .color(Color.white.opacity(0.08)), lineWidth: 1)
                ctx.draw(Text(names[i]).font(Theme.label(7.5)).foregroundStyle(Theme.faint), at: CGPoint(x: cell.minX + 6, y: cell.minY + 8), anchor: .leading)
            }
            func area(_ i: Int) -> CGRect { cells[i].insetBy(dx: 7, dy: 6).offsetBy(dx: 0, dy: 5).insetBy(dx: 0, dy: 4) }

            // 1. Two cycles of what the oscillators add up to, before the filter.
            do {
                let r = area(0)
                let mixA = cosf(p.oscMix * .pi / 2), mixB = sinf(p.oscMix * .pi / 2)
                let ratio = powf(2, p.osc2Semi / 12), fm = Synth.fmDepth(p.fm)
                let count = max(24, Int(r.width))
                var values = [Float](repeating: 0, count: count)
                var peak: Float = 1
                for i in 0..<count {
                    let t = Float(i) / Float(count - 1) * 2
                    let second = Synth.shape(p.osc2Wave, t * ratio, width: p.pulseWidth, table: p.table2, position: p.pos2)
                    let v = (Synth.shape(p.osc1Wave, t + fm * second, width: p.pulseWidth, table: p.table1, position: p.pos1) * mixA + second * mixB) * 0.7 + sinf(.pi * t) * p.sub * 0.7
                    values[i] = v; peak = max(peak, abs(v))
                }
                var line = Path()
                for i in 0..<count {
                    let pt = CGPoint(x: r.minX + CGFloat(i) / CGFloat(count - 1) * r.width, y: r.midY - CGFloat(values[i] / peak) * r.height * 0.46)
                    if i == 0 { line.move(to: pt) } else { line.addLine(to: pt) }
                }
                ctx.stroke(Path { $0.move(to: CGPoint(x: r.minX, y: r.midY)); $0.addLine(to: CGPoint(x: r.maxX, y: r.midY)) }, with: .color(Color.white.opacity(0.08)), lineWidth: 1)
                ctx.stroke(line, with: .color(green), style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
            }

            // 2. What the filter lets through, from 20 Hz to 20 kHz: where it sits by the knob (dim),
            //    and where the envelope has pushed it for the note that is sounding (bright).
            do {
                let r = area(1)
                func curve(_ cut: Double) -> Path {
                    var line = Path()
                    let count = max(24, Int(r.width / 2))
                    for i in 0..<count {
                        let f = 20 * pow(1000, Double(i) / Double(count - 1))
                        let db = max(-42, min(18, SynthFilter.response(f, cut: cut, reso: p.reso, kind: p.filterKind)))
                        let pt = CGPoint(x: r.minX + CGFloat(i) / CGFloat(count - 1) * r.width, y: r.minY + CGFloat((18 - db) / 60) * r.height)
                        if i == 0 { line.move(to: pt) } else { line.addLine(to: pt) }
                    }
                    return line
                }
                let base = 30 * pow(600, Double(p.cutoff))
                let now = e.watchActive ? Double(e.watchCut) : base
                if e.watchActive { ctx.stroke(curve(base), with: .color(blue.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [3, 3])) }
                var fill = curve(now)
                fill.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); fill.addLine(to: CGPoint(x: r.minX, y: r.maxY)); fill.closeSubpath()
                ctx.fill(fill, with: .linearGradient(Gradient(colors: [blue.opacity(0.35), blue.opacity(0.02)]), startPoint: CGPoint(x: 0, y: r.minY), endPoint: CGPoint(x: 0, y: r.maxY)))
                ctx.stroke(curve(now), with: .color(blue), style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
                let hz = now < 1000 ? "\(Int(now)) Hz" : String(format: "%.1f kHz", now / 1000)
                ctx.draw(Text(hz).font(Theme.mono(7.5)).foregroundStyle(blue.opacity(0.9)), at: CGPoint(x: cells[1].maxX - 6, y: cells[1].minY + 8), anchor: .trailing)
            }

            // 3. The two envelopes: how the filter (blue) and the loudness (green) move over a note:
            //    attack, decay, the level held while the key is down, release. The dot is the sounding note.
            do {
                let r = area(2)
                // Short times would vanish next to long ones, so widths go by the square root of the time.
                func widths(_ a: Float, _ d: Float, _ rel: Float) -> (CGFloat, CGFloat, CGFloat) { (CGFloat(sqrtf(a)), CGFloat(sqrtf(d)), CGFloat(sqrtf(rel))) }
                let fw = widths(p.fA, p.fD, p.fR), aw = widths(p.aA, p.aD, p.aR)
                let hold: CGFloat = 0.45
                let total = max(fw.0 + fw.1 + fw.2, aw.0 + aw.1 + aw.2) + hold
                func envelope(_ w: (CGFloat, CGFloat, CGFloat), sustain: Float, level: Float, stage: Int, color: Color) {
                    let unit = r.width / total
                    let x0 = r.minX, x1 = x0 + w.0 * unit, x2 = x1 + w.1 * unit, x3 = x2 + hold * unit, x4 = x3 + w.2 * unit
                    func y(_ v: Float) -> CGFloat { r.maxY - CGFloat(v) * r.height }
                    var line = Path()
                    line.move(to: CGPoint(x: x0, y: y(0)))
                    let over = Synth.overshoot, bend = logf(over / (over - 1))
                    for i in 1...8 { let t = Float(i) / 8; line.addLine(to: CGPoint(x: x0 + (x1 - x0) * CGFloat(t), y: y(over * (1 - expf(-bend * t))))) }
                    for i in 1...12 { let t = Float(i) / 12; line.addLine(to: CGPoint(x: x1 + (x2 - x1) * CGFloat(t), y: y(sustain + (1 - sustain) * expf(-4 * t)))) }
                    line.addLine(to: CGPoint(x: x3, y: y(sustain)))
                    for i in 1...12 { let t = Float(i) / 12; line.addLine(to: CGPoint(x: x3 + (x4 - x3) * CGFloat(t), y: y(sustain * expf(-4 * t)))) }
                    ctx.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                    guard e.watchActive, stage != 0 else { return }
                    var dot = CGPoint(x: x0, y: y(level))
                    switch stage {
                    case 1: dot.x = x0 + (x1 - x0) * CGFloat(min(1, -logf(max(0.001, 1 - level / Synth.overshoot)) / logf(Synth.overshoot / (Synth.overshoot - 1))))
                    case 2:
                        let span = max(0.0001, 1 - sustain)
                        let t = level - sustain > span * 0.02 ? min(1, -logf(max(0.0001, (level - sustain) / span)) / 4) : 1
                        dot.x = t >= 0.98 ? (x2 + x3) / 2 : x1 + (x2 - x1) * CGFloat(t)
                    default:
                        let t = min(1, -logf(max(0.0001, level / max(0.0001, sustain))) / 4)
                        dot.x = x3 + (x4 - x3) * CGFloat(max(0, t))
                    }
                    ctx.fill(Path(ellipseIn: CGRect(x: dot.x - 3, y: dot.y - 3, width: 6, height: 6)), with: .color(.white))
                    ctx.stroke(Path(ellipseIn: CGRect(x: dot.x - 4.5, y: dot.y - 4.5, width: 9, height: 9)), with: .color(color.opacity(0.7)), lineWidth: 1)
                }
                envelope(fw, sustain: p.fS, level: e.watchFenv, stage: e.watchFStage, color: blue)
                envelope(aw, sustain: p.aS, level: e.watchAmp, stage: e.watchAmpStage, color: green)
                ctx.draw(Text("filter").font(Theme.label(7)).foregroundStyle(blue.opacity(0.9)), at: CGPoint(x: cells[2].maxX - 30, y: cells[2].minY + 8), anchor: .trailing)
                ctx.draw(Text("level").font(Theme.label(7)).foregroundStyle(green.opacity(0.9)), at: CGPoint(x: cells[2].maxX - 6, y: cells[2].minY + 8), anchor: .trailing)
            }

            // 4. What comes out, as it sounds: a few cycles of the newest note, held still on a rising crossing.
            do {
                let r = area(3)
                let mixer = AppModel.shared.mixer
                let mask = Mixer.synthScopeMask
                let end = mixer.synthScopeAt[synth.index]
                let ring = mixer.synthScope(synth.index)
                let period = e.watchActive && e.watchFreq > 20 ? Int(Float(mixer.sr) / e.watchFreq) : 400
                let span = min(2400, max(240, period * 3))
                var start = end - span - 8
                // Back to the nearest place the wave rises through zero, so the picture does not run.
                var back = 0
                while back < min(1500, period * 2), !(ring[(start - 1) & mask] < 0 && ring[start & mask] >= 0) { start -= 1; back += 1 }
                var line = Path()
                let count = max(24, Int(r.width))
                var loud: Float = 0
                for i in 0..<count { loud = max(loud, abs(ring[(start + i * span / count) & mask])) }
                // A quiet note is drawn larger so its shape can still be read; silence stays a flat line.
                let gain = 0.92 / max(0.12, loud)
                for i in 0..<count {
                    let v = ring[(start + i * span / count) & mask] * gain
                    let pt = CGPoint(x: r.minX + CGFloat(i) / CGFloat(count - 1) * r.width, y: r.midY - CGFloat(max(-1, min(1, v))) * r.height * 0.5)
                    if i == 0 { line.move(to: pt) } else { line.addLine(to: pt) }
                }
                ctx.stroke(Path { $0.move(to: CGPoint(x: r.minX, y: r.midY)); $0.addLine(to: CGPoint(x: r.maxX, y: r.midY)) }, with: .color(Color.white.opacity(0.08)), lineWidth: 1)
                ctx.stroke(line, with: .color(loud > 0.001 ? Color.white : Theme.faint), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
            }
        }
    }
}

// MARK: Instrument input

struct InputView: View {
    let input: InputModel
    /// The main input block: its header turns it to any of the inputs.
    var pages = false
    @Environment(AppModel.self) private var app

    private var pager: some View {
        Menu {
            ForEach(app.inputs) { other in
                Button((other.index == input.index ? "✓ " : "   ") + other.name + "  →  " + (app.strip(at: other.out)?.name ?? "?")) { app.inputPage = other.index }
            }
            Divider()
            Button("Add an input") { app.addInput(show: true) }.disabled(!app.canAddInput)
        } label: {
            Text("\(app.inputs.firstIndex { $0.index == input.index }.map { $0 + 1 } ?? 1) / \(app.inputs.count) ▾").font(Theme.label(9.5)).foregroundStyle(Theme.text).lineLimit(1)
                .padding(.horizontal, 6).frame(height: 16).background(KeyFace())
                .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).walkable().menuIndicator(.hidden).fixedSize()
        .help("Turn this block to another input, or add one (a microphone beside a guitar). Each input has its own settings and its own out.")
    }

    var body: some View {
        let _ = Debug.changes ? Self._printChanges() : ()
        Panel(input.index == 0 ? "INPUT" : input.name, .input, trailing: AnyView(HStack(spacing: 6) {
            OutPicker(out: input.out) { app.setOut(ofInput: input.index, to: $0) }
            if pages { pager }
        })) {
            VStack(spacing: 7) {
                Segments(options: InputKind.allCases.map(\.title), selected: input.kind.rawValue, tint: Zone.input.color) {
                    input.setKind(InputKind(rawValue: $0) ?? .guitar)
                }
                .frame(height: 22)
                HStack(spacing: 4) {
                    Chip(text: input.enabled ? "INPUT ON" : "OPEN INPUT", on: input.enabled, tint: Zone.input.color) {
                        app.setInputEnabled(!input.enabled)
                    }
                    Pad(trigger: input.monitor, label: "MONITOR").frame(width: 46)
                        .help("Send the input to the speakers. A microphone near the speakers will howl; switch this on with headphones.")
                    if input.kind != .line {
                        Menu {
                            ForEach(0..<Mixer.maxInputChannels, id: \.self) { c in
                                Button((c == input.source ? "✓ " : "   ") + "Input \(c + 1)") { input.setSource(c) }
                            }
                        } label: {
                            Text("IN \(input.source + 1) ▾").font(Theme.label(9.5)).foregroundStyle(Theme.text)
                                .padding(.horizontal, 6).frame(maxHeight: .infinity).background(KeyFace()).contentShape(Rectangle())
                        }
                        .menuStyle(.button).buttonStyle(.plain).walkable().menuIndicator(.hidden).fixedSize()
                        .help("The input of the sound card this is plugged into. A card with fewer inputs repeats its last one.")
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
                // The loop: what this input plays, recorded for a few bars and going round on the sequencer's bars.
                ScrollView(.horizontal, showsIndicators: false) { LoopChannel(input: input) }
                    .frame(height: 20).spot("input.loop")
                tuner.frame(maxHeight: .infinity)
                if !input.message.isEmpty {
                    Text(input.message).font(Theme.label(9)).foregroundStyle(Theme.dim).lineLimit(2).multilineTextAlignment(.center)
                }
            }
        }
    }

    private var levelRow: some View {
        Drawn(fps: 30) { ctx, size, _ in
                let db = linToDb(input.strip.level)
                let v = CGFloat(min(1, max(0, (db + 54) / 54)))
                ctx.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 3), with: .color(Theme.well))
                ctx.fill(Path(roundedRect: CGRect(x: 0, y: 0, width: size.width * v, height: size.height), cornerRadius: 3),
                         with: .color(db > -3 ? .red : Zone.input.color))
                let gr = CGFloat(min(1, -input.strip.reduction / 18))
                if gr > 0.01 {
                    ctx.fill(Path(CGRect(x: size.width * (1 - gr), y: size.height - 3, width: size.width * gr, height: 3)), with: .color(.yellow))
                }
        }
    }

    /// The tuner listens only while the input is open, and draws in a canvas.
    private var tuner: some View {
        Drawn(fps: 10) { ctx, size, _ in
                guard input.enabled else {
                    // Closed: say what opening it does, instead of an empty tuner.
                    let hint = Text("Press OPEN INPUT: your guitar, microphone or line input goes through these effects to the mixer's INPUT channel. While it is open a tuner is shown here.")
                        .font(.system(size: 10, weight: .medium)).foregroundStyle(Theme.faint)
                    ctx.draw(ctx.resolve(hint), in: CGRect(x: 4, y: 6, width: size.width - 8, height: size.height - 12))
                    return
                }
                let reading = PitchDetector.detect(ring: app.input.strip.tunerRing, sr: Float(app.mixer.sr))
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
    }
}

/// What an instrument sounds with, picked in a block's own header: Puls's synth, or a sampled sound of this Mac
/// (a violin, a piano...). Other plug-ins are picked in the ROUTING tab.
struct SoundPicker: View {
    let instrument: InstrumentModel
    @Environment(AppModel.self) private var app

    var body: some View {
        let slot = app.plugins.slot(instrument.pluginSlot)
        Menu {
            Button((slot?.loaded == true ? "   " : "✓ ") + "Puls synth") { app.plugins.remove(instrument.pluginSlot) }
            Divider()
            ReadySoundItems(slot: instrument.pluginSlot)
        } label: {
            Text("♪ " + (slot?.loaded == true ? (slot?.name ?? "") : "Puls synth") + " ▾").font(Theme.label(9)).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: 92)
                .padding(.horizontal, 6).frame(height: 16).background(KeyFace())
                .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).walkable().menuIndicator(.hidden).fixedSize()
        .help("What this instrument sounds with: Puls's own synth, or a sampled sound that is on this Mac (a violin, a piano, strings...). More plug-ins are in the ROUTING tab.")
    }
}

/// The out a block's sound goes to, picked in the block's own header: any mixer channel, or a new one.
struct OutPicker: View {
    let out: Int
    /// A name a caption can point at this picker by.
    var name: String? = nil
    let set: (Int) -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        if let name { menu.spot(name) } else { menu }
    }

    private var menu: some View {
        Menu {
            ForEach(app.strips) { strip in
                Button((strip.index == out ? "✓ " : "   ") + strip.name) { set(strip.index) }
            }
            Divider()
            Button("New out (a mixer channel of its own)") { if let strip = app.addOut() { set(strip.index) } }.disabled(!app.canAddOut)
        } label: {
            Text("→ " + (app.strip(at: out)?.name ?? "?") + " ▾").font(Theme.label(9)).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: 76)
                .padding(.horizontal, 6).frame(height: 16).background(KeyFace())
                .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).walkable().menuIndicator(.hidden).fixedSize()
        .help("The out (mixer channel) this goes to. Pick another, or add a new one and send it there.")
    }
}

/// Says whether the keyboard (computer and MIDI) is on this instrument, and hands it over when clicked.
struct KeyboardOwner: View {
    var index = 0
    @Environment(AppModel.self) private var app

    var body: some View {
        let mine = app.keys == index
        Button { app.setKeys(index) } label: {
            Text(app.typing && mine ? "TYPING · Esc" : (mine ? "KEYS HERE" : "TAKE KEYS"))
                .font(Theme.label(8.5))
                .foregroundStyle(app.typing && mine ? Color.orange : (mine ? Zone.synth.color : Theme.dim))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 6).frame(height: 16)
                .background(KeyFace(on: false, edge: mine ? Zone.synth.color : nil))
        }
        .buttonStyle(.plain).walkable()
        .help(mine ? "The computer keyboard and MIDI notes play this instrument. A S D F G H J K L are the white keys, W E T Y U O P the black keys, Z and X the octave. While in a text field, Esc or a click outside gives the keyboard back."
                   : "Click to play this instrument from the computer keyboard and MIDI")
    }
}

/// How loud a plug-in instrument plays: sampled sounds come out quieter than the synth and the drums,
/// so each is turned up or down here. A step is about 2 dB.
struct PluginLevel: View {
    let id: String
    @Environment(AppModel.self) private var app

    var body: some View {
        let gain = app.plugins.gain(id)
        HStack(spacing: 2) {
            Text("LEVEL").font(Theme.label(8.5)).foregroundStyle(Theme.faint)
            Chip(text: "−") { app.plugins.setGain(id, gain / 1.26) }.frame(width: 20)
            Text(String(format: "%+.0f dB", 20 * log10(Double(max(0.01, gain))))).font(Theme.mono(9, .bold)).foregroundStyle(Theme.text).frame(width: 40)
            Chip(text: "+") { app.plugins.setGain(id, gain * 1.26) }.frame(width: 20)
        }
        .frame(height: 20).spot("plugin.level")
        .help("How loud this plug-in's sound plays against the rest: a sampled instrument is quiet by itself. Kept with the session.")
    }
}

/// A part of a panel that has nothing to say now (the synth's own knobs while a plug-in sounds in its
/// place): dimmed, and it takes no hand.
struct Resting: ViewModifier {
    let on: Bool

    func body(content: Content) -> some View {
        content.opacity(on ? 0.28 : 1)
            .overlay {
                if on { Island(touch: Touch(down: { _, _, _ in }, move: { _ in }, up: { _ in })) { Color.black.opacity(0.001) } }
            }
    }
}

/// An instrument's own block: what it is, where it goes and the few things turned while playing.
/// OPEN turns the main synth panel to it for everything else.
struct InstrumentCard: View {
    let instrument: InstrumentModel
    @Environment(AppModel.self) private var app

    var body: some View {
        let synth = instrument.synth
        let plug = app.plugins.slot(instrument.pluginSlot).flatMap { $0.loaded && $0.enabled ? $0 : nil }
        let onPads = app.pads.noteTarget == instrument.index && (app.pads.mode == .notes || (app.pads.mode == .split && !app.pads.splitFX))
        Panel(instrument.name, .synth, trailing: AnyView(HStack(spacing: 6) {
            SoundPicker(instrument: instrument)
            OutPicker(out: instrument.out) { app.setOut(of: instrument.index, to: $0) }
        })) {
            VStack(spacing: 5) {
                HStack(spacing: 6) {
                    if let plug {
                        // A plug-in sounds here: its own window holds its controls.
                        VStack(alignment: .leading, spacing: 3) {
                            Text(plug.name).font(Theme.label(9.5)).foregroundStyle(Theme.text).lineLimit(1)
                            HStack(spacing: 6) {
                                Chip(text: "WINDOW") { app.plugins.openWindow(plug.id) }.fixedSize().frame(height: 20)
                                    .help("Open the plug-in's own window: its sounds and its controls")
                                PluginLevel(id: plug.id)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        SynthScope(synth: synth).frame(maxWidth: .infinity, maxHeight: .infinity)
                        .overlay(alignment: .topTrailing) {
                            Chip(text: "WAVES") { WavesWindow.shared.open(synth.index) }.fixedSize().frame(height: 15).padding(3)
                                .help("Open the wave functions of this synth in a window: each oscillator, their sum, the filter, the envelopes, the output and its harmonics, with the sums worked out for the note you play")
                        }
                        ForEach(["cutoff", "reso", "ar", "volume"], id: \.self) { key in
                            if let p = synth.knobs[key] { Knob(param: p, size: 28) }
                        }
                    }
                }
                .frame(maxHeight: .infinity)
                HStack(spacing: 4) {
                    KeyboardOwner(index: instrument.index)
                    Chip(text: onPads ? "PADS HERE" : "TAKE PADS", on: onPads, tint: Zone.pads.color) {
                        app.pads.releaseAll()
                        app.pads.noteTarget = instrument.index
                        if app.pads.mode == .split { app.pads.splitFX = false } else { app.pads.mode = .notes }
                        app.saveSoon()
                    }
                    .fixedSize().frame(height: 16).spot("inst\(instrument.index).pads")
                    .help("Play this instrument from the pads: the NOTES face, or the top rows of the SPLIT face")
                    Spacer(minLength: 0)
                    Chip(text: "⤢ OPEN") {
                        app.layout.open(.synth)
                        app.synthPage = instrument.index
                    }
                    .fixedSize().frame(height: 16).spot("inst\(instrument.index).open")
                    .help("Turn the big synth panel to this instrument: every knob, the presets and the keyboard")
                }
                .frame(height: 16)
            }
        }
        .spot("inst\(instrument.index)")
    }
}

/// A keyboard on its own for an instrument: for one that sounds with a plug-in, or to have a
/// second keyboard on screen without its synth panel.
struct KeysBlock: View {
    let instrument: InstrumentModel
    @Environment(AppModel.self) private var app

    var body: some View {
        let slot = app.plugins.slot(instrument.pluginSlot)
        Panel(instrument.name, .synth, trailing: AnyView(HStack(spacing: 6) {
            SoundPicker(instrument: instrument)
            OutPicker(out: instrument.out, name: "keys.\(instrument.index).out") { app.setOut(of: instrument.index, to: $0) }
            if slot?.loaded == true { Chip(text: "WINDOW") { app.plugins.openWindow(instrument.pluginSlot) }.fixedSize().frame(height: 18) }
            KeyboardOwner(index: instrument.index)
        })) {
            KeyboardView(synth: instrument.synth).frame(minHeight: 44, maxHeight: .infinity)
        }
        .spot("keys.\(instrument.index)")
    }
}
