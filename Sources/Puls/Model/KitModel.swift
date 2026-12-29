import Foundation
import Observation

/// The drum kit of an instrument: a second drum machine beside the main one, with sounds of its own.
/// Its beats are the instrument's notes, so recording, patterns, loops, latch and the mixer are the
/// ones every instrument has; a note is a drum (`DrumMachine.pad(ofNote:)`).
@Observable
final class KitModel {
    let index: Int
    @ObservationIgnored let machine: DrumMachine
    /// The performer's own sounds: the file and the short name of each drum, empty for a built-in one.
    private(set) var samples = [String](repeating: "", count: DrumMachine.padCount)
    private(set) var custom = [String](repeating: "", count: DrumMachine.padCount)
    private(set) var variants = [Int](repeating: 0, count: DrumMachine.padCount)
    /// How loud each drum is, and the ones that are switched off.
    var level = [Float](repeating: 1, count: DrumMachine.padCount) { didSet { for i in 0..<min(16, level.count) { machine.trim[i] = level[i] } } }
    var off = [Bool](repeating: false, count: DrumMachine.padCount) { didSet { for i in 0..<min(16, off.count) { machine.muted[i] = off[i] } } }
    /// The saved sound (a sampled kit in a plug-in) that plays these drums; empty for Puls's own.
    private(set) var sound = ""
    /// The drum last picked, and the groove last put in the pattern.
    var selected = 0
    var groove = ""
    @ObservationIgnored private var loading = [Int](repeating: 0, count: DrumMachine.padCount)

    private var app: AppModel { AppModel.shared }

    init(index: Int, machine: DrumMachine) { self.index = index; self.machine = machine }

    /// What a session keeps of it.
    struct Saved: Codable { var variants: [Int]; var samples: [String]; var level: [Float]; var off: [Bool]; var sound: String }
    var saved: Saved { Saved(variants: variants, samples: samples, level: level, off: off, sound: sound) }
    func restore(_ s: Saved) {
        guard s.variants.count == 16, s.samples.count == 16, s.level.count == 16, s.off.count == 16 else { return }
        level = s.level.map { min(1, max(0.05, $0)) }
        off = s.off
        put(variants: s.variants, samples: s.samples)
        // The plug-in itself comes back with the session's plug-ins.
        name(sound: s.sound)
    }

    func name(_ pad: Int) -> String { custom[pad].isEmpty ? DrumKit.names[pad] : custom[pad] }

    // MARK: The kit

    var kitName: String {
        if !sound.isEmpty { return sound }
        if let mine = app.pads.myKits.first(where: { $0.sound.isEmpty && $0.variants == variants && $0.samples == samples }) { return mine.name }
        return samples.allSatisfy(\.isEmpty) ? (DrumKit.kits.first { $0.pads == variants }?.name ?? "Your own mix") : "Your own mix"
    }

    func setKit(_ i: Int) {
        guard DrumKit.kits.indices.contains(i) else { return }
        useBuiltIn()
        put(variants: DrumKit.kits[i].pads, samples: samples)
        app.saveSoon()
    }

    func use(_ kept: PadsModel.OwnKit) {
        if kept.sound.isEmpty { useBuiltIn() } else if !useReal(kept.sound) { return }
        put(variants: kept.variants, samples: kept.samples)
        app.saveSoon()
    }

    /// A kit by its name, in any letter case: a ready-made one, or one of the performer's.
    func setKit(named name: String) -> Bool {
        if let i = DrumKit.kits.firstIndex(where: { $0.name.lowercased() == DrumKit.plain(name) }) { setKit(i); return true }
        guard let kept = app.pads.myKits.first(where: { $0.name.lowercased() == name.lowercased() }) else { return false }
        use(kept)
        return true
    }

    func setVariant(_ pad: Int, _ variant: Int, audition: Bool = true) {
        guard variants.indices.contains(pad), DrumKit.variants.indices.contains(variant) else { return }
        machine.setVariant(pad, variant, install: samples[pad].isEmpty)
        variants[pad] = variant
        if audition { machine.hit(pad, velocity: 0.8) }
        app.saveSoon()
    }

    private func put(variants fresh: [Int], samples files: [String]) {
        for pad in 0..<DrumMachine.padCount {
            let v = min(DrumKit.variants.count - 1, max(0, fresh[pad]))
            // A file that is gone leaves the drum on its character.
            let file = FileManager.default.fileExists(atPath: files[pad]) ? files[pad] : ""
            if variants[pad] != v { machine.setVariant(pad, v, install: samples[pad].isEmpty && file.isEmpty); variants[pad] = v }
            if file == samples[pad] { continue }
            if file.isEmpty { resetSound(pad) } else { load(URL(fileURLWithPath: file), on: pad) }
        }
    }

    /// Puts an audio file on a drum (the first ten seconds of it).
    func load(_ url: URL, on pad: Int) {
        let rate = app.mixer.sr
        loading[pad] += 1
        let turn = loading[pad]
        DispatchQueue.global(qos: .userInitiated).async {
            guard let track = try? TrackLoader.load(url: url, sampleRate: rate) else { return }
            let frames = min(track.frames, Int(rate * 10))
            let cut = TrackBuffer(frames: frames, sampleRate: rate)
            memcpy(cut.l, track.l, frames * 4)
            memcpy(cut.r, track.r, frames * 4)
            DispatchQueue.main.async { [weak self] in
                // The drum was given something else while this one was being read.
                guard let self, self.loading[pad] == turn else { return }
                self.machine.setSound(pad, cut)
                self.samples[pad] = url.path
                self.custom[pad] = String(url.deletingPathExtension().lastPathComponent.prefix(10)).uppercased()
                self.app.saveSoon()
            }
        }
    }

    func resetSound(_ pad: Int) {
        loading[pad] += 1
        machine.setSound(pad, nil)
        samples[pad] = ""
        custom[pad] = ""
        app.saveSoon()
    }

    // MARK: A sampled kit in a plug-in

    private func name(sound: String) {
        self.sound = sound
        app.mixer.instrument(index)?.setKitNotes(PadsModel.kitNotes(for: sound))
    }

    @discardableResult
    func useReal(_ sound: String) -> Bool {
        guard let slot = app.instrument(index)?.pluginSlot, app.plugins.loadSavedSound(slot, sound) else { return false }
        app.plugins.setGain(slot, min(app.plugins.gain(slot), 1.4))
        name(sound: sound)
        app.saveSoon()
        return true
    }

    func useBuiltIn() {
        guard !sound.isEmpty, let slot = app.instrument(index)?.pluginSlot else { return }
        app.plugins.remove(slot)
        name(sound: "")
    }

    // MARK: Beats

    /// Writes a groove over the kit's pattern: `cells` are the steps of each drum, 0 for silence.
    private func write(_ cells: [[Int]], bars: Int, name: String) {
        app.seq.ensureLane(for: index)
        app.seq.pushUndo()
        let steps = bars * DrumMachine.stepCount
        var notes: [SeqNote] = []
        for (pad, row) in cells.enumerated() where pad < DrumMachine.padCount && !row.isEmpty {
            for s in 0..<steps where row[s % row.count] > 0 {
                notes.append(SeqNote(step: s, length: 1, note: DrumMachine.note(ofPad: pad), vel: Float(min(127, row[s % row.count])) / 127))
            }
        }
        app.seq.write(notes, bars: bars, instrument: index)
        groove = name
    }

    private var bars: Int {
        guard let lane = app.seq.lane(for: index) else { return 1 }
        return max(1, app.seq.steps(lane: lane, app.seq.pattern(ofLane: lane)) / DrumMachine.stepCount)
    }

    func applyGroove(folder: Int, _ i: Int) {
        guard PadsModel.library.indices.contains(folder), PadsModel.library[folder].grooves.indices.contains(i) else { return }
        let g = PadsModel.library[folder].grooves[i]
        var cells = [[Int]](repeating: [], count: DrumMachine.padCount)
        // x a full strike, o a softer one, g a ghost under the others.
        for row in g.rows { cells[row.pad] = row.steps.map { $0 == "." ? 0 : ($0 == "o" ? 70 : ($0 == "g" ? 46 : 105)) } }
        write(cells, bars: bars, name: g.name)
    }

    func applyMyGroove(_ g: PadsModel.Groove) {
        guard g.cells.count == DrumMachine.padCount else { return }
        write(g.cells, bars: [1, 2, 4].contains(g.bars) ? g.bars : bars, name: g.name)
    }

    /// One drum's steps, written as text: x a strike, X an accent, a dot a rest.
    func setSteps(_ pad: Int, _ row: String) {
        let s = Array(row.filter { !$0.isWhitespace })
        guard variants.indices.contains(pad) else { return }
        let lane = app.seq.ensureLane(for: index), note = DrumMachine.note(ofPad: pad)
        let wide = max(bars, s.count > 32 ? 4 : (s.count > 16 ? 2 : 1)), period = s.count > 32 ? 64 : (s.count > 16 ? 32 : 16)
        var notes = app.seq.notes(ofLane: lane).filter { $0.note != note }
        for k in 0..<(wide * DrumMachine.stepCount) {
            let at = k % period
            guard at < s.count, s[at] != ".", s[at] != "-" else { continue }
            notes.append(SeqNote(step: k, length: 1, note: note, vel: s[at] == "X" ? 1 : 0.79))
        }
        app.seq.write(notes, bars: wide, instrument: index)
    }

    func clear() {
        guard let lane = app.seq.lane(for: index) else { return }
        app.seq.clearLane(lane)
        groove = ""
    }
}
