import QuartzCore
import Foundation
import CoreMIDI
import Observation

/// One learned link from a hardware control to a control in the app.
struct MIDIBinding: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case cc, note }
    /// How a controller reports movement: an absolute position, or relative steps in one of two encodings.
    enum Mode: String, Codable, CaseIterable {
        case absolute, relativeTwos, relativeOffset

        var title: String {
            switch self {
            case .absolute: "Absolute"
            case .relativeTwos: "Relative (1 / 127)"
            case .relativeOffset: "Relative (65 / 63)"
            }
        }
    }

    var kind: Kind
    var channel: Int
    var number: Int
    var target: String
    var mode: Mode = .absolute

    var id: String { "\(kind.rawValue)-\(channel)-\(number)" }
    var source: String { "\(kind == .cc ? "CC" : "Nota") \(number) · Channel \(channel + 1)" }
}

/// Listens to every MIDI source. Unmapped notes play the synth; mapped controls move
/// whatever they were taught to move.
@Observable
final class MIDIManager {
    private(set) var sources: [String] = []
    private(set) var bindings: [MIDIBinding] = []
    /// Short text of the last message, to show that a controller is alive.
    private(set) var lastMessage = ""
    var learning = false { didSet { if !learning { learnTarget = nil } } }
    var learnTarget: String?

    // MARK: Computer keys

    /// A key of the computer keyboard connected to a control (learned the same way as a MIDI control).
    struct KeyBinding: Codable, Identifiable, Equatable {
        var code: UInt16
        /// What is printed on the key, for the list.
        var name: String
        var target: String
        var id: UInt16 { code }
    }

    private(set) var keyBindings: [KeyBinding] = []
    /// What a knob or fader was at before a key took it to full; put back when the key is let go.
    @ObservationIgnored private var heldValues: [UInt16: Float] = [:]

    func keyBinding(for target: String) -> KeyBinding? { keyBindings.first { $0.target == target } }
    func setKeyBindings(_ list: [KeyBinding]) { keyBindings = list }

    /// While learning with a control picked: connects this key to it. One key drives one control.
    func learnKey(code: UInt16, name: String) {
        guard let target = learnTarget else { return }
        keyBindings.removeAll { $0.code == code || $0.target == target }
        keyBindings.append(KeyBinding(code: code, name: name, target: target))
        lastMessage = "key \(name)"
        learnTarget = nil
        onChange?()
    }

    func removeKey(_ code: UInt16) {
        keyBindings.removeAll { $0.code == code }
        onChange?()
    }

    /// A connected key went down or up. Answers false when the key is not connected to anything.
    /// A button is pressed and released with the key; a knob or fader goes to full while the key
    /// is held and back to where it was when it is let go.
    func key(code: UInt16, down: Bool, repeated: Bool) -> Bool {
        guard let binding = keyBindings.first(where: { $0.code == code }) else { return false }
        if let trigger = Registry.shared.triggers[binding.target] {
            if !down { trigger.release() } else if !repeated { trigger.press() }
        } else if let param = Registry.shared.params[binding.target] {
            if down, !repeated, heldValues[code] == nil {
                heldValues[code] = param.value
                param.set(1)
            } else if !down, let before = heldValues.removeValue(forKey: code) {
                param.set(before)
            }
        }
        return true
    }

    @ObservationIgnored private var client = MIDIClientRef()
    @ObservationIgnored private var port = MIDIPortRef()
    @ObservationIgnored private var lookup: [String: MIDIBinding] = [:]
    @ObservationIgnored private let lock = NSLock()
    @ObservationIgnored private var connected = Set<MIDIEndpointRef>()
    @ObservationIgnored var synth: Synth?
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored var octaveShift: () -> Int = { 0 }

    func start() {
        MIDIClientCreateWithBlock("Puls" as CFString, &client) { [weak self] _ in
            DispatchQueue.main.async { self?.connectAll() }
        }
        MIDIInputPortCreateWithProtocol(client, "Puls In" as CFString, ._1_0, &port) { [weak self] list, _ in
            self?.receive(list)
        }
        connectAll()
    }

    private func connectAll() {
        var names: [String] = []
        for i in 0..<MIDIGetNumberOfSources() {
            let src = MIDIGetSource(i)
            var cf: Unmanaged<CFString>?
            MIDIObjectGetStringProperty(src, kMIDIPropertyDisplayName, &cf)
            names.append((cf?.takeRetainedValue() as String?) ?? "MIDI \(i + 1)")
            if !connected.contains(src) {
                MIDIPortConnectSource(port, src, nil)
                connected.insert(src)
            }
        }
        sources = names
    }

    func setBindings(_ list: [MIDIBinding]) {
        bindings = list
        lock.lock()
        lookup = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { _, b in b })
        lock.unlock()
    }

    func remove(_ b: MIDIBinding) {
        setBindings(bindings.filter { $0.id != b.id })
        onChange?()
    }

    func setMode(_ b: MIDIBinding, _ mode: MIDIBinding.Mode) {
        setBindings(bindings.map { var c = $0; if c.id == b.id { c.mode = mode }; return c })
        onChange?()
    }

    func binding(for target: String) -> MIDIBinding? { bindings.first { $0.target == target } }

    private func receive(_ list: UnsafePointer<MIDIEventList>) {
        for packet in list.unsafeSequence() {
            let count = Int(packet.pointee.wordCount)
            withUnsafeBytes(of: packet.pointee.words) { raw in
                let words = raw.bindMemory(to: UInt32.self)
                for i in 0..<min(count, words.count) {
                    let w = words[i]
                    guard (w >> 28) & 0xF == 2 else { continue }
                    handle(status: UInt8((w >> 16) & 0xFF), d1: Int((w >> 8) & 0x7F), d2: Int(w & 0x7F))
                }
            }
        }
    }

    /// One MIDI message, as it comes in from a device. Not private: the screen test feeds it messages
    /// the way a controller would, since no controller can be plugged into a test.
    func handle(status: UInt8, d1: Int, d2: Int) {
        let type = status & 0xF0
        let channel = Int(status & 0x0F)
        let isNoteOn = type == 0x90 && d2 > 0
        let isNoteOff = type == 0x80 || (type == 0x90 && d2 == 0)
        let isCC = type == 0xB0

        if isCC || isNoteOn || isNoteOff {
            let kind: MIDIBinding.Kind = isCC ? .cc : .note
            let key = "\(kind.rawValue)-\(channel)-\(d1)"
            // While a control is waiting to be taught, the next movement belongs to it.
            if learning, learnTarget != nil, isCC || isNoteOn {
                DispatchQueue.main.async { self.learn(kind, channel, d1, d2) }
                return
            }
            lock.lock()
            let bound = lookup[key]
            lock.unlock()
            if let bound {
                DispatchQueue.main.async { self.fire(bound, value: d2, noteOn: isNoteOn, noteOff: isNoteOff) }
                return
            }
        }

        guard let synth else { return }
        switch type {
        case 0x90 where d2 > 0:
            let note = min(127, max(0, d1 + octaveShift() * 12)), at = AppModel.shared.mixer.transport
            synth.noteOn(note, velocity: Float(d2) / 127)
            DispatchQueue.main.async { AppModel.shared.seq.noteDown(note, velocity: Float(d2) / 127, at: at) }
        case 0x80, 0x90:
            let note = min(127, max(0, d1 + octaveShift() * 12)), at = AppModel.shared.mixer.transport
            synth.noteOff(note)
            DispatchQueue.main.async { AppModel.shared.seq.noteUp(note, at: at) }
        case 0xB0 where d1 == 1:
            synth.params.mod = Float(d2) / 127
        case 0xB0 where d1 == 123:
            synth.allNotesOff()
        case 0xE0:
            synth.params.bend = (Float((d2 << 7) | d1) - 8192) / 8192
        default: break
        }
        if isNoteOn || isCC {
            let text = isCC ? "CC \(d1) = \(d2)" : "Note \(d1)"
            DispatchQueue.main.async { self.lastMessage = text }
        }
    }

    private func learn(_ kind: MIDIBinding.Kind, _ channel: Int, _ number: Int, _ value: Int) {
        lastMessage = kind == .cc ? "CC \(number) = \(value)" : "Note \(number)"
        guard let target = learnTarget else { return }
        var mode = MIDIBinding.Mode.absolute
        if let p = Registry.shared.params[target], p.onRelative != nil { mode = .relativeTwos }
        let b = MIDIBinding(kind: kind, channel: channel, number: number, target: target, mode: mode)
        setBindings(bindings.filter { $0.id != b.id && $0.target != target } + [b])
        learnTarget = nil
        onChange?()
    }

    private func fire(_ b: MIDIBinding, value: Int, noteOn: Bool, noteOff: Bool) {
        lastMessage = b.source
        if let p = Registry.shared.params[b.target] {
            switch b.mode {
            case .absolute: p.handAt = CACurrentMediaTime(); p.set(Float(value) / 127)
            case .relativeTwos: p.handAt = CACurrentMediaTime(); p.relative(value < 64 ? value : value - 128)
            case .relativeOffset: p.handAt = CACurrentMediaTime(); p.relative(value - 64)
            }
        } else if let t = Registry.shared.triggers[b.target] {
            if b.kind == .cc {
                if value > 0 { t.press() } else { t.release() }
            } else if noteOn { t.velocity = max(0.1, Float(value) / 127); t.press() } else if noteOff { t.release() }
        }
    }
}
