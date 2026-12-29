import Foundation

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
    @ObservationIgnored private var frame = 0
    @ObservationIgnored private var opened = false
    private var app: AppModel { .shared }

    /// How much commoner some of the scales are: two that fit alike are told apart by it.
    static let usual: [Double] = PadsModel.scales.map { ["Major": 0.05, "Minor": 0.05, "Dorian": 0.01, "Harmonic minor": 0.02, "Hicaz": 0.02, "Lydian": -0.03, "Nikriz": -0.03][$0.name] ?? 0 }

    init() {
        key = Trigger("pads.listen", "LISTEN: KEY AND SCALE", .pads) { [unowned self] in self.listening ? self.stop() : self.start(self.source) }
    }

    /// Its row stands in the place of the key's.
    var shown: Bool { listening || !guesses.isEmpty || !message.isEmpty }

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
        switch from {
        case .input(let k):
            mixer.earSource = 10 + k
            if !app.io.wantsInput { opened = true; app.setInputEnabled(true) }
        case .deck(let d): mixer.earSource = d
        case .instrument(let i): mixer.earSource = 100 + i
        case .all: mixer.earSource = 2
        }
        read = mixer.ear.written
        finder = ScaleFinder(sampleRate: mixer.sr)
        turn += 1
        listening = true
        key.isOn = true
        Log.write("listen starts: \(from)")
    }

    func stop() {
        guard listening else { return }
        listening = false
        key.isOn = false
        app.mixer.earSource = -1
        if opened { opened = false; app.setInputEnabled(false) }
        if guesses.isEmpty { message = "NOTHING HEARD" }
        Log.write("listen ends: " + (guesses.isEmpty ? "nothing" : guesses.map(name).joined(separator: ", ")))
    }

    /// The row goes; the key stays as it was set.
    func close() { stop(); guesses = []; message = "" }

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

    /// Every frame; the work itself is done some five times a second, away from the screen and the sound.
    func tick() {
        guard listening, let finder else { return }
        frame += 1
        guard frame % 12 == 0 else { return }
        let ring = app.mixer.ear, end = ring.written
        if end - read > ring.capacity / 2 { read = end - ring.capacity / 2 }
        guard end > read else { return }
        var part = [Float](); part.reserveCapacity(end - read)
        for i in read..<end { part.append((ring.l[i & ring.mask] + ring.r[i & ring.mask]) * 0.5) }
        read = end
        let mine = turn
        queue.async { [weak self] in
            part.withUnsafeBufferPointer { finder.add($0) }
            let found = finder.guesses(PadsModel.scales.map(\.steps), usual: ListenModel.usual), heard = finder.heard, quiet = finder.quiet
            DispatchQueue.main.async {
                guard let self, self.listening, self.turn == mine else { return }
                if found != self.guesses { self.guesses = found }
                // The piece has ended, or enough of it was heard.
                if (heard > 4 && quiet > 2.5) || heard > 45 || quiet > 40 { self.stop() }
            }
        }
    }
}
