import Foundation
import QuartzCore
import Observation

/// A take as a project keeps it: how the desk stood when it began, and every move after that.
struct SavedTake: Codable, Equatable {
    var name: String
    var beats: Double
    var seconds: Double
    /// `TakeModel.Desk` and `[TakeModel.Event]`, as compressed JSON.
    var desk: Data
    var moves: Data
    /// What the inputs played, and the sound file REC made of the whole.
    var tape: [InputTape.File]?
    var file: String?
}

/// The moves behind REC: a performance recorded as what was done, not as how it sounded, and played again live. A knob turned, a note struck, a
/// pattern chosen are kept with their beat; played back, Puls puts the desk as it stood and makes the same moves, so
/// everything on screen moves again and the stage goes with it. A knob in the hand stays with the hand, and what the
/// performer plays meanwhile sounds on top. At the end the desk is as it was before.
///
/// Notes and drums are kept as what sounded, not as which pad was struck: the pads are free for something else.
/// Switches and menus are kept as their state (`look`), compared a few times a second and after every key.
@Observable
final class TakeModel {
    enum Kind: Int, Codable { case param, press, release, noteDown, noteUp, drum, dial, start, run, loopDown, loopUp, hits, notes, loops, track, plug }

    struct Event: Codable {
        var t: Double
        var k: Kind
        var id: String?
        var a: Int?
        var b: Int?
        var c: Int?
        var v: Float?
        var notes: [SeqNote]?
        var hits: [Int]?
        var loops: [PadLoop?]?
    }

    struct DeckAt: Codable { var path: String?; var position = 0.0; var playing = false; var tempo: Float = 0.5 }

    /// A plug-in's settings that were turned, as they stood.
    struct PlugAt: Codable { var slot: String; var ident: String; var values: [UInt32: Float] }

    /// How the desk stood.
    struct Desk: Codable {
        var session = Session()
        var look: [String: Int] = [:]
        var transport = 0.0
        var running = false
        /// The patterns sounding, the drums' and each lane's.
        var drums = 0
        var lanes: [Int] = []
        var decks: [DeckAt] = []
        /// The notes held: instrument, key, note.
        var held: [[Int]] = []
        var kit: PadsModel.OwnKit?
        var plugs: [PlugAt]?
    }

    private(set) var saved: [SavedTake] = []
    private(set) var recording = false
    private(set) var playing = false
    /// The take that is playing, or that ▶ plays.
    private(set) var picked = 0
    /// Seconds since it began, for the key.
    private(set) var seconds = 0
    @ObservationIgnored private(set) var playKey: Trigger!

    /// True while a take is being recorded: the one thing every knob asks.
    static private(set) var listening = false
    /// The take is making a move of its own, not the performer.
    @ObservationIgnored private(set) var applying = false

    @ObservationIgnored private var desk = Desk()
    @ObservationIgnored private(set) var events: [Event] = []
    @ObservationIgnored private var seen: [String: Int] = [:]
    @ObservationIgnored private var grid = Grid()
    @ObservationIgnored private var depth = 0
    @ObservationIgnored private var frame = 0
    @ObservationIgnored private var shown = false

    @ObservationIgnored private var mine: Desk?
    @ObservationIgnored private var plugs: [PlugAt] = []
    @ObservationIgnored private var made: [Int] = []
    @ObservationIgnored private var madeOuts: [Int] = []
    @ObservationIgnored private var next = 0
    @ObservationIgnored private var length = 0.0
    @ObservationIgnored private var sounding: Set<[Int]> = []
    @ObservationIgnored private var repeats: (on: Bool, beats: Double)?
    @ObservationIgnored private var padsAt = ""
    @ObservationIgnored private var padsFree = false
    @ObservationIgnored private var waiting = false
    @ObservationIgnored private var waitUntil = 0.0
    @ObservationIgnored private var timer: DispatchSourceTimer?

    private var app: AppModel { .shared }

    init() {
        playKey = Trigger("take.play", "PLAY THE PERFORMANCE", .master) { [unowned self] in self.playing ? self.stop() : self.play(self.picked) }
    }

    // MARK: The clock, in beats since the take began

    /// The transport starts again from the top when the sequencer does; this goes on. Between two blocks of sound it
    /// is carried on by the clock of the Mac.
    @ObservationIgnored private var beats = 0.0
    @ObservationIgnored private var lastTransport = 0.0
    @ObservationIgnored private var lastHost = 0.0
    @ObservationIgnored private var high = 0.0
    @ObservationIgnored private var beganHost = 0.0
    /// A test drives the sound by hand and has no other clock.
    @ObservationIgnored var hostClock: () -> Double = { CACurrentMediaTime() }

    private func startClock() {
        beats = 0; high = 0
        lastTransport = app.mixer.transport; lastHost = hostClock(); beganHost = lastHost
    }

    @discardableResult
    private func now() -> Double {
        let mixer = app.mixer, host = hostClock(), pace = mixer.clock.beatsPerSample * Double(mixer.sr), t = mixer.transport
        let carried = max(0, host - lastHost) * pace
        if t != lastTransport {
            let went = t - lastTransport
            beats += went > 0 && went < max(1, carried + 0.5) ? went : carried
            lastTransport = t; lastHost = host
        } else if host - lastHost > 0.2 {
            // No sound is running: the Mac's clock alone.
            beats += carried; lastHost = host
        }
        high = max(high, beats + max(0, host - lastHost) * pace)
        return high
    }

    // MARK: Recording

    func press() {
        if playing { stop() } else if recording { finish() } else { begin() }
    }

    /// The files of the inputs' sound: here while they are on the desk, and in the project once it is saved.
    static var folder: URL { AppModel.shared.store.folder("InputTapes") }

    private func begin() {
        events = []
        depth = 0
        shown = false
        desk = capture()
        seen = desk.look
        grid = Grid(app.seq.state)
        seconds = 0
        desk.plugs = app.plugins.slots.compactMap { slot in
            guard let unit = app.plugins.unit(slot.id) else { return nil }
            unit.watch { [weak self] id, v in self?.plugged(slot.id, id, v) }
            return PlugAt(slot: slot.id, ident: unit.ident, values: Dictionary(unit.turnable.map { ($0, unit.setting($0)) }, uniquingKeysWith: { $1 }))
        }
        startClock()
        app.mixer.tape.record(inputs: app.inputs.map(\.index), in: TakeModel.folder, transport: lastTransport, lag: app.mixer.inputLive ? app.mixer.inputLag : 0, sampleRate: Double(app.mixer.sr))
        recording = true
        TakeModel.listening = true
        Log.write("take  records")
    }

    /// Ends the recording and keeps it; nothing done and nothing playing is not a take.
    func finish(file: String? = nil) {
        guard recording else { return }
        sample()
        let tape = app.mixer.tape.endRecording()
        for slot in app.plugins.slots { app.plugins.unit(slot.id)?.watch(nil) }
        let length = now()
        recording = false
        TakeModel.listening = false
        // Only the settings that were turned are the performance's.
        let turned = Dictionary(grouping: events.filter { $0.k == .plug }, by: { $0.id ?? "" }).mapValues { Set($0.compactMap { $0.a.map { UInt32($0) } }) }
        desk.plugs = desk.plugs?.compactMap { p in turned[p.slot].map { ids in PlugAt(slot: p.slot, ident: p.ident, values: p.values.filter { ids.contains($0.key) }) } }
        if shown {
            for f in tape { try? FileManager.default.removeItem(at: TakeModel.folder.appendingPathComponent(f.name)) }
            Log.write("take  a show played meanwhile: only the sound is kept")
            return
        }
        guard length > 0.2, !events.isEmpty || desk.running || !desk.held.isEmpty || !tape.isEmpty || desk.decks.contains(where: \.playing) else { Log.write("take  nothing to keep"); return }
        guard let deskData = TakeModel.pack(desk), let moves = TakeModel.pack(events) else { return }
        saved.append(SavedTake(name: Projects.free("Performance \(saved.count + 1)", among: saved.map(\.name)), beats: length, seconds: hostClock() - beganHost,
                               desk: deskData, moves: moves, tape: tape.isEmpty ? nil : tape, file: file))
        picked = saved.count - 1
        Log.write("take  \(saved[picked].name): \(events.count) moves in \(String(format: "%.1f", length)) beats, \((deskData.count + moves.count) / 1024) KB, inputs \(tape.map { String($0.input + 1) }.joined(separator: " "))")
        events = []
        app.saveSoon()
    }

    private func add(_ e: Event) { events.append(e) }

    func moved(_ p: Param) {
        guard recording, !p.id.hasPrefix("master.cue") else { return }
        let t = now()
        // A knob sends more than can be seen or heard: within a hundredth of a second only its last value stays.
        if let last = events.last, last.k == .param, last.id == p.id, t - last.t < 0.02 { events[events.count - 1].v = p.value; return }
        add(Event(t: t, k: .param, id: p.id, v: p.value))
    }

    private func plugged(_ slot: String, _ id: UInt32, _ value: Float) {
        guard recording else { return }
        let t = now()
        if let i = events.lastIndex(where: { $0.k != .plug || ($0.id == slot && $0.a == Int(id)) }), events[i].k == .plug, t - events[i].t < 0.02 { events[i].v = value; return }
        add(Event(t: t, k: .plug, id: slot, a: Int(id), v: value))
    }

    /// Keys whose press is kept as a press: the ones whose moment matters and whose effect is no state.
    private static func isMove(_ id: String) -> Bool { id.hasPrefix("deckA.") || id.hasPrefix("deckB.") || id == "seq.rec" || id == "seq.stop" }

    /// Before a key does its work. Answers whether `did` is to be told when it is done.
    func will(_ t: Trigger, down: Bool) -> Bool {
        guard recording, TakeModel.isMove(t.id) else { return false }
        if t.id == "seq.rec", app.pads.inputInHand != nil { return false }
        if depth == 0 { add(Event(t: now(), k: down ? .press : .release, id: t.id, v: t.velocity)) }
        depth += 1
        return true
    }
    func did(_ inside: Bool) {
        if inside { depth = max(0, depth - 1) }
        if recording, depth == 0 { sample() }
    }

    /// Something that is kept by itself, with everything it sets off.
    func kept(_ k: Kind, a: Int? = nil, v: Float? = nil, _ work: () -> Void) {
        guard recording else { work(); return }
        if depth == 0 { add(Event(t: now(), k: k, a: a, v: v)) }
        depth += 1
        work()
        depth = max(0, depth - 1)
    }

    /// The sequencer goes or stops, and nothing kept already says so.
    func ran(_ on: Bool, was: Bool) {
        guard recording, depth == 0, on || was else { return }
        add(Event(t: now(), k: .run, a: on ? 1 : 0))
    }

    func note(_ on: Bool, instrument: Int, key: Int, note: Int, velocity: Float = 0) {
        // Keys 800 to 899 are a file's own chords.
        guard recording, !(800..<900).contains(key) else { return }
        add(Event(t: now(), k: on ? .noteDown : .noteUp, a: instrument, b: key, c: note, v: on ? velocity : nil))
    }

    func struck(_ drum: Int, hit: Float) {
        guard recording else { return }
        add(Event(t: now(), k: .drum, a: drum, v: hit))
    }

    /// What changed that no key told of: switches, menus, the pads' settings, the patterns.
    private func sample() {
        guard recording else { return }
        let t = now(), look = look()
        for (id, value) in look where seen[id] != value { add(Event(t: t, k: .dial, id: id, a: value)) }
        seen = Dictionary(look, uniquingKeysWith: { $1 })
        for (i, d) in app.decks.enumerated() where i < desk.decks.count {
            if let path = d.url?.path, !d.loading, path != desk.decks[i].path { desk.decks[i].path = path; add(Event(t: t, k: .track, id: path, a: i)) }
        }
        // While the sequencer writes what is played, playing it again writes it again: only what came of it is compared.
        guard !app.seq.recording, app.seq.recordAt == nil else { return }
        let new = Grid(app.seq.state)
        guard new != grid else { return }
        for p in new.drums.indices where p >= grid.drums.count || new.drums[p] != grid.drums[p] { add(Event(t: t, k: .hits, a: p, hits: new.drums[p])) }
        for (l, patterns) in new.lanes.enumerated() {
            for p in patterns.indices where l >= grid.lanes.count || p >= grid.lanes[l].count || grid.lanes[l][p] != patterns[p] {
                add(Event(t: t, k: .notes, a: l, b: p, notes: patterns[p]))
            }
        }
        if new.loops != grid.loops { add(Event(t: t, k: .loops, loops: new.loops)) }
        grid = new
    }

    struct Grid: Equatable {
        var drums: [[Int]] = [], lanes: [[[SeqNote]]] = [], loops: [PadLoop?] = []
        init() {}
        init(_ s: SeqState) {
            drums = s.drums
            lanes = (s.lanes ?? []).map { $0.notes.map { $0.map { var n = $0; n.skip = Int.min; return n } } }
            loops = s.loops ?? []
        }
    }

    /// Every frame.
    func tick() {
        guard recording || playing else { return }
        frame &+= 1
        // A show started meanwhile makes moves of its own: then there is only the sound.
        if recording, app.engine.plays { shown = true }
        if recording, frame % 3 == 0 { sample() }
        let s = waiting ? 0 : Int(hostClock() - beganHost)
        if s != seconds { seconds = s }
    }

    // MARK: Playing

    func play(_ i: Int) {
        guard saved.indices.contains(i), !recording else { return }
        if playing { stop() }
        guard let desk = TakeModel.unpack(Desk.self, saved[i].desk), let moves = TakeModel.unpack([Event].self, saved[i].moves) else {
            Log.write("take  \(saved[i].name) could not be read")
            return
        }
        app.engine.stopAll()
        app.catcher.cancel()
        mine = capture()
        // The plug-in may have been changed for another since: then its moves are left out.
        plugs = (desk.plugs ?? []).filter { p in app.plugins.unit(p.slot)?.ident == p.ident }
        mine?.plugs = plugs.map { p in PlugAt(slot: p.slot, ident: p.ident, values: Dictionary(p.values.keys.map { ($0, app.plugins.unit(p.slot)?.setting($0) ?? 0) }, uniquingKeysWith: { $1 })) }
        if (desk.plugs ?? []).count > plugs.count { Log.write("take  a plug-in it was played with is not on the desk") }
        app.mixer.tape.load(saved[i].tape ?? [], in: TakeModel.folder)
        picked = i
        playing = true
        playKey.isOn = true
        applying = true
        events = moves; next = 0; length = saved[i].beats; seconds = 0
        sounding = []; repeats = nil; padsFree = false; made = []; madeOuts = []
        put(desk, back: false)
        self.desk = desk
        applying = false
        waiting = true
        waitUntil = hostClock() + 20
        Log.write("take  plays \(saved[i].name)")
        guard !Host.testing || CommandLine.arguments.contains("--sandbox") else { return }
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: .main)
        timer.schedule(deadline: .now(), repeating: 0.002, leeway: .microseconds(500))
        timer.setEventHandler { [unowned self] in self.follow() }
        timer.resume()
        self.timer = timer
    }

    /// Makes the moves whose beat has come.
    func follow() {
        guard playing else { return }
        if waiting {
            // The tracks are still being read, or the transport is not where the take begins yet.
            let host = hostClock()
            if app.decks.contains(where: \.loading), host < waitUntil { return }
            if !lined { lineUp(); lined = true; waitUntil = host + 0.3; return }
            if app.mixer.transportReset, host < waitUntil { return }
            lined = false
            waiting = false
            startClock()
            app.mixer.tape.play(transport: lastTransport)
        }
        let t = now()
        if next < events.count, events[next].t <= t {
            applying = true
            // The pads are the performer's from the moment they are turned to something else.
            if !padsFree, padsAt != whereThePadsAre { padsFree = true }
            while next < events.count, events[next].t <= t { make(events[next]); next += 1 }
            if let repeats { app.pads.drums.repeatOn = repeats.on; app.pads.drums.repeatBeats = repeats.beats }
            if !padsFree { padsAt = whereThePadsAre }
            applying = false
        }
        if t >= length { stop() }
    }
    @ObservationIgnored private var lined = false
    private var whereThePadsAre: String { "\(app.pads.key(app.pads.target)) \(app.pads.mode.rawValue)" }

    /// The transport where it was, the sequencer running if it was, the held notes held.
    private func lineUp() {
        let mixer = app.mixer, desk = self.desk
        applying = true
        defer { applying = false }
        for (i, d) in desk.decks.enumerated() where i < app.decks.count && d.path != nil && app.decks[i].loaded { app.decks[i].put(at: d.position, playing: d.playing) }
        if desk.running {
            let edit = app.seq.edit, patterns = app.seq.laneInstruments.indices.map { app.seq.pattern(ofLane: $0) }
            app.pads.setRunning(true)
            app.seq.sound(drums: desk.drums, lanes: desk.lanes)
            if edit != desk.drums { app.seq.select(edit, track: .drums) }
            for (i, p) in patterns.enumerated() where i < desk.lanes.count && desk.lanes[i] != p { app.seq.select(p, track: .lane(i)) }
        }
        if !(mixer.masterDeck >= 0 && mixer.decks[mixer.masterDeck].playing), app.link.peers == 0, !desk.decks.contains(where: \.playing) {
            mixer.transportStart = desk.transport
            mixer.transportReset = true
        }
        for h in desk.held where h.count == 3 { down(h[0], h[1], h[2], 0.8) }
        for (id, value) in desk.look where id.hasPrefix("held.") && value > 0 { turn(id, value) }
        if let repeats { app.pads.drums.repeatOn = repeats.on; app.pads.drums.repeatBeats = repeats.beats }
        padsAt = whereThePadsAre
    }

    private func down(_ instrument: Int, _ key: Int, _ note: Int, _ velocity: Float) {
        guard let synth = app.instrument(instrument)?.synth else { return }
        synth.noteDown(key: 100_000 + key, note: note, velocity: velocity)
        sounding.insert([instrument, key])
        // A note a pad played lights its pad again, if the pads still show that instrument.
        if (20_000..<20_128).contains(key), app.pads.target == .instrument(instrument) {
            let t = app.pads.triggers[(key - 20_000) / 8]
            VisualBus.shared.hit(frame: t.frame, hue: Float(t.zone.hue), strength: 1)
        }
    }

    private func make(_ e: Event) {
        switch e.k {
        case .param:
            guard let id = e.id, let v = e.v, let p = Registry.shared.params[id], !p.inHand else { return }
            p.set(v)
        case .press, .release:
            guard let id = e.id, let t = Registry.shared.triggers[id] else { return }
            if e.k == .press { t.velocity = e.v ?? 1; t.press() } else { t.release() }
        case .noteDown: down(e.a ?? 0, e.b ?? 0, e.c ?? 60, e.v ?? 0.8)
        case .noteUp:
            app.instrument(e.a ?? 0)?.synth.noteUp(key: 100_000 + (e.b ?? 0))
            sounding.remove([e.a ?? 0, e.b ?? 0])
        case .drum: if let i = e.a, (0..<DrumMachine.padCount).contains(i) { app.pads.replay(drum: i, hit: e.v ?? 0.8) }
        case .dial: if let id = e.id, let a = e.a { turn(id, a) }
        case .start: app.seq.start(countIn: Double(e.v ?? 0))
        case .run: app.pads.setRunning(e.a == 1)
        case .loopDown: if let a = e.a { app.seq.loopDown(a) }
        case .loopUp: if let a = e.a { app.seq.loopUp(a) }
        case .hits: if let p = e.a, let hits = e.hits { app.seq.replay(hits: hits, pattern: p) }
        case .notes: if let l = e.a, let p = e.b, let notes = e.notes { app.seq.replay(notes: notes, lane: l, pattern: p) }
        case .loops: if let loops = e.loops { app.seq.replay(loops: loops) }
        case .plug: if let slot = e.id, let id = e.a, let v = e.v, plugs.contains(where: { $0.slot == slot }) { app.plugins.unit(slot)?.turn(UInt32(id), v) }
        case .track: if let i = e.a, i < app.decks.count, let path = e.id, app.decks[i].url?.path != path { app.decks[i].load(URL(fileURLWithPath: path)) }
        }
    }

    /// Stops, and puts the desk back as it was before the take played.
    func stop() {
        guard playing else { return }
        applying = true
        timer?.cancel(); timer = nil
        app.mixer.tape.stop()
        for s in sounding { app.instrument(s[0])?.synth.noteUp(key: 100_000 + s[1]) }
        sounding = []
        repeats = nil
        waiting = false; lined = false; padsFree = false
        if let mine { put(mine, back: true) }
        for i in made { app.removeInstrument(i) }
        for i in madeOuts { app.removeOut(i) }
        // The lanes of an instrument that went have gone with it.
        if !made.isEmpty, let mine, let state = mine.session.seq { app.seq.state = state }
        made = []; madeOuts = []
        mine = nil
        events = []
        playing = false
        playKey.isOn = false
        applying = false
        Log.write("take  ends")
        app.saveSoon()
    }

    // MARK: The list

    func restore(_ list: [SavedTake]?) { saved = list ?? []; picked = max(0, saved.count - 1) }
    func pick(_ i: Int) { if saved.indices.contains(i) { picked = i } }
    func rename(_ i: Int, to name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard saved.indices.contains(i), !clean.isEmpty, clean != saved[i].name else { return }
        saved[i].name = Projects.free(String(clean.prefix(60)), among: saved.map(\.name))
        app.saveSoon()
    }
    func delete(_ i: Int) {
        guard saved.indices.contains(i) else { return }
        if playing { stop() }
        // The sound of the inputs goes with it; a saved project still has its own copy, and the file REC made stays in Music.
        for f in saved[i].tape ?? [] { try? FileManager.default.removeItem(at: TakeModel.folder.appendingPathComponent(f.name)) }
        saved.remove(at: i)
        picked = min(picked, max(0, saved.count - 1))
        app.saveSoon()
    }

    private static func pack<T: Encodable>(_ value: T) -> Data? {
        guard let json = try? JSONEncoder().encode(value) else { return nil }
        return try? (json as NSData).compressed(using: .zlib) as Data
    }
    static func unpack<T: Decodable>(_ type: T.Type, _ data: Data) -> T? {
        guard let json = try? (data as NSData).decompressed(using: .zlib) as Data else { return nil }
        return try? JSONDecoder().decode(type, from: json)
    }

    // MARK: How the desk stands

    func capture() -> Desk {
        var d = Desk()
        var s = app.sessionNow()
        // The performer's settings are not part of a performance; a plug-in's stay as they are on the desk.
        s.takes = nil; s.midi = []; s.keyMap = []; s.folders = []; s.plugins = []; s.panes = nil
        d.session = s
        d.look = Dictionary(look(), uniquingKeysWith: { $1 })
        let mixer = app.mixer
        d.transport = mixer.transportReset ? mixer.transportStart : mixer.transport
        d.running = app.pads.running
        d.drums = app.seq.playing
        d.lanes = app.seq.laneInstruments.indices.map { app.seq.playing(ofLane: $0) }
        d.decks = app.decks.map { DeckAt(path: $0.url?.path, position: $0.deck.position, playing: $0.deck.playing, tempo: $0.tempo.value) }
        d.held = app.instruments.flatMap { i in i.synth.heldKeys.map { [i.index, $0.key, $0.value] } }
        d.kit = app.pads.kitNow("")
        return d
    }

    /// Puts the desk as it stood. `back`: it is the performer's own, with everything that belongs to it.
    private func put(_ d: Desk, back: Bool) {
        let s = d.session, pads = app.pads
        pads.stopAll()
        for deck in app.decks where deck.deck.playing { deck.put(at: deck.deck.position, playing: false) }
        if let bpm = s.bpm { app.setManualBPM(bpm) }
        if !back {
            for out in s.outs where app.strip(at: out.index) == nil { if app.addOut(at: out.index, name: out.name) != nil { madeOuts.append(out.index) } }
            for i in s.instruments where app.instrument(i.index) == nil {
                if app.addInstrument(at: i.index, name: i.name, out: i.out, kit: i.kit != nil) != nil { made.append(i.index) }
            }
        }
        for i in s.instruments {
            guard let model = app.instrument(i.index) else { continue }
            model.synth.own = i.own; model.synth.preset = i.preset
            if let kit = i.kit { model.kit?.restore(kit) }
        }
        if let state = s.seq { app.seq.state = state }
        if let kit = d.kit { pads.useKit(kit) }
        if var setup = s.padSetup {
            if !back {
                let mine = pads.setup
                setup.kits = mine.kits; setup.grooves = mine.grooves; setup.snaps = mine.snaps
                setup.drumForce = mine.drumForce; setup.noteForce = mine.noteForce
            }
            pads.setup = setup
        }
        for p in d.plugs ?? [] where plugs.contains(where: { $0.slot == p.slot }) { for (id, v) in p.values { app.plugins.unit(p.slot)?.turn(id, v) } }
        for (id, value) in order(d.look) where !id.hasPrefix("held.") { turn(id, value) }
        // The knobs after the effects: choosing an effect brings knobs of its own.
        for (id, v) in s.params where !id.hasPrefix("master.cue") { Registry.shared.params[id]?.set(v, quiet: true) }
        for (i, at) in d.decks.enumerated() where i < app.decks.count {
            app.decks[i].tempo.set(at.tempo, quiet: true)
            guard let path = at.path else { continue }
            if app.decks[i].url?.path != path { app.decks[i].load(URL(fileURLWithPath: path)) } else if back { app.decks[i].put(at: at.position, playing: false) }
        }
        if back { pads.setRepeat(on: (d.look["pads.repeat"] ?? 0) == 1) }
    }

    /// Every switch and choice of the desk that is no knob, in the order they are put back in.
    func look() -> [(String, Int)] {
        var l: [(String, Int)] = [("bpm", Int((app.manualBPM * 1000).rounded()))]
        for i in app.instruments {
            let s = i.synth, p = s.engine.params, n = "inst.\(i.index)."
            l += [(n + "wave1", s.wave1), (n + "wave2", s.wave2), (n + "arpMode", s.arpMode), (n + "arpRate", s.arpRate), (n + "arpOctaves", s.arpOctaves),
                  (n + "octave", s.octave), (n + "arp", p.arpOn ? 1 : 0), (n + "latch", p.arpLatch ? 1 : 0),
                  (n + "bend", Int((p.bend * 1000).rounded())), (n + "mod", Int((p.mod * 1000).rounded()))]
            if let kit = i.kit { for d in 0..<DrumMachine.padCount { l += [(n + "sound.\(d)", kit.variants[d]), (n + "off.\(d)", kit.off[d] ? 1 : 0), (n + "level.\(d)", Int((kit.level[d] * 1000).rounded()))] } }
        }
        for (u, f) in app.fx.enumerated() {
            for (i, slot) in f.slots.enumerated() { l += [("fx.\(u).type.\(i)", slot.type.rawValue), ("fx.\(u).on.\(i)", f.unit.slots[i].on ? 1 : 0)] }
            l.append(("fx.\(u).power", f.unit.on ? 1 : 0))
        }
        for s in app.strips {
            l += [("mix.\(s.index).side", s.xfSide), ("mix.\(s.index).solo", s.strip.solo ? 1 : 0)]
            for (u, on) in s.fxAssign.enumerated() { l.append(("mix.\(s.index).fx.\(u)", on ? 1 : 0)) }
        }
        for s in app.plugins.slots where s.loaded { l.append(("plug." + s.id, s.enabled ? 1 : 0)) }
        l.append(("scene", app.stage.scene))
        let pads = app.pads, seq = app.seq
        l += [("pads.target", code(pads.target)), ("pads.mode", pads.mode.rawValue), ("pads.root", pads.noteRoot), ("pads.scale", pads.noteScale), ("pads.latch", pads.latch ? 1 : 0),
              ("pads.rate", pads.repeatRate), ("pads.pattern", pads.notePattern), ("pads.repeat", pads.repeatOn ? 1 : 0), ("pads.gate", Int((pads.noteGate * 1000).rounded()))]
        for i in 0..<16 {
            l += [("pad.\(i).note", pads.padNote[i]), ("pad.\(i).chord", pads.padChord[i]), ("pad.\(i).noteLevel", Int((pads.noteLevel[i] * 1000).rounded())),
                  ("pad.\(i).level", Int((pads.drumLevel[i] * 1000).rounded())), ("pad.\(i).off", pads.drumOff[i] ? 1 : 0), ("pad.\(i).sound", pads.drums.variants[i]),
                  ("held.\(i)", pads.drums.held[i] > 0 ? 1 : 0)]
        }
        l += [("drums.repeat", pads.drums.repeatOn ? 1 : 0), ("drums.beats", Int((pads.drums.repeatBeats * 1000).rounded()))]
        // A lane is there before anything of it is.
        for (i, n) in seq.laneInstruments.enumerated() { l.append(("lane.\(i).instrument", n)) }
        l += [("seq.on", seq.drumsOn ? 1 : 0), ("seq.pattern", seq.edit), ("seq.bars", seq.bars[seq.edit])]
        for i in seq.laneInstruments.indices { l += [("lane.\(i).on", seq.laneOn[i] ? 1 : 0), ("lane.\(i).pattern", seq.pattern(ofLane: i)), ("lane.\(i).bars", seq.laneBars[i])] }
        return l
    }

    /// A look read from a file has lost its order: the one of the desk is used.
    private func order(_ look: [String: Int]) -> [(String, Int)] { self.look().compactMap { (id, _) in look[id].map { (id, $0) } } }

    private func code(_ t: PadsModel.Target) -> Int {
        switch t {
        case .drums: 0
        case .loops: 1
        case .split: 2
        case .fx: 3
        case .stage: 4
        case .instrument(let i): 100 + i
        case .input(let i): 200 + i
        }
    }

    /// Sets one of them, if it is not so already.
    private func turn(_ id: String, _ value: Int) {
        let part = id.split(separator: ".").map(String.init), on = value == 1, pads = app.pads, seq = app.seq
        func n(_ i: Int) -> Int { i < part.count ? Int(part[i]) ?? 0 : 0 }
        let share = Float(value) / 1000
        switch part[0] {
        case "bpm": let bpm = Double(value) / 1000; if abs(bpm - app.manualBPM) > 0.0005 { app.setManualBPM(bpm) }
        case "inst":
            guard let model = app.instrument(n(1)), part.count > 2 else { return }
            let s = model.synth
            switch part[2] {
            case "wave1": if s.wave1 != value { s.setWave(0, value) }
            case "wave2": if s.wave2 != value { s.setWave(1, value) }
            case "arpMode": if s.arpMode != value { s.setArp(mode: value) }
            case "arpRate": if s.arpRate != value { s.setArp(rate: value) }
            case "arpOctaves": if s.arpOctaves != value { s.setArp(octaves: value) }
            case "octave": if s.octave != value { s.shiftOctave(value - s.octave) }
            case "arp": app.setArp(on, instrument: n(1))
            case "latch": app.setLatch(on, instrument: n(1))
            case "bend": s.engine.params.bend = share
            case "mod": s.engine.params.mod = share
            case "sound": if let kit = model.kit, kit.variants[n(3)] != value { kit.setVariant(n(3), value, audition: false) }
            case "off": if let kit = model.kit, kit.off[n(3)] != on { kit.off[n(3)] = on }
            case "level": if let kit = model.kit, abs(kit.level[n(3)] - share) > 0.0006 { kit.level[n(3)] = share }
            default: break
            }
        case "fx":
            guard app.fx.indices.contains(n(1)), part.count > 2 else { return }
            let f = app.fx[n(1)]
            if part[2] == "power" { app.setPower(n(1), on: on); return }
            guard f.slots.indices.contains(n(3)) else { return }
            if part[2] == "on" { app.setSlot(n(1), n(3), on: on) } else if let type = FXType(rawValue: value), f.slots[n(3)].type != type { f.slots[n(3)].setType(type, keepAmount: true) }
        case "mix":
            guard let s = app.strip(at: n(1)), part.count > 2 else { return }
            switch part[2] {
            case "side": if s.xfSide != value { s.setSide(value) }
            case "solo": if s.strip.solo != on { s.setSolo(on) }
            default: if n(3) < s.fxAssign.count, s.fxAssign[n(3)] != on { s.setFX(n(3), on) }
            }
        case "plug":
            let slot = part.dropFirst().joined(separator: ".")
            if let s = app.plugins.slot(slot), s.loaded, s.enabled != on { app.plugins.toggle(slot) }
        case "scene": if app.stage.scene != value { app.stage.scene = value }
        case "pads":
            guard !padsFree, part.count > 1 else { return }
            switch part[1] {
            case "target":
                let all: [Int: PadsModel.Target] = [0: .drums, 1: .loops, 2: .split, 3: .fx, 4: .stage]
                let to = all[value] ?? (value >= 200 ? .input(value - 200) : .instrument(value - 100))
                if case .instrument(let i) = to, app.instrument(i) == nil { return }
                if case .input(let i) = to, app.input(at: i) == nil { return }
                if pads.target != to { pads.go(to: to) }
            case "mode": if let mode = PadsModel.Mode(rawValue: value), pads.mode != mode { pads.mode = mode }
            case "root": if pads.noteRoot != value { pads.noteRoot = value }
            case "scale": if pads.noteScale != value, PadsModel.scales.indices.contains(value) { pads.noteScale = value }
            case "latch": if pads.latch != on { pads.latch = on }
            case "rate": if pads.repeatRate != value, PadsModel.repeatBeats.indices.contains(value) { pads.setRepeat(rate: value) }
            case "pattern": if pads.notePattern != value { pads.notePattern = value }
            case "repeat": if pads.repeatOn != on { pads.setRepeat(on: on) }
            default: if abs(pads.noteGate - share) > 0.0006 { pads.noteGate = share }
            }
        case "pad":
            let i = n(1)
            guard i < 16, part.count > 2 else { return }
            switch part[2] {
            case "note": if pads.padNote[i] != value { pads.padNote[i] = value }
            case "chord": if pads.padChord[i] != value { pads.padChord[i] = value }
            case "noteLevel": if abs(pads.noteLevel[i] - share) > 0.0006 { pads.noteLevel[i] = share }
            case "level": if abs(pads.drumLevel[i] - share) > 0.0006 { pads.drumLevel[i] = share }
            case "off": if pads.drumOff[i] != on { pads.drumOff[i] = on }
            default: if pads.drums.variants[i] != value { pads.setVariant(i, value, audition: false) }
            }
        case "held":
            let i = n(1)
            guard i < DrumMachine.padCount else { return }
            if !on { pads.drums.held[i] = 0 } else if pads.drums.held[i] == 0 { pads.drums.held[i] = 90 }
        case "drums":
            guard playing, part.count > 1 else { return }
            if repeats == nil { repeats = (pads.drums.repeatOn, pads.drums.repeatBeats) }
            if part[1] == "repeat" { repeats?.on = on } else { repeats?.beats = Double(value) / 1000 }
        case "seq":
            guard part.count > 1 else { return }
            switch part[1] {
            case "on": if seq.drumsOn != on { seq.setDrumsOn(on) }
            case "pattern": if seq.edit != value { seq.select(value, track: .drums) }
            default: if seq.bars[seq.edit] != value { seq.setDrumBars(value) }
            }
        case "lane":
            let i = n(1)
            guard part.count > 2 else { return }
            if part[2] == "instrument" { if !seq.laneInstruments.indices.contains(i), app.instrument(value) != nil { seq.ensureLane(for: value) }; return }
            guard seq.laneInstruments.indices.contains(i) else { return }
            switch part[2] {
            case "on": if seq.laneOn[i] != on { seq.setLaneOn(i, on) }
            case "pattern": if seq.pattern(ofLane: i) != value { seq.select(value, track: .lane(i)) }
            default: if seq.laneBars[i] != value { seq.setLaneBars(value, lane: i) }
            }
        default: break
        }
    }
}
