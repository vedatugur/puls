import Foundation
import AVFoundation
import Observation

/// Everything a second copy of the app needs to play the next few bars the way the live one would.
struct PreviewState: Codable {
    struct DeckState: Codable {
        var generated = -1      // -1 a file, 0 and 1 the show's two tracks, 10 and 11 the demo loops
        var path = ""
        var bpm = 0.0
        var grid = 0.0
        var tempo = 1.0
        var position = 0.0
        var playing = false
        var sync = false
        var loopActive = false
        var loopStart = 0.0
        var loopEnd = 0.0
    }

    var snapshot = Snapshot()
    var master: Float = 0.8
    var bpm = 120.0
    var decks: [DeckState] = []
    var padGrid: [Int] = []
    var seq: SeqState?
    var padRunning = false
    var padSamples: [String] = []
    var padVariants: [Int] = []
    var layers: [[String]] = []
    var script = ""
    var name = ""
    var bars = 8
}

/// Listening to a file before it goes out. A second, silent copy of the app is given the
/// state of the surface and the file, plays the next bars as fast as it can and hands back
/// the sound; that is then played to the headphones (or, with no spare outputs, the speakers).
@Observable
final class Preview {
    private(set) var busy = false
    private(set) var playing = false
    private(set) var status = ""
    var bars = 8

    @ObservationIgnored private var app: AppModel { AppModel.shared }

    /// What is being listened to when it is not the open file: one of Claude's suggestions.
    private(set) var subject = ""
    @ObservationIgnored private var other: (name: String, script: String)?

    func toggle() {
        if playing { stop(); return }
        guard !busy, !app.scripts.current.isEmpty else { return }
        other = nil
        subject = ""
        start()
    }

    /// Listens to a script that is not a file yet. Asking for the one already playing stops it.
    func toggle(script: String, name: String) {
        let same = subject == name
        if playing { stop() }
        guard !same, !busy else { return }
        other = (name, script)
        subject = name
        start()
    }

    private func stop() {
        app.mixer.playPreview(nil)
        playing = false
        status = ""
        subject = ""
    }

    /// Called every frame.
    func tick() {
        if playing != app.mixer.previewPlaying { playing = app.mixer.previewPlaying }
        if !playing && !busy && !subject.isEmpty { subject = "" }
    }

    private func capture() -> PreviewState {
        var s = PreviewState()
        s.snapshot = app.snapshots.capture()
        s.master = app.master.value
        s.bpm = Double(app.mixer.clock.bpm)
        // Start the preview on the next bar line, where the file itself would come in.
        let transport = app.mixer.transport
        let toBar = (4 - transport.truncatingRemainder(dividingBy: 4)).truncatingRemainder(dividingBy: 4)
        s.decks = app.decks.map { m in
            var d = PreviewState.DeckState()
            d.generated = m.generated
            d.path = m.url?.path ?? ""
            d.bpm = m.deck.bpm
            d.grid = m.deck.gridOffset
            d.tempo = m.deck.tempo
            d.playing = m.deck.playing
            d.position = m.deck.position + (m.deck.playing ? toBar * m.deck.beatLength * m.deck.tempo / max(0.01, m.deck.tempo) : 0)
            d.sync = m.sync
            d.loopActive = m.deck.loopActive
            d.loopStart = m.deck.loopStart
            d.loopEnd = m.deck.loopEnd
            return d
        }
        s.padGrid = app.pads.grid
        s.seq = app.seq.state
        s.padRunning = app.pads.running
        s.padSamples = app.pads.samplePaths
        s.padVariants = app.pads.variants
        let name = other?.name ?? app.scripts.current
        s.layers = app.engine.layers.filter { $0 != name }.compactMap { layer in
            app.scripts.source(of: layer).map { [layer, $0] }
        }
        s.script = other?.script ?? app.scripts.text
        s.name = name
        s.bars = bars
        return s
    }

    private func start() {
        guard let exe = Bundle.main.executablePath else { return }
        let dir = app.store.folder("Onizleme")
        let stateURL = dir.appendingPathComponent("durum.json"), outURL = dir.appendingPathComponent("onizleme.wav")
        guard let data = try? JSONEncoder().encode(capture()) else { return }
        try? data.write(to: stateURL, options: .atomic)
        try? FileManager.default.removeItem(at: outURL)
        busy = true
        status = "Preparing the pre-listen…"
        let rate = app.mixer.sr
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = ["--preview", stateURL.path, outURL.path, String(Int(rate))]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        DispatchQueue.global(qos: .userInitiated).async {
            var track: TrackBuffer?
            do {
                try p.run()
                p.waitUntilExit()
                if p.terminationStatus == 0 { track = try? TrackLoader.load(url: outURL, sampleRate: rate) }
            } catch {}
            DispatchQueue.main.async {
                self.busy = false
                guard let track else { self.status = "The pre-listen could not be made; the file may have an error."; self.subject = ""; return }
                self.app.mixer.playPreview(track)
                self.playing = true
                self.status = self.app.cueAvailable ? "Playing on the headphones" : "No headphone output: playing on the main output"
            }
        }
    }

    // MARK: The silent copy

    /// Runs in the second copy of the app: rebuilds the surface, plays the bars, writes the sound.
    static func render(statePath: String, outPath: String, sampleRate: Double) -> Int32 {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: statePath)),
              let state = try? JSONDecoder().decode(PreviewState.self, from: data) else { return 2 }
        let app = AppModel.shared
        let mixer = app.mixer
        mixer.setSampleRate(sampleRate)
        let sr = mixer.sr
        app.setManualBPM(state.bpm)
        app.snapshots.apply(state.snapshot, beats: 0)
        app.master.set(state.master)

        for (i, d) in state.decks.enumerated() where i < app.decks.count {
            let m = app.decks[i]
            var track: TrackBuffer?
            switch d.generated {
            case 0: track = ShowStems.drums(sampleRate: sr)
            case 1: track = ShowStems.melody(sampleRate: sr)
            case 10, 11: track = DemoTrack.make(variant: d.generated - 10, sampleRate: sr).track
            default: if !d.path.isEmpty { track = try? TrackLoader.load(url: URL(fileURLWithPath: d.path), sampleRate: sr) }
            }
            guard let track else { continue }
            m.installStem(track, title: "", bpm: d.bpm, kind: d.generated)
            m.deck.gridOffset = d.grid
            m.deck.tempo = d.tempo
            m.deck.seek(d.position)
            if d.loopActive { m.deck.loopStart = d.loopStart; m.deck.loopEnd = d.loopEnd; m.deck.loopActive = true }
            if d.sync != m.sync { m.syncButton.press(); m.syncButton.release() }
            m.deck.playing = d.playing
        }
        if let saved = state.seq { app.seq.state = saved }
        else if state.padGrid.count == DrumMachine.padCount * DrumMachine.stepCount { app.pads.grid = state.padGrid }
        if state.padVariants.count == DrumMachine.padCount { app.pads.variants = state.padVariants }
        for (i, path) in state.padSamples.enumerated() where i < DrumMachine.padCount && !path.isEmpty {
            if let t = try? TrackLoader.load(url: URL(fileURLWithPath: path), sampleRate: sr) { mixer.drums.setSound(i, t) }
        }
        app.pads.setRunning(state.padRunning)
        for layer in state.layers where layer.count == 2 { app.engine.run(layer[1], name: layer[0], onTheBar: false) }
        app.engine.run(state.script, name: state.name.isEmpty ? "onizleme" : state.name, onTheBar: false)
        if app.engine.failed == state.name, !state.name.isEmpty { return 3 }

        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sr, AVNumberOfChannelsKey: 2,
                                       AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
        let block = 128
        guard let file = try? AVAudioFile(forWriting: URL(fileURLWithPath: outPath), settings: settings),
              let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(block)),
              let ch = buf.floatChannelData else { return 4 }
        let l = allocFloats(block), r = allocFloats(block)
        let total = Int(Double(max(1, state.bars) * 4) * 60 / max(40, state.bpm) * sr) / block
        for _ in 0..<total {
            app.decks.forEach { $0.tick() }
            app.engine.tick()
            app.seq.tick()
            app.snapshots.tick(transport: mixer.transport)
            mixer.render(block, l, r, cueL: nil, cueR: nil)
            memcpy(ch[0], l, block * 4); memcpy(ch[1], r, block * 4)
            buf.frameLength = AVAudioFrameCount(block)
            try? file.write(from: buf)
        }
        return 0
    }
}
