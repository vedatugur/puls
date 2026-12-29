import Foundation
import AVFoundation
import AppKit
import Observation

/// The performer's side of a deck: transport, cue points, loops, sync and the beat grid.
/// It owns the buttons and the tempo fader and drives the audio `Deck`.
@Observable
final class DeckModel {
    static let loopSizes: [Double] = [0.125, 0.25, 0.5, 1, 2, 4, 8, 16, 32]

    let index: Int
    let zone: Zone
    let letter: String
    @ObservationIgnored let deck: Deck
    @ObservationIgnored private var track: TrackBuffer?
    @ObservationIgnored private var cuePreview = false
    @ObservationIgnored private var nudgeHeld: Double = 0
    @ObservationIgnored private var jogBend: Double = 0
    @ObservationIgnored private var taps: [Double] = []
    @ObservationIgnored private var loadToken = 0

    var title = ""
    var artist = ""
    var url: URL?
    var duration: Double = 0
    var analysis: TrackAnalysis?
    var loading = false
    var error: String?
    var bpm: Double = 0
    var key = ""
    var playing = false
    var sync = false
    /// Both decks are playing at different tempos and neither follows the other: they will drift apart.
    var drifting = false
    var keylock = true
    var quantize = true
    var loopActive = false
    var loopBeats: Double = 4
    var hotCues = [Double?](repeating: nil, count: 8)
    var cuePoint: Double = 0
    var tempoRange: Double = 0.08
    /// Seconds of audio visible in the scrolling waveform.
    var zoom: Double = 8
    var deleteMode = false
    /// What the loaded track is when it did not come from a file: 0 and 1 are the show's two
    /// tracks, 10 and 11 the demo loops, -1 a file or nothing.
    @ObservationIgnored var generated = -1

    @ObservationIgnored private(set) var tempo: Param!
    @ObservationIgnored private(set) var jog: Param!
    @ObservationIgnored private(set) var play: Trigger!
    @ObservationIgnored private(set) var cue: Trigger!
    @ObservationIgnored private(set) var syncButton: Trigger!
    @ObservationIgnored private(set) var keyButton: Trigger!
    @ObservationIgnored private(set) var quantButton: Trigger!
    @ObservationIgnored private(set) var loopButton: Trigger!
    @ObservationIgnored private(set) var loopHalf: Trigger!
    @ObservationIgnored private(set) var loopDouble: Trigger!
    @ObservationIgnored private(set) var jumpBack: Trigger!
    @ObservationIgnored private(set) var jumpForward: Trigger!
    @ObservationIgnored private(set) var nudgeDown: Trigger!
    @ObservationIgnored private(set) var nudgeUp: Trigger!
    @ObservationIgnored private(set) var deleteButton: Trigger!
    @ObservationIgnored private(set) var hot: [Trigger] = []

    init(index: Int, deck: Deck) {
        self.index = index
        self.deck = deck
        zone = index == 0 ? .deckA : .deckB
        letter = index == 0 ? "A" : "B"
        deck.keylock = true
        let p = "deck\(letter)"
        tempo = Param("\(p).tempo", "TEMPO", zone, 0.5, bipolar: true, text: { [unowned self] v in
            String(format: "%+.1f%%", Double(v - 0.5) * 2 * self.tempoRange * 100)
        }) { [unowned self] v in
            self.deck.tempo = 1 + Double(v - 0.5) * 2 * self.tempoRange
        }
        tempo.transient = true
        jog = Param("\(p).jog", "JOG", zone, 0.5) { _ in }
        jog.transient = true
        jog.onRelative = { [unowned self] ticks in self.jogTurn(ticks) }
        play = Trigger("\(p).play", "PLAY", zone) { [unowned self] in self.togglePlay() }
        cue = Trigger("\(p).cue", "CUE", zone, down: { [unowned self] in self.cueDown() }, up: { [unowned self] in self.cueUp() })
        syncButton = Trigger("\(p).sync", "SYNC", zone) { [unowned self] in self.toggleSync() }
        keyButton = Trigger("\(p).keylock", "KEY", zone) { [unowned self] in
            self.keylock.toggle(); self.deck.keylock = self.keylock
        }
        quantButton = Trigger("\(p).quant", "QNT", zone) { [unowned self] in self.quantize.toggle() }
        loopButton = Trigger("\(p).loop", "LOOP", zone) { [unowned self] in self.toggleLoop() }
        loopHalf = Trigger("\(p).loopHalf", "LOOP ÷2", zone) { [unowned self] in self.resizeLoop(-1) }
        loopDouble = Trigger("\(p).loopDouble", "LOOP ×2", zone) { [unowned self] in self.resizeLoop(1) }
        jumpBack = Trigger("\(p).jumpBack", "JUMP ◀", zone) { [unowned self] in self.jump(-1) }
        jumpForward = Trigger("\(p).jumpFwd", "JUMP ▶", zone) { [unowned self] in self.jump(1) }
        nudgeDown = Trigger("\(p).nudgeDown", "NUDGE −", zone, down: { [unowned self] in self.nudgeHeld = -0.04 }, up: { [unowned self] in self.nudgeHeld = 0 })
        nudgeUp = Trigger("\(p).nudgeUp", "NUDGE +", zone, down: { [unowned self] in self.nudgeHeld = 0.04 }, up: { [unowned self] in self.nudgeHeld = 0 })
        deleteButton = Trigger("\(p).del", "DEL", zone) { [unowned self] in self.deleteMode.toggle() }
        hot = (0..<8).map { i in Trigger("\(p).hot\(i + 1)", "CUE \(i + 1)", zone) { [unowned self] in self.hotCue(i) } }
    }

    private var sr: Double { deck.sr }
    var loaded: Bool { deck.loaded }

    /// Called every display frame: mirrors what the audio thread changed and lights the buttons.
    func tick() {
        if playing != deck.playing { playing = deck.playing }
        if loopActive != deck.loopActive { loopActive = deck.loopActive }
        if sync {
            let v = Float(0.5 + (deck.tempo - 1) / (2 * tempoRange))
            if abs(v - tempo.value) > 0.0004 { tempo.set(v, quiet: true) }
        }
        if jogBend != 0 {
            jogBend *= 0.82
            if abs(jogBend) < 0.0008 { jogBend = 0 }
        }
        deck.bend = nudgeHeld + jogBend
        let other = AppModel.shared.decks[1 - index].deck
        let apart = deck.playing && other.playing && !deck.sync && !other.sync && deck.bpm > 0 && other.bpm > 0
            && abs(deck.effectiveBPM - other.effectiveBPM) > 0.05
        if drifting != apart { drifting = apart }
        func led(_ t: Trigger, _ on: Bool) { if t.isOn != on { t.isOn = on } }
        led(play, playing)
        led(cue, loaded && !playing && abs(deck.position - cuePoint) < sr * 0.02)
        led(syncButton, sync)
        led(keyButton, keylock)
        led(quantButton, quantize)
        led(loopButton, loopActive)
        led(deleteButton, deleteMode)
        for i in 0..<8 { led(hot[i], hotCues[i] != nil) }
    }

    // MARK: Loading

    /// A grid given by a file that knows it, in place of the one that was found by listening.
    func setGrid(bpm value: Double?, offset: Double?) {
        if let value, value >= 40, value <= 300 { deck.bpm = value; bpm = value; analysis?.bpm = value }
        if let offset, offset.isFinite { deck.gridOffset = offset; analysis?.gridOffset = offset }
    }

    func load(_ url: URL) {
        loading = true
        error = nil
        loadToken += 1
        let token = loadToken
        let rate = sr
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let t = try TrackLoader.load(url: url, sampleRate: rate)
                let an = TrackLoader.analyze(t)
                DispatchQueue.main.async {
                    guard token == self.loadToken else { return }
                    let (artist, title) = Library.names(for: url)
                    self.install(t, an, url: url, title: title, artist: artist)
                    Task { await self.readTags(url, token: token) }
                }
            } catch {
                DispatchQueue.main.async {
                    guard token == self.loadToken else { return }
                    self.loading = false
                    self.error = error.localizedDescription
                }
            }
        }
    }

    func loadDemo() {
        loading = true
        error = nil
        loadToken += 1
        let token = loadToken
        let rate = sr
        let variant = index
        DispatchQueue.global(qos: .userInitiated).async {
            let demo = DemoTrack.make(variant: variant, sampleRate: rate)
            let an = TrackLoader.analyze(demo.track)
            DispatchQueue.main.async {
                guard token == self.loadToken else { return }
                self.install(demo.track, an, url: nil, title: demo.title, artist: "Puls")
                self.generated = 10 + variant
            }
        }
    }

    /// Puts a track written in code on the deck, with a tempo that is known rather than guessed.
    func installStem(_ t: TrackBuffer, title: String, bpm: Double, kind: Int = -1) {
        loadToken += 1
        defer { generated = kind }
        var an = TrackLoader.analyze(t)
        an.bpm = bpm
        an.gridOffset = 0
        install(t, an, url: nil, title: title, artist: "Puls")
    }

    private func readTags(_ url: URL, token: Int) async {
        let asset = AVURLAsset(url: url)
        guard let items = try? await asset.load(.commonMetadata) else { return }
        var t: String?, a: String?
        for item in items {
            guard let key = item.commonKey, let value = try? await item.load(.stringValue) else { continue }
            if key == .commonKeyTitle { t = value } else if key == .commonKeyArtist { a = value }
        }
        let foundTitle = t, foundArtist = a
        await MainActor.run {
            guard token == self.loadToken else { return }
            if let foundTitle, !foundTitle.isEmpty { self.title = foundTitle }
            if let foundArtist, !foundArtist.isEmpty { self.artist = foundArtist }
        }
    }

    private func install(_ t: TrackBuffer, _ found: TrackAnalysis, url: URL?, title: String, artist: String) {
        var an = found
        deck.setTrack(t)
        track = t
        hotCues = [Double?](repeating: nil, count: 8)
        cuePoint = 0
        analysed = (an.bpm, an.gridOffset)
        gridEdit = false
        if let path = url?.path, let meta = AppModel.shared.store.tracks[path] {
            if meta.edited { an.bpm = meta.bpm; an.gridOffset = meta.grid }
            hotCues = meta.cues + [Double?](repeating: nil, count: max(0, 8 - meta.cues.count))
            cuePoint = meta.cue
        }
        deck.bpm = an.bpm
        deck.gridOffset = an.gridOffset
        deck.keylock = keylock
        deck.sync = sync
        analysis = an
        bpm = an.bpm
        key = an.key
        duration = t.duration
        self.url = url
        generated = -1
        self.title = title
        self.artist = artist
        loading = false
        playing = false
        loopActive = false
        if !sync { tempo.set(0.5, quiet: true); deck.tempo = 1 }
        if cuePoint > 0 { deck.seek(cuePoint) }
        if let url { AppModel.shared.library.noteAnalysis(path: url.path, bpm: an.bpm, key: an.key) }
        save(edited: false)
    }

    private func save(edited: Bool) {
        guard let path = url?.path else { return }
        let store = AppModel.shared.store
        let wasEdited = store.tracks[path]?.edited ?? false
        store.tracks[path] = TrackMeta(bpm: deck.bpm, grid: deck.gridOffset, cues: hotCues, cue: cuePoint,
                                       edited: edited || wasEdited, key: key)
        store.tracksDirty = true
        // The library shows the same tempo, key and cue marks.
        AppModel.shared.library.noteAnalysis(path: path, bpm: deck.bpm, key: key)
    }

    // MARK: Transport

    /// Puts the needle somewhere, playing or not: how a take finds the deck.
    func put(at position: Double, playing on: Bool) {
        guard loaded else { return }
        deck.playing = false
        deck.seek(max(0, position))
        deck.playing = on
        cuePreview = false
        playing = on
    }

    func togglePlay() {
        guard loaded else { return }
        if deck.playing {
            deck.playing = false
        } else {
            // At the end (or within half a second of it) PLAY starts the track again from the cue point,
            // or from the top when the cue point itself is at the end.
            let left = Double(deck.frames) - deck.position
            if deck.ended || left < deck.sr * 0.5 {
                deck.seek(Double(deck.frames) - cuePoint < deck.sr ? 0 : cuePoint)
            }
            // With SYNC on this deck steps onto the other's beat; with SYNC on the other one only,
            // this deck still starts on its beat (the mixer decides which applies).
            deck.phaseSyncRequest = true
            deck.playing = true
        }
        cuePreview = false
        playing = deck.playing
    }

    private func cueDown() {
        guard loaded else { return }
        if deck.playing && !cuePreview {
            deck.playing = false
            deck.seek(cuePoint)
            playing = false
            return
        }
        let pos = deck.position
        if abs(pos - cuePoint) < sr * 0.02 {
            cuePreview = true
            deck.playing = true
        } else {
            cuePoint = quantize ? max(0, deck.snapToBeat(pos)) : pos
            deck.seek(cuePoint)
            save(edited: false)
        }
    }

    private func cueUp() {
        guard cuePreview else { return }
        cuePreview = false
        deck.playing = false
        deck.seek(cuePoint)
    }

    private func toggleSync() {
        sync.toggle()
        deck.sync = sync
        if sync && deck.playing { deck.phaseSyncRequest = true }
    }

    func hotCue(_ i: Int) {
        guard loaded else { return }
        if deleteMode {
            hotCues[i] = nil
            save(edited: false)
            return
        }
        if let p = hotCues[i] {
            var target = p
            // While playing in time, keep the place inside the beat so the jump stays in the groove.
            if quantize, deck.playing, let phase = deck.beatPhase(at: deck.position) {
                target += (phase > 0.5 ? phase - 1 : phase) * deck.beatLength
            }
            deck.seek(max(0, target))
            // On a deck that is standing still a hot cue is "play from here": it jumps and keeps playing.
            if !deck.playing {
                if deck.sync { deck.phaseSyncRequest = true }
                deck.playing = true
                cuePreview = false
                playing = true
            }
        } else {
            let pos = deck.position
            hotCues[i] = quantize ? max(0, deck.snapToBeat(pos)) : pos
            save(edited: false)
        }
    }

    private func loopLength(_ beats: Double) -> Double {
        deck.beatLength > 0 ? deck.beatLength * beats : sr * 0.5 * beats
    }

    func toggleLoop() {
        guard loaded else { return }
        if deck.loopActive {
            deck.loopActive = false
        } else {
            let pos = deck.position
            let start = quantize && deck.bpm > 0 && loopBeats >= 1 ? max(0, deck.snapToBeat(pos)) : pos
            deck.loopStart = start
            deck.loopEnd = start + loopLength(loopBeats)
            deck.loopActive = true
        }
        loopActive = deck.loopActive
    }

    func resizeLoop(_ direction: Int) {
        let sizes = DeckModel.loopSizes
        let i = sizes.firstIndex(of: loopBeats) ?? 5
        loopBeats = sizes[min(sizes.count - 1, max(0, i + direction))]
        if deck.loopActive { deck.loopEnd = deck.loopStart + loopLength(loopBeats) }
    }

    func jump(_ direction: Double) {
        guard loaded else { return }
        let delta = direction * loopLength(loopBeats)
        if deck.loopActive {
            deck.loopStart = max(0, deck.loopStart + delta)
            deck.loopEnd = deck.loopStart + loopLength(loopBeats)
        }
        deck.seek(max(0, deck.position + delta))
    }

    private func jogTurn(_ ticks: Int) {
        guard loaded else { return }
        if deck.playing {
            jogBend = min(0.3, max(-0.3, jogBend + Double(ticks) * 0.012))
        } else {
            deck.seek(max(0, deck.position + Double(ticks) * sr * 0.004))
        }
    }

    // MARK: Scratching from the waveform

    func beginScratch() {
        guard loaded else { return }
        deck.scratchTarget = deck.position
        deck.scratching = true
    }

    func scratch(to pos: Double) {
        let target = min(max(0, pos), Double(max(0, deck.frames - 1)))
        deck.scratchTarget = target
        // The hand can be far ahead of what the audio can chase (eight times speed at most): past
        // two seconds the track jumps to the hand, so a long pull reaches the end of the track.
        if abs(target - deck.position) > 2 * sr { deck.seek(target) }
    }

    /// Lets go of the track. With QNT on it lands on the beat line nearest to where it was left, so
    /// it starts on a beat; `free` (QNT off, or Option held) leaves it exactly where the hand stopped.
    func endScratch(free: Bool = false) {
        guard deck.scratching else { return }
        let left = deck.scratchTarget
        deck.scratching = false
        scrollEnd?.cancel(); scrollEnd = nil
        deck.landing = true
        if quantize, !free, deck.beatLength > 0 {
            deck.seek(min(max(0, deck.snapToBeat(left)), Double(max(0, deck.frames - 1))))
        } else {
            deck.seek(left)
        }
        if deck.sync && deck.playing { deck.phaseSyncRequest = true }
    }

    /// Puts the needle down at a place picked in the overview strip: on the nearest beat line with
    /// QNT on, exactly there when `free`.
    func land(at pos: Double, free: Bool = false) {
        guard loaded else { return }
        let last = Double(max(0, deck.frames - 1))
        let snap = quantize && !free && deck.beatLength > 0
        deck.seek(min(max(0, snap ? deck.snapToBeat(pos) : pos), last))
        if deck.sync && deck.playing { deck.phaseSyncRequest = true }
    }

    /// Two fingers on the trackpad (or the wheel) over the waveform: the track follows the fingers
    /// like a drag does. It is let go a moment after the last movement, the glide included.
    @ObservationIgnored private var scrollEnd: DispatchWorkItem?
    func scrollScrub(points: Double, width: Double) {
        guard loaded, !gridEdit, width > 1 else { return }
        if !deck.scratching { beginScratch() }
        scratch(to: deck.scratchTarget - points * zoom * sr / width)
        scrollEnd?.cancel()
        let end = DispatchWorkItem { [weak self] in self?.endScratch(free: NSEvent.modifierFlags.contains(.option)) }
        scrollEnd = end
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: end)
    }

    // MARK: Beat grid

    func shiftGrid(ms: Double) {
        deck.gridOffset += ms / 1000 * sr
        analysis?.gridOffset = deck.gridOffset
        save(edited: true)
    }

    /// While on, the waveform is for the grid: dragging it moves the beat lines instead of the track.
    var gridEdit = false
    /// What the analysis found for this track, to go back to after correcting by hand.
    @ObservationIgnored var analysed: (bpm: Double, grid: Double)?

    /// Puts the "1" (the start of a bar) exactly where the needle is. Stop on the first kick of a
    /// bar, press, and the whole grid lines up from there.
    func downbeatHere() {
        guard loaded else { return }
        deck.gridOffset = deck.position
        analysis?.gridOffset = deck.gridOffset
        save(edited: true)
    }

    /// Moves the start of the bar one beat earlier or later without moving the beat lines.
    func shiftBar(_ beats: Double) {
        guard loaded, deck.beatLength > 0 else { return }
        shiftGrid(ms: beats * deck.beatLength / sr * 1000)
    }

    /// Changes the tempo by a small step while keeping the beat line nearest the needle where it is,
    /// so a grid that drifts along the track can be pulled straight from where one is listening.
    func nudgeBPM(_ step: Double) {
        guard loaded, deck.bpm > 0 else { return }
        let anchor = deck.snapToBeat(deck.position)
        let beats = ((anchor - deck.gridOffset) / deck.beatLength).rounded()
        setBPM(((deck.bpm + step) * 100).rounded() / 100)
        deck.gridOffset = anchor - beats * deck.beatLength
        analysis?.gridOffset = deck.gridOffset
        save(edited: true)
    }

    /// Drops the corrections and goes back to what the analysis found.
    func resetGrid() {
        guard loaded, let a = analysed else { return }
        deck.bpm = a.bpm; bpm = a.bpm; analysis?.bpm = a.bpm
        deck.gridOffset = a.grid; analysis?.gridOffset = a.grid
        if let path = url?.path, var meta = AppModel.shared.store.tracks[path] {
            meta.bpm = a.bpm; meta.grid = a.grid; meta.edited = false
            AppModel.shared.store.tracks[path] = meta
            AppModel.shared.store.tracksDirty = true
            AppModel.shared.library.noteAnalysis(path: path, bpm: a.bpm, key: key)
        }
    }

    /// Whether this track's grid was corrected by hand.
    var gridEdited: Bool { url.flatMap { AppModel.shared.store.tracks[$0.path]?.edited } ?? false }

    /// The grid buttons: a small shift to line the beats up, or (with Option) a whole beat to move the bar line.
    func nudgeGrid(_ direction: Double) {
        if NSEvent.modifierFlags.contains(.option), deck.beatLength > 0 {
            shiftGrid(ms: direction * deck.beatLength / sr * 1000)
        } else {
            shiftGrid(ms: direction * 5)
        }
    }

    func scaleBPM(_ factor: Double) {
        guard deck.bpm > 0 else { return }
        setBPM(deck.bpm * factor)
    }

    func setBPM(_ value: Double) {
        guard value > 20, value < 400 else { return }
        deck.bpm = value
        bpm = value
        analysis?.bpm = value
        save(edited: true)
    }

    /// Tap along with the track: sets the tempo from the taps and puts a beat under the last one.
    func tap() {
        guard loaded else { return }
        let now = Date().timeIntervalSinceReferenceDate
        if let last = taps.last, now - last > 2 { taps.removeAll() }
        taps.append(now)
        if taps.count > 8 { taps.removeFirst() }
        guard taps.count >= 4 else { return }
        let interval = (taps.last! - taps.first!) / Double(taps.count - 1)
        let tapped = 60 / interval * deck.tempo
        setBPM((tapped * 10).rounded() / 10)
        deck.gridOffset = deck.position
        analysis?.gridOffset = deck.gridOffset
        save(edited: true)
    }

    func setTempoRange(_ r: Double) {
        let current = deck.tempo
        tempoRange = r
        tempo.set(Float(0.5 + (current - 1) / (2 * r)), quiet: true)
        deck.tempo = 1 + Double(tempo.value - 0.5) * 2 * r
    }

    func eject() {
        loadToken += 1
        deck.setTrack(nil)
        track = nil
        analysis = nil
        title = ""; artist = ""; url = nil; duration = 0; bpm = 0; key = ""
        playing = false; loopActive = false; loading = false
    }
}
