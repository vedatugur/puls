import AVFoundation

/// LISTEN: hears what comes in from outside, or one channel, and offers the key the pads should play in: the note the
/// music rests on, and its scale. A press on an offer sets the pads; the sound goes on meanwhile, so it can be tried.
@Observable
final class ListenModel {
    enum Source: Hashable { case input(Int), deck(Int), instrument(Int), all }

    private(set) var listening = false
    private(set) var guesses: [ScaleFinder.Guess] = []
    /// What is said while there is nothing to offer yet.
    private(set) var message = ""
    private(set) var source = Source.input(0)
    @ObservationIgnored private(set) var key: Trigger!
    @ObservationIgnored private var finder: ScaleFinder?
    @ObservationIgnored private let queue = DispatchQueue(label: "puls.listen", qos: .utility)
    @ObservationIgnored private var read = 0
    @ObservationIgnored private var turn = 0
    @ObservationIgnored private var last = 0.0
    @ObservationIgnored private var looking = false
    @ObservationIgnored private let ear = EarInput()
    @ObservationIgnored private var ownEar = false
    @ObservationIgnored private lazy var ring = AppModel.shared.mixer.ear
    private var app: AppModel { .shared }

    /// How much commoner some of the scales are: two that fit alike are told apart by it.
    static let usual: [Double] = PadsModel.scales.map { ["Major": 0.05, "Minor": 0.05, "Dorian": 0.01, "Harmonic minor": 0.02, "Hicaz": 0.02, "Lydian": -0.03, "Nikriz": -0.03][$0.name] ?? 0 }

    init() {
        key = Trigger("pads.listen", "LISTEN: KEY AND SCALE", .pads) { [unowned self] in self.listening ? self.stop() : self.start(self.source) }
    }

    /// Its row stands in the place of the key's.
    private(set) var shown = false
    private func show() { let now = listening || !guesses.isEmpty || !message.isEmpty; if now != shown { shown = now } }

    func sources() -> [(name: String, source: Source)] {
        app.inputs.map { ("Outside: " + $0.name, .input($0.index)) }
            + (0..<2).filter { app.decks[$0].playing }.map { ("Deck " + ($0 == 0 ? "A" : "B"), .deck($0)) }
            + app.instruments.filter { $0.kit == nil }.map { ($0.name, .instrument($0.index)) } + [("Everything that plays", .all)]
    }

    func start(_ from: Source) {
        if listening { stop() }
        source = from
        // The key belongs to notes: with the pads on the drums there is nothing to set.
        if app.pads.mode != .notes || app.pads.noteKit != nil, let first = app.instruments.first(where: { $0.kit == nil }) { app.pads.go(to: .instrument(first.index)) }
        guesses = []; message = ""
        let mixer = app.mixer
        ring = mixer.ear
        var rate = mixer.sr
        turn += 1
        switch from {
        case .input(let k):
            if app.io.wantsInput { mixer.earSource = 10 + k } else { ring = ear.ring; rate = EarInput.rate; openEar(app.inputs.first { $0.index == k }?.source ?? 0) }
        case .deck(let d): mixer.earSource = d
        case .instrument(let i): mixer.earSource = 100 + i
        case .all: mixer.earSource = 2
        }
        read = ring.written
        finder = ScaleFinder(sampleRate: rate)
        last = CACurrentMediaTime()
        listening = true
        key.isOn = true
        show()
        Log.write("listen starts: \(from)")
    }

    /// The outside, while the mixer has no input open.
    private func openEar(_ channel: Int) {
        let mine = turn
        func failed(_ why: String) {
            guard listening, turn == mine else { return }
            close(); message = why; show()
            Log.write("listen: " + why)
        }
        func open() {
            guard listening, turn == mine else { return }
            ownEar = true
            ear.start(uid: app.inputUID, channel: channel) { if !$0 { failed("NO INPUT FOUND") } }
        }
        // Even asking whether the microphone may be used takes a tenth of a second the first time: not on the screen's time.
        DispatchQueue.global(qos: .userInitiated).async {
            let status = AVCaptureDevice.authorizationStatus(for: .audio)
            DispatchQueue.main.async {
                switch status {
                case .authorized: open()
                case .notDetermined: AVCaptureDevice.requestAccess(for: .audio) { ok in DispatchQueue.main.async { if ok { open() } else { failed("NO MICROPHONE ACCESS") } } }
                default: failed("ALLOW THE MICROPHONE IN SYSTEM SETTINGS")
                }
            }
        }
    }

    func stop() {
        guard listening else { return }
        listening = false
        key.isOn = false
        app.mixer.earSource = -1
        if ownEar { ownEar = false; ear.stop() }
        // What came in since the last look counts too.
        if guesses.isEmpty { message = "FINDING THE KEY…" }
        show()
        look(last: true)
    }

    /// The row goes; the key stays as it was set.
    func close() { stop(); turn += 1; guesses = []; message = ""; show() }

    func name(_ g: ScaleFinder.Guess) -> String { PadsModel.noteNames[g.root] + " " + PadsModel.scales[g.scale].name }
    /// For a narrow key.
    func short(_ g: ScaleFinder.Guess) -> String {
        let scale = PadsModel.scales[g.scale].name
        return PadsModel.noteNames[g.root] + " " + (["Major": "MAJ", "Minor": "MIN", "Minor pentatonic": "MIN 5", "Major pentatonic": "MAJ 5", "Dorian": "DOR", "Harmonic minor": "HARM", "Lydian": "LYD",
                                                       "Hicaz": "HICAZ", "Phrygian · Kürdi": "KÜRDİ", "Nikriz": "NIKRIZ", "Mixolydian": "MIXO"][scale] ?? scale.uppercased())
    }
    func chords(_ g: ScaleFinder.Guess) -> String { ScaleFinder.chords(root: g.root, steps: PadsModel.scales[g.scale].steps, names: PadsModel.noteNames).joined(separator: "  ") }
    func isSet(_ g: ScaleFinder.Guess) -> Bool { app.pads.noteRoot % 12 == g.root && app.pads.noteScale == g.scale }

    func take(_ g: ScaleFinder.Guess) {
        app.pads.noteRoot = app.pads.noteRoot / 12 * 12 + g.root
        app.pads.noteScale = g.scale
        app.saveSoon()
        Log.write("listen sets \(name(g))")
    }

    /// Every frame. A key is not found faster by asking more often: a look every two seconds, away from the screen and
    /// the sound, and one more at the end.
    func tick() {
        guard listening, !looking, CACurrentMediaTime() - last > 2 else { return }
        look(last: false)
    }

    private func look(last ending: Bool) {
        guard let finder else { return }
        last = CACurrentMediaTime()
        let ring = self.ring, end = ring.written, from = max(read, end - ring.capacity * 7 / 8), mine = turn
        read = end
        looking = true
        queue.async { [weak self] in
            var part = [Float](); part.reserveCapacity(max(0, end - from))
            for i in from..<max(from, end) { part.append((ring.l[i & ring.mask] + ring.r[i & ring.mask]) * 0.5) }
            part.withUnsafeBufferPointer { finder.add($0) }
            let found = finder.guesses(PadsModel.scales.map(\.steps), usual: ListenModel.usual), heard = finder.heard, quiet = finder.quiet
            DispatchQueue.main.async {
                guard let self else { return }
                self.looking = false
                guard self.turn == mine else { return }
                // The row is drawn again only when it says something else.
                func keys(_ g: [ScaleFinder.Guess]) -> [Int] { g.map { $0.root * 100 + $0.scale } }
                if ending || keys(found) != keys(self.guesses) { self.guesses = found }
                if ending {
                    self.message = found.isEmpty ? "NOTHING HEARD" : ""
                    self.show()
                    Log.write("listen ends: " + (found.isEmpty ? "nothing" : found.map(self.name).joined(separator: ", ")))
                } else if self.listening, (heard > 4 && quiet > 2.5) || heard > 45 || quiet > 40 { self.stop() }   // the piece has ended, or enough was heard
            }
        }
    }
}
