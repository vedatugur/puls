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
                Text(lib.analysing > 0 ? "\(lib.filtered.count) parça · \(lib.analysing) analizde" : "\(lib.filtered.count) parça")
                    .font(Theme.mono(9)).foregroundStyle(Theme.faint).fixedSize()
                    .help(lib.analysing > 0 ? "Tempo ve key arka planda bulunuyor; bir deck çalarken bekler" : "Listedeki parça sayısı")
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
                if lib.filtered.isEmpty {
                    Text(lib.scanning ? "Klasör taranıyor…" : (lib.query.isEmpty ? "Bu klasörlerde çalınabilir parça bulunamadı." : "“\(lib.query)” için sonuç yok."))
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
        .buttonStyle(.plain)
    }

    private var header: some View {
        HStack(spacing: 6) {
            column("PARÇA", .title).padding(.leading, 9).frame(minWidth: 50)
            column("SANATÇI", .artist).frame(minWidth: 40)
            column("BPM", .bpm, width: 44, alignment: .trailing)
            column("TON", .key, width: 62, alignment: .leading)
            Text("İŞARET").font(Theme.label(8.5)).tracking(0.8).foregroundStyle(Theme.faint).frame(width: 50, alignment: .leading)
                .help("Parçada kayıtlı hot cue'lar, deck'teki renkleriyle. Sarı çizgi: vuruş ızgarası elle düzeltilmiş.")
            column("SÜRE", .duration, width: 36, alignment: .trailing)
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
                    .help(inKey ? "Çalan parçayla uyumlu tonda" : "")
                Text(t.title).font(Theme.label(10.5)).foregroundStyle(Theme.text).lineLimit(1)
            }
            .frame(minWidth: 50, maxWidth: .infinity, alignment: .leading)
            Text(t.artist).font(Theme.label(10.5)).foregroundStyle(Theme.dim).lineLimit(1).frame(minWidth: 40, maxWidth: .infinity, alignment: .leading)
            Text(t.bpm > 0 ? String(format: "%.1f", t.bpm) : "…").font(Theme.mono(10))
                .foregroundStyle(t.bpm <= 0 ? Theme.faint : (inTempo ? Color.green : Theme.dim)).frame(width: 44, alignment: .trailing)
                .help(t.bpm <= 0 ? "Tempo henüz bulunmadı" : (inTempo ? "Çalan parçanın temposuna yakın (%6 içinde)" : "Tempo"))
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
            .help(Camelot.parse(t.key) == nil ? "Ton henüz bulunmadı" : "\(t.key) = \(Camelot.name(t.key)). Aynı renk ve komşu renkler birbiriyle uyumlu karışır.")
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
                Chip(text: "A", tint: Zone.deckA.color) { app.load(t.url, deck: 0) }.help("Deck A'ya yükle")
                Chip(text: "B", tint: Zone.deckB.color) { app.load(t.url, deck: 1) }.help("Deck B'ye yükle")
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
                Text("OTOMATİK GEÇİŞ").font(Theme.label(8.5)).foregroundStyle(Theme.faint).fixedSize()
                Segments(options: ["KAPALI", "8", "16", "32"], selected: [0, 8, 16, 32].firstIndex(of: stage.autoBars) ?? 0, tint: Zone.stage.color) {
                    stage.autoBars = [0, 8, 16, 32][$0]
                }
                .frame(width: 190)
                .help("Kaç ölçüde bir sahne kendiliğinden değişsin")
                Text(stage.autoBars == 0 ? "sahne sabit kalır" : "ölçüde bir değişir")
                    .font(.system(size: 9.5, weight: .medium)).foregroundStyle(Theme.dim).lineLimit(1)
                Spacer(minLength: 0)
                Pad(trigger: app.backdropButton, label: stage.backdrop ? "ARKA GÖRSEL AÇIK" : "ARKA GÖRSEL KAPALI").frame(width: 124)
                    .help("Kontrollerin arkasındaki görseli aç ya da kapat (V tuşu). Kapalıyken düğmeler düz siyahın üstünde durur; ayrı ekran ve GİZLE etkilenmez.")
            }
            .frame(height: 22)

            // The look: two knobs for the whole picture, then eight macros. Rows and cells are laid out
            // by hand, each with its share of the width, so nothing can slide over its neighbour.
            HStack(alignment: .top, spacing: 8) {
                VStack(spacing: 4) {
                    Text("GENEL").font(Theme.label(8)).tracking(0.8).foregroundStyle(Theme.faint)
                    Knob(param: stage.dim, size: 34).help("Arka planın ne kadar karartılacağı: düğmeler okunaklı kalsın diye")
                    Knob(param: stage.bright, size: 34).help("Görselin genel parlaklığı")
                }
                .frame(width: 48)
                Rectangle().fill(Theme.stroke).frame(width: 1)
                VStack(spacing: 4) {
                    Text("MAKROLAR  ·  her düğmenin altına iki sinyal bağlanır: ses, vuruş ya da başka bir düğme")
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
                Text("Kendi sahneni .metal dosyası olarak klasöre koy, sonra yeniden yükle.")
                    .font(Theme.label(8.5)).foregroundStyle(Theme.faint).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 4)
                Chip(text: "SAHNE KLASÖRÜ") { StageRenderer.shared.openScenesFolder() }.fixedSize()
                    .help("Sahne dosyalarının durduğu klasörü Finder'da açar")
                Chip(text: "YENİDEN YÜKLE") { StageRenderer.shared.loadScenes(); reloadCount += 1 }.fixedSize()
                    .help("Klasördeki sahneleri uygulamayı kapatmadan yeniden derler")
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
            Knob(param: m.knob, size: 30).help(m.hint)
            ForEach(0..<2, id: \.self) { i in
                VStack(spacing: 1) {
                    sourceMenu(m, i)
                    MiniSlider(value: m.mods[i].amount, tint: Zone.stage.color) { m.mods[i].amount = $0 }.frame(height: 5)
                        .opacity(m.mods[i].source.isEmpty ? 0.25 : 1)
                        .help("Bu sinyal düğmeyi ne kadar oynatsın: sağa artırır, sola ters çevirir, çift tık sıfırlar")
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
            Text(m.mods[i].source.isEmpty ? "+ sinyal" : StageModel.signalName(m.mods[i].source)).font(Theme.label(8.5)).lineLimit(1)
                .foregroundStyle(m.mods[i].source.isEmpty ? Theme.faint : Zone.stage.color)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(height: 13)
        .help(m.mods[i].source.isEmpty ? "Bu düğmeyi oynatacak bir sinyal seç: ses, vuruş ya da başka bir düğme" : "Bağlı sinyal; değiştirmek ya da kaldırmak için tıkla")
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
            HStack(spacing: 8) {
                Text("KAYITLAR").font(Theme.label(9)).foregroundStyle(Theme.dim).frame(width: 70, alignment: .leading)
                Text(app.recording ? "Kaydediliyor: " + (app.recordPath as NSString).lastPathComponent
                     : (app.recordPath.isEmpty ? "REC çıkan sesi Müzik › Puls klasörüne kaydeder" : "Son kayıt: " + (app.recordPath as NSString).lastPathComponent))
                    .font(Theme.mono(9)).foregroundStyle(app.recording ? Color.red : Theme.faint).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Chip(text: "KLASÖRÜ AÇ") {
                    let dir = FileManager.default.urls(for: .musicDirectory, in: .userDomainMask)[0].appendingPathComponent("Puls", isDirectory: true)
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(dir)
                }
                .fixedSize().frame(height: 20).help("Kayıtların durduğu klasörü Finder'da açar")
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
                shortcut("V", "Kontrollerin arkasındaki görseli aç / kapat")
                shortcut("Esc", "Yazı alanından çık: klavye yeniden synth'i çalar")
                shortcut("⌘S   ⌘↩", "KOD: kaydet / başlat")
                shortcut("iki parmakla kaydır", "İmlecin altındaki düğmeyi ya da fader'ı çevirir")
                shortcut("Shift + sürükle,  çift tık", "İnce ayar,  varsayılana dön")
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
struct PluginsPanel: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let plugins = app.plugins
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text("Audio Unit: \(plugins.effects.count) efekt, \(plugins.instruments.count) enstrüman.  VST3: "
                     + (plugins.scanning ? "aranıyor…" : "\(plugins.vst3.filter { !$0.instrument }.count) efekt, \(plugins.vst3.filter { $0.instrument }.count) enstrüman.")
                     + (plugins.unreadable.isEmpty ? "" : "  Açılamayan: " + plugins.unreadable.joined(separator: ", ")))
                    .font(.system(size: 9.5, weight: .medium)).foregroundStyle(Theme.faint).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Chip(text: "YENİDEN TARA") { plugins.scan(fresh: true) }.fixedSize().opacity(plugins.scanning ? 0.35 : 1)
                    .help("Yeni kurduğun VST3 eklentilerini bulur. Her eklenti ayrı bir yardımcı süreçte açılıp bakılır; bozuk bir eklenti Puls'u kapatamaz. Yeni Audio Unit'ler uygulama yeniden açılınca gelir.")
            }
            ForEach(plugins.slots) { slot in
                HStack(spacing: 5) {
                    Text(slot.title).font(Theme.label(9)).tracking(0.6).foregroundStyle(slot.insert == nil ? Zone.synth.color : Theme.dim)
                        .frame(width: 74, alignment: .leading)
                    Menu {
                        if slot.loaded { Button("Kaldır") { plugins.remove(slot.id) }; Divider() }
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
                        Text((slot.loading ? "açılıyor…" : (slot.loaded ? slot.name : (slot.insert == nil ? "Puls synth" : "yok"))) + " ▾")
                            .font(Theme.label(10)).foregroundStyle(slot.loaded ? Theme.text : Theme.faint).lineLimit(1)
                            .padding(.horizontal, 8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Theme.well))
                            .contentShape(Rectangle())
                    }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                    .help(slot.insert == nil
                          ? "Klavyenin, arpejin ve dizinin çaldığı enstrüman. Bir eklenti seçersen Puls'un kendi synth'inin yerine o çalar; ses yine SYNTH kanalından geçer."
                          : "\(slot.title) kanalının sesinin geçeceği efekt eklentisi. Kanalın EQ'sundan ve FX ünitelerinden önce gelir.")
                    Chip(text: slot.enabled ? "AÇIK" : "KAPALI", on: slot.loaded && slot.enabled, tint: .green) { plugins.toggle(slot.id) }
                        .frame(width: 52).opacity(slot.loaded ? 1 : 0.35)
                        .help(slot.insert == nil ? "Kapalıyken yine Puls'un kendi synth'i çalar" : "Kapalıyken ses eklentiden geçmeden devam eder")
                    Chip(text: "PENCERE") { plugins.openWindow(slot.id) }.fixedSize().opacity(slot.loaded ? 1 : 0.35)
                        .help("Eklentinin kendi ayar penceresini aç")
                }
                .frame(height: 24)
                if !slot.problem.isEmpty {
                    Text(slot.problem).font(Theme.label(9)).foregroundStyle(.red).lineLimit(1).padding(.leading, 79)
                }
            }
            Spacer(minLength: 0)
        }
        .onAppear { plugins.scan() }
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
                    Text("Bu eklentinin ayarlanacak bir düğmesi yok.").font(.system(size: 11)).foregroundStyle(.secondary)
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
