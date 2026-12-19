import Foundation
import JavaScriptCore
import Observation

/// The "magic button": the performer says what they want, Claude writes a performance file
/// for it, and the file opens in the editor. Nothing runs until the performer starts it.
///
/// This uses the Claude Code tool already installed and signed in on the Mac, so the app
/// holds no key. Claude is given no tools: it cannot read files or run commands, it only
/// answers with text. What it sees is the request, the scripting reference and the state
/// of the control surface.
@Observable
final class Assistant {
    var prompt = ""
    private(set) var busy = false
    private(set) var status = ""
    private(set) var failed = false
    /// The model to ask for; empty uses whatever Claude Code is set to.
    var model = "claude-opus-5-5"

    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var app: AppModel { AppModel.shared }

    /// For the tests: a program to run in Claude Code's place, so the whole path (what is sent, how the
    /// answer is read, what an error does) can be checked without the network or an account.
    static var toolOverride: URL?

    static func locate() -> URL? {
        // The command-line tools are tested the same way: PULS_CLAUDE names the stand-in. Only in a test run.
        let named = Host.testing ? ProcessInfo.processInfo.environment["PULS_CLAUDE"].map { URL(fileURLWithPath: $0) } : nil
        if let override = toolOverride ?? named { return FileManager.default.isExecutableFile(atPath: override.path) ? override : nil }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        for path in ["\(home)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude", "\(home)/.claude/local/claude"] {
            if FileManager.default.isExecutableFile(atPath: path) { return URL(fileURLWithPath: path) }
        }
        return nil
    }

    var available: Bool { Assistant.locate() != nil }

    func cancel() {
        process?.terminate()
        process = nil
        busy = false
        status = "Cancelled"
    }

    /// Sends the request. The answer is written to a new file under "ai/" and opened.
    func ask() {
        let request = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy, !request.isEmpty else { return }
        call(request: request, rules: Assistant.instructions, waiting: "Claude is writing…") { text, seconds in
            let code = Assistant.strip(text)
            guard !code.isEmpty else { self.failed = true; self.status = "Claude gave an empty answer"; return }
            let name = self.app.scripts.write("// Request: \(request.replacingOccurrences(of: "\n", with: " "))\n" + code + "\n", as: "ai/" + Assistant.slug(request))
            self.status = String(format: "%@ is ready (%.0f s). Read it, then start it with ▶.", name + ".js", seconds)
            self.prompt = ""
            self.options = []
            self.app.tab = .code
        }
    }

    // MARK: Suggestions

    /// One thing Claude proposes to do next. It is not a file and does nothing until the performer plays it.
    struct Option: Identifiable {
        let id = UUID()
        var title: String
        var what: String
        var touches: String
        var code: String
        /// Set when the code would not even start; the card says so instead of offering to play it.
        var problem: String?
        var layer: String { "suggestion: " + title }
    }

    private(set) var options: [Option] = []

    /// Asks for three different next moves from where the surface stands now. What is typed in
    /// the box, if anything, is taken as a direction ("darker", "something with the pads").
    func suggest() {
        let hint = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy else { return }
        let request = hint.isEmpty ? "Suggest what would fit next, from where the surface stands now." : "Suggest what would fit next. The performer's direction: " + hint
        call(request: request, rules: Assistant.suggestInstructions, waiting: "Claude is thinking of options…") { text, seconds in
            let found = Assistant.options(in: text)
            guard !found.isEmpty else { self.failed = true; self.status = "Claude's answer could not be read; try again."; return }
            self.options = found
            self.status = String(format: "%d suggestions (%.0f s). Listen with 🎧, play with ▶.", found.count, seconds)
            self.app.tab = .code
        }
    }

    /// Starts an option on the next bar line as a layer of its own, or stops it if it is playing.
    func play(_ option: Option) {
        if app.engine.isRunning(option.layer) { app.engine.stop(option.layer); return }
        app.engine.run(option.code, name: option.layer)
    }

    /// Keeps an option as a file, open in the editor, to change it or play it again later.
    func keep(_ option: Option) {
        _ = app.scripts.write("// Suggestion: \(option.title). \(option.what)\n" + option.code + "\n", as: "ai/" + Assistant.slug(option.title))
        options = []
        status = "The suggestion is now a file, open in the editor."
    }

    func dismiss() { options = [] }

    /// Shows options from a saved answer, to look at the cards without asking Claude again.
    func show(answer: String) { options = Assistant.options(in: answer) }

    /// Reads the options out of Claude's answer: one JSON object, with or without a code fence around it.
    static func options(in text: String) -> [Option] {
        guard let open = text.firstIndex(of: "{"), let close = text.lastIndex(of: "}"), open < close,
              let json = try? JSONSerialization.jsonObject(with: Data(text[open...close].utf8)) as? [String: Any],
              let list = json["options"] as? [[String: Any]] else { return [] }
        return list.prefix(4).compactMap { o in
            guard let title = o["title"] as? String, let code = o["code"] as? String, !code.isEmpty else { return nil }
            return Option(title: title, what: o["what"] as? String ?? "", touches: o["touches"] as? String ?? "",
                          code: strip(code), problem: syntaxProblem(code))
        }
    }

    /// Whether a script would even start: a syntax error, if any, in one line.
    static func syntaxProblem(_ code: String) -> String? {
        guard let context = JSContext() else { return nil }
        var problem: String?
        context.exceptionHandler = { _, e in problem = e?.toString() }
        context.setObject(code, forKeyedSubscript: "__code" as NSString)
        context.evaluateScript("new Function(__code)")
        return problem
    }

    /// Runs Claude once, with no tools, and hands back its text.
    private func call(request: String, rules: String, waiting: String, done: @escaping (String, Double) -> Void) {
        guard let tool = Assistant.locate() else {
            failed = true
            status = "Claude Code was not found. `claude` has to work in a terminal."
            return
        }
        let system = rules + "\n\nAPI\n" + CodePanel.help + "\n\nCONTROLS (id = value now, 0..1)\n" + controls()
            + "\n\nSTATE\n" + state()
        var args = ["-p", request, "--output-format", "json", "--tools", "", "--no-session-persistence", "--strict-mcp-config",
                    "--system-prompt", system]
        if !model.isEmpty { args += ["--model", model] }

        let p = Process()
        p.executableURL = tool
        p.arguments = args
        // An empty folder of its own, so no project instructions are picked up along the way.
        p.currentDirectoryURL = app.store.folder("Claude")
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        p.standardInput = FileHandle.nullDevice
        busy = true
        failed = false
        status = waiting
        process = p
        let started = Date()
        DispatchQueue.global(qos: .userInitiated).async {
            var output = Data(), problem = ""
            do {
                try p.run()
                output = out.fileHandleForReading.readDataToEndOfFile()
                let errors = err.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                if p.terminationStatus != 0 { problem = String(data: errors, encoding: .utf8) ?? "" }
            } catch {
                problem = error.localizedDescription
            }
            DispatchQueue.main.async {
                guard self.process === p else { return }
                self.process = nil
                self.busy = false
                // An answer counts only when the program ended well and said it was not an error: output
                // that happens to parse after a failure is not taken for Claude's answer.
                guard problem.isEmpty, p.terminationStatus == 0, let json = try? JSONSerialization.jsonObject(with: output) as? [String: Any],
                      let text = json["result"] as? String, (json["is_error"] as? Bool) != true else {
                    self.failed = true
                    let detail = problem.isEmpty ? (String(data: output, encoding: .utf8) ?? "") : problem
                    self.status = "Claude did not answer: " + String(detail.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160))
                    return
                }
                done(text, Date().timeIntervalSince(started))
            }
        }
    }

    /// Takes the code out of a Markdown fence, should the answer come wrapped in one.
    static func strip(_ text: String) -> String {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("```") {
            if let firstBreak = t.firstIndex(of: "\n") { t = String(t[t.index(after: firstBreak)...]) }
            if let fence = t.range(of: "```", options: .backwards) { t = String(t[..<fence.lowerBound]) }
        }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func slug(_ text: String) -> String {
        let map: [Character: Character] = ["ç": "c", "ğ": "g", "ı": "i", "ö": "o", "ş": "s", "ü": "u"]
        let words = text.lowercased().map { map[$0] ?? $0 }
            .map { $0.isLetter || $0.isNumber ? String($0) : " " }.joined()
            .split(separator: " ").prefix(4).joined(separator: "-")
        let ascii = String(words.unicodeScalars.filter { $0.isASCII })
        return ascii.isEmpty ? "istek" : String(ascii.prefix(40))
    }

    static let instructions = """
    You write short performance scripts for Puls, a live music app: two DJ decks, a synth, sixteen drum pads \
    with a step sequencer, four effect units and a stage of visuals. The performer says what they want; you \
    answer with one JavaScript file that does it.

    Rules
    - Answer with JavaScript only: no Markdown, no code fences, nothing outside the code and its comments.
    - The file runs as a layer beside whatever is already playing. Beat 0 is the next bar line; a bar is 4 beats.
    - Use only the API below. There is no DOM, no network, no timers and no imports; time is at(), ramp() and every().
    - Never call clock.reset(). Do not load tracks or stop decks unless the request asks for it.
    - Change only what the request needs. Move knobs with ramp() rather than jumps. Knob values run 0 to 1; \
    filters and EQ rest at 0.5.
    - Begin with one comment line saying what the script does. At the main moments call say('…') with a short \
    caption in English, pointing at the control with { on: 'id' } when there is one.
    - Unless the request gives a length, make it 8 to 16 bars and end with done().
    - Put back what should go back (filters to 0.5, effects off) unless the request is for a lasting change.
    - Stay in the tempo and key of what is playing (see STATE). Use the control ids exactly as listed.
    """

    static let suggestInstructions = """
    You are the co-pilot of Puls, a live music app: two DJ decks, a synth played from a keyboard, sixteen drum \
    pads with a step sequencer, four effect units, a mixer and a stage of visuals. Look at where the surface \
    stands now (STATE and CONTROLS) and propose three different things the performer could do next. Each one \
    is a small script the performer can listen to in headphones and then play on the next bar line.

    Answer with one JSON object and nothing else, no Markdown and no code fence:
    {"options":[{"title":"…","what":"…","touches":"…","code":"…"},{…},{…}]}

    - title: two to four words, in English.
    - what: one plain sentence saying what will be heard and seen. No jargon.
    - touches: the parts it changes, a few of: deck, mixer, synth, keyboard, pads, drums, effects, stage.
    - code: a complete script, written by the rules below.

    The three must differ in kind, not in degree, and between them reach across the instrument: for example \
    one that reshapes the set-up (synth patch, effect chain, mixer, a pad mode), one built on the pads and \
    drums (a pattern in the step sequencer, fills, hits), and one for the keyboard and synth (a bass line, \
    chords, an arpeggio) or the stage. If the performer gave a direction, all three follow it in different ways. \
    Every option must be worth hearing from the current state: in its tempo and key, not repeating what already plays.

    Rules for each script
    - It runs as a layer beside whatever is already playing. Beat 0 is the next bar line; a bar is 4 beats.
    - Use only the API below. There is no DOM, no network, no timers and no imports; time is at(), ramp() and every().
    - Never call clock.reset(). Do not load tracks or stop decks unless the direction asks for it.
    - Move knobs with ramp() rather than jumps. Knob values run 0 to 1; filters and EQ rest at 0.5.
    - Begin with one comment line saying what it does. At the main moments call say('…') with a short caption \
    in English, pointing at the control with { on: 'id' } when there is one.
    - Make it 8 to 16 bars and end with done(). Put back what should go back (filters to 0.5, effects off) \
    unless the option is a lasting change of set-up, in which case say so in "what".
    - Use the control ids exactly as listed.
    """

    private func controls() -> String {
        Registry.shared.paramOrder.compactMap { id in
            guard let p = Registry.shared.params[id], id != "deckA.jog", id != "deckB.jog" else { return nil }
            return "\(id) = \(String(format: "%.2f", p.value))"
        }.joined(separator: "\n") + "\n\nBUTTONS (tap or want): " + Registry.shared.triggers.keys.sorted().joined(separator: " ")
    }

    private func state() -> String {
        let mixer = app.mixer
        var s: [String: Any] = [
            "bpm": Double(mixer.clock.bpm),
            "masterDeck": mixer.masterDeck < 0 ? "none" : (mixer.masterDeck == 0 ? "A" : "B"),
            "scene": StageRenderer.shared.scenes.indices.contains(app.stage.scene) ? StageRenderer.shared.scenes[app.stage.scene].name : "",
            "scenes": StageRenderer.shared.scenes.map(\.name),
            "layersRunning": app.engine.layers,
            "files": app.scripts.files,
            "snapshots": app.snapshots.names,
            "synth": ["waves": [SynthModel.waveNames[app.synth.wave1], SynthModel.waveNames[app.synth.wave2]],
                      "arp": mixer.synth.params.arpOn, "latch": mixer.synth.params.arpLatch],
        ]
        s["instruments"] = app.instruments.map { i -> [String: Any] in
            ["name": i.name, "number": i.index + 1, "knobs": SynthModel.prefix(i.index) + ".*", "out": app.strip(at: i.out)?.name ?? "",
             "plugin": app.plugins.slot(i.pluginSlot)?.name ?? "", "keyboardIsHere": app.keys == i.index]
        }
        s["outs"] = app.strips.map { ["name": $0.name, "ids": "mixer.\($0.key).*", "plays": app.sources(of: $0.index)] as [String: Any] }
        s["sequencerLanes"] = app.seq.laneInstruments.map { app.instrument($0)?.name ?? "SYNTH" }
        s["decks"] = app.decks.map { d -> [String: Any] in
            ["deck": d.letter, "loaded": d.loaded, "title": d.title, "playing": d.deck.playing, "bpm": d.deck.effectiveBPM,
             "key": d.key, "beat": d.deck.beatLength > 0 ? ((d.deck.position - d.deck.gridOffset) / d.deck.beatLength).rounded() : 0,
             "looping": d.deck.loopActive, "sync": d.sync,
             "hotCues": d.hotCues.enumerated().compactMap { $0.element == nil ? nil : $0.offset + 1 }]
        }
        s["effects"] = app.fx.map { u -> [String: Any] in
            ["unit": u.index + 1, "on": u.unit.on,
             "slots": u.slots.enumerated().map { ["type": $0.element.type.name.lowercased(), "on": u.unit.slots[$0.offset].on] },
             "channels": app.strips.filter { $0.fxAssign[u.index] }.map { $0.name.lowercased() }]
        }
        var steps: [String: String] = [:]
        for pad in 0..<DrumMachine.padCount {
            let row = (0..<DrumMachine.stepCount).map { mixer.drums.step(pad, $0) > 0 ? "x" : "." }.joined()
            if row.contains("x") { steps[DrumKit.names[pad].lowercased().replacingOccurrences(of: " ", with: "")] = row }
        }
        s["pads"] = ["sequencerRunning": app.pads.running, "steps": steps, "kit": app.pads.kitName]
        let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
        s["sequencer"] = ["pattern": Sequencer.patternNames[app.seq.edit], "bars": app.seq.steps(app.seq.edit) / 16,
                          "synthNotes": app.seq.notes[app.seq.noteEdit].sorted { $0.step < $1.step }.prefix(48).map {
                              "\(names[$0.note % 12].lowercased())\($0.note / 12 - 1)@\($0.step)+\($0.length)" }]
        guard let data = try? JSONSerialization.data(withJSONObject: s, options: [.sortedKeys]) else { return "{}" }
        return String(data: data, encoding: .utf8) ?? "{}"
    }
}
