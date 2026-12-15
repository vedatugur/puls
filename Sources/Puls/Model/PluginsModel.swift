import Foundation
import Observation
import AVFoundation

/// A plug-in as the session remembers it: where it sits, which one it is, and its own settings.
struct SavedPlugin: Codable {
    var slot: String
    var type: UInt32, subtype: UInt32, manufacturer: UInt32
    var name: String
    var state: Data?
    var enabled: Bool
}

/// The plug-in places of the mixer as the screen sees them: what is loaded where, loading and
/// removing, switching on and off, and opening a plug-in's own window.
@Observable
final class PluginsModel {
    struct Slot: Identifiable {
        let id: String
        let title: String
        /// The mixer insert this place stands for, or nil for the instrument.
        let insert: Int?
        var name = ""
        var enabled = true
        var loading = false
        var problem = ""
        var loaded: Bool { !name.isEmpty }
    }

    private(set) var slots: [Slot] = [
        Slot(id: "instrument", title: "ENSTRÜMAN", insert: nil),
        Slot(id: "a", title: "DECK A", insert: 0), Slot(id: "b", title: "DECK B", insert: 1),
        Slot(id: "synth", title: "SYNTH", insert: 2), Slot(id: "input", title: "GİRİŞ", insert: 3),
        Slot(id: "pad", title: "PAD", insert: 4), Slot(id: "master", title: "MASTER", insert: 5),
    ]
    @ObservationIgnored private var units: [String: PluginUnit] = [:]
    @ObservationIgnored private(set) lazy var effects = PluginCatalog.effects()
    @ObservationIgnored private(set) lazy var instruments = PluginCatalog.instruments()
    @ObservationIgnored private var app: AppModel { AppModel.shared }

    func choices(for slot: Slot) -> [PluginInfo] { slot.insert == nil ? instruments : effects }

    private func index(_ id: String) -> Int? { slots.firstIndex { $0.id == id } }

    private func install(_ unit: PluginUnit?, in slot: Slot) {
        if let insert = slot.insert { app.mixer.plugins.setInsert(insert, unit) } else { app.mixer.plugins.setInstrument(unit) }
    }

    /// Loads a plug-in into a place. The plug-in is opened off the audio thread and slipped in when it is ready.
    func load(_ id: String, _ info: PluginInfo, state: Data? = nil, enabled: Bool = true) {
        guard let i = index(id) else { return }
        slots[i].loading = true
        slots[i].problem = ""
        let rate = app.mixer.sr
        AVAudioUnit.instantiate(with: info.description, options: []) { av, error in
            DispatchQueue.main.async {
                guard let i = self.index(id) else { return }
                self.slots[i].loading = false
                guard let av, let unit = try? PluginUnit(av: av, info: info, sampleRate: rate) else {
                    self.slots[i].problem = "Açılamadı" + (error.map { ": " + $0.localizedDescription } ?? "")
                    return
                }
                unit.state = state
                unit.enabled = enabled
                self.units[id]?.closeWindow()
                self.install(unit, in: self.slots[i])
                self.units[id] = unit
                self.slots[i].name = info.name
                self.slots[i].enabled = enabled
                self.app.saveSoon()
            }
        }
    }

    func remove(_ id: String) {
        guard let i = index(id) else { return }
        units[id]?.closeWindow()
        install(nil, in: slots[i])
        units[id] = nil
        slots[i].name = ""
        slots[i].problem = ""
        app.saveSoon()
    }

    func toggle(_ id: String) {
        guard let i = index(id), let unit = units[id] else { return }
        slots[i].enabled.toggle()
        unit.enabled = slots[i].enabled
        app.saveSoon()
    }

    func openWindow(_ id: String) { units[id]?.openWindow() }

    /// The sound card changed its rate: every plug-in is set up again for the new one.
    func resample(_ rate: Double) {
        for slot in slots {
            guard let unit = units[slot.id] else { continue }
            install(nil, in: slot)
            if (try? unit.prepare(sampleRate: rate)) != nil { install(unit, in: slot) }
        }
    }

    var saved: [SavedPlugin] {
        slots.compactMap { slot in
            guard let unit = units[slot.id] else { return nil }
            return SavedPlugin(slot: slot.id, type: unit.info.type, subtype: unit.info.subtype, manufacturer: unit.info.manufacturer,
                               name: unit.info.name, state: unit.state, enabled: slot.enabled)
        }
    }

    /// Brings back the plug-ins a session had. One that is no longer installed is named, not loaded.
    func restore(_ saved: [SavedPlugin]) {
        for s in saved {
            guard let i = index(s.slot) else { continue }
            let all = choices(for: slots[i])
            if let info = all.first(where: { $0.type == s.type && $0.subtype == s.subtype && $0.manufacturer == s.manufacturer }) {
                load(s.slot, info, state: s.state, enabled: s.enabled)
            } else {
                slots[i].problem = "\(s.name) bu Mac'te kurulu değil"
            }
        }
    }
}
