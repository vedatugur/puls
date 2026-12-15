import SwiftUI
import AppKit

/// A plain code editor. The system's smart quotes and autocorrect are off: they break code.
struct CodeEditor: NSViewRepresentable {
    @Binding var text: String

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        guard let tv = scroll.documentView as? NSTextView else { return scroll }
        tv.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
        tv.textColor = NSColor(white: 0.93, alpha: 1)
        tv.insertionPointColor = .white
        tv.drawsBackground = false
        tv.isRichText = false
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.isGrammarCheckingEnabled = false
        tv.textContainerInset = NSSize(width: 6, height: 6)
        tv.delegate = context.coordinator
        tv.string = text
        CodeColors.apply(to: tv)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let tv = scroll.documentView as? NSTextView, tv.string != text else { return }
        tv.string = text
        CodeColors.apply(to: tv)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        let parent: CodeEditor
        init(_ parent: CodeEditor) { self.parent = parent }
        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            parent.text = tv.string
            CodeColors.apply(to: tv)
        }
    }
}

/// Colours for the code editor: comments step back, and the words that do things (times,
/// control names, the instruments) stand out, so a performance file can be read at a glance.
enum CodeColors {
    private static let plain = NSColor(white: 0.93, alpha: 1)
    private static let rules: [(NSRegularExpression, NSColor)] = {
        func rx(_ pattern: String) -> NSRegularExpression { try! NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]) }
        return [
            // numbers
            (rx(#"\b\d+(\.\d+)?\b"#), NSColor(calibratedRed: 0.55, green: 0.85, blue: 1.0, alpha: 1)),
            // the language's own words
            (rx(#"\b(const|let|var|function|return|if|else|for|of|in|while|true|false|null|undefined|new)\b"#), NSColor(calibratedRed: 1.0, green: 0.55, blue: 0.75, alpha: 1)),
            // what Puls adds: time, controls, instruments
            (rx(#"\b(at|ramp|every|now|bpm|done|onStop|set|get|reset|tap|press|release|want|scene|recall|snapshot|say|title|layer|tab|synth|drums|seq|deck|fx|mixer|clock|pattern|log)\b"#), NSColor(calibratedRed: 0.45, green: 1.0, blue: 0.75, alpha: 1)),
            // strings: control names, notes, patterns
            (rx(#"'[^'\n]*'|\"[^\"\n]*\"|`[^`]*`"#), NSColor(calibratedRed: 1.0, green: 0.82, blue: 0.45, alpha: 1)),
            // comments last, over everything inside them
            (rx(#"//[^\n]*"#), NSColor(white: 0.55, alpha: 1)),
        ]
    }()

    static func apply(to view: NSTextView) {
        guard let storage = view.textStorage else { return }
        let all = NSRange(location: 0, length: storage.length)
        // Colours only: the text, the selection and undo are left alone.
        storage.beginEditing()
        storage.addAttribute(.foregroundColor, value: plain, range: all)
        let text = storage.string
        for (rule, color) in rules {
            rule.enumerateMatches(in: text, options: [], range: all) { match, _, _ in
                if let r = match?.range { storage.addAttribute(.foregroundColor, value: color, range: r) }
            }
        }
        storage.endEditing()
    }
}

/// Performances and live code. On the left, the files: press ▶ beside any of them and it
/// joins what is playing on the next bar; several can run at once. On the right, the file
/// that is open. Above, a line to ask Claude for a new file; below, the saved snapshots.
struct CodePanel: View {
    @Environment(AppModel.self) private var app
    @State private var naming = false
    @State private var newName = ""
    @State private var showHelp = false

    static let help = """
    ZAMAN (vuruşla; bir ölçü 4 vuruş; 0 = dosyanın başladığı ölçü çizgisi)
      at(vuruş, () => { … })          o vuruşta bir kez çalıştır
      ramp(id, baş, son, v0, v1)      bir kontrolü iki vuruş arasında kaydır
      every(vuruş, i => { … })        her N vuruşta bir çalıştır
      now()   bpm(124)   done()   onStop(() => { … })

    KONTROLLER (id'ler için: log(controls()))
      set('mixer.a.filter', 0.5)   get(id)   reset(id)
      tap('deckA.play')   press(id)   release(id)   want(id, true)
      scene('NEON')   recall('ad', { over: 4 })   snapshot.save('ad')

    ANLATIM
      say('Filtreyi açıyorum', { on: 'mixer.a.filter', for: 8 })   title('Bölüm adı')

    KATMANLAR
      layer('davul', true)   layer('davul', false)     başka bir dosyayı başlat ya da durdur

    SYNTH
      synth.note('a3', { at: 8, length: 1 })
      synth.seq('a3 c4 [e4 g4] ~', { cycle: 4, name: 'bas' })   synth.stop('bas')
      synth.chord(['a3','c4','e4'])   synth.arp(true)   synth.latch(true)
      synth.arpSet({ mode: 'updown', rate: '1/16', octaves: 2 })
      synth.patch({ reso: 0.4, env: 0.5 }, ['saw','sqr'])   synth.allOff()

    DAVUL (kick kick2 bass sub snare clap snare2 perc tom1 tom2 rim shaker crash ride oh hat)
      drums.seq('kick*4, ~ clap ~ clap, hat*8', { cycle: 4 })   drums.stop()
      drums.hit('crash', { at: 16 })
      drums.steps('kick', 'x...x...x...x...')   drums.run(true)   drums.clear()
      drums.mode('steps')     pad'lerin ekrandaki modu: drum, fx, stage, steps
      drums.kit('Sert')       kitler: Klasik Derin Sert Minimal Parlak Metalik
      drums.sound('hat', 'Metalik')   tek bir sesin karakteri: Klasik Derin Parlak Sert Kısa Metalik

    DİZİ (A B C D desenleri; her birinde davul satırları ve synth notaları; 1, 2 ya da 4 ölçü)
      seq.pattern('B')   seq.bars(2)   seq.run(true)   seq.show(true)
      seq.line('a2 _ ~ a2 ~ g2 _ _  e2 ~ ~ e2 ~ g2 ~ ~')    her hücre 1/16; _ uzatır, ~ susar, a2,e3 akor
      seq.note('a2', 0, 2)   seq.clearNotes()        drums.steps satırları ekrandaki desene yazar

    DESEN YAZIMI
      boşluk: adımlar   ~ sus   a3*2 tekrar   [a b] sıkıştır   <a b> sırayla   , katman

    DECK ve EFEKT
      const A = deck('A')   A.play()  A.pause()  A.seek(vuruş)  A.beat()
      A.sync(true)  A.loopBeats(4)  A.loop(true)  A.halve()  A.cue(1)  A.setCue(1, 32)  A.alignTo(B)
      A.load('~/Music/parca.mp3')   A.loadStem('drums')
      fx(1).slot(2, { type: 'delay', amount: 0.4, param: 0.3, on: true })
      fx(1).assign('synth', true)   fx(1).on(2, false)     kanallar: a b synth pad input
    """

    var body: some View {
        let _ = Debug.changes ? Self._printChanges() : ()
        @Bindable var files = app.scripts
        let engine = app.engine
        VStack(spacing: 6) {
            askBar.boxed().frame(height: 24).spot("code.ask")
            HStack(spacing: 6) {
                // In the small panel the suggestions take the whole width: their titles and sentences need the room.
                if app.assistant.options.isEmpty || app.codeExpanded {
                    fileList.boxed().frame(width: app.codeExpanded ? 200 : 118).spot("code.files")
                }
                if !app.assistant.options.isEmpty {
                    suggestions
                } else {
                    VStack(spacing: 5) {
                        toolbar.boxed().frame(height: 22)
                        CodeEditor(text: $files.text)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.45)))
                            .overlay(RoundedRectangle(cornerRadius: 8)
                                .strokeBorder(engine.failed == files.current && !files.current.isEmpty ? Color.red.opacity(0.7) : Theme.stroke, lineWidth: 1))
                            .spot("code.editor")
                    }
                }
            }
            if let line = engine.console.last {
                Text(line).font(Theme.mono(9.5)).lineLimit(app.codeExpanded ? 3 : 1)
                    .foregroundStyle(line.hasPrefix("✕") ? Color.red : (line.hasPrefix("?") ? Color.yellow : Theme.dim))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            snapshots.boxed().frame(height: 22).spot("code.snapshots")
        }
    }

    // MARK: Asking Claude

    private var askBar: some View {
        @Bindable var ai = app.assistant
        return HStack(spacing: 5) {
            Text("✨").font(.system(size: 12))
            TextField(ai.available ? "Claude'a söyle: “8 ölçülük yükseliş yap, sonunda drop”" : "Claude Code bu Mac'te bulunamadı", text: $ai.prompt)
                .textFieldStyle(.plain).font(Theme.label(11)).foregroundStyle(Theme.text)
                .disabled(!ai.available || ai.busy)
                .onSubmit { ai.ask() }
                .padding(.horizontal, 8).frame(height: 24)
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.well))
                .help("Ne istediğini yaz. Claude masanın şu anki durumuna bakıp bir performans dosyası yazar; dosya editörde açılır, sen başlatana kadar çalışmaz.")
            if ai.busy {
                ProgressView().controlSize(.small)
                Chip(text: "VAZGEÇ") { ai.cancel() }
            } else {
                Chip(text: "YAZDIR", on: !ai.prompt.isEmpty, tint: Color(hue: 0.78, saturation: 0.6, brightness: 1)) { ai.ask() }
                    .fixedSize().help("Yazdığını yapan tek bir dosya yazdırır; dosya editörde açılır.")
                Chip(text: "ÖNER", tint: Color(hue: 0.78, saturation: 0.6, brightness: 1)) { ai.suggest() }
                    .fixedSize().disabled(!ai.available)
                    .help("Claude masanın şu anki hâline bakıp üç farklı seçenek önerir: ses ayarı, pad ve davul, klavye. Kutuya bir şey yazdıysan onu yön olarak alır. Her birini önce dinleyebilir, sonra çalabilirsin.")
            }
            if !ai.status.isEmpty {
                Text(ai.status).font(Theme.label(9.5)).foregroundStyle(ai.failed ? Color.red : Theme.dim).lineLimit(1)
                    .frame(maxWidth: app.codeExpanded ? 420 : 150, alignment: .leading)
                    .help(ai.status)
            }
        }
    }

    /// ANLAT: whether what plays may also show what it is doing on the screen.
    private var guideChip: some View {
        Chip(text: "ANLAT", on: app.tutor.guiding, tint: Color.yellow) { app.tutor.guiding.toggle() }
            .fixedSize()
            .help("Açık: çalan dosya ne yaptığını ekranda gösterir (altyazı, sarı çerçeve, sekme ve pad modu geçişi). Kapalı: yalnızca çalar, ekranına dokunmaz.")
    }

    // MARK: Claude's suggestions

    /// Three cards in place of the editor: listen, play on the next bar, or keep as a file.
    private var suggestions: some View {
        let ai = app.assistant, engine = app.engine, preview = app.preview
        let violet = Color(hue: 0.78, saturation: 0.6, brightness: 1)
        return VStack(spacing: 5) {
            HStack(spacing: 6) {
                Text("CLAUDE'UN ÖNERİLERİ").font(Theme.label(9)).foregroundStyle(violet)
                if !preview.status.isEmpty { Text(preview.status).font(Theme.label(9)).foregroundStyle(Theme.dim).lineLimit(1) }
                Spacer(minLength: 2)
                guideChip
                Chip(text: "YENİDEN") { ai.suggest() }.fixedSize().help("Aynı yönde üç yeni seçenek iste")
                Chip(text: "KAPAT") { ai.dismiss() }.fixedSize().help("Önerileri kapat, editöre dön")
            }
            .frame(height: 22)
            ForEach(ai.options) { option in
                let playing = engine.isRunning(option.layer) || engine.isQueued(option.layer)
                let listening = preview.subject == option.layer
                HStack(alignment: .center, spacing: 6) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(option.title).font(.system(size: 11.5, weight: .bold)).foregroundStyle(Theme.text).lineLimit(1)
                            Text(option.touches.uppercased()).font(Theme.label(8)).foregroundStyle(violet.opacity(0.9)).lineLimit(1)
                        }
                        Text(option.problem.map { "Bu öneri çalışmaz: " + $0 } ?? option.what)
                            .font(.system(size: 10)).foregroundStyle(option.problem == nil ? Theme.dim : Color.red)
                            .lineLimit(app.codeExpanded ? 3 : 2).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 2)
                    if option.problem == nil {
                        Chip(text: listening ? (preview.busy ? "…" : "■ 🎧") : "🎧", on: listening) { preview.toggle(script: option.code, name: option.layer) }
                            .frame(width: 34, height: 24).help("Yayına vermeden dinle: kulaklık çıkışı varsa oradan, yoksa ana çıkıştan")
                        Chip(text: playing ? "■ DUR" : "▶ ÇAL", on: playing, tint: Zone.stage.color) { ai.play(option) }
                            .frame(width: 50, height: 24).help("Bir sonraki ölçüde başlat; çalarken basarsan durur")
                    }
                    Chip(text: "DOSYA") { ai.keep(option) }.frame(width: 46, height: 24).help("Dosya olarak sakla ve editörde aç")
                }
                .padding(.horizontal, 8).padding(.vertical, 4)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.45)))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(playing ? Zone.stage.color.opacity(0.8) : Theme.stroke, lineWidth: 1))
            }
        }
    }

    // MARK: Files

    private var fileList: some View {
        let files = app.scripts
        let engine = app.engine
        return VStack(spacing: 4) {
            // Folder headings and files are rows of one list: "#name" is a heading.
            let rows: [String] = files.groups.flatMap { group in (group.folder.isEmpty ? [] : ["#" + group.folder]) + group.files }
            RowList(items: rows, id: \.self, rowHeight: 22, spacing: 1) { name in
                if name.hasPrefix("#") {
                    Text(name.dropFirst().uppercased()).font(Theme.label(8)).tracking(0.8).foregroundStyle(Theme.faint)
                        .padding(.leading, 4).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                } else {
                    fileRow(name, running: engine.isRunning(name), queued: engine.isQueued(name), open: files.current == name)
                }
            }
            .padding(3)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.3)))
            HStack(spacing: 3) {
                Chip(text: "+ YENİ") { files.create() }.fixedSize().help("Yeni bir performans dosyası aç")
                Menu {
                    Button("Yeni klasör") { files.createFolder() }
                    Divider()
                    Button("İçe aktar… (.js dosyaları, .json anlar)") { files.importFiles() }
                    Button("Açık dosyayı dışa aktar…") { files.exportCurrent() }
                    Divider()
                    Button("Klasörü Finder'da göster") { files.reveal() }
                } label: { MenuChip(text: "DOSYA") }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    .help("Klasör aç, içe ya da dışa aktar, dosyaları Finder'da göster")
                Spacer(minLength: 0)
            }
            .frame(height: 20)
        }
    }

    private func fileRow(_ name: String, running: Bool, queued: Bool, open: Bool) -> some View {
        let files = app.scripts
        return HStack(spacing: 4) {
            Button { files.toggle(name) } label: {
                Image(systemName: running ? "stop.fill" : "play.fill").font(.system(size: 8, weight: .bold))
                    .foregroundStyle(running ? Color.black : (queued ? Color.yellow : Theme.text))
                    .frame(width: 18, height: 18)
                    .background(RoundedRectangle(cornerRadius: 5).fill(running ? Zone.stage.color : Color.white.opacity(0.1)))
            }
            .buttonStyle(.plain)
            .help(running ? "Bu katmanı durdur" : "Bu dosyayı katman olarak başlat: bir sonraki ölçüde girer")
            Text((name as NSString).lastPathComponent).font(Theme.mono(10)).lineLimit(1)
                .foregroundStyle(open ? Theme.text : Theme.dim)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 3).frame(height: 22)
        .background(RoundedRectangle(cornerRadius: 5).fill(open ? Color.white.opacity(0.12) : Color.clear))
        .contentShape(Rectangle())
        .onTapGesture { files.open(name) }
        .contextMenu {
            Button("Finder'da göster") { files.reveal() }
            Button("Çöpe at", role: .destructive) { files.delete(name) }
        }
    }

    private var toolbar: some View {
        let files = app.scripts
        let engine = app.engine
        let runningThis = engine.isRunning(files.current)
        return HStack(spacing: 4) {
            if app.codeExpanded {
                Text(files.current.isEmpty ? "dosya seç" : files.current + ".js").font(Theme.mono(10.5)).foregroundStyle(Theme.text).lineLimit(1)
            }
            Spacer(minLength: 2)
            guideChip
            if runningThis {
                Island { TimelineView(.periodic(from: .now, by: 0.25)) { timeline in
                    Canvas { ctx, size in
                        // Reading the time is what makes this drawing new each tick: without it the system takes
                        // the canvas for unchanged and never draws it again.
                        _ = timeline.date
                        let b = max(0, engine.beat(of: files.current))
                        ctx.draw(ctx.resolve(Text("ölçü \(Int(b / 4) + 1)").font(Theme.mono(9.5)).foregroundStyle(Zone.stage.color)),
                                 at: CGPoint(x: size.width, y: size.height / 2), anchor: .trailing)
                    }
                } }
                .frame(width: app.codeExpanded ? 56 : 44, height: 16)
            }
            Chip(text: runningThis ? (app.codeExpanded ? "▶ ÇALIYOR" : "▶") : (app.codeExpanded ? "▶ BAŞLAT" : "▶ ÇAL"), on: runningThis, tint: Zone.stage.color) { files.run() }
                .fixedSize()
                .help("Kaydet ve katman olarak başlat (⌘↩). Çalışıyorsa yeni hâli bir sonraki ölçüde devreye girer.")
            Chip(text: "■") { engine.stop(files.current) }.help("Bu katmanı durdur")
            Chip(text: files.dirty ? "KAYDET •" : "KAYDET") { CodePanel.save(app) }.fixedSize().help("Kaydet (⌘S)")
            Chip(text: "🎧", on: app.preview.busy || app.preview.playing) { app.preview.toggle() }
                .help("Ön dinle: bu dosyanın şu anki masada nasıl duyulacağını yayına vermeden dinle. 4 çıkışlı kart varsa kulaklıktan, yoksa ana çıkıştan çalar.")
            // The small panel keeps only what a performance needs; the rest appears when it is opened large.
            if app.codeExpanded {
                if files.hasDefault { Chip(text: "↺ İLK HÂLİ") { files.restoreDefault() }.fixedSize().help("Bu hazır dosyayı uygulamayla gelen ilk hâline döndür") }
                Chip(text: "? YARDIM", on: showHelp) { showHelp.toggle() }.fixedSize()
                    .help("Yazabileceklerinin listesi")
                    .popover(isPresented: $showHelp, arrowEdge: .bottom) {
                        ScrollView { Text(CodePanel.help).font(Theme.mono(11)).textSelection(.enabled).padding(14) }
                            .frame(width: 620, height: 520)
                    }
            }
            Chip(text: app.codeExpanded ? "PENCEREYİ KAPAT" : "↗", on: app.codeExpanded) { app.codeExpanded.toggle() }
                .fixedSize()
                .help(app.codeExpanded ? "Kodu sekmesine geri koy" : "Kodu kendi penceresinde aç: yazmak için geniş alan, ikinci ekrana da taşınır")
        }
    }

    // MARK: Snapshots

    private var snapshots: some View {
        let store = app.snapshots
        let engine = app.engine
        return HStack(spacing: 5) {
            if !engine.layers.isEmpty {
                // The small tab has no room for the names; the list beside it already lights what plays.
                if app.codeExpanded {
                    Text("ÇALAN").font(Theme.label(8.5)).tracking(0.8).foregroundStyle(Theme.faint)
                    Text(engine.layers.map { ($0 as NSString).lastPathComponent }.joined(separator: " + "))
                        .font(Theme.mono(9.5)).foregroundStyle(Zone.stage.color).lineLimit(1)
                }
                Chip(text: "DURDUR") { engine.stopAll(); app.tutor.clear() }.fixedSize().help("Çalan bütün katmanları durdur")
                Rectangle().fill(Theme.stroke).frame(width: 1)
            }
            Text("ANLAR").font(Theme.label(8.5)).tracking(0.8).foregroundStyle(Theme.faint)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(store.names, id: \.self) { name in
                        Chip(text: name, on: store.last == name, tint: Zone.stage.color) { store.recall(name) }
                            .contextMenu {
                                Button("Üstüne kaydet") { store.save(name) }
                                Button("Sil", role: .destructive) { store.delete(name) }
                            }
                            .help("Bu ayara geç. Sağ tık: üstüne kaydet ya da sil.")
                    }
                }
            }
            if naming {
                TextField("ad", text: $newName)
                    .textFieldStyle(.plain).font(Theme.label(10.5)).foregroundStyle(Theme.text)
                    .padding(.horizontal, 6).frame(width: 90, height: 22)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Theme.well))
                    .onSubmit { if store.save(newName) { newName = ""; naming = false } }
                Chip(text: "KAYDET") { if store.save(newName) { newName = ""; naming = false } }
                Chip(text: "✕") { naming = false }
            } else {
                Chip(text: "+ AN") { naming = true }.help("Masanın şu anki hâlini ad vererek kaydet")
            }
            Text("GEÇİŞ").font(Theme.label(8.5)).tracking(0.8).foregroundStyle(Theme.faint)
            Segments(options: ["0", "1", "2", "4", "8", "16"], selected: [0, 1, 2, 4, 8, 16].firstIndex(of: Int(store.morphBeats)) ?? 2, tint: .white) {
                store.morphBeats = Double([0, 1, 2, 4, 8, 16][$0])
            }
            .help("Bir ana kaç vuruşta geçilsin: 0 anında, 8 iki ölçüde kayarak")
        }
    }

    /// Saves the open file; if it is playing, the new version takes over on the next bar.
    static func save(_ app: AppModel) {
        app.scripts.save()
        if app.engine.isRunning(app.scripts.current) { app.engine.run(app.scripts.text, name: app.scripts.current) }
    }
}
