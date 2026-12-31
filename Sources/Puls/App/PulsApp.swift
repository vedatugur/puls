import SwiftUI
import AppKit
import AVFoundation

@main
struct PulsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    init() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--vst3-scan"), i + 1 < args.count { exit(PluginCatalog.printVST3(args[i + 1])) }
        if let i = args.firstIndex(of: "--onsets"), i + 1 < args.count {
            // How many attacks key lock will protect in a file, and how long finding them takes.
            guard let t = try? TrackLoader.load(url: URL(fileURLWithPath: args[i + 1]), sampleRate: 48000) else { print("could not be read"); exit(1) }
            let began = Date()
            t.findOnsets()
            print(String(format: "%.1f minute track: %d attacks (%.0f a minute), found in %.0f ms", t.duration / 60, t.onsetCount, Double(t.onsetCount) / (t.duration / 60), Date().timeIntervalSince(began) * 1000))
            exit(0)
        }
        if let i = args.firstIndex(of: "--vst3-preset"), i + 2 < args.count {
            // Lists a VST3's knobs, sets the ones given as "Name=0.5" (0...1), and with --save=<file> writes the
            // result as a saved sound:  --vst3-preset <bundle> <uid> "Compress=0.6" --save=/path/Name.json
            guard let unit = try? PluginUnit(vst3: PluginInfo(vst3: args[i + 1], uid: args[i + 2], name: ((args[i + 1] as NSString).lastPathComponent as NSString).deletingPathExtension, maker: "", instrument: args.contains("--instrument")), sampleRate: 48_000) else { print("could not open"); exit(1) }
            let wanted = Dictionary(uniqueKeysWithValues: args.dropFirst(i + 3).filter { !$0.hasPrefix("--") }.compactMap { a -> (String, Double)? in
                let p = a.split(separator: "=", maxSplits: 1); return p.count == 2 ? (String(p[0]).lowercased(), Double(p[1]) ?? 0) : nil })
            for p in unit.parameters {
                if let v = wanted[p.name.lowercased()] { unit.setParameter(p.id, v) }
                print(String(format: "%@ = %.3f  (%@)", p.name, unit.parameter(p.id), unit.parameterText(p.id)))
            }
            if let level = args.first(where: { $0.hasPrefix("--tone=") }).flatMap({ Float($0.dropFirst(7)) }) {
                // What an effect does to a steady 200 Hz tone of that level: its gain, and with it what its knobs mean.
                let tl = UnsafeMutablePointer<Float>.allocate(capacity: 512), tr = UnsafeMutablePointer<Float>.allocate(capacity: 512)
                var phase: Float = 0, peak: Float = 0
                for b in 0..<180 {
                    for k in 0..<512 { phase += 200 / 48_000; if phase >= 1 { phase -= 1 }; tl[k] = sinf(2 * .pi * phase) * level; tr[k] = tl[k] }
                    unit.process(tl, tr, 512)
                    if b >= 140 { for k in 0..<512 { peak = max(peak, abs(tl[k])) } }
                }
                print(String(format: "tone %.2f in, %.3f out (%+.1f dB)", level, peak, 20 * log10(max(1e-6, peak) / level)))
            }
            if let file = args.first(where: { $0.hasPrefix("--save=") }).map({ String($0.dropFirst(7)) }) {
                let l = UnsafeMutablePointer<Float>.allocate(capacity: 512), r = UnsafeMutablePointer<Float>.allocate(capacity: 512)
                memset(l, 0, 2048); memset(r, 0, 2048)
                for _ in 0..<8 { unit.process(l, r, 512) }
                let entry = SavedPlugin(slot: args.contains("--instrument") ? "inst0" : "master", type: 0, subtype: 0, manufacturer: 0, name: unit.info.name, state: unit.state,
                                        enabled: true, format: "vst3", path: args[i + 1], uid: args[i + 2], sound: nil, gain: nil)
                if let data = try? JSONEncoder().encode(entry) { try? data.write(to: URL(fileURLWithPath: file)); print("saved \(file), state \(unit.state?.count ?? 0) bytes") }
            }
            PulsApp.leave(0)
        }
        if let i = args.firstIndex(of: "--plugin-probe"), i + 1 < args.count {
            // Opens an Audio Unit instrument by name, plays one note into it and says what came out:
            // whether a plug-in installed on this Mac can be hosted at all.  --plugin-probe "Kontakt 8"
            let name = args[i + 1]
            guard let info = PluginCatalog.instruments().first(where: { $0.name.lowercased() == name.lowercased() }) else {
                print("no instrument called \(name); there are: " + PluginCatalog.instruments().map(\.name).joined(separator: ", ")); exit(1)
            }
            var unit: PluginUnit?, problem = "", done = false
            let began = Date()
            AVAudioUnit.instantiate(with: info.description, options: []) { av, error in
                problem = error?.localizedDescription ?? ""
                do { unit = try av.map { try PluginUnit(av: $0, info: info, sampleRate: 48_000) } } catch { problem = error.localizedDescription }
                done = true
            }
            while !done && Date().timeIntervalSince(began) < 60 { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
            guard let unit else { print("could not open \(info.name): \(problem.isEmpty ? "no answer in 60 s" : problem)"); exit(1) }
            let l = UnsafeMutablePointer<Float>.allocate(capacity: 512), r = UnsafeMutablePointer<Float>.allocate(capacity: 512)
            var peak: Float = 0
            for b in 0..<280 {
                if b == 20 { unit.note(69, velocity: 110, offset: 0) }
                unit.generate(l, r, 512)
                for k in 0..<512 { peak = max(peak, abs(l[k]), abs(r[k])) }
                if b % 40 == 0 { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
            }
            print(String(format: "%@ by %@ opened in %.1f s; render status %d; peak after one note %.4f; state %d bytes",
                         info.name, info.maker, Date().timeIntervalSince(began), unit.lastStatus, peak, unit.state?.count ?? 0))
            // Straight out: some plug-ins (Kontakt) still have threads of their own running, and fall over
            // if the process takes their code apart under them on the ordinary way out.
            fflush(stdout)
            _exit(0)
        }
        if let i = args.firstIndex(of: "--plugin-window"), i + 2 < args.count {
            // Opens a VST3 instrument's own window and nothing else, and keeps writing what is set in it to a
            // saved sound, once a second, until the window's app is quit:  --plugin-window <bundle> /path/Name.json
            PluginBench.run(bundle: args[i + 1], file: args[i + 2])
        }
        if args.contains("--drum-levels") {
            // How loud each drum of each kit is, to check a kit's balance by number: the loudest tenth of a
            // second as the ear weighs it (K-weighted, LKFS) and the peak, for one full-strength hit.
            // --drum-levels            every kit;   --drum-levels --variants    every character of every pad
            func measure(_ t: TrackBuffer) -> (loud: Double, peak: Double) { (DrumKit.loudness(t), DrumKit.peakDB(t)) }
            if args.contains("--timbre") {
                // How bright (zero crossings a second) and how long (seconds) each drum of each kit is.
                print("kit," + DrumKit.names.joined(separator: ","))
                for kit in DrumKit.kits {
                    let row = (0..<16).map { pad -> String in
                        let t = DrumKit.render(pad, variant: kit.pads[pad], sampleRate: 48_000)
                        return String(format: "%.0f/%.2f", DrumKit.brightness(t), DrumKit.length(t))
                    }
                    print(kit.name + "," + row.joined(separator: ","))
                }
                exit(0)
            }
            if args.contains("--variants") {
                print("pad,name," + DrumKit.variants.joined(separator: ","))
                for pad in 0..<16 {
                    let row = DrumKit.variants.indices.map { String(format: "%.1f", measure(DrumKit.render(pad, variant: $0, sampleRate: 48_000)).loud) }
                    print("\(pad),\(DrumKit.names[pad])," + row.joined(separator: ","))
                }
            } else {
                print("kit," + DrumKit.names.joined(separator: ","))
                for kit in DrumKit.kits {
                    let row = (0..<16).map { pad -> String in
                        let m = measure(DrumKit.render(pad, variant: kit.pads[pad], sampleRate: 48_000))
                        return String(format: "%.1f/%.1f", m.loud, m.peak)
                    }
                    print(kit.name + "," + row.joined(separator: ","))
                }
            }
            exit(0)
        }
        if let i = args.firstIndex(of: "--sound-level"), i + 1 < args.count {
            // How loud a saved sound (a file of the Sounds folder) comes out, before its gain: one note
            // soft, one hard, then two at once.  --sound-level "/path/Solo Violin.json"
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: args[i + 1])), let saved = try? JSONDecoder().decode(SavedPlugin.self, from: data),
                  let path = saved.path, let uid = saved.uid,
                  let unit = try? PluginUnit(vst3: PluginInfo(vst3: path, uid: uid, name: saved.name, maker: "", instrument: true), sampleRate: 48_000) else {
                print("could not open that sound"); exit(1)
            }
            unit.state = saved.state
            let l = UnsafeMutablePointer<Float>.allocate(capacity: 512), r = UnsafeMutablePointer<Float>.allocate(capacity: 512)
            func run(_ blocks: Int) -> Float {
                var peak: Float = 0
                for b in 0..<blocks {
                    unit.generate(l, r, 512)
                    for k in 0..<512 { peak = max(peak, abs(l[k]), abs(r[k])) }
                    if b % 20 == 0 { RunLoop.main.run(until: Date().addingTimeInterval(0.03)) }
                }
                return peak
            }
            // Samples load in the background: wait until a note sounds, up to 40 s.
            var waited = 0
            while waited < 40 { unit.note(69, velocity: 100, offset: 0); let p = run(94); unit.note(69, velocity: 0, offset: 0); _ = run(94); if p > 0.0005 { break }; waited += 2 }
            if args.contains("--kit-notes") {
                // As a drum kit: what each of the sixteen pads' notes gives.  --sound-level "/path/Acoustic Kit.json" --kit-notes
                while waited < 40 { unit.note(36, velocity: 110, offset: 0); let p = run(94); unit.note(36, velocity: 0, offset: 0); _ = run(60); if p > 0.0005 { break }; waited += 2 }
                var rows: [String] = []
                for pad in 0..<16 {
                    let note = Mixer.kitNotes[pad]
                    unit.note(note, velocity: 110, offset: 0)
                    let p = run(60)
                    unit.note(note, velocity: 0, offset: 0)
                    _ = run(120)
                    rows.append(String(format: "%@ (%d): %.3f", DrumKit.names[pad], Int(note), p))
                }
                print("\(saved.name), gain \(saved.gain ?? 1); peak before gain for each pad's note: " + rows.joined(separator: " | "))
                fflush(stdout)
                _exit(0)
            }
            var out: [String] = []
            for (notes, vel) in [([69], 50), ([69], 100), ([69], 127), ([76], 127), ([88], 127), ([69, 76], 127)] as [([Int], Int)] {
                for n in notes { unit.note(UInt8(n), velocity: UInt8(vel), offset: 0) }
                let p = run(190)
                for n in notes { unit.note(UInt8(n), velocity: 0, offset: 0) }
                _ = run(140)
                out.append(String(format: "%@ v%d: %.3f", notes.map(String.init).joined(separator: "+"), vel, p))
            }
            print("\(saved.name), gain \(saved.gain ?? 1), waited \(waited) s; peaks before gain: " + out.joined(separator: " | "))
            fflush(stdout)
            _exit(0)
        }
        if args.contains("--selftest") { exit(SelfTest.run()) }
        if let i = args.firstIndex(of: "--write-demo"), i + 1 < args.count {
            exit(SelfTest.writeDemo(to: URL(fileURLWithPath: args[i + 1])))
        }
        if let i = args.firstIndex(of: "--analyze"), i + 1 < args.count {
            exit(SelfTest.analyze(Array(args[(i + 1)...])))
        }
        if let i = args.firstIndex(of: "--ask"), i + 1 < args.count {
            // Asks Claude for a file from the command line, to try the magic button without the window.
            let app = AppModel.shared
            app.scripts.prepare()
            app.assistant.prompt = args[i + 1]
            app.assistant.ask()
            while app.assistant.busy { RunLoop.main.run(until: Date().addingTimeInterval(0.2)) }
            print(app.assistant.status)
            if !app.assistant.failed { print("----\n" + app.scripts.text) }
            exit(app.assistant.failed ? 1 : 0)
        }
        if let i = args.firstIndex(of: "--link-probe") {
            exit(LinkModel.probe(setTempo: i + 1 < args.count ? Double(args[i + 1]) : nil))
        }
        if let i = args.firstIndex(of: "--suggest") {
            // Asks Claude for its three options from the command line and says what came back.
            let app = AppModel.shared
            app.scripts.prepare()
            app.assistant.prompt = i + 1 < args.count ? args[i + 1] : ""
            app.assistant.suggest()
            while app.assistant.busy { RunLoop.main.run(until: Date().addingTimeInterval(0.2)) }
            print(app.assistant.status)
            for o in app.assistant.options {
                print("— \(o.title) [\(o.touches)] \(o.what)\n  \(o.code.count) characters, \(o.problem.map { "ERROR: " + $0 } ?? "syntax clean")")
            }
            if args.contains("--code") { for o in app.assistant.options { print("=====\n" + o.code) } }
            exit(app.assistant.failed || app.assistant.options.contains { $0.problem != nil } ? 1 : 0)
        }
        if let i = args.firstIndex(of: "--preview"), i + 3 < args.count {
            exit(Preview.render(statePath: args[i + 1], outPath: args[i + 2], sampleRate: Double(args[i + 3]) ?? 48000))
        }
        if let i = args.firstIndex(of: "--render-file"), i + 2 < args.count {
            // Performs any performance file offline into a WAV: --render-file piece.js out.wav
            PulsApp.leave(SelfTest.renderShow(to: URL(fileURLWithPath: args[i + 2]), name: "file", file: args[i + 1]))
        }
        if let i = args.firstIndex(of: "--render-show"), i + 1 < args.count {
            // The show; with --tutorial the tutorial; with --file=<name> any built-in file.
            let named = args.first { $0.hasPrefix("--file=") }.map { String($0.dropFirst(7)) }
            PulsApp.leave(SelfTest.renderShow(to: URL(fileURLWithPath: args[i + 1]), name: named ?? (args.contains("--tutorial") ? DefaultScripts.tutorialName : DefaultScripts.showName)))
        }
        if let i = args.firstIndex(of: "--shots"), i + 1 < args.count {
            let dir = URL(fileURLWithPath: args[i + 1])
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            for line in StageRenderer.shared.renderStills(to: dir) { print(line) }
            exit(0)
        }
    }

    /// Straight out, with what was printed written first: a plug-in that was loaded (Kontakt) can hold the
    /// ordinary way out up for good, or fall over on it.
    /// Leaves at once, without the clean-up a plug-in can hang in. While the run is recording which code
    /// ran (scripts/coverage.sh sets LLVM_PROFILE_FILE) it leaves the ordinary way instead, because that
    /// record is written on the way out.
    static func quit(_ code: Int32) -> Never {
        fflush(stdout)
        if getenv("LLVM_PROFILE_FILE") != nil { exit(code) }
        _exit(code)
    }

    static func leave(_ code: Int32) -> Never { quit(code) }

    var body: some Scene {
        Window("Puls", id: "main") {
            RootView()
                .environment(AppModel.shared)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1512, height: 945)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = CommandLine.arguments
        NSApp.setActivationPolicy(.regular)
        // The control test works on its own window from the back: it must not take the screen.
        if args.contains("--uitest") {
            // With --front the test window comes in front of everything (it has to be seen to take clicks);
            // without it, it stays behind whatever the user is doing.
            if args.contains("--front") { NSApp.activate(ignoringOtherApps: true) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { UITest.run() }
        } else if args.contains("--back") {
            // Opened only to be looked at by a screenshot: stay behind whatever the user is doing.
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        AppModel.shared.io.muted = args.contains("--mute")
        AppModel.shared.start()
        if args.contains("--demo") { runDemo() }
        if let i = args.firstIndex(of: "--run"), i + 1 < args.count {
            let name = args[i + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                let app = AppModel.shared
                app.scripts.open(name)
                app.scripts.run()
                app.tab = .code
            }
        }
        if let i = args.firstIndex(of: "--options"), i + 1 < args.count, let answer = try? String(contentsOfFile: args[i + 1], encoding: .utf8) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                AppModel.shared.assistant.show(answer: answer)
                AppModel.shared.tab = .code
            }
        }
        if args.contains("--link") { AppModel.shared.link.enabled = true }
        // Flags for looking at a screen are written `--tab=sahne`: a value standing on its own
        // ("sahne") is taken by the system for a file to open, and the window then never appears.
        func value(_ flag: String) -> String? { args.first { $0.hasPrefix(flag + "=") }.map { String($0.dropFirst(flag.count + 1)) } }
        if let name = value("--tab") {
            let wanted = ["kitaplik": AppModel.Tab.library, "sahne": .stage, "kod": .code, "eklenti": .plugins, "midi": .midi, "ayar": .settings]
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { if let t = wanted[name] { AppModel.shared.tab = t } }
        }
        if let path = value("--library") {
            // Opens with a folder in the library, to look at the list with something in it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                let lib = AppModel.shared.library
                lib.folders = [URL(fileURLWithPath: path)]
                lib.rescan()
                AppModel.shared.tab = .library
            }
        }
        if let name = value("--kit") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                if let i = DrumKit.kits.firstIndex(where: { $0.name.lowercased() == name.lowercased() }) { AppModel.shared.pads.setKit(i) }
            }
        }
        if let pair = value("--swap") {
            // Swaps two blocks by name, to look at an arrangement: --swap=deckB,tabs
            let names = pair.split(separator: ",").compactMap { Block(rawValue: String($0)) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { if names.count == 2 { AppModel.shared.layout.move(names[0], to: names[1], .center) } }
        }
        if let spec = value("--dock") {
            // Puts a block on a side of another, to look at an arrangement: --dock=pads,deckB,right  (several with ';')
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                for one in spec.split(separator: ";") {
                    let parts = one.split(separator: ",").map(String.init)
                    guard parts.count == 3, let a = Block(rawValue: parts[0]), let edge = Arrangement.Edge(rawValue: parts[2]) else { continue }
                    if parts[1] == "all" { AppModel.shared.layout.dock(a, edge: edge) }
                    else if let b = Block(rawValue: parts[1]) { AppModel.shared.layout.move(a, to: b, edge) }
                }
            }
        }
        if let path = value("--picture") {
            // The window draws itself into a file: a look at it works with the screen locked too.
            DispatchQueue.main.asyncAfter(deadline: .now() + (args.contains("--look") ? 7 : 4)) {
                if let view = NSApp.windows.first(where: { $0.isVisible && $0.frame.height > 400 && (!args.contains("--waves") || $0.title == "Puls — Waves") && (!args.contains("--padmap") || $0.title == "Puls — Pad map") })?.contentView?.superview, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                }
                exit(0)
            }
        }
        if args.contains("--take-again") {
            // The project of that trial, opened in a new start: its performance and the inputs' sound are there.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                let app = AppModel.shared
                app.takes.play(app.takes.picked)
                var top: Float = 0
                let t = Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { _ in if app.mixer.tape.playing { top = max(top, app.strips.first { $0.index == Mixer.inputCh }?.strip.peak ?? 0) } }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    t.invalidate()
                    Log.write("take  trial: opened \(app.projects.current ?? "nothing"), plays \(app.takes.playing), input level \(top)")
                    exit(0)
                }
            }
        }
        if args.contains("--take") {
            // A short performance recorded and played with the real clock and sound; the log tells how it went.
            let app = AppModel.shared
            var began = 0.0, saw: [Bool: [(Double, Int)]] = [:]
            func at(_ t: Double, _ work: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: work) }
            let watch = Timer.scheduledTimer(withTimeInterval: 0.002, repeats: true) { _ in
                let held = app.pads.drums.held[0] > 0 ? 1 : 0, on = app.takes.playing
                guard began > 0, held != (saw[on]?.last?.1 ?? 0) else { return }
                saw[on, default: []].append((CACurrentMediaTime() - began, held))
            }
            at(1.5) { app.pads.stopAll(); app.pads.go(to: .drums); app.pads.latch = false; app.pads.setRepeat(on: false) }
            at(2) { began = CACurrentMediaTime()
                // A tone as the first input's loop: heard from the sequencer's start.
                let tone = (0..<96_000).map { 0.2 * sinf(Float($0 % 128) / 128 * 2 * .pi) }
                for slot in 0..<4 { app.input.looper.load(slot: slot, left: tone, right: tone, bars: 1, playing: true) }
                app.record.press(); app.pads.playKey.press(); app.pads.playKey.release() }
            for i in 0..<8 { at(2.5 + Double(i) * 0.31) { app.pads.triggers[0].velocity = 0.8; app.pads.triggers[0].press() }; at(2.6 + Double(i) * 0.31) { app.pads.triggers[0].release() } }
            at(5.2) { app.pads.stopKey.press() }
            at(5.5) { app.record.press() }
            at(5.8) { app.takes.play(app.takes.picked); began = CACurrentMediaTime() }
            at(10) {
                watch.invalidate()
                let a = saw[false] ?? [], b = saw[true] ?? []
                let shift = a.isEmpty || b.isEmpty ? 0 : b[0].0 - a[0].0
                let off = zip(a, b).map { abs($1.0 - $0.0 - shift) * 1000 }
                Log.write("take  trial: \(a.count) recorded, \(b.count) played, starts \(Int(shift * 1000)) ms later, at most \(Int(off.max() ?? -1)) ms off, over \(!app.takes.playing)")
                let saved = app.projects.save(as: "Take trial"), take = app.takes.saved.last
                Log.write("take  trial: saved \(saved), inputs \(take?.tape ?? []), file \(take?.file ?? "none")")
                exit(0)
            }
        }
        if args.contains("--padmap") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                let app = AppModel.shared
                app.midi.setUpSMCPad(); if !args.contains("--drums") { app.pads.go(to: .instrument(0)) }
                PadMapWindow.shared.open()
                if args.contains("--deep") { PadMapModel.shared.begin(1); PadMapModel.shared.go(4) }
            }
        }
        if args.contains("--waves") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                WavesWindow.shared.open(0)
                AppModel.shared.synth.noteDown(key: 1, note: 50)
            }
        }
        if args.contains("--look") {
            // The walk's frame on a knob and LISTEN at work, to look at them.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                let app = AppModel.shared
                app.listen.start(.instrument(0))
                app.synth.arp.press()
                app.synth.noteDown(key: 1, note: 50); app.synth.noteDown(key: 2, note: 54); app.synth.noteDown(key: 3, note: 57); app.synth.noteDown(key: 4, note: 51)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 5.5) { Walk.shared.look() }
        }
        if args.contains("--catch") {
            // CATCH with a rhythm already played into it, to look at its keys.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                let app = AppModel.shared
                var clock = 0.0
                app.catcher.now = { clock }
                app.seq.metronome = true
                app.catcher.press()
                for k in 0..<16 { clock = Double(k) * 0.5; app.catcher.struck(k % 2 == 0 ? 0 : 4, velocity: 0.8) }
                app.catcher.press()
                app.catcher.now = { CACurrentMediaTime() }
            }
        }
        if let kind = value("--fx1"), let type = FXType.allCases.first(where: { $0.name.lowercased() == kind }) {
            // An effect in the first slot, to look at its controls: --fx1=vowel
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { AppModel.shared.fx[0].slots[0].setType(type) }
        }
        if let name = value("--preset") {
            // A synth sound with a note held, to look at the block: --preset=chorus-pad, with --deep its second page.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                let app = AppModel.shared
                app.presets.useSynth(named: name.replacingOccurrences(of: "-", with: " "), on: app.synth)
                app.synth.deep = args.contains("--deep"); app.synth.noteDown(key: 900, note: 57)
            }
        }
        if let where_ = value("--drums2") {
            // A second drum machine with a groove on it, to look at: --drums2=block, or --drums2=seq for its page.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                let app = AppModel.shared
                guard let added = app.addDrums(show: true) else { return }
                added.kit?.setKit(2)
                added.kit?.applyGroove(folder: 1, 0)
                if where_ == "seq" { app.seq.page = .instrument(added.index); app.seq.open = true }
                if where_ == "all" { app.seq.page = .all; app.seq.open = true }
                if where_ == "routing" { app.tab = .plugins }
            }
        }
        if let count = value("--outs").flatMap({ Int($0) }) {
            // Adds outs and instruments, to look at the mixer and the routing tab with more than the first five:
            // --outs=3 adds three outs and three synths, each synth sent to its own out.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                let app = AppModel.shared
                for _ in 0..<count { if let out = app.addOut(), let inst = app.addInstrument(show: args.contains("--blocks")) { app.setOut(of: inst.index, to: out.index) } }
                if args.contains("--blocks") { _ = app.addInput(show: true); app.layout.open(.keys(of: 1)); app.layout.open(.synth(of: 1)) }
                app.tab = .plugins
            }
        }
        if ProcessInfo.processInfo.environment["PULS_ITEMS"] != nil {
            // What is being drawn again and again, ten seconds in: how many pieces, at what rate and size.
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
                let items = Drawing.shared.items.values
                var lines: [String] = []
                for fps in Drawing.rates {
                    let these = items.filter { $0.fps == fps }
                    let shown = these.filter { !$0.paused && $0.frame.width > 0 }
                    lines.append("\(fps) fps: \(these.count) pieces, \(shown.count) drawn, area \(Int(shown.reduce(0) { $0 + $1.frame.width * $1.frame.height }))")
                }
                FileHandle.standardError.write(("ITEMS " + lines.joined(separator: " | ") + "  islands \(IslandPump.shared.count)\n").data(using: .utf8)!)
            }
        }
        if args.contains("--hold") {
            // Holds a low note on the synth, to look at its display while it sounds.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { AppModel.shared.mixer.synth.noteOn(45, velocity: 0.9) }
        }
        if let spec = value("--carry") {
            // Holds a block in mid-drag over a point of another, to look at what is shown: --carry=pads,deckB,0.9,0.5
            let parts = spec.split(separator: ",").map(String.init)
            if parts.count == 4, let a = Block(rawValue: parts[0]), let b = Block(rawValue: parts[1]), let x = Double(parts[2]), let y = Double(parts[3]) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                    let layout = AppModel.shared.layout, k = layout.surfaceScale
                    guard let from = layout.frames[a], let to = layout.frames[b] else { return }
                    layout.beginDrag(a, at: CGPoint(x: (from.minX + 8) * k, y: (from.minY + 10) * k))
                    layout.drag(to: CGPoint(x: (to.minX + to.width * x) * k, y: (to.minY + to.height * y) * k))
                }
            }
        }
        if let name = value("--close"), let block = Block(rawValue: name) { DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { AppModel.shared.layout.close(block) } }
        if let name = value("--zoom"), let block = Block(rawValue: name) { DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { AppModel.shared.layout.zoomed = block } }
        if let name = value("--plugin") {
            // Loads an effect by name on the master and an instrument by name, to look at the tab: --plugin=AUDelay
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                let p = AppModel.shared.plugins
                if let info = p.effects.first(where: { $0.name == name }) { p.load("master", info) }
                if let info = p.instruments.first(where: { $0.name == name }) { p.load("inst0", info) }
                AppModel.shared.tab = .plugins
                // A VST3 by name, once the search for them is through: on DECK A if it is an effect.
                p.scan()
                DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) {
                    for info in p.vst3 where info.name == name {
                        let place = info.instrument ? "inst0" : "a"
                        p.load(place, info)
                        if args.contains("--pluginwin") { DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { p.openWindow(place) } }
                    }
                }
            }
        }
        if let path = value("--load") {
            // Loads a file on deck A and plays it, to look at its waveform.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { AppModel.shared.load(URL(fileURLWithPath: path), deck: 0) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 9.0) { let d = AppModel.shared.decks[0]; d.deck.seek(Double(d.deck.frames) * 0.3); d.togglePlay() }
        }
        if let scenario = value("--syncprobe") {
            // Loads the two demo tracks and goes through one order of PLAY and SYNC presses, printing
            // how far apart the two decks' beats are each second: --syncprobe=b|a|both|none|late
            let app = AppModel.shared
            func after(_ t: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: f) }
            after(1.0) { app.decks[0].loadDemo(); app.decks[1].loadDemo() }
            after(5.0) {
                if scenario == "a" || scenario == "both" { app.decks[0].syncButton.press() }
                if scenario == "both" { app.decks[1].syncButton.press() }
                app.decks[0].play.press()
            }
            after(7.3) { app.decks[1].play.press() }
            after(9.6) { if scenario == "b" || scenario == "late" { app.decks[1].syncButton.press() } }
            after(12.1) { if scenario == "late" { app.decks[0].syncButton.press() } }
            for i in 0..<24 {
                after(5.5 + Double(i)) {
                    let a = app.decks[0].deck, b = app.decks[1].deck
                    var e = (a.beatPhase(at: a.position) ?? 0) - (b.beatPhase(at: b.position) ?? 0)
                    if e > 0.5 { e -= 1 } else if e < -0.5 { e += 1 }
                    print(String(format: "t=%2d  A %@ %.2f BPM sync %d   B %@ %.2f BPM sync %d   apart %+.3f beats   master %d", i,
                                 a.playing ? "playing" : "stopped", a.effectiveBPM, a.sync ? 1 : 0, b.playing ? "playing" : "stopped", b.effectiveBPM, b.sync ? 1 : 0, e, app.mixer.masterDeck))
                    if i == 23 { exit(0) }
                }
            }
        }
        if args.contains("--gridedit") { DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { AppModel.shared.decks[0].gridEdit = true; AppModel.shared.decks[0].zoom = 4 } }
        if args.contains("--learn") { DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { AppModel.shared.midi.learning = true } }
        if args.contains("--codewin") { DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { AppModel.shared.codeExpanded = true } }
        if args.contains("--allpads") { DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { AppModel.shared.seq.allPads = true } }
        if let name = value("--skin"), let index = Skin.all.firstIndex(where: { $0.name.lowercased() == name.lowercased() }) {
            // A look by name, to see the surface in it: --skin=neon
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { AppModel.shared.setSkin(index, remember: false) }
        }
        if args.contains("--drawer") { DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { AppModel.shared.toggleDrawer(); if args.contains("--shut") { AppModel.shared.drawerOpen = false } } }
        if !args.contains("--uitest"), !args.contains("--selftest") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                let app = AppModel.shared
                // The instrument block shows what the pads are on: the drums, or the synth in hand.
                if app.pads.mode == .steps { app.pads.mode = .drum }
                app.padsWent(to: app.pads.target)
            }
        }
        if args.contains("--smoke") {
            // The smoke test: the whole app starts as it does for the performer (its own data folder, no
            // sound out), is put through the things a set begins with, and says so if it is still standing.
            //   Puls --smoke --mute        prints "SMOKE OK ..." and leaves with 0; a crash leaves no such line
            let app = AppModel.shared
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                // A sampled sound goes on an instrument while the GarageBand sounds are still being tried in
                // the background: the two together once brought the app down at launch.
                if let added = app.addInstrument(name: "SMOKE") {
                    _ = app.plugins.loadSound(added.pluginSlot, "gm:48")
                    _ = app.plugins.loadSound(added.pluginSlot, "gm:0")
                    app.pads.go(to: .instrument(added.index))
                    app.pads.latch = true
                    app.pads.triggers[0].press(); app.pads.triggers[0].release()
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                app.pads.go(to: .drums)
                app.pads.applyGroove(folder: 0, 0)
                app.pads.setRunning(true)
                app.toggleDrawer()
                app.layout.open(.drums)
                app.seq.open = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) {
                app.seq.open = false
                app.toggleDrawer()
                app.dockTabs()
                app.pads.stepGroove(1)
                app.pads.go(to: .fx)
                app.pads.go(to: .stage)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 6.5) {
                let blocks = app.layout.frames.count, problems = app.plugins.slots.filter { !$0.problem.isEmpty }.map { $0.id + ": " + $0.problem }
                // It leaves the sandbox as it found it.
                app.pads.setRunning(false)
                app.pads.stopEverything()
                app.seq.undo()
                for i in app.instruments where i.name == "SMOKE" { app.removeInstrument(i.index) }
                app.layout.reset()
                app.saveNow()
                let ok = blocks >= 5 && app.audioError.isEmpty
                print("\(ok ? "SMOKE OK" : "SMOKE FAILED"): \(blocks) blok, \(app.instruments.count) enstrüman, ses motoru \(app.audioRunning ? "çalışıyor" : "duruyor")\(app.audioError.isEmpty ? "" : " (" + app.audioError + ")"), eklenti sorunları: \(problems.isEmpty ? "yok" : problems.joined(separator: "; "))")
                PulsApp.quit(ok ? 0 : 1)
            }
        }
        if let name = value("--balance"), let block = Block(rawValue: name) {
            // Shares out the row a block sits in by what each block needs: --balance=pads
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { AppModel.shared.layout.balanceRow(of: block) }
        }
        if let name = value("--pads") {
            let wanted = ["dizi": PadsModel.Mode.steps, "davul": .drum, "fx": .fx, "sahne": .stage, "notes": .notes, "split": .split, "loops": .loops]
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { if let m = wanted[name] { AppModel.shared.pads.mode = m } else if name == "input" { AppModel.shared.pads.go(to: .input(0)) } }
            // With --blocks the drum block is on the surface too.
            if args.contains("--blocks") { DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { AppModel.shared.layout.open(.drums) } }
        }
        if let i = args.firstIndex(of: "--bpm"), i + 1 < args.count, let bpm = Double(args[i + 1]) { AppModel.shared.setManualBPM(bpm) }
        if let text = args.first(where: { $0.hasPrefix("--width=") })?.dropFirst(8), let width = Double(text) {
            // A narrower window, to look at the surface when it is drawn scaled down.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                guard let w = NSApp.windows.first(where: { $0.frame.width > 600 }) else { return }
                w.setFrame(NSRect(x: w.frame.minX, y: w.frame.minY, width: width, height: width * 0.6), display: true)
            }
        }
        if args.contains("--seq") {
            // Opens the sequencer with something in it, to look at the screen.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                let app = AppModel.shared, seq = app.seq
                seq.state = SeqState()
                seq.setBars(2)
                for s in stride(from: 0, to: 32, by: 4) { seq.setDrum(0, s, 100) }
                for s in [4, 12, 20, 28] { seq.setDrum(5, s, 110) }
                for s in stride(from: 2, to: 32, by: 4) { seq.setDrum(15, s, 90) }
                seq.setDrum(14, 30, 100); seq.setDrum(10, 7, 90); seq.setDrum(10, 23, 90)
                for (step, note, length) in [(0, 45, 3), (3, 45, 1), (6, 43, 2), (8, 45, 3), (12, 40, 2), (14, 43, 2), (16, 45, 3), (19, 45, 1), (22, 48, 2), (24, 45, 4), (28, 40, 4)] {
                    seq.addNote(note: note, step: step, length: length)
                }
                if args.contains("--channels") {
                    // Channels of different lengths, to look at them: one bar of drums under two bars of
                    // notes, a second lane, and a loop on the input.
                    seq.setDrumBars(1)
                    if let other = app.instruments.first(where: { $0.name == "PAD" }) ?? app.addInstrument(name: "PAD") {
                        seq.addLane(instrument: other.index)
                        seq.setLaneBars(4)
                        seq.addNote(note: 52, step: 0, length: 16); seq.addNote(note: 55, step: 32, length: 16)
                        seq.selectLane(0)
                    }
                    let frames = Int((8 / app.mixer.clock.beatsPerSample).rounded())
                    let wave = (0..<frames).map { 0.2 * sinf(2 * .pi * 196 * Float($0) / Float(app.mixer.sr)) }
                    app.mixer.loopers[0].load(slot: 0, left: wave, right: wave, bars: 2, playing: true)
                }
                // With --pads=loops, two loops are kept on the LOOPS pads, to look at them.
                if value("--pads") == "loops" { seq.keepLoop(at: 0, track: .drums); seq.keepLoop(at: 1, track: .lane(0)); seq.keepLoop(at: 4, track: .drums) }
                seq.open = !args.contains("--closed")
                // The page to open on: --page=all, --page=drums, --page=synth (the first instrument).
                if let page = value("--page") { seq.page = page == "all" ? .all : (page == "drums" ? .drums : .instrument(0)) }
                if args.contains("--closed") { if value("--pads") == nil { app.pads.mode = .steps }; app.tab = .code }
                if args.contains("--play") { app.pads.setRunning(true) }
                if args.contains("--select") {
                    seq.tool = .select
                    seq.select(hits: [Sequencer.key(0, 0), Sequencer.key(0, 4), Sequencer.key(5, 4)], notes: Set(seq.notes[seq.noteEdit].prefix(3).map { Sequencer.key($0.note, $0.step) }))
                }
            }
        }
        // The very first time, with nothing asked on the command line: point at the tutorial once.
        if args.count == 1, !UserDefaults.standard.bool(forKey: "puls.welcomed") {
            UserDefaults.standard.set(true, forKey: "puls.welcomed")
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                AppModel.shared.tutor.show("First time? ▶ TUTORIAL shows the whole desk in four minutes by playing it.", target: "show.tutorial", seconds: 9)
            }
        }
        // To try it: --sandbox --projects --then-open=<name> picks a project from the menu by itself (none: a clean desk).
        if Host.testing, let name = value("--then-open") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { AppModel.shared.projects.open(name.isEmpty ? nil : name) }
        }
        // To try it: --sandbox --try-walk goes round a real window the way a device does and says what happened.
        // The same for the recording's sign: presses REC once.
        if Host.testing, args.contains("--try-rec") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { AppModel.shared.seq.recordPressed(); print("rec pressed"); fflush(stdout) }
        }
        if Host.testing, args.contains("--try-walk") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { Walk.shared.tryOut() }
        }
        // The red button asks before the window goes: after Cancel there has to be a window to go back to.
        if AppModel.shared.projects.on {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                let close = NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }?.standardWindowButton(.closeButton)
                close?.target = NSApp
                close?.action = #selector(NSApplication.terminate(_:))
            }
        }
        // The search field would otherwise take the keyboard as the window opens, and the keys would type
        // into it instead of playing the synth.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            NSApp.windows.forEach { $0.makeFirstResponder(nil) }
            AppModel.shared.typing = false
        }
        if args.contains("--tutorial") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { AppModel.shared.toggleShow(DefaultScripts.tutorialName) }
        }
        if args.contains("--show") {
            // The show that is picked, the one the SHOW button would play: not always the first.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { AppModel.shared.toggleShow(kind: .show) }
        }
    }

    /// Loads the built-in loops and starts a small performance, to see the app alive at a glance.
    private func runDemo() {
        let app = AppModel.shared
        app.decks.forEach { $0.loadDemo() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            app.decks[0].play.press()
            app.decks[1].syncButton.press()
            app.decks[1].play.press()
            app.strips[0].setFX(0, true)
            app.fx[0].slots[1].on.press()
            app.synth.apply(preset: 3)
            app.synth.arp.press()
            app.synth.latch.press()
            for (i, n) in [57, 60, 64].enumerated() { app.synth.noteDown(key: 900 + i, note: n) }
            for i in 0..<3 { app.synth.noteUp(key: 900 + i) }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // A show still running takes its own instruments and outs away before the session is saved.
        AppModel.shared.engine.stopAll()
        AppModel.shared.saveNow()
        AppModel.shared.projects.ended()
        AppModel.shared.io.stop()
        // Straight out once everything is saved and the sound has stopped. Some plug-ins (Kontakt) keep
        // threads of their own running and fall over when the process takes their code apart on the ordinary
        // way out, which the Mac then reports as Puls quitting unexpectedly.
        if AppModel.shared.plugins.slots.contains(where: { $0.loaded }) { fflush(stdout); _exit(0) }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        AppModel.shared.projects.mayLeave() ? .terminateNow : .terminateCancel
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

/// One plug-in on its own, to set up a sound with (see `--plugin-window`).
enum PluginBench {
    static func run(bundle: String, file: String) -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        guard let info = (PluginCatalog.readVST3(bundle) ?? []).first(where: { $0.instrument }) else { print("no instrument in \(bundle)"); exit(1) }
        guard let unit = try? PluginUnit(vst3: info, sampleRate: 48_000) else { print("could not open \(info.name)"); exit(1) }
        if let data = try? Data(contentsOf: URL(fileURLWithPath: file)), let s = try? JSONDecoder().decode(SavedPlugin.self, from: data) { unit.state = s.state }
        unit.openWindow()
        let l = UnsafeMutablePointer<Float>.allocate(capacity: 512), r = UnsafeMutablePointer<Float>.allocate(capacity: 512)
        var block = 0, peak: Float = 0
        Timer.scheduledTimer(withTimeInterval: 512.0 / 48_000, repeats: true) { _ in
            // Its audio runs, unheard: a sampler loads what is chosen in it only while it is running.
            if block % 375 == 0 { unit.note(57, velocity: 100, offset: 0) }
            if block % 375 == 180 { unit.note(57, velocity: 0, offset: 0) }
            unit.generate(l, r, 512)
            for k in 0..<512 { peak = max(peak, abs(l[k])) }
            block += 1
        }
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            guard let state = unit.state else { return }
            let entry = SavedPlugin(slot: "inst0", type: 0, subtype: 0, manufacturer: 0, name: info.name, state: state,
                                    enabled: true, format: "vst3", path: info.path, uid: info.uid, sound: nil, gain: nil)
            if let data = try? JSONEncoder().encode(entry) { try? data.write(to: URL(fileURLWithPath: file), options: .atomic) }
            print(String(format: "state %d bytes, peak %.4f", state.count, peak)); fflush(stdout)
            peak = 0
        }
        app.run()
        exit(0)
    }
}
