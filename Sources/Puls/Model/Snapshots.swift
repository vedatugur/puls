import Foundation
import Observation

/// A photograph of the control surface: every knob and fader, which effects are loaded and
/// switched on, where each channel is routed, the synth's selectors and the scene.
struct Snapshot: Codable {
    var params: [String: Float] = [:]
    var fxTypes: [[Int]] = []
    var fxOn: [[Bool]] = []
    var fxPower: [Bool] = []
    var fxAssign: [[Bool]] = []
    var xfSides: [Int] = []
    var waves: [Int] = [0, 0]
    var arp: [Int] = [0, 2, 1]
    var arpOn = false
    var latch = false
    var scene = 0

    init() {}

    /// A hand-edited file may leave things out; whatever is missing is simply not changed.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        params = get(.params, params)
        fxTypes = get(.fxTypes, fxTypes)
        fxOn = get(.fxOn, fxOn)
        fxPower = get(.fxPower, fxPower)
        fxAssign = get(.fxAssign, fxAssign)
        xfSides = get(.xfSides, xfSides)
        waves = get(.waves, waves)
        arp = get(.arp, arp)
        arpOn = get(.arpOn, arpOn)
        latch = get(.latch, latch)
        scene = get(.scene, -1)
    }
}

/// Named snapshots on disk, and the gradual move from the current state to a recalled one.
@Observable
final class Snapshots {
    var names: [String] = []
    /// How many beats a recall takes; 0 jumps.
    var morphBeats: Double = 2
    var last = ""

    @ObservationIgnored private var morphs: [(param: Param, v0: Float, v1: Float, start: Double, length: Double)] = []
    @ObservationIgnored private var app: AppModel { AppModel.shared }

    var folder: URL { app.store.folder("Anlar") }

    private func url(_ name: String) -> URL {
        let safe = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return folder.appendingPathComponent(safe + ".json")
    }

    func refresh() {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        names = files.filter { $0.pathExtension == "json" }.map { $0.deletingPathExtension().lastPathComponent }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    func capture() -> Snapshot {
        var s = Snapshot()
        for (id, p) in Registry.shared.params where !p.transient && !id.hasPrefix("master.") { s.params[id] = p.value }
        s.fxTypes = app.fx.map { $0.slots.map { $0.type.rawValue } }
        s.fxOn = app.fx.map { u in (0..<FXUnit.slotCount).map { u.unit.slots[$0].on } }
        s.fxPower = app.fx.map { $0.unit.on }
        s.fxAssign = app.strips.map(\.fxAssign)
        s.xfSides = app.strips.map(\.xfSide)
        s.waves = [app.synth.wave1, app.synth.wave2]
        s.arp = [app.synth.arpMode, app.synth.arpRate, app.synth.arpOctaves]
        s.arpOn = app.synth.engine.params.arpOn
        s.latch = app.synth.engine.params.arpLatch
        s.scene = app.stage.scene
        return s
    }

    @discardableResult
    func save(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return false }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(capture()) else { return false }
        do { try data.write(to: url(trimmed), options: .atomic) } catch { return false }
        refresh()
        last = trimmed
        return true
    }

    func delete(_ name: String) {
        try? FileManager.default.removeItem(at: url(name))
        refresh()
    }

    /// Moves the surface to a saved snapshot over `beats` beats. Switches flip at once; knobs travel.
    @discardableResult
    func recall(_ name: String, beats: Double? = nil) -> Bool {
        guard let data = try? Data(contentsOf: url(name)), let s = try? JSONDecoder().decode(Snapshot.self, from: data) else { return false }
        apply(s, beats: beats ?? morphBeats)
        last = name
        return true
    }

    func apply(_ s: Snapshot, beats: Double) {
        for (u, types) in s.fxTypes.enumerated() where u < app.fx.count {
            for (i, raw) in types.enumerated() where i < app.fx[u].slots.count {
                if let t = FXType(rawValue: raw), app.fx[u].slots[i].type != t { app.fx[u].slots[i].setType(t, keepAmount: true) }
            }
        }
        for (u, states) in s.fxOn.enumerated() where u < app.fx.count {
            for (i, on) in states.enumerated() where i < FXUnit.slotCount { app.setSlot(u, i, on: on) }
        }
        for (u, on) in s.fxPower.enumerated() where u < app.fx.count { app.setPower(u, on: on) }
        for (ch, list) in s.fxAssign.enumerated() where ch < app.strips.count {
            for (u, on) in list.enumerated() where u < app.fx.count { app.strips[ch].setFX(u, on) }
        }
        for (ch, side) in s.xfSides.enumerated() where ch < app.strips.count { app.strips[ch].setSide(side) }
        if s.waves.count == 2 { app.synth.setWave(0, s.waves[0]); app.synth.setWave(1, s.waves[1]) }
        if s.arp.count == 3 { app.synth.setArp(mode: s.arp[0], rate: s.arp[1], octaves: s.arp[2]) }
        app.setLatch(s.latch)
        app.setArp(s.arpOn)
        if s.scene >= 0 { app.stage.scene = s.scene }

        let now = app.mixer.transport
        morphs.removeAll { s.params[$0.param.id] != nil }
        for (id, target) in s.params {
            guard let p = Registry.shared.params[id], p.value != target else { continue }
            if beats <= 0 { p.set(target) } else { morphs.append((p, p.value, target, now, beats)) }
        }
    }

    /// Called every frame with the transport position.
    func tick(transport: Double) {
        guard !morphs.isEmpty else { return }
        for m in morphs {
            let t = Float(min(1, max(0, (transport - m.start) / m.length)))
            // Ease in and out so a long move does not start or stop with a jerk.
            let k = t * t * (3 - 2 * t)
            m.param.set(m.v0 + (m.v1 - m.v0) * k)
        }
        morphs.removeAll { transport - $0.start >= $0.length }
    }
}
