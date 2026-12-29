import Foundation

/// A synth sound the performer kept: its waves, every knob but the volume, and the arpeggiator.
struct SynthPreset: Codable, Equatable {
    var name: String
    var waves: [Int]
    var values: [String: Float]
    /// Mode, rate and octaves, as in a session.
    var arp: [Int]
    var arpOn: Bool
}

/// An effect unit the performer kept: its three effects with their knobs and switches, and D/W.
struct FXPreset: Codable, Equatable {
    struct Slot: Codable, Equatable { var type: Int; var on: Bool; var amount: Float; var param: Float }
    var name: String
    var mix: Float
    var slots: [Slot]
}

/// The performer's own presets: a file each, in the Presets folder of the app's data. They belong to the
/// app and not to a project, so a new project finds them too.
@Observable
final class PresetsModel {
    private(set) var synths: [SynthPreset] = []
    private(set) var effects: [FXPreset] = []
    /// The preset each effect unit was last given, by its place.
    var unitName: [Int: String] = [:]
    private var app: AppModel { .shared }

    private func folder(_ kind: String) -> URL { app.store.folder("Presets").appendingPathComponent(kind, isDirectory: true) }

    func refresh() {
        func read<T: Decodable>(_ kind: String, _ type: T.Type) -> [T] {
            let files = (try? FileManager.default.contentsOfDirectory(at: folder(kind), includingPropertiesForKeys: nil)) ?? []
            return files.filter { $0.pathExtension == "json" }.compactMap { try? JSONDecoder().decode(type, from: Data(contentsOf: $0)) }
        }
        synths = read("Synth", SynthPreset.self).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        effects = read("FX", FXPreset.self).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func clean(_ name: String) -> String {
        String(name.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-").prefix(40))
    }

    private func write<T: Encodable>(_ value: T, _ kind: String, _ name: String) -> Bool {
        let folder = folder(kind)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try JSONEncoder().encode(value).write(to: folder.appendingPathComponent(name + ".json"), options: .atomic)
        } catch { return false }
        refresh()
        return true
    }

    private func remove(_ kind: String, _ name: String) {
        let file = folder(kind).appendingPathComponent(name + ".json")
        // To the Trash, where it can be found again; a test's goes for good.
        if Host.testing { try? FileManager.default.removeItem(at: file) } else { try? FileManager.default.trashItem(at: file, resultingItemURL: nil) }
        refresh()
    }

    // MARK: Synth

    @discardableResult
    func keep(synth: SynthModel, as name: String) -> Bool {
        let name = PresetsModel.clean(name)
        guard !name.isEmpty, !name.hasPrefix(".") else { return false }
        let values = synth.knobs.filter { $0.key != "volume" }.mapValues(\.value)
        // The same name in other letters is the same preset, and the same file on most disks.
        let kept = synths.first { $0.name.lowercased() == name.lowercased() }?.name ?? name
        guard write(SynthPreset(name: kept, waves: [synth.wave1, synth.wave2], values: values,
                                arp: [synth.arpMode, synth.arpRate, synth.arpOctaves], arpOn: synth.engine.params.arpOn), "Synth", kept) else { return false }
        synth.own = kept
        app.saveSoon()
        return true
    }

    func use(_ preset: SynthPreset, on synth: SynthModel) {
        for (key, knob) in synth.knobs where key != "volume" { knob.set(preset.values[key] ?? knob.def, quiet: true) }
        for (osc, wave) in preset.waves.prefix(2).enumerated() where SynthModel.waveNames.indices.contains(wave) { synth.setWave(osc, wave) }
        if preset.arp.count == 3 {
            synth.setArp(mode: min(max(0, preset.arp[0]), SynthModel.arpModes.count - 1), rate: Synth.arpOrder.contains(preset.arp[1]) ? preset.arp[1] : nil,
                         octaves: min(max(1, preset.arp[2]), 4))
        }
        app.setArp(preset.arpOn, instrument: synth.index)
        synth.own = preset.name
        app.saveSoon()
    }

    func deleteSynth(_ name: String) { remove("Synth", name) }

    /// A preset by name, the performer's first and then the ready ones. False when there is none.
    @discardableResult
    func useSynth(named name: String, on synth: SynthModel) -> Bool {
        let wanted = name.lowercased()
        if let own = synths.first(where: { $0.name.lowercased() == wanted }) { use(own, on: synth); return true }
        guard let ready = SynthModel.presets.firstIndex(where: { $0.name.lowercased() == wanted }) else { return false }
        synth.apply(preset: ready)
        return true
    }

    // MARK: Effects

    @discardableResult
    func keep(unit: FXUnitModel, as name: String) -> Bool {
        let name = PresetsModel.clean(name)
        guard !name.isEmpty, !name.hasPrefix(".") else { return false }
        let kept = effects.first { $0.name.lowercased() == name.lowercased() }?.name ?? name
        let slots = unit.slots.indices.map { i in
            FXPreset.Slot(type: unit.slots[i].type.rawValue, on: unit.unit.slots[i].on, amount: unit.slots[i].amount.value, param: unit.slots[i].param.value)
        }
        guard write(FXPreset(name: kept, mix: unit.mix.value, slots: slots), "FX", kept) else { return false }
        unitName[unit.index] = kept
        return true
    }

    /// Puts a kept unit on any of the four. The unit's own ON stays as it is: that is the performer's switch.
    func use(_ preset: FXPreset, on unit: FXUnitModel) {
        for (i, slot) in preset.slots.prefix(unit.slots.count).enumerated() {
            guard let type = FXType(rawValue: slot.type) else { continue }
            unit.slots[i].setType(type, keepAmount: true)
            unit.slots[i].amount.set(slot.amount, quiet: true)
            unit.slots[i].param.set(slot.param, quiet: true)
            app.setSlot(unit.index, i, on: slot.on)
        }
        unit.mix.set(preset.mix, quiet: true)
        unitName[unit.index] = preset.name
        app.saveSoon()
    }

    func deleteFX(_ name: String) {
        remove("FX", name)
        unitName = unitName.filter { $0.value != name }
    }

    @discardableResult
    func useFX(named name: String, on unit: Int) -> Bool {
        guard app.fx.indices.contains(unit), let preset = effects.first(where: { $0.name.lowercased() == name.lowercased() }) else { return false }
        use(preset, on: app.fx[unit])
        return true
    }
}
