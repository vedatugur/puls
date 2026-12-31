import Foundation
import AVFoundation

/// Renders the audio core offline and checks the numbers, so the engine can be verified
/// without speakers. Run with `Puls --selftest`.
enum SelfTest {
    private static var failures = 0

    /// The ready setup of the SMC-PAD, played with the messages the device really sends.
    /// The left hand's knobs that go through a list, and the walk over the screen.
    private static func walk() {
        let app = AppModel.shared, midi = app.midi, pads = app.pads, synth = app.synth, walk = Walk.shared
        let before = midi.bindings, mode = pads.mode, rate = pads.repeatRate, pattern = pads.notePattern, gate = pads.noteGate, on = pads.repeatOn
        let arp = (synth.arp.isOn, synth.arpRate, synth.arpMode)
        func wait(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
        func knob(_ number: Int, _ values: [Int]) { for v in values { midi.handle(status: 0xB0, d1: number, d2: v) }; wait(0.05) }
        func key(_ hold: Double) { midi.handle(status: 0xB0, d1: 24, d2: 127); wait(hold); midi.handle(status: 0xB0, d1: 24, d2: 0); wait(0.08) }

        // The setup of the first evening becomes the new one, and what was connected by hand stays.
        let old = [24: "pad.repeat", 34: "level.1", 35: "level.2", 36: "level.3", 37: "level.4", 38: "fx1.mix"]
        midi.setBindings(old.map { MIDIBinding(kind: .cc, channel: 0, number: $0.key, target: $0.value) } + [MIDIBinding(kind: .cc, channel: 0, number: 99, target: "master.volume")])
        midi.renewSMCPad()
        let renewed = midi.bindings.contains { $0.number == 36 && $0.target == "walk.x" } && midi.bindings.contains { $0.number == 99 }
            && midi.bindings.contains { $0.number == 24 && $0.target == "pad.act" }
        let mine = [MIDIBinding(kind: .cc, channel: 0, number: 34, target: "fx1.mix")]
        midi.setBindings(mine); midi.renewSMCPad()
        let left = midi.bindings.count == 1 && midi.bindings[0].target == "fx1.mix"
        midi.setUpSMCPad()

        // Speed: a few notches are one step; at the knob's end the same number goes on counting.
        pads.go(to: .instrument(0)); app.setArp(false)
        pads.notePattern = 0; pads.setRepeat(on: false, rate: 2)
        knob(30, [60, 66]); let faster = pads.repeatRate == 3 && !pads.repeatOn
        knob(30, [127, 127, 127, 127, 127, 127, 127]); let end = pads.repeatChoice == pads.repeatChoices.count - 1
        knob(30, [121]); knob(30, [0]); let slow = pads.repeatChoice == 0
        pads.noteGate = 0.25; knob(43, [60, 66]); let longer = pads.noteGate == 0.5
        app.setArp(true); synth.setArp(mode: 0, rate: Synth.arpOrder[2])
        knob(30, [6]); let arpSpeed = synth.arpRate == Synth.arpOrder[3]
        knob(42, [60, 66]); let way = synth.arpMode == 1

        // Cutoff and LFO rate go to whichever synth the pads are on.
        let rateKnob = synth.knobs["lfoRate"]!, cutoff = synth.knobs["cutoff"]!, was = (rateKnob.value, cutoff.value)
        knob(39, [60]); knob(34, [60])     // where the knobs stand
        rateKnob.set(0.5); cutoff.set(0.5)
        knob(39, [70]); knob(34, [70])
        let sound = rateKnob.value > 0.55 && cutoff.value > 0.55 && app.instruments.allSatisfy { i in
            pads.go(to: .instrument(i.index))
            return pads.param(ofKnob: "hand.rate") === i.synth.knobs["lfoRate"] && pads.param(ofKnob: "hand.1") === i.synth.knobs["cutoff"]
        }
        pads.go(to: .instrument(0))
        // Knob 3 is the filter of the channel, whatever the pads play, and it stops in the middle on the way across.
        midi.setBindings(midi.bindings.map { b in
            var b = b
            if b.number == 31, b.kind == .cc { b.target = "hand.2" } else if b.number == 32, b.kind == .cc { b.target = "hand.3" } else if b.number == 35, b.kind == .cc { b.target = "hand.rate" } else if b.number == 39, b.kind == .cc { b.target = "level.1" }
            return b
        })
        midi.renewSMCPad()
        midi.renewSMCPad()   // a second start changes nothing
        let moved = midi.bindings.contains { $0.number == 32 && $0.target == PadsModel.channelFilter } && midi.bindings.contains { $0.number == 31 && $0.target == "hand.3" } && midi.bindings.contains { $0.number == 34 && $0.target == "hand.1" }
            && midi.bindings.contains { $0.number == 35 && $0.target == "hand.2" } && midi.bindings.contains { $0.number == 39 && $0.target == "hand.rate" }
        let kept = app.strips.map(\.filter.value)
        func filters(_ target: PadsModel.Target, _ out: Int) -> Bool {
            pads.go(to: target)
            app.strips.forEach { $0.filter.set(0.5) }
            knob(32, [60]); app.strips.forEach { $0.filter.set(0.5) }; knob(32, [70])
            return app.strips.allSatisfy { ($0.filter.value > 0.55) == ($0.index == out) }
        }
        let channels = filters(.drums, app.routes[Mixer.routeDrums]) && app.instruments.allSatisfy { filters(.instrument($0.index), $0.out) }
            && app.inputs.allSatisfy { filters(.input($0.index), $0.out) }
        pads.go(to: .drums); pads.go(to: .instrument(0)); pads.go(to: .loops)
        let stays = pads.param(ofKnob: PadsModel.channelFilter) === app.strip(at: app.instruments[0].out)?.filter
        pads.go(to: .instrument(0))
        let mine3 = app.strip(at: app.instruments[0].out)!.filter
        mine3.set(0.53); knob(32, [70]); mine3.set(0.53); knob(32, [60]); let middle = mine3.value == 0.5
        knob(32, [50]); let onward = mine3.value < 0.45
        for (s, v) in zip(app.strips, kept) { s.filter.set(v); s.filter.handAt = 0 }
        pads.go(to: .drums)
        let kitOut = app.strip(at: app.routes[Mixer.routeDrums])!
        let column = pads.param(ofKnob: "hand.3") === kitOut.lo && pads.param(ofKnob: "hand.4") === kitOut.mid
            && pads.param(ofKnob: "hand.2") === kitOut.hi && pads.param(ofKnob: "hand.1") === kitOut.fader
        pads.go(to: .instrument(0))
        check("pads: on the drums low, mid and high stand in a column", column, "LOW, MID, HIGH, LEVEL: \(column)")
        check("pads: knob 3 filters the channel", moved && channels && stays && middle && onward,
              "eski kurulum: \(moved), her kaynak kendi kanalı: \(channels), LOOPS'ta kalır: \(stays), ortada durur: \(middle), sonra geçer: \(onward)")
        rateKnob.set(was.0); cutoff.set(was.1); rateKnob.handAt = 0; cutoff.handAt = 0

        // Two fingers on the crossfader: slow is fine, quick goes further, letting go stops it, and the middle holds.
        let cross = app.crossfader, had = (cross.value, cross.frame)
        cross.frame = CGRect(x: 60000, y: 60000, width: 300, height: 26)
        func pull(_ d: CGFloat, _ times: Int, coasting: Bool = false) { for _ in 0..<times { Keys.turn(at: CGPoint(x: 60100, y: 60010), dx: d, dy: 0, precise: true, natural: true, fine: false, coasting: coasting) } }
        cross.set(0.2); pull(2, 50); let calm = abs(cross.value - 0.3) < 0.002
        pull(20, 5, coasting: true); let quietly = abs(cross.value - 0.3) < 0.002
        pull(30, 3); let centre = cross.value == 0.5
        pull(5, 2); let holds = cross.value == 0.5
        pull(30, 7); let across = cross.value == 1
        cross.set(had.0); cross.frame = had.1; cross.handAt = 0
        check("crossfader under two fingers", calm && quietly && centre && holds && across, "yavaş \(calm), bırakınca durur \(quietly), ortada durur \(centre), \(holds), hızlı geçer \(across)")

        // Three buttons in a row, a knob under the middle one.
        let ids = (0..<4).map { _ in UUID() }
        var pressed = 0
        let t = Trigger("test.walk", "TEST", .pads, down: { pressed += 1 })
        let p = Param("test.walkKnob", "TEST", .pads, 0.5) { _ in }
        walk.area = CGSize(width: 40000, height: 40000)
        let far: CGFloat = 30000
        for i in 0..<3 { walk.place(ids[i], CGRect(x: far + CGFloat(i) * 60, y: far, width: 50, height: 30), .press(t)) }
        walk.place(ids[3], CGRect(x: far + 60, y: far + 60, width: 50, height: 50), .turn(p))
        let row = (0..<4).map { (id: ids[$0], frame: $0 == 3 ? CGRect(x: far + 60, y: far + 60, width: 50, height: 50) : CGRect(x: far + CGFloat($0) * 60, y: far, width: 50, height: 30)) }
        // They are one block, read row by row; another block lies under it.
        let other = UUID(), box = CGRect(x: far - 10, y: far - 10, width: 200, height: 140), under = CGRect(x: far - 10, y: far + 200, width: 200, height: 60)
        walk.place(other, CGRect(x: far, y: far + 210, width: 50, height: 30), .press(t))
        walk.blocks = [("UNDER", under), ("ROW", box)]
        let next = walk.zones.filter { $0.name != "SCREEN" && $0.name != "TOP BAR" }.map { $0.controls.map(\.id) } == [row.map(\.id), [other]]
        walk.start(at: ids[2]); walk.move(down: 1); let toOther = walk.zone.name == "UNDER"
        walk.move(down: 1); let ends = walk.zone.name == "UNDER" || walk.zone.name == "SCREEN"
        walk.start(at: other); walk.move(down: -1); let back = walk.zone.name == "ROW" && walk.shown == row[2].frame
        walk.move(across: 1); walk.move(across: 1); let stops = walk.shown == row[3].frame
        check("Walk from block to block", toOther && ends && back && stops, "alta \(toOther), sonda \(ends), kaldığı yere \(back), blok sonunda durur \(stops)")
        walk.start(at: ids[0])
        knob(36, [60, 62]); key(0.03); let press = pressed == 1 && !pads.repeatOn
        knob(36, [64, 66]); key(0.03); let held = walk.holding
        knob(36, [68]); let turned = p.value > 0.5
        key(0.03); let letGo = !walk.holding
        knob(37, [70]); key(0.03); let again = walk.holding; key(0.6)
        let reset = p.value == 0.5 && walk.holding; key(0.03)
        let gone = again && reset && !walk.holding && walk.walking && pressed == 1     // held, the key puts a knob back to its default
        walk.hide()
        walk.blocks = nil; walk.remove(other)
        for id in ids { walk.remove(id) }
        walk.area = nil

        // With no frame up the key is REPEAT, and held it is the ARP.
        app.setArp(false)
        key(0.03); let rep = pads.repeatOn
        key(0.6); let arpOn = synth.arp.isOn && pads.repeatOn
        Registry.shared.remove(prefix: "test.walk")
        midi.setBindings(before); app.setArp(arp.0); synth.setArp(mode: arp.2, rate: arp.1)
        pads.notePattern = pattern; pads.setRepeat(on: on, rate: rate); pads.noteGate = gate; pads.mode = mode
        check("Walk and list knobs", renewed && left && faster && end && slow && longer && sound && arpSpeed && way && next && press && held && turned && letGo && gone && rep && arpOn,
              "renewed: \(renewed), own setup left: \(left), speed: \(faster)/\(end)/\(slow), gate: \(longer), cutoff and rate: \(sound), arp: \(arpSpeed)/\(way), next: \(next), press: \(press), knob: \(held)/\(turned)/\(letGo), away: \(gone), key: \(rep)/\(arpOn)")
    }

    /// The SMC-PAD's map says what the device does. The names below are the layout as agreed with the player: when this
    /// check fails because the layout was changed on purpose, change them here, and with them the README's table of the
    /// SMC-PAD and the player's own map page (build/pad-haritasi/index.html), which are written by hand.
    private static func padMap() {
        let app = AppModel.shared, midi = app.midi, pads = app.pads, map = PadMapModel.shared
        let before = midi.bindings, target = pads.target
        midi.setUpSMCPad()
        let ends = ["CONTROL", "BLOCK"], second = ["LEVEL", "LFO RATE", "ATTACK", "LFO→CUT", "ARP WAY", "GATE"] + ends
        let agreed: [(PadsModel.Target, [String], [String])] = [
            (.drums, ["REPEAT", "LOW", "FILTER", "MID", "LEVEL", "HIGH"] + ends, ["LEVEL", "–", "–", "–", "ARP WAY", "GATE"] + ends),
            (.instrument(0), ["REPEAT", "ENV", "FILTER", "RELEASE", "CUTOFF", "RESO"] + ends, second),
            (.input(0), ["LOOP", "COMP", "FILTER", "DRIVE", "TONE", "TRIM"] + ends, ["LEVEL", "GATE", "–", "–", "ARP WAY", "GATE"] + ends),
            (.instrument(0), ["REPEAT", "ENV", "FILTER", "RELEASE", "CUTOFF", "RESO"] + ends, second),
            (.loops, ["REPEAT", "ENV", "FILTER", "RELEASE", "CUTOFF", "RESO"] + ends, second),
            (.fx, ["REPEAT", "FX 3", "FILTER", "FX 4", "FX 1", "FX 2"] + ends, second),
        ]
        var wrong: [String] = [], still: [String] = []
        for (t, one, two) in agreed {
            pads.go(to: t)
            for (bank, names) in [one, two].enumerated() {
                let said = (0..<8).map { PadMapModel.knob($0, bank: bank, app: app) }
                if said.map(\.name) != names { wrong.append("\(pads.name(of: t)) \(bank + 1): \(said.map(\.name))") }
                // And the device does what the map says: turning the knob moves that very control.
                for (i, k) in said.enumerated() {
                    guard let p = k.param else { continue }
                    let was = p.value
                    p.set(0.6); midi.handle(status: 0xB0, d1: 30 + bank * 8 + i, d2: 60); RunLoop.main.run(until: Date().addingTimeInterval(0.004))
                    p.set(0.6); midi.handle(status: 0xB0, d1: 30 + bank * 8 + i, d2: 80); RunLoop.main.run(until: Date().addingTimeInterval(0.004))
                    if p.value < 0.65 { still.append("\(pads.name(of: t)) \(bank + 1).\(i + 1) \(k.name)") }
                    p.set(was); p.handAt = 0
                }
            }
        }
        check("pad map: the knobs' names are the agreed ones", wrong.isEmpty, wrong.isEmpty ? "" : "\(wrong). Changed on purpose? Then change this list, the README's SMC-PAD table and the web map too")
        check("pad map: each knob turns what the map says", still.isEmpty, "\(still)")
        // Every connection has its place on the drawing, once, and every place that sends something is connected.
        let places = MIDIManager.smcPad.compactMap { b in PadMapModel.control(b.kind, b.channel, b.number).map { "\($0.control) \($0.bank)" } }
        let keys = ["<": "pad.prevKey", ">": "pad.nextKey", "▶": "seq.play", "❚❚": "seq.stop", "●": "seq.rec", "NOTE REPEAT": "pad.act"]
        let named = PadMapModel.keys.filter { $0.cc != nil }.allSatisfy { k in MIDIManager.smcPad.contains { $0.kind == .cc && $0.number == k.cc && $0.target == keys[k.name] } }
        check("pad map: every connection is drawn", places.count == MIDIManager.smcPad.count && Set(places).count == places.count && places.count == 32 + 16 + 6 && named,
              "\(places.count) of \(MIDIManager.smcPad.count), keys \(named)")
        // Taught otherwise by hand, the map follows.
        pads.go(to: .drums)
        midi.setBindings(midi.bindings.map { b in var b = b; if b.kind == .cc, b.number == 34 { b.target = "master.volume" }; return b })
        let other = PadMapModel.knob(4, bank: 0, app: app).param === Registry.shared.params["master.volume"]
        midi.setUpSMCPad()
        // A step goes on when its control is touched, a knob's many numbers are one touch, and the banks follow the hand.
        func touch(_ kind: MIDIBinding.Kind, _ number: Int) { map.heard(MIDIBinding(kind: kind, channel: kind == .note ? 9 : 0, number: number, target: ""), down: true) }
        map.begin(4); touch(.cc, 27); let waits = map.step == 0
        touch(.cc, 24); let on = map.step == 1
        for _ in 0..<9 { touch(.cc, 30) }; let once = map.step == 2
        touch(.note, 40); touch(.cc, 26); let done = map.job == nil
        touch(.cc, 39); touch(.note, 53); let banks = map.knobBank == 1 && map.padBank == 1 && map.shown == .pad(1)
        map.knobBank = 0; map.padBank = 0; map.shown = .knob(4)
        check("pad map: follows the hand", other && waits && on && once && done && banks, "taught \(other), waits \(waits), on \(on), once \(once), done \(done), banks \(banks)")
        midi.setBindings(before); pads.go(to: target)
    }

    private static func smcPad() {
        let app = AppModel.shared, midi = app.midi, pads = app.pads, seq = app.seq
        let before = midi.bindings, mode = pads.mode, latch = pads.latch, recording = seq.recording
        func wait(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
        func key(_ number: Int, hold: Double = 0.03) {
            midi.handle(status: 0xB0, d1: number, d2: 127); wait(hold)
            midi.handle(status: 0xB0, d1: number, d2: 0); wait(0.05)
        }
        func knob(_ number: Int, _ values: [Int]) { for v in values { midi.handle(status: 0xB0, d1: number, d2: v) }; wait(0.05) }
        midi.setBindings([MIDIBinding(kind: .cc, channel: 0, number: 99, target: "master.volume")])
        midi.setUpSMCPad()
        let whole = MIDIManager.smcPad.allSatisfy { b in
            Registry.shared.triggers[b.target] != nil || Registry.shared.params[b.target] != nil || PadsModel.knobTitle(b.target) != nil
        }
        let ids = Set(midi.bindings.map(\.id)).count == midi.bindings.count && midi.bindings.contains { $0.number == 99 }
        pads.go(to: .drums); pads.latch = false; seq.recording = false
        pads.setRunning(false)
        key(29); let rec = seq.recordAt != nil && pads.running; key(29); let recOff = seq.recordAt == nil && !seq.recording && pads.running
        key(27); let goes = pads.running
        key(29); key(28); let stops = !pads.running && !seq.recording && seq.recordAt == nil
        key(27); let starts = pads.running; key(28)
        key(26); let next = pads.target == .instrument(0); key(25); let back = pads.target == .drums
        key(26); key(25, hold: 0.6); let loops = pads.target == .loops && !pads.latch
        key(25, hold: 0.6); let home = pads.target == .instrument(0)
        let latched = pads.latch
        key(26, hold: 0.6); let held = pads.latch != latched && pads.target == .instrument(0)
        key(26, hold: 0.6)
        // Knob 5 goes with the hand and does not jump: the first message only says where it stands.
        let cutoff = app.synth.knobs["cutoff"]!, cutoffWas = cutoff.value
        cutoff.set(0.5)
        knob(34, [90]); let still = abs(cutoff.value - 0.5) < 0.001
        knob(34, [91, 92, 93]); let turned = abs(cutoff.value - (0.5 + 3 / 127)) < 0.001
        knob(34, [127]); let top = cutoff.value == 1
        pads.go(to: .drums)
        let level = app.strip(at: app.routes[Mixer.routeDrums])!.fader, levelWas = level.value
        level.set(0.5)
        knob(34, [120, 117]); let drums = level.value < 0.5 && cutoff.value == 1
        level.set(levelWas); cutoff.set(cutoffWas)
        // The second pad bank is the drums even while the pads play the synth.
        pads.go(to: .instrument(0))
        let hits = pads.drums.hits[0]
        midi.handle(status: 0x99, d1: 52, d2: 100); wait(0.03)
        let l = UnsafeMutablePointer<Float>.allocate(capacity: 512), r = UnsafeMutablePointer<Float>.allocate(capacity: 512)
        defer { l.deallocate(); r.deallocate() }
        for _ in 0..<4 { app.mixer.render(128, l, r, cueL: nil, cueR: nil) }
        midi.handle(status: 0x89, d1: 52, d2: 64); wait(0.03)
        let bank = pads.drums.hits[0] > hits && !app.synth.engine.isNoteActive(52)
        level.handAt = 0; cutoff.handAt = 0     // a script keeps off a control for a moment after a hand
        midi.setBindings(before); pads.latch = false; pads.mode = mode; pads.latch = latch; seq.recording = recording
        check("SMC-PAD setup", whole && ids && rec && recOff && goes && stops && starts && next && back && loops && home && held && still && turned && top && drums && bank,
              "targets: \(whole), kept others: \(ids), rec: \(rec)/\(recOff), play/stop: \(goes)/\(stops)/\(starts), next/prev: \(next)/\(back), loops: \(loops)/\(home), latch by holding: \(held), knob: still \(still), turned \(turned), end \(top), follows to drums \(drums), bank 2 drums: \(bank)")
    }

    /// What counts as something to save, what a project brings and what stays the performer's, and what a start opens.
    private static func projects() {
        let app = AppModel.shared, seq = app.seq, drums = app.pads.drums
        let was = app.sessionNow(), music = Projects.music(was)
        let edit = seq.edit, mode = app.pads.mode, bindings = app.midi.bindings
        // Looking around and giving a key to a device is nothing to save; a hit, a knob and the tempo are.
        app.pads.mode = mode == .fx ? .drum : .fx
        app.midi.setBindings(bindings + [MIDIBinding(kind: .cc, channel: 0, number: 99, target: "seq.play")])
        let quiet = Projects.music(app.sessionNow()) == music
        app.pads.mode = mode; app.midi.setBindings(bindings)
        let old = drums.step(edit, 3, 7)
        drums.setStep(edit, 3, 7, 99); let hit = Projects.music(app.sessionNow()) != music; drums.setStep(edit, 3, 7, old)
        let level = app.master.value
        app.master.set(level > 0.5 ? 0.3 : 0.7); let knob = Projects.music(app.sessionNow()) != music; app.master.set(level)
        let bpm = app.manualBPM
        app.setManualBPM(bpm + 3); let tempo = Projects.music(app.sessionNow()) != music; app.setManualBPM(bpm)
        let back = Projects.music(app.sessionNow()) == music
        check("project: what is a change", quiet && hit && knob && tempo && back, "looking around \(!quiet), hit \(hit), knob \(knob), tempo \(tempo), put back \(back)")

        var mine = Session(), theirs = was
        mine.midi = [MIDIBinding(kind: .cc, channel: 0, number: 27, target: "seq.play")]; mine.buffer = 256; mine.outputUID = "card"
        mine.padSetup = PadsModel.Setup(); mine.padSetup?.drumForce = 0.6
        theirs.buffer = 512; theirs.outputUID = "other"; theirs.bpm = 97
        let joined = Projects.joined(theirs, settings: mine)
        check("project: the settings stay the performer's", joined.midi.count == 1 && joined.buffer == 256 && joined.outputUID == "card" && joined.bpm == 97
              && joined.padSetup?.drumForce == 0.6 && Projects.music(joined) == Projects.music(theirs), "buffer \(joined.buffer), bpm \(joined.bpm ?? 0)")

        func plug(_ keys: [String], _ gain: Double) -> [SavedPlugin] {
            // The same settings with their keys written in the order given.
            let xml = "<plist version=\"1.0\"><dict>" + keys.map { "<key>\($0)</key><real>\($0 == "b" ? gain : 1)</real>" }.joined() + "</dict></plist>"
            return [SavedPlugin(slot: "a", type: 1, subtype: 2, manufacturer: 3, name: "X", state: Data(xml.utf8), enabled: true, format: nil, path: nil, uid: nil, sound: nil, gain: nil)]
        }
        let one = Projects.settings(of: plug(["a", "b", "c"], 0.5))
        check("project: a plug-in's settings", one == Projects.settings(of: plug(["c", "b", "a"], 0.5)) && one != Projects.settings(of: plug(["a", "b", "c"], 0.6)), "another order is the same, another value is not")

        typealias S = Projects.State
        let starts: [(S?, Bool, Projects.Start)] = [
            (nil, false, .clean), (nil, true, .first), (S(project: "A"), true, .clean), (S(project: "A", running: true), true, .clean),
            (S(project: "A", running: true, changed: true), true, .recover), (S(next: "B"), true, .open("B")), (S(running: true, changed: true, next: ""), true, .clean)]
        check("project: what a start opens", starts.allSatisfy { Projects.start($0.0, hasSession: $0.1) == $0.2 }, starts.map { "\(Projects.start($0.0, hasSession: $0.1))" }.joined(separator: ", "))
        check("project: names", Projects.safe(" ../a/b:c ") == "-a-b-c" && Projects.free("Night", among: ["night", "Night 2"]) == "Night 3" && Projects.free("Day", among: ["Night"]) == "Day",
              Projects.safe(" ../a/b:c "))
    }

    /// A guitar from the pad: > reaches the input, REC counts in and records its loop, again lays on top, held empties,
    /// PLAY held brings back; and the feel of the pads.
    private static func padInput(to: (Double) -> Void, holdKey: (Int, Double) -> Void, wait: (Double) -> Void, peak: () -> Float) {
        let app = AppModel.shared, pads = app.pads, seq = app.seq, mixer = app.mixer, midi = app.midi, input = app.inputs[0]
        let bindings = midi.bindings, bars = input.loopBars, gate = input.gate.value, live = mixer.inputLive, force = pads.drumForce, noteForce = pads.noteForce
        midi.handle(status: 0xBF, d1: 127, d2: 0); wait(0.05)
        midi.setUpSMCPad(); pads.stopAll(); to(16.1); pads.stopAll()
        pads.go(to: .drums); seq.select(0)
        for pad in 0..<16 { for step in 0..<64 { pads.drums.setStep(0, pad, step, 0) } }
        input.clearLoop(); input.loopBars = 1; input.gate.set(0); input.strip.monitor = false
        var steps = 0
        while pads.target != .input(0), steps < 12 { holdKey(26, 0.03); steps += 1 }
        let reached = pads.target == .input(0) && pads.mode == .drum && steps == app.instruments.count + 1
        // Knob 1 is the length, knob 5 the input's tone.
        for v in [10, 16, 22, 28] { midi.handle(status: 0xB0, d1: 30, d2: v) }
        wait(0.05); let longer = input.loopBars > 1; input.loopBars = 1
        let knob = pads.param(ofKnob: "hand.1") === input.tone && pads.param(ofKnob: "hand.4") === input.drive
        for i in 0..<128 { mixer.input(channel: 0)[i] = 0.5 * sinf(2 * .pi * Float(i) / 128) }
        mixer.inputLive = true
        func at(_ beat: Double) { to(beat); input.refreshLoop() }
        holdKey(29, 0.05)
        at(14); let counts = input.loop.phase == .armed && seq.recordSign(at: 14.2)?.text == "REC IN 2" && seq.recordAt == nil && !input.hasLoop
        at(18); let runs = input.loop.phase == .recording && seq.recordSign(at: 18)?.text == "REC" && seq.recordLight(half: false) && peak() < 0.001
        at(20.1); mixer.inputLive = false; at(21)
        at(23); let sounds = input.hasLoop && input.loop.phase == .idle && peak() > 0.02, first = peak()
        check("device: an input's loop from the pad", reached && longer && knob && counts && runs && sounds,
              "reached \(reached), bars \(longer), knobs \(knob), counted in \(counts), recorded with MONITOR off \(runs), sounds \(sounds) \(String(format: "%.3f", first))")
        mixer.inputLive = true
        holdKey(29, 0.05); at(24); let over = input.loop.phase == .overdub && seq.recordSign(at: 24)?.text == "OVERDUB"
        at(28.1); holdKey(29, 0.05); mixer.inputLive = false; at(29); at(31)
        let louder = input.loop.phase == .idle && peak() > first * 1.5
        holdKey(27, 0.75); at(32); at(34); let undone = input.hasLoop && abs(peak() - first) < first * 0.1
        holdKey(29, 0.85); at(35); at(36.5); let emptied = !input.hasLoop && input.loop.phase == .idle && seq.running && peak() < 0.001
        holdKey(27, 0.75); at(38); at(40); let back = input.hasLoop && abs(peak() - first) < first * 0.1
        check("device: an input's loop: on top, undone, emptied, brought back", over && louder && undone && emptied && back,
              "overdub \(over), louder \(louder), undone \(undone), emptied \(emptied), back \(back)")
        holdKey(25, 0.03); let left = !pads.target.isInput; pads.go(to: .input(0)); pads.go(to: .drums)
        check("pads: to an input and away", left && pads.target == .drums && pads.inputInHand == nil && PadsModel.scales.dropFirst(7).first.map { $0.name == "Lydian" && $0.steps == [0, 2, 4, 6, 7, 9, 11] } == true, "\(pads.target)")
        memset(mixer.input(channel: 0), 0, 128 * 4); mixer.inputLive = live
        pads.stopAll(); to(16.1); pads.stopAll(); input.clearLoop(); input.loopBars = bars; input.gate.set(gate)
        // Eight soft blows and eight hard ones; the range between them is then the whole range.
        let feel = midi.feel
        func blow(_ v: Int) -> Float { midi.handle(status: 0x99, d1: 36, d2: v); wait(0.02); let hit = pads.lastHit[0]; midi.handle(status: 0x89, d1: 36, d2: 0); wait(0.01); return hit }
        midi.feel = nil; pads.drumForce = 1
        let level = pads.drumLevel[0]; pads.drumLevel[0] = 1
        let raw = blow(58)
        pads.drumForce = 0.5; midi.calibrate()
        for i in 0..<8 { _ = blow(38 + i % 3) }
        for i in 0..<8 { _ = blow(98 + i % 5) }
        let fitted = midi.blows == nil && midi.feel == MIDIManager.Feel(low: 39, high: 100, curve: 1) && pads.drumForce == 1
        let soft = blow(36), middle = blow(70), hard = blow(110)
        midi.feel?.curve = 0; let light = blow(70)
        check("device: the pads fitted to the hand", abs(raw - 58 / 127) < 0.01 && fitted && abs(soft - 0.2) < 0.01 && middle > 0.55 && middle < 0.65 && hard == 1 && light > middle + 0.08,
              "as sent \(raw), fitted \(fitted) \(String(describing: midi.feel)), soft \(soft), middle \(middle), hard \(hard), light \(light)")
        pads.drumLevel[0] = level; midi.feel = feel; pads.drumForce = force; pads.noteForce = noteForce
        midi.forgetLights(); midi.setBindings(bindings)
    }

    /// The REC key as a performer uses it: counted in, once round an empty pattern, then on top of what is there; and
    /// what the lights of a device are told meanwhile.
    private static func recordFlow() {
        let app = AppModel.shared, pads = app.pads, seq = app.seq, drums = pads.drums, mixer = app.mixer, midi = app.midi
        let state = seq.state, mode = pads.mode, click = seq.click, bpm = mixer.manualBPM
        let l = UnsafeMutablePointer<Float>.allocate(capacity: 512), r = UnsafeMutablePointer<Float>.allocate(capacity: 512)
        defer { l.deallocate(); r.deallocate() }
        var peak: Float = 0
        func to(_ beat: Double) {
            peak = 0
            for _ in 0..<200_000 where mixer.transportReset || mixer.transport < beat {
                mixer.render(128, l, r, cueL: nil, cueR: nil); seq.tick()
                for i in 0..<128 { peak = max(peak, abs(l[i])) }
            }
        }
        func hits(_ pad: Int) -> [Int] { (0..<seq.steps(0)).filter { drums.step(0, pad, $0) > 0 } }
        pads.stopAll(); pads.go(to: .drums); seq.select(0); seq.setDrumBars(1); seq.click = true
        for pad in 0..<16 { for step in 0..<64 { drums.setStep(0, pad, step, 0) } }
        for lane in 0..<seq.laneInstruments.count { seq.setLaneOn(lane, false) }
        to(mixer.transport + 2)

        // Standing still: four beats are counted in with a click, and nothing is written yet.
        seq.recordPressed()
        seq.click = false; let silent = mixer.clickTo == -Double.infinity; seq.click = true
        to(12.5)
        let sign = seq.recordSign(at: 60.1), signDark = seq.recordSign(at: 60.7)
        let blinks = sign?.text == "REC IN 4" && sign?.light == 1 && (signDark?.light ?? 1) < 0.5
        let clicked = peak > 0.05, waits = seq.recordAt == 64 && !seq.recording && seq.recordCount == 4
        seq.padPlayed(3, velocity: 0.8)
        let early = hits(3).isEmpty
        // A hair ahead of the first beat still belongs to it.
        to(15.93); seq.padPlayed(0, velocity: 0.8)
        to(16.3); let began = seq.recording && seq.recordEnd == 80
        let lit = seq.recordSign(at: 16.7)?.light == 1 && abs((seq.recordSign(at: 18)?.done ?? 0) - 0.5) < 0.01
        to(18.02); seq.padPlayed(4, velocity: 0.8)
        // Once round it ends by itself and the pattern plays on.
        to(20.1)
        let ended = !seq.recording && seq.recordAt == nil && seq.running
        let written = hits(0) == [0] && hits(4) == [8]
        let kick = drums.hits[0]
        to(24.5); let plays = drums.hits[0] - kick == 1
        check("record: counted in, once round", blinks && lit && silent && clicked && waits && early && began && ended && written && plays,
              "sign blinks \(blinks) then stays lit \(lit), silent with CLICK off \(silent), click \(clicked), waits \(waits), early left out \(early), began \(began), ended \(ended), kick \(hits(0)) snare \(hits(4)), plays \(plays)")

        // Running and with something in it: from the next bar, on top, until the key is pressed again; one UNDO takes it back.
        seq.recordPressed()
        let next = seq.recordAt == 112 && seq.recordEnd == nil
        to(28.52); seq.padPlayed(14, velocity: 0.8)
        to(33); let stays = seq.recording
        seq.recordPressed()
        let over = !seq.recording && hits(14) == [2] && hits(0) == [0]
        seq.undo()
        check("record: on top, and undo", next && stays && over && hits(14).isEmpty && hits(0) == [0], "next bar \(next), stays \(stays), written \(over), after undo \(hits(14)) \(hits(0))")

        // An empty round does not end the recording: it goes on until something was played, then ends with that round.
        // And what was recorded is still there after another, empty take and a stop from the screen.
        for pad in 0..<16 { for step in 0..<64 { drums.setStep(0, pad, step, 0) } }
        seq.recordPressed()
        let first = Double(seq.recordAt ?? 0) / 4
        to(first + 4.5); let goesOn = seq.recording
        to(first + 5.02); seq.padPlayed(0, velocity: 0.3)
        to(first + 8.2); let done = !seq.recording && hits(0) == [4]
        seq.recordPressed(); seq.recordPressed(); seq.recordPressed()
        to(first + 16.2); pads.setRunning(false)
        let kept = seq.state.drums[0].count == 3
        check("record: waits for the hand, and is kept", goesOn && done && kept, "goes on \(goesOn), ended with the round \(done), kept \(kept)")
        drums.setStep(0, 0, 4, 0); drums.setStep(0, 0, 0, 100)
        pads.setRunning(true)
        to(mixer.transport + 1)

        // A chord held to the end of the recording is written to the end.
        pads.go(to: .instrument(0))
        let lane = seq.ensureLane(for: 0), was = seq.notes(ofLane: lane)
        seq.selectLane(lane); seq.setLaneBars(1); seq.clearNotes(seq.noteEdit)
        seq.recordPressed()
        let at = Double(seq.recordAt ?? 0) / 4
        to(at + 1.02); seq.noteDown(60, velocity: 0.8, instrument: 0)
        to(at + 4.2)
        let chord = seq.notes(ofLane: lane).first { $0.note == 60 }
        check("record: a held note at the end", !seq.recording && chord?.step == 4 && chord?.length == 12, "step \(chord?.step ?? -1), length \(chord?.length ?? -1), was \(was.count)")

        // A track that is switched off is switched on by recording on it, and what was recorded is heard.
        pads.go(to: .drums)
        seq.setDrumsOn(false); seq.setLaneOn(lane, false)
        for pad in 0..<16 { for step in 0..<64 { drums.setStep(0, pad, step, 0) } }
        seq.recordPressed()
        let from = Double(seq.recordAt ?? 0) / 4
        to(from + 1.02); seq.padPlayed(0, velocity: 0.8)
        to(from + 4.2)
        let struck = drums.hits[0]
        to(from + 5.3)
        let sounds = drums.hits[0] - struck == 1, others = seq.laneOn[lane] == false
        pads.go(to: .instrument(0)); seq.recordPressed()
        let laneToo = seq.laneOn[lane]
        seq.recordPressed()
        check("record: a track that is off", seq.drumsOn && sounds && others && laneToo, "drums on \(seq.drumsOn), heard \(sounds), other tracks left alone \(others), lane on \(laneToo)")
        drums.setStep(0, 0, 4, 0); drums.setStep(0, 0, 0, 100)

        // PLAY starts at the top, first step included.
        pads.stopAll()
        let before = drums.hits[0]
        seq.start(); to(16.2)
        let top = drums.hits[0] - before == 1
        pads.stopAll()
        check("play: from the top", top && !seq.running, "kicks \(drums.hits[0] - before) (expected 1), drums on \(seq.drumsOn), written \(hits(0)), pattern \(drums.pattern), at \(mixer.transport)")

        // A key set to stay lit sends "on" with one press and "off" with the next: each is a press.
        midi.forgetLights()
        let bindings = midi.bindings
        var sent: [[UInt8]] = []
        midi.sendOut = { sent.append($0) }
        midi.setUpSMCPad()
        func wait(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
        midi.handle(status: 0xB0, d1: 29, d2: 127); wait(1.6)
        let on = seq.recordAt != nil
        midi.sendLights(); let told = sent.contains([0xB0, 29, 127])
        midi.handle(status: 0xB0, d1: 29, d2: 0); wait(0.05)
        let off = seq.recordAt == nil && !seq.recording
        midi.sendLights(); let dark = sent.last == [0xB0, 29, 0]
        // The light script asks: every light is told once, then only what changes.
        pads.stopAll(); pads.go(to: .drums)
        midi.handle(status: 0xBF, d1: 127, d2: 1); wait(0.05); sent = []
        midi.sendLights(); midi.sendLights()
        let all = sent.filter { $0[0] == 0xBF && $0[1] < 16 }.count
        wait(1.2); sent = []; midi.sendLights(); midi.sendLights(); sent = []
        midi.sendLights(); midi.sendLights(); let quiet = sent.isEmpty
        drums.hit(5, velocity: 1); mixer.render(128, l, r, cueL: nil, cueR: nil)
        midi.sendLights(); midi.sendLights()
        let flash = sent.contains { $0[0] == 0xBF && $0[1] == 5 && $0[2] & 64 != 0 }
        check("device: record key and lights", on && told && off && dark && all == 16 && quiet && flash,
              "lit key on/off \(on)/\(off), told \(told)/\(dark), all pads \(all), quiet \(quiet), a drum lights its pad \(flash)")
        midi.forgetLights()
        // By cable and Bluetooth at once: the copy is left out, two presses of one source are not.
        let press: UInt32 = 0xB01D7F
        let one = !midi.cameTwice(press, from: 1, at: 100) && midi.cameTwice(press, from: 2, at: 100.02)
        let two = !midi.cameTwice(press, from: 1, at: 100.05) && !midi.cameTwice(press, from: 1, at: 100.07) && !midi.cameTwice(press, from: 2, at: 101)
        // The SMC-PAD as measured: two ports of its cable and Bluetooth, nine milliseconds apart. One press is one press.
        pads.stopAll()
        let mark = "test \(UUID().uuidString)"
        Log.write(mark)
        func threeWays(_ value: UInt32, _ at: Double) {
            for (source, late) in [(1, 0.0), (2, 0.0), (3, 0.009)] where !midi.cameTwice(0xB01D00 | value, from: source, at: at + late) {
                midi.handle(status: 0xB0, d1: 29, d2: Int(value))
            }
        }
        threeWays(127, 200); wait(0.6)
        let counts = seq.recordAt != nil && seq.running
        threeWays(0, 204); wait(0.05)
        let ends = seq.recordAt == nil && !seq.recording
        check("device: three ways at once", one && two && counts && ends, "copy left out \(one), presses kept \(two), counts in \(counts), second press ends it \(ends)")
        // The stop key set to stay lit: "off" is a press too.
        midi.handle(status: 0xB0, d1: 28, d2: 127); wait(0.6)
        seq.start(); midi.handle(status: 0xB0, d1: 28, d2: 0); wait(0.05)
        check("device: a stop key that stays lit", !seq.running, "stopped \(!seq.running)")
        midi.handle(status: 0xB0, d1: 27, d2: 127); wait(0.7)
        let plays1 = seq.running; pads.stopAll()
        midi.handle(status: 0xB0, d1: 27, d2: 0); wait(0.05)
        check("device: a play key that stays lit", plays1 && seq.running, "first press \(plays1), second \(seq.running)")
        pads.stopAll()
        to(16.5)     // the start that was asked for is carried out before the next test
        Log.flush()
        let log = (try? String(contentsOf: Log.file, encoding: .utf8)).flatMap { $0.components(separatedBy: mark).last } ?? ""
        let lines = log.components(separatedBy: "\n")
        check("log", lines.filter { $0.contains("CC 29 = 127") && $0.contains("seq.rec") }.count == 1 && log.contains("rec   waits for step") && log.contains("REC pressed again") && log.contains("seq   stops"),
              "\(lines.count) lines")
        midi.sendOut = nil
        midi.setBindings(bindings)
        // The REC key held empties the pattern of what the pads play, and PLAY held brings it back, from a standstill too.
        // The light script goes on saying it is there, as on the device: on a slow Mac this takes longer than one word lasts.
        func there() { midi.handle(status: 0xBF, d1: 127, d2: 0) }
        func holdKey(_ number: Int, _ seconds: Double) {
            there()
            midi.handle(status: 0xB0, d1: number, d2: 127); wait(seconds)
            midi.handle(status: 0xB0, d1: number, d2: 0); wait(0.05)
        }
        midi.handle(status: 0xBF, d1: 127, d2: 0); wait(0.05)
        midi.setUpSMCPad(); pads.stopAll(); pads.go(to: .drums); seq.setLaneBars(1)
        for step in 0..<64 { drums.setStep(0, 0, step, step == 0 || step == 8 ? 100 : 0) }
        seq.selectLane(lane); _ = seq.addNote(note: 60, step: 2, length: 2)
        pads.go(to: .drums)     // the page took the pads with it
        holdKey(29, 0.85)
        let emptied = hits(0).isEmpty && !seq.running && seq.recordAt == nil && !seq.recording, others2 = !seq.notes(ofLane: lane).isEmpty
        let says = seq.recordSign(at: 0)?.text == "CLEARED"
        holdKey(27, 0.75)
        let back = hits(0) == [0, 8] && seq.running
        pads.go(to: .instrument(0)); holdKey(29, 0.85)
        let laneOnly = seq.notes(ofLane: lane).isEmpty && hits(0) == [0, 8] && seq.running && !seq.recording
        // A pad struck while the key is held loses its own sound only, on either bank, and says nothing.
        func holdAnd(_ note: Int) {
            there()
            midi.handle(status: 0xB0, d1: 29, d2: 127); wait(0.55)
            midi.handle(status: 0x99, d1: note, d2: 100); wait(0.05); midi.handle(status: 0x89, d1: note, d2: 0); wait(0.3)
            midi.handle(status: 0xB0, d1: 29, d2: 0); wait(0.05)
        }
        pads.stopAll(); pads.go(to: .drums)
        for step in 0..<16 { drums.setStep(0, 3, step, step == 4 ? 100 : 0); drums.setStep(0, 4, step, step == 6 ? 100 : 0) }
        pads.setRunning(true)
        let silentHits = drums.hits[3]
        holdAnd(39); let one3 = hits(3).isEmpty && hits(0) == [0, 8] && hits(4) == [6] && seq.running && !seq.recording && seq.recordAt == nil && drums.hits[3] == silentHits
        holdAnd(56); let one4 = hits(4).isEmpty && hits(0) == [0, 8]
        seq.undo(); seq.undo(); let both = hits(3) == [4] && hits(4) == [6]
        for step in 0..<16 { drums.setStep(0, 3, step, 0); drums.setStep(0, 4, step, 0) }
        pads.go(to: .instrument(0)); seq.selectLane(lane); pads.go(to: .instrument(0))
        let low = pads.note(of: 0), high = pads.note(of: 5)
        _ = seq.addNote(note: low, step: 0, length: 2); _ = seq.addNote(note: high, step: 4, length: 2)
        holdAnd(36); let left = seq.notes(ofLane: lane).map(\.note), oneNote = left == [high]
        // The same while the Mac is too busy for the hold's timer to come: the pad is struck before it has run.
        _ = seq.addNote(note: low, step: 0, length: 2)
        there(); midi.handle(status: 0xB0, d1: 29, d2: 127); wait(0.02); Thread.sleep(forTimeInterval: 0.5)
        pads.triggers[0].press(); pads.triggers[0].release(); wait(0.3)
        midi.handle(status: 0xB0, d1: 29, d2: 0); wait(0.05)
        let late = seq.notes(ofLane: lane).map(\.note)
        check("device: REC held on a busy Mac", late == [high] && !seq.erasing, "left \(late) of \(low), \(high)")
        seq.clearLane(lane)
        check("device: REC held and a pad", one3 && one4 && both && oneNote, "one drum \(one3), on the second bank \(one4), brought back \(both), one note \(oneNote): left \(left) of \(low), \(high), scale \(pads.noteScale), pads \(pads.mode) on \(pads.noteTarget)")
        pads.stopAll(); pads.go(to: .loops); holdKey(29, 0.85)
        let safe = hits(0) == [0, 8]
        pads.stopAll(); pads.go(to: .drums); holdKey(29, 0.1)
        let short = seq.recordAt != nil && hits(0) == [0, 8]
        pads.stopAll()
        to(16.5)
        midi.forgetLights()
        midi.setBindings(bindings)
        check("device: REC held empties the pattern", emptied && others2 && says && back && laneOnly && safe && short,
              "drums \(emptied), notes left \(others2), said \(says), brought back \(back), the synth alone \(laneOnly), nothing on LOOPS \(safe), a short press records \(short)")
        padInput(to: to, holdKey: holdKey, wait: wait) { peak }
        seq.click = click; seq.state = state; pads.mode = mode; mixer.manualBPM = bpm
    }

    private static func check(_ name: String, _ ok: Bool, _ detail: String) {
        print("\(ok ? "PASS" : "FAIL")  \(name): \(detail)")
        if !ok { failures += 1 }
    }

    /// The tables the pads, the drums and the arpeggiator are built on, and what a session keeps of them.
    /// These are plain data: a slip here (a row of fifteen steps, a list one shorter than its names, a
    /// session field an older file lacks) shows on stage as a wrong beat or a lost setting.
    private static func tables() {
        // 1. The groove library: every folder and groove named once, every row sixteen steps of x, o or a dot on a real pad.
        var bad: [String] = []
        var total = 0
        if Set(PadsModel.library.map(\.folder)).count != PadsModel.library.count { bad.append("klasör adı yineleniyor") }
        for folder in PadsModel.library {
            if folder.folder.contains("/") || folder.grooves.isEmpty { bad.append(folder.folder) }
            if Set(folder.grooves.map(\.name)).count != folder.grooves.count { bad.append(folder.folder + ": ad yineleniyor") }
            for g in folder.grooves {
                total += 1
                if g.name.contains("/") || g.rows.isEmpty { bad.append(g.name) }
                if Set(g.rows.map(\.pad)).count != g.rows.count { bad.append(g.name + ": aynı ses iki satırda") }
                for row in g.rows where row.pad < 0 || row.pad >= DrumMachine.padCount || row.steps.count != 16 || row.steps.contains(where: { !"xog.".contains($0) }) || !row.steps.contains(where: { $0 != "." }) {
                    bad.append("\(g.name) / \(DrumKit.names[min(15, max(0, row.pad))])")
                }
            }
        }
        check("groove library", bad.isEmpty && total >= 25, "\(PadsModel.library.count) klasör, \(total) yürüyüş; bozuk: \(bad.isEmpty ? "yok" : bad.joined(separator: ", "))")

        // 2. Lists that are read by one another's index.
        let fills = PadsModel.fills.allSatisfy { $0.every > 0 && 16 % $0.every == 0 && $0.at >= 0 && $0.at < $0.every }
        let patterns = PadsModel.patterns.allSatisfy { $0.steps.count == 16 && $0.steps.contains { $0 != nil } && $0.steps.allSatisfy { ($0 ?? 0) >= 0 && ($0 ?? 0) <= 24 } }
        let scales = PadsModel.scales.allSatisfy { !$0.steps.isEmpty && $0.steps.first == 0 && $0.steps == $0.steps.sorted() && Set($0.steps).count == $0.steps.count && ($0.steps.last ?? 12) < 12 }
        let chords = PadsModel.chords.allSatisfy { $0.steps.first == 0 && $0.steps == $0.steps.sorted() }
        let repeats = PadsModel.repeatBeats.count == PadsModel.repeatNames.count && PadsModel.repeatBeats == PadsModel.repeatBeats.sorted(by: >) && PadsModel.repeatBeats.allSatisfy { $0 >= 0.0625 }
        let arp = Synth.arpBeats.count == Synth.arpNames.count && Synth.arpOrder.sorted() == Array(Synth.arpBeats.indices)
            && Synth.arpOrder.map { Synth.arpBeats[$0] } == Synth.arpBeats.sorted(by: >)
        let kitMaps = Mixer.kitNotes.count == 16 && ["Acoustic Kit", "Epic Drums Low", "Epic Drums High", "anything"].allSatisfy { PadsModel.kitNotes(for: $0).count == 16 && PadsModel.kitNotes(for: $0).allSatisfy { $0 > 0 && $0 < 128 } }
        let kits = DrumKit.kits.allSatisfy { $0.pads.count == DrumMachine.padCount && $0.pads.allSatisfy { $0 >= 0 && $0 < DrumKit.variants.count } } && DrumKit.names.count == DrumMachine.padCount
        check("pad and drum tables", fills && patterns && scales && chords && repeats && arp && kitMaps && kits,
              "ritimler \(fills), diziler \(patterns), gamlar \(scales), akorlar \(chords), tekrar \(repeats), arp \(arp), kit notaları \(kitMaps), kitler \(kits)")

        // 3. The balance of every kit: the kick leads, the snare follows, the hats are behind; no drum goes
        // past full scale; and a pad keeps its place whichever kit it is in (the hand drums have their own).
        var order: [String] = [], clipped: [String] = [], drift = 0.0
        var plain = [Double](repeating: 0, count: 16)
        for pad in 0..<16 { plain[pad] = DrumKit.loudness(DrumKit.render(pad, variant: 0, sampleRate: 48_000)) }
        for kit in DrumKit.kits {
            var loud = [Double](repeating: 0, count: 16)
            for pad in 0..<16 {
                let t = DrumKit.render(pad, variant: kit.pads[pad], sampleRate: 48_000)
                loud[pad] = DrumKit.loudness(t)
                if DrumKit.peakDB(t) > 0 { clipped.append("\(kit.name) \(DrumKit.names[pad])") }
                // Hard sits 1.5 dB forward and Short 1 dB back by design; a short sound may fall a little further behind.
                if kit.pads[pad] != 6 { drift = max(drift, abs(loud[pad] - plain[pad]) ) }
            }
            if !(loud[0] > loud[4] && loud[4] > loud[15] && loud[0] > loud[14] && loud[14] > loud[15] - 0.01 && loud[0] > loud[5]) { order.append(kit.name) }
        }
        check("kit balance", order.isEmpty && clipped.isEmpty && drift < 3.5,
              "sıra bozuk: \(order.isEmpty ? "yok" : order.joined(separator: ", ")); tam ölçeği aşan: \(clipped.isEmpty ? "yok" : clipped.joined(separator: ", ")); kitler arası en büyük fark " + String(format: "%.1f dB", drift))

        // 3b. Every drum sounds like what it is called, in every kit: the kicks and basses dark, the toms
        // low, the snare noisy, the cymbals bright; a hat short and its open sister longer, a crash long,
        // a rim a click. And the characters do what their names say: Deep rings longer, Minimal shorter,
        // Bright brighter; the hand drums are skins, the doum darker than the tek.
        var wrong: [String] = []
        var measured: [String: [(bright: Double, length: Double)]] = [:]
        for kit in DrumKit.kits {
            let m = (0..<16).map { pad -> (bright: Double, length: Double) in
                let t = DrumKit.render(pad, variant: kit.pads[pad], sampleRate: 48_000)
                return (DrumKit.brightness(t), DrumKit.length(t))
            }
            measured[kit.name] = m
            func say(_ ok: Bool, _ what: String) { if !ok { wrong.append(kit.name + ": " + what) } }
            for pad in 0..<4 { say(m[pad].bright < 400, DrumKit.names[pad] + " koyu değil") }
            for pad in [8, 9] { say(m[pad].bright < 700, DrumKit.names[pad] + " alçak değil") }
            for pad in [11, 12, 13, 14, 15] { say(m[pad].bright > 15_000, DrumKit.names[pad] + " parlak değil") }
            let hand = kit.pads[4] == 6
            say(hand ? m[4].bright < 1000 : m[4].bright > 10_000, "SNARE " + (hand ? "deri gibi değil" : "telli değil"))
            say(m[15].length < 0.08 && m[14].length > m[15].length * 3, "hi-hat kısa, açık olanı uzun değil")
            say(m[12].length > 0.6 && m[12].length > m[13].length, "CRASH uzun değil")
            say(m[10].length < 0.07, "RIM tık değil")
            say(m[0].length > 0.15 && m[0].length < 0.8 && m[3].length > m[0].length, "KICK ve SUB uzunluğu")
        }
        if let classic = measured["Classic"], let deep = measured["Deep"], let minimal = measured["Minimal"], let bright = measured["Bright"], let ethnic = measured["Ethnic"] {
            if !(deep[0].length > classic[0].length && deep[2].length > classic[2].length) { wrong.append("Deep daha uzun çınlamıyor") }
            if !(0..<16).allSatisfy({ minimal[$0].length <= classic[$0].length + 0.001 }) { wrong.append("Minimal daha kısa değil") }
            if !(bright[4].bright >= classic[4].bright && bright[5].bright > classic[5].bright && bright[10].bright > classic[10].bright) { wrong.append("Bright daha parlak değil") }
            if !(ethnic[8].bright < ethnic[7].bright && ethnic[6].bright < 1000 && ethnic[4].length > 0.3 && ethnic[10].bright > 3000 && ethnic[10].length < 0.1) { wrong.append("el davulları: düm, tek, ka") }
        }
        check("every drum sounds like its name", wrong.isEmpty, wrong.isEmpty ? "\(DrumKit.kits.count) kit, 16 ses: koyu, alçak, telli, parlak, kısa, uzun yerli yerinde" : wrong.joined(separator: "; "))

        // 4. What a session keeps of the pads: a file from before a field existed still reads, with that
        // field at its default; and everything written comes back as it was.
        let empty = try? JSONDecoder().decode(PadsModel.Setup.self, from: Data("{}".utf8))
        let old = try? JSONDecoder().decode(PadsModel.Setup.self, from: Data(#"{"latch":true,"splitFX":false,"follow":false,"notes":[],"chords":[],"noteLevels":[],"drumLevels":[],"tints":[],"memory":{"drums":{"latch":false,"repeatOn":true,"rate":1,"gate":0.5,"root":48,"scale":2}}}"#.utf8))
        var full = PadsModel.Setup()
        full.latch = true; full.gate = 0.75; full.pattern = 3; full.off = [Bool](repeating: false, count: 15) + [true]
        full.grooves = [PadsModel.Groove(name: "a", bars: 2, cells: [[1, 0], [0, 127]], folder: "mine")]
        full.grooveNames = ["House/House 1*", "", "", ""]
        full.snaps = ["inst0": [nil, PadsModel.Snap(latch: true, repeatOn: true, rate: 4, pattern: 2, gate: 0.25, root: 50, scale: 1, pads: [0, 5]), nil, nil]]
        full.memory = ["drums": PadsModel.Memory(latch: false, repeatOn: true, rate: 4, gate: 0.5, root: 48, scale: 2, pattern: 0, v: 2)]
        full.kitInstrument = 3; full.kitSound = "Acoustic Kit"; full.drumForce = 0.6; full.noteForce = 0.7
        let back = (try? JSONEncoder().encode(full)).flatMap { try? JSONDecoder().decode(PadsModel.Setup.self, from: $0) }
        let roundTrip = back?.latch == true && back?.gate == 0.75 && back?.pattern == 3 && back?.off.last == true && back?.grooves.first?.folder == "mine"
            && back?.grooveNames.first == "House/House 1*" && back?.snaps["inst0"]?[1]?.pads == [0, 5] && back?.snaps["inst0"]?[0] == nil
            && back?.memory["drums"]?.v == 2 && back?.kitInstrument == 3 && back?.kitSound == "Acoustic Kit" && back?.drumForce == 0.6
        check("pad setup in a session", empty != nil && empty?.gate == 0.5 && empty?.drumForce == 1 && empty?.kitInstrument == nil
              && old?.latch == true && old?.memory["drums"]?.rate == 1 && old?.memory["drums"]?.v == nil && old?.pattern == 0 && roundTrip,
              "boş dosya okunur: \(empty != nil), eski dosya okunur: \(old?.latch == true), gidiş dönüş: \(roundTrip)")

        // 6. The key wheel and the names the library reads: what decides which tracks are offered as a match.
        let wheel = Camelot.parse("8A")?.number == 8 && Camelot.parse("8A")?.minor == true && Camelot.parse("12B")?.minor == false
            && Camelot.parse("13A") == nil && Camelot.parse("0B") == nil && Camelot.parse("8C") == nil && Camelot.parse("") == nil
            && Camelot.name("8A") == "Am" && Camelot.name("8B") == "C" && Camelot.name("x") == ""
            && Camelot.compatible("8A", "8A") && Camelot.compatible("8A", "8B") && Camelot.compatible("8A", "9A") && Camelot.compatible("8A", "7A")
            && Camelot.compatible("12A", "1A") && Camelot.compatible("1B", "12B") && !Camelot.compatible("8A", "10A") && !Camelot.compatible("8A", "9B")
            && !Camelot.compatible("8A", "x") && Camelot.order("1A") < Camelot.order("1B") && Camelot.order("1B") < Camelot.order("2A") && Camelot.order("?") == 99
            && (Camelot.hue("1A") ?? -1) >= 0 && (Camelot.hue("12B") ?? 2) < 1 && Camelot.hue("?") == nil
        let named = Library.names(for: URL(fileURLWithPath: "/m/Akudra - Smoke and Mirrors.mp3"))
        let unnamed = Library.names(for: URL(fileURLWithPath: "/m/untitled.wav"))
        check("key wheel and track names", wheel && named.artist == "Akudra" && named.title == "Smoke and Mirrors" && unnamed.artist == "" && unnamed.title == "untitled",
              "çark: \(wheel), ad: \(named.artist) / \(named.title)")

        // 7. What kind a file of code is: by its tag in the first lines, or by its built-in name; anything else is neither.
        let kinds = ScriptKind.of(name: "x", source: "// @show\nplay()") == .show && ScriptKind.of(name: "x", source: "\n\n  //  @TUTORIAL \n") == .tutorial
            && ScriptKind.of(name: "x", source: "play() // @show") == nil && ScriptKind.of(name: "x", source: String(repeating: "\n", count: 20) + "// @show") == nil
            && ScriptKind.of(name: DefaultScripts.showName, source: "") == .show && ScriptKind.of(name: "folder/" + DefaultScripts.tutorialName, source: "") == .tutorial
        check("script kinds", kinds, "etiket ve ad kuralları: \(kinds)")

        // 8. Reading Claude's answers: code out of its fence, a file name out of a request, options out of
        // JSON (with one that would not even start marked as such), and nothing out of what is not an answer.
        let fenced = Assistant.strip("```js\nsynth.arp(true)\n```") == "synth.arp(true)" && Assistant.strip("  plain()  ") == "plain()" && Assistant.strip("```\n```") == ""
        let slugs = Assistant.slug("Daha koyu bir bas yürüyüşü yaz, lütfen!") == "daha-koyu-bir-bas" && Assistant.slug("!!!") == "istek" && Assistant.slug("Şöyle Güzel Çıkış") == "soyle-guzel-cikis"
        let answer = "Here you go:\n```json\n{\"options\":[{\"title\":\"Darker\",\"what\":\"closes the filter\",\"touches\":\"synth\",\"code\":\"set('synth.cutoff', 0.2)\"},{\"title\":\"Broken\",\"code\":\"this is not (\"},{\"title\":\"No code\"}]}\n```"
        let read = Assistant.options(in: answer)
        let options = read.count == 2 && read[0].title == "Darker" && read[0].what == "closes the filter" && read[0].problem == nil && read[1].problem != nil
            && Assistant.options(in: "sorry, no").isEmpty && Assistant.options(in: "{\"options\": 3}").isEmpty
            && Assistant.syntaxProblem("let a = 1; a + 1") == nil && Assistant.syntaxProblem("let = ;") != nil
        check("reading Claude's answers", fenced && slugs && options, "çit: \(fenced), dosya adı: \(slugs), seçenekler: \(options)")

        // 9. What the pointer means on the pads, the strip and a play key: the arithmetic behind the gestures.
        let press = PadsModel.pressure(y: 0, height: 60) == 0.4 && abs(PadsModel.pressure(y: 30, height: 60) - 0.725) < 0.001 && PadsModel.pressure(y: 60, height: 60) == 1
            && PadsModel.pressure(y: -40, height: 60) == 0.35 && PadsModel.pressure(y: 500, height: 60) == 1 && PadsModel.pressure(y: 10, height: 0) == 1
        let strip = TouchStrip.value(y: 0, height: 200, least: 0) == 1 && TouchStrip.value(y: 200, height: 200, least: 0) == 0 && abs(TouchStrip.value(y: 50, height: 200, least: 0) - 0.75) < 0.001
            && TouchStrip.value(y: 190, height: 200, least: 0.2) == 0.2 && TouchStrip.value(y: -30, height: 200, least: 0.2) == 1 && TouchStrip.value(y: 400, height: 200, least: 0) == 0
        let key = PlayKey.slide(from: 2, by: -12, count: 6) == 3 && PlayKey.slide(from: 2, by: 12, count: 6) == 1 && PlayKey.slide(from: 2, by: -5, count: 6) == 2
            && PlayKey.slide(from: 2, by: -500, count: 6) == 5 && PlayKey.slide(from: 2, by: 500, count: 6) == 0 && PlayKey.slide(from: 0, by: -24, count: 1) == 0
        check("pointer arithmetic", press && strip && key, "pad basıncı: \(press), şerit: \(strip), düğme kaydırma: \(key)")

        // 5. The sampled sounds of this Mac are opened one at a time: several asked for at once, from
        // several threads, all open and none brings the process down (a launch once crashed here).
        let group = DispatchGroup()
        let lock = NSLock()
        var opened = 0
        for sound in ["gm:0", "gm:48", "gm:40", "gm:52"] {
            group.enter()
            DispatchQueue.global().async {
                if ReadySounds.unit(sound, sampleRate: 48_000) != nil { lock.lock(); opened += 1; lock.unlock() }
                group.leave()
            }
        }
        let finished = group.wait(timeout: .now() + 60) == .success
        check("samplers opened together", finished && opened == 4, "\(opened)/4 açıldı\(finished ? "" : ", süre doldu")")
    }

    private static func sineTrack(_ hz: Double, seconds: Double, sr: Double) -> TrackBuffer {
        let t = TrackBuffer(frames: Int(seconds * sr), sampleRate: sr)
        for i in 0..<t.frames {
            let v = Float(sin(2 * .pi * hz * Double(i) / sr)) * 0.5
            t.l[i] = v; t.r[i] = v
        }
        return t
    }

    private static func frequency(_ x: [Float], sr: Double) -> Double {
        var first = -1.0, last = -1.0
        var count = 0
        for i in 1..<x.count where x[i - 1] <= 0 && x[i] > 0 {
            let frac = Double(-x[i - 1] / (x[i] - x[i - 1]))
            let pos = Double(i - 1) + frac
            if first < 0 { first = pos } else { count += 1 }
            last = pos
        }
        return count > 0 ? Double(count) * sr / (last - first) : 0
    }

    /// Writes the built-in loop as a 44.1 kHz WAV, to try the file loading path with real files.
    static func writeDemo(to dir: URL) -> Int32 {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for variant in 0..<2 {
            let demo = DemoTrack.make(variant: variant, sampleRate: 44100)
            let url = dir.appendingPathComponent(variant == 0 ? "Puls - Demo A.wav" : "Puls - Demo B.wav")
            let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 2,
                                           AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
            guard let file = try? AVAudioFile(forWriting: url, settings: settings),
                  let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(demo.track.frames)),
                  let ch = buf.floatChannelData else { print("yazılamadı: \(url.path)"); return 1 }
            memcpy(ch[0], demo.track.l, demo.track.frames * 4)
            memcpy(ch[1], demo.track.r, demo.track.frames * 4)
            buf.frameLength = AVAudioFrameCount(demo.track.frames)
            do { try file.write(from: buf) } catch { print("yazılamadı: \(error)"); return 1 }
            print(url.path)
        }
        return 0
    }

    /// Scripts, the pattern notation and snapshots, run against the real app model with no audio device.
    private static func scripting(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>) {
        let app = AppModel.shared
        let mixer = app.mixer
        let engine = ScriptEngine.shared
        let block = 128
        func advance(beats: Double) {
            let blocks = Int(beats * 60 / mixer.manualBPM * mixer.sr) / block
            for _ in 0..<blocks {
                engine.tick()
                app.seq.tick()
                app.snapshots.tick(transport: mixer.transport)
                mixer.render(block, l, r, cueL: nil, cueR: nil)
            }
        }

        // A looping line plays the right number of notes, on time.
        app.setManualBPM(120)
        let before = mixer.synth.flashCount
        engine.run("synth.arp(false); synth.seq('a3 c4 [e4 g4] ~, a2*2', { cycle: 4 }); at(2, () => set('mixer.a.filter', 0.2)); ramp('mixer.b.filter', 4, 8, 0.5, 0.9)", name: "test")
        check("script runs", engine.isRunning("test"), engine.console.last ?? "")
        advance(beats: 8.2)
        let played = mixer.synth.flashCount - before
        // Per four-beat cycle: a3, c4, e4, g4 and two a2 = 6 notes; two full cycles plus the start of a third.
        check("pattern notes", played >= 12 && played <= 14, "\(played) nota 8 vuruşta (beklenen 12-14)")
        check("script at()", abs((Registry.shared.params["mixer.a.filter"]?.value ?? 0) - 0.2) < 0.001, "filtre \(Registry.shared.params["mixer.a.filter"]?.value ?? -1)")
        check("script ramp()", abs((Registry.shared.params["mixer.b.filter"]?.value ?? 0) - 0.9) < 0.001, "filtre \(Registry.shared.params["mixer.b.filter"]?.value ?? -1)")

        // Live update: the new version waits for the bar line.
        engine.run("synth.seq('c5*4', { cycle: 4 })", name: "test")
        let mark = mixer.synth.flashCount
        advance(beats: 4.2)
        check("live update", engine.isRunning("test") && mixer.synth.flashCount - mark >= 3, "\(mixer.synth.flashCount - mark) nota yeni sürümden sonra")

        // Two files at once: a second layer joins on the bar line while the first keeps playing.
        engine.run("drums.seq('rim*4', { cycle: 4 })", name: "katman")
        let rims = mixer.drums.hits[10]
        advance(beats: 8.2)
        check("two layers", engine.layers.count == 2 && mixer.drums.hits[10] - rims >= 3, "\(engine.layers.count) katman, \(mixer.drums.hits[10] - rims) rim")

        // Drums: a hit makes sound, the step sequencer and a scripted beat play the right number of hits.
        engine.stopAll()
        let drums = mixer.drums
        drums.hit(0, velocity: 1)
        var drumPeak: Float = 0
        for _ in 0..<20 { mixer.render(block, l, r, cueL: nil, cueR: nil); drumPeak = max(drumPeak, mixer.strips[Mixer.padCh].peak) }
        check("drum hit", drumPeak > 0.2, "pad kanalı tepe \(drumPeak)")
        for step in [0, 4, 8, 12] { drums.setStep(0, step, 110) }
        var kicks = drums.hits[0]
        app.pads.setRunning(true)
        advance(beats: 8)
        app.pads.setRunning(false)
        // Eight beats, wherever in the bar they start, hold eight kicks, or nine when both ends fall on a beat.
        check("step sequencer", (8...9).contains(drums.hits[0] - kicks), "\(drums.hits[0] - kicks) kick 8 vuruşta (beklenen 8 ya da 9)")
        app.pads.clear(nil)
        kicks = drums.hits[0]
        let claps = drums.hits[5]
        engine.run("drums.seq('kick*4, ~ clap ~ clap', { cycle: 4 })", name: "davul", onTheBar: false)
        advance(beats: 8.1)
        engine.stopAll()
        check("scripted drums", drums.hits[0] - kicks >= 8 && drums.hits[0] - kicks <= 9 && drums.hits[5] - claps == 4,
              "\(drums.hits[0] - kicks) kick, \(drums.hits[5] - claps) clap (beklenen 8 ve 4)")

        // A broken script stops with the user's own line number.
        engine.run("bpm(120);\nset('mixer.a.filter', 0.5);\nthis is not javascript", name: "bozuk")
        check("script error", !engine.isRunning("bozuk") && (engine.console.last ?? "").contains("line 3"), engine.console.last ?? "")
        engine.stopAll()

        // A file that knows a track's tempo gives it; a senseless one is left out.
        let gridWas = (mixer.decks[0].bpm, mixer.decks[0].gridOffset)
        engine.run("deck('A').grid(117, 0.25); deck('A').grid(4, 0.25)", name: "grid", onTheBar: false)
        check("deck: a grid from a file", mixer.decks[0].bpm == 117 && mixer.decks[0].gridOffset == 0.25, "\(mixer.decks[0].bpm) BPM, first beat \(mixer.decks[0].gridOffset) s")
        app.decks[0].setGrid(bpm: nil, offset: gridWas.1); mixer.decks[0].bpm = gridWas.0; app.decks[0].bpm = gridWas.0
        engine.stopAll()

        // The sequencer's channels: the drums and each note lane have their own length and their own
        // switch; what is played is written to the lane of the instrument played; and all of it is saved.
        do {
            let seq = app.seq
            engine.stopAll()
            app.pads.setRunning(false)
            seq.state = SeqState()
            mixer.transportReset = true
            advance(beats: 0.5)
            seq.select(0)
            seq.setDrum(0, 0, 100)                                        // one kick
            seq.addNote(note: 45, step: 0, length: 2)                     // one note, in a lane of one bar
            seq.setDrumBars(2)                                            // the drums alone go to two bars
            seq.setDrum(0, 16, 0)                                         // and keep one kick in the two
            let lengths = seq.steps(0) == 32 && seq.noteSteps(0) == 16
            let toBar = 8 - mixer.transport.truncatingRemainder(dividingBy: 8)
            advance(beats: toBar - 0.02)
            var kick = drums.hits[0], note = mixer.synth.flashCount
            app.pads.setRunning(true)
            advance(beats: 8.0)
            let bothK = drums.hits[0] - kick, bothN = mixer.synth.flashCount - note
            seq.setDrumsOn(false)
            kick = drums.hits[0]; note = mixer.synth.flashCount
            advance(beats: 8.0)
            let quietK = drums.hits[0] - kick, aloneN = mixer.synth.flashCount - note
            seq.setDrumsOn(true); seq.setLaneOn(0, false)
            kick = drums.hits[0]; note = mixer.synth.flashCount
            advance(beats: 8.0)
            let aloneK = drums.hits[0] - kick, quietN = mixer.synth.flashCount - note
            seq.setLaneOn(0, true)
            check("sequencer channels: own length", lengths && bothK == 1 && bothN == 2, "davul 2 bar \(bothK) kick (beklenen 1), şerit 1 bar \(bothN) nota (beklenen 2)")
            check("sequencer channels: own switch", quietK == 0 && aloneN == 2 && aloneK == 1 && quietN == 0,
                  "davul kapalı: \(quietK) kick, \(aloneN) nota; şerit kapalı: \(aloneK) kick, \(quietN) nota")
            // Played on another instrument while the roll shows the first: a lane is made for it.
            if let other = app.addInstrument(name: "CHAN") {
                seq.recording = true
                let bar = mixer.transport - mixer.transport.truncatingRemainder(dividingBy: 4)
                advance(beats: (bar + 4 + 0.5 + 0.04) - mixer.transport)
                seq.noteDown(60, velocity: 0.8, instrument: other.index)
                advance(beats: 0.5)
                seq.noteUp(60)
                seq.recording = false
                let made = seq.lane(for: other.index)
                let onScreen = seq.notes[0].contains { $0.note == 60 }
                seq.selectLane(made ?? 0)
                let written = seq.notes[0].first { $0.note == 60 }
                check("sequencer records to the played instrument's lane", made != nil && made != 0 && !onScreen && written?.step == 2,
                      "şerit: \(made ?? -1), ekrandaki şeride yazıldı: \(onScreen), adım \(written?.step ?? -1)")
                seq.setLaneBars(4)
                let saved = try? JSONEncoder().encode(seq.state)
                seq.setDrumsOn(false)
                seq.state = SeqState()
                if let saved, let back = try? JSONDecoder().decode(SeqState.self, from: saved) { seq.state = back }
                let kept = seq.steps(0) == 32 && seq.steps(lane: 0, 0) == 16 && seq.steps(lane: made ?? 0, 0) == 64 && seq.drumsOn && seq.laneOn.allSatisfy { $0 }
                // An older session has no lane lengths: every lane takes the pattern's.
                var old = SeqState(); old.bars = [2, 1, 1, 1]; old.lanes = [SeqLane(instrument: 0)]
                seq.state = old
                check("sequencer channels are saved", kept && seq.noteSteps(0) == 32, "uzunluklar ve anahtarlar döndü: \(kept); eski oturumda şerit \(seq.noteSteps(0)) adım")
                app.pads.setRunning(false)
                seq.state = SeqState()
                app.removeInstrument(other.index)
            }
            app.pads.setRunning(false)
            seq.state = SeqState()
        }

        // The loop recorder of an input: it waits for the bar line, records its bars, plays them back
        // sample for sample, follows the tempo, takes more on top, and is emptied.
        do {
            let looper = Looper(), rate = 48_000.0, bps = 120.0 / 60.0 / rate, n = 128
            let a = UnsafeMutablePointer<Float>.allocate(capacity: n), b = UnsafeMutablePointer<Float>.allocate(capacity: n)
            defer { a.deallocate(); b.deallocate() }
            var sample = 0
            func tone(_ i: Int) -> Float { 0.5 * sinf(2 * .pi * 220 * Float(i) / Float(rate)) }
            /// Runs to a beat; `input` gives the input's sound, `heard` gets what came out.
            func run(to beat: Double, bps step: Double = bps, start: inout Double, input: (Int) -> Float, heard: (Int, Float, Float) -> Void) {
                while start < beat {
                    for i in 0..<n { a[i] = input(sample + i); b[i] = a[i] }
                    looper.process(a, b, n, transport: start, beatsPerSample: step)
                    for i in 0..<n { heard(sample + i, a[i], b[i]) }
                    sample += n
                    start += Double(n) * step
                }
            }
            looper.run = true; looper.pattern = 0
            var t = 0.5
            looper.arm(slot: 0, bars: 1, transport: t, beatsPerSample: bps)
            let waiting = looper.status(transport: t)
            var leaked: Float = 0
            let end = Int((7.5 / bps).rounded())                                                     // the sample the recording ends on
            run(to: 8, start: &t, input: tone) { i, l, _ in if i < end - 2 { leaked = max(leaked, abs(l - tone(i))) } }   // while recording only the input sounds
            let recorded = looper.status(transport: t)
            let bar = Int((4 / bps).rounded())
            var worst: Float = 0
            run(to: 12, start: &t, input: { _ in 0 }) { i, l, r in worst = max(worst, abs(l - tone(i - bar)), abs(r - tone(i - bar))) }
            check("loop recorder: records a bar and plays it back", waiting.phase == .armed && abs(waiting.beatsLeft - 3.5) < 0.01 && leaked < 1e-6 && recorded.phase == .idle && recorded.has[0] && recorded.bars[0] == 1 && worst < 0.01 && looper.takeFinished() == 0,
                  String(format: "bekleme %.1f vuruş, kayıtta sızma %.4f, geri çalmada en büyük fark %.4f", waiting.beatsLeft, leaked, worst))
            // Twice the tempo: the same bar goes by in half the time, still on the bar.
            var crossings = 0, last: Float = 0, count = 0
            run(to: 16, bps: bps * 2, start: &t, input: { _ in 0 }) { _, l, _ in if (l >= 0) != (last >= 0) { crossings += 1 }; last = l; count += 1 }
            let heardHz = Double(crossings) / 2 / (Double(count) / rate)
            check("loop recorder: follows the tempo", abs(heardHz - 440) < 8 && abs(Double(count) - Double(bar) / 2) < Double(n) * 2, String(format: "iki kat tempoda %.0f Hz (beklenen 440), bar %d örnek sürdü", heardHz, count))
            // More on top, then on its own: both layers are there.
            looper.setOverdub(true)
            run(to: 20, start: &t, input: { _ in 0.25 }) { _, _, _ in }
            looper.setOverdub(false)
            var off: Float = 0
            run(to: 24, start: &t, input: { _ in 0 }) { i, l, _ in off = max(off, abs(l - (tone(i) + 0.25))) }
            // The tone is whole cycles per bar only roughly, so compare the level, not the phase.
            var sum = 0.0, mean = 0.0, frames = 0
            run(to: 28, start: &t, input: { _ in 0 }) { _, l, _ in mean += Double(l); sum += Double(l * l); frames += 1 }
            mean /= Double(frames)
            let layered = abs(mean - 0.25) < 0.02 && abs(sqrt(sum / Double(frames) - mean * mean) - 0.3536) < 0.02
            _ = off
            // Another pattern has no loop; switched off it is silent; stopped it is silent; emptied it is gone.
            var other: Float = 0, muted: Float = 0, stopped: Float = 0
            looper.pattern = 1
            run(to: 29, start: &t, input: { _ in 0 }) { _, l, _ in other = max(other, abs(l)) }
            looper.pattern = 0; looper.setPlaying(false, slot: 0)
            run(to: 30, start: &t, input: { _ in 0 }) { _, l, _ in muted = max(muted, abs(l)) }
            looper.setPlaying(true, slot: 0); looper.run = false
            run(to: 31, start: &t, input: { _ in 0 }) { _, l, _ in stopped = max(stopped, abs(l)) }
            looper.run = true
            let copy = looper.copy(slot: 0)
            looper.clear(slot: 0)
            check("loop recorder: layers, patterns, switch, stop and clear", layered && other == 0 && muted == 0 && stopped == 0 && copy?.bars == 1 && copy?.left.count == bar && !looper.busy && !looper.status(transport: t).has[0],
                  String(format: "üst üste: ortalama %.2f (beklenen 0.25); başka pattern %.3f, kapalı %.3f, durmuş %.3f", mean, other, muted, stopped))
            // A recording the sequencer stops half way is thrown away, and a saved loop comes back.
            looper.arm(slot: 2, bars: 2, transport: t, beatsPerSample: bps)
            run(to: 34, start: &t, input: tone) { _, _, _ in }
            looper.run = false
            run(to: 34.5, start: &t, input: tone) { _, _, _ in }
            let thrown = !looper.status(transport: t).has[2] && looper.status(transport: t).phase == .idle
            looper.run = true
            if let copy { looper.load(slot: 3, left: copy.left, right: copy.right, bars: copy.bars, playing: true) }
            looper.pattern = 3
            var back: Float = 0
            run(to: 36, start: &t, input: { _ in 0 }) { _, l, _ in back = max(back, abs(l)) }
            check("loop recorder: a cut recording is dropped, a saved loop returns", thrown && back > 0.5, "atıldı: \(thrown), geri gelen döngünün tepesi \(String(format: "%.2f", back))")
            // A sound card that hands the playing over late: it is written where it was played, and the loop comes round without a gap.
            let late = Looper(), lag = 960
            late.run = true; late.heard = false; late.lag = lag
            var from = 0.5, at = 0, gap = 0, off2: Float = 0, live: Float = 0
            func pass(to beat: Double, _ body: (Double, Float) -> Void) {
                while from < beat {
                    for i in 0..<n { let b0 = from + Double(i - lag) * bps; a[i] = 0.2 + 0.1 * Float(b0 - (b0 / 4).rounded(.down) * 4); b[i] = a[i] }
                    late.process(a, b, n, transport: from, beatsPerSample: bps)
                    for i in 0..<n { body(from + Double(i) * bps, a[i]) }
                    at += n; from += Double(n) * bps
                }
            }
            late.arm(slot: 0, bars: 1, transport: from, beatsPerSample: bps)
            pass(to: 7.99) { _, v in live = max(live, abs(v)) }
            pass(to: 15.9) { t, v in
                guard t >= 8.001 else { return }
                let want = 0.2 + 0.1 * Float(t - (t / 4).rounded(.down) * 4)
                if abs(v) < 0.01 { gap += 1 }
                if t.truncatingRemainder(dividingBy: 4) > 0.01, t.truncatingRemainder(dividingBy: 4) < 3.99 { off2 = max(off2, abs(v - want)) }
            }
            check("loop recorder: a late input lands where it was played", live == 0 && gap == 0 && off2 < 0.002, "heard meanwhile \(live), silent samples \(gap), furthest off \(off2)")
        }

        // An input's loop goes through the mixer: it sounds with the sound card's input closed, on the
        // input's out, while the sequencer runs.
        do {
            let frames = Int((4 / mixer.clock.beatsPerSample).rounded())
            let wave = (0..<max(64, frames)).map { 0.4 * sinf(2 * .pi * 330 * Float($0) / Float(mixer.sr)) }
            mixer.loopers[0].load(slot: mixer.drums.pattern, left: wave, right: wave, bars: 1, playing: true)
            app.pads.setRunning(true)
            var playing: Float = 0
            for _ in 0..<60 { mixer.render(block, l, r, cueL: nil, cueR: nil); for i in 0..<block { playing = max(playing, abs(l[i])) } }
            app.pads.setRunning(false)
            var still: Float = 0
            for _ in 0..<40 { mixer.render(block, l, r, cueL: nil, cueR: nil) }
            for _ in 0..<20 { mixer.render(block, l, r, cueL: nil, cueR: nil); for i in 0..<block { still = max(still, abs(l[i])) } }
            mixer.loopers[0].clear(slot: mixer.drums.pattern)
            check("loop in the mixer", playing > 0.05 && still < playing * 0.05, String(format: "çalarken %.3f, durunca %.3f", playing, still))
        }

        // The pattern sequencer: a two-bar pattern plays its drums and its synth notes on the grid,
        // B takes over exactly at the end of A, and what is played by hand is written to the nearest step.
        do {
            let seq = app.seq
            engine.stopAll()
            app.pads.setRunning(false)
            seq.state = SeqState()
            mixer.transportReset = true
            advance(beats: 0.5)
            seq.select(0)
            seq.setBars(2)
            for step in [0, 8, 16, 24, 28] { seq.setDrum(0, step, 100) }                 // kick: five in two bars
            seq.addNote(note: 45, step: 0, length: 4)
            seq.addNote(note: 48, step: 20, length: 2)
            seq.select(1)
            for step in [0, 4, 8, 12] { seq.setDrum(4, step, 100) }                       // B: four snares to the bar
            seq.addNote(note: 52, step: 2, length: 1)
            seq.select(0)
            let kick0 = drums.hits[0], snare0 = drums.hits[4], notes0 = mixer.synth.flashCount
            // Start on a bar line so the count is exact.
            let toBar = 8 - mixer.transport.truncatingRemainder(dividingBy: 8)
            advance(beats: toBar - 0.02)
            app.pads.setRunning(true)
            advance(beats: 8.0)
            let kicksA = drums.hits[0] - kick0, notesA = mixer.synth.flashCount - notes0
            seq.select(1)
            let queued = seq.queued == 1 && seq.playing == 0
            advance(beats: 8.0)
            let kicksDuringWait = drums.hits[0] - kick0 - kicksA, snaresEarly = drums.hits[4] - snare0
            advance(beats: 4.0)
            let snaresB = drums.hits[4] - snare0, kicksAfter = drums.hits[0] - kick0 - kicksA - kicksDuringWait
            check("sequencer pattern", kicksA == 5 && notesA == 2, "A: \(kicksA) kick (beklenen 5), \(notesA) nota (beklenen 2)")
            check("sequencer switch at the end", queued && kicksDuringWait == 5 && snaresEarly == 0 && snaresB == 4 && kicksAfter == 0 && seq.playing == 1,
                  "sırada: \(queued), beklerken \(kicksDuringWait) kick, erken snare \(snaresEarly), B'de \(snaresB) snare, A'dan artan \(kicksAfter)")
            // Played by hand a little after step 5 of B: it is written on step 5.
            seq.recording = true
            let bar = mixer.transport - mixer.transport.truncatingRemainder(dividingBy: 4)
            advance(beats: (bar + 4 + 1.25 + 0.04) - mixer.transport)
            seq.padPlayed(10, velocity: 0.8)
            seq.noteDown(57, velocity: 0.8)
            advance(beats: 0.5)
            seq.noteUp(57)
            seq.recording = false
            let written = seq.notes[1].first { $0.note == 57 }
            check("sequencer records the hand", drums.step(1, 10, 5) > 0 && written?.step == 5 && written?.length == 2 && seq.canUndo,
                  "rim adım 5: \(drums.step(1, 10, 5) > 0), nota adım \(written?.step ?? -1) uzunluk \(written?.length ?? -1)")
            seq.undo()
            check("sequencer undo", drums.step(1, 10, 5) == 0 && !seq.notes[1].contains { $0.note == 57 }, "geri alındı")
            // Saved and read back, nothing is lost.
            let saved = try? JSONEncoder().encode(seq.state)
            seq.state = SeqState()
            if let saved, let back = try? JSONDecoder().decode(SeqState.self, from: saved) { seq.state = back }
            check("sequencer saves", seq.steps(0) == 32 && drums.step(0, 0, 28) == 100 && seq.notes[0].count == 2 && drums.step(1, 4, 12) == 100,
                  "A \(seq.steps(0)) adım, \(seq.notes[0].count) nota")
            app.pads.setRunning(false)
            // Selection: everything picked moves together and stops at the edge, is repeated after
            // itself, stretched, copied and pasted where the pointer last was, and deleted.
            seq.state = SeqState()
            seq.setBars(2)
            seq.setDrum(0, 0, 100); seq.setDrum(0, 4, 100)
            seq.addNote(note: 45, step: 2, length: 2); seq.addNote(note: 48, step: 6, length: 1)
            // ⌘A picks what the page shows: the drums' hits on DRUMS, the notes on an instrument's page.
            seq.page = .drums; seq.selectAll()
            let drumsPage = seq.selectionCount == 2
            seq.page = .instrument(0); seq.selectAll()
            let notesPage = seq.selectionCount == 2
            seq.select(hits: [Sequencer.key(0, 0), Sequencer.key(0, 4)], notes: Set(seq.notes[0].map { Sequencer.key($0.note, $0.step) }))
            let picked = drumsPage && notesPage ? seq.selectionCount : -1
            seq.moveSelection(steps: 3, semitones: 2)
            func has(_ note: Int, _ step: Int, _ length: Int? = nil) -> Bool { seq.notes[0].contains { $0.note == note && $0.step == step && (length == nil || $0.length == length) } }
            let moved = drums.step(0, 0, 3) > 0 && drums.step(0, 0, 7) > 0 && drums.step(0, 0, 0) == 0 && has(47, 5, 2) && has(50, 9, 1)
            seq.moveSelection(steps: -99, semitones: -2)
            let stopped = drums.step(0, 0, 0) > 0 && drums.step(0, 0, 4) > 0 && has(45, 2) && has(48, 6) && seq.selectionCount == 4
            seq.duplicateSelection()
            let doubled = drums.step(0, 0, 8) > 0 && drums.step(0, 0, 12) > 0 && has(45, 10) && has(48, 14) && seq.notes[0].count == 4 && seq.selectionCount == 4
            seq.stretchSelection(2)
            let stretched = has(45, 10, 4) && has(48, 14, 3) && has(45, 2, 2)
            seq.copySelection()
            seq.cursor = 20
            seq.paste()
            let pasted = drums.step(0, 0, 20) > 0 && drums.step(0, 0, 24) > 0 && has(45, 22, 4) && has(48, 26, 3) && seq.notes[0].count == 6
            seq.deleteSelection()
            let deleted = drums.step(0, 0, 20) == 0 && drums.step(0, 0, 24) == 0 && seq.notes[0].count == 4 && !seq.hasSelection && drums.step(0, 0, 8) > 0
            check("sequencer selection", picked == 4 && moved && stopped && doubled && stretched && pasted && deleted,
                  "seçili \(picked), taşıma \(moved), kenarda durma \(stopped), çoğaltma \(doubled), uzatma \(stretched), yapıştırma \(pasted), silme \(deleted)")
            // Across lanes, quantize, softer and harder, lane to lane, and clearing by channel.
            seq.state = SeqState()
            seq.setBars(2)
            seq.addNote(note: 45, step: 3, length: 2); seq.addNote(note: 48, step: 6, length: 1)
            if let other = app.addInstrument(name: "SEL") {
                seq.addLane(instrument: other.index)
                seq.addNote(note: 60, step: 1, length: 2)
                seq.selectLane(0)
                seq.selectAll()
                let alone = seq.selectionCount == 2
                seq.allLanes = true
                seq.selectAll()
                let together = seq.selectionCount == 3
                seq.moveSelection(steps: 2, semitones: 1)
                func mine() -> [SeqNote] { seq.notes[0].sorted { $0.step < $1.step } }
                func theirs() -> [SeqNote] { seq.others(0) }
                let carried = mine().map(\.step) == [5, 8] && mine().map(\.note) == [46, 49] && theirs().first?.step == 3 && theirs().first?.note == 61 && seq.selectionCount == 3
                seq.stretchSelection(1)
                let longer = mine().map(\.length) == [3, 2] && theirs().first?.length == 3
                seq.quantize(to: 4)
                let snapped = mine().map(\.step) == [4, 8] && theirs().first?.step == 4 && seq.selectionCount == 3
                seq.nudgeVelocity(-0.12)
                let softer = mine().allSatisfy { abs($0.vel - 0.73) < 0.001 } && abs((theirs().first?.vel ?? 0) - 0.73) < 0.001
                seq.deleteSelection()
                let gone = mine().isEmpty && theirs().isEmpty
                seq.undo()
                let back = mine().count == 2 && theirs().count == 1
                check("sequencer selection across lanes", alone && together && carried && longer && snapped && softer && gone && back,
                      "tek şerit \(alone), birlikte \(together), taşıma \(carried), uzatma \(longer), hizalama \(snapped), yumuşatma \(softer), silme \(gone), geri alma \(back)")
                // Nothing picked: quantize takes the lane on screen and leaves the other.
                seq.allLanes = false
                seq.clearSelection()
                seq.state = SeqState(); seq.setBars(2)
                seq.addNote(note: 45, step: 3, length: 2); seq.addNote(note: 47, step: 13, length: 2)
                seq.addLane(instrument: other.index); seq.addNote(note: 60, step: 3, length: 2); seq.selectLane(0)
                seq.quantize(to: 8)
                let lane = mine().map(\.step) == [0, 16] && theirs().first?.step == 3
                // A drum hit, picked: onto the line, and harder.
                seq.setDrum(0, 3, 100); seq.setDrum(0, 5, 110)
                seq.pick(hit: 0, 3, only: true); seq.pick(hit: 0, 5, only: false)
                seq.quantize(to: 4)
                seq.nudgeVelocity(0.12)
                let hit = drums.step(0, 0, 3) == 0 && drums.step(0, 0, 5) == 0 && drums.step(0, 0, 4) == 125 && seq.selectionCount == 1
                check("sequencer quantize", lane && hit, "ekrandaki şerit \(lane), davul vuruşu \(hit) (adım 5 şiddet \(drums.step(0, 0, 4)))")
                // The same line on another instrument; then each channel emptied by itself.
                seq.copyLane(to: 1)
                let copied = theirs().map(\.step).sorted() == [0, 16] && theirs().map(\.note).sorted() == [45, 47]
                seq.clearDrums()
                let drumsGone = drums.step(0, 0, 4) == 0 && mine().count == 2 && theirs().count == 2
                seq.clearLane()
                let laneGone = mine().isEmpty && theirs().count == 2
                seq.undo(); seq.undo()
                check("sequencer lane copy and clearing by channel", copied && drumsGone && laneGone && drums.step(0, 0, 4) == 125 && mine().count == 2,
                      "kopya \(copied), yalnız davul \(drumsGone), yalnız şerit \(laneGone)")
                seq.state = SeqState()
                app.removeInstrument(other.index)
            }
            // LISTEN: a melody in each scale, resting on its first note, played by plain tones a little out of tune.
            do {
                var right = 0, tried = 0, wrong = ""
                for (index, scale) in PadsModel.scales.enumerated() where scale.steps.count < 12 { for root in [2, 9] {
                    let up = scale.steps.map { 50 + root + $0 }, line = [up[0]] + up + [50 + root + 12] + up.reversed() + [up[0], up[2], up[0]], rate = 44100.0
                    let finder = ScaleFinder(sampleRate: rate)
                    for (i, note) in line.enumerated() {
                        let long = i == line.count - 1 ? 1.6 : 0.4, f = 440 * pow(2, (Double(note) + 0.15 - 69) / 12)
                        let sound = (0..<Int(long * rate)).map { k in let x = Double(k) / rate; return Float((sin(2 * .pi * f * x) + 0.5 * sin(4 * .pi * f * x) + 0.3 * sin(6 * .pi * f * x)) * exp(-x * 2) * 0.3) }
                        sound.withUnsafeBufferPointer { finder.add($0) }
                    }
                    tried += 1
                    let found = finder.guesses(PadsModel.scales.map(\.steps), usual: ListenModel.usual)
                    if found.first?.root == (50 + root) % 12, found.contains(where: { $0.scale == index && $0.root == (50 + root) % 12 }) { right += 1 } else { wrong += " " + scale.name }
                } }
                check("listen finds the key", right == tried, "\(tried) ezgide \(right) doğru\(wrong)")
                let listen = app.listen, pads = app.pads, was = (pads.noteRoot, pads.noteScale)
                pads.go(to: .drums); listen.start(.instrument(0))
                let began = listen.listening && pads.mode == .notes && mixer.earSource == 100
                pads.noteRoot = 48; listen.take(.init(root: 2, scale: PadsModel.scales.firstIndex { $0.name == "Hicaz" }!, sure: 1))
                let set = pads.noteRoot == 50 && pads.padsInKeyForTest == [50, 51, 54, 55, 57, 58, 60]
                listen.close()
                check("listen sets the pads", began && set && !listen.shown && mixer.earSource == -1
                      && ScaleFinder.chords(root: 9, steps: [0, 2, 3, 5, 7, 8, 10], names: PadsModel.noteNames) == ["Am", "C", "Dm", "Em", "F", "G"], "\(pads.padsInKeyForTest)")
                pads.noteRoot = was.0; pads.noteScale = was.1; pads.go(to: .drums)
            }
            // TAKE: a performance on knobs, drums, notes, switches and patterns, and the same again from its moves.
            do {
                let takes = app.takes, pads = app.pads, state = seq.state, bpm = app.manualBPM
                pads.stopAll(); pads.go(to: .drums); seq.state = SeqState(); app.setManualBPM(120)
                app.synth.releaseAll()
                var clock = 0.0, trace: [String] = [], from = 0.0
                let l = UnsafeMutablePointer<Float>.allocate(capacity: 128), r = UnsafeMutablePointer<Float>.allocate(capacity: 128)
                defer { l.deallocate(); r.deallocate() }
                takes.hostClock = { clock }
                var times: [Double] = []
                func stands() -> String {
                    let notes = app.synth.heldKeys.values.sorted().map(String.init).joined(separator: ","), hands = (0..<16).filter { pads.drums.held[$0] > 0 }.map(String.init).joined(separator: ",")
                    return "\(Int(app.synth.knobs["cutoff"]!.value * 1000)) n\(notes) d\(hands) \(pads.running) p\(seq.edit) arp\(app.synth.engine.params.arpOn) fx\(app.fx[0].slots[0].type.rawValue)\(app.fx[0].unit.slots[0].on) s\(pads.drums.step(0, 2, 6)) r\(pads.repeatOn) w\(app.synth.wave1)"
                }
                func note() { let now = stands(); if trace.last != now { trace.append(now); times.append(clock - from) } }
                func go(_ seconds: Double) {
                    let end = clock + seconds
                    while clock < end - 1e-9 { mixer.render(128, l, r, cueL: nil, cueR: nil); clock += 128 / Double(mixer.sr); seq.tick(); takes.tick(); takes.follow(); note() }
                }
                go(0.2)
                let count = takes.saved.count, before = Projects.music(app.sessionNow())
                from = clock; takes.press(); note()
                pads.triggers[0].velocity = 0.7; pads.triggers[0].press(); go(0.13); pads.triggers[0].release(); go(0.2)
                for i in 1...20 { app.synth.knobs["cutoff"]!.set(0.3 + Float(i) * 0.02); go(0.02) }
                app.synth.noteDown(key: 7, note: 57, velocity: 0.8); go(0.21); app.synth.noteUp(key: 7); go(0.1)
                pads.playKey.press(); pads.playKey.release(); go(0.6)
                seq.setDrum(2, 6, 100); go(0.3)
                app.fx[0].slots[0].setType(app.fx[0].slots[0].type == .reverb ? .delay : .reverb); go(0.2)
                app.setSlot(0, 0, on: !app.fx[0].unit.slots[0].on); go(0.2)
                pads.go(to: .instrument(0)); go(0.1)
                pads.triggers[2].velocity = 0.9; pads.triggers[2].press(); go(0.4); pads.triggers[2].release(); go(0.1)
                app.synth.setWave(0, app.synth.wave1 == 2 ? 1 : 2); app.setArp(true); go(0.2)
                pads.stopKey.press(); go(0.3)
                takes.press()
                let first = trace, firstTimes = times, kept = takes.saved.count == count + 1, moves = TakeModel.unpack([TakeModel.Event].self, takes.saved.last?.moves ?? Data())?.count ?? 0
                // Something else on the desk, which has to be there again afterwards.
                app.synth.knobs["cutoff"]!.set(0.91); app.setArp(false); seq.setDrum(5, 9, 90); pads.go(to: .drums); go(0.1)
                let own = Projects.music(app.sessionNow()), ownStands = stands()
                trace = []; times = []; takes.play(takes.saved.count - 1)
                while takes.playing, clock < from + 60 { if trace.isEmpty { from = clock }; go(0.003) }
                let second = Array(trace.dropLast()), late = zip(firstTimes.dropFirst(), times.dropFirst()).map { abs($0 - $1) }.max() ?? 9
                let same = Array(first.dropFirst()) == Array(second.dropFirst()), back = Projects.music(app.sessionNow()) == own && stands() == ownStands
                check("take plays the performance again", kept && same && late < 0.06, "\(moves) hareket, \(first.count) durum, aynı \(same), en çok \(Int(late * 1000)) ms kayma")
                check("take gives the desk back", back && !takes.playing, "masa \(back)")
                if !same { for (i, a) in first.enumerated() { let b = i < second.count ? second[i] : "-"; if a != b { print("  \(i): \(a)\n     \(b)"); break } } }
                // The performer's hand wins: a knob held stays, and the pads turned elsewhere stay there.
                takes.play(takes.saved.count - 1); go(0.1)
                app.synth.knobs["cutoff"]!.held = true; app.synth.knobs["cutoff"]!.set(0.12); pads.go(to: .loops); go(1.0)
                let hand = app.synth.knobs["cutoff"]!.value == 0.12 && pads.target == .loops && takes.playing
                app.synth.knobs["cutoff"]!.held = false; pads.stopAll()
                let stopped = !takes.playing && pads.target == .drums && stands() == ownStands
                let i = takes.saved.count - 1
                takes.rename(i, to: "Night"); let named = takes.saved[i].name == "Night"
                let read = (try? JSONDecoder().decode(Session.self, from: JSONEncoder().encode(app.sessionNow())))?.takes == takes.saved
                takes.delete(i)
                check("take: the hand wins, stop, name, file", hand && stopped && named && read && takes.saved.count == count, "el \(hand), dur \(stopped), ad \(named), dosya \(read)")
                // The inputs: a click played on the beat arrives late, and a performance puts it back where it was played.
                do {
                    let lag = 960, ch = app.input.strip.channel, wasLive = mixer.inputLive, wasLag = mixer.inputLag, wasMonitor = app.input.strip.monitor
                    pads.stopAll(); app.synth.releaseAll(); seq.state = SeqState()
                    mixer.inputLive = true; mixer.inputLag = lag; app.input.strip.monitor = true
                    func run(_ blocks: Int, click: Int?) -> Int? {
                        var found: Int?, top: Float = 0
                        for b in 0..<blocks {
                            let x = mixer.input(channel: ch)
                            for i in 0..<128 { let at = b * 128 + i; x[i] = click.map { at >= $0 && at < $0 + 40 ? 0.7 : 0 } ?? 0 }
                            mixer.render(128, l, r, cueL: nil, cueR: nil); clock += 128 / Double(mixer.sr); seq.tick(); takes.tick(); takes.follow()
                            for i in 0..<128 where abs(l[i]) > max(0.01, top * 1.5) && found == nil { found = b * 128 + i; top = abs(l[i]) }
                        }
                        return found
                    }
                    _ = run(200, click: nil)
                    takes.press()
                    let heard = run(300, click: 9_600 + lag)
                    takes.press()
                    let taped = takes.saved.last?.tape?.count == 1
                    mixer.inputLag = 0
                    _ = run(200, click: nil)
                    takes.play(takes.saved.count - 1)
                    var waits = 0
                    while !mixer.tape.playing, waits < 200 { _ = run(1, click: nil); waits += 1 }
                    let again = run(290, click: nil)
                    let off = again.map { $0 - 9_600 } ?? 99_999
                    _ = run(60, click: nil)
                    check("performance: what an input played lands where it was played", taped && heard != nil && abs(off) <= 128 && !takes.playing,
                          "duyulan \(heard ?? -1), geri çalınan \(again ?? -1) (hedef 9600), kayma \(Double(off) / 48) ms")
                    let jumps = InputTape.gap(1.6, 4) == 0 && InputTape.gap(4, 0) == 0 && abs(InputTape.gap(2, 2.02) - 0.02) < 1e-9
                    // REC and the sequencer's start in the same moment: the transport goes somewhere else in between.
                    takes.press(); pads.setRunning(true); mixer.inputLag = 0
                    _ = run(150, click: 4_800)
                    pads.setRunning(false); takes.press()
                    let from = takes.saved.last?.tape?.first?.from ?? 9
                    takes.delete(takes.saved.count - 1)
                    check("performance: REC with the sequencer's start keeps the inputs in place", jumps && abs(from) < 0.02, "baş \(from) sn")
                    let file = takes.saved.last?.tape?.first.map { TakeModel.folder.appendingPathComponent($0.name).path } ?? ""
                    let there = FileManager.default.fileExists(atPath: file)
                    takes.delete(takes.saved.count - 1)
                    // Nothing is kept of an input that made no sound.
                    takes.press(); app.synth.knobs["cutoff"]!.set(0.5); _ = run(60, click: nil); app.synth.knobs["cutoff"]!.set(0.6); takes.press()
                    let quiet = takes.saved.last?.tape == nil
                    takes.delete(takes.saved.count - 1)
                    check("performance: the sound of an input comes and goes with it", there && !FileManager.default.fileExists(atPath: file) && quiet, "dosya \(there), sessiz girişte yok \(quiet)")
                    mixer.inputLive = wasLive; mixer.inputLag = wasLag; app.input.strip.monitor = wasMonitor
                }
                // A plug-in's settings, turned as its own panel turns them.
                if app.plugins.loadSound("inst0", "gm:0"), let unit = app.plugins.unit("inst0"), let id = unit.turnable.first {
                    func wait(_ s: Double) { RunLoop.main.run(until: Date() + s) }
                    let old = unit.setting(id)
                    takes.press(); wait(0.15); go(0.3)
                    unit.turn(id, old + 3); wait(0.6); go(0.3)
                    unit.turn(id, old + 6); wait(0.6); go(0.3)
                    takes.press()
                    let kept = TakeModel.unpack([TakeModel.Event].self, takes.saved.last?.moves ?? Data())?.filter { $0.k == .plug }.map { $0.v ?? 0 } ?? []
                    unit.turn(id, old - 5)
                    takes.play(takes.saved.count - 1)
                    var seen: [Float] = []
                    while takes.playing, seen.count < 2000 { go(0.003); let v = unit.setting(id); if seen.last != v { seen.append(v) } }
                    check("performance: a plug-in's settings move again", kept == [old + 3, old + 6] && seen == [old, old + 3, old + 6, old - 5], "\(unit.turnable.count) ayar, kayıt \(kept), oynatma \(seen)")
                    takes.delete(takes.saved.count - 1)
                    app.plugins.remove("inst0")
                }
                _ = before
                takes.hostClock = { CACurrentMediaTime() }
                pads.stopAll(); seq.state = state; app.setManualBPM(bpm); app.setArp(false); pads.go(to: .drums)
            }
            // WAVES: the sums on screen are the ones the sound is made with.
            do {
                let e = Synth(sr: 48000), p = e.params, mixer = Mixer(sampleRate: 48000)
                p.osc1Wave = 0; p.oscMix = 0; p.sub = 0; p.noise = 0; p.unison = 1; p.lfoCutoff = 0; p.lfoPitch = 0; p.cutoff = 0.55; p.keyTrack = 0.5; p.envAmount = 0.4; p.fS = 0.5; p.reso = 0.1
                let l = UnsafeMutablePointer<Float>.allocate(capacity: 480), r = UnsafeMutablePointer<Float>.allocate(capacity: 480)
                defer { l.deallocate(); r.deallocate() }
                let ring = mixer.synthScope(0)
                func play(_ note: Int) {
                    e.noteOn(note, velocity: 0.9)
                    for _ in 0..<100 { e.render(l, r, 480, clock: BeatClock()); for k in 0..<480 { ring[mixer.synthScopeAt[0] & Mixer.synthScopeMask] = (l[k] + r[k]) / 2; mixer.synthScopeAt[0] += 1 } }
                }
                play(57)
                var m = WaveMath(p: p)
                m.note = e.watchNote; m.hz = Double(e.watchFreq); m.velocity = Double(e.watchVel); m.filterEnv = Double(e.watchFenv)
                let cutOff = abs(m.cut / Double(e.watchCut) - 1)
                let meter = HarmonicMeter(); meter.read(mixer, instrument: 0)
                // Harmonic 3 over harmonic 1: a third as loud from the saw, and what the filter takes from each.
                let measured = meter.db(at: m.hz * 3, sampleRate: 48000) - meter.db(at: m.hz, sampleRate: 48000)
                let expected = -20 * log10(3.0) + m.filter(m.hz * 3, cut: m.cut) - m.filter(m.hz, cut: m.cut)
                check("waves: the sums are the sound's", cutOff < 0.02 && abs(m.hz - 220) < 0.5 && abs(measured - expected) < 2.5,
                      "kesim farkı %\(String(format: "%.2f", cutOff * 100)), 3. harmonik ölçülen \(String(format: "%.1f", measured)) hesap \(String(format: "%.1f", expected)) dB")
            }
            // CATCH: every ready groove, struck loosely by a hand at five tempos, is found again.
            do {
                var seed: UInt64 = 7, tried = 0, tempo = 0, exact = 0
                func random() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 33) / Double(1 << 31) }
                func loose(_ s: Double) -> Double { sqrt(-2 * log(random() + 1e-9)) * cos(2 * .pi * random()) * s }
                for groove in PadsModel.library.flatMap(\.grooves) { for bpm in [84.0, 97, 110, 124, 138] {
                    let rows = Array(groove.rows.prefix(3)).map { ($0.pad, Array($0.steps)) }, wide = rows.map { $0.1.count }.max() ?? 16
                    var hits: [BeatFinder.Hit] = [], drift = 0.0
                    for k in 0...(wide * 3) { drift += loose(0.002); for (pad, row) in rows where row[k % row.count] != "." && (k < wide * 3 || pad == rows[0].0) {
                        hits.append(.init(t: 9 + Double(k) * 15 / bpm + drift + loose(0.014), pad: pad, vel: 0.8)) } }
                    tried += 1
                    guard let f = BeatFinder.find(hits), abs(f.bpm - bpm) < 2 else { continue }
                    tempo += 1
                    if rows.allSatisfy({ pad, row in (0..<(f.bars * 16)).allSatisfy { (row[$0 % row.count] != ".") == (f.cells[pad]?[$0] != nil) } }) { exact += 1 }
                } }
                check("catch finds the beat", Double(tempo) >= 0.93 * Double(tried) && Double(exact) >= 0.9 * Double(tried), "\(tried) ritimde tempo \(tempo), ritmin aynısı \(exact)")
                check("catch asks for more", BeatFinder.find([]) == nil && BeatFinder.find([.init(t: 1, pad: 0, vel: 1), .init(t: 1.5, pad: 4, vel: 1)]) == nil, "")
                // By hand, from the key: written, played, half the tempo, moved, and taken back.
                let c = app.catcher, pads = app.pads, bpmWas = app.manualBPM
                var clock = 100.0; c.now = { clock }
                pads.stopAll(); pads.go(to: .drums); seq.state = SeqState(); seq.setDrum(9, 3, 90); app.setManualBPM(140)
                seq.metronome = true; let clicks = mixer.clickTo == Double.infinity
                c.press()
                let quiet = mixer.clickTo == -Double.infinity && c.listening && seq.recordSign(at: 0)?.text == "PLAY IT"
                for k in 0..<16 { clock = 100 + Double(k) * 0.6 + Double(k % 3) * 0.006; let t = pads.drumTriggers[k % 2 == 0 ? 0 : 4]; t.press(); t.release(); seq.tick() }
                clock += 2.3; seq.tick()
                func row(_ pad: Int) -> [Int] { (0..<seq.steps(seq.edit)).filter { drums.step(seq.edit, pad, $0) > 0 } }
                let written = app.manualBPM == 100 && row(0) == [0, 8] && row(4) == [4, 12] && row(9).isEmpty && pads.running && !c.listening && mixer.clickTo == Double.infinity
                let said = "\(app.manualBPM) BPM, kick \(row(0)), snare \(row(4))"
                c.move(1); let moved = row(0) == [1, 9] && c.found != nil
                app.setManualBPM(103); c.move(-1); let kept = app.manualBPM == 103 && row(0) == [0, 8]
                c.scale(2); let doubled = app.manualBPM == 200 && c.found != nil
                c.scale(0.5); let halved = app.manualBPM == 100 && row(0) == [0, 8]
                c.undo(); let back = app.manualBPM == 140 && row(0).isEmpty && row(9) == [3] && c.found == nil
                let loud = seq.clickLevel; seq.clickLevel = 2; let two = mixer.clickLevel; seq.clickLevel = 0; let quietly = two == 0.4 && mixer.clickLevel == 0.1; seq.clickLevel = loud
                seq.metronome = false; let off = mixer.clickTo == -Double.infinity
                check("catch from the pads", quiet && written && moved && kept && doubled && halved && back, "\(said), sessiz \(quiet), kaydı \(moved), elle tempo kalır \(kept), ×2 \(doubled), ÷2 \(halved), geri \(back)")
                check("metronome", clicks && off && quietly, "")
                // On a second kit it goes to that kit's track, and the drums keep theirs.
                if let two = app.addDrums() {
                    pads.go(to: .instrument(two.index)); clock = 200; c.press()
                    for k in 0..<16 { clock = 200 + Double(k) * 0.5; let t = pads.triggers[k % 2 == 0 ? 0 : 5]; t.press(); t.release(); seq.tick() }
                    c.press()
                    let steps = seq.lane(for: two.index).map { seq.notes(ofLane: $0).map { $0.note * 100 + $0.step }.sorted() } ?? []
                    let onKit = steps == [3600, 3608, 4104, 4112] && row(9) == [3] && app.manualBPM == 120
                    c.undo()
                    let kitBack = seq.lane(for: two.index).map { seq.notes(ofLane: $0).isEmpty } == true
                    check("catch on a second kit", onKit && kitBack, "\(steps), geri \(kitBack)")
                    let out = app.strip(at: two.out)
                    check("knobs on a second kit", out != nil && pads.param(ofKnob: "hand.level") === out?.fader
                        && pads.param(ofKnob: PadsModel.channelFilter) === out?.filter && [out?.lo, out?.mid, out?.hi].contains { $0 === pads.param(ofKnob: "hand.3") }, "")
                    pads.stopAll(); app.removeInstrument(two.index); pads.go(to: .drums)
                }
                c.now = { CACurrentMediaTime() }; pads.stopAll(); app.setManualBPM(bpmWas); seq.state = SeqState()
            }
            // Presets of the performer's own: a synth sound and an effect unit kept as files, put back exactly,
            // the effects on another unit too; VOLUME and the unit's ON stay; the session remembers the name.
            do {
                let mine = app.presets, synth = app.instruments[0].synth, one = app.fx[0], two = app.fx[2]
                let arpWas = (synth.arpMode, synth.arpRate, synth.arpOctaves, synth.engine.params.arpOn), presetWas = synth.preset
                synth.apply(preset: 5); synth.setWave(0, 3); synth.setWave(1, 1)
                synth.knobs["cutoff"]?.set(0.12); synth.knobs["lfoCut"]?.set(0.52)
                synth.setArp(mode: 2, rate: 4, octaves: 2); app.setArp(true)
                let was = synth.knobs.mapValues(\.value)
                let kept = mine.keep(synth: synth, as: " Test / Pluck ")
                let named = synth.own == "Test - Pluck" && app.sessionNow().instruments.first?.own == "Test - Pluck"
                synth.apply(preset: 0); app.setArp(false); synth.setArp(mode: 0, rate: 1, octaves: 1); synth.knobs["volume"]?.set(0.33)
                let left = synth.own == nil
                mine.refresh()
                let found = mine.useSynth(named: "test - pluck", on: synth)
                let same = synth.knobs.allSatisfy { $0.key == "volume" ? abs($0.value.value - 0.33) < 0.001 : abs($0.value.value - was[$0.key]!) < 0.0001 }
                    && synth.wave1 == 3 && synth.wave2 == 1 && synth.arpMode == 2 && synth.arpRate == 4 && synth.arpOctaves == 2 && synth.engine.params.arpOn
                check("synth preset of one's own", kept && named && left && found && same, "saklandı \(kept), adı \(named), hazır preset adı siler \(left), bulundu \(found), aynı ses \(same)")
                func look(_ u: FXUnitModel) -> [String] { u.slots.indices.map { "\(u.slots[$0].type.rawValue) \(u.unit.slots[$0].on) \(u.slots[$0].amount.value) \(u.slots[$0].param.value)" } + ["\(u.mix.value)"] }
                func hold(_ u: FXUnitModel) -> FXPreset { FXPreset(name: "", mix: u.mix.value, slots: u.slots.indices.map { .init(type: u.slots[$0].type.rawValue, on: u.unit.slots[$0].on, amount: u.slots[$0].amount.value, param: u.slots[$0].param.value) }) }
                let before = (hold(one), hold(two)), power = two.unit.on
                one.slots[0].setType(.crush); one.slots[1].setType(.reverb); one.slots[2].setType(.gater)
                app.setSlot(0, 0, on: false); app.setSlot(0, 1, on: true); app.setSlot(0, 2, on: true)
                one.slots[1].amount.set(0.63); one.slots[2].param.set(0.47); one.mix.set(0.8)
                let fxKept = mine.keep(unit: one, as: "Test Unit"), want = look(one)
                engine.run("fx(3).preset('test unit')", name: "fxpreset", onTheBar: false); advance(beats: 0.1); engine.stopAll()
                let onOther = look(two) == want && two.unit.on == power
                check("effect preset of one's own", fxKept && onOther, "saklandı \(fxKept), öteki birimde aynı \(onOther)")
                mine.deleteSynth("Test - Pluck"); mine.deleteFX("Test Unit")
                check("presets are deleted", mine.synths.allSatisfy { $0.name != "Test - Pluck" } && mine.effects.isEmpty, "")
                mine.use(before.0, on: one); mine.use(before.1, on: two); mine.unitName = [:]
                synth.apply(preset: presetWas); synth.knobs["volume"]?.reset(); app.setArp(arpWas.3); synth.setArp(mode: arpWas.0, rate: arpWas.1, octaves: arpWas.2)
            }
            // A second drum machine: a kit of its own on a track of its own. Its notes strike its drums and
            // never the main ones; the pads are its sixteen drums and record on its track; it is kept whole.
            seq.state = SeqState()
            // Added by hand it shows in the main instrument block; a block of its own comes only when asked for.
            if app.layout.shown.contains(.synth) {
                let blocks = app.layout.tree.blocks, page = app.synthPage, target = app.pads.target
                if let added = app.addDrums(show: true) {
                    let inMain = app.layout.tree.blocks == blocks && app.synthPage == added.index && !app.drumsInFront && app.pads.target == .instrument(added.index)
                    let offered = app.layout.closed.contains(.synth(of: added.index))
                    app.removeInstrument(added.index)
                    check("second kit: shows in the instrument block, without a block of its own", inMain && offered && app.synthPage == 0, "ana blokta \(inMain), LAYOUT'ta \(offered)")
                }
                app.synthPage = page; app.pads.go(to: target)
            } else { check("second kit: shows in the instrument block, without a block of its own", false, "ana blok yok") }
            if let two = app.addDrums(), let kit = two.kit {
                let pads = app.pads, was = (pads.mode, pads.latch, pads.repeatOn), eng = kit.machine
                let named = two.name == "DRUMS 2" && two.out == app.routes[Mixer.routeDrums]
                seq.setDrum(0, 0, 100)
                kit.setSteps(4, "....x.......x...")
                kit.setSteps(7, "x.x.")
                let lane = seq.lane(for: two.index) ?? -1
                mixer.transportReset = true
                advance(beats: 0.5)
                advance(beats: (4 - mixer.transport.truncatingRemainder(dividingBy: 4)) - 0.02)
                let main = drums.hits[4], kicks = drums.hits[0], own = (eng.hits[4], eng.hits[7], eng.hits[0])
                app.pads.setRunning(true)
                advance(beats: 4)
                let apart = drums.hits[4] == main && drums.hits[0] - kicks == 1 && eng.hits[4] - own.0 == 2 && eng.hits[7] - own.1 == 2 && eng.hits[0] == own.2
                check("second drums play their own track", named && lane >= 0 && apart,
                      "ad ve çıkış: \(named), ikinci kitte snare \(eng.hits[4] - own.0) (2) perc \(eng.hits[7] - own.1) (2) kick \(eng.hits[0] - own.2) (0), ilk davulda kick \(drums.hits[0] - kicks) (1) snare \(drums.hits[4] - main) (0)")
                app.pads.setRunning(false)
                // The pads: names, latch without REPEAT lets go, REPEAT strikes again and again.
                pads.go(to: .instrument(two.index))
                pads.latch = true; pads.setRepeat(on: false)
                let labels = (0..<16).map { pads.label($0) } == DrumKit.names
                var before = eng.hits[5]
                pads.triggers[5].press(); advance(beats: 0.25); pads.triggers[5].release()
                let once = eng.hits[5] - before == 1 && !pads.holding(5)
                pads.latch = false
                // A key of the keyboard two octaves up is a drum as well.
                before = eng.hits[8]
                two.synth.noteDown(key: 900, note: 36 + 8 + 32); advance(beats: 0.1); two.synth.noteUp(key: 900)
                let anyKey = eng.hits[8] - before == 1
                check("second drums on the pads", labels && once && anyKey, "adlar \(labels), LATCH tek vuruşta takılmadı \(once), her tuş bir davul \(anyKey)")
                // Erasing one drum leaves the rest; undo brings it back.
                func count(_ pad: Int) -> Int { seq.notes(ofLane: lane).filter { $0.note == DrumMachine.note(ofPad: pad) }.count }
                seq.erase(notes: [DrumMachine.note(ofPad: 4)], instrument: two.index)
                let erased = count(4) == 0 && count(7) == 2
                seq.undo()
                let undone = count(4) == 2 && count(7) == 2
                kit.applyGroove(folder: 0, 0)
                let groove = PadsModel.library[0].grooves[0].rows.allSatisfy { row in count(row.pad) == Array(row.steps).filter { $0 != "." }.count }
                    && drums.step(0, 0, 0) == 100 && seq.notes(ofLane: lane).allSatisfy { $0.length == 1 }
                check("second drums: erase, undo, groove", erased && undone && groove, "silindi \(erased), geri geldi \(undone), groove \(groove)")
                // The record key writes what the pads play on this kit's track, one step long, and nothing on the drums.
                kit.clear()
                let mainBefore = (0..<16).map { p in (0..<64).map { drums.step(0, p, $0) } }
                seq.recordPressed()
                for _ in 0..<40 where !seq.recording { advance(beats: 0.25) }
                let began = seq.recording
                advance(beats: 1)
                pads.triggers[6].press(); advance(beats: 0.9); pads.triggers[6].release()
                advance(beats: 0.2)
                let onTrack = seq.notes(ofLane: lane).map(\.note) == [DrumMachine.note(ofPad: 6)] && seq.notes(ofLane: lane).first?.length == 1
                pads.stopAll()
                let mainSame = (0..<16).map { p in (0..<64).map { drums.step(0, p, $0) } } == mainBefore
                check("second drums are recorded on their own track", began && onTrack && mainSame, "kayıt başladı \(began), kendi izinde tek adım \(onTrack), ilk davul aynı \(mainSame)")
                // Its kick is among the block's kicks, which DUCK follows; its snare is not.
                eng.hit(4, velocity: 1); mixer.render(block, l, r, cueL: nil, cueR: nil)
                let still = mixer.clock.kicks.0 < 0
                eng.hit(0, velocity: 1); mixer.render(block, l, r, cueL: nil, cueR: nil)
                check("second drums reach DUCK", still && mixer.clock.kicks.0 >= 0, "snare sayılmadı \(still), kick \(mixer.clock.kicks.0)")
                // Kits are apart, the switch and VOLUME work.
                let mainKit = pads.variants
                kit.setKit(2); kit.off[4] = true; kit.level[7] = 0.5
                let muted: Bool = { let b = eng.hits[4]; eng.hit(4, velocity: 1); advance(beats: 0.1); return eng.hits[4] == b }()
                let apartKits = pads.variants == mainKit && kit.variants == DrumKit.kits[2].pads && kit.kitName == DrumKit.kits[2].name
                func loud(_ volume: Float) -> Float {
                    let l = allocFloats(512), r = allocFloats(512); defer { l.deallocate(); r.deallocate() }
                    let m = DrumMachine(sr: 48000); var sum: Float = 0
                    var note = UInt32(36) << 16 | UInt32(100) << 24
                    m.render(l, r, 512, clock: BeatClock(), notes: &note, noteCount: 1, level: volume)
                    for _ in 0..<8 { m.render(l, r, 512, clock: BeatClock(), level: volume); for k in 0..<512 { sum += abs(l[k]) } }
                    return m.kicks.0 < 0 ? sum : -1
                }
                let full = loud(1), half = loud(0.5)
                check("second drums: kit, switch and level", muted && apartKits && full > 1 && abs(half / full - 0.5) < 0.01, "kapalı davul sustu \(muted), kitler ayrı \(apartKits), ses \(full) → \(half)")
                // What a session keeps of it, through the file's own form, on an instrument made anew.
                let kept = app.sessionNow().instruments.first { $0.index == two.index }
                let back = kept.flatMap { try? JSONDecoder().decode(SavedInstrument.self, from: JSONEncoder().encode($0)) }
                let old = try? JSONDecoder().decode(SavedInstrument.self, from: Data(#"{"index":3,"name":"X","out":0,"waves":[0,0],"preset":0,"arp":[0,2,1],"octave":0}"#.utf8))
                app.removeInstrument(two.index)
                let gone = app.instrument(two.index) == nil && seq.lane(for: two.index) == nil && pads.noteKit == nil
                let again = app.addInstrument(at: two.index, name: "DRUMS 2", kit: back?.kit != nil)
                if let k = back?.kit { again?.kit?.restore(k) }
                let whole = again?.kit?.variants == DrumKit.kits[2].pads && again?.kit?.off[4] == true && again?.kit?.level[7] == 0.5
                check("second drums are kept with the session", gone && whole && old != nil && old?.kit == nil, "silindi \(gone), geri geldi \(whole), eski dosya okunur \(old != nil)")
                app.removeInstrument(two.index)
                // From a file: made by name, played, and gone when the file stops.
                engine.run("const two = drums.more('DRUMS 9'); two.kit('Hard'); two.seq('kick*4', { cycle: 4 }); two.steps('hat', 'x...')", name: "davul2", onTheBar: false)
                advance(beats: 4.1)
                let nine = app.instruments.first { $0.name == "DRUMS 9" }, struck = nine?.kit?.machine.hits[0] ?? 0, hard = nine?.kit?.kitName
                let wrote = nine.flatMap { seq.lane(for: $0.index) }.map { seq.notes(ofLane: $0).count } ?? 0
                engine.stopAll()
                check("second drums from a file", (4...5).contains(struck) && hard == "Hard" && wrote == 1, "\(struck) kick (4 ya da 5), kit \(hard ?? "-"), adım \(wrote)")
                for i in app.instruments where i.name == "DRUMS 9" { app.removeInstrument(i.index) }
                pads.go(to: .drums); pads.mode = was.0; pads.latch = was.1; pads.setRepeat(on: was.2)
            }
            // Tracks on their own patterns. The drums stay on A while a lane plays C; the lane goes to D at
            // the end of its own pattern while the drums go on; ALL's letters put every track on one;
            // the page and the pads go together; a lane keeps its pattern when saved.
            seq.state = SeqState()
            if let other = app.addInstrument(name: "TRK") {
                let eng = other.synth.engine
                seq.setDrum(0, 0, 100)                                             // A: a kick on each bar
                seq.select(2, track: .drums); seq.setDrum(4, 0, 100); seq.select(0, track: .drums)   // C: a snare, never played here
                let lane = seq.ensureLane(for: other.index)
                seq.selectLane(lane)
                let followed = seq.page == .instrument(other.index) && app.pads.target == .instrument(other.index)
                seq.select(2, track: .lane(lane))
                seq.addNote(note: 50, step: 0, length: 2)                         // the lane's C
                seq.select(3, track: .lane(lane)); seq.addNote(note: 53, step: 8, length: 2); seq.select(2, track: .lane(lane))   // its D
                let own = seq.edit == 0 && seq.noteEdit == 2 && seq.notes[2].map(\.note) == [50] && seq.notes[0].isEmpty
                mixer.transportReset = true
                advance(beats: 0.5)
                advance(beats: (4 - mixer.transport.truncatingRemainder(dividingBy: 4)) - 0.02)
                var kicks = drums.hits[0], snares = drums.hits[4], notes = eng.flashCount
                app.pads.setRunning(true)
                advance(beats: 8)
                let together = drums.hits[0] - kicks == 2 && drums.hits[4] == snares && eng.flashCount - notes == 2
                // The lane to D while it plays: it waits for the end of its bar, the drums do not move.
                seq.select(3, track: .lane(lane))
                let waiting = seq.queued(ofLane: lane) == 3 && seq.playing(ofLane: lane) == 2 && seq.playing == 0 && seq.queued == nil
                advance(beats: 4.5)
                let switched = seq.playing(ofLane: lane) == 3 && seq.playing == 0
                kicks = drums.hits[0]; notes = eng.flashCount
                advance(beats: 4)
                let onD = drums.hits[0] - kicks == 1 && eng.flashCount - notes == 1 && eng.flashCount > 0
                // ALL's letter B: every track waits for the end of the longest pattern, then all are on B.
                seq.select(1)
                let allWait = seq.queued == 1 && seq.queued(ofLane: lane) == 1
                advance(beats: 4.5)
                let allOn = seq.playing == 1 && seq.playing(ofLane: lane) == 1 && seq.edit == 1 && seq.pattern(ofLane: lane) == 1
                app.pads.setRunning(false)
                // The pads to the drums: the page follows. Saved and read back, the lane keeps its pattern.
                app.pads.go(to: .drums)
                let pageFollows = seq.page == .drums
                seq.select(3, track: .lane(lane))
                let saved = try? JSONEncoder().encode(seq.state)
                seq.state = SeqState()
                if let saved, let back = try? JSONDecoder().decode(SeqState.self, from: saved) { seq.state = back }
                let kept = seq.pattern(ofLane: seq.lane(for: other.index) ?? 0) == 3 && seq.edit == 1
                check("sequencer tracks on their own patterns", followed && own && together && waiting && switched && onD && allWait && allOn && pageFollows && kept,
                      "sayfa ve pad: \(followed), kendi pattern'i: \(own), birlikte çaldı: \(together), bekledi: \(waiting), geçti: \(switched), D'de: \(onD), hepsi bekledi: \(allWait), hepsi B'de: \(allOn), pad'ler sayfayı çevirdi: \(pageFollows), kaydedildi: \(kept)")
                seq.state = SeqState()
                app.removeInstrument(other.index)
            }
            // The drums do not push the rest of the mix down. A chord held on the first synth and a house
            // groove from the sequencer at the desk's own levels: the master limiter, which turns the whole
            // mix down when it goes past its ceiling, must hardly move, or the synth ducks on every kick.
            do {
                seq.state = SeqState()
                app.pads.setRunning(false)
                let house = PadsModel.library.firstIndex { $0.folder == "House" } ?? 0
                app.pads.applyGroove(folder: house, 0)
                for n in [57, 60, 64] { mixer.synth.noteOn(n, velocity: 0.85) }
                advance(beats: 2)
                func worst(_ beats: Double) -> (cut: Float, peak: Float, rms: Float) {
                    var cut: Float = 0, peak: Float = 0, sum: Double = 0, count = 0
                    let blocks = Int(beats * 60 / mixer.manualBPM * mixer.sr) / block
                    for _ in 0..<blocks {
                        engine.tick(); app.seq.tick()
                        mixer.render(block, l, r, cueL: nil, cueR: nil)
                        cut = max(cut, mixer.limiting)
                        for i in 0..<block { peak = max(peak, abs(l[i])); sum += Double(l[i] * l[i]); count += 1 }
                    }
                    return (-20 * log10(max(1e-6, 1 - cut)), peak, Float((sum / Double(max(1, count))).squareRoot()))
                }
                let alone = worst(4)
                app.pads.setRunning(true)
                let together = worst(8)
                mixer.synth.allNotesOff(); advance(beats: 2)
                let drumsAlone = worst(8)
                let gap = 20 * log10(drumsAlone.rms / max(1e-6, alone.rms))
                app.pads.setRunning(false)
                mixer.synth.allNotesOff()
                seq.state = SeqState()
                // And at the desk's own levels a plain chord is not buried: within 14 dB of the drums (it was 22).
                check("the drums do not push the rest of the mix down, and a chord is heard beside them", together.cut < 1.5 && gap < 14,
                      String(format: "limiter davulla %.1f dB kısıyor; akor %.1f dBFS, davul %.1f dBFS, fark %.1f dB", together.cut, 20 * log10(max(1e-6, alone.rms)), 20 * log10(max(1e-6, drumsAlone.rms)), gap))
            }
            // The LOOPS pads. The drums' four-on-the-floor kept on pad 1, then pattern A changed to snares.
            // With the sequencer standing still, holding pad 1 plays the kicks alone and letting go stops it
            // again; with LATCH a press starts it and a second press stops it; with the sequencer running it
            // plays in A's place and A comes back. Nothing is written into A unless asked. An empty pad keeps
            // what an instrument was heard playing; a silent track is not kept.
            do {
                seq.state = SeqState()
                app.pads.setRunning(false)
                let latchWas = app.pads.latch
                app.pads.latch = false
                for k in [0, 4, 8, 12] { seq.setDrum(0, k, 100) }
                seq.keepLoop(at: 0, track: .drums)
                for k in [0, 4, 8, 12] { seq.setDrum(0, k, 0) }
                for k in [4, 12] { seq.setDrum(4, k, 100) }
                let kept = seq.padLoops[0]?.name == "DRUMS 1" && seq.padLoops[0]?.hits.count == 12
                mixer.transportReset = true
                advance(beats: 0.5)
                advance(beats: (4 - mixer.transport.truncatingRemainder(dividingBy: 4)) - 0.1)
                var k0 = drums.hits[0], s0 = drums.hits[4]
                seq.loopDown(0)
                advance(beats: 4)
                let alone = drums.hits[0] - k0 == 4 && drums.hits[4] == s0 && seq.loopPlaying(0) && seq.running
                seq.loopUp(0)
                advance(beats: 1)
                let stoppedAgain = !seq.running && !seq.loopPlaying(0) && seq.drum(0, 0) == 0 && seq.drum(4, 4) > 0
                // LATCH: on with one press, off with the next.
                app.pads.latch = true
                seq.loopDown(0); seq.loopUp(0)
                k0 = drums.hits[0]
                advance(beats: 4)
                let latched = seq.loopPlaying(0) && drums.hits[0] - k0 == 4
                seq.loopDown(0); seq.loopUp(0)
                let latchOff = !seq.loopPlaying(0) && !seq.running
                // LATCH, from one loop to another of the same track and back: every press is heard at once. A loop
                // held over a latched one (LATCH off again) gives way to it when let go, and one press ends that.
                seq.keepLoop(at: 3, track: .drums)
                let line = seq.ensureLane(for: 0), page = seq.page
                for (pad, note) in [(4, 45), (5, 48)] {
                    seq.selectLane(line); seq.clearNotes(); seq.addNote(note: note, step: 0, length: 2)
                    seq.keepLoop(at: pad, track: .lane(line))
                }
                seq.clearNotes(); seq.page = page
                app.pads.latch = true
                func tap(_ pad: Int) { seq.loopDown(pad); seq.loopUp(pad); advance(beats: 0.5) }
                var there: [Bool] = []
                for (one, two) in [(0, 3), (4, 5)] {
                    tap(one); tap(two); there.append(seq.loopPlaying(two) && !seq.loopPlaying(one))
                    tap(one); there.append(seq.loopPlaying(one) && !seq.loopPlaying(two))
                    app.pads.latch = false
                    seq.loopDown(two); advance(beats: 0.5); there.append(seq.loopPlaying(two))
                    seq.loopUp(two); advance(beats: 0.5); there.append(seq.loopPlaying(one) && seq.running)
                    tap(one); there.append(!seq.loopPlaying(one) && !seq.running)
                    app.pads.latch = true
                }
                check("LATCH on the LOOPS pads: from one loop to another and back with one press each", there.allSatisfy { $0 }, "\(there)")
                app.pads.latch = false
                // A note that lasts the whole bar is heard from the moment its pad goes down, not from the next
                // bar on, and ends when the pad is let go.
                seq.selectLane(line); seq.clearNotes(); seq.addNote(note: 52, step: 0, length: 16)
                seq.keepLoop(at: 5, track: .lane(line)); seq.clearNotes(); seq.page = page
                app.pads.setRunning(true)
                advance(beats: 5.4 - mixer.transport.truncatingRemainder(dividingBy: 4))
                seq.loopDown(5); advance(beats: 0.4)
                let late = mixer.synth.isNoteActive(52)
                seq.loopUp(5); advance(beats: 0.4)
                check("a long note on a LOOPS pad is heard at once, whenever the pad is pressed", late && !mixer.synth.isNoteActive(52), "basınca \(late), bırakınca sustu \(!mixer.synth.isNoteActive(52))")
                app.pads.setRunning(false)
                for pad in 3...5 { seq.clearLoop(at: pad) }
                // Running: the loop plays in A's place and A comes back; the sequencer goes on.
                app.pads.setRunning(true)
                advance(beats: (4 - mixer.transport.truncatingRemainder(dividingBy: 4)) - 0.1)
                k0 = drums.hits[0]; s0 = drums.hits[4]
                seq.loopDown(0)
                advance(beats: 4)
                let inPlace = drums.hits[0] - k0 == 4 && drums.hits[4] == s0
                seq.loopUp(0)
                advance(beats: 0.6)
                s0 = drums.hits[4]
                advance(beats: 4)
                let back = drums.hits[4] - s0 == 2 && seq.running && seq.drum(0, 0) == 0
                app.pads.setRunning(false)
                // An instrument heard playing (here from outside the sequencer) is kept from what was heard.
                mixer.synth.noteOn(57, velocity: 0.8)
                advance(beats: 5)
                seq.keepLoop(at: 1, track: .lane(seq.ensureLane(for: 0)))
                mixer.synth.noteOff(57)
                advance(beats: 1)
                let heard = seq.padLoops[1]?.notes.contains { $0.note == 57 } == true
                // A track that has played nothing is not kept, and the face says why.
                var refused = false
                if let quiet = app.addInstrument(name: "QUIET") {
                    seq.keepLoop(at: 2, track: .lane(seq.ensureLane(for: quiet.index)))
                    refused = seq.padLoops[2] == nil && seq.loopNote.contains("QUIET")
                    app.removeInstrument(quiet.index)
                }
                // Written for good only when asked.
                seq.commitLoop(0)
                let committed = seq.drum(0, 0) > 0 && seq.drum(4, 4) == 0
                let saved = seq.state
                seq.state = SeqState()
                seq.state = saved
                let stays = seq.padLoops[0]?.name == "DRUMS 1" && seq.padLoops[1] != nil
                check("the LOOPS pads: kept from what plays, played while held or latched, the drums silent otherwise, written only when asked",
                      kept && alone && stoppedAgain && latched && latchOff && inPlace && back && heard && refused && committed && stays,
                      "saklandı \(kept), dururken yalnız döngü \(alone), bırakınca durdu \(stoppedAgain), LATCH açık \(latched) kapalı \(latchOff), çalarken yerinde \(inPlace), geri döndü \(back), duyulandan saklandı \(heard), sessiz iz saklanmadı \(refused), istenince yazıldı \(committed), oturumda \(stays)")
                app.pads.setRunning(false)
                app.pads.latch = latchWas
                seq.state = SeqState()
            }
            // What the pads hold shows in the sequencer. A note latched on an instrument: after a whole bar its
            // track shows it as a live note while the pads go on playing it. Turned off on the pad, it is gone
            // from the track and silent. Latched again and kept with KEEP, it is in the track, the pads let go
            // and the sequencer plays it. The drums the same, with REPEAT.
            seq.state = SeqState()
            app.pads.setRunning(false)
            if let other = app.addInstrument(name: "HOLD") {
                let pads = app.pads
                let latchWas = pads.latch, repeatWas = pads.repeatOn, rateWas = pads.repeatRate
                func track() -> [SeqNote] { seq.lane(for: other.index).map { seq.notes(ofLane: $0) } ?? [] }
                pads.go(to: .instrument(other.index))
                pads.latch = true; pads.setRepeat(on: false)
                pads.triggers[0].press(); pads.triggers[0].release()
                advance(beats: 13)
                let live = pads.latched(instrument: other.index) && track().count == 1 && track().first?.live == true && !seq.running
                pads.triggers[0].press(); pads.triggers[0].release()                // the pad turned off
                advance(beats: 2)
                let off = track().isEmpty && !seq.running && !other.synth.engine.isNoteActive(other.synth.engine.activeLow == 0 ? 0 : 48) && other.synth.engine.activeLow == 0 && other.synth.engine.activeHigh == 0
                pads.triggers[0].press(); pads.triggers[0].release()                // on again
                advance(beats: 13)
                seq.keepLive(other.index)
                advance(beats: 1)
                let kept = track().count == 1 && track().first?.live == false && !pads.latched(instrument: other.index) && seq.running
                advance(beats: 4)
                let sounding = other.synth.engine.isNoteActive(track().first?.note ?? -1)
                // The drums: a kick latched with REPEAT four to the bar.
                app.pads.setRunning(false)
                seq.state = SeqState()
                pads.go(to: .drums)
                pads.latch = true; pads.setRepeat(on: true, rate: 2)
                pads.triggers[0].press(); pads.triggers[0].release()
                let drum = pads.drumLatched.first ?? -1
                advance(beats: 13)
                let liveKicks = (seq.liveDrums[max(0, drum)] ?? []).sorted()
                pads.triggers[0].press(); pads.triggers[0].release()                // turned off
                advance(beats: 1)
                let drumsOff = seq.liveDrums.isEmpty && (0..<16).allSatisfy { seq.drum(max(0, drum), $0) == 0 }
                pads.triggers[0].press(); pads.triggers[0].release()                // on again
                advance(beats: 13)
                seq.keepLiveDrums()
                advance(beats: 1)
                let kicks = (0..<16).filter { seq.drum(max(0, drum), $0) > 0 }
                let drumsKept = drum >= 0 && liveKicks == [0, 4, 8, 12] && drumsOff && kicks == [0, 4, 8, 12] && !pads.drumsLatched && seq.running
                check("what the pads hold shows in the sequencer; off silences it, KEEP writes it in", live && off && kept && sounding && drumsKept,
                      "nota: tutarken canlı \(live), kapatınca gitti \(off), KEEP ile kaldı \(kept), sequencer'dan duyuluyor \(sounding); davul: tutarken \(liveKicks), kapatınca gitti \(drumsOff), KEEP ile \(kicks)")
                app.pads.setRunning(false)
                pads.latch = latchWas; pads.setRepeat(on: repeatWas, rate: rateWas)
                seq.state = SeqState()
                app.removeInstrument(other.index)
            }
            seq.state = SeqState()
            advance(beats: 1)
        }

        // Drum kits: every character of every pad is a real, different, well-behaved sound, and a
        // script can change the kit and a single sound by name.
        do {
            var silent = 0, loud = 0, same = 0, broken = 0
            var quietest = 100.0, loudest = -100.0
            for pad in 0..<DrumMachine.padCount {
                let plain = DrumKit.render(pad, variant: 0, sampleRate: 48_000)
                // The kit is balanced by loudness as the ear weighs it, not by peak: a driven sound at
                // the same peak is far louder than a clean one.
                let plainLoud = DrumKit.loudness(plain)
                for v in 0..<DrumKit.variants.count {
                    let t = DrumKit.render(pad, variant: v, sampleRate: 48_000)
                    defer {
                        let d = DrumKit.loudness(t) - plainLoud
                        // The hand drums are other instruments with levels of their own (checked with the kits' balance).
                        if v != 6 || !(DrumKit.handPads.contains(pad) || pad == 4) { quietest = min(quietest, d); loudest = max(loudest, d) }
                        if ProcessInfo.processInfo.environment["PULS_KITS"] != nil { print(String(format: "%@ %@ %+.1f dB", DrumKit.names[pad], DrumKit.variants[v], d)) }
                    }
                    var peak: Float = 0, differs = false
                    for i in 0..<t.frames {
                        if !t.l[i].isFinite || !t.r[i].isFinite { broken += 1; break }
                        peak = max(peak, abs(t.l[i]), abs(t.r[i]))
                        if v > 0, i < plain.frames, abs(t.l[i] - plain.l[i]) > 0.01 { differs = true }
                    }
                    if peak < 0.05 { silent += 1 }
                    if peak > 1.0 { loud += 1 }
                    if v > 0, !differs, t.frames == plain.frames { same += 1 }
                }
            }
            // No character may be much quieter or louder than the plain sound of its pad, and none goes past full scale.
            check("drum characters", silent == 0 && loud == 0 && same == 0 && broken == 0 && quietest > -6 && loudest < 4,
                  "\(DrumMachine.padCount * DrumKit.variants.count) ses: \(silent) sessiz, \(loud) tam ölçeği aşan, \(same) düz sesle aynı, \(broken) bozuk; düz sese göre yükseklik "
                  + String(format: "%+.1f … %+.1f dB", quietest, loudest))
            engine.stopAll()
            engine.run("drums.kit('sert'); drums.sound('hat', 'Derin'); done()", name: "kit-testi", onTheBar: false)
            advance(beats: 0.5)
            check("drum kit from a script", drums.variants[0] == 3 && drums.variants[15] == 1 && app.pads.kit == nil,
                  "kick \(DrumKit.variants[drums.variants[0]]), hat \(DrumKit.variants[drums.variants[15]])")
            app.pads.setKit(0)
            check("drum kit back to plain", app.pads.kit == 0 && drums.variants.allSatisfy { $0 == 0 }, app.pads.kitName)
        }

        // The hand wins: a ramp lets go of a knob the performer is holding, and stays off it afterwards.
        do {
            let knob = Registry.shared.params["synth.reso"]!
            knob.set(0.2, quiet: true)
            engine.stopAll()
            engine.run("ramp('synth.reso', 0, 8, 0.2, 0.9); at(8, () => done())", name: "el-testi", onTheBar: false)
            advance(beats: 2)
            let moving = knob.value
            knob.held = true
            knob.set(0.33, quiet: true)
            advance(beats: 2)
            let whileHeld = knob.value
            knob.held = false
            advance(beats: 2)
            check("hand wins over a ramp", moving > 0.25 && whileHeld == 0.33 && knob.value == 0.33,
                  String(format: "ramp %.2f, elde %.2f, bırakınca %.2f", moving, whileHeld, knob.value))
            engine.stopAll()
        }

        // Pre-listen: a second copy of the app, given the state and a file, hands back the sound.
        // Under `swift test` this process is the test runner, not Puls: the copy built beside it stands in.
        let debugCopy = FileManager.default.currentDirectoryPath + "/.build/debug/Puls"
        if let exe = Host.underXCTest ? (FileManager.default.fileExists(atPath: debugCopy) ? debugCopy : nil) : Bundle.main.executablePath {
            var state = PreviewState()
            state.snapshot = app.snapshots.capture()
            state.bpm = 120
            state.script = "drums.seq('kick*4, ~ clap ~ clap', { cycle: 4 }); synth.seq('a3 c4 e4 c4', { cycle: 4 })"
            state.name = "onizleme-testi"
            state.bars = 2
            let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            let stateURL = dir.appendingPathComponent("puls-onizleme.json"), outURL = dir.appendingPathComponent("puls-onizleme.wav")
            try? JSONEncoder().encode(state).write(to: stateURL)
            try? FileManager.default.removeItem(at: outURL)
            let p = Process()
            p.executableURL = URL(fileURLWithPath: exe)
            p.arguments = ["--preview", stateURL.path, outURL.path, "48000"]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try? p.run()
            p.waitUntilExit()
            let track = try? TrackLoader.load(url: outURL, sampleRate: 48000)
            var peak: Float = 0
            if let track { for i in 0..<track.frames { peak = max(peak, abs(track.l[i])) } }
            check("pre-listen", p.terminationStatus == 0 && (track?.duration ?? 0) > 3.5 && peak > 0.2,
                  String(format: "çıkış %d, %.1f s, tepe %.2f", p.terminationStatus, track?.duration ?? 0, peak))
        }

        // Snapshots: save, change, recall over four beats.
        let filter = Registry.shared.params["mixer.a.filter"]!
        filter.set(0.3)
        let name = "selftest-\(Int(Date().timeIntervalSince1970))"
        check("snapshot save", app.snapshots.save(name), name)
        filter.set(0.9)
        app.snapshots.recall(name, beats: 4)
        advance(beats: 2)
        let halfway = filter.value
        advance(beats: 2.5)
        check("snapshot morph", halfway > 0.35 && halfway < 0.85 && abs(filter.value - 0.3) < 0.001,
              String(format: "yarı yolda %.2f, sonunda %.2f", halfway, filter.value))
        app.snapshots.delete(name)
        filter.set(0.5)
        Registry.shared.params["mixer.b.filter"]?.set(0.5)
        mixer.synth.allNotesOff()

        // The grooves as they sound. Every groove of the library is written to the pattern and played
        // for two bars through the whole mixer, offline, and the sound that comes out is measured: its
        // peak, its loudness as the ear weighs it (K-weighted, like a loudness meter), and how the
        // energy is shared between the low end, the middle and the top. What is asserted:
        //   - nothing clips, and every groove is clearly there;
        //   - going from one groove to another never jumps: they sit within a few dB of each other;
        //   - a groove with a kick has its weight in the low end, and none is all hiss or all boom.
        do {
            let pads = app.pads
            let kitBefore = pads.variants, patternBefore = (0..<DrumMachine.padCount).map { p in (0..<16).map { pads.drums.step(p, $0) } }
            app.setManualBPM(124)
            struct Sound { var name: String; var peak: Float; var loud: Double; var low: Double; var mid: Double; var high: Double; var kick: Bool }
            var sounds: [Sound] = []
            let sr = mixer.sr
            for (f, folder) in PadsModel.library.enumerated() {
                for (g, groove) in folder.grooves.enumerated() {
                    pads.applyGroove(folder: f, g)
                    pads.setRunning(true)
                    // K-weighting (the two filters of ITU-R BS.1770) and two one-pole splits, kept across blocks.
                    var z = [[Double]](repeating: [0, 0, 0, 0], count: 2)
                    func weigh(_ x: Double, _ c: Int) -> Double {
                        let s1 = x + 1.69065929318241 * z[c][0] - 0.73248077421585 * z[c][1]
                        let y1 = 1.53512485958697 * s1 - 2.69169618940638 * z[c][0] + 1.19839281085285 * z[c][1]
                        z[c][1] = z[c][0]; z[c][0] = s1
                        let s2 = y1 + 1.99004745483398 * z[c][2] - 0.99007225036621 * z[c][3]
                        let y2 = s2 - 2 * z[c][2] + z[c][3]
                        z[c][3] = z[c][2]; z[c][2] = s2
                        return y2
                    }
                    let aLow = 1 - exp(-2 * Double.pi * 200 / sr), aHigh = 1 - exp(-2 * Double.pi * 4000 / sr)
                    var lpLow = 0.0, lpHigh = 0.0
                    var peak: Float = 0, weighed = 0.0, eLow = 0.0, eMid = 0.0, eHigh = 0.0, frames = 0
                    let blocks = Int(8 * 60 / mixer.manualBPM * sr) / block
                    // A bar to settle (tails of the groove before), then two bars measured.
                    for b in 0..<(blocks + blocks / 2) {
                        engine.tick(); app.seq.tick()
                        mixer.render(block, l, r, cueL: nil, cueR: nil)
                        guard b >= blocks / 2 else { continue }
                        for i in 0..<block {
                            peak = max(peak, abs(l[i]), abs(r[i]))
                            let a = weigh(Double(l[i]), 0), c = weigh(Double(r[i]), 1)
                            weighed += a * a + c * c
                            let m = Double(l[i] + r[i]) * 0.5
                            lpLow += aLow * (m - lpLow); lpHigh += aHigh * (m - lpHigh)
                            let low = lpLow, high = m - lpHigh, mid = m - low - high
                            eLow += low * low; eMid += mid * mid; eHigh += high * high
                            frames += 1
                        }
                    }
                    pads.setRunning(false)
                    let total = max(1e-12, eLow + eMid + eHigh)
                    sounds.append(Sound(name: groove.name, peak: peak, loud: -0.691 + 10 * log10(max(1e-12, weighed / Double(max(1, frames)))),
                                        low: eLow / total, mid: eMid / total, high: eHigh / total, kick: groove.rows.contains { $0.pad == 0 }))
                    if ProcessInfo.processInfo.environment["PULS_GROOVES"] != nil {
                        let s = sounds[sounds.count - 1]
                        print(String(format: "  %-26@ %6.1f LKFS  tepe %5.2f  bas %2.0f%%  orta %2.0f%%  tiz %2.0f%%", s.name as NSString, s.loud, s.peak, s.low * 100, s.mid * 100, s.high * 100))
                    }
                }
            }
            let clipped = sounds.filter { $0.peak >= 1 }.map(\.name)
            let faint = sounds.filter { $0.loud < -30 }.map(\.name)
            let louds = sounds.map(\.loud)
            let spread = (louds.max() ?? 0) - (louds.min() ?? 0)
            // The top of the kit is heard: over the grooves that have hats, a shaker or a ride, a fair share of the energy is above 4 kHz.
            let withTop = zip(sounds, PadsModel.library.flatMap(\.grooves)).filter { $0.1.rows.contains { [11, 13, 14, 15].contains($0.pad) } }.map(\.0)
            let top = withTop.isEmpty ? 0 : withTop.map(\.high).reduce(0, +) / Double(withTop.count)
            let thin = sounds.filter { $0.kick && $0.low < 0.35 }.map(\.name)
            let lopsided = sounds.filter { $0.high > 0.5 || $0.low > 0.98 }.map(\.name)
            check("grooves: none clips, all are there", clipped.isEmpty && faint.isEmpty,
                  "\(sounds.count) yürüyüş; kırpılan: \(clipped.isEmpty ? "yok" : clipped.joined(separator: ", ")); çok kısık: \(faint.isEmpty ? "yok" : faint.joined(separator: ", "))")
            check("grooves: one level", spread < 6.5, String(format: "en kısık %.1f, en yüksek %.1f LKFS: aralarında %.1f dB", louds.min() ?? 0, louds.max() ?? 0, spread))
            check("grooves: the top of the kit is heard", top > 0.023, String(format: "zilli %d yürüyüşte 4 kHz üstünün payı ortalama %%%.1f", withTop.count, top * 100))
            check("grooves: weight where it belongs", thin.isEmpty && lopsided.isEmpty,
                  "kick'i olup bası zayıf: \(thin.isEmpty ? "yok" : thin.joined(separator: ", ")); tek yana yatık: \(lopsided.isEmpty ? "yok" : lopsided.joined(separator: ", "))")
            // The pattern and the kit go back to what they were.
            for p in 0..<DrumMachine.padCount { for s in 0..<16 { pads.drums.setStep(p, s, patternBefore[p][s]) } }
            pads.variants = kitBefore
            pads.gridVersion += 1
        }
    }

    /// Performs the built-in show offline, writes it to a WAV and prints the level of each two-bar stretch.
    static func renderShow(to url: URL, name: String = DefaultScripts.showName, file: String? = nil) -> Int32 {
        // A file of one's own (--render-file) is read from disk; otherwise the built-in file of that name.
        guard let source = file.map({ try? String(contentsOfFile: $0, encoding: .utf8) }) ?? DefaultScripts.all.first(where: { $0.name == name })?.source
        else { print(file.map { "could not read \($0)" } ?? "no built-in file called \(name)"); return 1 }
        // The tutorial plays the show's arrangement 216 beats later.
        let shift = name == DefaultScripts.tutorialName ? 216.0 : 0
        let app = AppModel.shared
        let mixer = app.mixer
        let sr = mixer.sr
        let block = 128
        let l = allocFloats(block), r = allocFloats(block)
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sr, AVNumberOfChannelsKey: 2,
                                       AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
        guard let file = try? AVAudioFile(forWriting: url, settings: settings),
              let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(block)),
              let ch = buf.floatChannelData else { print("yazılamadı"); return 1 }
        let started = Date()
        let engine = ScriptEngine.shared
        engine.run(source, name: name, onTheBar: false)
        if !engine.running { print(engine.console.joined(separator: "\n")); return 1 }
        let sectionFrames = Int(16 * sr * 60 / ShowStems.bpm)
        var sum = 0.0, peak: Float = 0, limit: Float = 0, inSection = 0, section = 0, blocks = 0
        var tail = 0
        var bad = false
        var drift = 0.0
        var chPeak: [Float] = [0, 0, 0]
        var paced = false, pacedFrom = Date(), pacedBlocks = 0
        while tail < Int(1.5 * sr) / block {
            app.decks[0].tick(); app.decks[1].tick()
            engine.tick()
            app.seq.tick()
            app.snapshots.tick(transport: mixer.transport)
            mixer.render(block, l, r, cueL: nil, cueR: nil)
            for i in 0..<block {
                if !l[i].isFinite || !r[i].isFinite { bad = true }
                sum += Double(l[i] * l[i] + r[i] * r[i]) * 0.5
                peak = max(peak, abs(l[i]), abs(r[i]))
            }
            limit = max(limit, mixer.limiting)
            for c in 0..<3 { chPeak[c] = max(chPeak[c], mixer.strips[c].peak * mixer.strips[c].fader * mixer.strips[c].fader) }
            let at = engine.beat(of: name) - shift
            if (at > 96.5 && at < 183.9) || at > 192.5, mixer.decks[0].playing, mixer.decks[1].playing {
                drift = max(drift, abs(mixer.decks[0].position - mixer.decks[1].position))
            }
            memcpy(ch[0], l, block * 4); memcpy(ch[1], r, block * 4)
            buf.frameLength = AVAudioFrameCount(block)
            try? file.write(from: buf)
            inSection += block; blocks += 1
            if inSection >= sectionFrames {
                let rms = 10 * log10(max(1e-12, sum / Double(inSection)))
                print(String(format: "bar %2d-%2d  rms %6.1f dB  tepe %.2f  limiter %%%2.0f   davul %.2f  melodi %.2f  synth %.2f",
                             section * 4 + 1, section * 4 + 4, rms, peak, limit * 100, chPeak[0], chPeak[1], chPeak[2]))
                sum = 0; peak = 0; limit = 0; inSection = 0; section += 1
                chPeak = [0, 0, 0]
            }
            if !engine.running { tail += 1 }
            // A sampled plug-in (Kontakt) reads its samples from disk as it plays, on threads of its own: it must
            // be played at the speed of a real performance or its notes come out empty. So with a plug-in loaded
            // the piece is performed in real time, and the main thread's own work gets its turn.
            if app.plugins.slots.contains(where: { $0.loaded }) {
                if !paced { paced = true; RunLoop.main.run(until: Date().addingTimeInterval(6)); pacedFrom = Date(); pacedBlocks = blocks }
                let ahead = Double((blocks - pacedBlocks) * block) / sr - Date().timeIntervalSince(pacedFrom)
                if ahead > 0.02 { RunLoop.main.run(until: Date().addingTimeInterval(ahead)) }
            }
            if blocks > Int(600 * sr) / block { print("bitmedi"); return 1 }
            // --seconds=N stops early: enough to hear or measure the opening without the whole piece.
            if let cut = CommandLine.arguments.first(where: { $0.hasPrefix("--seconds=") }).flatMap({ Double($0.dropFirst(10)) }), Double(blocks * block) / sr > cut { engine.stopAll(); break }
        }
        print(String(format: "%.1f s ses, %.1f s'de çizildi; drop'lardan sonra deck farkı en çok %.1f örnek%@",
                     Double(blocks * block) / sr, Date().timeIntervalSince(started), drift, bad ? "; SAYI HATASI" : ""))
        return bad ? 1 : 0
    }

    /// Loads files the way a deck does and prints what analysis finds.
    static func analyze(_ paths: [String]) -> Int32 {
        var bad: Int32 = 0
        for path in paths {
            let started = Date()
            do {
                let t = try TrackLoader.load(url: URL(fileURLWithPath: path), sampleRate: 48000)
                let an = TrackLoader.analyze(t)
                print(String(format: "%@\n  %.1f s, %.2f BPM, ızgara %.1f ms, anahtar %@ (%@), %.2f s'de yüklendi",
                             (path as NSString).lastPathComponent, t.duration, an.bpm, an.gridOffset / 48000 * 1000, an.key, an.keyName,
                             Date().timeIntervalSince(started)))
            } catch {
                print("\((path as NSString).lastPathComponent)\n  HATA: \(error.localizedDescription)")
                bad = 1
            }
        }
        return bad
    }

    static func run() -> Int32 {
        let sr = 48000.0
        let block = 128
        let l = allocFloats(4096), r = allocFloats(4096)

        // 1. Analysis of a track whose tempo and grid are known.
        let demoA = DemoTrack.make(variant: 0, sampleRate: sr)
        let demoB = DemoTrack.make(variant: 1, sampleRate: sr)
        var clockStart = Date()
        let anA = TrackLoader.analyze(demoA.track)
        let anB = TrackLoader.analyze(demoB.track)
        let analysisTime = Date().timeIntervalSince(clockStart) / 2
        check("bpm A", abs(anA.bpm - 124) < 0.05, "\(anA.bpm) (beklenen 124)")
        check("bpm B", abs(anB.bpm - 126) < 0.05, "\(anB.bpm) (beklenen 126)")
        let beatA = sr * 60 / 124
        var offMs = anA.gridOffset.truncatingRemainder(dividingBy: beatA)
        if offMs > beatA / 2 { offMs -= beatA }
        offMs = offMs / sr * 1000
        check("grid A", abs(offMs) < 6, String(format: "ilk vuruşa uzaklık %.2f ms", offMs))
        let barA = beatA * 4
        var downMs = anA.gridOffset.truncatingRemainder(dividingBy: barA)
        if downMs > barA / 2 { downMs -= barA }
        print("INFO  downbeat A: \(String(format: "%.1f", downMs / sr * 1000)) ms from bar start, key \(anA.key) \(anA.keyName), analysis \(String(format: "%.2f", analysisTime)) s per minute-long track")
        check("waveform", anA.low.count > 1000 && anA.overview.count == 1200, "\(anA.low.count) bins")

        // 2. A deck at original speed reproduces the file exactly.
        let deck = Deck(index: 0, sr: sr)
        deck.setTrack(demoA.track)
        deck.playing = true
        var maxDiff: Float = 0
        var pos = 0
        for b in 0..<400 {
            deck.render(l, r, block)
            if b > 60 {
                let p0 = Int(deck.position.rounded()) - block
                for i in 0..<block { maxDiff = max(maxDiff, abs(l[i] - demoA.track.l[p0 + i])) }
            }
            pos += block
        }
        check("deck unity", maxDiff < 1e-4, "en büyük fark \(maxDiff)")

        // 3. Key lock keeps the pitch while the tempo changes; without it the pitch follows.
        let sine = sineTrack(440, seconds: 12, sr: sr)
        for lock in [false, true] {
            let d = Deck(index: 0, sr: sr)
            d.setTrack(sine)
            d.tempo = 1.06
            d.keylock = lock
            d.playing = true
            var out = [Float]()
            var jump: Float = 0
            var prev: Float = 0
            var posAt300 = 0.0
            for b in 0..<1500 {
                if b == 300 { posAt300 = d.position }
                d.render(l, r, block)
                if b >= 300 {
                    for i in 0..<block {
                        out.append(l[i])
                        jump = max(jump, abs(l[i] - prev)); prev = l[i]
                    }
                } else { prev = l[block - 1] }
            }
            let f = frequency(out, sr: sr)
            let advanced = (d.position - posAt300) / (1200.0 * Double(block))
            if lock {
                check("keylock pitch", abs(f - 440) < 1.5, String(format: "%.2f Hz (beklenen 440)", f))
                check("keylock speed", abs(advanced - 1.06) < 0.002, String(format: "hız %.4f (beklenen 1.06)", advanced))
                check("keylock smooth", jump < 0.08, "en büyük örnek sıçraması \(jump)")
            } else {
                check("vinyl pitch", abs(f - 466.4) < 1.5, String(format: "%.2f Hz (beklenen 466.4)", f))
            }
        }

        // 4. Sync: deck B follows deck A's tempo and lands on its beat.
        let mixer = Mixer(sampleRate: sr)
        mixer.decks[0].setTrack(demoA.track); mixer.decks[0].bpm = anA.bpm; mixer.decks[0].gridOffset = anA.gridOffset
        mixer.decks[1].setTrack(demoB.track); mixer.decks[1].bpm = anB.bpm; mixer.decks[1].gridOffset = anB.gridOffset
        mixer.decks[0].playing = true
        for _ in 0..<200 { mixer.render(block, l, r, cueL: nil, cueR: nil) }
        mixer.decks[1].seek(sr * 3.33)
        mixer.decks[1].sync = true
        mixer.decks[1].phaseSyncRequest = true
        mixer.decks[1].playing = true
        var peak: Float = 0
        var bad = false
        for _ in 0..<3000 {
            mixer.render(block, l, r, cueL: nil, cueR: nil)
            for i in 0..<block {
                if !l[i].isFinite || !r[i].isFinite { bad = true }
                peak = max(peak, abs(l[i]))
            }
        }
        let pa = mixer.decks[0].beatPhase(at: mixer.decks[0].position) ?? 0
        let pb = mixer.decks[1].beatPhase(at: mixer.decks[1].position) ?? 0
        var e = pa - pb
        if e > 0.5 { e -= 1 } else if e < -0.5 { e += 1 }
        check("sync tempo", abs(mixer.decks[1].effectiveBPM - anA.bpm) < 0.001, "B \(String(format: "%.3f", mixer.decks[1].effectiveBPM)) BPM")
        check("sync phase", abs(e) < 0.01, String(format: "faz farkı %.4f vuruş", e))
        check("master output", !bad && peak > 0.2 && peak <= 0.96, "tepe \(peak)")
        check("master clock", mixer.masterDeck == 0 && abs(Double(mixer.clock.bpm) - anA.bpm) < 0.01, "master deck \(mixer.masterDeck), \(mixer.clock.bpm) BPM")

        // 4a. With key lock on, a deck that is slowed or sped up to follow the other must still put its
        // kicks on the beat: where a kick is heard may not stray from where the deck counts it, and
        // every kick is heard exactly once.
        for (name, ratio) in [("slowed", 124.0 / 126.0), ("sped up", 128.0 / 126.0)] {
            let d = Deck(index: 1, sr: sr)
            d.setTrack(demoB.track)
            d.bpm = 126
            d.tempo = ratio
            d.keylock = true
            d.playing = true
            let beatLen = sr * 60 / 126
            var worst = 0.0, sum = 0.0, count = 0.0
            var worstBeat = -1
            var plays = [Int](repeating: 0, count: 48)
            var hats = [Int](repeating: 0, count: 48)
            var hatWorst = 0.0
            var before = d.heard
            for _ in 0..<Int(sr * 20) {
                d.render(l, r, 1)
                let h = d.heard
                // A kick counts as played when the sound runs through its first millisecond without a break.
                if h - before > 0, h - before < 3 {
                    let near = Int(h / beatLen)
                    for k in max(0, near - 1)...(near + 1) where k < plays.count {
                        let at = Double(k) * beatLen + sr * 0.001
                        // The hat half way between two kicks is on no grid line: only the detector protects it.
                        let hat = (Double(k) + 0.5) * beatLen + sr * 0.001
                        if before < hat, h >= hat { hats[k] += 1; hatWorst = max(hatWorst, abs(h - d.position) / sr * 1000) }
                        if before < at, h >= at {
                            plays[k] += 1
                            // Where the deck counts itself to be, at the moment the kick is heard.
                            let off = (h - d.position) / sr * 1000
                            if abs(off) > worst { worst = abs(off); worstBeat = k }
                            sum += off * off; count += 1
                        }
                    }
                }
                before = h
            }
            let reached = Int(d.heard / beatLen) - 1
            let wrong = (4..<min(reached, plays.count)).filter { plays[$0] != 1 }
            check("keylock keeps kicks on the beat (\(name))", worst < 1.5 && count > 30,
                  String(format: "kick'in duyulduğu anda en büyük sapma %.2f ms (vuruş %d), ortalama %.2f ms", worst, worstBeat, (sum / max(1, count)).squareRoot()))
            let hatWrong = (4..<min(reached, hats.count)).filter { hats[$0] != 1 }
            check("keylock keeps off-beat hats in place (\(name))", hatWorst < 1.5 && hatWrong.isEmpty,
                  String(format: "en büyük sapma %.2f ms; bir kez çalınmayan: %d", hatWorst, hatWrong.count))
            check("keylock plays every kick once (\(name))", wrong.isEmpty && reached > 30,
                  wrong.isEmpty ? "\(reached - 4) kick, her biri bir kez" : "bir kez çalınmayan vuruşlar: " + wrong.prefix(8).map { "\($0)×\(plays[$0])" }.joined(separator: " "))
        }

        // The arrangement of the blocks: a tree of rows and columns.
        do {
            let a = Arrangement()
            let area = CGRect(x: 8, y: 54, width: 1496, height: 838)
            a.plan(in: area)
            func covered() -> Bool {
                // The blocks tile the area: their sizes plus the gaps add up, and none overlaps another.
                let f = Array(a.frames.values)
                for i in f.indices { for j in f.indices where j > i { if f[i].insetBy(dx: 1, dy: 1).intersects(f[j]) { return false } } }
                return f.allSatisfy { area.insetBy(dx: -0.5, dy: -0.5).contains($0) } && abs(f.reduce(CGRect.null) { $0.union($1) }.width - area.width) < 0.5
            }
            let mixer = a.frames[.mixer] ?? .zero
            check("layout: standard", a.frames.count == 9 && covered() && abs(mixer.width - 426) < 3 && abs((a.frames[.fxLeft]?.height ?? 0) - 104) < 6,
                  "9 blok; mixer \(Int(mixer.width)) genişlikte, FX \(Int(a.frames[.fxLeft]?.height ?? 0)) yükseklikte")
            a.move(.pads, to: .deckB, .right); a.plan(in: area)
            let beside = (a.frames[.pads]?.minX ?? 0) > (a.frames[.deckB]?.maxX ?? 9999) && a.frames[.pads]?.minY == a.frames[.deckB]?.minY
            a.move(.mixer, to: .tabs, .center); a.plan(in: area)
            a.dock(.fxLeft, edge: .bottom); a.plan(in: area)
            let rowed = abs((a.frames[.fxLeft]?.width ?? 0) - area.width) < 0.5
            a.move(.synth, to: .deckA, .top); a.move(.input, to: .synth, .left); a.plan(in: area)
            check("layout: carry, swap, dock", beside && rowed && a.frames.count == 9 && covered(), "9 blok hâlâ ekranı tam döşüyor")
            a.close(.deckB); a.close(.fxRight); a.plan(in: area)
            let fewer = a.frames.count == 7 && covered() && a.closed.contains(.deckB) && a.closed.contains(.fxRight)
            a.open(.deckB); a.open(.fxRight); a.plan(in: area)
            check("layout: close and bring back", fewer && a.frames.count == 9 && covered() && !a.closed.contains(.deckB) && !a.closed.contains(.fxRight), "7 blok, sonra yine 9")
            for b in Block.standard where b != .mixer { a.close(b) }
            a.close(.mixer); a.plan(in: area)
            check("layout: the last block stays", a.frames.count == 1 && a.frames[.mixer] == area, "\(a.frames.count) blok")
            a.reset(); a.plan(in: area)
            // A line dragged far past its limit stops where the smaller side is still usable.
            if let line = a.dividers.first(where: { $0.path == [0] && $0.index == 0 }) {
                a.beginResize(line); a.resize(by: -5000); a.endResize(); a.plan(in: area)
            }
            let narrow = a.frames[.deckA]?.width ?? 0
            check("layout: a line stops at the least size", abs(narrow - Block.deckA.least.width * Arrangement.floor) < 1 && covered(), String(format: "deck A %.0f noktada durdu", narrow))
            a.reset()
            a.setSequencer(true); a.plan(in: area)
            let over = a.frames[.seq] != nil && a.frames[.synth] == nil && a.hasStash
            // Carried out of that place, the row it had put aside comes back on its own.
            a.move(.seq, to: .mixer, .right); a.plan(in: area)
            let together = a.frames.count == 10 && !a.hasStash && covered()
            a.setSequencer(false); a.plan(in: area)
            check("layout: sequencer takes the bottom row and gives it back", over && together && a.frames[.seq] == nil && a.frames.count == 9 && covered() && !a.hasStash, "\(a.frames.count) blok")
            // Saved and read back, the tree is the same; an arrangement from before resizing keeps its blocks' places.
            a.reset(); a.move(.pads, to: .deckB, .right)
            let data = try? JSONEncoder().encode(a.tree)
            let back = data.flatMap { try? JSONDecoder().decode(Pane.self, from: $0) }
            let old = Pane.standard([.deckB, .fxRight, .mixer, .deckA, .fxLeft, .tabs, .pads, .input, .synth])
            check("layout: saved and read back", back == a.tree && old.blocks.first == .deckB && old.valid, "\(data?.count ?? 0) bayt")
        }

        // 4c. Whichever deck has SYNC and whichever is started first, the second deck is on the beat
        // within a quarter of a second of its PLAY, also when it starts from the very top of the track
        // (where it cannot step back and must step forward).
        for (name, syncA, syncB) in [("SYNC on the deck started second", false, true), ("SYNC on the deck already playing", true, false), ("SYNC on both", true, true)] {
            let m = Mixer(sampleRate: sr)
            m.decks[0].setTrack(demoA.track); m.decks[0].bpm = 124; m.decks[0].gridOffset = 0
            m.decks[1].setTrack(demoB.track); m.decks[1].bpm = 126; m.decks[1].gridOffset = 0
            m.decks[0].sync = syncA; m.decks[1].sync = syncB
            m.decks[0].keylock = true; m.decks[1].keylock = true
            m.decks[0].phaseSyncRequest = true
            m.decks[0].playing = true
            // Deck B is started 0.7 of a beat into deck A's bar: as far from a beat as a press can be.
            let until = Int(sr * 60 / 124 * 4.7) / block
            for _ in 0..<until { m.render(block, l, r, cueL: nil, cueR: nil) }
            m.decks[1].phaseSyncRequest = true
            m.decks[1].playing = true
            for _ in 0..<Int(sr * 0.25) / block { m.render(block, l, r, cueL: nil, cueR: nil) }
            func apart() -> Double {
                var e = (m.decks[0].beatPhase(at: m.decks[0].position) ?? 0) - (m.decks[1].beatPhase(at: m.decks[1].position) ?? 0)
                if e > 0.5 { e -= 1 } else if e < -0.5 { e += 1 }
                return e
            }
            let soon = apart()
            for _ in 0..<Int(sr * 8) / block { m.render(block, l, r, cueL: nil, cueR: nil) }
            let later = apart()
            check("sync lands at once: \(name)", abs(soon) < 0.02 && abs(later) < 0.005 && abs(m.decks[0].effectiveBPM - m.decks[1].effectiveBPM) < 0.001,
                  String(format: "çeyrek saniye sonra %+.3f vuruş, 8 saniye sonra %+.4f; %.2f ve %.2f BPM", soon, later, m.decks[0].effectiveBPM, m.decks[1].effectiveBPM))
        }

        // 4b. A jump and a sync request in the same moment: the deck must land on the other deck's beat.
        mixer.decks[1].seek(sr * 7.1)
        mixer.decks[1].phaseSyncRequest = true
        for _ in 0..<40 { mixer.render(block, l, r, cueL: nil, cueR: nil) }
        let qa = mixer.decks[0].beatPhase(at: mixer.decks[0].position) ?? 0
        let qb = mixer.decks[1].beatPhase(at: mixer.decks[1].position) ?? 0
        var e2 = qa - qb
        if e2 > 0.5 { e2 -= 1 } else if e2 < -0.5 { e2 += 1 }
        check("sync after jump", abs(e2) < 0.01, String(format: "faz farkı %.4f vuruş", e2))

        // 5. Loop: the position stays inside the loop.
        let dl = mixer.decks[0]
        let ls = dl.snapToBeat(dl.position)
        dl.loopStart = ls; dl.loopEnd = ls + dl.beatLength * 4; dl.loopActive = true
        var escaped = false
        for _ in 0..<3000 {
            mixer.render(block, l, r, cueL: nil, cueR: nil)
            if dl.position > dl.loopEnd + 1 { escaped = true }
        }
        check("loop", !escaped && dl.position >= ls - Double(block), "konum döngü içinde")
        dl.loopActive = false

        // 6. Synth makes sound and stays finite.
        let synth = Synth(sr: Float(sr))
        for n in [48, 55, 60, 64] { synth.noteOn(n, velocity: 0.9) }
        var sPeak: Float = 0, sBad = false
        var clock = BeatClock()
        for _ in 0..<400 {
            synth.render(l, r, block, clock: clock)
            clock.beat += Double(block) * clock.beatsPerSample
            for i in 0..<block { if !l[i].isFinite { sBad = true }; sPeak = max(sPeak, abs(l[i])) }
        }
        check("synth", !sBad && sPeak > 0.1 && sPeak <= 1, "tepe \(sPeak)")
        for n in [48, 55, 60, 64] { synth.noteOff(n) }
        for _ in 0..<2000 { synth.render(l, r, block, clock: clock) }
        var tail: Float = 0
        for i in 0..<block { tail = max(tail, abs(l[i])) }
        check("synth release", tail < 0.001, "kuyruk \(tail)")
        // The filter: at the top of RESO it sings at the frequency CUTOFF says, high up too, and never runs away.
        do {
            func sound(_ set: (SynthParams) -> Void, seconds: Double = 0.5, note: Int = 33, during: ((SynthParams, Int) -> Void)? = nil) -> [Float] {
                let e = Synth(sr: Float(sr)), q = e.params
                q.osc1Wave = 0; q.oscMix = 0; q.sub = 0; q.noise = 0; q.unison = 1; q.keyTrack = 0; q.envAmount = 0; q.aS = 1; q.reso = 0.1; q.volume = 0.3
                set(q)
                e.noteOn(note, velocity: 0.7)
                var all: [Float] = []
                for b in 0..<Int(seconds * sr / Double(block)) { during?(q, b); e.render(l, r, block, clock: BeatClock()); for i in 0..<block { all.append((l[i] + r[i]) / 2) } }
                return all
            }
            func level(_ x: [Float], _ hz: Double) -> Double {
                let from = x.count / 2, n = x.count - from
                var re = 0.0, im = 0.0
                for i in 0..<n { let w = 0.5 - 0.5 * cos(2 * .pi * Double(i) / Double(n)), t = 2 * .pi * hz * Double(i) / sr; re += Double(x[from + i]) * w * cos(t); im += Double(x[from + i]) * w * sin(t) }
                return 20 * log10(max(1e-9, sqrt(re * re + im * im) / Double(n) * 4))
            }
            var worst = 0.0, sane = true
            for hz in [300.0, 1200, 5000, 9000] {
                let x = sound({ $0.reso = 1; $0.cutoff = Float(log(hz / 30) / log(600)); $0.osc1Wave = 3 })
                sane = sane && x.allSatisfy { $0.isFinite && abs($0) <= 1 }
                let peak = stride(from: hz * 0.7, through: hz * 1.3, by: hz * 0.005).max { level(x, $0) < level(x, $1) }!
                worst = max(worst, abs(peak / hz - 1))
            }
            // Each kind lets its own part through: the note's 1st harmonic (110 Hz), its 8th at the cutoff, its 60th.
            let parts = (0..<4).map { k -> (Double, Double, Double) in
                let x = sound({ $0.filterKind = k; $0.reso = 0.3; $0.cutoff = Float(log(880.0 / 30) / log(600)) }, note: 45)
                return (level(x, 110), level(x, 880) + 18, level(x, 6600) + 35.6)
            }
            let kinds = parts[0].0 > parts[0].2 + 55 && parts[1].0 > parts[1].2 + 25 && parts[1].2 > parts[0].2 + 20
                && parts[2].1 > parts[2].0 + 8 && parts[2].1 > parts[2].2 + 8 && parts[3].2 > parts[3].0 + 25
            // A device's knob goes in steps: the sound between two of them is not a click but a slide.
            func rough(_ x: [Float]) -> Float { var top: Float = 0; for i in (x.count / 4)..<(x.count - 2) { top = max(top, abs(x[i + 2] - 2 * x[i + 1] + x[i])) }; return top }
            let sine: (SynthParams) -> Void = { $0.osc1Wave = 3; $0.cutoff = 0.3 }
            let still = rough(sound(sine)), turned = rough(sound(sine, during: { q, b in if b % 20 == 0 { q.cutoff = (b / 20) % 2 == 0 ? 0.3 : 0.4 } }))
            // DRIVE thickens rather than only being louder.
            func loud(_ x: [Float]) -> Float { sqrtf(x.suffix(x.count / 2).reduce(0) { $0 + $1 * $1 } / Float(x.count / 2)) }
            let plain = sound({ $0.osc1Wave = 3; $0.cutoff = 1 }), driven = sound({ $0.osc1Wave = 3; $0.cutoff = 1; $0.drive = 1 })
            let third = level(driven, 165) - level(driven, 55), was = level(plain, 165) - level(plain, 55), louder = 20 * log10f(loud(driven) / loud(plain))
            check("synth filter", sane && worst < 0.03 && kinds && turned < still * 4 && third > was + 12 && abs(louder) < 7,
                  String(format: "öttüğü yer en çok %%%.1f kayık, çeşitler %@, knob basamağı %.5f (dururken %.5f), DRIVE 3. harmonik %.0f → %.0f dB, ses %+.1f dB",
                         worst * 100, kinds ? "doğru" : "\(parts)", turned, still, was, third, louder))
            // The waves: a high note holds its own harmonics and nothing folded back between them.
            func between(_ wave: Int, _ note: Int, _ set: ((SynthParams) -> Void)? = nil) -> Double {
                let x = sound({ $0.osc1Wave = wave; $0.cutoff = 1; $0.reso = 0; $0.volume = 0.1; set?($0) }, seconds: 0.4, note: note), f = 440 * pow(2, Double(note - 69) / 12)
                let own = level(x, f)
                return stride(from: 0.5, to: min(14, 20000 / f), by: 0.31).filter { abs($0 - $0.rounded()) > 0.12 }.map { level(x, f * $0) - own }.max() ?? 0
            }
            let clean = [between(0, 96), between(1, 96), between(0, 103), between(4, 96, { $0.table1 = 1; $0.pos1 = 0.5 })]
            check("synth waves are clean", clean.max()! < -48, "notanın kendisi olmayan en güçlü ses: \(clean.map { String(format: "%.0f", $0) }) dB")
            // The tables: every shape of every one is there, whole and about as loud as the others.
            var odd: [String] = []
            for t in WaveBank.names.indices { for f in 0..<WaveBank.frames { for m in [0, 9, 18] {
                let w = WaveBank.shared.frame(t, f, m), all = (0..<WaveBank.size).map { w[$0] }
                let power = sqrtf(all.reduce(0) { $0 + $1 * $1 } / Float(all.count)), peak = all.map(abs).max()!
                if !peak.isFinite || peak > 1.9 || (m == 0 && power < 0.2) || w[WaveBank.size] != w[0] { odd.append("\(WaveBank.names[t]) \(f)/\(m) \(power) \(peak)") }
            } } }
            check("synth tables", odd.isEmpty, odd.isEmpty ? "\(WaveBank.names.count) tablo, 16'şar şekil" : odd.prefix(4).joined(separator: ", "))
            // FM puts tones beside the note; the filter's envelope can bring them in and take them away.
            let plainSine = sound({ $0.osc1Wave = 3; $0.osc2Wave = 3; $0.osc2Detune = 0; $0.cutoff = 1 }, note: 69), pushed = sound({ $0.osc1Wave = 3; $0.osc2Wave = 3; $0.osc2Detune = 0; $0.cutoff = 1; $0.fm = 0.5 }, note: 69)
            check("synth FM", level(pushed, 1320) - level(pushed, 440) > level(plainSine, 1320) - level(plainSine, 440) + 20, String(format: "3. harmonik %.0f → %.0f dB", level(plainSine, 1320), level(pushed, 1320)))
            // Every source moves something and every target is moved.
            func apart(_ a: [Float], _ b: [Float]) -> Float { zip(a, b).map { abs($0 - $1) }.max() ?? 0 }
            func moved(_ source: Int, _ target: Int) -> Float {
                let base: (SynthParams) -> Void = { $0.osc1Wave = 4; $0.osc2Wave = 4; $0.table1 = 1; $0.table2 = 3; $0.oscMix = 0.4; $0.pulseWidth = 0.3; $0.lfoRate = 3; $0.lfo2Rate = 4; $0.mod = 0.5; $0.cutoff = 0.5; if target == 5 { $0.osc1Wave = 1 } }
                return apart(sound(base, seconds: 0.25, note: 67), sound({ base($0); $0.mods[2] = SynthMod.Slot(source: source, target: target, amount: 0.6) }, seconds: 0.25, note: 67))
            }
            let idle = (1..<SynthMod.sources.count).filter { moved($0, 8) < 0.002 }.map { SynthMod.sources[$0] } + SynthMod.targets.indices.filter { moved(1, $0) < 0.002 }.map { SynthMod.targets[$0] }
            check("synth modulation", idle.isEmpty && moved(0, 8) == 0, idle.isEmpty ? "\(SynthMod.sources.count - 1) kaynak, \(SynthMod.targets.count) hedef" : "çalışmayan: \(idle)")
            // ANALOG: no two strikes alike, and still in tune.
            func strikes(_ amount: Float) -> (Float, Double) {
                let e = Synth(sr: Float(sr)), q = e.params
                q.osc1Wave = 3; q.oscMix = 0; q.sub = 0; q.unison = 1; q.cutoff = 1; q.reso = 0; q.aS = 1; q.aR = 0.01; q.analog = amount
                var all: [Float] = [], worst = 0.0
                for n in 0..<12 {
                    e.noteOn(69, velocity: 0.7); e.noteOn(33, velocity: 0.01)
                    for _ in 0..<60 { e.render(l, r, block, clock: BeatClock()) }
                    all.append(e.watchFreq); e.noteOff(69); if n % 2 == 0 { e.noteOff(33) }
                    for _ in 0..<20 { e.render(l, r, block, clock: BeatClock()) }
                }
                let x = sound({ $0.osc1Wave = 3; $0.cutoff = 1; $0.analog = amount }, seconds: 1, note: 69)
                let peak = stride(from: 432.0, through: 448, by: 0.1).max { level(x, $0) < level(x, $1) }!
                worst = abs(1200 * log2(peak / 440))
                return (all.max()! - all.min()!, worst)
            }
            let strict = strikes(0).1, loose = strikes(1).1
            let two = [sound({ $0.osc1Wave = 0; $0.analog = 1 }, note: 57), sound({ $0.osc1Wave = 0; $0.analog = 0 }, note: 57)]
            check("synth analog", strict < 1 && loose < 14 && apart(two[0], two[1]) > 0.01, String(format: "kapalıyken %.1f, sonunaysa %.1f sent", strict, loose))
            // Every ready sound sounds, stays whole, is about as loud as the others, and ends.
            var loudness: [(String, Float)] = [], broken: [String] = []
            for (i, ready) in SynthModel.presets.enumerated() {
                let model = AppModel.shared.synth, was = model.knobs.mapValues(\.value), waves = (model.wave1, model.wave2), named = (model.preset, model.own)
                model.apply(preset: i)
                let e = model.engine
                var power: Float = 0, peak: Float = 0, loudest: Float = 0
                for n in [45, 57, 60, 64] { e.noteOn(n, velocity: 0.8) }
                for b in 0..<Int(1.5 * sr / Double(block)) { e.render(l, r, block, clock: BeatClock()); for k in 0..<block { peak = max(peak, abs(l[k]), abs(r[k])); power += (l[k] * l[k] + r[k] * r[k]) / 2 }; if b % 15 == 14 { loudest = max(loudest, power / Float(15 * block)); power = 0 } }
                e.allNotesOff()
                for _ in 0..<Int(9 * sr / Double(block)) { e.render(l, r, block, clock: BeatClock()) }
                let rest = (0..<block).map { abs(l[$0]) }.max()!
                let db = 10 * log10f(max(1e-9, loudest))
                loudness.append((ready.name, db))
                if !peak.isFinite || peak > 1 || db < -26 || rest > 0.003 { broken.append("\(ready.name) tepe \(peak) ses \(db) kuyruk \(rest)") }
                for (k, v) in was { model.knobs[k]?.set(v, quiet: true) }
                model.setWave(0, waves.0); model.setWave(1, waves.1); model.preset = named.0; model.own = named.1
            }
            check("synth presets", broken.isEmpty && Set(SynthModel.presets.map(\.name)).count == SynthModel.presets.count,
                  broken.isEmpty ? loudness.map { "\($0.0) \(String(format: "%.0f", $0.1))" }.joined(separator: ", ") : broken.joined(separator: "; "))
            // The heaviest sound there can be: sixteen voices of five, two tables, everything moving.
            do {
                let e = Synth(sr: Float(sr)), q = e.params
                q.osc1Wave = 4; q.osc2Wave = 4; q.unison = 5; q.fm = 0.3; q.analog = 1; q.chorus = 1; q.aS = 1
                for i in 0..<SynthMod.slots { q.mods[i] = SynthMod.Slot(source: 1 + i, target: i * 2, amount: 0.3) }
                for n in 0..<16 { e.noteOn(40 + n * 3, velocity: 0.8) }
                e.render(l, r, block, clock: BeatClock())
                let blocks = Int(sr / Double(block)); var best = 9.0
                for _ in 0..<3 { let t = CFAbsoluteTimeGetCurrent(); for _ in 0..<blocks { e.render(l, r, block, clock: BeatClock()) }; best = min(best, CFAbsoluteTimeGetCurrent() - t) }
                #if DEBUG
                let most = 30.0
                #else
                let most = 0.6
                #endif
                check("synth at its heaviest", best < most, String(format: "1 sn ses %.0f ms", best * 1000))
            }
        }

        // A note the sequencer ends does not end the same note a hand holds: a pad holding C3 while the
        // sequencer plays and ends its own C3 goes on; with no hand, the sequencer's C3 ends.
        do {
            let e = Synth(sr: Float(sr))
            let hand = SynthModel(engine: e, index: 91)
            var c = BeatClock()
            func run(_ beats: Double) {
                for _ in 0..<Int(beats / (Double(block) * c.beatsPerSample)) { e.render(l, r, block, clock: c); c.transport += Double(block) * c.beatsPerSample }
            }
            hand.noteDown(key: SynthModel.padKeys + 1, note: 48)
            e.schedule(note: 48, velocity: 0.8, at: c.transport + 0.1, length: 0.25)
            run(1)
            let kept = e.isNoteActive(48)
            hand.noteUp(key: SynthModel.padKeys + 1)
            run(1)
            e.schedule(note: 48, velocity: 0.8, at: c.transport + 0.1, length: 0.25)
            run(0.2)
            let started = e.isNoteActive(48)
            run(3)
            check("a note the sequencer ends leaves the hand's", kept && started && !e.isNoteActive(48), "elle tutulan sürdü: \(kept), yalnız sequencer'ınki başladı: \(started), bitti: \(!e.isNoteActive(48))")
            Registry.shared.remove(prefix: SynthModel.prefix(91) + ".")
        }
        // A string slid at a beat: two semitones up from there, on the sample; back to rest when what is scheduled is forgotten.
        do {
            let e = Synth(sr: Float(sr))
            let model = SynthModel(engine: e, index: 92)
            e.params.osc1Wave = 3; e.params.oscMix = 0; e.params.sub = 0; e.params.unison = 1; e.params.cutoff = 1; e.params.glide = 0
            e.params.lfoPitch = 0; e.params.aS = 1
            var c = BeatClock()
            func hz(_ beats: Double) -> Double {
                var out = [Float]()
                for _ in 0..<Int(beats / (Double(block) * c.beatsPerSample)) {
                    e.render(l, r, block, clock: c); c.transport += Double(block) * c.beatsPerSample
                    out.append(contentsOf: UnsafeBufferPointer(start: l, count: block))
                }
                return frequency(Array(out.suffix(out.count / 2)), sr: sr)
            }
            e.schedule(note: 69, velocity: 0.8, at: c.transport, length: 40)
            e.scheduleBend(1, at: c.transport + 2)
            let before = hz(1.9), after = hz(2)
            e.forgetScheduled()
            _ = hz(0.1)
            e.schedule(note: 69, velocity: 0.8, at: c.transport, length: 4)
            let rest = hz(2)
            check("a string slides at a beat", abs(before - 440) < 1 && abs(after - 493.88) < 1 && abs(rest - 440) < 1,
                  String(format: "%.1f, then %.1f, then %.1f Hz", before, after, rest))
            _ = model
            Registry.shared.remove(prefix: SynthModel.prefix(92) + ".")
        }
        // The LFO synced to the tempo: one cycle a bar, at the start of its cycle on every bar line, and
        // twice as fast in hertz when the tempo doubles; free, it does not follow the transport at all.
        do {
            let lfo = Synth(sr: Float(sr))
            let model = SynthModel(engine: lfo, index: 90)
            model.knobs["lfoSync"]?.set(1)
            model.knobs["lfoRate"]?.set(Float(Synth.lfoDivisions.firstIndex { $0.name == "1 BAR" }!) / Float(Synth.lfoDivisions.count - 1))
            var c = BeatClock()
            var worst: Float = 0
            for _ in 0..<300 {
                lfo.render(l, r, block, clock: c)
                // The synth works sixteen samples at a time: the LFO was last read at the start of the last sixteen.
                let at = c.transport + Double(((block - 1) / 16) * 16) * c.beatsPerSample
                let want = Float((at / 4).truncatingRemainder(dividingBy: 1))
                var e = abs(lfo.lfoAt - want); e = min(e, 1 - e)
                worst = max(worst, e)
                c.transport += Double(block) * c.beatsPerSample
            }
            let synced = model.knobs["lfoRate"]?.display == "1 BAR" && lfo.params.lfoBeats == 4 && worst < 0.01
            model.knobs["lfoSync"]?.set(0)
            let free = model.knobs["lfoRate"]?.display.hasSuffix("Hz") == true && !lfo.params.lfoSynced
            check("synth LFO keeps time with the bar when synced", synced && free, String(format: "1 BAR: %@, en büyük faz farkı %.4f, serbestken Hz: %@", synced ? "evet" : "hayır", worst, free ? "evet" : "hayır"))
            Registry.shared.remove(prefix: SynthModel.prefix(90) + ".")
        }
        synth.params.arpOn = true
        synth.noteOn(60, velocity: 1); synth.noteOn(64, velocity: 1); synth.noteOn(67, velocity: 1)
        let before = synth.flashCount
        for _ in 0..<1500 {
            synth.render(l, r, block, clock: clock)
            clock.beat += Double(block) * clock.beatsPerSample
        }
        let arpNotes = synth.flashCount - before
        check("arp", arpNotes >= 30 && arpNotes <= 34, "\(arpNotes) nota 8 vuruşta (1/16 → 32)")

        // 7. Every effect stays finite and bounded at full settings.
        var noise = Noise()
        var fxClock = BeatClock()
        for type in FXType.allCases {
            let unit = FXUnit(sr: Float(sr), defaults: [type, .filter, .filter])
            unit.setAssigned(0, true)
            unit.slots[0].on = true
            var worst: Float = 0, fxBad = false
            for b in 0..<1200 {
                unit.slots[0].amount = Float(b % 400) / 400
                unit.slots[0].param = Float(b % 700) / 700
                for i in 0..<block { l[i] = noise.next() * 0.5; r[i] = noise.next() * 0.5 }
                unit.process(channel: 0, l, r, block, clock: fxClock)
                fxClock.beat += Double(block) * fxClock.beatsPerSample
                for i in 0..<block { if !l[i].isFinite || !r[i].isFinite { fxBad = true }; worst = max(worst, abs(l[i]), abs(r[i])) }
            }
            check("fx \(type.name)", !fxBad && worst < 8, "tepe \(String(format: "%.2f", worst))")
        }

        // The EQ: a 1 kHz tone through a band at 1 kHz is lifted about 12 dB at the right end and cut about
        // 24 dB at the left; a 100 Hz tone beside it hardly moves; in the middle nothing changes at all.
        do {
            func level(_ hz: Double, amount: Float, freq: Float) -> Float {
                let fx = FXProcessor(sr: Float(sr))
                var clock = BeatClock()
                clock.sr = Float(sr); clock.bpm = 120; clock.beatsPerSample = 120.0 / 60 / sr
                var phase = 0.0, peak: Float = 0
                for b in 0..<(Int(sr * 0.5) / block) {
                    for i in 0..<block { l[i] = Float(sin(2 * .pi * phase)) * 0.1; r[i] = l[i]; phase += hz / sr }
                    fx.process(.eq, l, r, block, amount: amount, param: freq, clock: clock)
                    if b > 20 { for i in 0..<block { peak = max(peak, abs(l[i])) } }
                }
                return 20 * log10(max(1e-9, peak / 0.1))
            }
            let at1k = Float(log(1000.0 / 40) / log(16000.0 / 40))
            let up = level(1000, amount: 1, freq: at1k), down = level(1000, amount: 0, freq: at1k)
            let beside = level(100, amount: 1, freq: at1k), flat = level(1000, amount: 0.5, freq: at1k)
            let names = FXType.eq.paramText(at1k) == "1.0 kHz" && FXType.eq.amountText(0.5) == "FLAT" && FXType.eq.amountText(1) == "+12.0 dB"
            check("fx eq", abs(up - 12) < 1 && abs(down + 24) < 1.5 && abs(beside) < 2 && abs(flat) < 0.05 && names,
                  String(format: "1 kHz: en sağda %+.1f dB, en solda %+.1f dB, 100 Hz %+.1f dB, ortada %+.2f dB", up, down, beside, flat))
        }

        // DUCK: a steady level dips by AMOUNT right after a kick (−12 dB at the middle) and is back a second
        // later; with no kick it never moves. (A constant level, so the gain is read sample by sample.)
        do {
            let fx = FXProcessor(sr: Float(sr))
            var clock = BeatClock()
            clock.sr = Float(sr); clock.bpm = 120; clock.beatsPerSample = 120.0 / 60 / sr
            func lowest(_ blocks: Int, kick: Bool) -> (low: Float, last: Float) {
                var low: Float = 1, last: Float = 0
                for b in 0..<blocks {
                    clock.kicks = kick && b == 0 ? (0, -1, -1, -1) : (-1, -1, -1, -1)
                    for i in 0..<block { l[i] = 0.5; r[i] = 0.5 }
                    fx.process(.duck, l, r, block, amount: 0.5, param: 0.5, clock: clock)
                    for i in 0..<block { low = min(low, l[i]) }
                    last = l[block - 1]
                }
                return (low, last)
            }
            let steady = lowest(40, kick: false)
            let dipped = lowest(Int(0.1 * sr) / block + 1, kick: true)
            let back = lowest(Int(1.5 * sr) / block, kick: false)
            let dipDB = 20 * log10(dipped.low / 0.5), backDB = 20 * log10(back.last / 0.5)
            check("fx duck", abs(dipDB + 12) < 0.5 && abs(backDB) < 0.1 && abs(steady.low - 0.5) < 0.001 && FXType.duck.amountText(0.5) == "-12 dB",
                  String(format: "vuruştan sonra en derin %+.1f dB, bir buçuk saniye sonra %+.2f dB, vuruşsuz %.3f", dipDB, backDB, steady.low))
        }

        // The compressor and the limiter. A loud tone and a quiet one through the compressor at full: the
        // 30 dB between them shrinks to well under half. The limiter with +18 dB going in and a ceiling of
        // −6 dB: a loud tone never passes the ceiling, a quiet one comes out 18 dB louder.
        do {
            func peak(_ type: FXType, _ level: Float, amount: Float, param: Float) -> Float {
                let fx = FXProcessor(sr: Float(sr))
                var clock = BeatClock()
                clock.sr = Float(sr); clock.bpm = 120; clock.beatsPerSample = 120.0 / 60 / sr
                var phase = 0.0, best: Float = 0
                for b in 0..<(Int(sr * 1.0) / block) {
                    for i in 0..<block { l[i] = Float(sin(2 * .pi * phase)) * level; r[i] = l[i]; phase += 220 / sr }
                    fx.process(type, l, r, block, amount: amount, param: param, clock: clock)
                    if b > Int(sr * 0.6) / block { for i in 0..<block { best = max(best, abs(l[i])) } }
                }
                return best
            }
            let loud = peak(.compressor, 0.9, amount: 1, param: 0.5), quiet = peak(.compressor, 0.9 / 31.6, amount: 1, param: 0.5)
            let between = 20 * log10(loud / max(quiet, 1e-9))
            let ceiling = peak(.limiter, 0.9, amount: 1, param: 0.5), lifted = peak(.limiter, 0.01, amount: 1, param: 0.5)
            let liftDB = 20 * log10(lifted / 0.01)
            let texts = FXType.compressor.amountText(0) == "OFF" && FXType.limiter.paramText(0.5) == "-6.0 dB" && FXType.limiter.amountText(1) == "+18.0 dB"
            check("fx compressor and limiter", between < 14 && loud < 1.2 && ceiling <= dbToLin(-6) + 0.001 && abs(liftDB - 18) < 0.5 && texts,
                  String(format: "kompresör: 30 dB fark %.1f dB oldu; limiter: tepe %.3f (tavan %.3f), sessiz ses %+.1f dB", between, ceiling, dbToLin(-6), liftDB))
        }

        // The repeat: while off it listens, and ON repeats the slice that just went by, with the
        // The pitch effect: a tone an octave up, an octave down, and left alone in the middle.
        do {
            var found: [String] = []
            var ok = true
            for (knob, want) in [(Float(1.0), 880.0), (Float(0.0), 220.0), (Float(0.5), 440.0), (Float(0.5 + 7.0 / 24), 440.0 * pow(2, 7.0 / 12))] {
                let fx = FXProcessor(sr: Float(sr))
                var clock = BeatClock()
                clock.sr = Float(sr); clock.bpm = 120; clock.beatsPerSample = 120.0 / 60 / sr
                var out = [Float]()
                var phase = 0.0, worst: Float = 0
                for b in 0..<(Int(sr * 1.5) / block) {
                    for i in 0..<block { l[i] = Float(sin(2 * .pi * phase)) * 0.5; r[i] = l[i]; phase += 440 / sr }
                    fx.process(.pitch, l, r, block, amount: 1, param: knob, clock: clock)
                    if b > 30 { for i in 0..<block { out.append(l[i]); worst = max(worst, abs(l[i])) } }
                }
                let hz = frequency(out, sr: sr)
                found.append(String(format: "%.0f Hz", hz))
                if abs(hz - want) > want * 0.02 || worst > 0.75 || worst < 0.3 { ok = false }
            }
            check("fx pitch", ok, "440 Hz: +12 → \(found[0]), −12 → \(found[1]), 0 → \(found[2]), +7 → \(found[3])")
        }

        // slice's period, instead of silence.
        do {
            let unit = FXUnit(sr: Float(sr), defaults: [.beatRepeat, .filter, .filter])
            unit.setAssigned(0, true)
            unit.slots[0].amount = 1
            unit.slots[0].param = 0.3          // 1/8
            var clock = BeatClock()
            clock.sr = Float(sr); clock.bpm = 120; clock.beatsPerSample = 120.0 / 60 / sr
            let slice = Int(0.5 * 60 / 120 * sr)
            var out: [Float] = []
            var phase: Float = 0
            func run(_ blocks: Int, on: Bool, keep: Bool) {
                unit.slots[0].on = on
                for _ in 0..<blocks {
                    // A tone that glides upward, so every moment sounds different from every other.
                    for i in 0..<block { phase += (200 + Float(out.count + i) * 0.01) / Float(sr); l[i] = sinf(2 * .pi * phase) * 0.5; r[i] = l[i] }
                    unit.process(channel: 0, l, r, block, clock: clock)
                    clock.beat += Double(block) * clock.beatsPerSample
                    if keep { for i in 0..<block { out.append(l[i]) } }
                }
            }
            run(Int(sr) / block, on: false, keep: false)
            run(slice * 3 / block, on: true, keep: true)
            var energy: Float = 0, difference: Float = 0
            for i in slice..<(slice * 2) where i + slice < out.count {
                energy += out[i] * out[i]
                difference += (out[i] - out[i + slice]) * (out[i] - out[i + slice])
            }
            check("fx repeat repeats what was playing", energy > 100 && difference < energy * 0.02,
                  String(format: "enerji %.0f, bir dilim sonrasıyla fark %.1f", energy, difference))
        }

        // The later effects, each asked whether it does what it says. 120 bpm: a beat is half a second.
        do {
            let rate = Float(sr), beatLen = Int(sr / 2)
            /// Runs one effect over a sound; `on` says when its key is down, in samples. Starts on beat 0.
            func run(_ type: FXType, _ amount: Float, _ param: Float, _ seconds: Double, on: (Int) -> Bool = { _ in true }, _ sound: (Int) -> Float) -> (l: [Float], r: [Float]) {
                let unit = FXUnit(sr: rate, defaults: [type, .filter, .filter])
                unit.setAssigned(0, true); unit.slots[0].amount = amount; unit.slots[0].param = param
                var clock = BeatClock(), outL: [Float] = [], outR: [Float] = []
                clock.sr = rate; clock.bpm = 120; clock.beatsPerSample = 2 / sr
                for b in 0..<Int(seconds * sr) / block {
                    for i in 0..<block { l[i] = sound(b * block + i); r[i] = l[i] }
                    unit.slots[0].on = on(b * block)
                    clock.beat = Double(b * block) * clock.beatsPerSample
                    unit.process(channel: 0, l, r, block, clock: clock)
                    outL.append(contentsOf: UnsafeBufferPointer(start: l, count: block)); outR.append(contentsOf: UnsafeBufferPointer(start: r, count: block))
                }
                return (outL, outR)
            }
            /// How strong one pitch is in a stretch.
            func tone(_ x: [Float], _ hz: Float, _ from: Int, _ count: Int) -> Float {
                var a: Float = 0, b: Float = 0
                for i in 0..<count where from + i < x.count {
                    let w = 0.5 - 0.5 * cosf(2 * .pi * Float(i) / Float(count)), p = 2 * Float.pi * (hz * Float(i) / rate).truncatingRemainder(dividingBy: 1)
                    a += x[from + i] * w * cosf(p); b += x[from + i] * w * sinf(p)
                }
                return 4 * sqrtf(a * a + b * b) / Float(count)
            }
            func rms(_ x: [Float], _ from: Int, _ count: Int) -> Float { sqrtf(x[from..<min(x.count, from + count)].reduce(0) { $0 + $1 * $1 } / Float(count)) }
            func sine(_ hz: Float, _ i: Int) -> Float { 0.4 * sinf(2 * .pi * (hz * Float(i) / rate).truncatingRemainder(dividingBy: 1)) }
            var hiss = Noise(); let white = (0..<Int(sr * 9)).map { _ in hiss.next() * 0.4 }

            var changed: [String] = []
            for type in FXType.allCases where type.rawValue >= FXType.wah.rawValue {
                let out = run(type, 0, 0.5, 1.5) { white[$0] }.l
                if (0..<out.count).contains(where: { abs(out[$0] - white[$0]) > 1e-4 }) { changed.append(type.name) }
            }
            check("fx new: AMOUNT at nothing leaves the sound alone", changed.isEmpty, changed.joined(separator: " "))
            check("fx new: the menu has every effect once", FXType.groups.flatMap(\.1).sorted { $0.rawValue < $1.rawValue } == FXType.allCases, "\(FXType.allCases.count) efekt")

            // Tuned to A: a knock sets A and E ringing and not the note beside them.
            let ring = run(.strings, 1, 9.5 / 12, 2) { $0 < 60 ? 0.8 : 0 }.l
            let a = tone(ring, 220, beatLen, beatLen), e = tone(ring, 329.63, beatLen, beatLen), off = tone(ring, 233.08, beatLen, beatLen)
            check("fx strings: ring in their own key", a > off * 8 && e > off * 4 && a > 0.0005, String(format: "la %.4f, mi %.4f, la# %.5f", a, e, off))

            let choir = run(.shimmer, 1, 0.7, 3) { $0 < beatLen ? sine(440, $0) : 0 }.l
            let up1 = tone(choir, 880, beatLen * 2, beatLen * 2), beside = tone(choir, 780, beatLen * 2, beatLen * 2)
            check("fx shimmer: the room answers an octave up", up1 > 0.002 && up1 > beside * 3, String(format: "880 Hz %.4f, yanında %.4f", up1, beside))

            let stair = run(.climb, 0.8, 0.95, 2) { $0 < beatLen / 4 ? sine(300, $0) : 0 }.l, echo = beatLen * 3 / 4, piece = beatLen / 5
            let first = (tone(stair, 600, echo + 1500, piece), tone(stair, 300, echo + 1500, piece)), second = (tone(stair, 1200, echo * 2 + 2500, piece), tone(stair, 600, echo * 2 + 2500, piece))
            check("fx climb: every echo is a step higher", first.0 > first.1 * 3 && second.0 > second.1 * 3 && second.0 > 0.01, "ilk \(first), ikinci \(second)")

            // The sound stops after the key goes down: what is held goes on, and is gone when it comes up.
            let held = run(.freeze, 1, 0.5, 5, on: { $0 > beatLen * 4 && $0 < beatLen * 8 }) { $0 < beatLen * 4 + 2000 ? sine(330, $0) : 0 }.l
            let hung = rms(held, beatLen * 6, beatLen), gone = rms(held, beatLen * 8 + 2000, beatLen)
            check("fx freeze: hangs until let go", hung > 0.1 && hung < 0.5 && gone < 0.001, String(format: "asılı %.3f, bırakınca %.4f", hung, gone))

            let stopping = run(.brake, 1, 0.95, 3, on: { $0 >= beatLen * 2 }) { sine(800, $0) }.l
            let half = tone(stopping, 400, beatLen * 2 + beatLen / 2 - 600, 1200), still = rms(stopping, beatLen * 3 + 500, beatLen)
            check("fx brake: sinks and stops", half > 0.12 && still < 0.001, String(format: "yarı yolda 400 Hz %.3f, durunca %.4f", half, still))
            // The longest: over 16 bars, half as fast after 8 of them, still sounding in the 15th, silent after the 16th.
            let slow = run(.brake, 1, 0, 67, on: { $0 >= beatLen }) { sine(800, $0) }.l
            let halfway = tone(slow, 400, beatLen * 33 - 600, 1200), late = rms(slow, beatLen * 57, beatLen), over = rms(slow, beatLen * 65 + 500, beatLen)
            check("fx brake: 16 bars", halfway > 0.12 && late > 0.02 && over < 0.001 && FXTables.brakeNames.count == FXTables.brakeBeats.count && FXType.brake.paramText(4.5 / 7) == "1 bar",
                  String(format: "8. barda 400 Hz %.3f, 15. barda %.3f, sonunda %.4f", halfway, late, over))

            let back = run(.reverse, 1, 0.4, 3) { white[$0] }.l
            let from = beatLen * 4, wrong = (200..<(beatLen - 200)).reduce(Float(0)) { max($0, abs(back[from + $1] - white[from - 1 - $1])) }
            check("fx reverse: a slice runs backwards on the beat", wrong < 0.02, String(format: "en büyük fark %.4f", wrong))

            // The same sound every four bars gives the same scatter every four bars.
            let loop = beatLen * 16, seed = Array(white[0..<beatLen])
            let thrown = run(.scatter, 0.8, 0.5, 17.5) { seed[($0 * 7 / 5 + $0 / beatLen * 977) % beatLen] * ($0 % (beatLen / 2) < beatLen / 4 ? 1 : 0.2) }.l
            let some = run(.scatter, 0.2, 0.5, 8) { white[$0] }.l, many = run(.scatter, 1, 0.5, 8) { white[$0] }.l
            func moved(_ x: [Float]) -> Int { (8..<60).filter { k in let i = k * beatLen / 4 + beatLen / 8; return (i..<(i + 40)).contains { abs(x[$0] - white[$0]) > 0.01 } }.count }
            check("fx scatter: AMOUNT is how many steps are thrown", moved(some) > 2 && moved(some) < 22 && moved(many) > 40 && thrown.count > loop && thrown.allSatisfy { abs($0) < 0.9 }, "az \(moved(some)), çok \(moved(many)) / 52")

            func bright(_ x: [Float], _ from: Int, _ count: Int) -> Float { var d: Float = 0; for i in from..<(from + count) { d += (x[i + 1] - x[i]) * (x[i + 1] - x[i]) }; return sqrtf(d / Float(count)) / max(rms(x, from, count), 1e-6) }
            let loud = run(.wah, 1, 0.5, 2) { white[$0] * ($0 < beatLen * 2 ? 0.08 : 1.6) }.l
            check("fx wah: opens with the playing", bright(loud, beatLen * 3, 8000) > bright(loud, beatLen, 8000) * 1.7, "\(bright(loud, beatLen, 8000)) → \(bright(loud, beatLen * 3, 8000))")
            let swing = run(.wobble, 1, 0.5, 3) { white[$0] }.l
            check("fx wobble: opens and closes with the beat", bright(swing, beatLen * 4 + beatLen / 2 - 1000, 2000) > bright(swing, beatLen * 4 - 1000, 2000) * 3, "")
            let speech = run(.talk, 1, 0.5, 8) { white[$0] }.l
            /// Which of two of a mouth's resonances is the stronger: high for "e" and "i", low for "o" and "u".
            func mouth(_ from: Int) -> Float {
                var low = SVF(), high = SVF(), a: Float = 0, b: Float = 0
                low.set(750, q: 5, sr: rate); high.set(1850, q: 5, sr: rate)
                for i in from..<(from + 8000) { let x = low.bandpass(speech[i]), y = high.bandpass(speech[i]); a += x * x; b += y * y }
                return sqrtf(b / max(a, 1e-9))
            }
            let mouths = (0..<15).map { mouth($0 * beatLen + beatLen / 2) }
            check("fx talk: the vowels change", (mouths.max() ?? 0) > (mouths.min() ?? 1) * 4, "\(mouths.min() ?? 0)...\(mouths.max() ?? 0)")

            // VOWEL says the one chosen, and holds it: each of the five is loudest at its own mouth's resonances.
            func fits(_ x: [Float], _ v: Int) -> Float {
                let f = FXTables.vowels[v]
                return [f.0, f.1].map { hz in
                    var band = SVF(), sum: Float = 0
                    band.set(hz, q: 12, sr: rate)
                    for i in beatLen..<(beatLen + 12000) { let y = band.bandpass(x[i]); sum += y * y }
                    return log10f(max(sum, 1e-12))
                }.reduce(0, +)
            }
            let said = (0..<5).map { v in run(.vowel, 1, Float(v) / 4, 3) { white[$0] }.l }
            let own = (0..<5).allSatisfy { v in (0..<5).allSatisfy { $0 == v || fits(said[v], v) > fits(said[$0], v) } }
            let texts = [0, 0.25, 0.5, 0.75, 1].map { FXType.vowel.paramText($0) }.joined() + FXType.vowel.paramText(0.375)
            check("fx vowel: says the chosen one", own && texts == "AEIOUE›I", "kendi yerinde: \(own), yazı: \(texts)")

            // A plucked A of a quarter second: once it is damped the strings go on, well below it but heard.
            func pluck(_ i: Int) -> Float { i < beatLen / 2 ? (sine(220, i) + sine(440, i) * 0.5 + sine(660, i) * 0.3) * expf(-Float(i) / rate * 4) : 0 }
            let sitar = run(.strings, 0.7, 9.5 / 12, 2, pluck).l
            let ringing = 20 * log10f(max(1e-6, rms(sitar, beatLen, beatLen / 2) / 0.2))
            check("fx strings: a plucked note is heard ringing on", ringing > -26 && ringing < -4, String(format: "notadan %.1f dB", ringing))

            let walk = run(.orbit, 1, 0.5, 2.5) { white[$0] }
            func side(_ at: Double) -> Float { let i = Int(at * Double(beatLen)) - 2000; return rms(walk.r, i, 4000) / rms(walk.l, i, 4000) }
            check("fx orbit: goes round", side(1) > 1.8 && side(3) < 0.55 && abs(side(4) - 1) < 0.2, "sağ \(side(1)), sol \(side(3)), ön \(side(4))")

            let quiet = run(.tape, 1, 1, 1) { _ in 0 }.l, worn = run(.tape, 1, 1, 3) { white[$0] }.l
            check("fx tape: dull, and silent when nothing plays", rms(quiet, 0, quiet.count) < 1e-5 && bright(worn, 20_000, 20_000) < bright(white, 20_000, 20_000) * 0.6, "")

            // None of the new ones may cost much. Against the reverb on the same Mac, and the best of three:
            // the machines that build Puls are slow and stall now and then, which says nothing about an effect.
            func cost(_ type: FXType) -> Double {
                (0..<3).map { _ in let t = CACurrentMediaTime(); _ = run(type, 0.8, 0.6, 1) { white[$0] }; return CACurrentMediaTime() - t }.min() ?? 0
            }
            let room = cost(.reverb)
            let heaviest = FXType.allCases.filter { $0.rawValue >= FXType.wah.rawValue }.map { ($0.name, cost($0) / max(room, 1e-9)) }.max { $0.1 < $1.1 } ?? ("", 0)
            check("fx: none is heavy", heaviest.1 < 8, String(format: "en ağırı %@: reverb'ün %.1f katı (reverb 1 sn ses %.1f ms)", heaviest.0, heaviest.1, room * 1000))
        }

        // Audio Unit plug-ins, tried with two that come with macOS: a delay as an insert echoes a burst
        // a second later, and the system's instrument sounds when it is handed a note.
        do {
            func load(_ info: PluginInfo) -> PluginUnit? {
                var result: PluginUnit?
                var finished = false
                AVAudioUnit.instantiate(with: info.description, options: []) { av, _ in
                    if let av { result = try? PluginUnit(av: av, info: info, sampleRate: sr) }
                    finished = true
                }
                let limit = Date().addingTimeInterval(10)
                while !finished && Date() < limit { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
                return result
            }
            let effects = PluginCatalog.effects(), instruments = PluginCatalog.instruments()
            let rack = PluginRack()
            if let info = effects.first(where: { $0.name == "AUDelay" }), let unit = load(info) {
                rack.setInsert(0, unit)
                var early: Float = 0, echo: Float = 0
                let blocks = Int(sr * 1.4) / block
                for b in 0..<blocks {
                    // A burst of noise in the first 50 ms, then silence.
                    for i in 0..<block { let on = b * block + i < Int(sr * 0.05); l[i] = on ? noise.next() * 0.5 : 0; r[i] = l[i] }
                    rack.process(insert: 0, l, r, block)
                    let time = Double(b * block) / sr
                    for i in 0..<block {
                        if time > 0.3 && time < 0.8 { early = max(early, abs(l[i])) }
                        if time > 0.95 && time < 1.25 { echo = max(echo, abs(l[i])) }
                    }
                }
                check("plug-in effect", echo > 0.05 && early < 0.01, String(format: "%@: sessizlikte %.3f, bir saniye sonraki yankı %.3f, durum %d", info.name, early, echo, unit.lastStatus))
            } else {
                check("plug-in effect", false, "AUDelay bulunamadı ya da açılamadı (\(effects.count) efekt bulundu)")
            }
            if let info = instruments.first(where: { $0.name == "DLSMusicDevice" }) ?? instruments.first, let unit = load(info) {
                let notes = UnsafeMutablePointer<UInt32>.allocate(capacity: 4)
                notes[0] = UInt32(60) << 16 | UInt32(110) << 24
                var peak: Float = 0
                for b in 0..<(Int(sr * 0.6) / block) {
                    if b == 0 { unit.note(60, velocity: 110, offset: 0) }
                    unit.generate(l, r, block)
                    for i in 0..<block { peak = max(peak, abs(l[i]), abs(r[i])) }
                }
                notes.deallocate()
                check("plug-in instrument", peak > 0.01 && peak < 4, String(format: "%@: tepe %.3f", info.name, peak))
            } else {
                check("plug-in instrument", false, "enstrüman bulunamadı ya da açılamadı (\(instruments.count) bulundu)")
            }
            // The sampled sounds of this Mac: the violin and the piano of Apple's bank sound, they are not the same
            // sound, and a GarageBand instrument sounds when one is installed.
            if ReadySounds.available {
                func play(_ id: String) -> (peak: Float, energy: Float) {
                    guard let unit = ReadySounds.unit(id, sampleRate: sr) else { return (0, 0) }
                    var peak: Float = 0, energy: Float = 0
                    for b in 0..<(Int(sr * 0.8) / block) {
                        if b == 0 { unit.note(69, velocity: 110, offset: 0) }
                        unit.generate(l, r, block)
                        for i in 0..<block { peak = max(peak, abs(l[i]), abs(r[i])); if b > Int(sr * 0.5) / block { energy += l[i] * l[i] } }
                    }
                    return (peak, energy)
                }
                let violin = play("gm:40"), piano = play("gm:0")
                // A bowed note is still sounding after half a second; a piano note has faded a good deal by then.
                check("hazır sesler: keman ve piyano", violin.peak > 0.01 && piano.peak > 0.01 && violin.peak < 4 && violin.energy > piano.energy * 1.5
                      && ReadySounds.find("violin") == "gm:40" && ReadySounds.title("gm:40") == "Violin",
                      String(format: "keman tepe %.3f, piyano tepe %.3f; yarım saniye sonra keman %.2f, piyano %.2f", violin.peak, piano.peak, violin.energy, piano.energy))
                let began = Date()
                let files = ReadySounds.files
                print(String(format: "      GarageBand'den %d çalgı çalınabiliyor (bulması %.1f s sürdü)", files.count, Date().timeIntervalSince(began)))
                if let file = files.first(where: { $0.name == "String Ensemble" }) ?? files.first {
                    let got = play("file:" + file.path)
                    check("hazır sesler: GarageBand dosyası", got.peak > 0.01 && got.peak < 4, String(format: "%@: tepe %.3f", file.name, got.peak))
                } else {
                    print("      GarageBand enstrümanı denenmedi: bu Mac'te yok")
                }
            } else {
                print("      hazır sesler denenmedi: Apple'ın ses bankası bu Mac'te yok")
            }
            print("      bu Mac'te \(effects.count) efekt, \(instruments.count) enstrüman eklentisi var")

            // VST3, tried with the two small plug-ins of Tests/VST3Fixtures (built by scripts/build-vst3-fixture.sh):
            // an effect that multiplies the sound by its one knob, and an instrument that plays a sine.
            let fixture = FileManager.default.currentDirectoryPath + "/build/vst3/PulsTest.vst3"
            if FileManager.default.fileExists(atPath: fixture) {
                let found = PluginCatalog.readVST3(fixture) ?? []
                check("vst3 scan", found.count == 2 && found.contains { $0.instrument } && found.contains { !$0.instrument },
                      "pakette \(found.count) eklenti: " + found.map { $0.name + ($0.instrument ? " (enstrüman)" : " (efekt)") }.joined(separator: ", "))
                // The same through the helper process the app uses, with the fixture's folder as an extra place to look.
                setenv("PULS_VST3", FileManager.default.currentDirectoryPath + "/build/vst3", 1)
                let viaHelper = PluginCatalog.scanVST3().found.filter { $0.path == fixture }
                // The helper is this very executable started again: under `swift test` that is the test runner, which cannot scan.
                if Host.underXCTest { print("SKIP  vst3 scan in a helper process: swift test altında yardımcı süreç yok") }
                else { check("vst3 scan in a helper process", viaHelper.count == 2, "yardımcı süreç \(viaHelper.count) eklenti buldu") }

                func level(_ unit: PluginUnit, insert rack: PluginRack) -> Float {
                    var peak: Float = 0
                    for _ in 0..<4 {
                        for i in 0..<block { l[i] = 0.8; r[i] = -0.8 }
                        rack.process(insert: 0, l, r, block)
                        for i in 0..<block { peak = max(peak, abs(l[i]), abs(r[i])) }
                    }
                    return peak
                }
                if let info = found.first(where: { !$0.instrument }), let unit = try? PluginUnit(vst3: info, sampleRate: sr) {
                    let vstRack = PluginRack()
                    vstRack.setInsert(0, unit)
                    let half = level(unit, insert: vstRack)
                    check("vst3 effect", abs(half - 0.4) < 0.001, String(format: "0.8 giren ses %.3f çıktı (düğme 0.5)", half))
                    // The knob, turned the way the plain panel turns it, reaches the sound on the next block.
                    let knob = unit.parameters.first
                    if let knob { unit.setParameter(knob.id, 0.25) }
                    let quarter = level(unit, insert: vstRack)
                    check("vst3 parameter", knob?.name == "Gain" && abs(quarter - 0.2) < 0.001, String(format: "düğme %@ 0.25'e alındı, ses %.3f çıktı", knob?.name ?? "yok", quarter))
                    // Its settings saved, and given to a second copy of the plug-in.
                    let saved = unit.state
                    if let other = try? PluginUnit(vst3: info, sampleRate: sr) {
                        let before = { () -> Float in let k = PluginRack(); k.setInsert(0, other); return level(other, insert: k) }()
                        other.state = saved
                        let after = { () -> Float in let k = PluginRack(); k.setInsert(0, other); return level(other, insert: k) }()
                        check("vst3 state", abs(before - 0.4) < 0.001 && abs(after - 0.2) < 0.001 && (saved?.count ?? 0) > 4,
                              String(format: "yeni kopya %.3f, kayıtlı ayar verilince %.3f (%d bayt)", before, after, saved?.count ?? 0))
                    } else { check("vst3 state", false, "ikinci kopya açılamadı") }
                    unit.enabled = false
                    let off = level(unit, insert: vstRack)
                    check("vst3 effect off", abs(off - 0.8) < 0.0001, String(format: "kapalıyken %.3f", off))
                } else {
                    check("vst3 effect", false, "test efekti açılamadı")
                }
                if let info = found.first(where: { $0.instrument }), let unit = try? PluginUnit(vst3: info, sampleRate: sr) {
                    let notes = UnsafeMutablePointer<UInt32>.allocate(capacity: 4)
                    var crossings = 0, samples = 0
                    var peak: Float = 0, tail: Float = 0, last: Float = 0
                    let blocks = Int(sr * 0.5) / block
                    for b in 0..<(blocks * 2) {
                        // A4 held for half a second, then let go.
                        var count = 0
                        if b == 0 { notes[0] = UInt32(69) << 16 | UInt32(100) << 24; count = 1 }
                        if b == blocks { notes[0] = UInt32(69) << 16; count = 1 }
                        if count == 1 { unit.note(UInt8((notes[0] >> 16) & 0x7F), velocity: UInt8((notes[0] >> 24) & 0x7F), offset: 0) }
                        unit.generate(l, r, block)
                        for i in 0..<block {
                            if b < blocks {
                                peak = max(peak, abs(l[i]))
                                if last <= 0 && l[i] > 0 { crossings += 1 }
                                last = l[i]; samples += 1
                            } else if b > blocks { tail = max(tail, abs(l[i])) }
                        }
                    }
                    notes.deallocate()
                    let hz = Double(crossings) / (Double(samples) / sr)
                    check("vst3 instrument", abs(peak - 0.3) < 0.01 && abs(hz - 440) < 4 && tail == 0,
                          String(format: "nota 69: tepe %.3f, %.1f Hz; bırakınca %.4f", peak, hz, tail))
                } else {
                    check("vst3 instrument", false, "test enstrümanı açılamadı")
                }
                // A plug-in in two parts (sound and knobs separate), the way most are built.
                let split = FileManager.default.currentDirectoryPath + "/build/vst3/PulsTestSplit.vst3"
                if let info = PluginCatalog.readVST3(split)?.first, let unit = try? PluginUnit(vst3: info, sampleRate: sr) {
                    let k = PluginRack()
                    k.setInsert(0, unit)
                    let half = level(unit, insert: k)
                    let knob = unit.parameters.first
                    if let knob { unit.setParameter(knob.id, 0.25) }
                    let quarter = level(unit, insert: k)
                    let saved = unit.state
                    var restored: Float = -1, shown = -1.0
                    if let other = try? PluginUnit(vst3: info, sampleRate: sr) {
                        other.state = saved
                        let k2 = PluginRack(); k2.setInsert(0, other)
                        restored = level(other, insert: k2)
                        // The knob part must have heard of the saved setting too, or the panel would show the old value.
                        shown = other.parameters.first.map { other.parameter($0.id) } ?? -1
                    }
                    check("vst3 two-part plug-in", abs(half - 0.4) < 0.001 && abs(quarter - 0.2) < 0.001 && abs(restored - 0.2) < 0.001 && abs(shown - 0.25) < 0.001,
                          String(format: "%@: düğme 0.5'te %.3f, 0.25'te %.3f; kayıtlı ayarla açılan kopya %.3f, düğmesi %.2f gösteriyor", info.name, half, quarter, restored, shown))
                } else {
                    check("vst3 two-part plug-in", false, "PulsTestSplit.vst3 bulunamadı ya da açılamadı")
                }
            } else {
                print("      VST3 denenmedi: build/vst3/PulsTest.vst3 yok (./scripts/build-vst3-fixture.sh ile kurulur)")
            }
        }

        // 8. Input strip.
        let strip = InputStrip(sr: Float(sr))
        strip.monitor = true; strip.drive = 0.7; strip.compAmount = 0.5
        let inL = allocFloats(4096), inR = allocFloats(4096)
        var iPeak: Float = 0, iBad = false
        for b in 0..<600 {
            for i in 0..<block {
                let v = Float(sin(2 * .pi * 110 * Double(b * block + i) / sr)) * 0.3
                inL[i] = v; inR[i] = v
            }
            strip.process(inL, inR, l, r, block)
            for i in 0..<block { if !l[i].isFinite { iBad = true }; iPeak = max(iPeak, abs(l[i])) }
        }
        let tuned = PitchDetector.detect(ring: strip.tunerRing, sr: Float(sr))
        check("input strip", !iBad && iPeak > 0.05 && iPeak < 2, "tepe \(iPeak)")
        check("tuner", tuned != nil && tuned!.note == "A" && abs(tuned!.cents) < 5, "\(tuned?.note ?? "-") \(String(format: "%.1f", tuned?.cents ?? 0)) cent")

        // Outs and instruments. A second synth sent to an out of its own sounds there and nowhere else;
        // two sources sent to one out are added up; a source whose out is taken away falls back.
        do {
            let m = Mixer(sampleRate: sr)
            func peaks(_ seconds: Double = 0.4) -> [Float] {
                var best = [Float](repeating: 0, count: Mixer.maxOuts)
                for _ in 0..<Int(sr * seconds) / block {
                    m.render(block, l, r, cueL: nil, cueR: nil)
                    for o in 0..<Mixer.maxOuts { best[o] = max(best[o], m.strips[o].peak) }
                }
                return best
            }
            let second = Synth(sr: Float(sr))
            m.setOut(5, active: true)
            m.setInstrument(1, Mixer.Instrument(engine: second, out: 5))
            second.noteOn(57, velocity: 0.9)
            var p = peaks()
            check("a second synth plays on its own out", p[5] > 0.05 && p[2] < 0.0001, String(format: "OUT 6 %.3f, SYNTH %.4f", p[5], p[2]))
            // The first synth beside it, on the SYNTH out: each on its own strip.
            m.synth.noteOn(45, velocity: 0.9)
            p = peaks()
            check("two synths on two outs", p[5] > 0.05 && p[2] > 0.05, String(format: "OUT 6 %.3f, SYNTH %.3f", p[5], p[2]))
            // SOLO: with OUT 6 soloed only it reaches the master. Its fader down, the master is silent, so
            // SYNTH, which still plays, is held back; solo off and SYNTH is heard again.
            func master(_ seconds: Double = 0.3) -> Float {
                // A change of level is glided over one block: let it settle before reading.
                for _ in 0..<8 { m.render(block, l, r, cueL: nil, cueR: nil) }
                var best: Float = 0
                for _ in 0..<Int(sr * seconds) / block { m.render(block, l, r, cueL: nil, cueR: nil); for i in 0..<block { best = max(best, abs(l[i])) } }
                return best
            }
            m.strips[5].solo = true
            let soloed = master()
            let faderWas = m.strips[5].fader
            m.strips[5].fader = 0
            let held = master()
            m.strips[5].solo = false
            let back = master()
            m.strips[5].fader = faderWas
            check("solo: only the soloed out reaches the master", soloed > 0.05 && held < 0.001 && back > 0.05,
                  String(format: "solo %.3f, solo ve fader kapalı %.4f, solo bitince %.3f", soloed, held, back))
            // Both sent to the same out: that strip carries more than either alone, the other is silent.
            let alone = p[2]
            m.instrument(1)?.out = 2
            p = peaks()
            // The level meter of the out that was left falls slowly: give it three seconds before reading it.
            for _ in 0..<Int(sr * 3) / block { m.render(block, l, r, cueL: nil, cueR: nil) }
            let after = peaks(0.2)
            check("two sources add up on one out", p[2] > alone * 1.15 && after[5] < 0.01, String(format: "SYNTH %.3f (tek başına %.3f), OUT 6 %.4f", p[2], alone, after[5]))
            // The out is taken away while something is still sent to it: the sound falls back to SYNTH.
            m.instrument(1)?.out = 5
            m.synth.allNotesOff()
            for _ in 0..<Int(sr * 2) / block { m.render(block, l, r, cueL: nil, cueR: nil) }
            m.setOut(5, active: false)
            for _ in 0..<40 { m.render(block, l, r, cueL: nil, cueR: nil) }
            p = peaks(0.2)
            check("a removed out's source falls back", p[2] > 0.05, String(format: "SYNTH %.3f", p[2]))
            // The drums sent to an out of their own, with a pattern running.
            m.setOut(6, active: true)
            m.routes[Mixer.routeDrums] = 6
            m.drums.hit(0, velocity: 1)
            p = peaks(0.2)
            check("the drums go where they are sent", p[6] > 0.05 && p[4] < 0.0001, String(format: "OUT 7 %.3f, PAD %.4f", p[6], p[4]))
            // A synth whose place a plug-in has taken computes no voices: it costs next to nothing, and its
            // notes still reach the plug-in (the keyboard still shows them held).
            do {
                let quiet = Mixer(sampleRate: sr)
                for n in [45, 52, 57, 60, 64, 67, 72, 76] { quiet.synth.noteOn(n, velocity: 0.8) }
                quiet.synth.params.unison = 5
                func spend() -> Double { let began = Date(); for _ in 0..<Int(2 * sr) / block { quiet.render(block, l, r, cueL: nil, cueR: nil) }; return Date().timeIntervalSince(began) / 2 }
                let loud = spend()
                quiet.synth.silent = true
                // (The mixer sets this from the plug-in each block; here it is held by hand through a stand-in.)
                let engine = quiet.synth
                var silentCost = 0.0, heldShown = true, peak: Float = 0
                let began = Date()
                for _ in 0..<Int(2 * sr) / block {
                    engine.silent = true
                    engine.render(l, r, block, clock: quiet.clock)
                    for i in 0..<block { peak = max(peak, abs(l[i])) }
                    if !engine.isNoteActive(60) { heldShown = false }
                }
                silentCost = Date().timeIntervalSince(began) / 2
                engine.noteOff(60)
                engine.render(l, r, block, clock: quiet.clock); engine.render(l, r, block, clock: quiet.clock)
                check("a synth replaced by a plug-in makes no sound of its own", peak == 0 && heldShown && !engine.isNoteActive(60) && silentCost < loud * 0.4,
                      String(format: "ses %.4f, tuşlar görünüyor: %@, yük %%%.2f (ses üretirken %%%.2f)", peak, heldShown ? "evet" : "hayır", silentCost * 100, loud * 100))
            }
            // What an extra synth costs: four more instruments, each holding four notes.
            let base = Mixer(sampleRate: sr)
            for n in [45, 52, 57, 60] { base.synth.noteOn(n, velocity: 0.8) }
            func cost(_ mixer: Mixer) -> Double {
                let began = Date()
                for _ in 0..<Int(4 * sr) / block { mixer.render(block, l, r, cueL: nil, cueR: nil) }
                return Date().timeIntervalSince(began) / 4
            }
            let one = cost(base)
            for i in 1...4 {
                let engine = Synth(sr: Float(sr))
                base.setInstrument(i, Mixer.Instrument(engine: engine, out: 2))
                for n in [45, 52, 57, 60] { engine.noteOn(n + i, velocity: 0.8) }
            }
            let five = cost(base)
            print(String(format: "INFO  instruments: one synth holding four notes costs %.2f%% of real time; each further one adds %.2f%%", one * 100, (five - one) / 4 * 100))
        }

        // The same through the app's model: outs and instruments are added, sent, renamed and removed,
        // their controls exist under their own names and are gone afterwards.
        do {
            let app = AppModel.shared
            let before = (app.strips.count, app.instruments.count, Registry.shared.params.count)
            let out = app.addOut()
            let inst = app.addInstrument()
            let made = out != nil && inst != nil && Registry.shared.params["mixer.out6.fader"] != nil && Registry.shared.params["synth2.cutoff"] != nil
                && Registry.shared.triggers["synth2.arp"] != nil && app.plugins.slot("out6") != nil && app.plugins.slot("inst1") != nil
            if let out, let inst {
                app.setOut(of: inst.index, to: out.index)
                app.setRoute(3, to: out.index)
                app.renameOut(out.index, "bass bus")
                app.setKeys(inst.index)
            }
            let sent = app.mixer.instrument(1)?.out == 5 && app.mixer.routes[Mixer.routeDrums] == 5 && app.sources(of: 5) == ["DRUMS", "SYNTH 2"]
                && app.strip(at: 5)?.name == "BASS BUS" && app.keysSynth.index == 1
            // The second synth's knob moves the second engine, not the first.
            Registry.shared.params["synth2.cutoff"]?.set(0.9)
            let own = abs((app.mixer.instrument(1)?.engine.params.cutoff ?? 0) - 0.9) < 0.001 && abs(app.mixer.synth.params.cutoff - 0.9) > 0.01
            app.removeOut(5)
            let back = app.mixer.instrument(1)?.out == Mixer.synthCh && app.routes[3] == Mixer.padCh && app.strip(at: 5) == nil && !app.mixer.outActive[5]
            app.removeInstrument(1)
            let gone = app.keys == 0 && app.mixer.instrument(1) == nil && Registry.shared.params["synth2.cutoff"] == nil && Registry.shared.params["mixer.out6.fader"] == nil
                && (app.strips.count, app.instruments.count, Registry.shared.params.count) == before
            check("outs and instruments through the model", made && sent && own && back && gone,
                  "eklendi: \(made), yönlendi: \(sent), kendi düğmesi: \(own), out silinince geri döndü: \(back), silinince iz kalmadı: \(gone)")
            // The first five outs and the first instrument stay.
            app.removeOut(2); app.removeInstrument(0)
            check("the first outs and instrument cannot be removed", app.strips.count == before.0 && app.instruments.count == before.1, "\(app.strips.count) out, \(app.instruments.count) enstrüman")
        }

        // Two inputs listening to two inputs of the sound card, sent to two outs: each arrives only on its own.
        do {
            let m = Mixer(sampleRate: sr)
            m.setOut(5, active: true)
            m.inputActive[1] = true
            m.inputStrips[0].channel = 0; m.inputStrips[1].channel = 1
            // Voices: a voice listens to one input (a line listens to a pair).
            for strip in m.inputStrips { strip.kind = .vocal; strip.gateAmount = 0; strip.compAmount = 0; strip.monitor = true }
            m.inputOut[0] = Mixer.inputCh; m.inputOut[1] = 5
            m.inputLive = true
            func run(first: Float, second: Float) -> (Float, Float) {
                var a: Float = 0, b: Float = 0
                var phase = 0.0
                for _ in 0..<Int(sr * 3) / block { m.render(block, l, r, cueL: nil, cueR: nil) }     // let the meters fall
                for _ in 0..<Int(sr * 0.3) / block {
                    for i in 0..<block {
                        let v = Float(sin(2 * .pi * phase)); phase += 330 / sr
                        m.input(channel: 0)[i] = v * first
                        m.input(channel: 1)[i] = v * second
                        m.input(channel: 2)[i] = v * second
                    }
                    m.render(block, l, r, cueL: nil, cueR: nil)
                    a = max(a, m.strips[Mixer.inputCh].peak); b = max(b, m.strips[5].peak)
                }
                for c in 0..<3 { memset(m.input(channel: c), 0, block * 4) }
                return (a, b)
            }
            let onlyFirst = run(first: 0.5, second: 0), onlySecond = run(first: 0, second: 0.5)
            check("two inputs go to two outs", onlyFirst.0 > 0.05 && onlyFirst.1 < 0.01 && onlySecond.1 > 0.05 && onlySecond.0 < 0.01,
                  String(format: "1. giriş çalarken INPUT %.3f, OUT 6 %.3f; 2. giriş çalarken INPUT %.3f, OUT 6 %.3f", onlyFirst.0, onlyFirst.1, onlySecond.0, onlySecond.1))
            // Through the model: an added input has its own controls and falls back when its out goes.
            let app = AppModel.shared
            let added = app.addInput()
            let out = app.addOut()
            if let added, let out { app.setOut(ofInput: added.index, to: out.index) }
            let made = added != nil && Registry.shared.params["input2.trim"] != nil && app.mixer.inputActive[1] && app.mixer.inputOut[1] == 5 && app.sources(of: 5) == ["INPUT 2"]
                && Arrangement.known.contains(.input(of: 1))
            app.removeOut(5)
            let back = app.mixer.inputOut[1] == Mixer.inputCh
            app.removeInput(1)
            check("inputs through the model", made && back && Registry.shared.params["input2.trim"] == nil && !app.mixer.inputActive[1] && app.inputs.count == 1,
                  "eklendi: \(made), out silinince geri döndü: \(back)")
        }

        // Sequencer lanes: two lanes on two instruments play at the same time, each its own notes; what is
        // played by hand is recorded to the lane on screen only when it is that lane's instrument; a state
        // saved before lanes still reads.
        do {
            let app = AppModel.shared
            let seq = app.seq
            let before = seq.state
            let second = app.addInstrument()
            seq.state = SeqState()
            _ = seq.addNote(note: 45, step: 0, length: 4, velocity: 0.9, to: 0)
            seq.addLane(instrument: second?.index ?? 0)
            _ = seq.addNote(note: 64, step: 0, length: 4, velocity: 0.9, to: 0)
            let split = seq.laneInstruments == [0, 1] && seq.lane == 1 && seq.notes[0].map(\.note) == [64] && seq.others(0).map(\.note) == [45]
            app.mixer.transportReset = true
            app.pads.setRunning(true)
            var first = false, other = false, crossed = false
            for _ in 0..<Int(sr * 0.6) / block {
                seq.tick()
                app.mixer.render(block, l, r, cueL: nil, cueR: nil)
                if app.mixer.synth.isNoteActive(45) { first = true }
                if app.mixer.instrument(1)?.engine.isNoteActive(64) == true { other = true }
                if app.mixer.synth.isNoteActive(64) || app.mixer.instrument(1)?.engine.isNoteActive(45) == true { crossed = true }
            }
            // Recording: the lane on screen plays the second instrument; what the first plays goes to the first's lane, not to this one.
            seq.recording = true
            let had = seq.notes[0].count
            seq.noteDown(72, velocity: 0.8, instrument: 0); seq.noteUp(72)
            let ignored = seq.notes[0].count == had
            seq.noteDown(74, velocity: 0.8, instrument: 1); seq.noteUp(74)
            let written = seq.notes[0].contains { $0.note == 74 }
            seq.recording = false
            app.pads.setRunning(false)
            // Saved and read back; and a state from before lanes becomes one lane on the first instrument.
            let saved = seq.state
            seq.state = SeqState()
            seq.state = saved
            let kept = seq.laneInstruments == [0, 1] && seq.others(0).map(\.note).sorted() == [45, 72]      // 72 went to its own instrument's lane
            var old = SeqState()
            old.notes[0] = [SeqNote(step: 2, length: 2, note: 50, vel: 0.8)]
            seq.state = old
            let migrated = seq.laneInstruments == [0] && seq.notes[0].map(\.note) == [50]
            // The instrument a lane plays is removed: its lane goes with it (no page would show it).
            seq.state = saved
            if let second { app.removeInstrument(second.index) }
            let fell = seq.laneInstruments == [0]
            seq.state = before
            app.mixer.synth.allNotesOff()
            check("sequencer lanes", split && first && other && !crossed && ignored && written && kept && migrated && fell,
                  "iki şerit: \(split), her biri kendi enstrümanında çaldı: \(first && other && !crossed), kayıt yalnız şeridin enstrümanından: \(ignored && written), kayıt ve eski durum: \(kept && migrated), silinince: \(fell)")
        }

        // A performance file names instruments and outs: inst('BASS') adds a synth of that name and plays
        // it, .to('LOW') adds an out and sends it there, their knobs answer to set(), and the first synth
        // is untouched.
        do {
            let app = AppModel.shared
            let engine = app.engine
            let cutoffBefore = Registry.shared.params["synth.cutoff"]?.value ?? 0
            engine.run("""
            const bass = inst('BASS');
            bass.to('LOW');
            bass.set('cutoff', 0.21);
            bass.note('a1', { length: 2 });
            out('LOW').set('fader', 0.61);
            out('LOW').take('drums');
            """, name: "inst-test", onTheBar: false)
            for _ in 0..<40 { engine.tick(); app.mixer.render(block, l, r, cueL: nil, cueR: nil) }
            let bass = app.instruments.first { $0.name == "BASS" }
            let low = app.strips.first { $0.name == "LOW" }
            let made = bass != nil && low != nil && bass?.out == low?.index
            let knob = abs((Registry.shared.params["synth2.cutoff"]?.value ?? 0) - 0.21) < 0.001 && abs((Registry.shared.params["synth.cutoff"]?.value ?? 0) - cutoffBefore) < 0.0001
            let played = bass.map { app.mixer.instrument($0.index)?.engine.isNoteActive(33) == true } ?? false
            let fader = abs((low?.fader.value ?? 0) - 0.61) < 0.001 && app.routes[Mixer.routeDrums] == low?.index
            engine.stop("inst-test")
            if let low { app.removeOut(low.index) }
            if let bass { app.removeInstrument(bass.index) }
            check("scripts name instruments and outs", made && knob && played && fader && app.instruments.count == 1 && app.strips.count == 5,
                  "eklendi ve gönderildi: \(made), kendi düğmesi: \(knob), nota çaldı: \(played), out'un fader'ı ve davulun yönü: \(fader)")
        }

        // Kits of the performer's own: kept by name, gone back to (their own sound file too, at once the second
        // time), only one drum changed at a time, kept with the session, a ready-made kit's name never taken.
        do {
            let app = AppModel.shared, pads = app.pads
            let was = (pads.setup, pads.variants, pads.samplePaths)
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("puls-kit-\(ProcessInfo.processInfo.processIdentifier).wav")
            if let format = AVAudioFormat(standardFormatWithSampleRate: app.mixer.sr, channels: 2), let tone = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800), let ch = tone.floatChannelData {
                tone.frameLength = 4800
                for i in 0..<4800 { ch[0][i] = sinf(Float(i) * 0.05) * 0.5; ch[1][i] = ch[0][i] }
                try? AVAudioFile(forWriting: file, settings: format.settings).write(from: tone)
            }
            func settle(_ done: () -> Bool) { let end = Date().addingTimeInterval(5); while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) } }
            pads.setKit(0)
            pads.setVariant(0, 3, audition: false)
            let oneOnly = pads.variants[0] == 3 && pads.variants.dropFirst().elementsEqual(DrumKit.kits[0].pads.dropFirst())
            let one = pads.keepKit("Kit 1")
            pads.setVariant(0, 1, audition: false); pads.setVariant(4, 5, audition: false)
            pads.load(file, on: 7)
            settle { pads.samplePaths[7] == file.path }
            let two = pads.keepKit("Kit 2")
            let named = pads.kitName == "Kit 2"
            pads.useKit(pads.myKits[0])
            let first = pads.variants[0] == 3 && pads.variants[4] == DrumKit.kits[0].pads[4] && pads.samplePaths[7].isEmpty && pads.kitName == "Kit 1"
            pads.useKit(pads.myKits[1])
            let second = pads.variants[0] == 1 && pads.variants[4] == 5 && pads.samplePaths[7] == file.path && !pads.custom[7].isEmpty
            let guarded = pads.keepKit("hard") == "hard (mine)" && pads.keepKit("  ") == nil && pads.myKits.count == 3
            let saved = try? JSONDecoder().decode(PadsModel.Setup.self, from: JSONEncoder().encode(pads.setup))
            pads.deleteKit("Kit 1")
            let gone = pads.myKits.map(\.name) == ["Kit 2", "hard (mine)"]
            if let saved { pads.setup = saved }
            let back = pads.myKits.map(\.name) == ["Kit 1", "Kit 2", "hard (mine)"]
            check("kits of one's own: kept, changed between, saved, deleted", one == "Kit 1" && two == "Kit 2" && oneOnly && named && first && second && guarded && gone && back,
                  "tek ses \(oneOnly), adı \(named), birinci \(first), ikinci \(second), korunan ad \(guarded), silindi \(gone), oturumda \(back)")
            for pad in 0..<DrumMachine.padCount where was.2[pad].isEmpty && !pads.samplePaths[pad].isEmpty { pads.resetSound(pad) }
            pads.variants = was.1; pads.setup = was.0
            try? FileManager.default.removeItem(at: file)
        }

        // The synthwave tutorial borrows the desk: played through (in a debug build only its first bars, then
        // stopped), it says no error, keeps loops of its own, and leaves the session exactly as it was.
        do {
            let app = AppModel.shared, engine = app.engine
            engine.stopAll()
            app.seq.state = SeqState()
            app.seq.setDrum(0, 0, 100); app.seq.setDrum(4, 4, 90)
            app.seq.keepLoop(at: 2, track: .drums)
            _ = app.pads.keepKit("Night 1")
            app.pads.setVariant(0, 2, audition: false)
            app.setManualBPM(97)
            app.strips[0].fader.set(0.37)
            func now() -> Data? { let e = JSONEncoder(); e.outputFormatting = .sortedKeys; return try? e.encode(app.sessionNow()) }
            let before = now(), lines = engine.console.count
            engine.run(DefaultScripts.nightDrive, name: DefaultScripts.nightDriveName, onTheBar: false)
            var most = 0, held = false
            #if DEBUG
            let last = 36.0
            #else
            let last = 400.0
            #endif
            for _ in 0..<200_000 where engine.isRunning(DefaultScripts.nightDriveName) {
                engine.tick(); app.seq.tick(); app.snapshots.tick(transport: app.mixer.transport)
                app.mixer.render(block, l, r, cueL: nil, cueR: nil)
                most = max(most, app.seq.padLoops.compactMap { $0 }.count)
                held = held || app.engine.holdsDesk
                if engine.beat(of: DefaultScripts.nightDriveName) > last { break }
            }
            let through = !engine.isRunning(DefaultScripts.nightDriveName)
            engine.stop(DefaultScripts.nightDriveName)
            let errors = engine.console.suffix(max(0, engine.console.count - lines)).filter { $0.hasPrefix("✕") || $0.hasPrefix("?") }
            let after = now()
            #if DEBUG
            let whole = most >= 1
            #else
            let whole = through && most == 12
            #endif
            var differs: [String] = []
            if before != after, let a = before.flatMap({ try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }), let b = after.flatMap({ try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }) {
                differs = a.keys.filter { !((a[$0] as? NSObject)?.isEqual(b[$0]) ?? false) }.sorted()
            }
            check("the synthwave tutorial plays through and gives the desk back as it was", whole && held && errors.isEmpty && before == after,
                  "sonuna kadar \(through), en çok \(most) döngü, hata: \(errors.joined(separator: " | ")), değişen: \(differs.joined(separator: ", "))")
            app.seq.state = SeqState(); app.pads.deleteKit("Night 1"); app.pads.setKit(0); app.strips[0].fader.set(app.strips[0].fader.def)
        }

        // Shows and tutorials: a file says which it is, the built-in ones are found, the one that is run is the
        // one that plays and lights its own chip, Captions off draws no caption without changing what is said
        // or when, and a tutorial takes away again what it added to the desk.
        do {
            let app = AppModel.shared
            let engine = app.engine
            let kinds = DefaultScripts.all.map { ($0.name, ScriptKind.of(name: $0.name, source: $0.source)) }
            let shows = kinds.filter { $0.1 == .show }.map(\.0), tutorials = kinds.filter { $0.1 == .tutorial }.map(\.0)
            let tagged = ScriptKind.of(name: "benim", source: "// my piece\n// @show\nbpm(120);") == .show
                && ScriptKind.of(name: "tur", source: "//@Tutorial\n") == .tutorial
                && ScriptKind.of(name: "katman", source: "bpm(120); // @show is not a heading here\n") == nil
            check("show ve öğretici dosyaları bulunur", shows == [DefaultScripts.showName, DefaultScripts.psyName] && tutorials == [DefaultScripts.tutorialName, DefaultScripts.blocksTourName, DefaultScripts.nightDriveName] && tagged,
                  "show: \(shows.joined(separator: ", ")); öğretici: \(tutorials.joined(separator: ", ")); başlık satırı okunur: \(tagged)")

            let was = (app.tutor.guiding, app.tutor.captions, app.tutor.pointers)
            app.tutor.guiding = true; app.tutor.captions = false; app.tutor.pointers = true
            engine.stopAll()
            engine.run(DefaultScripts.blocksTour, name: DefaultScripts.blocksTourName, onTheBar: false)
            for _ in 0..<400 { engine.tick(); app.mixer.render(block, l, r, cueL: nil, cueR: nil) }
            let lit = engine.kind(of: DefaultScripts.blocksTourName) == .tutorial && app.tutorialButton.isOn && !app.showButton.isOn
            check("seçilen öğretici çalar", engine.isRunning(DefaultScripts.blocksTourName) && lit, "çalan: \(engine.layers.joined(separator: ", ")); TUTORIAL düğmesi yanıyor: \(app.tutorialButton.isOn)")
            let said = !app.tutor.text.isEmpty && app.tutor.fromFile
            let hidden = !app.tutor.captionDrawn && app.tutor.titleDrawn.isEmpty && !app.tutor.title.isEmpty
            app.tutor.captions = true
            let back = app.tutor.captionDrawn && !app.tutor.titleDrawn.isEmpty
            app.tutor.pointers = false
            check("altyazı kapalıyken çizilmez", said && hidden && back, "dosya altyazı yazdı: \(said), kapalıyken gizli: \(hidden), açınca geri geldi: \(back)")
            // Far enough for the tour to have added its instrument and out.
            for _ in 0..<9500 { engine.tick(); app.mixer.render(block, l, r, cueL: nil, cueR: nil) }
            let added = app.instruments.contains { $0.name == "TOUR LEAD" } && app.strips.contains { $0.name == "TOUR OUT" }
            engine.stop(DefaultScripts.blocksTourName)
            let gone = app.instruments.count == 1 && app.strips.count == 5 && !app.tutorialButton.isOn
            check("öğretici eklediklerini geri alır", added && gone, "eklendi: \(added); durunca \(app.instruments.count) enstrüman, \(app.strips.count) çıkış")
            app.tutor.clear()
            (app.tutor.guiding, app.tutor.captions, app.tutor.pointers) = was
        }

        // The pads as a keyboard: on the NOTES face a pad holds a note of the instrument it is turned to,
        // every pad is in the scale, and letting go ends the note.
        do {
            let app = AppModel.shared
            let pads = app.pads
            let was = pads.mode
            let second = app.addInstrument()
            pads.mode = .notes
            pads.noteTarget = second?.index ?? 0
            pads.noteRoot = 57; pads.noteScale = 2          // A minor from A3
            let notes = (0..<16).map { pads.note(of: $0) }
            let inKey = notes.allSatisfy { [0, 2, 3, 5, 7, 8, 10].contains(($0 - 57) % 12) } && notes[0] == 57 && notes[7] == 69 && notes == notes.sorted()
            pads.triggers[2].press()
            for _ in 0..<8 { app.mixer.render(block, l, r, cueL: nil, cueR: nil) }
            let held = app.mixer.instrument(1)?.engine.isNoteActive(60) == true && !app.mixer.synth.isNoteActive(60) && pads.lit(2)
            pads.triggers[2].release()
            for _ in 0..<8 { app.mixer.render(block, l, r, cueL: nil, cueR: nil) }
            let let_go = app.mixer.instrument(1)?.engine.isNoteActive(60) == false
            pads.mode = was
            if let second { app.removeInstrument(second.index) }
            check("pads play notes on an instrument", inKey && held && let_go && pads.noteInstrument.index == 0,
                  "gamda: \(inKey) (\(notes.prefix(8).map { PadsModel.noteName($0) }.joined(separator: " "))), ikinci enstrümanda tutuldu: \(held), bırakınca sustu: \(let_go)")
        }

        // A key of the computer keyboard connected to a button presses it; on a knob it holds it at full.
        do {
            let midi = AppModel.shared.midi
            midi.learning = true
            midi.learnTarget = "deckA.sync"
            midi.learnKey(code: 49, name: "Space")
            let sync = Registry.shared.triggers["deckA.sync"]
            let was = AppModel.shared.decks[0].sync
            _ = midi.key(code: 49, down: true, repeated: false); _ = midi.key(code: 49, down: false, repeated: false)
            let toggled = AppModel.shared.decks[0].sync != was
            _ = midi.key(code: 49, down: true, repeated: false); _ = midi.key(code: 49, down: false, repeated: false)
            midi.learnTarget = "mixer.synth.fader"
            midi.learnKey(code: 50, name: "<")
            let fader = Registry.shared.params["mixer.synth.fader"]
            fader?.set(0.4)
            _ = midi.key(code: 50, down: true, repeated: false)
            let full = fader?.value == 1
            _ = midi.key(code: 50, down: false, repeated: false)
            let restored = abs((fader?.value ?? 0) - 0.4) < 0.001
            let unbound = !midi.key(code: 12, down: true, repeated: false)
            midi.removeKey(49); midi.removeKey(50)
            midi.learning = false
            smcPad()
            padMap()
            walk()
            recordFlow()
            projects()
            check("key learn", sync != nil && toggled && full && restored && unbound && midi.keyBindings.isEmpty,
                  "tuş düğmeye bastı: \(toggled), fader tuş basılıyken tam: \(full), bırakınca eski yerine: \(restored)")
        }

        // 9. Cost of a full mix with everything running.
        for u in mixer.fx { for c in 0..<Mixer.channelCount { u.setAssigned(c, true) }; for s in 0..<3 { u.slots[s].on = true; u.slots[s].amount = 0.6 } }
        mixer.decks[0].keylock = true; mixer.decks[0].tempo = 1.03
        mixer.decks[1].keylock = true
        for n in [36, 48, 55, 60, 64, 67, 72, 76] { mixer.synth.noteOn(n, velocity: 0.8) }
        mixer.synth.params.unison = 5
        clockStart = Date()
        let blocks = Int(10 * sr) / block
        for _ in 0..<blocks { mixer.render(block, l, r, cueL: nil, cueR: nil) }
        let cost = Date().timeIntervalSince(clockStart) / 10
        #if DEBUG
        print("INFO  cpu (hata ayıklama derlemesi, ölçülmez): %\(Int(cost * 100))")
        #else
        check("cpu", cost < 0.35, String(format: "tam yük: gerçek zamanın %%%.1f'i", cost * 100))
        #endif

        scripting(l, r)
        tables()

        print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
        return failures == 0 ? 0 : 1
    }
}
