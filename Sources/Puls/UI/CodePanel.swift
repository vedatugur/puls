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
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let tv = scroll.documentView as? NSTextView, tv.string != text else { return }
        tv.string = text
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        let parent: CodeEditor
        init(_ parent: CodeEditor) { self.parent = parent }
        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            parent.text = tv.string
        }
    }
}

/// Performances and live code: pick a file, edit it, run it; save and recall snapshots.
struct CodePanel: View {
    @Environment(AppModel.self) private var app
    @State private var naming = false
    @State private var newName = ""
    @State private var showHelp = false

    static let help = """
    ZAMAN (vuruşla; bir ölçü 4 vuruş)
      at(vuruş, () => { … })          o vuruşta bir kez çalıştır
      ramp(id, baş, son, v0, v1)      bir kontrolü iki vuruş arasında kaydır
      every(vuruş, i => { … })        her N vuruşta bir çalıştır
      now()   bpm(124)   clock.reset()   done()   onStop(() => { … })

    KONTROLLER (id'ler için: log(controls()))
      set('mixer.a.filter', 0.5)   get(id)   reset(id)
      tap('deckA.play')   press(id)   release(id)   want(id, true)
      scene('NEON')   recall('ad', { over: 4 })   snapshot.save('ad')

    SYNTH
      synth.note('a3', { at: 8, length: 1 })
      synth.seq('a3 c4 [e4 g4] ~', { cycle: 4, name: 'bas' })   synth.stop('bas')
      synth.chord(['a3','c4','e4'])   synth.arp(true)   synth.latch(true)
      synth.arpSet({ mode: 'updown', rate: '1/16', octaves: 2 })
      synth.patch({ cutoff… }, ['saw','sqr'])   synth.allOff()

    DAVUL (kick kick2 bass sub snare clap snare2 perc tom1 tom2 rim shaker crash ride oh hat)
      drums.seq('kick*4, ~ clap ~ clap, hat*8', { cycle: 4 })   drums.stop()
      drums.hit('crash', { at: 16 })
      drums.steps('kick', 'x...x...x...x...')   drums.run(true)   drums.clear()

    DESEN YAZIMI
      boşluk: adımlar   ~ sus   a3*2 tekrar   [a b] sıkıştır   <a b> sırayla   , katman

    DECK ve EFEKT
      const A = deck('A')   A.play()  A.pause()  A.seek(vuruş)  A.beat()
      A.sync(true)  A.loopBeats(4)  A.loop(true)  A.halve()  A.cue(1)  A.alignTo(B)
      A.load('~/Music/parca.mp3')
      fx(1).slot(2, { type: 'delay', amount: 0.4, param: 0.3, on: true })
      fx(1).assign('synth', true)   fx(1).on(2, false)
    """

    var body: some View {
        @Bindable var files = app.scripts
        let engine = app.engine
        let runningThis = engine.running && engine.name == files.current
        VStack(spacing: 6) {
            HStack(spacing: 5) {
                Menu {
                    ForEach(files.files, id: \.self) { name in Button(name + ".js") { files.open(name) } }
                    Divider()
                    Button("Yeni dosya") { files.create() }
                    if files.hasDefault { Button("Bu dosyayı ilk hâline döndür") { files.restoreDefault() } }
                    Button("Klasörü Finder'da aç") { files.reveal() }
                } label: {
                    Text(files.current.isEmpty ? "dosya seç" : files.current + ".js").font(Theme.mono(10.5)).foregroundStyle(Theme.text)
                }
                .menuStyle(.borderlessButton)
                .frame(width: 150, height: 22)
                .padding(.horizontal, 4)
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.well))
                Chip(text: runningThis ? "▶ ÇALIŞIYOR" : "▶ ÇALIŞTIR", on: runningThis, tint: Zone.stage.color) { files.run() }
                    .help("Kaydet ve çalıştır (⌘↩). Çalışan dosyayı yeniden çalıştırırsan yeni hâli bir sonraki ölçüde devreye girer.")
                Chip(text: "■ DURDUR") { engine.stop() }
                Chip(text: files.dirty ? "KAYDET •" : "KAYDET") { CodePanel.save(app) }
                    .help("Kaydet (⌘S). Dosya çalışıyorsa yeni hâli bir sonraki ölçüde devreye girer.")
                Chip(text: "?", on: showHelp) { showHelp.toggle() }
                    .help("Yazabileceklerinin listesi")
                    .popover(isPresented: $showHelp, arrowEdge: .bottom) {
                        ScrollView {
                            Text(CodePanel.help).font(Theme.mono(11)).textSelection(.enabled).padding(14)
                        }
                        .frame(width: 560, height: 420)
                    }
                Spacer(minLength: 4)
                if engine.running {
                    TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                        let b = max(0, engine.beat)
                        Text("ölçü \(Int(b / 4) + 1) · vuruş \(Int(b) % 4 + 1)").font(Theme.mono(10)).foregroundStyle(Zone.stage.color)
                    }
                }
            }
            .frame(height: 22)

            CodeEditor(text: $files.text)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.45)))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(engine.failed ? Color.red.opacity(0.7) : Theme.stroke, lineWidth: 1))

            if let line = engine.console.last {
                Text(line).font(Theme.mono(9.5)).lineLimit(2)
                    .foregroundStyle(line.hasPrefix("✕") ? Color.red : (line.hasPrefix("?") ? Color.yellow : Theme.dim))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            snapshots.frame(height: 22)
        }
    }

    private var snapshots: some View {
        let store = app.snapshots
        return HStack(spacing: 5) {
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
                    .onSubmit {
                        if store.save(newName) { newName = ""; naming = false }
                    }
                Chip(text: "KAYDET") { if store.save(newName) { newName = ""; naming = false } }
                Chip(text: "✕") { naming = false }
            } else {
                Chip(text: "+ AN") { naming = true }
                    .help("Masanın şu anki hâlini ad vererek kaydet")
            }
            Text("GEÇİŞ").font(Theme.label(8.5)).tracking(0.8).foregroundStyle(Theme.faint)
            Segments(options: ["0", "1", "2", "4", "8", "16"], selected: [0, 1, 2, 4, 8, 16].firstIndex(of: Int(store.morphBeats)) ?? 2, tint: .white) {
                store.morphBeats = Double([0, 1, 2, 4, 8, 16][$0])
            }
            .help("Bir ana kaç vuruşta geçilsin")
        }
    }

    /// Saves the open file; if it is the one playing, the new version takes over on the next bar.
    static func save(_ app: AppModel) {
        app.scripts.save()
        let engine = app.engine
        if engine.running, engine.name == app.scripts.current {
            engine.run(app.scripts.text, name: app.scripts.current, onTheBar: true)
        }
    }
}
