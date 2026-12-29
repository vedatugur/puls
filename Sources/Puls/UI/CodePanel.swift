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
    TIME (in beats; a bar is 4 beats; 0 = the bar line the file starts on)
      at(beat, () => { … })           run once at that beat
      ramp(id, from, to, v0, v1)      glide a control between two beats
      every(beats, i => { … })        run every N beats
      now()   bpm(124)   done()   onStop(() => { … })

    CONTROLS (for the ids: log(controls()))
      set('mixer.a.filter', 0.5)   get(id)   reset(id)
      tap('deckA.play')   press(id)   release(id)   want(id, true)
      scene('NEON')   recall('name', { over: 4 })   snapshot.save('name')

    CAPTIONS
      say('Opening the filter', { on: 'mixer.a.filter', for: 8 })   title('Name of the part')

    LAYERS
      layer('drums', true)   layer('drums', false)     start or stop another file

    SYNTH
      synth.note('a3', { at: 8, length: 1 })
      synth.seq('a3 c4 [e4 g4] ~', { cycle: 4, name: 'bass' })   synth.stop('bass')
      synth.chord(['a3','c4','e4'])   synth.arp(true)   synth.latch(true)
      synth.arpSet({ mode: 'updown', rate: '1/16', octaves: 2 })
      synth.patch({ reso: 0.4, env: 0.5 }, ['saw','sqr'])   synth.allOff()
      synth.preset('Pluck')            a preset by name, one of yours or a ready one
      synth.bend(-1, { at: 6.5 })      the string slides, in semitones (-2 to 2); bend(0) puts it back

    INSTRUMENTS and OUTS (an instrument is a synth of its own; an out is a mixer channel)
      const bass = inst('BASS')        the instrument of that name, added when there is none; inst(2) is the second
      bass.note('a1')   bass.seq('a1 ~ a1 [~ e2]', { cycle: 4 })   bass.patch({ cutoff: 0.3 }, ['saw','sqr'])
      bass.set('cutoff', 0.4)   ramp(bass.id('cutoff'), 0, 8, 0.2, 0.7)   bass.arp(true)   bass.chord(['a2','c3'])
      bass.to('LOW')                   send it to the out of that name (added when there is none)
      out('LOW').set('fader', 0.8)   ramp(out('LOW').id('filter'), 0, 8, 0.5, 0.2)   out('LOW').take('drums')

    DRUMS (kick kick2 bass sub snare clap snare2 perc tom1 tom2 rim shaker crash ride oh hat)
      drums.seq('kick*4, ~ clap ~ clap, hat*8', { cycle: 4 })   drums.stop()
      drums.hit('crash', { at: 16 })
      drums.steps('kick', 'x...x...x...x...')   drums.run(true)   drums.clear()
      drums.mode('steps')     the face the pads show: drum, notes, loops, split, fx, stage, steps
      drums.kit('Hard')       kits: Classic Deep Hard Minimal Bright Metallic Ethnic, or one of yours
      drums.keepKit('Kit 1')  keep the sixteen sounds as they are now as a kit of yours
      const two = drums.more('DRUMS 2')   another drum machine beside this one, added when there is none:
      two.seq('~ rim ~ rim')   two.steps('shaker', '..x...x.')   two.kit('Ethnic')   two.hit('perc')   two.to('PERC')
      drums.sound('hat', 'Metallic')   one sound's character: Classic Deep Bright Hard Short Metallic

    SEQUENCER (patterns A B C D; each has drum lanes and synth notes; 1, 2 or 4 bars)
      seq.pattern('B')   seq.bars(2)   seq.run(true)   seq.show(true)
      seq.line('a2 _ ~ a2 ~ g2 _ _  e2 ~ ~ e2 ~ g2 ~ ~')    each cell is 1/16; _ holds, ~ rests, a2,e3 is a chord
      inst('BASS').line('a1 _ ~ a1 …')   the same into one instrument's own track, the others stay
      seq.note('a2', 0, 2)   seq.clearNotes()        drums.steps lines write into the pattern on screen

    LOOPS (the sixteen LOOPS pads, 1 is bottom left; each keeps one track's loop)
      seq.loops.keep(1, 'DRUMS')   seq.loops.keep(2, 'BASS')     keep what that track plays now
      seq.loops.hold(1)   seq.loops.release(1)   seq.loops.latch(true)   seq.loops.clear(1)
      desk.borrow()           start on empty pads, patterns and kit; all of it comes back when the file ends

    PATTERN WRITING
      space: steps   ~ rest   a3*2 repeat   [a b] squeeze   <a b> take turns   , layer

    DECKS and EFFECTS
      const A = deck('A')   A.play()  A.pause()  A.seek(beat)  A.beat()  A.grid(117, 0)
      A.sync(true)  A.loopBeats(4)  A.loop(true)  A.halve()  A.cue(1)  A.setCue(1, 32)  A.alignTo(B)
      A.load('~/Music/track.mp3')   A.loadStem('drums')
      fx(1).slot(2, { type: 'delay', amount: 0.4, param: 0.3, on: true })     types include pitch (param 0.5 = no shift), eq, comp, limit, duck
      fx(1).preset('My Room')          an effect preset of yours, on any unit
      fx(1).assign('synth', true)   fx(1).on(2, false)     channels: a b synth pad input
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
            TextField(ai.available ? "Tell Claude: “an 8-bar build with a drop at the end”" : "Claude Code was not found on this Mac", text: $ai.prompt)
                .textFieldStyle(.plain).font(Theme.label(11)).foregroundStyle(Theme.text)
                .disabled(!ai.available || ai.busy)
                .onSubmit { ai.ask() }
                .padding(.horizontal, 8).frame(height: 24)
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.well))
                .help("Write what you want. Claude looks at the desk as it is now and writes a performance file; it opens in the editor and does not run until you start it.")
            if ai.busy {
                ProgressView().controlSize(.small)
                Chip(text: "CANCEL") { ai.cancel() }
            } else {
                Chip(text: "WRITE", on: !ai.prompt.isEmpty, tint: Theme.hue(0.78, 0.6)) { ai.ask() }
                    .fixedSize().help("Has one file written that does what you typed; it opens in the editor.")
                Chip(text: "SUGGEST", tint: Theme.hue(0.78, 0.6)) { ai.suggest() }
                    .fixedSize().disabled(!ai.available)
                    .help("Claude looks at the desk as it is now and suggests three different options: sound settings, pads and drums, keyboard. If you typed something in the box it takes that as the direction. You can listen to each first, then play it.")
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
        Chip(text: "EXPLAIN", on: app.tutor.guiding, tint: Color.yellow) { app.tutor.guiding.toggle() }
            .fixedSize()
            .help("On: the playing file shows on screen what it is doing (captions, yellow frame, switching tabs and pad faces). Off: it only plays and leaves your screen alone.")
    }

    // MARK: Claude's suggestions

    /// Three cards in place of the editor: listen, play on the next bar, or keep as a file.
    private var suggestions: some View {
        let ai = app.assistant, engine = app.engine, preview = app.preview
        let violet = Theme.hue(0.78, 0.6)
        return VStack(spacing: 5) {
            HStack(spacing: 6) {
                Text("CLAUDE'S SUGGESTIONS").font(Theme.label(9)).foregroundStyle(violet)
                if !preview.status.isEmpty { Text(preview.status).font(Theme.label(9)).foregroundStyle(Theme.dim).lineLimit(1) }
                Spacer(minLength: 2)
                guideChip
                Chip(text: "AGAIN") { ai.suggest() }.fixedSize().help("Ask for three new options in the same direction")
                Chip(text: "CLOSE") { ai.dismiss() }.fixedSize().help("Close the suggestions and go back to the editor")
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
                        Text(option.problem.map { "This suggestion does not run: " + $0 } ?? option.what)
                            .font(.system(size: 10)).foregroundStyle(option.problem == nil ? Theme.dim : Color.red)
                            .lineLimit(app.codeExpanded ? 3 : 2).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 2)
                    if option.problem == nil {
                        Chip(text: listening ? (preview.busy ? "…" : "■ 🎧") : "🎧", on: listening) { preview.toggle(script: option.code, name: option.layer) }
                            .frame(width: 34, height: 24).help("Listen without putting it on air: on the headphone output if there is one, otherwise on the main output")
                        Chip(text: playing ? "■ STOP" : "▶ PLAY", on: playing, tint: Zone.stage.color) { ai.play(option) }
                            .frame(width: 50, height: 24).help("Start on the next bar; press while it plays to stop it")
                    }
                    Chip(text: "FILE") { ai.keep(option) }.frame(width: 46, height: 24).help("Keep it as a file and open it in the editor")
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
                Chip(text: "+ NEW") { files.create() }.fixedSize().help("Start a new performance file")
                Menu {
                    Button("New folder") { files.createFolder() }
                    Divider()
                    Button("Import… (.js files, .json snapshots)") { files.importFiles() }
                    Button("Export the open file…") { files.exportCurrent() }
                    Divider()
                    Button("Show the folder in Finder") { files.reveal() }
                } label: { MenuChip(text: "FILE") }
                    .menuStyle(.button).buttonStyle(.plain).walkable().menuIndicator(.hidden).fixedSize()
                    .help("New folder, import or export, show the files in Finder")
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
            .buttonStyle(.plain).walkable()
            .help(running ? "Stop this layer" : "Start this file as a layer: it comes in on the next bar")
            Text((name as NSString).lastPathComponent).font(Theme.mono(10)).lineLimit(1)
                .foregroundStyle(open ? Theme.text : Theme.dim)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 3).frame(height: 22)
        .background(RoundedRectangle(cornerRadius: 5).fill(open ? Color.white.opacity(0.12) : Color.clear))
        .contentShape(Rectangle())
        .onTapGesture { files.open(name) }
        .contextMenu {
            Button("Show in Finder") { files.reveal() }
            Button("Move to Trash", role: .destructive) { files.delete(name) }
        }
    }

    private var toolbar: some View {
        let files = app.scripts
        let engine = app.engine
        let runningThis = engine.isRunning(files.current)
        return HStack(spacing: 4) {
            if app.codeExpanded {
                Text(files.current.isEmpty ? "pick a file" : files.current + ".js").font(Theme.mono(10.5)).foregroundStyle(Theme.text).lineLimit(1)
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
                        ctx.draw(ctx.resolve(Text("bar \(Int(b / 4) + 1)").font(Theme.mono(9.5)).foregroundStyle(Zone.stage.color)),
                                 at: CGPoint(x: size.width, y: size.height / 2), anchor: .trailing)
                    }
                } }
                .frame(width: app.codeExpanded ? 56 : 44, height: 16)
            }
            Chip(text: runningThis ? (app.codeExpanded ? "▶ PLAYING" : "▶") : (app.codeExpanded ? "▶ RUN" : "▶ PLAY"), on: runningThis, tint: Zone.stage.color) { files.run() }
                .fixedSize()
                .help("Save and start as a layer (⌘↩). If it is running, the new version takes over on the next bar.")
            Chip(text: "■") { engine.stop(files.current) }.help("Stop this layer")
            Chip(text: files.dirty ? "SAVE •" : "SAVE") { CodePanel.save(app) }.fixedSize().help("Save (⌘S)")
            Chip(text: "🎧", on: app.preview.busy || app.preview.playing) { app.preview.toggle() }
                .help("Pre-listen: hear how this file would sound on the desk as it is now, without putting it on air. It plays on the headphones with a 4-output card, otherwise on the main output.")
            // The small panel keeps only what a performance needs; the rest appears when it is opened large.
            if app.codeExpanded {
                if files.hasDefault { Chip(text: "↺ ORIGINAL") { files.restoreDefault() }.fixedSize().help("Put this built-in file back to the way it came with the app") }
                Chip(text: "? HELP", on: showHelp) { showHelp.toggle() }.fixedSize()
                    .help("The list of what you can write")
                    .popover(isPresented: $showHelp, arrowEdge: .bottom) {
                        ScrollView { Text(CodePanel.help).font(Theme.mono(11)).textSelection(.enabled).padding(14) }
                            .frame(width: 620, height: 520)
                    }
            }
            Chip(text: app.codeExpanded ? "CLOSE WINDOW" : "↗", on: app.codeExpanded) { app.codeExpanded.toggle() }
                .fixedSize()
                .help(app.codeExpanded ? "Put the code back in its tab" : "Open the code in its own window: more room to write, and it can go on a second screen")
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
                    Text("RUNNING").font(Theme.label(8.5)).tracking(0.8).foregroundStyle(Theme.faint)
                    Text(engine.layers.map { ($0 as NSString).lastPathComponent }.joined(separator: " + "))
                        .font(Theme.mono(9.5)).foregroundStyle(Zone.stage.color).lineLimit(1)
                }
                Chip(text: "STOP") { engine.stopAll(); app.tutor.clear() }.fixedSize().help("Stop all running layers")
                Rectangle().fill(Theme.stroke).frame(width: 1)
            }
            Text("SNAPSHOTS").font(Theme.label(8.5)).tracking(0.8).foregroundStyle(Theme.faint)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(store.names, id: \.self) { name in
                        Chip(text: name, on: store.last == name, tint: Zone.stage.color) { store.recall(name) }
                            .contextMenu {
                                Button("Save over it") { store.save(name) }
                                Button("Delete", role: .destructive) { store.delete(name) }
                            }
                            .help("Go to this snapshot. Right-click: save over it or delete it.")
                    }
                }
            }
            if naming {
                TextField("ad", text: $newName)
                    .textFieldStyle(.plain).font(Theme.label(10.5)).foregroundStyle(Theme.text)
                    .padding(.horizontal, 6).frame(width: 90, height: 22)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Theme.well))
                    .onSubmit { if store.save(newName) { newName = ""; naming = false } }
                Chip(text: "SAVE") { if store.save(newName) { newName = ""; naming = false } }
                Chip(text: "✕") { naming = false }
            } else {
                Chip(text: "+ SNAP") { naming = true }.help("Save the desk as it is now under a name")
            }
            Text("MORPH").font(Theme.label(8.5)).tracking(0.8).foregroundStyle(Theme.faint)
            Segments(options: ["0", "1", "2", "4", "8", "16"], selected: [0, 1, 2, 4, 8, 16].firstIndex(of: Int(store.morphBeats)) ?? 2, tint: .white) {
                store.morphBeats = Double([0, 1, 2, 4, 8, 16][$0])
            }
            .help("How many beats a change of snapshot takes: 0 at once, 8 gliding over two bars")
        }
    }

    /// Saves the open file; if it is playing, the new version takes over on the next bar.
    static func save(_ app: AppModel) {
        app.scripts.save()
        if app.engine.isRunning(app.scripts.current) { app.engine.run(app.scripts.text, name: app.scripts.current) }
    }
}
