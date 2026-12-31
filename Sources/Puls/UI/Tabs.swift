import SwiftUI
import AppKit

// MARK: Library

struct BrowserView: View {
    @Environment(AppModel.self) private var app
    @State private var selected: String?

    var body: some View {
        let _ = Debug.changes ? Self._printChanges() : ()
        @Bindable var lib = app.library
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    Image(systemName: "magnifyingglass").font(.system(size: 10)).foregroundStyle(Theme.faint)
                    TextField("Search track, artist or key", text: $lib.query)
                        .textFieldStyle(.plain).font(Theme.label(11)).foregroundStyle(Theme.text)
                }
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.well))
                if lib.scanning { ProgressView().controlSize(.small) }
                Text(lib.analysing > 0 ? "\(lib.filtered.count) tracks · \(lib.analysing) being analysed" : "\(lib.filtered.count) tracks")
                    .font(Theme.mono(9)).foregroundStyle(Theme.faint).fixedSize()
                    .help(lib.analysing > 0 ? "Tempo and key are being found in the background; this waits while a deck is playing" : "Number of tracks in the list")
                Chip(text: "ADD FOLDER") { lib.chooseFolder() }.frame(height: 24)
            }
            if lib.folders.isEmpty {
                VStack(spacing: 8) {
                    Text("No music folder yet").font(Theme.label(12)).foregroundStyle(Theme.dim)
                    Text("Add a folder, or drag a track from Finder onto a deck.\nTo try things out, press DEMO TRACK in a deck's header.")
                        .font(Theme.label(10)).foregroundStyle(Theme.faint).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                header
                if lib.filtered.isEmpty {
                    Text(lib.scanning ? "Scanning folder…" : (lib.query.isEmpty ? "No playable tracks found in these folders." : "No results for “\(lib.query)”."))
                        .font(Theme.label(10.5)).foregroundStyle(Theme.faint)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    RowList(items: lib.filtered, id: \.id, rowHeight: 24) { t in row(t) }
                }
                HStack(spacing: 4) {
                    ForEach(lib.folders, id: \.self) { f in
                        HStack(spacing: 3) {
                            Text(f.lastPathComponent).font(Theme.label(9)).foregroundStyle(Theme.dim).lineLimit(1)
                            Button { lib.remove(f) } label: { Image(systemName: "xmark").font(.system(size: 7, weight: .bold)) }
                                .buttonStyle(.plain).walkable().foregroundStyle(Theme.faint)
                                .help("Remove the folder from the library (the files are not touched)")
                        }
                        .padding(.horizontal, 6).frame(height: 18)
                        .background(Capsule().fill(Theme.well))
                    }
                    Spacer()
                }
            }
        }
    }

    private func column(_ title: String, _ key: Library.SortKey, width: CGFloat? = nil, alignment: Alignment = .leading) -> some View {
        Button { app.library.sort(by: key) } label: {
            HStack(spacing: 2) {
                Text(title).font(Theme.label(8.5)).tracking(0.8).lineLimit(1).fixedSize()
                if app.library.sortKey == key {
                    Image(systemName: app.library.ascending ? "chevron.up" : "chevron.down").font(.system(size: 6, weight: .bold))
                }
            }
            .foregroundStyle(app.library.sortKey == key ? Theme.text : Theme.faint)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: alignment)
            .frame(width: width, alignment: alignment)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).walkable()
    }

    private var header: some View {
        HStack(spacing: 6) {
            column("TRACK", .title).padding(.leading, 9).frame(minWidth: 50)
            column("ARTIST", .artist).frame(minWidth: 40)
            column("BPM", .bpm, width: 44, alignment: .trailing)
            column("KEY", .key, width: 62, alignment: .leading)
            Text("CUES").font(Theme.label(8.5)).tracking(0.8).foregroundStyle(Theme.faint).frame(width: 50, alignment: .leading)
                .help("The hot cues saved in the track, in their deck colours. Yellow line: the beat grid was corrected by hand.")
            column("TIME", .duration, width: 36, alignment: .trailing)
            Color.clear.frame(width: 44, height: 1)
        }
        .padding(.horizontal, 6)
    }

    private func row(_ t: LibTrack) -> some View {
        let isSel = selected == t.id
        let meta = app.store.tracks[t.id]
        // What is playing now: tracks in a key that mixes with it, at a tempo near it, are marked.
        let playing = app.decks.first { $0.playing && $0.loaded }
        let inKey = playing.map { !$0.key.isEmpty && !t.key.isEmpty && Camelot.compatible($0.key, t.key) && $0.url?.path != t.id } ?? false
        let inTempo = playing.map { $0.deck.effectiveBPM > 0 && t.bpm > 0 && abs(t.bpm / $0.deck.effectiveBPM - 1) < 0.06 } ?? false
        return HStack(spacing: 6) {
            HStack(spacing: 4) {
                Circle().fill(inKey ? Color.green : Color.clear).frame(width: 5, height: 5)
                    .help(inKey ? "In a key that mixes with the playing track" : "")
                Text(t.title).font(Theme.label(10.5)).foregroundStyle(Theme.text).lineLimit(1)
            }
            .frame(minWidth: 50, maxWidth: .infinity, alignment: .leading)
            Text(t.artist).font(Theme.label(10.5)).foregroundStyle(Theme.dim).lineLimit(1).frame(minWidth: 40, maxWidth: .infinity, alignment: .leading)
            Text(t.bpm > 0 ? String(format: "%.1f", t.bpm) : "…").font(Theme.mono(10))
                .foregroundStyle(t.bpm <= 0 ? Theme.faint : (inTempo ? Color.green : Theme.dim)).frame(width: 44, alignment: .trailing)
                .help(t.bpm <= 0 ? "Tempo not found yet" : (inTempo ? "Close to the playing track's tempo (within 6%)" : "Tempo"))
            // The key: its place on the wheel as a colour, its wheel name, and its note name.
            HStack(spacing: 4) {
                if let hue = Camelot.hue(t.key) {
                    Text(t.key).font(Theme.mono(9.5, .bold)).foregroundStyle(.black)
                        .frame(width: 27, height: 15)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Color(hue: hue, saturation: Camelot.parse(t.key)?.minor == true ? 0.55 : 0.75, brightness: 1)))
                    Text(Camelot.name(t.key)).font(Theme.label(9.5)).foregroundStyle(Theme.dim).lineLimit(1)
                } else {
                    Text(t.bpm > 0 ? "—" : "…").font(Theme.mono(10)).foregroundStyle(Theme.faint)
                }
            }
            .frame(width: 62, alignment: .leading)
            .help(Camelot.parse(t.key) == nil ? "Key not found yet" : "\(t.key) = \(Camelot.name(t.key)). The same colour and neighbouring colours mix well together.")
            // The marks kept with the track: its hot cues in their colours, and whether its grid was corrected.
            HStack(spacing: 2) {
                if let cues = meta?.cues {
                    ForEach(0..<min(8, cues.count), id: \.self) { i in
                        if cues[i] != nil { Circle().fill(CueColors.all[i]).frame(width: 5, height: 5) }
                    }
                }
                if meta?.edited == true { Rectangle().fill(Color.yellow).frame(width: 2, height: 9).padding(.leading, 1) }
            }
            .frame(width: 50, alignment: .leading)
            Text(t.duration > 0 ? String(format: "%d:%02d", Int(t.duration) / 60, Int(t.duration) % 60) : "")
                .font(Theme.mono(10)).foregroundStyle(Theme.faint).frame(width: 36, alignment: .trailing)
            HStack(spacing: 2) {
                Chip(text: "A", tint: Zone.deckA.color) { app.load(t.url, deck: 0) }.help("Load on deck A")
                Chip(text: "B", tint: Zone.deckB.color) { app.load(t.url, deck: 1) }.help("Load on deck B")
            }
            .frame(width: 44, height: 18)
        }
        .padding(.horizontal, 6)
        .frame(height: 24)
        .background(isSel ? Color.white.opacity(0.12) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { app.load(t.url) }
        .simultaneousGesture(TapGesture().onEnded { selected = t.id })
        .draggable(t.url)
    }
}

// MARK: Stage

/// A small slider for a modulation amount, -1...1 with the centre at none.
struct MiniSlider: View {
    let value: Float
    let tint: Color
    let change: (Float) -> Void
    @State private var start: Float?

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let x = CGFloat((value + 1) / 2) * w
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.well)
                Rectangle().fill(tint.opacity(0.8)).frame(width: abs(x - w / 2)).offset(x: min(x, w / 2))
                Rectangle().fill(Color.white.opacity(0.5)).frame(width: 1).offset(x: w / 2)
            }
            .clipShape(Capsule())
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                if start == nil { start = value }
                change(min(1, max(-1, (start ?? 0) + Float(g.translation.width / w) * 2)))
            }.onEnded { _ in start = nil; AppModel.shared.saveSoon() })
            .simultaneousGesture(TapGesture(count: 2).onEnded { change(0) })
        }
    }
}

struct StagePanel: View {
    @Environment(AppModel.self) private var app
    @State private var reloadCount = 0

    var body: some View {
        let stage = app.stage
        let scenes = StageRenderer.shared.scenes
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                ForEach(scenes.indices, id: \.self) { i in
                    Button { stage.scene = i; app.saveSoon() } label: {
                        VStack(spacing: 1) {
                            Text(scenes[i].name).font(Theme.label(11)).lineLimit(1)
                            Text(scenes[i].error == nil ? scenes[i].hint : "Did not compile").font(Theme.label(8)).opacity(0.75).lineLimit(1)
                        }
                        .foregroundStyle(stage.scene == i ? Color.black : (scenes[i].error == nil ? Theme.text : Color.red))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(RoundedRectangle(cornerRadius: 8).fill(stage.scene == i ? Zone.stage.color : Theme.well))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).walkable()
                }
            }
            .frame(height: 34)
            .id(reloadCount)

            HStack(spacing: 8) {
                Text("AUTO CHANGE").font(Theme.label(8.5)).foregroundStyle(Theme.faint).fixedSize()
                Segments(options: ["OFF", "8", "16", "32"], selected: [0, 8, 16, 32].firstIndex(of: stage.autoBars) ?? 0, tint: Zone.stage.color) {
                    stage.autoBars = [0, 8, 16, 32][$0]
                }
                .frame(width: 190)
                .help("How many bars until the scene changes by itself")
                Text(stage.autoBars == 0 ? "fixed" : "bars")
                    .font(.system(size: 9.5, weight: .medium)).foregroundStyle(Theme.dim).lineLimit(1)
                Spacer(minLength: 0)
                Pad(trigger: app.backdropButton, label: stage.backdrop ? "BACKDROP ON" : "BACKDROP OFF").frame(width: 124)
                    .help("Switch the visuals behind the controls on or off (V key). Off, the controls sit on a plain dark background; the second screen and HIDE are not affected.")
            }
            .frame(height: 22)

            // The look: two knobs for the whole picture, then eight macros. Rows and cells are laid out
            // by hand, each with its share of the width, so nothing can slide over its neighbour.
            HStack(alignment: .top, spacing: 8) {
                VStack(spacing: 4) {
                    Text("OVERALL").font(Theme.label(8)).tracking(0.8).foregroundStyle(Theme.faint)
                    Knob(param: stage.dim, size: 34).accessibilityHint("How much the background is dimmed, so the controls stay readable")
                    Knob(param: stage.bright, size: 34).accessibilityHint("Overall brightness of the visuals")
                }
                .frame(width: 48)
                Rectangle().fill(Theme.stroke).frame(width: 1)
                VStack(spacing: 4) {
                    Text("MACROS  ·  two signals can drive each knob: sound, the beat or another knob")
                        .font(Theme.label(8)).tracking(0.3).foregroundStyle(Theme.faint).lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(0..<2, id: \.self) { row in
                        HStack(spacing: 6) {
                            ForEach(0..<4, id: \.self) { col in
                                if row * 4 + col < stage.macros.count {
                                    macroCell(stage.macros[row * 4 + col]).frame(maxWidth: .infinity, maxHeight: .infinity)
                                } else {
                                    Color.clear.frame(maxWidth: .infinity)
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            HStack(spacing: 6) {
                Text("Put your own scene in the folder as a .metal file, then reload.")
                    .font(Theme.label(8.5)).foregroundStyle(Theme.faint).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 4)
                Chip(text: "SCENES FOLDER") { StageRenderer.shared.openScenesFolder() }.fixedSize()
                    .help("Opens the folder the scene files are in, in Finder")
                Chip(text: "RELOAD") { StageRenderer.shared.loadScenes(); reloadCount += 1 }.fixedSize()
                    .help("Compiles the scenes in the folder again without quitting the app")
            }
            .frame(height: 20)
            if let bad = scenes.first(where: { $0.error != nil }) {
                Text("\(bad.name): \(bad.error ?? "")").font(Theme.mono(8)).foregroundStyle(.red).lineLimit(2)
            }
        }
    }

    /// One macro: its knob, and under it the two signals that move it, each with how much.
    private func macroCell(_ m: Macro) -> some View {
        VStack(spacing: 3) {
            Knob(param: m.knob, size: 30).accessibilityHint(m.hint)
            ForEach(0..<2, id: \.self) { i in
                VStack(spacing: 1) {
                    sourceMenu(m, i)
                    MiniSlider(value: m.mods[i].amount, tint: Zone.stage.color) { m.mods[i].amount = $0 }.frame(height: 5)
                        .opacity(m.mods[i].source.isEmpty ? 0.25 : 1)
                        .help("How far this signal moves the knob: right for more, left to invert, double-click for none")
                }
            }
        }
        .padding(.horizontal, 5).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.04)))
    }

    private func sourceMenu(_ m: Macro, _ i: Int) -> some View {
        Menu {
            Button("Yok") { m.mods[i] = ModSlot(); app.saveSoon() }
            Divider()
            ForEach(StageModel.signals, id: \.id) { s in
                Button(s.name) { pick(m, i, s.id) }
            }
            Divider()
            ForEach(Zone.allCases.filter { $0 != .stage }, id: \.rawValue) { z in
                Menu(Registry.zoneName(z)) {
                    ForEach(Registry.shared.paramOrder.filter { Registry.shared.params[$0]?.zone == z }, id: \.self) { id in
                        Button(Registry.shared.params[id]?.name ?? id) { pick(m, i, id) }
                    }
                }
            }
        } label: {
            Text(m.mods[i].source.isEmpty ? "+ signal" : StageModel.signalName(m.mods[i].source)).font(Theme.label(8.5)).lineLimit(1)
                .foregroundStyle(m.mods[i].source.isEmpty ? Theme.faint : Zone.stage.color)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(height: 13)
        .help(m.mods[i].source.isEmpty ? "Pick a signal to move this knob: sound, the beat or another knob" : "The connected signal; click to change or remove it")
    }

    private func pick(_ m: Macro, _ i: Int, _ id: String) {
        m.mods[i].source = id
        if m.mods[i].amount == 0 { m.mods[i].amount = 0.5 }
        app.saveSoon()
    }
}

// MARK: MIDI

struct MidiPanel: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let midi = app.midi
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Chip(text: midi.learning ? "LEARNING" : "LEARN", on: midi.learning, tint: .yellow) { midi.learning.toggle() }
                    .frame(height: 24)
                Text(midi.learning ? (midi.learnTarget == nil ? "1. Click the control on screen you want to connect." : "2. Now move a MIDI control, or press a key on the computer keyboard.")
                     : "LEARN connects a control to a MIDI knob or pad, or to a key of the computer keyboard. A key presses a button; on a knob or fader it holds it at full while down.")
                    .font(Theme.label(10)).foregroundStyle(midi.learning ? Color.yellow : Theme.dim).lineLimit(2)
                Spacer()
            }
            HStack(spacing: 6) {
                Image(systemName: "pianokeys").font(.system(size: 11)).foregroundStyle(Theme.faint)
                Text(midi.sources.isEmpty ? "No MIDI device connected" : midi.sources.joined(separator: " · "))
                    .font(Theme.label(10)).foregroundStyle(midi.sources.isEmpty ? Theme.faint : Theme.text).lineLimit(1)
                Spacer()
                if midi.hasSMCPad {
                    Chip(text: "SET UP SMC-PAD", on: false, tint: Zone.pads.color) { midi.setUpSMCPad() }.fixedSize().spot("midi.smc")
                        .help("Connects every pad, knob and key of the M-VAVE SMC-PAD at once. ▶ starts the sequencer, ❚❚ stops everything, ● records what you play (one bar counted in, or from the next bar), ▶ held takes the last recording back, < > change what the pads play (hold <: LOOPS and back, hold >: LATCH). Knob 1 is REPEAT's speed, 3 the channel's FILTER, 2 and 4 envelope and release, 5 and 6 cutoff and resonance (on the drums 2, 4, 6 low, mid, high, and 5 the level), 7 and 8 walk the screen.")
                }
                Chip(text: "PAD MAP", on: false) { PadMapWindow.shared.open() }.fixedSize().spot("midi.map")
                    .help("The SMC-PAD drawn as it is connected now: what every knob, pad and key does. What you touch on it lights up.")
                Chip(text: "LOG", on: false) { Log.flush(); NSWorkspace.shared.activateFileViewerSelecting([Log.file]) }.fixedSize().spot("midi.log")
                    .help("Shows the file Puls writes down what your devices sent in, and what it did with it. It stays on this Mac.")
                if !midi.lastMessage.isEmpty { Text(midi.lastMessage).font(Theme.mono(9)).foregroundStyle(Zone.stage.color) }
            }
            if !midi.keyBindings.isEmpty {
                // Keys of the computer keyboard, each with what it does.
                HStack(spacing: 5) {
                    Image(systemName: "keyboard").font(.system(size: 11)).foregroundStyle(Theme.faint)
                    ForEach(midi.keyBindings.prefix(6)) { key in
                        Button { midi.removeKey(key.code) } label: {
                            Text(key.name + " → " + Registry.shared.title(key.target) + "  ✕").font(Theme.label(9)).foregroundStyle(Theme.text).lineLimit(1)
                                .padding(.horizontal, 6).frame(height: 18).background(KeyFace())
                        }
                        .buttonStyle(.plain).walkable()
                        .help("The \(key.name) key is connected to \(Registry.shared.title(key.target)). Click to disconnect it.")
                    }
                    if midi.keyBindings.count > 6 { Text("+\(midi.keyBindings.count - 6)").font(Theme.label(9)).foregroundStyle(Theme.dim) }
                    Spacer(minLength: 0)
                }
                .frame(height: 18)
            }
            // How the pads take a blow: fitted to the player's hand.
            HStack(spacing: 5) {
                Text("PAD FEEL").font(Theme.label(9)).foregroundStyle(Theme.dim)
                Chip(text: midi.blows == nil ? "CALIBRATE" : "CANCEL", on: midi.blows != nil, tint: .yellow) { midi.calibrate() }.fixedSize().spot("midi.feel")
                if midi.feel != nil, midi.blows == nil {
                    Segments(options: MIDIManager.curves.map(\.name), selected: midi.feel?.curve ?? 1, tint: Zone.pads.color) { midi.feel?.curve = $0 }.frame(width: 150)
                        .help("LIGHT: a light touch is already loud. EVEN: as you strike. FIRM: loud only when you hit hard.")
                    Chip(text: "✕") { midi.feel = nil }.frame(width: 20).help("Back to what the device sends")
                }
                Text(midi.feelText).font(Theme.label(9.5)).foregroundStyle(midi.blows != nil ? Color.yellow : Theme.dim).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
            }
            .frame(height: 18)
            .help("Fits the pads of your device to your hand: strike eight times softly, then eight times hard, and your own softest to hardest fills the whole range.")
            // Four knobs that go with the hand: they turn whatever the pads play now.
            HStack(spacing: 5) {
                Text("KNOBS").font(Theme.label(9)).foregroundStyle(Theme.dim)
                ForEach(0..<PadsModel.handKnobs, id: \.self) { n in
                    Text("\(n + 1)  " + (app.pads.handParam(n).map { Registry.shared.title($0.id) } ?? "–"))
                        .font(Theme.label(9)).foregroundStyle(midi.binding(for: "hand.\(n + 1)") != nil ? Theme.text : Theme.dim).lineLimit(1).minimumScaleFactor(0.6)
                        .padding(.horizontal, 5).frame(maxWidth: .infinity).frame(height: 18).background(KeyFace())
                        .modifier(Learnable(id: "hand.\(n + 1)"))
                }
            }
            .frame(height: 18).spot("midi.hand")
            .help("Four knobs of your device that turn what the pads play: on a synth its cutoff, resonance, envelope and release, on the drums their channel's filter and tone, on FX how much of each unit is heard. Connect them with LEARN.")
            if midi.bindings.isEmpty {
                Text(midi.keyBindings.isEmpty ? "Nothing connected yet." : "No MIDI controls connected yet.").font(Theme.label(10)).foregroundStyle(Theme.faint)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                RowList(items: midi.bindings, id: \.id, rowHeight: 22, spacing: 2) { b in
                            HStack(spacing: 8) {
                                Text(b.source).font(Theme.mono(9.5)).foregroundStyle(Theme.dim).frame(width: 130, alignment: .leading)
                                Image(systemName: "arrow.right").font(.system(size: 8)).foregroundStyle(Theme.faint)
                                Text(Registry.shared.title(b.target)).font(Theme.label(10.5)).foregroundStyle(Theme.text).lineLimit(1)
                                Spacer()
                                if Registry.shared.params[b.target] != nil {
                                    Menu(b.mode.title) {
                                        ForEach(MIDIBinding.Mode.allCases, id: \.rawValue) { m in
                                            Button(m.title) { midi.setMode(b, m) }
                                        }
                                    }
                                    .menuStyle(.borderlessButton).font(Theme.label(9)).frame(width: 120)
                                    .help("Jog wheels and endless knobs work relatively")
                                }
                                Button { midi.remove(b) } label: { Image(systemName: "trash").font(.system(size: 10)) }
                                    .buttonStyle(.plain).walkable().foregroundStyle(Theme.dim)
                            }
                            .padding(.horizontal, 6).frame(height: 22)
                            .background(RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(0.04)))
                }
            }
        }
    }
}

// MARK: Settings

struct SettingsPanel: View {
    @Environment(AppModel.self) private var app

    private func deviceMenu(_ title: String, current: String?, input: Bool) -> some View {
        let list = app.devices.filter { input ? $0.inputs > 0 : $0.outputs > 0 }
        let name = list.first(where: { $0.uid == current })?.name ?? "System default"
        return HStack(spacing: 8) {
            Text(title).font(Theme.label(10)).foregroundStyle(Theme.dim).frame(width: 60, alignment: .leading)
            Menu(name) {
                Button("System default") { set(nil, input) }
                ForEach(list) { d in
                    Button("\(d.name) (\(input ? d.inputs : d.outputs) channels)") { set(d.uid, input) }
                }
            }
            .menuStyle(.borderlessButton).font(Theme.label(10.5))
            .padding(.horizontal, 6).frame(height: 22)
            .background(RoundedRectangle(cornerRadius: 6).fill(Theme.well))
        }
    }

    private func set(_ uid: String?, _ input: Bool) {
        if input { app.inputUID = uid } else { app.outputUID = uid }
        app.startAudio()
        app.saveSoon()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            deviceMenu("OUTPUT", current: app.outputUID, input: false)
            deviceMenu("INPUT", current: app.inputUID, input: true)
            HStack(spacing: 8) {
                Text("LOOK").font(Theme.label(10)).foregroundStyle(Theme.dim).frame(width: 60, alignment: .leading)
                Segments(options: Skin.all.map(\.name), selected: app.skin, tint: .white) { app.setSkin($0) }
                    .frame(height: 22)
                    .help(Skin.all.map { $0.name + ": " + $0.about }.joined(separator: ".  ") + ".")
            }
            HStack(spacing: 8) {
                Text("SHOWS").font(Theme.label(10)).foregroundStyle(Theme.dim).frame(width: 60, alignment: .leading)
                Chip(text: "CAPTIONS", on: app.tutor.captions, tint: .yellow) { app.tutor.captions.toggle() }.fixedSize().frame(height: 22)
                    .help("The text a show or tutorial writes on screen. Off, it plays without the text; the sound and the timing stay the same.")
                Chip(text: "POINTERS", on: app.tutor.pointers, tint: .yellow) { app.tutor.pointers.toggle() }.fixedSize().frame(height: 22)
                    .help("The yellow frame a show or tutorial puts around the control it is talking about. Off, nothing is framed; the sound and the timing stay the same.")
                Text("both off: a clean screen for an audience").font(Theme.mono(9)).foregroundStyle(Theme.faint).lineLimit(1)
            }
            HStack(spacing: 8) {
                Text("BUFFER").font(Theme.label(10)).foregroundStyle(Theme.dim).frame(width: 60, alignment: .leading)
                Segments(options: ["64", "128", "256", "512"], selected: [64, 128, 256, 512].firstIndex(of: app.bufferFrames) ?? 1, tint: .white) {
                    app.bufferFrames = [64, 128, 256, 512][$0]
                    app.startAudio()
                    app.saveSoon()
                }
                .frame(height: 22)
                .help("A small buffer reduces delay on an instrument; make it bigger if the sound crackles")
            }
            HStack(spacing: 6) {
                Circle().fill(app.audioRunning ? Color.green : Color.red).frame(width: 7, height: 7)
                Text(app.audioError.isEmpty ? app.audioSummary : app.audioError)
                    .font(Theme.mono(9.5)).foregroundStyle(app.audioError.isEmpty ? Theme.dim : Color.red).lineLimit(2)
                Spacer()
                TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                    Text("Audio load \(Int(app.mixer.renderLoad * 100))%").font(Theme.mono(9.5)).foregroundStyle(Theme.dim)
                }
            }
            HStack(spacing: 8) {
                Text("RECORDINGS").font(Theme.label(9)).foregroundStyle(Theme.dim).frame(width: 70, alignment: .leading)
                Text(app.recording ? "Recording: " + (app.recordPath as NSString).lastPathComponent
                     : (app.recordPath.isEmpty ? "REC records your performance, and its sound to the Music › Puls folder" : "Last recording: " + (app.recordPath as NSString).lastPathComponent))
                    .font(Theme.mono(9)).foregroundStyle(app.recording ? Color.red : Theme.faint).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Chip(text: "OPEN FOLDER") {
                    let dir = FileManager.default.urls(for: .musicDirectory, in: .userDomainMask)[0].appendingPathComponent("Puls", isDirectory: true)
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(dir)
                }
                .fixedSize().frame(height: 20).help("Opens the folder the recordings are in, in Finder")
            }
            Divider().overlay(Theme.stroke)
            Text("SHORTCUTS").font(Theme.label(8.5)).tracking(0.8).foregroundStyle(Theme.faint)
            // More lines than fit: the list scrolls (two fingers, like the library).
            RowList(items: SettingsPanel.shortcuts, id: \.keys, rowHeight: 14, spacing: 3) { item in shortcut(item.keys, item.what) }
        }
    }

    private static let shortcuts: [(keys: String, what: String)] = [
        ("A S D F G H J K L  /  W E T Y U O P", "Synth notes"),
        ("Z  X", "Octave down / up"),
        ("1 2 3 4", "Deck A: play, cue, sync, loop"),
        ("7 8 9 0", "Deck B: play, cue, sync, loop"),
        ("←  →", "Crossfader"),
        ("[  ]", "Previous / next scene"),
        ("Tab", "Hide / show the controls"),
        ("V", "Visuals behind the controls on / off"),
        ("Esc", "Leave the text field: the keyboard plays the synth again"),
        ("⌘S   ⌘↩", "CODE: save / run"),
        ("two-finger scroll", "Turns the knob or fader under the pointer; scrolls a list"),
        ("Shift + drag,  double-click", "Fine adjustment,  back to default"),
        ("KEY LEARN", "Connect any other key to a button: see the MIDI tab"),
    ]

    private func shortcut(_ keys: String, _ what: String) -> some View {
        HStack(spacing: 8) {
            Text(keys).font(Theme.mono(9.5)).foregroundStyle(Theme.text).frame(width: 210, alignment: .leading)
            Text(what).font(Theme.label(10)).foregroundStyle(Theme.dim)
        }
    }
}

struct TabsView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let _ = Debug.changes ? Self._printChanges() : ()
        Panel(app.tab.rawValue, .stage, trailing: AnyView(HStack(spacing: 4) {
            Segments(options: AppModel.Tab.allCases.map(\.rawValue), selected: AppModel.Tab.allCases.firstIndex(of: app.tab) ?? 0, tint: .white) {
                app.tab = AppModel.Tab.allCases[$0]
            }
            .frame(height: 18)
            if app.tabsInDrawer {
                Chip(text: "DOCK") { app.dockTabs() }.fixedSize().frame(height: 18).spot("drawer.dock")
                    .help("Put the tabs back on the surface as a block")
                Chip(text: "✕") { app.drawerOpen = false }.frame(width: 22, height: 18).help("Shut the drawer")
            }
        })) {
            switch app.tab {
            case .library: BrowserView()
            case .stage: StagePanel()
            case .code:
                if app.codeExpanded {
                    VStack(spacing: 8) {
                        Text("The code is open in its own window").font(Theme.label(11)).foregroundStyle(Theme.dim)
                        Chip(text: "BRING BACK HERE") { app.codeExpanded = false }.fixedSize().frame(height: 22)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    CodePanel()
                }
            case .plugins: PluginsPanel()
            case .midi: MidiPanel()
            case .settings: SettingsPanel()
            }
        }
    }
}

// MARK: Plug-ins

/// Audio Unit plug-ins: an instrument for the keys and the sequencer to play, and an effect on
/// each channel and on the master. Each opens in a window of its own.
/// The ROUTING tab: what makes sound, and which out each of them goes to.
///
/// Three lists in one: the instruments (a Puls synth each, or a plug-in in its place), the other
/// sources (decks, input, drums), and the outs with the effect plug-in each can carry.
struct PluginsPanel: View {
    @Environment(AppModel.self) private var app

    private enum Kind {
        case heading(String)
        case instrument(InstrumentModel)
        case source(Int)
        case input(InputModel)
        case insert(String)
    }
    private struct Line: Identifiable {
        let id: String
        let kind: Kind
    }

    var body: some View {
        let plugins = app.plugins
        var lines: [Line] = [Line(id: "h.instruments", kind: .heading("INSTRUMENTS"))]
        for instrument in app.instruments { lines.append(Line(id: "i\(instrument.index)", kind: .instrument(instrument))) }
        lines.append(Line(id: "h.inputs", kind: .heading("INPUTS")))
        for input in app.inputs { lines.append(Line(id: "n\(input.index)", kind: .input(input))) }
        lines.append(Line(id: "h.sources", kind: .heading("OTHER SOURCES")))
        for i in app.routes.indices where i != Mixer.routeInput { lines.append(Line(id: "s\(i)", kind: .source(i))) }
        lines.append(Line(id: "h.outs", kind: .heading("OUTS  ·  INSERT EFFECT")))
        for slot in plugins.slots where slot.insert != nil { lines.append(Line(id: "o" + slot.id, kind: .insert(slot.id))) }
        return RowList(items: lines, id: \.id, rowHeight: 24, spacing: 3) { line in
            switch line.kind {
            case .heading(let title): heading(title)
            case .instrument(let instrument): instrumentRow(instrument)
            case .source(let i): sourceRow(i)
            case .input(let input): inputRow(input)
            case .insert(let id): if let slot = plugins.slot(id) { insertRow(slot) }
            }
        }
        .onAppear { plugins.scan() }
    }

    private func heading(_ title: String) -> some View {
        let plugins = app.plugins
        return HStack(spacing: 6) {
            Text(title).font(Theme.label(8.5)).tracking(0.8).foregroundStyle(Theme.faint)
            Spacer(minLength: 0)
            if title == "INSTRUMENTS" {
                Text(plugins.scanning ? "searching for VST3…" : (plugins.unreadable.isEmpty ? "" : "could not open: " + plugins.unreadable.joined(separator: ", ")))
                    .font(Theme.label(8.5)).foregroundStyle(Theme.faint).lineLimit(1)
                Chip(text: "RESCAN") { plugins.scan(fresh: true) }.fixedSize().frame(height: 18).opacity(plugins.scanning ? 0.35 : 1)
                    .help("Finds VST3 plug-ins you have just installed (\(plugins.vst3.count) found; Audio Units: \(plugins.effects.count) effects, \(plugins.instruments.count) instruments). Each plug-in is looked at in a separate helper process; a broken one cannot take Puls down. New Audio Units appear after the app is reopened.")
                Chip(text: "+ INSTRUMENT") { app.addInstrument(show: true) }.fixedSize().frame(height: 18).opacity(app.canAddInstrument ? 1 : 0.35)
                    .help("Add an instrument: another Puls synth with settings of its own; its panel comes onto the surface. A plug-in can then take its place. The LAYOUT menu in the top bar brings its panel or a keyboard for it back.")
                Chip(text: "+ DRUMS") { app.addDrums(show: true) }.fixedSize().frame(height: 18).opacity(app.canAddInstrument ? 1 : 0.35).spot("routing.addDrums")
                    .help("Add another drum machine beside the drums: a kit of its own, its own track in the sequencer, its own level and out. The pads reach it like any instrument.")
            } else if title == "INPUTS" {
                Chip(text: "+ INPUT") { app.addInput(show: true) }.fixedSize().frame(height: 18).opacity(app.canAddInput ? 1 : 0.35)
                    .help("Add an input: another strip for a microphone or instrument on another input of the sound card, with its own gate, compressor and tone, sent to an out of its own.")
            } else if title.hasPrefix("OUTS") {
                Chip(text: "+ OUT") { app.addOut() }.fixedSize().frame(height: 18).opacity(app.canAddOut ? 1 : 0.35)
                    .help("Add an out: a new mixer channel with its own EQ, filter, effect sends and fader")
            }
        }
    }

    /// The menu that picks the out something is sent to.
    private func outMenu(_ current: Int, pick: @escaping (Int) -> Void) -> some View {
        Menu {
            ForEach(app.strips) { strip in
                Button((strip.index == current ? "✓ " : "   ") + strip.name) { pick(strip.index) }
            }
        } label: {
            Text("→ " + (app.strip(at: current)?.name ?? "?") + " ▾").font(Theme.label(9.5)).foregroundStyle(Theme.text).lineLimit(1)
                .padding(.horizontal, 6).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background(KeyFace())
                .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).walkable().menuIndicator(.hidden)
        .frame(width: 84)
        .help("The out (mixer channel) this is sent to")
    }

    /// The menu that picks a plug-in for a place: VST3 first, then Audio Units.
    private func pluginMenu(_ slot: PluginsModel.Slot, none: String) -> some View {
        let plugins = app.plugins
        return Menu {
            Button((slot.loaded ? "   " : "✓ ") + none) { plugins.remove(slot.id) }
            Divider()
            if slot.insert == nil { ReadySoundItems(slot: slot.id) }
            let vst = plugins.vst3Choices(for: slot)
            if !vst.isEmpty {
                Section("VST3") {
                    ForEach(vst) { info in
                        Button((info.maker.isEmpty ? "" : info.maker + "  ·  ") + info.name) { plugins.load(slot.id, info) }
                    }
                }
            }
            Section("Audio Unit") {
                ForEach(plugins.choices(for: slot)) { info in
                    Button(info.maker + "  ·  " + info.name) { plugins.load(slot.id, info) }
                }
            }
        } label: {
            Text((slot.loading ? "opening…" : (slot.problem.isEmpty ? (slot.loaded ? slot.name : none) : slot.problem)) + " ▾")
                .font(Theme.label(10)).foregroundStyle(slot.problem.isEmpty ? (slot.loaded ? Theme.text : Theme.faint) : Color.red).lineLimit(1)
                .padding(.horizontal, 8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.well))
                .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).walkable().menuIndicator(.hidden)
    }

    private func instrumentRow(_ instrument: InstrumentModel) -> some View {
        let plugins = app.plugins
        let slot = plugins.slot(instrument.pluginSlot)
        return HStack(spacing: 5) {
            Menu {
                Button("Rename…") {
                    if let name = TextPrompt.ask(title: "Rename instrument", info: "The name shown in the lists.", value: instrument.name) { app.renameInstrument(instrument.index, name) }
                }
                if instrument.removable { Button("Remove this instrument") { app.removeInstrument(instrument.index) } }
            } label: {
                Text(instrument.name).font(Theme.label(9)).tracking(0.4).foregroundStyle(instrument.tint).lineLimit(1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).walkable().menuIndicator(.hidden)
            .frame(width: 66)
            .help("\(instrument.name): click to rename it" + (instrument.removable ? " or to remove it" : ""))
            if let slot {
                pluginMenu(slot, none: instrument.kit == nil ? "Puls synth" : "Puls drum kit")
                    .help("What this instrument sounds with: Puls's own synth, or a plug-in in its place. The keyboard, the arpeggiator and the sequencer play whichever is here.")
            }
            outMenu(instrument.out) { app.setOut(of: instrument.index, to: $0) }
            Chip(text: "KEYS", on: app.keys == instrument.index, tint: Zone.synth.color) { app.setKeys(instrument.index) }
                .frame(width: 40)
                .help("Play this instrument from the computer keyboard and MIDI")
            Chip(text: "WIN") { plugins.openWindow(instrument.pluginSlot) }.frame(width: 34).opacity(slot?.loaded == true ? 1 : 0.35)
                .help("Open the plug-in's own settings window")
        }
    }

    private func inputRow(_ input: InputModel) -> some View {
        HStack(spacing: 5) {
            Menu {
                Button("Rename…") {
                    if let name = TextPrompt.ask(title: "Rename input", info: "The name shown in the lists.", value: input.name) { app.renameInput(input.index, name) }
                }
                if input.removable { Button("Remove this input") { app.removeInput(input.index) } }
            } label: {
                Text(input.name).font(Theme.label(9)).tracking(0.4).foregroundStyle(Zone.input.color).lineLimit(1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).walkable().menuIndicator(.hidden)
            .frame(width: 66)
            .help("\(input.name): click to rename it" + (input.removable ? " or to remove it" : ""))
            Text(input.kind.title + "  ·  sound card input \(input.source + 1)" + (input.enabled ? "" : "  ·  closed"))
                .font(Theme.label(9)).foregroundStyle(Theme.faint).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            outMenu(input.out) { app.setOut(ofInput: input.index, to: $0) }
        }
    }

    private func sourceRow(_ i: Int) -> some View {
        HStack(spacing: 5) {
            Text(AppModel.routeNames[i]).font(Theme.label(9)).tracking(0.4).foregroundStyle(Theme.dim).frame(width: 66, alignment: .leading)
            Text(["The left deck", "The right deck", "Guitar, bass, microphone or line input", "The drum sounds the pads and the sequencer play"][i])
                .font(Theme.label(9)).foregroundStyle(Theme.faint).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            outMenu(app.routes[i]) { app.setRoute(i, to: $0) }
        }
    }

    private func insertRow(_ slot: PluginsModel.Slot) -> some View {
        let plugins = app.plugins
        return HStack(spacing: 5) {
            Text(slot.title).font(Theme.label(9)).tracking(0.4).foregroundStyle(Theme.dim).lineLimit(1).frame(width: 66, alignment: .leading)
            pluginMenu(slot, none: "no effect")
                .help("The effect plug-in the \(slot.title) out's sound goes through. It comes before the channel's EQ and the FX units.")
            Chip(text: slot.enabled ? "ON" : "OFF", on: slot.loaded && slot.enabled, tint: .green) { plugins.toggle(slot.id) }
                .frame(width: 40).opacity(slot.loaded ? 1 : 0.35)
                .help("Off, the sound carries on without going through the plug-in")
            Chip(text: "WIN") { plugins.openWindow(slot.id) }.frame(width: 34).opacity(slot.loaded ? 1 : 0.35)
                .help("Open the plug-in's own settings window")
        }
    }
}

/// The window of a VST3 that brings no panel of its own: its knobs as plain sliders.
enum PluginPlainPanel {
    static func view(for unit: PluginUnit) -> NSView {
        let host = NSHostingView(rootView: Panel(unit: unit, parameters: unit.parameters))
        host.frame.size = host.fittingSize
        return host
    }

    private struct Panel: View {
        let unit: PluginUnit
        let parameters: [(id: UInt32, name: String)]
        @State private var values: [UInt32: Double] = [:]

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                if parameters.isEmpty {
                    Text("This plug-in has no controls to set.").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                ForEach(parameters, id: \.id) { p in
                    HStack(spacing: 8) {
                        Text(p.name).font(.system(size: 11)).frame(width: 130, alignment: .leading).lineLimit(1)
                        Slider(value: Binding(get: { values[p.id] ?? unit.parameter(p.id) },
                                              set: { values[p.id] = $0; unit.setParameter(p.id, $0) }), in: 0...1)
                            .frame(width: 180)
                        Text(unit.parameterText(p.id)).font(.system(size: 10).monospacedDigit()).foregroundStyle(.secondary).frame(width: 70, alignment: .trailing).lineLimit(1)
                    }
                }
            }
            .padding(14)
            .frame(minWidth: 300)
        }
    }
}
