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
                    TextField("Parça, sanatçı ya da anahtar ara", text: $lib.query)
                        .textFieldStyle(.plain).font(Theme.label(11)).foregroundStyle(Theme.text)
                }
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.well))
                if lib.scanning { ProgressView().controlSize(.small) }
                Text("\(lib.filtered.count) parça").font(Theme.mono(9)).foregroundStyle(Theme.faint).fixedSize()
                Chip(text: "KLASÖR EKLE") { lib.chooseFolder() }.frame(height: 24)
            }
            if lib.folders.isEmpty {
                VStack(spacing: 8) {
                    Text("Henüz müzik klasörü yok").font(Theme.label(12)).foregroundStyle(Theme.dim)
                    Text("Bir klasör ekle ya da Finder'dan bir parçayı deck'in üstüne sürükle.\nDenemek için deck başlığındaki DEMO PARÇA'ya bas.")
                        .font(Theme.label(10)).foregroundStyle(Theme.faint).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                header
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(lib.filtered) { t in row(t) }
                    }
                }
                HStack(spacing: 4) {
                    ForEach(lib.folders, id: \.self) { f in
                        HStack(spacing: 3) {
                            Text(f.lastPathComponent).font(Theme.label(9)).foregroundStyle(Theme.dim).lineLimit(1)
                            Button { lib.remove(f) } label: { Image(systemName: "xmark").font(.system(size: 7, weight: .bold)) }
                                .buttonStyle(.plain).foregroundStyle(Theme.faint)
                                .help("Klasörü kitaplıktan çıkar (dosyalara dokunmaz)")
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
                Text(title).font(Theme.label(8.5)).tracking(0.8)
                if app.library.sortKey == key {
                    Image(systemName: app.library.ascending ? "chevron.up" : "chevron.down").font(.system(size: 6, weight: .bold))
                }
            }
            .foregroundStyle(app.library.sortKey == key ? Theme.text : Theme.faint)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: alignment)
            .frame(width: width, alignment: alignment)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var header: some View {
        HStack(spacing: 6) {
            column("PARÇA", .title)
            column("SANATÇI", .artist)
            column("BPM", .bpm, width: 48, alignment: .trailing)
            column("KEY", .key, width: 34, alignment: .trailing)
            column("SÜRE", .duration, width: 40, alignment: .trailing)
            Color.clear.frame(width: 44, height: 1)
        }
        .padding(.horizontal, 6)
    }

    private func row(_ t: LibTrack) -> some View {
        let isSel = selected == t.id
        return HStack(spacing: 6) {
            Text(t.title).font(Theme.label(10.5)).foregroundStyle(Theme.text).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Text(t.artist).font(Theme.label(10.5)).foregroundStyle(Theme.dim).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Text(t.bpm > 0 ? String(format: "%.1f", t.bpm) : "").font(Theme.mono(10)).foregroundStyle(Theme.dim).frame(width: 48, alignment: .trailing)
            Text(t.key).font(Theme.mono(10)).foregroundStyle(Theme.dim).frame(width: 34, alignment: .trailing)
            Text(t.duration > 0 ? String(format: "%d:%02d", Int(t.duration) / 60, Int(t.duration) % 60) : "")
                .font(Theme.mono(10)).foregroundStyle(Theme.faint).frame(width: 40, alignment: .trailing)
            HStack(spacing: 2) {
                Chip(text: "A", tint: Zone.deckA.color) { app.load(t.url, deck: 0) }
                Chip(text: "B", tint: Zone.deckB.color) { app.load(t.url, deck: 1) }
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
                            Text(scenes[i].error == nil ? scenes[i].hint : "Derlenmedi").font(Theme.label(8)).opacity(0.75).lineLimit(1)
                        }
                        .foregroundStyle(stage.scene == i ? Color.black : (scenes[i].error == nil ? Theme.text : Color.red))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(RoundedRectangle(cornerRadius: 8).fill(stage.scene == i ? Zone.stage.color : Theme.well))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(height: 34)
            .id(reloadCount)

            HStack(spacing: 8) {
                Text("OTOMATİK GEÇİŞ").font(Theme.label(8.5)).foregroundStyle(Theme.faint)
                Segments(options: ["KAPALI", "8", "16", "32"], selected: [0, 8, 16, 32].firstIndex(of: stage.autoBars) ?? 0, tint: Zone.stage.color) {
                    stage.autoBars = [0, 8, 16, 32][$0]
                }
                .help("Kaç ölçüde bir sahne değişsin")
                Spacer()
                Chip(text: stage.stageWindowOpen ? "SAHNE PENCERESİNİ KAPAT" : "SAHNEYİ AYRI EKRANA VER", on: stage.stageWindowOpen, tint: Zone.stage.color) {
                    StageWindow.shared.toggle()
                }
                Pad(trigger: app.hideUI, label: "ARAYÜZÜ GİZLE").frame(width: 104)
                    .help("Tab tuşu da aynısını yapar")
            }
            .frame(height: 22)

            HStack(alignment: .top, spacing: 6) {
                VStack(spacing: 2) {
                    Knob(param: stage.dim, size: 34)
                    Knob(param: stage.bright, size: 34)
                }
                Rectangle().fill(Theme.stroke).frame(width: 1)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                    ForEach(stage.macros) { macroCell($0) }
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)

            HStack(spacing: 6) {
                Text("Her makroya iki sinyal bağlanır: ses, vuruş ya da herhangi bir düğme.")
                    .font(Theme.label(8.5)).foregroundStyle(Theme.faint).lineLimit(1)
                Spacer()
                Chip(text: "SAHNE KLASÖRÜ") { StageRenderer.shared.openScenesFolder() }
                    .help("Kendi sahneni .metal dosyası olarak ekle")
                Chip(text: "YENİDEN YÜKLE") { StageRenderer.shared.loadScenes(); reloadCount += 1 }
            }
            .frame(height: 20)
            if let bad = scenes.first(where: { $0.error != nil }) {
                Text("\(bad.name): \(bad.error ?? "")").font(Theme.mono(8)).foregroundStyle(.red).lineLimit(2)
            }
        }
    }

    private func macroCell(_ m: Macro) -> some View {
        HStack(spacing: 4) {
            Knob(param: m.knob, size: 32).help(m.hint)
            VStack(spacing: 3) {
                ForEach(0..<2, id: \.self) { i in
                    VStack(spacing: 1) {
                        sourceMenu(m, i)
                        MiniSlider(value: m.mods[i].amount, tint: Zone.stage.color) { m.mods[i].amount = $0 }.frame(height: 5)
                            .opacity(m.mods[i].source.isEmpty ? 0.3 : 1)
                    }
                }
            }
        }
        .padding(4)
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
            Text(StageModel.signalName(m.mods[i].source)).font(Theme.label(8.5)).lineLimit(1)
                .foregroundStyle(m.mods[i].source.isEmpty ? Theme.faint : Theme.text)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(height: 13)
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
                Chip(text: midi.learning ? "ÖĞRENME AÇIK" : "MIDI ÖĞREN", on: midi.learning, tint: .yellow) { midi.learning.toggle() }
                    .frame(height: 24)
                Text(midi.learning ? (midi.learnTarget == nil ? "1. Ekranda bağlamak istediğin düğmeye dokun." : "2. Şimdi kontrolcüde düğmeyi çevir ya da tuşa bas.")
                     : "Klavyenin tuşları doğrudan synth'i çalar. Düğme ve pad'leri bağlamak için öğrenmeyi aç.")
                    .font(Theme.label(10)).foregroundStyle(midi.learning ? Color.yellow : Theme.dim).lineLimit(2)
                Spacer()
            }
            HStack(spacing: 6) {
                Image(systemName: "pianokeys").font(.system(size: 11)).foregroundStyle(Theme.faint)
                Text(midi.sources.isEmpty ? "Bağlı MIDI aygıtı yok" : midi.sources.joined(separator: " · "))
                    .font(Theme.label(10)).foregroundStyle(midi.sources.isEmpty ? Theme.faint : Theme.text).lineLimit(1)
                Spacer()
                if !midi.lastMessage.isEmpty { Text(midi.lastMessage).font(Theme.mono(9)).foregroundStyle(Zone.stage.color) }
            }
            if midi.bindings.isEmpty {
                Text("Henüz bağlantı yok.").font(Theme.label(10)).foregroundStyle(Theme.faint)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(midi.bindings) { b in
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
                                    .help("Jog ve sonsuz dönen düğmeler göreli çalışır")
                                }
                                Button { midi.remove(b) } label: { Image(systemName: "trash").font(.system(size: 10)) }
                                    .buttonStyle(.plain).foregroundStyle(Theme.dim)
                            }
                            .padding(.horizontal, 6).frame(height: 22)
                            .background(RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(0.04)))
                        }
                    }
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
        let name = list.first(where: { $0.uid == current })?.name ?? "Sistem varsayılanı"
        return HStack(spacing: 8) {
            Text(title).font(Theme.label(10)).foregroundStyle(Theme.dim).frame(width: 60, alignment: .leading)
            Menu(name) {
                Button("Sistem varsayılanı") { set(nil, input) }
                ForEach(list) { d in
                    Button("\(d.name) (\(input ? d.inputs : d.outputs) kanal)") { set(d.uid, input) }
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
            deviceMenu("ÇIKIŞ", current: app.outputUID, input: false)
            deviceMenu("GİRİŞ", current: app.inputUID, input: true)
            HStack(spacing: 8) {
                Text("TAMPON").font(Theme.label(10)).foregroundStyle(Theme.dim).frame(width: 60, alignment: .leading)
                Segments(options: ["64", "128", "256", "512"], selected: [64, 128, 256, 512].firstIndex(of: app.bufferFrames) ?? 1, tint: .white) {
                    app.bufferFrames = [64, 128, 256, 512][$0]
                    app.startAudio()
                    app.saveSoon()
                }
                .frame(height: 22)
                .help("Küçük tampon enstrümanda gecikmeyi azaltır; ses çıtırdarsa büyüt")
            }
            HStack(spacing: 6) {
                Circle().fill(app.audioRunning ? Color.green : Color.red).frame(width: 7, height: 7)
                Text(app.audioError.isEmpty ? app.audioSummary : app.audioError)
                    .font(Theme.mono(9.5)).foregroundStyle(app.audioError.isEmpty ? Theme.dim : Color.red).lineLimit(2)
                Spacer()
                TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                    Text("Ses yükü %\(Int(app.mixer.renderLoad * 100))").font(Theme.mono(9.5)).foregroundStyle(Theme.dim)
                }
            }
            if app.recording || !app.recordPath.isEmpty {
                Text((app.recording ? "Kaydediliyor: " : "Son kayıt: ") + app.recordPath)
                    .font(Theme.mono(9)).foregroundStyle(app.recording ? Color.red : Theme.faint).lineLimit(1).truncationMode(.middle)
            }
            Divider().overlay(Theme.stroke)
            Text("KISAYOLLAR").font(Theme.label(8.5)).tracking(0.8).foregroundStyle(Theme.faint)
            VStack(alignment: .leading, spacing: 3) {
                shortcut("A S D F G H J K L  /  W E T Y U O P", "Synth notaları")
                shortcut("Z  X", "Oktav aşağı / yukarı")
                shortcut("1 2 3 4", "Deck A: çal, cue, sync, loop")
                shortcut("7 8 9 0", "Deck B: çal, cue, sync, loop")
                shortcut("←  →", "Crossfader")
                shortcut("[  ]", "Önceki / sonraki sahne")
                shortcut("Tab", "Arayüzü gizle / göster")
            }
            Spacer(minLength: 0)
        }
    }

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
        Panel(app.tab.rawValue, .stage, trailing: AnyView(
            Segments(options: AppModel.Tab.allCases.map(\.rawValue), selected: AppModel.Tab.allCases.firstIndex(of: app.tab) ?? 0, tint: .white) {
                app.tab = AppModel.Tab.allCases[$0]
            }
            .frame(height: 18)
        )) {
            switch app.tab {
            case .library: BrowserView()
            case .stage: StagePanel()
            case .code:
                if app.codeExpanded {
                    VStack(spacing: 8) {
                        Text("Kod kendi penceresinde açık").font(Theme.label(11)).foregroundStyle(Theme.dim)
                        Chip(text: "BURAYA GERİ AL") { app.codeExpanded = false }.fixedSize().frame(height: 22)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    CodePanel()
                }
            case .midi: MidiPanel()
            case .settings: SettingsPanel()
            }
        }
    }
}
