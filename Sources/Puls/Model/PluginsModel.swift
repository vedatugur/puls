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
    // Set for a VST3 only; a session saved before VST3 has none of these.
    var format: String?
    var path: String?
    var uid: String?
    /// The ready sound in Apple's sampler, when that is what plays here.
    var sound: String?
    /// How much louder the plug-in is made on its way out, when not 1: sampled libraries often play far
    /// quieter than a synth.
    var gain: Float?
}

/// The plug-in places as the screen sees them: an insert effect on every out and on the master,
/// and for every instrument a plug-in that can sound in its synth's place. What is loaded where,
/// loading and removing, switching on and off, and opening a plug-in's own window.
@Observable
final class PluginsModel {
    struct Slot: Identifiable {
        let id: String
        var title: String
        /// The mixer insert this place stands for, or nil for an instrument's plug-in.
        let insert: Int?
        /// The instrument this place belongs to, or nil for an insert.
        let instrument: Int?
        var name = ""
        var enabled = true
        var loading = false
        var problem = ""
        var loaded: Bool { !name.isEmpty }
    }

    private(set) var slots: [Slot] = []
    @ObservationIgnored private var units: [String: PluginUnit] = [:]
    @ObservationIgnored private(set) lazy var effects = PluginCatalog.effects()
    @ObservationIgnored private(set) lazy var instruments = PluginCatalog.instruments()
    @ObservationIgnored private var app: AppModel { AppModel.shared }
    /// The VST3 plug-ins found so far; filled by `scan`.
    private(set) var vst3: [PluginInfo] = []
    /// Bundles that could not be looked into (crashed, hung, or would not load).
    private(set) var unreadable: [String] = []
    private(set) var scanning = false
    @ObservationIgnored private var scanned = false

    func choices(for slot: Slot) -> [PluginInfo] { slot.insert == nil ? instruments : effects }
    func vst3Choices(for slot: Slot) -> [PluginInfo] { vst3.filter { $0.instrument == (slot.insert == nil) } }
    func slot(_ id: String) -> Slot? { slots.first { $0.id == id } }

    /// The outs or the instruments changed: the places follow, keeping what is loaded in those that stay.
    func outsChanged() {
        var next: [Slot] = []
        func keep(_ id: String, _ title: String, insert: Int?, instrument: Int?) {
            var slot = Slot(id: id, title: title, insert: insert, instrument: instrument)
            if let old = self.slot(id) { slot.name = old.name; slot.enabled = old.enabled; slot.loading = old.loading; slot.problem = old.problem }
            next.append(slot)
        }
        for instrument in app.instruments { keep(instrument.pluginSlot, instrument.name, insert: nil, instrument: instrument.index) }
        for strip in app.strips { keep(strip.key, strip.name, insert: strip.index, instrument: nil) }
        keep("master", "MASTER", insert: PluginRack.masterInsert, instrument: nil)
        slots = next
    }

    /// Looks for VST3 plug-ins, once; `fresh` looks into every bundle again.
    func scan(fresh: Bool = false) {
        guard !scanning, fresh || !scanned else { return }
        scanning = true
        scanned = true
        DispatchQueue.global(qos: .userInitiated).async {
            let result = PluginCatalog.scanVST3(fresh: fresh)
            DispatchQueue.main.async {
                self.vst3 = result.found
                self.unreadable = result.failed.map { ($0 as NSString).lastPathComponent }
                self.scanning = false
            }
        }
    }

    private func index(_ id: String) -> Int? { slots.firstIndex { $0.id == id } }

    private func install(_ unit: PluginUnit?, in slot: Slot) {
        if let insert = slot.insert { app.mixer.plugins.setInsert(insert, unit) }
        else if let instrument = slot.instrument { app.mixer.setPlugin(unit, instrument: instrument) }
    }

    /// Loads a plug-in into a place. The plug-in is opened off the audio thread and slipped in when it is ready.
    func load(_ id: String, _ info: PluginInfo, state: Data? = nil, enabled: Bool = true, gain: Float = 1) {
        guard let i = index(id) else { return }
        slots[i].loading = true
        slots[i].problem = ""
        let rate = app.mixer.sr
        func finish(_ unit: PluginUnit?, _ problem: String) {
            guard let i = self.index(id) else { return }
            self.slots[i].loading = false
            guard let unit else { self.slots[i].problem = "Could not open" + (problem.isEmpty ? "" : ": " + problem); return }
            unit.state = state
            unit.enabled = enabled
            unit.gain = gain
            self.units[id]?.closeWindow()
            self.install(unit, in: self.slots[i])
            self.units[id] = unit
            self.slots[i].name = info.name
            self.slots[i].enabled = enabled
            self.app.saveSoon()
        }
        if info.format == .vst3 {
            // A VST3 starts up on the main thread, as its makers expect; the screen shows "opening…" first.
            DispatchQueue.main.async {
                do { finish(try PluginUnit(vst3: info, sampleRate: rate), "") } catch { finish(nil, error.localizedDescription) }
            }
            return
        }
        AVAudioUnit.instantiate(with: info.description, options: []) { av, error in
            DispatchQueue.main.async {
                finish(av.flatMap { try? PluginUnit(av: $0, info: info, sampleRate: rate) }, error?.localizedDescription ?? "")
            }
        }
    }

    /// Puts a sampled sound that is already on this Mac (a violin, a piano...) in an instrument's place.
    /// It is there at once. Answers whether the sound could be opened.
    @discardableResult
    /// How much a plug-in's sound is turned up: sampled instruments come out far quieter than the synth
    /// and the drums, so each has a level of its own, kept with the session.
    func gain(_ id: String) -> Float { let _ = gainVersion; return units[id]?.gain ?? 1 }
    func setGain(_ id: String, _ gain: Float) {
        guard let unit = units[id] else { return }
        unit.gain = min(8, max(0.25, gain))
        gainVersion += 1
        app.saveSoon()
    }
    /// Bumped when a level changes, so the screen shows it.
    private(set) var gainVersion = 0
    /// The level a sampled sound of this Mac starts at: they are recorded quietly (the sampler unit's own start level).
    static let soundGain: Float = 6

    func loadSound(_ id: String, _ sound: String, enabled: Bool = true, gain: Float = PluginsModel.soundGain) -> Bool {
        guard let i = index(id), slots[i].insert == nil else { return false }
        if let unit = units[id], unit.sound != nil, unit.setSound(sound) {
            slots[i].name = ReadySounds.title(sound)
            app.saveSoon()
            return true
        }
        guard let unit = ReadySounds.unit(sound, sampleRate: app.mixer.sr) else {
            slots[i].problem = "Could not open the sound " + ReadySounds.title(sound)
            return false
        }
        unit.enabled = enabled
        unit.gain = gain
        units[id]?.closeWindow()
        install(unit, in: slots[i])
        units[id] = unit
        slots[i].name = ReadySounds.title(sound)
        slots[i].enabled = enabled
        slots[i].problem = ""
        slots[i].loading = false
        app.saveSoon()
        return true
    }

    // MARK: Saved sounds

    /// Sounds the performer saved: a plug-in together with everything set up inside it (the instrument
    /// loaded in Kontakt, a synth's preset), under a name. One click, or one line in a file, brings it back
    /// on any instrument. They are files in the Sounds folder of the app's data.
    private(set) var savedSounds: [String] = []
    private var soundsFolder: URL { app.store.folder("Sounds") }
    private func soundFile(_ name: String) -> URL { soundsFolder.appendingPathComponent(name + ".json") }

    func refreshSounds() {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: soundsFolder.path)) ?? []
        savedSounds = files.filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Saves what an instrument sounds with now, under a name. Answers whether there was a plug-in to save.
    @discardableResult
    func saveSound(_ id: String, as name: String) -> Bool {
        let clean = name.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "/", with: "-")
        guard !clean.isEmpty, let entry = saved.first(where: { $0.slot == id }), let data = try? JSONEncoder().encode(entry) else { return false }
        do { try data.write(to: soundFile(clean), options: .atomic) } catch { return false }
        refreshSounds()
        return true
    }

    func deleteSound(_ name: String) {
        // The performer's sound goes to the Trash, where it can be found again; a test's goes for good,
        // so a test run leaves nothing in the performer's Trash.
        if Host.testing { try? FileManager.default.removeItem(at: soundFile(name)) }
        else { try? FileManager.default.trashItem(at: soundFile(name), resultingItemURL: nil) }
        refreshSounds()
    }

    /// The saved sound of a name, in any letter case.
    func savedSound(named name: String) -> String? {
        if savedSounds.isEmpty { refreshSounds() }
        return savedSounds.first { $0.lowercased() == name.lowercased().trimmingCharacters(in: .whitespaces) }
    }

    /// Puts a saved sound in an instrument's place. A VST3 is there at once; an Audio Unit a moment later.
    @discardableResult
    func loadSavedSound(_ id: String, _ name: String) -> Bool {
        guard let i = index(id), let found = savedSound(named: name),
              let data = try? Data(contentsOf: soundFile(found)), let s = try? JSONDecoder().decode(SavedPlugin.self, from: data) else { return false }
        if let sound = s.sound { return loadSound(id, sound, enabled: s.enabled) }
        // An instrument's sound goes on an instrument, an effect on an out or the master: never across.
        if s.slot.hasPrefix("inst") != (slots[i].insert == nil) { return false }
        if s.format == "vst3" {
            guard let path = s.path, let uid = s.uid, FileManager.default.fileExists(atPath: path),
                  let unit = try? PluginUnit(vst3: PluginInfo(vst3: path, uid: uid, name: s.name, maker: "", instrument: slots[i].insert == nil), sampleRate: app.mixer.sr) else {
                slots[i].problem = "\(s.name) is not installed on this Mac"
                return false
            }
            unit.state = s.state
            unit.enabled = s.enabled
            unit.gain = s.gain ?? 1
            units[id]?.closeWindow()
            install(unit, in: slots[i])
            units[id] = unit
            slots[i].name = found
            slots[i].enabled = s.enabled
            slots[i].problem = ""
            slots[i].loading = false
            app.saveSoon()
            return true
        }
        guard let info = choices(for: slots[i]).first(where: { $0.type == s.type && $0.subtype == s.subtype && $0.manufacturer == s.manufacturer }) else {
            slots[i].problem = "\(s.name) is not installed on this Mac"
            return false
        }
        load(id, info, state: s.state, enabled: s.enabled, gain: s.gain ?? 1)
        return true
    }

    /// The ready sound an instrument is playing, if it is playing one.
    func sound(of id: String) -> String? { units[id]?.sound }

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

    /// The plug-in in a place, for a performance that keeps its settings.
    func unit(_ id: String) -> PluginUnit? { units[id] }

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
            let vst = unit.info.format == .vst3
            return SavedPlugin(slot: slot.id, type: unit.info.type, subtype: unit.info.subtype, manufacturer: unit.info.manufacturer,
                               name: unit.info.name, state: unit.state, enabled: slot.enabled,
                               format: vst ? "vst3" : nil, path: vst ? unit.info.path : nil, uid: vst ? unit.info.uid : nil, sound: unit.sound,
                               gain: unit.gain != 1 ? unit.gain : nil)
        }
    }

    /// Brings back the plug-ins a session had. One that is no longer installed is named, not loaded.
    func restore(_ saved: [SavedPlugin]) {
        for var s in saved {
            // Before instruments were a list, the one instrument plug-in was kept under this name.
            if s.slot == "instrument" { s.slot = "inst0" }
            guard let i = index(s.slot) else { continue }
            if let sound = s.sound {
                if !loadSound(s.slot, sound, enabled: s.enabled, gain: s.gain ?? PluginsModel.soundGain) { slots[i].problem = "The sound \(ReadySounds.title(sound)) is not on this Mac" }
                continue
            }
            if s.format == "vst3" {
                if let path = s.path, let uid = s.uid, FileManager.default.fileExists(atPath: path) {
                    load(s.slot, PluginInfo(vst3: path, uid: uid, name: s.name, maker: "", instrument: slots[i].insert == nil), state: s.state, enabled: s.enabled, gain: s.gain ?? 1)
                } else {
                    slots[i].problem = "\(s.name) is not installed on this Mac"
                }
                continue
            }
            let all = choices(for: slots[i])
            if let info = all.first(where: { $0.type == s.type && $0.subtype == s.subtype && $0.manufacturer == s.manufacturer }) {
                load(s.slot, info, state: s.state, enabled: s.enabled, gain: s.gain ?? 1)
            } else {
                slots[i].problem = "\(s.name) is not installed on this Mac"
            }
        }
    }
}
