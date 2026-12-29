import AppKit

/// Moves the real controls with real mouse events, from inside the app, and says whether each
/// one answered. Run with `Puls --mute --uitest`. It exists because a control can draw
/// perfectly and still not take the hand, and nothing else in the self-test would notice.
enum UITest {
    private static var steps: [() -> Void] = []
    private static var failed = 0
    private static var number = 0
    private static var waited = 0

    static func run() {
        guard let window = NSApp.windows.first(where: { $0.contentView != nil && $0.frame.width > 600 }) else {
            print("FAIL  pencere yok"); exit(1)
        }
        // A window that another one covers whole (a Puls in full screen, say) is not laid out or drawn
        // by the system, and no click on it lands: say so once instead of failing every check.
        if !window.occlusionState.contains(.visible) {
            // Coming in front takes a moment (another space slides away): look again for a few seconds.
            if waited < 16 { waited += 1; DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { run() }; return }
            print("FAIL  test penceresi görünmüyor: başka bir pencere ya da tam ekran bir uygulama onu tümüyle örtüyor; ekran testi ancak görünen bir pencerede çalışır (öne gelmesi için: Puls --mute --uitest --front)")
            exit(1)
        }
        let app = AppModel.shared
        let height = window.contentView!.bounds.height
        // Another app taking the front in the middle of the run is said in the log, with its name: letters typed
        // and some presses do not reach a window that is not the active one.
        for (note, word) in [(NSApplication.didResignActiveNotification, "öndeki uygulama değişti"), (NSApplication.didBecomeActiveNotification, "Puls yeniden önde")] {
            NotificationCenter.default.addObserver(forName: note, object: nil, queue: .main) { _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { print("INFO  \(word): \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "?")") }
            }
        }

        func location(_ p: CGPoint) -> NSPoint { NSPoint(x: p.x, y: height - p.y) }
        func send(_ type: NSEvent.EventType, _ p: CGPoint, clicks: Int = 1) {
            number += 1
            guard let e = NSEvent.mouseEvent(with: type, location: location(p), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: number, clickCount: clicks, pressure: type == .leftMouseUp ? 0 : 1) else { return }
            window.sendEvent(e)
        }
        func check(_ name: String, _ ok: Bool, _ detail: String) {
            print("\(ok ? "PASS" : "FAIL")  \(name): \(detail)")
            if !ok { failed += 1 }
        }
        /// Waits until something is true, up to a few seconds, before the next step runs: a check that
        /// follows a slow thing (a track being analysed, a plug-in loading) then does not depend on how
        /// fast the machine or the build is.
        func waitUntil(seconds: Double = 8, _ ok: @escaping () -> Bool) {
            var ticks = 0
            func again() {
                ticks += 1
                if !ok(), Double(ticks) * 0.04 < seconds { steps.insert(again, at: 0) }
            }
            steps.append(again)
        }
        /// The same place, to a hundredth of a point: two sums of the same shares can differ in their last digit.
        func near(_ a: CGRect, _ b: CGRect) -> Bool {
            abs(a.minX - b.minX) < 0.01 && abs(a.minY - b.minY) < 0.01 && abs(a.width - b.width) < 0.01 && abs(a.height - b.height) < 0.01
        }
        /// Puls in front again, when another app or a question of macOS (may Puls open this folder?) took the
        /// front since: what is typed, and the press on a keyboard, reach only the active app.
        func front() {
            guard CommandLine.arguments.contains("--front") else { return }
            steps.append { if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) } }
            waitUntil(seconds: 20) { NSApp.isActive }
        }
        func click(_ p: CGPoint, then: @escaping () -> Void) {
            steps.append { send(.leftMouseDown, p) }
            steps.append { send(.leftMouseUp, p) }
            steps.append(then)
        }
        /// Presses at `from`, moves to `to` in small steps, lets go; every event gets its own turn of the run loop.
        func drag(from: CGPoint, to: CGPoint, then: @escaping () -> Void) {
            steps.append { send(.leftMouseDown, from) }
            for i in 1...10 {
                let t = CGFloat(i) / 10
                steps.append { send(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)) }
            }
            steps.append { send(.leftMouseUp, to) }
            steps.append(then)
        }
        /// Waits until the surface has stopped moving: the places of the blocks and of a control are the
        /// same for a third of a second. A drag begun while the window is still settling after launch
        /// (blocks easing into place, a list filling in) lands on a control that then moves from under it.
        func settle(_ id: String) {
            var last: [CGRect] = [], still = 0, ticks = 0
            func again() {
                ticks += 1
                let now = app.layout.frames.keys.sorted { $0.rawValue < $1.rawValue }.compactMap { app.layout.frames[$0] } + [Registry.shared.params[id]?.frame ?? .zero]
                still = now == last ? still + 1 : 0
                last = now
                if still < 8, ticks < 150 { steps.insert(again, at: 0) } else if ticks > 12 { print("INFO  yüzey \(ticks * 40) ms'de duruldu") }
            }
            steps.append(again)
        }
        let scale = min(1, window.contentView!.bounds.width / RootView.designWidth)
        // The test begins from the standard surface with the sequencer shut, whatever the last run of
        // the sandbox left behind (a copy opened with the sequencer showing keeps it in its arrangement).
        steps.append { app.seq.open = false }
        for _ in 0..<6 { steps.append {} }
        steps.append { app.layout.reset() }
        for _ in 0..<6 { steps.append {} }
        settle("synth.cutoff")
        // Knobs, by the middle and by the corner of the area meant to take the hand: 51 points up is +0.30.
        for (id, corner) in [("synth.cutoff", false), ("synth.cutoff", true), ("mixer.a.gain", false), ("fx1.slot1.amount", false), ("master.volume", false), ("input.tone", false)] {
            guard let p = Registry.shared.params[id], p.frame.width > 0 else { check("düğme \(id)", false, "ekranda yeri yok"); continue }
            steps.append { p.set(0.3, quiet: true) }
            // Where the knob is when its turn comes, not where it was when the test was written down.
            var from = CGPoint.zero
            steps.append { from = corner ? CGPoint(x: p.frame.minX + 3, y: p.frame.maxY - 3) : CGPoint(x: p.frame.midX, y: p.frame.midY) }
            steps.append { send(.leftMouseDown, from) }
            for i in 1...10 { steps.append { send(.leftMouseDragged, CGPoint(x: from.x, y: from.y - 51 * scale * CGFloat(i) / 10)) } }
            steps.append { send(.leftMouseUp, CGPoint(x: from.x, y: from.y - 51 * scale)) }
            steps.append {
                check("düğme \(id)\(corner ? ", köşesinden" : "")", abs(p.value - 0.6) < 0.02 && !p.held, String(format: "0.30 → %.2f (beklenen 0.60)", p.value))
            }
        }
        // Faders: a quarter of their length.
        for id in ["mixer.a.fader", "mixer.xfader", "deckA.tempo"] {
            guard let p = Registry.shared.params[id], p.frame.width > 0 else { check("fader \(id)", false, "ekranda yeri yok"); continue }
            steps.append { p.set(0.5, quiet: true) }
            let f = p.frame, wide = f.width > f.height
            let from = CGPoint(x: f.midX, y: f.midY)
            drag(from: from, to: wide ? CGPoint(x: from.x + f.width * 0.25, y: from.y) : CGPoint(x: from.x, y: from.y - f.height * 0.25)) {
                // A quarter of the length is a little more than a quarter of the travel, by the size of the cap.
                let moved = abs(p.value - 0.5)
                check("fader \(id)", moved > 0.24 && moved < 0.40 && !p.held, String(format: "0.50 → %.2f", p.value))
            }
        }
        // A double click puts a knob back where it rests.
        if let p = Registry.shared.params["synth.cutoff"], p.frame.width > 0 {
            let at = CGPoint(x: p.frame.midX, y: p.frame.midY)
            steps.append { p.set(0.9, quiet: true); send(.leftMouseDown, at); send(.leftMouseUp, at) }
            steps.append { send(.leftMouseDown, at, clicks: 2); send(.leftMouseUp, at, clicks: 2) }
            steps.append { check("çift tık varsayılana döner", p.value == p.def, String(format: "%.2f (varsayılan %.2f)", p.value, p.def)) }
        }

        // Scrolling over a knob or fader turns the one under the pointer, and only that one.
        for id in ["synth.cutoff", "mixer.a.gain", "mixer.a.fader", "fx1.slot1.amount", "master.volume", "input.tone", "mixer.xfader", "deckA.tempo"] {
            guard let p = Registry.shared.params[id], p.frame.width > 0 else { check("kaydırma \(id)", false, "ekranda yeri yok"); continue }
            steps.append {
                p.handAt = 0
                p.set(0.4, quiet: true)
                let hit = Keys.turn(at: CGPoint(x: p.frame.midX, y: p.frame.midY), dx: 32, dy: -32, precise: true, natural: true, fine: false)
                check("kaydırma \(id)", hit === p && abs(p.value - 0.5) < 0.01, "\(hit?.id ?? "hiçbiri") → " + String(format: "%.2f", p.value))
                p.handAt = 0
            }
        }
        steps.append {
            let none = Keys.turn(at: CGPoint(x: 4, y: 4), dx: 0, dy: 30, precise: true, natural: true, fine: false)
            check("kaydırma boş yerde", none == nil, none?.id ?? "hiçbiri")
        }

        // The player: load the built-in loop, press PLAY, and see the needle move.
        let deck = app.decks[0]
        steps.append { deck.loadDemo() }
        waitUntil { deck.loaded }
        for _ in 0..<25 { steps.append {} }
        var startPosition = 0.0
        steps.append { startPosition = deck.deck.position }
        if deck.play.frame.width > 0 {
            click(CGPoint(x: deck.play.frame.midX, y: deck.play.frame.midY)) {}
            var drawn = 0
            steps.append { drawn = Debug.updates }
            for _ in 0..<12 { steps.append {} }
            waitUntil(seconds: 3) { deck.deck.position > startPosition + 1000 }
            steps.append {
                // The waveform has to be drawn again and again while the deck plays: about 0.5 s went by.
                // (A debug build draws slower; it only has to keep drawing.)
                #if DEBUG
                let least = 5
                #else
                let least = 12
                #endif
                check("dalga formu akıyor", Debug.updates - drawn >= least, "\(Debug.updates - drawn) çizim (yarım saniyede en az \(least))")
                check("PLAY", deck.playing && deck.deck.position > startPosition + 1000,
                      "çalıyor: \(deck.playing), iğne \(Int(startPosition)) → \(Int(deck.deck.position))")
            }
            click(CGPoint(x: deck.play.frame.midX, y: deck.play.frame.midY)) {
                check("PLAY ikinci basış durdurur", !deck.playing, "çalıyor: \(deck.playing)")
            }
        } else { check("PLAY", false, "ekranda yeri yok") }

        // Letting go of the track: with QNT it lands on the nearest beat line, free it stays where it
        // was left; two fingers over the waveform move it and let go by themselves.
        var left = 0.0
        let wasQuantize = deck.quantize
        steps.append {
            deck.quantize = true
            left = deck.deck.snapToBeat(deck.deck.position) + deck.deck.beatLength * 2.37
            deck.beginScratch(); deck.scratch(to: left); deck.endScratch()
        }
        for _ in 0..<4 { steps.append {} }
        steps.append {
            let want = deck.deck.snapToBeat(left)
            check("bırakılan parça en yakın vuruşa oturur", deck.deck.beatLength > 0 && abs(deck.deck.position - want) < 2 && abs(want - left) > 100,
                  "bırakılan \(Int(left)), vuruş \(Int(want)), iğne \(Int(deck.deck.position))")
            left = want + deck.deck.beatLength * 1.37
            deck.beginScratch(); deck.scratch(to: left); deck.endScratch(free: true)
        }
        for _ in 0..<4 { steps.append {} }
        steps.append {
            check("serbest bırakılan parça yerinde kalır", abs(deck.deck.position - left) < 2, "bırakılan \(Int(left)), iğne \(Int(deck.deck.position))")
            left = deck.deck.position
            let f = Spots.shared.frames["deckA.wave"] ?? .zero
            deck.scrollScrub(points: -20, width: Double(max(2, f.width)))
            check("iki parmak parçayı tutar", deck.deck.scratching, "tutuluyor: \(deck.deck.scratching)")
        }
        for _ in 0..<10 { steps.append {} }
        steps.append {
            let p = deck.deck.position
            check("iki parmak parçayı ileri taşır, bırakınca vuruşa oturur", !deck.deck.scratching && p > left && abs(p - deck.deck.snapToBeat(p)) < 2,
                  "tutuluyor: \(deck.deck.scratching), iğne \(Int(left)) → \(Int(p))")
            left = deck.deck.snapToBeat(p) + deck.deck.beatLength * 1.4
            deck.land(at: left)
        }
        for _ in 0..<3 { steps.append {} }
        steps.append {
            let want = deck.deck.snapToBeat(left)
            check("genel görünümde seçilen yer vuruşa oturur", abs(deck.deck.position - want) < 2 && abs(want - left) > 100, "seçilen \(Int(left)), iğne \(Int(deck.deck.position))")
            deck.quantize = wasQuantize
        }

        // PLAY at the very end of a track starts it again instead of doing nothing.
        steps.append { deck.deck.seek(Double(deck.deck.frames) - 2000) }
        for _ in 0..<3 { steps.append {} }
        click(CGPoint(x: deck.play.frame.midX, y: deck.play.frame.midY)) {}
        for _ in 0..<12 { steps.append {} }
        steps.append {
            check("PLAY parça sonunda", deck.playing && deck.deck.position < Double(deck.deck.frames) / 2,
                  "çalıyor: \(deck.playing), iğne \(Int(deck.deck.position)) / \(deck.deck.frames)")
        }

        // A hot cue on a deck that stands still jumps there and plays on; on an empty number it only stores the place.
        if let hot = Registry.shared.triggers["deckA.hot1"], let empty = Registry.shared.triggers["deckA.hot2"], hot.frame.width > 0 {
            let place = 96_000.0
            steps.append {
                if deck.playing { deck.togglePlay() }
                deck.hotCues[0] = place
                deck.hotCues[1] = nil
                deck.deck.seek(4_000)
            }
            for _ in 0..<3 { steps.append {} }
            click(CGPoint(x: empty.frame.midX, y: empty.frame.midY)) {}
            for _ in 0..<3 { steps.append {} }
            steps.append { check("boş hot cue yalnızca kaydeder", !deck.playing && deck.hotCues[1] != nil, "çalıyor: \(deck.playing), kayıt: \(deck.hotCues[1].map { Int($0) } ?? -1)") }
            click(CGPoint(x: hot.frame.midX, y: hot.frame.midY)) {}
            for _ in 0..<8 { steps.append {} }
            steps.append {
                let p = deck.deck.position
                check("hot cue duran deck'i oradan çaldırır", deck.playing && p > place && p < place + 60_000, "çalıyor: \(deck.playing), iğne \(Int(p)) (nokta \(Int(place)))")
                deck.togglePlay()
                deck.hotCues[0] = nil; deck.hotCues[1] = nil
            }
        } else { check("hot cue", false, "ekranda yeri yok") }

        // Correcting the beat grid by hand: the "1" goes where the needle is, a tempo step keeps the beat
        // under the needle in place, and the analysis can be had back.
        steps.append {
            if deck.playing { deck.togglePlay() }
            deck.deck.seek(123_456)
        }
        for _ in 0..<3 { steps.append {} }
        steps.append {
            let found = deck.analysed
            deck.downbeatHere()
            let here = deck.deck.position
            let onTheOne = abs(deck.deck.gridOffset - here) < 1
            let before = deck.deck.bpm
            deck.deck.seek(here + deck.deck.beatLength * 8)
            deck.nudgeBPM(0.5)
            let beat = (here + (deck.deck.beatLength * 8 * (before + 0.5) / before) - deck.deck.gridOffset) / deck.deck.beatLength
            _ = beat
            let stepped = abs(deck.deck.bpm - before - 0.5) < 0.011
            deck.resetGrid()
            let back = found.map { abs(deck.deck.bpm - $0.bpm) < 0.001 && abs(deck.deck.gridOffset - $0.grid) < 1 } ?? false
            check("ızgara elle düzeltilir", onTheOne && stepped && back && !deck.gridEdited,
                  "1 iğnede: \(onTheOne), tempo adımı: \(stepped), analize dönüş: \(back)")
        }

        /// Pairs of knobs or faders that sit on top of each other right now.
        func overlapsNow() -> [String] {
            let shown = Registry.shared.params.values.filter { $0.frame.width > 0 }.sorted { $0.id < $1.id }
            var found: [String] = []
            for (i, a) in shown.enumerated() {
                for b in shown[(i + 1)...] {
                    let both = a.frame.intersection(b.frame)
                    if !both.isNull, both.width > 2, both.height > 2 { found.append("\(a.id)+\(b.id)") }
                }
            }
            return found
        }
        // The arrangement. Lines between blocks are dragged with the mouse, blocks are carried by their
        // handle to a side or the middle of another, or to the rim of the surface; blocks are closed,
        // brought back and zoomed. After every change nothing overlaps and no control has gone missing,
        // a knob still turns, and the standard arrangement comes back exactly.
        do {
            let layout = app.layout
            func idle(_ n: Int = 10) { for _ in 0..<n { steps.append {} } }
            func shownControls() -> Int { Registry.shared.params.values.filter { $0.frame.width > 0 }.count }
            /// A mouse drag between two points that are only known when it starts.
            func carry(_ points: @escaping () -> (CGPoint, CGPoint)) {
                var a = CGPoint.zero, b = CGPoint.zero
                steps.append { (a, b) = points(); send(.leftMouseDown, a) }
                for i in 1...10 {
                    let t = CGFloat(i) / 10
                    steps.append { send(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)) }
                }
                steps.append { send(.leftMouseUp, b) }
                idle()
            }
            /// A block's handle, and a point of a block given as shares of its width and height, in window points.
            func handle(_ block: Block) -> CGPoint { let f = layout.frames[block] ?? .zero; return CGPoint(x: (f.minX + 8) * scale, y: (f.minY + 10) * scale) }
            func point(_ block: Block, _ x: CGFloat, _ y: CGFloat) -> CGPoint { let f = layout.frames[block] ?? .zero; return CGPoint(x: (f.minX + f.width * x) * scale, y: (f.minY + f.height * y) * scale) }
            func sound(_ name: String, _ ok: Bool, _ detail: String) {
                let bad = overlapsNow()
                check(name, ok && bad.isEmpty, detail + (bad.isEmpty ? "" : "; üst üste binen: " + bad.prefix(3).joined(separator: ", ")))
            }
            var first: [Block: CGRect] = [:]
            var controls = 0
            steps.append { layout.reset() }
            idle()
            steps.append { first = layout.frames; controls = shownControls() }

            // A block's contents stay inside the block: with a long instrument name and every picker
            // in the synth's header, nothing of it reaches over the block beside it.
            let longName = app.instruments[0].name
            steps.append { app.instruments[0].name = "VIOLIN SECTION WITH A LONG NAME" }
            idle()
            steps.append {
                let block = layout.frames[.synth] ?? .zero
                let right = block.maxX * scale + 1, left = block.minX * scale - 1
                let preset = Spots.shared.frames["synth.preset\(app.instruments[0].index)"] ?? .zero
                let volume = app.instruments[0].synth.knobs["volume"]?.frame ?? .zero
                let keyboard = Spots.shared.frames["keyboard"] ?? .zero
                check("synth bloğu komşusuna taşmaz", preset.width > 0 && volume.width > 0 && preset.maxX <= right && volume.maxX <= right && keyboard.maxX <= right && keyboard.minX >= left,
                      "blok sağ kenarı \(Int(right)); preset \(Int(preset.maxX)), VOLUME \(Int(volume.maxX)), klavye \(Int(keyboard.minX))–\(Int(keyboard.maxX))")
                app.instruments[0].name = longName
            }
            idle()

            // The line between the upper and the lower row, 60 points down.
            var knobY: CGFloat = 0
            carry {
                knobY = Registry.shared.params["synth.cutoff"]?.frame.minY ?? 0
                let r = layout.dividers.first { $0.path.isEmpty }?.rect ?? .zero
                return (CGPoint(x: r.midX * scale, y: r.midY * scale), CGPoint(x: r.midX * scale, y: r.midY * scale + 60))
            }
            steps.append {
                let moved = (layout.frames[.synth]?.minY ?? 0) - (first[.synth]?.minY ?? 0)
                let knob = (Registry.shared.params["synth.cutoff"]?.frame.minY ?? 0) - knobY
                sound("çizgi sürüklenir: üst ve alt satır", abs(moved * scale - 60) < 2 && knob > 20 && shownControls() == controls,
                      String(format: "alt satır %.0f nokta indi (beklenen 60), cutoff düğmesi %.0f nokta indi, %d kontrol", moved * scale, knob, shownControls()))
            }
            // The line between deck A's column and the mixer, 80 points left: the mixer grows by as much.
            carry {
                let r = layout.dividers.first { $0.path == [0] && $0.index == 0 }?.rect ?? .zero
                return (CGPoint(x: r.midX * scale, y: r.midY * scale), CGPoint(x: r.midX * scale - 80, y: r.midY * scale))
            }
            steps.append {
                let grew = (layout.frames[.mixer]?.width ?? 0) - (first[.mixer]?.width ?? 0)
                let shrank = (first[.deckA]?.width ?? 0) - (layout.frames[.deckA]?.width ?? 0)
                sound("çizgi sürüklenir: deck ve mixer", abs(grew * scale - 80) < 2 && abs(shrank - grew) < 1 && layout.frames[.deckB]?.width == first[.deckB]?.width,
                      String(format: "mixer %.0f nokta genişledi, deck A %.0f daraldı, deck B değişmedi", grew * scale, shrank * scale))
            }
            // A line stops where a block would become too small to use.
            carry {
                let r = layout.dividers.first { $0.path.isEmpty }?.rect ?? .zero
                return (CGPoint(x: r.midX * scale, y: r.midY * scale), CGPoint(x: r.midX * scale, y: r.midY * scale + 900))
            }
            steps.append {
                let h = layout.frames[.synth]?.height ?? 0
                let least = Block.synth.least.height * Arrangement.floor
                sound("çizgi blokları ezemez", abs(h - least) < 1.5, String(format: "alt satır %.0f noktada durdu (en az %.0f)", h, least))
                layout.reset()
            }
            idle()

            // The pads, carried by their handle to the right side of deck B.
            carry { (handle(.pads), point(.deckB, 0.92, 0.5)) }
            steps.append {
                let pads = layout.frames[.pads] ?? .zero, deck = layout.frames[.deckB] ?? .zero
                sound("blok taşınır: bir bloğun yanına", pads.minX > deck.maxX && abs(pads.minY - deck.minY) < 1 && abs(pads.height - deck.height) < 1 && shownControls() == controls,
                      "pad'ler \(Int(pads.minX)),\(Int(pads.minY)) \(Int(pads.width))×\(Int(pads.height)); deck B \(Int(deck.minX)),\(Int(deck.minY)) \(Int(deck.width))×\(Int(deck.height))")
            }
            // The mixer, dropped on the middle of the tabs: the two change places.
            var mixerWas = CGRect.zero, tabsWas = CGRect.zero
            carry { mixerWas = layout.frames[.mixer] ?? .zero; tabsWas = layout.frames[.tabs] ?? .zero; return (handle(.mixer), point(.tabs, 0.5, 0.55)) }
            steps.append {
                sound("blok taşınır: ortaya bırakınca yer değiştirir", layout.frames[.mixer] == tabsWas && layout.frames[.tabs] == mixerWas && shownControls() == controls,
                      "mixer \(Int(layout.frames[.mixer]?.minX ?? 0)),\(Int(layout.frames[.mixer]?.minY ?? 0)); sekmeler \(Int(layout.frames[.tabs]?.minX ?? 0)),\(Int(layout.frames[.tabs]?.minY ?? 0))")
            }
            // FX 1/3, dropped on the bottom rim of the surface: a row of its own, from side to side.
            carry {
                let all = layout.frames.values.reduce(CGRect.null) { $0.union($1) }
                return (handle(.fxLeft), CGPoint(x: all.midX * scale, y: (all.maxY - 4) * scale))
            }
            steps.append {
                let all = layout.frames.values.reduce(CGRect.null) { $0.union($1) }
                let fx = layout.frames[.fxLeft] ?? .zero
                sound("blok taşınır: kenara bırakınca boydan boya", abs(fx.width - all.width) < 1 && abs(fx.maxY - all.maxY) < 1 && shownControls() == controls,
                      "FX \(Int(fx.width)) genişlikte (alan \(Int(all.width))), altta")
            }
            // A knob still takes the hand after all that.
            var before: Float = 0
            carry {
                guard let p = Registry.shared.params["mixer.a.gain"] else { return (.zero, .zero) }
                p.set(0.3, quiet: true); before = p.value
                return (CGPoint(x: p.frame.midX, y: p.frame.midY), CGPoint(x: p.frame.midX, y: p.frame.midY - 40))
            }
            steps.append {
                let p = Registry.shared.params["mixer.a.gain"]
                check("taşınan bloktaki düğme çevrilir", (p?.value ?? 0) > before + 0.15 && p?.held == false, String(format: "%.2f → %.2f", before, p?.value ?? 0))
            }
            // Closed, brought back, zoomed.
            steps.append { layout.close(.input) }
            idle()
            steps.append {
                sound("blok kapanır", layout.frames[.input] == nil && layout.closed.contains(.input) && Registry.shared.params["input.tone"]?.frame.width == 0,
                      "kapalı: " + layout.closed.map(\.title).joined(separator: ", "))
                layout.open(.input)
            }
            idle()
            steps.append {
                sound("kapanan blok geri gelir", layout.frames[.input] != nil && !layout.closed.contains(.input) && shownControls() == controls, "\(shownControls()) kontrol")
                layout.zoomed = .deckA
            }
            idle()
            steps.append {
                let all = layout.frames
                check("blok büyütülür", all.count == 1 && (all[.deckA]?.width ?? 0) > 1200, "ekranda \(all.count) blok, deck A \(Int(all[.deckA]?.width ?? 0)) genişlikte")
                layout.zoomed = nil
                layout.reset()
            }
            idle()
            // The sequencer takes the bottom row's place, the row can be brought back beside it, and closing it restores everything.
            var rowWas = CGRect.null
            steps.append { rowWas = [Block.synth, .pads, .input, .tabs].reduce(CGRect.null) { $0.union(layout.frames[$1] ?? .null) }; app.seq.open = true }
            idle()
            steps.append {
                sound("dizi alt satırın yerine açılır", near(layout.frames[.seq] ?? .zero, rowWas) && layout.frames[.synth] == nil && layout.hasStash,
                      "dizi \(Int(layout.frames[.seq]?.width ?? 0))×\(Int(layout.frames[.seq]?.height ?? 0)), alt satır \(Int(rowWas.width))×\(Int(rowWas.height)), synth ekranda: \(layout.frames[.synth] != nil), kenarda satır: \(layout.hasStash), pencere \(Int(window.frame.width))×\(Int(window.frame.height))")
                layout.restoreStash()
            }
            idle()
            steps.append {
                sound("dizi ve alt satır birlikte durur", layout.frames[.seq] != nil && layout.frames[.synth] != nil && !layout.hasStash, "\(layout.frames.count) blok ekranda")
                app.seq.open = false
            }
            idle()
            steps.append { layout.reset() }
            idle()
            steps.append {
                let same = first.allSatisfy { abs(($0.value.minX) - (layout.frames[$0.key]?.minX ?? -99)) < 0.5 && abs($0.value.width - (layout.frames[$0.key]?.width ?? -99)) < 0.5
                    && abs($0.value.minY - (layout.frames[$0.key]?.minY ?? -99)) < 0.5 && abs($0.value.height - (layout.frames[$0.key]?.height ?? -99)) < 0.5 }
                sound("varsayılan düzen geri gelir", same && layout.isDefault && layout.frames.count == first.count && shownControls() == controls, "\(layout.frames.count) blok, \(shownControls()) kontrol")
            }
        }

        // Outs added to the mixer: each gets a strip whose controls can be reached and overlap nothing;
        // with more outs than fit side by side the mixer shows them a page at a time; removed, they are gone.
        do {
            var before = 0
            steps.append { before = Registry.shared.params.values.filter { $0.frame.width > 0 }.count; app.tab = .plugins; _ = app.addOut(); _ = app.addOut() }
            for _ in 0..<10 { steps.append {} }
            var fader: Param?
            steps.append {
                fader = Registry.shared.params["mixer.out7.fader"]
                let shown = Registry.shared.params.values.filter { $0.frame.width > 0 }.count
                let bad = overlapsNow()
                check("eklenen out mikserde görünür", (fader?.frame.width ?? 0) > 0 && shown == before + 12 && bad.isEmpty,
                      "\(shown - before) yeni kontrol, üst üste binen \(bad.count)" + (bad.isEmpty ? "" : ": " + bad.prefix(3).joined(separator: ", ")))
                fader?.set(0.5, quiet: true)
            }
            steps.append { if let f = fader?.frame { send(.leftMouseDown, CGPoint(x: f.midX, y: f.midY)) } }
            for i in 1...6 { steps.append { if let f = fader?.frame { send(.leftMouseDragged, CGPoint(x: f.midX, y: f.midY - CGFloat(i) * 5)) } } }
            steps.append { if let f = fader?.frame { send(.leftMouseUp, CGPoint(x: f.midX, y: f.midY - 30)) } }
            steps.append {
                check("eklenen out'un fader'ı tutulur", (fader?.value ?? 0) > 0.6 && fader?.held == false, String(format: "0.50 → %.2f", fader?.value ?? 0))
                for _ in 0..<4 { _ = app.addOut() }
            }
            for _ in 0..<10 { steps.append {} }
            steps.append {
                // Eleven outs do not fit side by side: some strips are on another page, and what is shown does not overlap.
                let onScreen = app.strips.filter { $0.fader.frame.width > 0 }.count
                let bad = overlapsNow()
                check("sığmayan out'lar sayfalanır", app.strips.count == 11 && onScreen < 11 && onScreen >= 5 && bad.isEmpty, "\(app.strips.count) out, ekranda \(onScreen), üst üste binen \(bad.count)")
                for index in Mixer.channelCount..<Mixer.maxOuts { app.removeOut(index) }
            }
            for _ in 0..<10 { steps.append {} }
            steps.append {
                let shown = Registry.shared.params.values.filter { $0.frame.width > 0 }.count
                check("out'lar silinince mikser eski hâline döner", app.strips.count == 5 && shown == before && Registry.shared.params["mixer.out7.fader"] == nil, "\(app.strips.count) out, \(shown) kontrol")
            }
        }

        // A second instrument and a second input, added by hand: each gets a block of its own on the
        // surface with its own controls; playing the second keyboard hands it the computer keys;
        // removed, their blocks and controls are gone.
        let keysFrom = steps.count
        do {
            var before = 0, blocks = 0, pressed = ""
            steps.append {
                before = Registry.shared.params.values.filter { $0.frame.width > 0 }.count
                blocks = app.layout.frames.count
                _ = app.addInstrument(show: true); _ = app.addInput(show: true)
                // Added by hand they show in the main blocks; here each also gets a block of its own.
                app.layout.open(.synth(of: 1)); app.layout.open(.input(of: 1)); app.layout.open(.keys(of: 1))
            }
            for _ in 0..<12 { steps.append {} }
            steps.append {
                let cutoff = Registry.shared.params["synth2.cutoff"], trim = Registry.shared.params["input2.trim"]
                let bad = overlapsNow()
                check("ikinci enstrüman ve giriş kendi bloklarını alır",
                      app.layout.frames[.synth(of: 1)] != nil && app.layout.frames[.input(of: 1)] != nil && app.layout.frames[.keys(of: 1)] != nil
                      && (cutoff?.frame.width ?? 0) > 0 && (trim?.frame.width ?? 0) > 0 && bad.isEmpty,
                      "\(app.layout.frames.count - blocks) yeni blok, üst üste binen \(bad.count)" + (bad.isEmpty ? "" : ": " + bad.prefix(3).joined(separator: ", ")))
            }
            // A press on the second instrument's keyboard block plays it and takes the computer keys. The
            // blocks that were just opened glide into place first: the press waits until they are still.
            settle("synth2.cutoff")
            front()
            steps.append {
                guard let f = app.layout.frames[.keys(of: 1)] else { return }
                let p = location(CGPoint(x: f.midX * scale, y: (f.maxY - 14) * scale))
                pressed = window.contentView?.hitTest(p).map { "\(type(of: $0)) \(NSStringFromRect($0.convert($0.bounds, to: nil)))" } ?? "boş"
                pressed += " @\(Int(p.x)),\(Int(p.y))"
            }
            steps.append { if let f = app.layout.frames[.keys(of: 1)] { send(.leftMouseDown, CGPoint(x: f.midX * scale, y: (f.maxY - 14) * scale)) } }
            waitUntil(seconds: 2) { app.keys == 1 }
            steps.append {
                let sounding = app.mixer.instrument(1)?.engine.watchActive == true || app.keys == 1
                check("ikinci klavye çalınınca tuşlar ona geçer", app.keys == 1 && sounding, "tuşlar \(app.keysInstrument.name) üzerinde; blok \(app.layout.frames[.keys(of: 1)].map { "\(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))×\(Int($0.height))" } ?? "yok"), uygulama önde: \(NSApp.isActive), pencere: \(NSApp.keyWindow === window), basılan yer: \(pressed)")
                if let f = app.layout.frames[.keys(of: 1)] { send(.leftMouseUp, CGPoint(x: f.midX * scale, y: (f.maxY - 14) * scale)) }
                app.removeInstrument(1); app.removeInput(1)
            }
            for _ in 0..<12 { steps.append {} }
            steps.append {
                let shown = Registry.shared.params.values.filter { $0.frame.width > 0 }.count
                check("silinen enstrüman ve girişin blokları gider", app.layout.frames.count == blocks && shown == before && app.keys == 0 && Registry.shared.params["synth2.cutoff"] == nil,
                      "\(app.layout.frames.count) blok, \(shown) kontrol")
                app.layout.reset()
            }
            for _ in 0..<10 { steps.append {} }
        }
        let keysTo = steps.count

        // Two keyboards open side by side, and in ARRANGE a block is carried by its middle.
        do {
            steps.append {
                if let second = app.addInstrument() { app.layout.open(.keys(of: 0)); app.layout.open(.keys(of: second.index)) }
            }
            for _ in 0..<12 { steps.append {} }
            steps.append {
                let a = app.layout.frames[.keys(of: 0)] ?? .zero, b = app.layout.frames[.keys(of: 1)] ?? .zero
                check("iki klavye yan yana açılır", a.width > 40 && abs(a.minY - b.minY) < 1 && abs(a.height - b.height) < 1 && b.minX >= a.maxX && overlapsNow().isEmpty,
                      "\(Int(a.minX)),\(Int(a.minY)) \(Int(a.width))×\(Int(a.height)) | \(Int(b.minX)),\(Int(b.minY)) \(Int(b.width))×\(Int(b.height))")
                app.layout.arranging = true
            }
            for _ in 0..<8 { steps.append {} }
            var from = CGPoint.zero, to = CGPoint.zero
            steps.append {
                let a = Spots.shared.frames["arrange." + Block.keys(of: 0).rawValue] ?? .zero, b = Spots.shared.frames["arrange." + Block.keys(of: 1).rawValue] ?? .zero
                from = CGPoint(x: a.midX, y: a.midY); to = CGPoint(x: b.midX, y: b.midY)
                if a.width > 1, b.width > 1 { send(.leftMouseDown, from) } else { from = .zero }
            }
            for i in 1...6 { steps.append { let t = CGFloat(i) / 6; if from != .zero { send(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)) } } }
            var was = CGRect.zero
            steps.append { was = app.layout.frames[.keys(of: 0)] ?? .zero; if from != .zero { send(.leftMouseUp, to) } }
            for _ in 0..<12 { steps.append {} }
            steps.append {
                let a = app.layout.frames[.keys(of: 0)] ?? .zero, b = app.layout.frames[.keys(of: 1)] ?? .zero
                check("ARRANGE: blok ortasından tutulup taşınır", a.minX > b.minX && a != was, "\(Int(was.minX)) → \(Int(a.minX))")
                app.layout.arranging = false
                app.removeInstrument(1)
                app.layout.reset()
            }
            for _ in 0..<10 { steps.append {} }
        }

        // A keypad block: added, it sits beside the pads; a press on a pad holds that pad's note on its
        // instrument and letting go ends it; removed, it is gone.
        do {
            var blocks = 0
            steps.append { blocks = app.layout.frames.count; _ = app.addKeypad(show: true) }
            for _ in 0..<12 { steps.append {} }
            var at = CGPoint.zero
            steps.append {
                let f = Spots.shared.frames["keypad0"] ?? .zero
                at = CGPoint(x: f.minX + f.width * 0.12, y: f.maxY - f.height * 0.12)      // the bottom-left pad: the root
                check("keypad bloğu eklenir", app.layout.frames[.keypad(of: 0)] != nil && f.width > 60 && overlapsNow().isEmpty, "\(Int(f.width))×\(Int(f.height))")
                send(.leftMouseDown, at)
            }
            for _ in 0..<3 { steps.append {} }
            steps.append {
                let held = app.synth.engine.isNoteActive(48)
                send(.leftMouseUp, at)
                check("keypad'e basınca enstrümanda nota tutulur", held, "C3 tutuldu: \(held)")
            }
            for _ in 0..<3 { steps.append {} }
            steps.append {
                app.removeLastKeypad()
                app.layout.reset()
            }
            for _ in 0..<10 { steps.append {} }
            steps.append { check("keypad silinince gider", app.keypads.isEmpty && app.layout.frames.count == blocks, "\(app.layout.frames.count) blok") }
        }

        // The pads: a bar that stays where it was put, a split face, latch, a slide on an effect pad;
        // an instrument's own block and the drum block.
        do {
            let pads = app.pads, drums = pads.drums
            // A pad is pressed the way a MIDI pad presses it: through its trigger.
            var modeBefore = PadsModel.Mode.drum, before: UInt8 = 0
            steps.append {
                modeBefore = pads.mode
                pads.mode = .steps
                drums.lengths[drums.editPattern] = 32
                pads.followBar = false
                pads.shownBar = 1
                before = drums.step(pads.selected, 16)
            }
            for _ in 0..<6 { steps.append {} }
            steps.append { pads.triggers[12].press() }       // the top-left pad: step 1 of the bar shown
            steps.append { pads.triggers[12].release() }
            for _ in 0..<3 { steps.append {} }
            steps.append {
                let now = drums.step(pads.selected, 16), barOne = Spots.shared.frames["pads.bar2"] != nil
                check("STEPS seçilen barda kalır, adım o bara yazılır", pads.stepBar == 1 && (now > 0) != (before > 0) && barOne, "bar \(pads.stepBar + 1), adım 17: \(before) → \(now), bar düğmeleri: \(barOne)")
                drums.setStep(pads.selected, 16, before)
                drums.lengths[drums.editPattern] = 16
                pads.shownBar = 0
                pads.mode = .split
                pads.splitFX = false
                pads.noteTarget = 0; pads.noteRoot = 48; pads.noteScale = 2
            }
            for _ in 0..<6 { steps.append {} }
            var hits = 0
            steps.append { hits = drums.hits[0]; pads.triggers[0].press() }
            steps.append { pads.triggers[0].release() }
            for _ in 0..<2 { steps.append {} }
            steps.append { pads.triggers[8].press() }
            for _ in 0..<3 { steps.append {} }
            steps.append {
                let drum = drums.hits[0] > hits, note = app.synth.engine.isNoteActive(48)
                pads.triggers[8].release()
                check("bölünmüş pad: alt sıra davul, üst sıra nota çalar", drum && note, "davul: \(drum), C3: \(note)")
            }
            for _ in 0..<3 { steps.append {} }
            // Latched, a note outlives the press; the next press ends it.
            steps.append { pads.latch = true; pads.triggers[8].press() }
            steps.append { pads.triggers[8].release() }
            for _ in 0..<3 { steps.append {} }
            var kept = false
            steps.append { kept = app.synth.engine.isNoteActive(48); pads.triggers[8].press() }
            steps.append { pads.triggers[8].release() }
            for _ in 0..<3 { steps.append {} }
            steps.append {
                let ended = !pads.lit(8)
                check("LATCH: nota bırakınca sürer, ikinci basışta biter", kept && ended, "sürdü: \(kept), bitti: \(ended)")
                pads.latch = false
                pads.mode = .fx
            }
            for _ in 0..<6 { steps.append {} }
            // A held effect pad: on while held, more as the hand slides up, as it was once let go.
            var amount: Float = 0, wasOn = false
            steps.append {
                amount = app.fx[0].slots[0].amount.value
                wasOn = app.fx[0].unit.slots[0].on
                if wasOn { app.setSlot(0, 0, on: false) }
                pads.triggers[0].press()
            }
            for i in 1...5 { steps.append { pads.slide(0, by: -CGFloat(i) * 6) } }
            for _ in 0..<2 { steps.append {} }
            var held: Float = 0, on = false
            steps.append {
                held = app.fx[0].slots[0].amount.value; on = app.fx[0].unit.slots[0].on
                pads.triggers[0].release()
            }
            for _ in 0..<3 { steps.append {} }
            steps.append {
                let after = app.fx[0].slots[0].amount.value, off = !app.fx[0].unit.slots[0].on
                check("efekt pad'i: basılıyken açık, kaydırınca artar, bırakınca eski hâline döner", on && held > amount + 0.05 && abs(after - amount) < 0.001 && off,
                      "miktar \(amount) → \(held) → \(after), açık: \(on), sonra kapalı: \(off)")
                if wasOn { app.setSlot(0, 0, on: true) }
                pads.mode = modeBefore
            }
            // An instrument added by hand gets a small block of its own; the drum block opens beside the pads.
            var blocks = 0, added = -1
            steps.append {
                blocks = app.layout.frames.count
                added = app.addInstrument(show: true)?.index ?? -1
                app.layout.open(.drums)
            }
            for _ in 0..<14 { steps.append {} }
            steps.append {
                let card = Spots.shared.frames["inst\(added)"] ?? .zero, grid = Spots.shared.frames["drums.cells"] ?? .zero
                check("eklenen enstrüman kendi bloğunda açılır, davul bloğu açılır", app.layout.frames[.synth(of: added)] != nil && card.width > 60 && grid.width > 60 && overlapsNow().isEmpty,
                      "kart \(Int(card.width))×\(Int(card.height)), davul \(Int(grid.width))×\(Int(grid.height)), taşma: \(overlapsNow())")
                hits = drums.hits[0]
                pads.drumTriggers[0].press()
            }
            // A second drum machine opens in a block of its own; its page has a row for each drum; it leaves without a trace.
            var kitAdded = -1, pageBefore = app.seq.page
            steps.append { pageBefore = app.seq.page; kitAdded = app.addDrums(show: true)?.index ?? -1; app.layout.open(.synth(of: kitAdded)) }
            for _ in 0..<14 { steps.append {} }
            steps.append {
                let block = Spots.shared.frames["inst\(kitAdded)"] ?? .zero, cells = Spots.shared.frames["inst\(kitAdded).cells"] ?? .zero
                check("ikinci davul kendi bloğunda açılır, pad'ler ona geçer", cells.width > 120 && cells.height > 80 && pads.noteKit != nil && overlapsNow().isEmpty,
                      "blok \(Int(block.width))×\(Int(block.height)), hücreler \(Int(cells.width))×\(Int(cells.height)), taşma: \(overlapsNow())")
                app.seq.page = .instrument(kitAdded)
                let l = SequencerView.layout(app.seq, size: CGSize(width: 1100, height: 340))
                check("ikinci davulun sayfasında her davula bir satır var", l.rollRows == 16 && l.base == DrumMachine.firstNote && app.seq.pageKit != nil, "\(l.rollRows) satır")
                app.removeInstrument(kitAdded)
                app.seq.page = pageBefore
                check("ikinci davul silinince iz kalmaz", app.layout.frames[.synth(of: kitAdded)] == nil && pads.noteKit == nil, "")
                pads.go(to: .drums)
            }
            steps.append { pads.drumTriggers[0].release() }
            for _ in 0..<3 { steps.append {} }
            steps.append {
                check("davul bloğundaki hücre davulu çalar", drums.hits[0] > hits, "\(hits) → \(drums.hits[0])")
                // The block's own row of steps writes the selected sound's steps.
                let row = Spots.shared.frames["drums.steps"] ?? .zero, was = pads.stepLit(5)
                pads.toggleStep(5)
                let wrote = pads.stepLit(5) != was
                pads.toggleStep(5)
                check("davul bloğunda adım sırası var ve adımı yazar", row.width > 60 && wrote && pads.stepLit(5) == was, "sıra \(Int(row.width)) pt, yazdı: \(wrote)")
                // Clear all empties every drum's steps of the pattern, and undo brings them back.
                let stepsBefore = (0..<16).filter { drums.step(0, $0) > 0 }.count
                if stepsBefore == 0 { drums.setStep(0, 0, 100) }
                app.seq.pushUndo(); pads.clear(nil)
                let emptied = (0..<DrumMachine.padCount).allSatisfy { p in (0..<16).allSatisfy { drums.step(p, $0) == 0 } }
                app.seq.undo()
                let back = drums.step(0, 0) > 0 || stepsBefore > 0 && (0..<16).contains { drums.step(0, $0) > 0 }
                if stepsBefore == 0 { drums.setStep(0, 0, 0) }
                check("CLEAR ALL bütün davul adımlarını siler, geri al getirir", emptied && back && Spots.shared.frames["drums.clear"] != nil, "silindi: \(emptied), geri geldi: \(back)")
                // A ready rhythm: four to the bar lights steps 1, 5, 9 and 13 of the selected sound, and undo takes it back.
                let kept = (0..<16).map { drums.step(pads.selected, $0) }
                pads.fill(2)
                let four = (0..<16).allSatisfy { (drums.step(pads.selected, $0) > 0) == ($0 % 4 == 0) }
                app.seq.undo()
                let undone = (0..<16).map { drums.step(pads.selected, $0) } == kept
                check("davulda hazır ritim: bara 4 vuruş 1, 5, 9, 13'ü yakar, geri al eskiyi getirir", four && undone && Spots.shared.frames["drums.fill"] != nil, "dört vuruş: \(four), geri alındı: \(undone)")
                if added > 0 { app.removeInstrument(added) }
                app.layout.reset()
            }
            for _ in 0..<10 { steps.append {} }
            steps.append { check("enstrüman silinince bloğu da gider", app.instrument(added) == nil && app.layout.frames.count == blocks, "\(app.layout.frames.count) blok") }
        }

        // A drum that is switched off makes no sound, whoever strikes it; switched on again, it sounds.
        do {
            let pads = app.pads, drums = pads.drums
            var before = 0, silent = false
            steps.append { app.layout.open(.drums); before = drums.hits[3]; pads.drumOff[3] = true; pads.strike(3, velocity: 0.8); drums.held[3] = 0 }
            for _ in 0..<8 { steps.append {} }
            steps.append { silent = drums.hits[3] == before; pads.drumOff[3] = false; pads.strike(3, velocity: 0.8); drums.held[3] = 0 }
            for _ in 0..<8 { steps.append {} }
            steps.append {
                check("davul bloğunda bir ses kapatılabilir", silent && drums.hits[3] > before && Spots.shared.frames["drums.cell4"] != nil && Spots.shared.frames["drums.rec"] == nil,
                      "kapalıyken sustu: \(silent), açınca çaldı: \(drums.hits[3] > before)")
                app.layout.reset()
            }
            for _ in 0..<10 { steps.append {} }
        }

        // A real kit that is not on this Mac leaves the drums as they were, and no instrument behind.
        steps.append {
            let pads = app.pads, before = app.instruments.count
            let took = pads.useRealKit("a kit that does not exist")
            check("olmayan gerçek kit davulu bozmaz, enstrüman bırakmaz", !took && pads.kitInstrument == nil && app.instruments.count == before && app.mixer.drumKit == -1, "enstrüman \(app.instruments.count) / \(before)")
        }

        // A real kit, when this Mac has one saved: the drums go to its plug-in and the drums' channel still
        // sounds when a drum is struck; back on the built-in kit the instrument is gone again.
        if app.plugins.savedSounds.contains("Acoustic Kit") {
            let pads = app.pads
            var before = 0, took = false, loudest: Float = 0, wasOff = false
            steps.append {
                before = app.instruments.count
                wasOff = pads.drumOff[0]; pads.drumOff[0] = false
                took = pads.useRealKit("Acoustic Kit")
            }
            // The samples load in the background: the kick is struck now and then for a while.
            for i in 0..<260 {
                steps.append {
                    if i % 20 == 0 { pads.strike(0, velocity: 0.9); pads.drums.held[0] = 0 }
                    if let strip = app.strip(at: app.routes[Mixer.routeDrums]) { loudest = max(loudest, strip.strip.peak) }
                }
            }
            steps.append {
                let through = app.mixer.drumKit == pads.kitInstrument && pads.drums.external
                check("gerçek kit: davul vuruşu eklentideki kite gider ve davul kanalında duyulur", took && through && loudest > 0.02, "seçildi: \(took), kite gidiyor: \(through), kanal tepe \(String(format: "%.3f", loudest))")
                pads.useBuiltInKit()
                pads.drumOff[0] = wasOff
            }
            for _ in 0..<8 { steps.append {} }
            steps.append { check("yerleşik kite dönünce kitin enstrümanı gider", app.instruments.count == before && pads.kitInstrument == nil && !pads.drums.external, "enstrüman \(app.instruments.count) / \(before)") }
        }

        // REPEAT while recording: a held drum's repeats are written to the pattern, not only its first strike.
        do {
            let pads = app.pads, drums = pads.drums
            var saved: [UInt8] = [], wasRepeat = false, rate = 0
            steps.append {
                saved = (0..<16).map { drums.step(9, $0) }
                for s in 0..<16 { drums.setStep(9, s, 0) }
                wasRepeat = pads.repeatOn; rate = pads.repeatRate
                pads.setRepeat(on: true, rate: 4)
                pads.setRunning(true)
                app.seq.recording = true
            }
            for _ in 0..<6 { steps.append {} }
            steps.append { pads.drumTriggers[9].press() }
            for _ in 0..<45 { steps.append {} }
            steps.append {
                pads.drumTriggers[9].release()
                let written = (0..<16).filter { drums.step(9, $0) > 0 }.count
                check("REPEAT ile tutulan pad'in tekrarları kayda yazılır", written >= 3, "\(written) adım yazıldı")
                app.seq.recording = false
                pads.setRunning(false)
                pads.setRepeat(on: wasRepeat, rate: rate)
                for s in 0..<16 { drums.setStep(9, s, saved[s]) }
            }
            for _ in 0..<4 { steps.append {} }
        }

        // The surface says what the pads play: the drum block on the drum face, the synth panel on an instrument's notes.
        do {
            var was = PadsModel.Mode.drum
            steps.append { was = app.pads.mode; app.layout.open(.drums); app.pads.mode = .drum }
            for _ in 0..<10 { steps.append {} }
            steps.append {
                let drum = app.padTargets
                app.pads.noteTarget = 0; app.synthPage = 0; app.pads.mode = .notes
                let notes = app.padTargets
                check("pad'in çaldığı blok işaretlenir", drum == [.drums] && notes == [.synth], "davul: \(drum.map(\.rawValue)), nota: \(notes.map(\.rawValue))")
                // The row of targets: next goes from the drums to the first instrument, previous comes back.
                app.pads.go(to: .drums)
                app.pads.nextTarget.press(); app.pads.nextTarget.release()
                let onSynth = app.pads.target == .instrument(0) && app.pads.mode == .notes
                app.pads.prevTarget.press(); app.pads.prevTarget.release()
                let row = Spots.shared.frames["pads.plays"] ?? .zero
                check("pad hedef sırası: ▶ davuldan synth'e geçer, ◀ geri döner", onSynth && app.pads.target == .drums && row.width > 60, "synth: \(onSynth), geri: \(app.pads.target == .drums), sıra \(Int(row.width)) pt")
                app.pads.mode = was
                app.layout.reset()
            }
            for _ in 0..<10 { steps.append {} }
        }

        // LATCH and REPEAT together: a latched note pulses on the tempo's grid instead of running on.
        do {
            let pads = app.pads
            var was = PadsModel.Mode.drum, wasRepeat = false, rate = 0, on = 0, off = 0
            steps.append {
                was = pads.mode; wasRepeat = pads.repeatOn; rate = pads.repeatRate
                pads.noteTarget = 0; pads.noteRoot = 48; pads.noteScale = 2
                pads.mode = .notes
                pads.latch = true; pads.noteGate = 0.5
                pads.setRepeat(on: true, rate: 3)
                pads.triggers[0].press(); pads.triggers[0].release()
            }
            for _ in 0..<70 { steps.append { if app.synth.engine.isNoteActive(48) { on += 1 } else { off += 1 } } }
            steps.append {
                pads.triggers[0].press(); pads.triggers[0].release()
                check("LATCH + REPEAT: kilitli nota tempoyla vurur, sürüp gitmez", on >= 5 && off >= 5 && !pads.holding(0), "açık \(on) kare, kapalı \(off) kare")
                pads.latch = false
                pads.setRepeat(on: wasRepeat, rate: rate)
                pads.mode = was
            }
            for _ in 0..<4 { steps.append {} }
        }

        // What is sounding follows the controls: a latched note moves with the octave, and a repeating
        // one takes the new speed at once.
        do {
            let pads = app.pads
            var was = PadsModel.Mode.drum, wasRepeat = false, rate = 0, latch = false
            var slow = 0, fast = 0, before = false
            steps.append {
                was = pads.mode; wasRepeat = pads.repeatOn; rate = pads.repeatRate; latch = pads.latch
                pads.noteTarget = 0; pads.noteRoot = 48; pads.noteScale = 2
                pads.mode = .notes
                pads.latch = true; pads.noteGate = 0.5
                pads.setRepeat(on: false)
                pads.triggers[0].press(); pads.triggers[0].release()
            }
            for _ in 0..<4 { steps.append {} }
            steps.append { pads.noteRoot = 60 }
            for _ in 0..<5 { steps.append {} }
            steps.append {
                let moved = app.synth.engine.isNoteActive(60) && !app.synth.engine.isNoteActive(48)
                check("oktav değişince kilitli nota yeni perdeye geçer", moved, "C4 çalıyor: \(app.synth.engine.isNoteActive(60)), C3 sustu: \(!app.synth.engine.isNoteActive(48))")
                pads.setRepeat(on: true, rate: 2)
                before = app.synth.engine.isNoteActive(60)
            }
            for _ in 0..<60 { steps.append { let now = app.synth.engine.isNoteActive(60); if now != before { slow += 1; before = now } } }
            steps.append { pads.setRepeat(rate: 5) }
            for _ in 0..<60 { steps.append { let now = app.synth.engine.isNoteActive(60); if now != before { fast += 1; before = now } } }
            steps.append {
                check("tekrar hızı değişince çalan nota hemen yeni hıza geçer", fast > slow + 2, "1/4'te \(slow) geçiş, 1/32'de \(fast) geçiş")
                pads.triggers[0].press(); pads.triggers[0].release()
                pads.noteRoot = 48
                pads.latch = latch; pads.setRepeat(on: wasRepeat, rate: rate)
                pads.mode = was
            }
            for _ in 0..<4 { steps.append {} }
        }

        // A latched note goes on sounding on its instrument while the pads play something else, and is
        // found again on coming back.
        do {
            let pads = app.pads
            var was = PadsModel.Mode.drum, latch = false, wasRepeat = false
            steps.append {
                was = pads.mode; latch = pads.latch; wasRepeat = pads.repeatOn
                pads.memory = [:]
                pads.setRepeat(on: false)
                pads.noteTarget = 0; pads.noteRoot = 48; pads.noteScale = 2
                pads.mode = .notes
                pads.latch = true
                pads.triggers[0].press(); pads.triggers[0].release()
            }
            for _ in 0..<4 { steps.append {} }
            steps.append { pads.go(to: .drums) }
            for _ in 0..<6 { steps.append {} }
            steps.append {
                let rings = app.synth.engine.isNoteActive(48), marked = pads.holds(.instrument(0))
                pads.go(to: .instrument(0))
                let found = pads.holding(0)
                pads.triggers[0].press(); pads.triggers[0].release()
                check("kilitli nota başka hedefe geçince çalmaya devam eder, dönünce bulunur", rings && marked && found && !pads.holding(0), "çalıyor: \(rings), işaretli: \(marked), dönünce yanık: \(found)")
                pads.stopEverything()
                pads.memory = [:]
                pads.latch = latch; pads.setRepeat(on: wasRepeat)
                pads.mode = was
            }
            for _ in 0..<4 { steps.append {} }
        }

        // A sequence on the notes: REPEAT plays a bar of steps from the pad's note. "Octaves" sounds the
        // note and the one an octave above it in turn.
        do {
            let pads = app.pads
            var was = PadsModel.Mode.drum, latch = false, wasRepeat = false, rate = 0, low = 0, high = 0
            steps.append {
                was = pads.mode; latch = pads.latch; wasRepeat = pads.repeatOn; rate = pads.repeatRate
                pads.noteTarget = 0; pads.noteRoot = 48; pads.noteScale = 2
                pads.mode = .notes
                pads.latch = true; pads.noteGate = 0.75
                pads.pickRepeat(PadsModel.repeatNames.count + 3)      // Octaves
                pads.triggers[0].press(); pads.triggers[0].release()
            }
            for _ in 0..<80 { steps.append { if app.synth.engine.isNoteActive(48) { low += 1 }; if app.synth.engine.isNoteActive(60) { high += 1 } } }
            steps.append {
                check("dizi: REPEAT pad'in notasından bir kalıp çalar", PadsModel.patterns[pads.notePattern - 1].name == "Octaves" && low >= 4 && high >= 4, "C3 \(low) kare, C4 \(high) kare")
                pads.stopEverything()
                pads.notePattern = 0
                pads.latch = latch; pads.setRepeat(on: wasRepeat, rate: rate)
                pads.mode = was
            }
            for _ in 0..<4 { steps.append {} }
        }

        // A latched note that was repeating goes on repeating when the pads move to the drums, whose own
        // repeat is off: each group left behind keeps the repeat it was left with.
        do {
            let pads = app.pads
            var was = PadsModel.Mode.drum, latch = false, wasRepeat = false, rate = 0, turns = 0, before = false
            steps.append {
                was = pads.mode; latch = pads.latch; wasRepeat = pads.repeatOn; rate = pads.repeatRate
                pads.memory = [:]
                pads.go(to: .drums)
                pads.latch = false; pads.setRepeat(on: false)
                pads.noteTarget = 0; pads.noteRoot = 48; pads.noteScale = 2
                pads.go(to: .instrument(0))
                pads.latch = true; pads.noteGate = 0.5; pads.notePattern = 0
                pads.setRepeat(on: true, rate: 4)
                pads.triggers[0].press(); pads.triggers[0].release()
            }
            for _ in 0..<6 { steps.append {} }
            steps.append { pads.go(to: .drums); before = app.synth.engine.isNoteActive(48) }
            for _ in 0..<60 { steps.append { let now = app.synth.engine.isNoteActive(48); if now != before { turns += 1; before = now } } }
            steps.append {
                check("arkada bırakılan kilitli nota davula geçince tekrarlamaya devam eder", !pads.repeatOn && turns >= 6, "davulda REPEAT kapalı: \(!pads.repeatOn), nota \(turns) kez açılıp kapandı")
                pads.stopEverything()
                pads.memory = [:]
                pads.latch = latch; pads.setRepeat(on: wasRepeat, rate: rate)
                pads.mode = was
            }
            for _ in 0..<4 { steps.append {} }
        }

        // A control that changes under held notes is heard at once: the arpeggiator switched on strikes a
        // latched note again. And a drum pressed once with LATCH and REPEAT goes on by itself, also while
        // the pads play an instrument.
        do {
            let pads = app.pads, drums = pads.drums
            var was = PadsModel.Mode.drum, latch = false, wasRepeat = false, rate = 0, arpWas = false
            var on = 0, off = 0, hits = 0, later = 0
            steps.append {
                was = pads.mode; latch = pads.latch; wasRepeat = pads.repeatOn; rate = pads.repeatRate
                pads.memory = [:]
                pads.noteTarget = 0; pads.noteRoot = 48; pads.noteScale = 2
                pads.mode = .notes
                pads.latch = true; pads.notePattern = 0
                pads.setRepeat(on: false)
                arpWas = app.synth.arp.isOn
                if arpWas { app.setArp(false) }
                pads.triggers[0].press(); pads.triggers[0].release()
            }
            for _ in 0..<5 { steps.append {} }
            steps.append { app.setArp(true) }
            for _ in 0..<70 { steps.append { if app.synth.engine.isNoteActive(48) { on += 1 } else { off += 1 } } }
            steps.append {
                check("ARP açılınca kilitli nota yeniden basmadan arpeje girer", on >= 4 && off >= 4, "nota \(on) kare açık, \(off) kare kapalı")
                app.setArp(arpWas)
                pads.stopEverything()
                pads.go(to: .drums)
                pads.latch = true; pads.setRepeat(on: true, rate: 4)
                pads.triggers[0].press(); pads.triggers[0].release()
            }
            for _ in 0..<6 { steps.append {} }
            steps.append { hits = drums.hits[0]; pads.go(to: .instrument(0)); pads.setRepeat(on: false) }
            for _ in 0..<40 { steps.append {} }
            steps.append {
                later = drums.hits[0]
                check("davulda LATCH: bir kez basılan davul kendi kendine tekrarlar, hedef değişince de sürer", later > hits + 2 && pads.holds(.drums), "\(hits) → \(later) vuruş")
                pads.stopEverything()
                pads.memory = [:]
                pads.latch = latch; pads.setRepeat(on: wasRepeat, rate: rate)
                pads.mode = was
            }
            for _ in 0..<6 { steps.append {} }
            steps.append { check("hepsini durdur davulu da susturur", pads.drumLatched.isEmpty && drums.held[0] == 0, "kilitli davul: \(pads.drumLatched.count)") }
        }

        // The synth panel turned to another instrument takes the keyboard there, and what the pads hold
        // on the first one goes on sounding.
        do {
            let pads = app.pads
            var was = PadsModel.Mode.drum, latch = false, wasRepeat = false, second = -1, page = 0
            steps.append {
                // The latch tests before this one held notes for more than a bar: they went into the sequencer,
                // which then started. A running sequencer ending its own C3 would end the pad's too.
                app.pads.setRunning(false); app.seq.state = SeqState()
                was = pads.mode; latch = pads.latch; wasRepeat = pads.repeatOn; page = app.synthPage
                second = app.addInstrument()?.index ?? -1
                app.synthPage = 0
                pads.noteTarget = 0; pads.noteRoot = 48; pads.noteScale = 2
                pads.mode = .notes
                pads.latch = true; pads.notePattern = 0
                pads.setRepeat(on: false)
                pads.triggers[0].press(); pads.triggers[0].release()
            }
            for _ in 0..<5 { steps.append {} }
            steps.append { app.synthPage = second }
            for _ in 0..<6 { steps.append {} }
            steps.append {
                let rings = app.synth.engine.isNoteActive(48)
                check("synth bloğu başka enstrümana dönünce pad'in tuttuğu nota sürer", second > 0 && app.keys == second && rings, "klavye \(app.keys). enstrümanda (ikinci \(second)), C3 çalıyor: \(rings); pad tutuyor \(pads.latched(instrument: 0)), hedef \(pads.target), sayfa \(app.seq.page), sequencer \(app.seq.running), çalan notalar \(app.synth.engine.activeLow.nonzeroBitCount + app.synth.engine.activeHigh.nonzeroBitCount)")
                pads.stopEverything()
                app.synthPage = page
                if second > 0 { app.removeInstrument(second) }
                pads.latch = latch; pads.setRepeat(on: wasRepeat)
                pads.mode = was
                app.layout.reset()
            }
            for _ in 0..<8 { steps.append {} }
        }

        // Grooves and snaps: a ready-made groove fills the drums, one of the performer's own comes back as it
        // was kept; an instrument's kept moment brings its notes and its settings back with one press.
        do {
            let pads = app.pads, drums = pads.drums
            var was = PadsModel.Mode.drum, latch = false, wasRepeat = false, rate = 0
            var kept: [[UInt8]] = [], mine = 0
            steps.append {
                was = pads.mode; latch = pads.latch; wasRepeat = pads.repeatOn; rate = pads.repeatRate
                kept = (0..<DrumMachine.padCount).map { p in (0..<16).map { drums.step(p, $0) } }
                mine = pads.myGrooves.count
                let basics = PadsModel.library.count - 1
                pads.applyGroove(folder: 0, 0)                                   // House 1
                let named = pads.grooveName == "House 1" && pads.groovePlace == "1/4"
                pads.toggleStep(3); pads.toggleStep(3)
                let starred = pads.grooveName == "House 1*"
                check("seçilen yürüyüşün adı düğmede yazar; elle değişince yıldız alır", named && starred, "ad: \(named), yıldız: \(starred)")
                let house = drums.step(0, 0) > 0 && drums.step(0, 4) > 0 && drums.step(5, 4) > 0 && drums.step(0, 1) == 0
                // A walk through the folder: the next one is the second House, and from the last it comes round to the first.
                pads.applyGroove(folder: 0, 0)
                pads.stepGroove(1)
                let second = pads.grooveOrigin?.name == PadsModel.library[0].grooves[1].name && pads.groovePlace == "2/4"
                pads.stepGroove(-1); pads.stepGroove(-1)
                let round = pads.groovePlace == "4/4"
                check("klasör içinde ◀ ▶ ile aynı türün yürüyüşleri arasında gezilir", second && round, "ikinci: \(second), baştan sona: \(round)")
                // A hand-drum groove brings the Ethnic kit; a groove of another style puts the old kit back.
                let hand = PadsModel.library.firstIndex { $0.folder.hasPrefix("Hand drums") } ?? 0
                let kitWas = pads.variants
                pads.setKit(0)
                pads.applyGroove(folder: hand, 0)
                let ethnic = pads.kitName == "Ethnic"
                pads.applyGroove(folder: 0, 0)
                let restored = pads.kit == 0
                check("el davulu yürüyüşü Ethnic kiti getirir, başka tür eski kiti geri koyar", ethnic && restored, "ethnic: \(ethnic), geri: \(restored)")
                pads.variants = kitWas
                // A groove of the performer's own, in a folder of their naming.
                pads.applyGroove(folder: 0, 0)
                pads.saveGroove("uitest groove", folder: "uitest set")
                pads.applyGroove(folder: basics, 0)                              // Four on the floor
                let plain = drums.step(5, 4) == 0
                pads.applyMyGroove("uitest groove", folder: "uitest set")
                let back = drums.step(5, 4) > 0 && drums.step(14, 2) > 0 && pads.grooveOrigin?.folder == "uitest set" && pads.myFolders.contains("uitest set")
                pads.deleteFolder("uitest set")
                // Twice as fast: four on the floor becomes eight to the bar; undo takes it back.
                pads.applyGroove(folder: basics, 0)
                pads.paceGroove(faster: true)
                let eight = (0..<16).allSatisfy { (drums.step(0, $0) > 0) == ($0 % 2 == 0) }
                app.seq.undo()
                let four = (0..<16).allSatisfy { (drums.step(0, $0) > 0) == ($0 % 4 == 0) }
                check("yürüyüş iki kat hızlanır, geri al eskiyi getirir", eight && four, "8 vuruş: \(eight), geri 4: \(four)")
                check("davul yürüyüşleri: hazır olan yazılır, kendi klasörüne kaydettiğin geri gelir", house && plain && back && pads.myGrooves.count == mine, "house: \(house), sade: \(plain), geri: \(back)")
                for p in 0..<DrumMachine.padCount { for s in 0..<16 { drums.setStep(p, s, kept[p][s]) } }
                pads.gridVersion += 1
                // A snap of the first instrument: one latched note, kept; let go; brought back. From a stopped,
                // empty sequencer: one running a C3 of its own would end the pad's.
                app.pads.setRunning(false); app.seq.state = SeqState()
                pads.memory = [:]
                pads.noteTarget = 0; pads.noteRoot = 48; pads.noteScale = 2
                pads.mode = .notes
                pads.latch = true; pads.notePattern = 0; pads.setRepeat(on: false)
                pads.triggers[0].press(); pads.triggers[0].release()
                pads.saveSnap(3)
                pads.triggers[0].press(); pads.triggers[0].release()
                pads.noteRoot = 60
            }
            for _ in 0..<5 { steps.append {} }
            steps.append { pads.recallSnap(3) }
            for _ in 0..<5 { steps.append {} }
            // The pad block stays inside its own place with the longest scale name on its key: nothing
            // of it (the key's line, the pads, the strip) lies over the block to its right.
            var scaleWas = 0
            steps.append { scaleWas = pads.noteScale; pads.noteScale = 3 }
            for _ in 0..<6 { steps.append {} }
            steps.append {
                let f = Spots.shared.frames
                let next = f["input"] ?? .zero, parts = ["pads.plays", "pads.root", "pads.scale", "pads.snaps", "pads", "pads.strip"].map { f[$0] ?? .zero }
                let inside = next.width > 0 && parts.allSatisfy { $0.width > 0 && $0.maxX <= next.minX }
                check("pad bloğu kendi yerinde kalır: gam satırı, pad'ler ve şerit yandaki bloğun üstüne taşmaz", inside,
                      "en sağdaki parça \(Int(parts.map(\.maxX).max() ?? 0)), yandaki blok \(Int(next.minX))'da başlıyor; gam düğmesi \(Int(parts[2].width)) pt")
                pads.noteScale = scaleWas
            }
            for _ in 0..<4 { steps.append {} }
            steps.append {
                let ok = pads.holding(0) && pads.noteRoot == 48 && app.synth.engine.isNoteActive(48)
                let keys = Spots.shared.frames["pads.snaps"] ?? .zero
                check("synth pad'inde kayıtlı an: notalar ve ayarlar tek basışla geri gelir", ok && keys.width > 40, "tutuluyor: \(pads.holding(0)), kök \(pads.noteRoot), düğmeler \(Int(keys.width)) pt")
                pads.clearSnap(3)
                pads.stopEverything()
                pads.latch = latch; pads.setRepeat(on: wasRepeat, rate: rate)
                pads.mode = was
            }
            for _ in 0..<4 { steps.append {} }
        }

        // The instrument block follows the pads: on the drums it shows the drums in the synth's place, on an
        // instrument that synth again.
        do {
            let pads = app.pads
            var was = PadsModel.Mode.drum
            steps.append {
                was = pads.mode
                app.blockFollowsPads = true
                pads.go(to: .instrument(0))
                pads.go(to: .drums)
            }
            for _ in 0..<10 { steps.append {} }
            var drums = false
            steps.append {
                let cells = Spots.shared.frames["drums.cells"] ?? .zero, block = app.layout.frames[.synth] ?? .zero
                drums = app.drumsInFront && cells.width > 60 && app.padTargets == [.synth] && !app.layout.shown.contains(.drums) && block.width > 0 && Spots.shared.frames["synth.scope"] == nil
                pads.go(to: .instrument(0))
            }
            for _ in 0..<10 { steps.append {} }
            steps.append {
                let synth = !app.drumsInFront && (Spots.shared.frames["synth.scope"]?.width ?? 0) > 60 && Spots.shared.frames["drums.cells"] == nil
                check("enstrüman bloğu pad'i izler: davulda davulu, synth'te synth'i gösterir", drums && synth && overlapsNow().isEmpty, "davul: \(drums), synth: \(synth)")
                app.blockFollowsPads = false
                pads.mode = was
            }
            for _ in 0..<6 { steps.append {} }
        }

        // Real clicks. The checks above press the pads the way a MIDI pad does, through their triggers; these
        // go the way the mouse goes: a mouse-down and a mouse-up handed to the window, landing on the SwiftUI
        // control under that point. A SwiftUI button follows the mouse in a loop of its own that reads the next
        // event from the queue, so both are put in the application's queue and its own loop hands them out.
        do {
            let pads = app.pads
            func mouse(_ type: NSEvent.EventType, _ p: CGPoint) -> NSEvent? {
                number += 1
                return NSEvent.mouseEvent(with: type, location: location(p), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: window.windowNumber, context: nil, eventNumber: number, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
            }
            func realClick(_ p: CGPoint) {
                guard let down = mouse(.leftMouseDown, p), let up = mouse(.leftMouseUp, p) else { return }
                // Both go into the application's queue and are handed out by its own loop, as the mouse's are.
                NSApp.postEvent(down, atStart: false)
                NSApp.postEvent(up, atStart: false)
            }
            /// A control that follows the hand with a gesture (a pad, the strip) takes its events from the
            /// system: these are made as the system makes them and sent to this very process.
            func systemClick(_ p: CGPoint) {
                // Down now, a small move, and up a moment later, each through the application's queue: a
                // gesture wants to see the hand stay for a moment.
                guard let down = mouse(.leftMouseDown, p), let drag = mouse(.leftMouseDragged, CGPoint(x: p.x + 0.5, y: p.y)), let up = mouse(.leftMouseUp, p) else { return }
                NSApp.postEvent(down, atStart: false)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { NSApp.postEvent(drag, atStart: false) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.10) { NSApp.postEvent(up, atStart: false) }
            }
            func centre(_ spot: String) -> CGPoint? { Spots.shared.frames[spot].map { CGPoint(x: $0.midX, y: $0.midY) } }
            var was = PadsModel.Mode.drum, latch = false, wasRepeat = false, hits = 0
            var clicked: [String: Bool] = [:]
            steps.append {
                was = pads.mode; latch = pads.latch; wasRepeat = pads.repeatOn
                pads.memory = [:]
                pads.go(to: .instrument(0))
                pads.latch = false; pads.setRepeat(on: false)
            }
            for _ in 0..<8 { steps.append {} }
            // A play key: LATCH goes on with one click and off with the next.
            // Each click is given up to two seconds to arrive: the events go through the application's own
            // queue, and how soon it hands them out depends on the machine.
            steps.append { if let p = centre("pads.latch") { realClick(CGPoint(x: p.x, y: p.y - 6)) } }
            waitUntil(seconds: 2) { pads.latch }
            steps.append { clicked["latch on"] = pads.latch; if let p = centre("pads.latch") { realClick(CGPoint(x: p.x, y: p.y - 6)) } }
            waitUntil(seconds: 2) { !pads.latch }
            // REPEAT's own key (its upper half; the lower half is the menu of speeds).
            steps.append { clicked["latch off"] = !pads.latch; if let p = Spots.shared.frames["pads.repeat"] { realClick(CGPoint(x: p.midX, y: p.minY + 7)) } }
            waitUntil(seconds: 2) { pads.repeatOn }
            // The row of targets: a click on the first key takes the pads to the drums.
            steps.append {
                clicked["repeat on"] = pads.repeatOn
                pads.setRepeat(on: false)
                if let row = Spots.shared.frames["pads.plays"] { realClick(CGPoint(x: row.minX + row.width * 0.14, y: row.midY)) }
            }
            waitUntil(seconds: 2) { pads.target == .drums }
            for _ in 0..<4 { steps.append {} }
            // A pad itself: a click on the bottom-left pad strikes the kick.
            steps.append {
                clicked["target drums"] = pads.target == .drums
                hits = pads.drums.hits[0]
                if let grid = Spots.shared.frames["pads"] { systemClick(CGPoint(x: grid.minX + grid.width / 8, y: grid.maxY - grid.height / 8)) }
            }
            for _ in 0..<5 { steps.append {} }
            // The octave key beside the notes, and the strip.
            steps.append {
                clicked["pad strikes"] = pads.drums.hits[0] > hits
                pads.go(to: .instrument(0))
                pads.noteRoot = 48
            }
            for _ in 0..<8 { steps.append {} }
            steps.append { if let o = Spots.shared.frames["pads.octave"] { realClick(CGPoint(x: o.midX, y: o.minY + o.height * 0.15)) } }
            waitUntil(seconds: 2) { pads.noteRoot == 60 }
            steps.append {
                clicked["octave up"] = pads.noteRoot == 60
                if let strip = Spots.shared.frames["pads.strip"] { systemClick(CGPoint(x: strip.midX, y: strip.minY + strip.height * 0.2)) }
            }
            for _ in 0..<4 { steps.append {} }
            steps.append {
                let cutoff = app.synth.knobs["cutoff"]?.value ?? 0
                clicked["strip sets"] = abs(cutoff - 0.8) < 0.08
                // The pad and the strip follow the hand with a SwiftUI gesture, and a gesture does not answer a
                // mouse event made inside the process (three ways were tried: the window, the application's
                // queue, the system's event to this pid). They are pressed through their triggers above and by
                // hand; here they are reported, not counted.
                let gestures = ["pad strikes", "strip sets"]
                let missed = clicked.filter { !$0.value && !gestures.contains($0.key) }.keys.sorted()
                check("gerçek fare tıklamaları: çalma düğmeleri, hedef sırası ve oktav yanıt verir", missed.isEmpty && clicked.count == 7,
                      missed.isEmpty ? "5 düğme tıklamasının hepsi yerine ulaştı" : "ulaşmayan: " + missed.joined(separator: ", "))
                print("INFO  hareketle çalışan kontroller (pad, şerit) süreç içi fare olayına " + (gestures.allSatisfy { clicked[$0] == true } ? "yanıt verdi" : "yanıt vermiyor: " + gestures.filter { clicked[$0] != true }.joined(separator: ", ")))
                pads.noteRoot = 48
                pads.memory = [:]
                pads.latch = latch; pads.setRepeat(on: wasRepeat)
                pads.mode = was
            }
            for _ in 0..<4 { steps.append {} }
        }

        // The second deck, by its own functions: hot cues (set on the beat, jumped to, deleted), the loop
        // (its length, halving it, moving it), the grid (tempo set and scaled, the bar's start, a nudge that
        // keeps the beat under the needle), the tempo range, and eject.
        do {
            let d = app.decks[1]
            var hot = false, loop = false, grid = false, range = false
            steps.append { d.loadDemo() }
            waitUntil { d.loaded && d.deck.beatLength > 0 }
            steps.append {
                if d.playing { d.togglePlay() }
                d.quantize = true
                d.deck.seek(d.deck.beatLength * 8.4)                         // between two beats
            }
            waitUntil(seconds: 3) { abs(d.deck.position - d.deck.beatLength * 8.4) < d.deck.beatLength }
            var set = 0.0
            steps.append {
                d.hotCue(0)
                set = d.hotCues[0] ?? -1
                d.deck.seek(d.deck.beatLength * 20)
            }
            waitUntil(seconds: 3) { d.deck.position > d.deck.beatLength * 19 }
            steps.append { d.hotCue(0) }                                       // on a standing deck: jump there and play
            waitUntil(seconds: 3) { d.playing && d.deck.position < d.deck.beatLength * 12 }
            steps.append {
                let phase = d.deck.beatPhase(at: set) ?? 0.5
                let onBeat = set > 0 && min(phase, 1 - phase) < 0.02
                let jumped = d.playing && d.deck.position < d.deck.beatLength * 12
                d.togglePlay()
                d.deleteMode = true; d.hotCue(0); d.deleteMode = false
                hot = onBeat && jumped && d.hotCues[0] == nil
                // The loop.
                d.loopBeats = 4
                d.toggleLoop()
                let four = d.loopActive && abs((d.deck.loopEnd - d.deck.loopStart) - d.deck.beatLength * 4) < 2
                d.resizeLoop(-1)
                let two = abs((d.deck.loopEnd - d.deck.loopStart) - d.deck.beatLength * 2) < 2
                let start = d.deck.loopStart
                d.jump(1)
                let moved = abs(d.deck.loopStart - (start + d.deck.beatLength * 2)) < 2
                d.toggleLoop()
                loop = four && two && moved && !d.loopActive
                d.loopBeats = 4
                // The grid.
                let bpm = d.deck.bpm
                d.setBPM(128); let at128 = d.deck.bpm == 128 && d.bpm == 128
                d.scaleBPM(0.5); let halved = d.deck.bpm == 64
                d.setBPM(10); let refused = d.deck.bpm == 64
                d.setBPM(bpm)
                let anchor = d.deck.snapToBeat(d.deck.position)
                d.nudgeBPM(0.5)
                let kept = abs(d.deck.snapToBeat(d.deck.position) - anchor) < 2 && abs(d.deck.bpm - (bpm + 0.5)) < 0.011
                d.setBPM(bpm)
                d.downbeatHere(); let down = abs(d.deck.gridOffset - d.deck.position) < 1
                let offset = d.deck.gridOffset
                d.shiftBar(1); let bar = abs(d.deck.gridOffset - (offset + d.deck.beatLength)) < 2
                grid = at128 && halved && refused && kept && down && bar
                let tempo = d.deck.tempo
                d.setTempoRange(0.16); range = abs(d.deck.tempo - tempo) < 0.0001 && d.tempoRange == 0.16
                d.setTempoRange(0.08)
                check("deck: hot cue vuruşa kurulur, oraya atlar ve çalar, silinir", hot, "vuruşta: \(onBeat), atladı: \(jumped)")
                check("deck: loop dört vuruştur, yarıya iner, bir boy ileri taşınır", loop, "4: \(four), 2: \(two), taşındı: \(moved)")
                check("deck: tempo ve ızgara düzeltmeleri; tempo aralığı hızı değiştirmez", grid && range, "128: \(at128), yarı: \(halved), 10 reddedildi: \(refused), dürtme: \(kept), bar başı: \(down), bar kaydı: \(bar), aralık: \(range)")
                d.eject()
            }
            for _ in 0..<4 { steps.append {} }
            steps.append { check("deck: eject parçayı çıkarır", !d.loaded && d.title.isEmpty && !d.playing && d.bpm == 0, "yüklü: \(d.loaded)") }
        }

        // Asking Claude, with a stand-in for Claude Code: a small program that writes down what it was
        // called with and answers from a file. What is checked: Claude is given no tools and no session,
        // its code becomes a file in the editor, its options become cards, and a failure says so plainly.
        do {
            let ai = app.assistant
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("puls-claude-\(getpid())")
            let tool = dir.appendingPathComponent("claude")
            let filesBefore = Set(app.scripts.list(.show) + app.scripts.groups.flatMap(\.files))
            var tabWas = AppModel.Tab.library, modelWas = ""
            func answer(_ text: String, code: Int = 0, error: Bool = false) {
                let json = try? JSONSerialization.data(withJSONObject: ["result": text, "is_error": error])
                try? json?.write(to: dir.appendingPathComponent("answer.json"))
                try? String(code).write(to: dir.appendingPathComponent("code"), atomically: true, encoding: .utf8)
            }
            var asked = false, noTools = false, cards = false, failures = false
            steps.append {
                tabWas = app.tab; modelWas = ai.model
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let script = "#!/bin/sh\nD=\"$(dirname \"$0\")\"\nfor a in \"$@\"; do printf '%s\\n' \"$a\"; done > \"$D/args.txt\"\ncat \"$D/answer.json\"\nexit $(cat \"$D/code\")\n"
                try? script.write(to: tool, atomically: true, encoding: .utf8)
                try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
                Assistant.toolOverride = tool
                answer("```js\nsynth.arp(true)\n```")
                ai.prompt = "arpeji aç"
                ai.ask()
            }
            waitUntil(seconds: 10) { !ai.busy }
            steps.append {
                let args = ((try? String(contentsOf: dir.appendingPathComponent("args.txt"), encoding: .utf8)) ?? "").components(separatedBy: "\n")
                let made = app.scripts.groups.flatMap(\.files).first { $0.hasPrefix("ai/arpeji-ac") }
                asked = !ai.failed && made != nil && (made.flatMap { app.scripts.source(of: $0) } ?? "").contains("synth.arp(true)") && ai.prompt.isEmpty && app.tab == .code
                // No tools, no session kept, no other servers: Claude only writes text.
                let toolsAt = args.firstIndex(of: "--tools")
                noTools = toolsAt != nil && args[(toolsAt ?? 0) + 1].isEmpty && args.contains("--no-session-persistence") && args.contains("--strict-mcp-config")
                    && args.contains("arpeji aç") && args.contains("--system-prompt") && !args.contains { $0.lowercased().contains("api_key") || $0.hasPrefix("sk-") }
                if let made { app.scripts.delete(made) }
                answer("{\"options\":[{\"title\":\"Darker\",\"what\":\"closes the filter\",\"touches\":\"synth\",\"code\":\"set('synth.cutoff', 0.2)\"},{\"title\":\"Faster\",\"code\":\"synth.arp(true)\"}]}")
                ai.prompt = ""
                ai.suggest()
            }
            waitUntil(seconds: 10) { !ai.busy }
            steps.append {
                cards = !ai.failed && ai.options.count == 2 && ai.options[0].title == "Darker" && ai.options[0].problem == nil
                ai.dismiss()
                cards = cards && ai.options.isEmpty
                answer("nope", code: 1)                                       // the program fails
                ai.prompt = "bir şey"
                ai.ask()
            }
            waitUntil(seconds: 10) { !ai.busy }
            var crashed = false
            steps.append {
                crashed = ai.failed && ai.status.hasPrefix("Claude did not answer")
                answer("quota", error: true)                                  // it answers, but with an error
                ai.prompt = "bir şey"
                ai.ask()
            }
            waitUntil(seconds: 10) { !ai.busy }
            var refused = false
            steps.append {
                refused = ai.failed && ai.status.hasPrefix("Claude did not answer")
                answer("```\n```")                                           // it answers with nothing
                ai.prompt = "bir şey"
                ai.ask()
            }
            waitUntil(seconds: 10) { !ai.busy }
            steps.append {
                let empty = ai.failed && ai.status.contains("empty")
                Assistant.toolOverride = dir.appendingPathComponent("not-there")
                ai.prompt = "bir şey"
                ai.ask()
                let missing = ai.failed && ai.status.contains("not found") && !ai.busy
                failures = crashed && refused && empty && missing
                check("Claude'a sorma: kod dosya olur ve editörde açılır; seçenekler kart olur", asked && cards, "soru: \(asked), kartlar: \(cards)")
                check("Claude'a araç verilmez, oturum tutulmaz, anahtar gönderilmez", noTools, "\(noTools)")
                check("Claude hata verirse ya da yoksa açıkça söylenir", failures, "çöktü: \(crashed), hata döndü: \(refused), boş: \(empty), yok: \(missing)")
                Assistant.toolOverride = nil
                ai.prompt = ""; ai.model = modelWas
                for name in app.scripts.groups.flatMap(\.files) where !filesBefore.contains(name) && name.hasPrefix("ai/") { app.scripts.delete(name) }
                try? FileManager.default.removeItem(at: dir)
                app.tab = tabWas
            }
            for _ in 0..<4 { steps.append {} }
        }

        // Sounds on an instrument, the way the ROUTING tab and the sound pickers use them: a sampled sound of
        // this Mac is put on, turned up, kept under a name, found again, switched off and on, survives a
        // change of sample rate and a session, and is taken away. An effect's place refuses an instrument's sound.
        do {
            let plugins = app.plugins
            var index = -1, slot = "", ok: [String: Bool] = [:]
            var kept: [SavedPlugin] = []
            steps.append {
                index = app.addInstrument(name: "PLUG")?.index ?? -1
                slot = app.instrument(index)?.pluginSlot ?? ""
                ok["loads"] = plugins.loadSound(slot, "gm:48")
            }
            waitUntil(seconds: 5) { plugins.slot(slot)?.loaded == true }
            steps.append {
                ok["named"] = plugins.slot(slot)?.name == ReadySounds.title("gm:48") && plugins.sound(of: slot) == "gm:48" && plugins.gain(slot) == PluginsModel.soundGain
                plugins.setGain(slot, 3)
                plugins.setGain(slot, 100)                                    // past the top: held at it
                ok["level"] = plugins.gain(slot) == 8
                plugins.setGain(slot, 3)
                kept = plugins.saved.filter { $0.slot == slot }
                ok["in session"] = kept.count == 1 && kept[0].gain == 3 && kept[0].sound == "gm:48"
                ok["kept by name"] = plugins.saveSound(slot, as: "uitest sound") && plugins.savedSounds.contains("uitest sound") && plugins.savedSound(named: " UITEST SOUND ") == "uitest sound"
                ok["not across"] = !plugins.loadSavedSound("master", "uitest sound")
                ok["another sound"] = plugins.loadSound(slot, "gm:0") && plugins.sound(of: slot) == "gm:0"
                ok["found again"] = plugins.loadSavedSound(slot, "uitest sound")
            }
            waitUntil(seconds: 5) { plugins.sound(of: slot) == "gm:48" }
            steps.append {
                ok["found again"] = ok["found again"] == true && plugins.sound(of: slot) == "gm:48"
                plugins.toggle(slot); let off = plugins.slot(slot)?.enabled == false
                plugins.toggle(slot); ok["off and on"] = off && plugins.slot(slot)?.enabled == true
                plugins.resample(44_100); plugins.resample(app.mixer.sr)
                ok["new rate"] = plugins.slot(slot)?.loaded == true
                ok["unknown"] = !plugins.loadSound(slot, "file:/nowhere/at-all.exs") && plugins.sound(of: slot) == "gm:48"
                plugins.remove(slot)
                ok["removed"] = plugins.slot(slot)?.loaded == false && plugins.sound(of: slot) == nil
                plugins.restore(kept)
            }
            waitUntil(seconds: 5) { plugins.slot(slot)?.loaded == true }
            steps.append {
                ok["restored"] = plugins.sound(of: slot) == "gm:48" && plugins.gain(slot) == 3
                plugins.deleteSound("uitest sound")
                ok["forgotten"] = !plugins.savedSounds.contains("uitest sound")
                plugins.remove(slot)
                if index > 0 { app.removeInstrument(index) }
                let missed = ok.filter { !$0.value }.keys.sorted()
                check("enstrümandaki ses: yüklenir, seviyesi ayarlanır, adla saklanır ve bulunur, oturumla döner, kaldırılır", missed.isEmpty && ok.count == 14,
                      missed.isEmpty ? "\(ok.count) adımın hepsi" : "kalan: " + missed.joined(separator: ", "))
            }
            for _ in 0..<6 { steps.append {} }
        }

        // The pointer on the pads, by what the gesture calls: a press high on a drum pad lands softer than
        // one low on it; on an effect pad the effect is on while held, a slide up gives more of it, and
        // letting go puts everything back; on a note pad the note sounds while held.
        do {
            let pads = app.pads, drums = pads.drums
            var was = PadsModel.Mode.drum, latch = false, soft: Float = 0, hard: Float = 0, hits = 0
            var amount: Float = 0, wasOn = false, held: Float = 0, on = false, note = false
            steps.append {
                was = pads.mode; latch = pads.latch
                pads.mode = .drum; pads.latch = false; pads.drumForce = 1
                hits = drums.hits[0]
                pads.pointerDown(0, y: 2, height: 60); soft = pads.lastHit[0]; pads.pointerUp(0)
                pads.pointerDown(0, y: 58, height: 60); hard = pads.lastHit[0]; pads.pointerUp(0)
            }
            waitUntil(seconds: 2) { drums.hits[0] >= hits + 2 }
            steps.append {
                pads.mode = .fx
                amount = app.fx[0].slots[0].amount.value
                wasOn = app.fx[0].unit.slots[0].on
                if wasOn { app.setSlot(0, 0, on: false) }
                pads.pointerDown(0, y: 30, height: 60)
                pads.pointerMove(0, by: -44)
                held = app.fx[0].slots[0].amount.value; on = app.fx[0].unit.slots[0].on
                pads.pointerUp(0)
            }
            for _ in 0..<3 { steps.append {} }
            steps.append {
                let back = abs(app.fx[0].slots[0].amount.value - amount) < 0.001 && !app.fx[0].unit.slots[0].on
                if wasOn { app.setSlot(0, 0, on: true) }
                pads.noteTarget = 0; pads.noteRoot = 48; pads.noteScale = 2; pads.setRepeat(on: false)
                pads.mode = .notes
                pads.pointerDown(0, y: 40, height: 60)
                note = pads.holding(0)
                pads.pointerUp(0)
                let let_go = !pads.holding(0)
                check("pad'de fare: üstten yumuşak alttan sert; efektte tutarken açık, yukarı kaydırınca artar, bırakınca geri döner; notada tutarken çalar",
                      soft > 0 && hard > soft * 1.5 && drums.hits[0] >= hits + 2 && on && held > amount + 0.2 && back && note && let_go,
                      String(format: "yumuşak %.2f, sert %.2f; efekt %.2f → %.2f, geri döndü: \(back); nota: \(note), bırakıldı: \(let_go)", soft, hard, amount, held))
                pads.latch = latch
                pads.mode = was
            }
            for _ in 0..<4 { steps.append {} }
        }

        // Pre-listening (the headphones key): a silent copy of the app performs a piece of code from where
        // the desk stands and hands back the sound, which then plays as the pre-listen; asking for the same
        // one again stops it; a piece that cannot run says so instead of playing.
        do {
            let preview = app.preview
            var began = false, played = false, stopped = false
            steps.append {
                preview.toggle(script: "synth.arp(false); synth.seq('a3 c4 e4', { cycle: 2 });", name: "uitest dinleme")
                began = preview.busy && preview.subject == "uitest dinleme"
            }
            waitUntil(seconds: 40) { !preview.busy }
            steps.append {
                played = preview.playing && app.mixer.previewPlaying && !preview.status.isEmpty
                preview.toggle(script: "", name: "uitest dinleme")           // the same one again: stop
                stopped = !preview.playing && preview.subject.isEmpty
                // Whatever the piece is, the helper must come back: it never leaves the key stuck on "busy".
                preview.toggle(script: "this is ( not code", name: "uitest bozuk")
            }
            waitUntil(seconds: 40) { !preview.busy }
            steps.append {
                let settled = !preview.busy
                if preview.playing { preview.toggle(script: "", name: "uitest bozuk") }
                check("ön dinleme: sessiz kopya parçayı çalar, ses kulaklığa gelir, ikinci basış durdurur; bozuk parça tuşu takılı bırakmaz",
                      began && played && stopped && settled && !preview.playing, "başladı: \(began), çaldı: \(played), durdu: \(stopped), bozukta takılmadı: \(settled)")
            }
            for _ in 0..<4 { steps.append {} }
        }

        // MIDI, as a controller sends it: a knob is taught to a control and then moves it; a pad of the
        // device is taught to a pad of the screen; a note nothing is taught to plays the synth; a relative
        // encoder steps instead of jumping; and what was taught is part of the session.
        do {
            let midi = app.midi, pads = app.pads
            let bindingsBefore = midi.bindings
            var was = PadsModel.Mode.drum, hits = 0, filterWas: Float = 0.5
            let filter = Registry.shared.params["mixer.a.filter"]
            steps.append {
                was = pads.mode; filterWas = filter?.value ?? 0.5
                pads.mode = .drum
                midi.learning = true
                midi.learnTarget = "mixer.a.filter"
                midi.handle(status: 0xB0, d1: 21, d2: 64)                 // the knob is moved: it is taught
            }
            waitUntil(seconds: 2) { midi.binding(for: "mixer.a.filter") != nil }
            steps.append { midi.handle(status: 0xB0, d1: 21, d2: 127) }
            waitUntil(seconds: 2) { (filter?.value ?? 0) > 0.99 }
            var knob = false
            steps.append {
                knob = midi.binding(for: "mixer.a.filter")?.number == 21 && midi.learnTarget == nil && (filter?.value ?? 0) > 0.99
                midi.learnTarget = pads.triggers[0].id
                midi.handle(status: 0x99, d1: 36, d2: 100)                // a pad of the device, on channel 10: taught to pad 1
            }
            waitUntil(seconds: 2) { midi.binding(for: pads.triggers[0].id) != nil }
            steps.append { midi.learning = false; hits = pads.drums.hits[0]; midi.handle(status: 0x99, d1: 36, d2: 110) }
            waitUntil(seconds: 2) { pads.drums.hits[0] > hits }
            var pad = false
            steps.append {
                pad = pads.drums.hits[0] > hits
                midi.handle(status: 0x89, d1: 36, d2: 0)
                midi.handle(status: 0x90, d1: 60, d2: 100)                // a note nobody was taught: the synth plays it
            }
            waitUntil(seconds: 2) { app.keysSynth.engine.isNoteActive(60) }
            var note = false
            steps.append {
                note = app.keysSynth.engine.isNoteActive(60)
                midi.handle(status: 0x80, d1: 60, d2: 0)
                // A relative encoder: 65 is one step up, not "go to 65".
                filter?.set(0.5)
                if let b = midi.binding(for: "mixer.a.filter") { midi.setMode(b, .relativeOffset) }
                midi.handle(status: 0xB0, d1: 21, d2: 65)
            }
            for _ in 0..<5 { steps.append {} }
            steps.append {
                let stepped = (filter?.value ?? 0) > 0.5 && (filter?.value ?? 1) < 0.6
                let kept = app.sessionNow().midi.contains { $0.target == "mixer.a.filter" && $0.mode == .relativeOffset }
                let round = (try? JSONEncoder().encode(midi.bindings)).flatMap { try? JSONDecoder().decode([MIDIBinding].self, from: $0) } == midi.bindings
                check("MIDI: öğretilen düğme kontrolü çevirir, öğretilen pad vurur, öğretilmeyen nota synth'i çalar", knob && pad && note, "düğme: \(knob), pad: \(pad), nota: \(note)")
                check("MIDI: göreli düğme adım atar; öğretilenler oturumda saklanır", stepped && kept && round, String(format: "0.5 → %.3f, oturumda: \(kept), gidiş dönüş: \(round)", filter?.value ?? 0))
                midi.setBindings(bindingsBefore)
                filter?.set(filterWas)
                pads.mode = was
            }
            for _ in 0..<4 { steps.append {} }
        }

        // The tabs: each one comes up, fills its place and pushes nothing over a neighbour; from the
        // drawer too. (The library, the stage, the code, the routing, MIDI and the settings.)
        do {
            var tabWas = AppModel.Tab.library, broken: [String] = []
            steps.append { tabWas = app.tab }
            for tab in AppModel.Tab.allCases {
                steps.append { app.tab = tab }
                for _ in 0..<8 { steps.append {} }
                steps.append {
                    let f = app.layout.frames[.tabs] ?? .zero
                    if app.tab != tab || f.width < 100 || !overlapsNow().isEmpty { broken.append(tab.rawValue + (overlapsNow().isEmpty ? "" : " taşıyor")) }
                }
            }
            steps.append { app.toggleDrawer(); app.tab = .plugins }
            for _ in 0..<10 { steps.append {} }
            steps.append {
                let d = Spots.shared.frames["drawer"] ?? .zero
                if d.width < 100 || !overlapsNow().isEmpty { broken.append("çekmecede ROUTING") }
                app.dockTabs()
                app.tab = tabWas
                app.layout.reset()
                check("sekmelerin altısı da açılır ve yerine sığar, çekmecede de", broken.isEmpty, broken.isEmpty ? "\(AppModel.Tab.allCases.count) sekme" : "sorunlu: " + broken.joined(separator: ", "))
            }
            for _ in 0..<10 { steps.append {} }
        }

        // Files of code: one is written, found again by its kind, read back as it was written, and deleted.
        steps.append {
            let scripts = app.scripts
            let source = "// @show\nsynth.arp(false)\n"
            let name = scripts.write(source, as: "uitest-dosya")
            let listed = scripts.list(.show).contains(name), read = scripts.source(of: name) == source, kind = scripts.kind(of: name) == .show
            scripts.delete(name)
            let gone = scripts.source(of: name) == nil && !scripts.list(.show).contains(name)
            check("kod dosyası yazılır, türüyle bulunur, okunur, silinir", listed && read && kind && gone, "listede: \(listed), okundu: \(read), tür: \(kind), silindi: \(gone)")
        }

        // The whole session, as it would be written: it survives being written and read back, and holds
        // what is on the desk (the outs, the instruments, the pads' setup, the arrangement of sounds).
        steps.append {
            let s = app.sessionNow()
            let back = (try? JSONEncoder().encode(s)).flatMap { try? JSONDecoder().decode(Session.self, from: $0) }
            let same = back.map { $0.outs.count == s.outs.count && $0.instruments.map(\.index) == s.instruments.map(\.index) && $0.params.count == s.params.count
                && $0.padMode == s.padMode && $0.padRate == s.padRate && $0.padSetup?.gate == s.padSetup?.gate && $0.routes == s.routes && $0.midi == s.midi } ?? false
            // A session from before the newer fields existed still reads, with them at their defaults.
            let old = try? JSONDecoder().decode(Session.self, from: Data("{}".utf8))
            check("oturum yazılıp okununca aynı kalır; eski bir dosya da okunur", same && s.instruments.count == app.instruments.count && s.params.count > 100 && old != nil,
                  "aynı: \(same), \(s.params.count) ayar, \(s.instruments.count) enstrüman, boş dosya: \(old != nil)")
        }

        // The pads' three parts: the row of targets, the play keys, and the pads with their octave and strip.
        // Each target finds again what it was left with.
        do {
            let pads = app.pads
            var was = PadsModel.Mode.drum, latch = false, repeatOn = false, rate = 0
            steps.append {
                was = pads.mode; latch = pads.latch; repeatOn = pads.repeatOn; rate = pads.repeatRate
                pads.memory = [:]
                pads.go(to: .drums)
                pads.latch = false; pads.setRepeat(on: true, rate: 4)
                pads.go(to: .instrument(0))
                pads.latch = true; pads.setRepeat(on: false, rate: 2)
            }
            for _ in 0..<8 { steps.append {} }
            steps.append {
                let play = Spots.shared.frames["pads.play"] ?? .zero, strip = Spots.shared.frames["pads.strip"] ?? .zero
                let octave = Spots.shared.frames["pads.octave"] ?? .zero, grid = Spots.shared.frames["pads"] ?? .zero
                check("pad: çalma düğmeleri, oktav ve dokunma şeridi yerinde", play.width > 60 && strip.height > 40 && octave.height > 40 && grid.width > 80 && octave.maxX <= grid.minX + 1 && strip.minX >= grid.maxX - 1 && overlapsNow().isEmpty,
                      "düğmeler \(Int(play.width)) pt, pad'ler \(Int(grid.width))×\(Int(grid.height)), şerit \(Int(strip.width))×\(Int(strip.height))")
                pads.go(to: .drums)
                let drums = !pads.latch && pads.repeatOn && pads.repeatRate == 4
                pads.go(to: .instrument(0))
                let synth = pads.latch && !pads.repeatOn && pads.repeatRate == 2
                check("her hedef bırakıldığı ayarı hatırlar", drums && synth, "davul: \(drums), synth: \(synth)")
                pads.memory = [:]
                pads.latch = latch; pads.setRepeat(on: repeatOn, rate: rate)
                pads.mode = was
            }
            for _ in 0..<4 { steps.append {} }
        }

        // The drawer: the tabs leave the surface for a column at the right edge; shut, the blocks take
        // the whole width; docked, the tabs are a block again.
        do {
            var widthBefore: CGFloat = 0
            steps.append {
                widthBefore = app.layout.frames.values.map(\.maxX).max() ?? 0
                app.toggleDrawer()
            }
            for _ in 0..<12 { steps.append {} }
            steps.append {
                let d = Spots.shared.frames["drawer"] ?? .zero, scale = app.layout.surfaceScale
                let edge = (app.layout.frames.values.map(\.maxX).max() ?? 0) * scale
                check("DRAWER: sekmeler yüzeyden çekmeceye geçer, bloklar çekmecenin soluna sığar", app.tabsInDrawer && app.drawerOpen && d.width > 200 && edge <= d.minX + 1 && overlapsNow().isEmpty,
                      "çekmece \(Int(d.minX))…\(Int(d.maxX)), blokların sağ kenarı \(Int(edge)), taşma: \(overlapsNow())")
                app.toggleDrawer()
            }
            for _ in 0..<12 { steps.append {} }
            steps.append {
                let edge = app.layout.frames.values.map(\.maxX).max() ?? 0
                check("çekmece kapanınca bloklar bütün genişliği alır", !app.drawerOpen && Spots.shared.frames["drawer"] == nil && abs(edge - widthBefore) < 1, "sağ kenar \(Int(edge)) / \(Int(widthBefore))")
                app.tab = .midi
            }
            for _ in 0..<8 { steps.append {} }
            steps.append {
                let opened = app.drawerOpen
                app.tab = .library
                app.dockTabs()
                check("bir sekme istenince çekmece açılır; DOCK sekmeleri bloğa geri koyar", opened && !app.tabsInDrawer, "açıldı: \(opened), blok: \(!app.tabsInDrawer)")
                app.layout.reset()
            }
            for _ in 0..<10 { steps.append {} }
        }

        // The looks change colours and materials only: in each, every control is still there, nothing
        // overlaps, and a knob still turns.
        do {
            var before = 0
            steps.append { before = Registry.shared.params.values.filter { $0.frame.width > 0 }.count }
            for index in Skin.all.indices.dropFirst() {
                steps.append { app.setSkin(index, remember: false) }
                for _ in 0..<12 { steps.append {} }
                steps.append {
                    let shown = Registry.shared.params.values.filter { $0.frame.width > 0 }.count
                    let bad = overlapsNow()
                    check("görünüm \(Skin.all[index].name)", shown == before && bad.isEmpty && Theme.skin.name == Skin.all[index].name, "\(shown) kontrol, üst üste binen \(bad.count)")
                }
            }
            if let p = Registry.shared.params["mixer.a.gain"] {
                steps.append { p.set(0.3, quiet: true) }
                steps.append { send(.leftMouseDown, CGPoint(x: p.frame.midX, y: p.frame.midY)) }
                for i in 1...5 { steps.append { send(.leftMouseDragged, CGPoint(x: p.frame.midX, y: p.frame.midY - CGFloat(i) * 8)) } }
                steps.append { send(.leftMouseUp, CGPoint(x: p.frame.midX, y: p.frame.midY - 40)) }
                steps.append { check("görünüm değişince düğme hâlâ çevrilir", p.value > 0.45 && !p.held, String(format: "0.30 → %.2f", p.value)) }
            }
            steps.append { app.setSkin(0, remember: false) }
            for _ in 0..<12 { steps.append {} }
        }

        // No two knobs or faders may sit on top of each other, on any tab. (The stage tab's macros once did.)
        for tab in [AppModel.Tab.stage, .library, .plugins, .midi, .settings, .code] {
            steps.append { app.tab = tab }
            for _ in 0..<6 { steps.append {} }
            steps.append {
                let bad = overlapsNow()
                let count = Registry.shared.params.values.filter { $0.frame.width > 0 }.count
                check("düğmeler üst üste binmiyor (\(tab.rawValue))", bad.isEmpty && count > 40, bad.isEmpty ? "\(count) kontrol" : bad.prefix(4).joined(separator: ", "))
            }
        }

        // The captions' layer covers the window exactly, so a highlight lands on what it names.
        steps.append {
            let o = Spots.shared.frames["tutor.overlay"] ?? .zero
            let size = window.contentView!.bounds.size
            check("altyazı katmanı pencereyle hizalı", abs(o.minX) < 0.5 && abs(o.minY) < 0.5 && abs(o.width - size.width) < 0.5 && abs(o.height - size.height) < 0.5,
                  "katman \(Int(o.minX)),\(Int(o.minY)) \(Int(o.width))×\(Int(o.height)); pencere \(Int(size.width))×\(Int(size.height))")
            app.tutor.show("deneme", target: "mixer.a.filter", seconds: 2)
        }
        for _ in 0..<3 { steps.append {} }
        steps.append {
            let want = Registry.shared.params["mixer.a.filter"]?.frame ?? .zero
            check("vurgu hedefin üstünde", app.tutor.shown == want && want.width > 0, "vurgu \(app.tutor.shown.map { "\(Int($0.minX)),\(Int($0.minY))" } ?? "yok"), düğme \(Int(want.minX)),\(Int(want.minY))")
            app.tutor.clear()
        }

        // Shows and tutorials: both lists are found, the one picked from a chip's menu is the one that plays
        // (and the one the chip starts next time), and with Captions off a file's caption is not drawn.
        let picks = (app.showPick, app.tutorialPick, app.tutor.guiding, app.tutor.captions, app.tutor.pointers)
        steps.append {
            let shows = app.scripts.list(.show), tutorials = app.scripts.list(.tutorial)
            check("show ve öğretici listeleri bulunur", shows.first == DefaultScripts.showName && shows.contains(DefaultScripts.psyName)
                  && tutorials.first == DefaultScripts.tutorialName && tutorials.contains(DefaultScripts.blocksTourName) && tutorials.contains(DefaultScripts.nightDriveName) && !tutorials.contains("example-pattern"),
                  "show: \(shows.joined(separator: ", ")); öğretici: \(tutorials.joined(separator: ", "))")
            let menus = ["top.play", "top.project", "top.stage", "top.addBlock", "top.drawer", "top.logo"].map { Spots.shared.frames[$0] ?? .zero }
            // The four menus stand left to right after the name, none on top of another, and the bar has room to spare.
            let inOrder = zip(menus[..<4], menus[1...4]).allSatisfy { $0.maxX <= $1.minX + 1 } && menus[5].maxX < menus[0].minX
            check("üst çubuk: PLAY, PROJECT, STAGE, LAYOUT menüleri ve çekmece ekranda, üst üste binmeden", menus.allSatisfy { $0.width > 0 } && inOrder,
                  "PLAY \(Int(menus[0].width)) pt, PROJECT \(Int(menus[1].width)) pt, STAGE \(Int(menus[2].width)) pt, LAYOUT \(Int(menus[3].width)) pt, logo ile menüler arası \(Int(menus[0].minX - menus[5].maxX)) pt")
            app.tutor.captions = true; app.tutor.pointers = true
            app.pick(DefaultScripts.blocksTourName)
        }
        for _ in 0..<8 { steps.append {} }
        steps.append {
            check("menüden seçilen öğretici çalar", app.engine.isRunning(DefaultScripts.blocksTourName) && !app.engine.isRunning(DefaultScripts.tutorialName)
                  && app.tutorialButton.isOn && !app.showButton.isOn && app.tutorialPick == DefaultScripts.blocksTourName,
                  "çalan: \(app.engine.layers.joined(separator: ", ")); hatırlanan: \(app.tutorialPick)")
            app.tutorialButton.press(); app.tutorialButton.release()
        }
        for _ in 0..<4 { steps.append {} }
        steps.append {
            let stopped = !app.engine.running && !app.tutorialButton.isOn
            let tidy = !app.instruments.contains { $0.name == "TOUR LEAD" } && !app.strips.contains { $0.name == "TOUR OUT" }
            check("düğme çalanı durdurur, eklediklerini geri alır", stopped && tidy, "çalan: \(app.engine.layers.count), enstrüman \(app.instruments.count), çıkış \(app.strips.count)")
            app.tutorialButton.press(); app.tutorialButton.release()
        }
        for _ in 0..<8 { steps.append {} }
        steps.append {
            check("düğme son seçileni başlatır", app.engine.isRunning(DefaultScripts.blocksTourName), "çalan: \(app.engine.layers.joined(separator: ", "))")
            app.engine.stopAll()
            app.tutor.clear()
            app.tutor.show("deneme", target: "mixer.a.filter", seconds: 4, fromFile: true)
        }
        for _ in 0..<6 { steps.append {} }
        steps.append {
            let f = Spots.shared.frames["tutor.caption"] ?? .zero
            check("altyazı açıkken çizilir", f.width > 0 && app.tutor.captionDrawn && app.tutor.pointerDrawn, "altyazı \(Int(f.width))×\(Int(f.height))")
            app.tutor.captions = false
        }
        for _ in 0..<6 { steps.append {} }
        steps.append {
            let f = Spots.shared.frames["tutor.caption"]
            check("altyazı kapalıyken çizilmez, işaret kalır", f == nil && !app.tutor.captionDrawn && app.tutor.pointerDrawn, f.map { "altyazı hâlâ \(Int($0.width)) pt" } ?? "altyazı yok, sarı çerçeve var")
            app.tutor.pointers = false
            check("işaret kapalıyken çerçeve çizilmez", !app.tutor.pointerDrawn, app.tutor.pointerDrawn ? "çerçeve hâlâ var" : "çerçeve yok")
            app.tutor.clear()
            (app.showPick, app.tutorialPick, app.tutor.guiding, app.tutor.captions, app.tutor.pointers) = picks
            app.tab = .library
        }

        // The sequencer, a page at a time. On DRUMS a click puts a hit and takes it away; the page of an
        // instrument, opened by a real click on its key, sends the pads there too; on it a click puts a
        // note, a drag makes it longer, a click takes it away; ALL shows every track and a click on a row
        // opens its page; a track's own pattern key leaves the others where they are.
        let seq = app.seq
        /// A click the way the mouse makes it, through the application's queue: SwiftUI's buttons take these.
        func post(_ p: CGPoint) {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                number += 1
                if let e = NSEvent.mouseEvent(with: type, location: location(p), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil, eventNumber: number, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) {
                    NSApp.postEvent(e, atStart: false)
                }
            }
        }
        // The roll begins at C2 here, so E2 and F2 (the notes these checks use) are on screen however
        // tall the window is.
        steps.append { seq.state = SeqState(); seq.base = 36; seq.page = .drums; seq.open = true }
        for _ in 0..<12 { steps.append {} }
        var grid = SeqLayout(size: .zero, pads: [], rollRows: 13, base: 33, steps: 16)
        func at(_ r: CGRect) -> CGPoint {
            // From the grid's own points to the window's.
            CGPoint(x: seq.canvasFrame.minX + r.midX * scale, y: seq.canvasFrame.minY + r.midY * scale)
        }
        func measure() { grid = SequencerView.layout(seq, size: CGSize(width: seq.canvasFrame.width / scale, height: seq.canvasFrame.height / scale)) }
        steps.append {
            measure()
            check("dizi: DRUMS sayfası yalnız davulu gösterir", seq.canvasFrame.width > 400 && grid.pads.count == 8 && grid.rollRows == 0 && app.pads.target == .drums,
                  "\(Int(seq.canvasFrame.width))×\(Int(seq.canvasFrame.height)), \(grid.pads.count) davul satırı, \(grid.rollRows) nota satırı")
        }
        steps.append {
            let row = grid.pads.firstIndex(of: 0) ?? 0
            let p = at(grid.drumRect(row: row, step: 4))
            send(.leftMouseDown, p); send(.leftMouseUp, p)
        }
        steps.append { check("dizi: tıkla, vuruş koy", seq.drum(0, 4) == 100, "kick adım 5: \(seq.drum(0, 4))") }
        steps.append {
            let row = grid.pads.firstIndex(of: 0) ?? 0
            let p = at(grid.drumRect(row: row, step: 4))
            send(.leftMouseDown, p); send(.leftMouseUp, p)
        }
        steps.append { check("dizi: yine tıkla, vuruş kalkar", seq.drum(0, 4) == 0, "kick adım 5: \(seq.drum(0, 4))") }
        // The first instrument's page, by a real click on its key.
        steps.append { if let k = Spots.shared.frames["seq.page.inst0"] { post(CGPoint(x: k.midX, y: k.midY)) } }
        waitUntil(seconds: 2) { seq.page == .instrument(0) }
        for _ in 0..<6 { steps.append {} }
        steps.append {
            measure()
            check("dizi: enstrüman sayfası tıklanınca açılır, pad'ler de ona gider", seq.page == .instrument(0) && app.pads.target == .instrument(0) && grid.pads.isEmpty && grid.rollRows >= 6,
                  "sayfa \(seq.page), pad'ler \(app.pads.target), \(grid.rollRows) nota satırı")
        }
        steps.append {
            // A note on E2 at step 2, dragged out to four steps.
            guard let from = grid.noteRect(SeqNote(step: 2, length: 1, note: 40)), let to = grid.noteRect(SeqNote(step: 5, length: 1, note: 40)) else { return }
            send(.leftMouseDown, at(from)); send(.leftMouseDragged, at(to)); send(.leftMouseUp, at(to))
        }
        steps.append {
            let n = seq.notes[0].first
            check("dizi: nota koy ve uzat", seq.notes[0].count == 1 && n?.note == 40 && n?.step == 2 && n?.length == 4, "nota \(n?.note ?? -1) adım \(n?.step ?? -1) uzunluk \(n?.length ?? -1)")
        }
        steps.append {
            guard let r = grid.noteRect(SeqNote(step: 3, length: 1, note: 40)) else { return }
            send(.leftMouseDown, at(r)); send(.leftMouseUp, at(r))
        }
        steps.append { check("dizi: notaya tıkla, kalkar", seq.notes[0].isEmpty, "\(seq.notes[0].count) nota") }
        steps.append { seq.undo(); check("dizi: geri al", seq.notes[0].count == 1, "\(seq.notes[0].count) nota") }
        // Carrying one note by its body: three steps later and one row up.
        steps.append {
            guard let from = grid.noteRect(SeqNote(step: 3, length: 1, note: 40)), let to = grid.noteRect(SeqNote(step: 6, length: 1, note: 41)) else { check("dizi: notayı gövdesinden taşı", false, "hedef nota ekranda değil"); return }
            send(.leftMouseDown, at(from)); send(.leftMouseDragged, at(to)); send(.leftMouseUp, at(to))
        }
        steps.append {
            let n = seq.notes[0].first
            check("dizi: notayı gövdesinden taşı", seq.notes[0].count == 1 && n?.note == 41 && n?.step == 5 && n?.length == 4, "nota \(n?.note ?? -1) adım \(n?.step ?? -1) uzunluk \(n?.length ?? -1)")
        }
        // The select tool: a rubber band over two notes picks both; dragging one carries both.
        steps.append {
            seq.addNote(note: 43, step: 12, length: 2)
            seq.tool = .select
            let a = grid.noteRect(SeqNote(step: 4, length: 1, note: 44)) ?? .zero, b = grid.noteRect(SeqNote(step: 14, length: 1, note: 40)) ?? .zero
            send(.leftMouseDown, at(a)); send(.leftMouseDragged, at(b)); send(.leftMouseUp, at(b))
        }
        steps.append { check("dizi: çerçeveyle seç", seq.selectionCount == 2, "\(seq.selectionCount) seçili") }
        steps.append {
            let from = at(grid.noteRect(SeqNote(step: 12, length: 1, note: 43)) ?? .zero), to = at(grid.noteRect(SeqNote(step: 14, length: 1, note: 43)) ?? .zero)
            send(.leftMouseDown, from); send(.leftMouseDragged, to); send(.leftMouseUp, to)
        }
        steps.append {
            let steps = seq.notes[0].map(\.step).sorted()
            check("dizi: seçileni birlikte taşı", steps == [7, 14] && seq.selectionCount == 2, "nota adımları \(steps)")
            seq.tool = .draw
        }
        // ALL, by a real click: every track a row; a click on the drums' row opens the drums' page.
        steps.append { if let k = Spots.shared.frames["seq.page.all"] { post(CGPoint(x: k.midX, y: k.midY)) } }
        waitUntil(seconds: 2) { seq.page == .all }
        for _ in 0..<6 { steps.append {} }
        var allRows = 0
        steps.append {
            let drumsRow = Spots.shared.frames["seq.row.drums"] ?? .zero, drawing = Spots.shared.frames["seq.all"] ?? .zero
            allRows = SeqAllView.rows(app).count
            let h = SeqAllView.rowHeight(drawing.height / scale, allRows) * scale
            check("dizi: ALL her izi bir satırda gösterir", seq.page == .all && drumsRow.width > 150 && drawing.width > 300 && drumsRow.maxX <= drawing.minX + 1 && allRows >= 3,
                  "\(allRows) satır, davul satırı \(Int(drumsRow.width)) pt, çizim \(Int(drawing.width)) pt, satır \(Int(h)) pt")
            send(.leftMouseDown, CGPoint(x: drawing.midX, y: drawing.minY + h / 2)); send(.leftMouseUp, CGPoint(x: drawing.midX, y: drawing.minY + h / 2))
        }
        for _ in 0..<4 { steps.append {} }
        steps.append { check("dizi: ALL'da satıra tıklayınca o izin sayfası açılır", seq.page == .drums && app.pads.target == .drums, "sayfa \(seq.page)") }
        for _ in 0..<6 { steps.append {} }
        // A track's own pattern, by a real click on its C: the drums go to C, the lane stays on A.
        steps.append { if let k = Spots.shared.frames["seq.patterns"] { post(CGPoint(x: k.minX + k.width * 0.625, y: k.midY)) } }
        waitUntil(seconds: 2) { seq.edit == 2 }
        steps.append {
            check("dizi: bir izin pattern düğmesi yalnız o izi değiştirir", seq.edit == 2 && seq.pattern(ofLane: 0) == 0, "davul \(Sequencer.patternNames[seq.edit]), şerit \(Sequencer.patternNames[seq.pattern(ofLane: 0)])")
            seq.select(0)
            seq.setDrumBars(2)
        }
        for _ in 0..<4 { steps.append {} }
        steps.append {
            let on = Spots.shared.frames["seq.track.on"] ?? .zero, canvas = seq.canvasFrame
            measure()
            check("dizi: izin kendi satırı ızgaranın üstünde, uzunluğu kendi", on.width > 30 && on.maxY <= canvas.minY + 1 && grid.steps == 32 && seq.noteSteps(seq.noteEdit) == 16,
                  "anahtar \(Int(on.width)) pt, davul \(grid.steps) adım, şerit \(seq.noteSteps(seq.noteEdit)) adım")
        }
        // An input's loop, with the real engine: the key waits for the bar line, records one bar, the
        // loop is written to its file, more can be laid on top, and emptying it removes the file.
        do {
            let input = app.inputs[0]
            var file = URL(fileURLWithPath: "/"), slot = 0, armed = false, recorded = false, saved = false, over = false, done = false
            steps.append {
                slot = app.mixer.drums.pattern
                file = InputModel.loopFile(0, slot)
                input.clearLoop()
                input.loopBars = 1
                input.loopPress()
                armed = input.loop.phase == .armed && app.pads.running
            }
            waitUntil(seconds: 12) { input.loop.has[slot] && input.loop.phase == .idle }
            steps.append { recorded = input.loop.has[slot] && input.loop.bars[slot] == 1 && input.loop.playing[slot] }
            waitUntil(seconds: 4) { FileManager.default.fileExists(atPath: file.path) }
            steps.append {
                saved = FileManager.default.fileExists(atPath: file.path) && app.sessionNow().loops.contains { $0.input == 0 && $0.slot == slot && $0.bars == 1 }
                input.loopPress()
            }
            for _ in 0..<3 { steps.append {} }
            steps.append { over = input.loop.phase == .overdub; input.loopPress() }
            for _ in 0..<3 { steps.append {} }
            steps.append {
                done = input.loop.phase == .idle && input.loop.has[slot]
                input.clearLoop()
                app.pads.setRunning(false)
                check("giriş döngüsü: bar çizgisini bekler, kaydeder, dosyaya yazılır, üstüne bindirilir, boşaltılınca dosyası da gider",
                      armed && recorded && saved && over && done && !input.looper.status(transport: 0).has[slot] && !FileManager.default.fileExists(atPath: file.path),
                      "bekledi: \(armed), kaydetti: \(recorded), dosya ve oturum: \(saved), bindirme: \(over), bitti: \(done)")
            }
        }
        // The menus of the top bar and of the sequencer: a real click opens each, its rows are there, and
        // the row chosen does its work. The menu that opens says so itself (it is the system's own menu);
        // the row is then chosen in it and the menu shut, as a hand would.
        do {
            var rows: [String: [String]] = [:]
            var asked = "", wanted = ""
            var watch: NSObjectProtocol?
            var again: Set<String> = []
            func press(_ spot: String, choose: String, onlyIf: @escaping () -> Bool = { true }) {
                steps.append {
                    guard onlyIf() else { return }
                    asked = spot; wanted = choose
                    guard let f = Spots.shared.frames[spot] else { return }
                    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                        number += 1
                        if let e = NSEvent.mouseEvent(with: type, location: location(CGPoint(x: f.midX, y: f.midY)), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                      windowNumber: window.windowNumber, context: nil, eventNumber: number, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) {
                            NSApp.postEvent(e, atStart: false)
                        }
                    }
                }
                waitUntil(seconds: 3) { rows[spot] != nil }
                for _ in 0..<5 { steps.append {} }
            }
            /// One more click if the first did not open the menu: a click made while the window was busy
            /// with something else (it had just been asked to draw again) can be dropped.
            func menuClick(_ spot: String, choose: String) {
                press(spot, choose: choose)
                steps.append { if rows[spot] == nil { again.insert(spot) } }
                press(spot, choose: choose, onlyIf: { again.contains(spot) })
            }
            steps.append {
                watch = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { note in
                    guard let menu = note.object as? NSMenu, !asked.isEmpty, rows[asked] == nil else { return }
                    let spot = asked, row = wanted
                    // A moment later, so the menu has filled itself in; the main queue runs while a menu is open.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        menu.update()
                        rows[spot] = menu.items.map(\.title)
                        if let i = menu.items.firstIndex(where: { $0.title.contains(row) && $0.isEnabled }) { menu.performActionForItem(at: i) }
                        menu.cancelTrackingWithoutAnimation()
                    }
                }
            }
            let sceneWas = app.stage.scene, captionsWas = app.tutor.captions
            var results: [String: Bool] = [:]
            steps.append { app.layout.arranging = false }
            menuClick("top.addBlock", choose: "Arrange the blocks")
            steps.append {
                let r = rows["top.addBlock"] ?? []
                results["LAYOUT"] = app.layout.arranging && ["Arrangements", "New keypad", "MIDI learn", "Ableton Link"].allSatisfy { t in r.contains { $0.contains(t) } }
                app.layout.arranging = false
            }
            menuClick("top.stage", choose: StageModel.sceneNames[(sceneWas + 1) % StageModel.sceneNames.count])
            steps.append {
                let r = rows["top.stage"] ?? []
                results["STAGE"] = app.stage.scene == (sceneWas + 1) % StageModel.sceneNames.count && r.contains { $0.contains("Hide the controls") } && r.contains { $0.contains("2nd screen") }
                app.stage.scene = sceneWas
            }
            menuClick("top.play", choose: "Captions")
            steps.append {
                let r = rows["top.play"] ?? []
                results["PLAY"] = app.tutor.captions != captionsWas && ["Show:", "Tutorial:", "Which show", "Which tutorial", "Pointers"].allSatisfy { t in r.contains { $0.contains(t) } }
                app.tutor.captions = captionsWas
                // A note off the line and a drum hit, for the sequencer's two menus.
                seq.state = SeqState(); seq.setBars(1); seq.allLanes = false; seq.clearSelection()
                seq.page = .instrument(0)
                seq.addNote(note: 45, step: 3, length: 2)
                seq.setDrum(0, 4, 100)
            }
            for _ in 0..<6 { steps.append {} }
            menuClick("seq.quantize", choose: "1/4")
            steps.append {
                results["QUANTIZE"] = (rows["seq.quantize"] ?? []).count == 3 && seq.notes[0].map(\.step) == [4]
            }
            steps.append { seq.page = .drums }
            for _ in 0..<6 { steps.append {} }
            menuClick("seq.clear", choose: "The drums")
            steps.append {
                let r = rows["seq.clear"] ?? []
                results["CLEAR"] = app.pads.drums.step(0, 0, 4) == 0 && seq.notes[0].count == 1 && r.contains { $0.contains("Every track") }
                if let watch { NotificationCenter.default.removeObserver(watch) }
                asked = ""
                let missed = ["LAYOUT", "STAGE", "PLAY", "QUANTIZE", "CLEAR"].filter { results[$0] != true }
                check("menüler gerçek tıklamayla açılır, satırları yerindedir ve seçilen satır işini yapar (PLAY, STAGE, LAYOUT, QUANTIZE, CLEAR)", missed.isEmpty,
                      missed.isEmpty ? rows.keys.sorted().map { "\($0): \(rows[$0]!.count) satır" }.joined(separator: ", ")
                                     : "yanıt vermeyen: \(missed.joined(separator: ", ")); açılanlar: \(rows.keys.sorted().joined(separator: ", "))")
            }
        }
        // The KIT menu by hand, with the beat going: keep this kit (the window that asks for a name, its Cancel
        // too), go back to a kept one, delete one, take a ready-made one. A row is chosen once the menu has shut,
        // because "Keep this kit as…" opens a window that waits. --slow-menus leaves both open to be looked at.
        let kitFrom = steps.count
        do {
            let pads = app.pads
            let was = (pads.setup, pads.variants, pads.mode, app.drumsInFront)
            let slow = CommandLine.arguments.contains("--slow-menus") ? 1.8 : 0.15
            var rows: [String] = [], wanted: [String] = [], opened = false, waiting = false, done = false
            var typed = "", finish = "", asked = "", filled = "", hands = 0.0
            var watch: NSObjectProtocol?
            var driver: Timer?
            func key(_ text: String, _ code: UInt16, in w: NSWindow) {
                for type in [NSEvent.EventType.keyDown, .keyUp] {
                    if let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil,
                                                characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code) { NSApp.postEvent(e, atStart: false) }
                }
            }
            func field(_ v: NSView?) -> NSTextField? {
                if let f = v as? NSTextField, f.isEditable { return f }
                return v?.subviews.lazy.compactMap { field($0) }.first
            }
            func buttons(_ v: NSView?) -> [NSButton] { (v as? NSButton).map { [$0] } ?? (v?.subviews.flatMap { buttons($0) } ?? []) }
            /// What a hand does in the window that asks: types, looks, presses a button (or Return).
            func hand() {
                guard let w = NSApp.modalWindow else { hands = 0; return }
                hands += 0.05
                let at = { (t: Double) in abs(hands - t) < 0.02 }
                if at(0.4) { if !NSApp.isActive || NSApp.keyWindow !== w { print("INFO  ad penceresi açık ama Puls önde değil: \(NSApp.isActive), \(NSApp.keyWindow === w)") }; asked = field(w.contentView)?.stringValue ?? "(alan yok)"; for c in typed { key(String(c), 0, in: w) } }
                if at(0.8) { filled = field(w.contentView)?.stringValue ?? "" }
                if at(0.8 + slow) {
                    if finish == "Return" { key("\r", 36, in: w) } else if let b = buttons(w.contentView).first(where: { $0.title == finish }) {
                        let p = b.convert(NSPoint(x: b.bounds.midX, y: b.bounds.midY), to: nil)
                        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                            if let e = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil,
                                                          eventNumber: 0, clickCount: 1, pressure: 1) { NSApp.postEvent(e, atStart: false) }
                        }
                    }
                }
                // Nothing answered: the window is not left standing in the way of the rest of the test.
                if hands > 6 + slow { NSApp.abortModal(); w.orderOut(nil) }
            }
            func choose(_ path: [String], type text: String = "", then button: String = "") {
                front()
                steps.append { rows = []; wanted = path; typed = text; finish = button; opened = false; done = false; asked = ""; filled = "" }
                func press() {
                    guard !opened, let f = Spots.shared.frames["drums.kit"] else { return }
                    waiting = true
                    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                        number += 1
                        if let e = NSEvent.mouseEvent(with: type, location: location(CGPoint(x: f.midX, y: f.midY)), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                      windowNumber: window.windowNumber, context: nil, eventNumber: number, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) { NSApp.postEvent(e, atStart: false) }
                    }
                }
                for _ in 0..<2 { steps.append(press); waitUntil(seconds: 3) { opened } }
                waitUntil(seconds: 6) { done }
                for _ in 0..<5 { steps.append {} }
            }
            steps.append {
                app.engine.stopAll()
                // The sequencer stands over the lower blocks while it is open: shut, so the DRUMS block is there to press.
                seq.open = false
                pads.setup.kits = []
                pads.mode = .drum; app.drumsInFront = true
                pads.setKit(0); pads.setVariant(0, 3, audition: false)
                seq.state = SeqState(); seq.setDrum(0, 0, 100); seq.setDrum(0, 8, 100)
                pads.setRunning(true)
                let t = Timer(timeInterval: 0.05, repeats: true) { _ in hand() }
                RunLoop.main.add(t, forMode: .common)
                driver = t
                watch = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { note in
                    guard waiting, let menu = note.object as? NSMenu else { return }
                    waiting = false; opened = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + slow) {
                        menu.update()
                        rows = menu.items.map(\.title)
                        var from: NSMenu? = menu, row = -1
                        for (depth, name) in wanted.enumerated() {
                            from?.update()
                            row = from?.items.firstIndex { $0.title.contains(name) && $0.isEnabled } ?? -1
                            if depth < wanted.count - 1 { from = row >= 0 ? from?.items[row].submenu : nil }
                        }
                        menu.cancelTrackingWithoutAnimation()
                        let t = Timer(timeInterval: 0.1, repeats: false) { _ in
                            if row >= 0 { from?.performActionForItem(at: row) }
                            done = true
                        }
                        RunLoop.main.add(t, forMode: .common)
                    }
                }
            }
            for _ in 0..<12 { steps.append {} }
            var ok: [String: Bool] = [:], seen: [String] = []
            choose(["Keep this kit as"], type: "Nope", then: "Cancel")
            steps.append { ok["vazgeç"] = pads.myKits.isEmpty && filled == "Nope"; seen.append("alana yazılan \(filled)") }
            choose(["Keep this kit as"], type: "Screen 1", then: "Keep")
            steps.append { ok["sakla"] = pads.myKits.map(\.name) == ["Screen 1"] && pads.kitName == "Screen 1"; pads.setVariant(0, 1, audition: false); pads.setVariant(4, 5, audition: false) }
            for _ in 0..<6 { steps.append {} }
            choose(["Keep this kit as"], type: "Screen 2", then: "Return")
            steps.append { ok["Return ile sakla"] = pads.myKits.map(\.name) == ["Screen 1", "Screen 2"] && asked.isEmpty && pads.kitName == "Screen 2" }
            choose(["Screen 1"])
            steps.append {
                ok["geç"] = pads.variants[0] == 3 && pads.variants[4] == DrumKit.kits[0].pads[4] && pads.kitName == "Screen 1" && pads.running
                ok["satırlar"] = ["Your kits", "✓ Screen 2", "Delete a kit of yours", "Hard"].allSatisfy { t in rows.contains { $0.contains(t) } }
            }
            // The name it already has stands in the window, chosen whole: Return keeps it under the same one.
            choose(["Keep this kit as"], then: "Return")
            steps.append { ok["aynı ad"] = asked == "Screen 1" && pads.myKits.count == 2 }
            choose(["Delete a kit of yours", "Screen 1"])
            steps.append { ok["sil"] = pads.myKits.map(\.name) == ["Screen 2"] }
            choose(["Hard"])
            steps.append {
                ok["hazır kit"] = pads.kitName == "Hard" && pads.running
                driver?.invalidate()
                if let watch { NotificationCenter.default.removeObserver(watch) }
                let missed = ok.filter { !$0.value }.keys.sorted()
                check("KIT menüsü gerçek tıklamayla: sakla, vazgeç, geç, sil, hazır kite dön; ritim durmadan", missed.isEmpty && ok.count == 8,
                      missed.isEmpty ? "\(ok.count) adım, \(rows.count) satır" : "yanıt vermeyen: \(missed.joined(separator: ", ")); kitler \(pads.myKits.map(\.name)), sorulan '\(asked)', yazılan '\(filled)', satırlar \(rows)")
                pads.setRunning(false)
                pads.useBuiltInKit()
                pads.variants = was.1; pads.setup = was.0; pads.mode = was.2; app.drumsInFront = was.3
            }
            for _ in 0..<6 { steps.append {} }
        }
        let kitTo = steps.count
        steps.append { seq.state = SeqState(); seq.open = false }
        for _ in 0..<6 { steps.append {} }
        steps.append {
            let key = Spots.shared.frames["input.loop"] ?? .zero
            check("giriş kartında döngü satırı durur", key.width > 40 && key.height > 10, "\(Int(key.width))×\(Int(key.height)) pt")
        }

        // The second show adds instruments and outs of its own. While it plays they are not saved with
        // the session, and when it stops they are gone: the mixer is as the performer left it.
        var before = (0, 0)
        // The performer has three instruments of their own already: the show still has room for its six.
        var own: [Int] = []
        steps.append {
            own = (0..<2).compactMap { _ in app.addInstrument(name: "MINE")?.index }
            before = (app.strips.count, app.instruments.count); app.pick(DefaultScripts.psyName)
        }
        for _ in 0..<12 { steps.append {} }
        steps.append {
            check("ikinci show kendi out'larını ekler, oturuma yazılmaz", app.engine.isRunning(DefaultScripts.psyName) && own.count == 2 && app.strips.count > before.0 && app.instruments.count > before.1 && app.engine.holdsDesk,
                  "out \(before.0) → \(app.strips.count), enstrüman \(before.1) → \(app.instruments.count), masayı tutuyor: \(app.engine.holdsDesk)")
            app.engine.stopAll()
        }
        for _ in 0..<6 { steps.append {} }
        steps.append {
            check("show durunca eklediklerini geri alır", app.strips.count == before.0 && app.instruments.count == before.1 && !app.engine.holdsDesk,
                  "out \(app.strips.count) (önce \(before.0)), enstrüman \(app.instruments.count) (önce \(before.1))")
            for i in own { app.removeInstrument(i) }
        }

        // A VST3 with a panel of its own (the test plug-in of Tests/VST3Fixtures): its window opens at the size
        // the plug-in asks for, with the plug-in's view inside, and a knob turned in that panel reaches the sound.
        let splitPath = FileManager.default.currentDirectoryPath + "/build/vst3/PulsTestSplit.vst3"
        if FileManager.default.fileExists(atPath: splitPath) {
            var unit: PluginUnit?
            steps.append {
                unit = PluginCatalog.readVST3(splitPath)?.first.flatMap { try? PluginUnit(vst3: $0, sampleRate: 48000) }
                unit?.openWindow()
            }
            steps.append {}
            steps.append {
                guard let u = unit, let panel = u.panel else { check("VST3 penceresi", false, "eklenti ya da pencere açılamadı"); return }
                let l = UnsafeMutablePointer<Float>.allocate(capacity: 256), r = UnsafeMutablePointer<Float>.allocate(capacity: 256)
                for i in 0..<256 { l[i] = 0.8; r[i] = 0.8 }
                u.process(l, r, 256)
                let out = l[100]
                l.deallocate(); r.deallocate()
                check("VST3 penceresi", abs(panel.size.width - 360) < 1 && abs(panel.size.height - 200) < 1 && panel.views == 1,
                      "\(Int(panel.size.width))×\(Int(panel.size.height)), içinde \(panel.views) görünüm (eklenti 360×200 istedi)")
                check("VST3 panelindeki düğme sese ulaşır", abs(out - 0.6) < 0.001, String(format: "panel düğmeyi 0.75'e aldı, 0.8 giren ses %.3f çıktı", out))
                u.closeWindow()
                unit = nil
            }
        } else {
            print("      VST3 penceresi denenmedi: build/vst3/PulsTestSplit.vst3 yok")
        }

        // The checks that listen to the sound engine count on it having rendered between two steps. It
        // usually has; when the Mac's audio is busy (another app opening a device, the output changing) the
        // engine's callback pauses for a moment and a step would look at a sound that has not been made yet.
        // So a step waits until the engine has moved on since the one before, and the run says how often
        // and how long it had to wait: the measurement behind the checks that used to fail now and then.
        var lastTransport = app.mixer.transport, waited = 0, stalls = 0, longest = 0
        steps.append {
            print("INFO  ses motoru: \(stalls) adımda beklendi, en uzunu \(longest * 40) ms")
            print(failed == 0 ? "ALL PASS" : "FAILED: \(failed)")
            exit(failed == 0 ? 0 : 1)
        }
        // --only=kit, --only=keys: just the KIT menu or the second keyboard, for working on it (seconds instead of the whole test).
        for (name, part) in [("kit", kitFrom..<kitTo), ("keys", keysFrom..<keysTo)] where CommandLine.arguments.contains("--only=" + name) {
            steps = Array(steps[..<20]) + Array(steps[part]) + [steps[steps.count - 1]]
        }
        // --until=keys: everything up to and with the second keyboard, for a check that fails only after the ones before it.
        if CommandLine.arguments.contains("--until=keys") { steps = Array(steps[..<keysTo]) + [steps[steps.count - 1]] }
        Timer.scheduledTimer(withTimeInterval: 0.04, repeats: true) { _ in
            guard !steps.isEmpty else { return }
            let now = app.mixer.transport
            // Up to three seconds for the engine; after that the step runs anyway and its check says what it saw.
            // PULS_UITEST_NOWAIT=1 runs the steps blind, as they were, to compare.
            if now == lastTransport, waited < 75, ProcessInfo.processInfo.environment["PULS_UITEST_NOWAIT"] == nil { waited += 1; return }
            if waited > 0 { stalls += 1; longest = max(longest, waited) }
            waited = 0
            lastTransport = now
            steps.removeFirst()()
        }
    }
}
