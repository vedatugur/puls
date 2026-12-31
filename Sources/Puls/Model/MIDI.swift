import QuartzCore
import Foundation
import CoreMIDI
import Observation
import AppKit
import SwiftUI

/// One learned link from a hardware control to a control in the app.
struct MIDIBinding: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case cc, note }
    /// How a controller reports movement: an absolute position, or relative steps in one of two encodings.
    enum Mode: String, Codable, CaseIterable {
        case absolute, steady, relativeTwos, relativeOffset

        var title: String {
            switch self {
            case .absolute: "Absolute"
            case .steady: "Without a jump"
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
        MIDIInputPortCreateWithProtocol(client, "Puls In" as CFString, ._1_0, &port) { [weak self] list, source in
            self?.receive(list, from: source.map { Int(bitPattern: $0) } ?? 0)
        }
        MIDIOutputPortCreate(client, "Puls Out" as CFString, &outPort)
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
                MIDIPortConnectSource(port, src, UnsafeMutableRawPointer(bitPattern: UInt(src)))
                connected.insert(src)
            }
        }
        if names != sources { Log.write("midi  devices: \(names.isEmpty ? "none" : names.joined(separator: ", "))") }
        sources = names
        // By cable and by Bluetooth; the ports its editor uses for settings and scripts are left alone.
        padOuts = (0..<MIDIGetNumberOfDestinations()).map { MIDIGetDestination($0) }.filter {
            var cf: Unmanaged<CFString>?
            MIDIObjectGetStringProperty($0, kMIDIPropertyDisplayName, &cf)
            let name = ((cf?.takeRetainedValue() as String?) ?? "").uppercased()
            return name.contains("SMC-PAD") && !name.contains("PRIVATE") && !name.contains("MCP")
        }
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

    private func receive(_ list: UnsafePointer<MIDIEventList>, from source: Int) {
        for packet in list.unsafeSequence() {
            let count = Int(packet.pointee.wordCount)
            withUnsafeBytes(of: packet.pointee.words) { raw in
                let words = raw.bindMemory(to: UInt32.self)
                for i in 0..<min(count, words.count) {
                    let w = words[i]
                    guard (w >> 28) & 0xF == 2 else { continue }
                    let copy = cameTwice(w & 0xFFFFFF, from: source, at: CACurrentMediaTime())
                    // Only of keys: a knob, and the light script that says it is there, would fill the log.
                    if copy, (w >> 20) & 0xF == 0xB, isKey(cc: Int((w >> 8) & 0x7F), channel: Int((w >> 16) & 0xF)) { Log.write("midi  CC \((w >> 8) & 0x7F) = \(w & 0x7F): a copy by another way, left out") }
                    guard !copy else { continue }
                    handle(status: UInt8((w >> 16) & 0xFF), d1: Int((w >> 8) & 0x7F), d2: Int(w & 0x7F))
                }
            }
        }
    }

    private func isKey(cc: Int, channel: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return lookup["\(MIDIBinding.Kind.cc.rawValue)-\(channel)-\(cc)"].map { Registry.shared.triggers[$0.target] != nil } ?? false
    }

    @ObservationIgnored private var lately: [(message: UInt32, sources: Set<Int>, at: Double)] = []
    @ObservationIgnored private let latelyLock = NSLock()

    /// A device can send everything several ways at once (two ports of its cable, and Bluetooth): the copies of a
    /// message, one from each other source within a moment, are left out, or one press would count as several.
    func cameTwice(_ message: UInt32, from source: Int, at now: Double) -> Bool {
        latelyLock.lock()
        defer { latelyLock.unlock() }
        lately.removeAll { now - $0.at > 0.08 }
        if let i = lately.firstIndex(where: { $0.message == message && !$0.sources.contains(source) }) {
            lately[i].sources.insert(source)
            return true
        }
        lately.append((message, [source], now))
        return false
    }

    /// One MIDI message, as it comes in from a device. Not private: the screen test feeds it messages
    /// the way a controller would, since no controller can be plugged into a test.
    func handle(status: UInt8, d1: Int, d2: Int) {
        let type = status & 0xF0
        let channel = Int(status & 0x0F)
        let isNoteOn = type == 0x90 && d2 > 0
        let isNoteOff = type == 0x80 || (type == 0x90 && d2 == 0)
        let isCC = type == 0xB0

        // The light script on an SMC-PAD says it is there (devices/smc-pad-puls.py).
        if status == 0xBF, d1 == 127 {
            DispatchQueue.main.async { self.lightsAsked(fresh: d2 == 1) }
            return
        }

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
            // Knobs would fill the log with every notch; keys and pads are what it is read for.
            if isNoteOn || (isCC && bound.map { Registry.shared.triggers[$0.target] != nil } ?? true) {
                Log.write("midi  \(isCC ? "CC" : "note") \(d1) = \(d2)  channel \(channel + 1)  → \(bound?.target ?? "not connected")")
            }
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
            DispatchQueue.main.async { 
                AppModel.shared.seq.noteDown(note, velocity: Float(d2) / 127, at: at)
                if TakeModel.listening { AppModel.shared.takes.note(true, instrument: AppModel.shared.keys, key: 10_100 + note, note: note, velocity: Float(d2) / 127) }
            }
        case 0x80, 0x90:
            let note = min(127, max(0, d1 + octaveShift() * 12)), at = AppModel.shared.mixer.transport
            synth.noteOff(note)
            DispatchQueue.main.async { 
                AppModel.shared.seq.noteUp(note, at: at)
                if TakeModel.listening { AppModel.shared.takes.note(false, instrument: AppModel.shared.keys, key: 10_100 + note, note: note) }
            }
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
        if PadsModel.knobTitle(target) != nil { mode = .steady }
        let b = MIDIBinding(kind: kind, channel: channel, number: number, target: target, mode: mode)
        setBindings(bindings.filter { $0.id != b.id && $0.target != target } + [b])
        learnTarget = nil
        onChange?()
    }

    /// Where each knob of the device that must not jump stood last.
    @ObservationIgnored private var lastValue: [String: Int] = [:]

    /// Turns a control by how far the knob moved, not to where the knob stands: the control may have been moved
    /// on screen, or the knob may turn another one since. The knob's two ends are the control's ends.
    private func steady(_ b: MIDIBinding, _ p: Param, _ value: Int) {
        let before = lastValue.updateValue(value, forKey: b.id)
        if value == 0 { p.set(0) } else if value == 127 { p.set(1) } else if let before {
            // The channel's filter stops at its middle on the way across, so that it is easy to switch off.
            let was = p.value
            p.relative(value - before)
            if b.target == PadsModel.channelFilter, (was - 0.5) * (p.value - 0.5) < 0 { p.set(0.5) }
        }
    }

    // MARK: Lights

    @ObservationIgnored private var outPort = MIDIPortRef()
    @ObservationIgnored private var padOuts: [MIDIEndpointRef] = []
    /// The device's light script was heard within the last seconds; what its lights were last told.
    @ObservationIgnored private var lightsUntil = 0.0
    @ObservationIgnored private(set) var lightsSent: [Int: Int] = [:]
    @ObservationIgnored private var lightFrame = 0
    @ObservationIgnored private var recordShown = false
    /// Where messages to the device go; a test listens here instead.
    @ObservationIgnored var sendOut: (([UInt8]) -> Void)?

    private func lightsAsked(fresh: Bool) {
        lightsUntil = CACurrentMediaTime() + 5
        if fresh { lightsSent = [:] }
        send([0xBF, 126, 1])
    }

    private func send(_ bytes: [UInt8]) {
        if let sendOut { sendOut(bytes); return }
        // A test run never touches the device of the performer.
        guard !Host.testing, !padOuts.isEmpty else { return }
        var list = MIDIPacketList()
        let packet = MIDIPacketListInit(&list)
        _ = MIDIPacketListAdd(&list, MemoryLayout<MIDIPacketList>.size, packet, 0, bytes.count, bytes)
        for out in padOuts { MIDISend(outPort, out, &list) }
    }

    /// The lights of the device, by the number the script knows them by: the sixteen pads in their colour, bright while
    /// they sound, and the keys. The recording key blinks while it waits and stays lit while it records.
    func lights(now: Double = Date().timeIntervalSinceReferenceDate) -> [Int: Int] {
        let app = AppModel.shared, pads = app.pads, seq = app.seq
        var out: [Int: Int] = [:]
        for pad in 0..<16 {
            let bright = pads.lit(pad) || pads.glow(pad, now: now) > 0.5
            let empty = pads.part(pad).face == .loops && seq.padLoops[pad] == nil
            out[pad] = empty ? 0 : MIDIManager.lightColor(pads.color(pad)) | (bright ? 64 : 0)
        }
        out[24] = Walk.shared.walking || pads.repeatOn ? 1 : 0
        out[26] = pads.latch ? 1 : 0
        out[27] = seq.running ? 1 : 0
        let half = Int((app.mixer.transport * 2).rounded(.down)) & 1 == 0
        out[29] = seq.recordLight(half: half) ? 1 : 0
        return out
    }

    /// A colour in two bits each of red, green and blue, as strong as it goes: the device's lights are few-coloured.
    static func lightColor(_ color: Color) -> Int {
        guard let c = NSColor(color).usingColorSpace(.sRGB) else { return 21 }
        let parts = [c.redComponent, c.greenComponent, c.blueComponent], top = max(0.01, parts.max() ?? 1)
        return parts.reduce(0) { $0 << 2 | Int(($1 / top * 3).rounded()) }
    }

    /// Every frame: tells the device what changed. Without the light script only the recording key is told, for a
    /// device that keeps that key's light by itself.
    func sendLights() {
        let recording = AppModel.shared.seq.recordLight(half: true)
        if recording != recordShown {
            recordShown = recording
            if hasSMCPad || sendOut != nil { send([0xB0, 29, recording ? 127 : 0]) }
        }
        lightFrame += 1
        guard lightFrame % 2 == 0, CACurrentMediaTime() < lightsUntil else { return }
        for (n, v) in lights().sorted(by: { $0.key < $1.key }) where lightsSent[n] != v {
            lightsSent[n] = v
            send([0xBF, UInt8(n), UInt8(v)])
        }
    }

    // MARK: The recording key

    @ObservationIgnored private var recordKeyAt = -Double.infinity
    @ObservationIgnored private var recordKeyShort = false
    @ObservationIgnored private var recordHold: DispatchWorkItem?
    @ObservationIgnored private var recordWasHeld = false
    /// The device surely says when a key is let go: its light script does. Without it a key may be one that stays lit.
    var tellsLetGo: Bool { CACurrentMediaTime() < lightsUntil }
    /// A test takes the script away at once.
    func forgetLights() { lightsUntil = 0 }
    @ObservationIgnored private var stopKeyAt = -Double.infinity
    @ObservationIgnored private var playKeyAt = -Double.infinity

    /// The REC key of a device sends "on" when pressed and "off" when let go, or, set to stay lit, "on" with one press
    /// and "off" with the next. An "off" long after its "on" is a press of its own.
    private func recordKey(_ t: Trigger, down: Bool) {
        let now = CACurrentMediaTime(), after = now - recordKeyAt
        if down {
            recordKeyAt = now
            let ran = AppModel.shared.seq.running
            t.press()
            // Held, it erases instead: the pads that are struck meanwhile, or, let go without any, the whole pattern.
            guard tellsLetGo else { return }
            let held = DispatchWorkItem { [unowned self] in recordHold = nil; recordWasHeld = true; AppModel.shared.seq.eraseBegins(ran: ran) }
            recordHold = held
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: held)
            return
        }
        settleRecordHold()
        recordHold?.cancel(); recordHold = nil
        if recordWasHeld { recordWasHeld = false; AppModel.shared.seq.eraseEnds(all: after >= 0.7); return }
        if tellsLetGo { return }
        if after < 0.45 { recordKeyShort = true; return }
        if after < 1.5, recordKeyShort { return }
        recordKeyShort = false
        t.press()
    }

    /// On a busy Mac the timer of a hold can come late. The time the key has been down decides, not the timer.
    private func settleRecordHold() {
        guard let held = recordHold, CACurrentMediaTime() - recordKeyAt >= 0.45 else { return }
        held.perform()
        held.cancel()       // its timer has nothing left to do
    }

    /// Whether a pad struck now takes its sound out of the pattern: the REC key is held.
    var recordKeyErases: Bool { settleRecordHold(); return AppModel.shared.seq.erasing }

    // MARK: The feel of the pads

    /// How hard the player strikes this device: the softest and the hardest blow it sends, and the bend between them.
    struct Feel: Equatable { var low = 0, high = 127, curve = 1 }
    static let curves: [(name: String, power: Float)] = [("LIGHT", 0.6), ("EVEN", 1), ("FIRM", 1.6)]
    private static let feelKey = "puls.pad.feel"
    var feel: Feel? = (Host.testing ? nil : UserDefaults.standard.array(forKey: MIDIManager.feelKey) as? [Int]).flatMap {
        $0.count == 3 && $0[1] > $0[0] ? Feel(low: $0[0], high: $0[1], curve: min(2, max(0, $0[2]))) : nil
    } { didSet {
        guard !Host.testing else { return }
        if let feel { UserDefaults.standard.set([feel.low, feel.high, feel.curve], forKey: MIDIManager.feelKey) } else { UserDefaults.standard.removeObject(forKey: MIDIManager.feelKey) }
    } }
    /// The blows of a calibration under way: eight soft, then eight hard. Nil when there is none.
    private(set) var blows: [Int]?
    static let blowsEach = 8

    func calibrate() { blows = blows == nil ? [] : nil }

    var feelText: String {
        if let blows {
            let n = MIDIManager.blowsEach
            return blows.count < n ? "Strike any pads as SOFT as you play: \(blows.count) of \(n)" : "Now as HARD as you play: \(blows.count - n) of \(n)"
        }
        guard let feel else { return feelNote.isEmpty ? "As the device sends it. CALIBRATE fits it to your hand: 8 soft blows, 8 hard ones." : feelNote }
        return "Your blows \(feel.low)–\(feel.high) now fill the whole range"
    }
    private(set) var feelNote = ""

    /// A blow as the pads take it, 0...1.
    private func felt(_ value: Int) -> Float {
        if blows != nil { blows?.append(value); if blows?.count == 2 * MIDIManager.blowsEach { endCalibration() } }
        guard let feel, blows == nil else { return max(0.1, Float(value) / 127) }
        let part = min(1, max(0, Float(value - feel.low) / Float(max(1, feel.high - feel.low))))
        return 0.2 + 0.8 * powf(part, MIDIManager.curves[feel.curve].power)
    }

    private func endCalibration() {
        guard let blows else { return }
        self.blows = nil
        // The middle of each eight: one blow that slipped does not count.
        let n = MIDIManager.blowsEach, soft = blows[..<n].sorted()[n / 2], hard = blows[n...].sorted()[n / 2]
        Log.write("midi  pads calibrated: soft \(soft), hard \(hard)")
        guard hard - soft >= 15 else { feelNote = "Soft and hard came out alike (\(soft), \(hard)). Press CALIBRATE and try again."; feel = nil; return }
        feelNote = ""
        feel = Feel(low: soft, high: hard, curve: feel?.curve ?? 1)
        // The blow has the whole range to itself: the strips beside the pads do not hold it down.
        AppModel.shared.pads.drumForce = 1; AppModel.shared.pads.noteForce = 1
        AppModel.shared.saveSoon()
    }

    // MARK: Ready setups

    /// Whether the M-VAVE SMC-PAD is connected, by cable or Bluetooth.
    var hasSMCPad: Bool { sources.contains { $0.uppercased().contains("SMC-PAD") } }

    /// The SMC-PAD as it comes from the factory (measured on one, 2026-12-28): pads are notes 36-51 on channel
    /// 10 (52-67 on the second pad bank: always the drums, whatever the first bank plays), the knobs CC 30-37, and 38-45 on the second knob bank, the five keys
    /// CC 25-29 on channel 1, from the top: < > ▶ ❚❚ ●.
    static let smcPad: [MIDIBinding] = {
        var list = (0..<16).map { MIDIBinding(kind: .note, channel: 9, number: 36 + $0, target: "pad.\($0 + 1)") }
            + (0..<16).map { MIDIBinding(kind: .note, channel: 9, number: 52 + $0, target: "drum.\($0 + 1)") }
        for (i, key) in ["pad.prevKey", "pad.nextKey", "seq.play", "seq.stop", "seq.rec"].enumerated() {
            list.append(MIDIBinding(kind: .cc, channel: 0, number: 25 + i, target: key))
        }
        // NOTE REPEAT sends something only with the light script on the device.
        list.append(MIDIBinding(kind: .cc, channel: 0, number: 24, target: "pad.act"))
        // The left hand's knobs: the sound of what the pads play, its rhythm, and the walk over the screen (on both banks).
        let knobs = ["step.speed", "hand.3", PadsModel.channelFilter, "hand.4", "hand.1", "hand.2", "walk.x", "walk.y"]
            + ["hand.level", "hand.rate", "hand.attack", "hand.lfo", "step.arp", "step.gate", "walk.x", "walk.y"]
        for (i, knob) in knobs.enumerated() { list.append(MIDIBinding(kind: .cc, channel: 0, number: 30 + i, target: knob, mode: .steady)) }
        return list
    }()

    /// A session from the first evening of the SMC-PAD setup, before its knobs walked the screen: it gets the new one.
    func renewSMCPad() {
        let old = [24: "pad.repeat", 34: "level.1", 36: "level.3", 37: "level.4", 38: "fx1.mix"]
        if old.allSatisfy({ n, t in bindings.contains { $0.kind == .cc && $0.channel == 0 && $0.number == n && $0.target == t } }) {
            setBindings(bindings.filter { !($0.kind == .cc && $0.channel == 0 && (38...45).contains($0.number)) })
            setUpSMCPad()
            Log.write("midi  the SMC-PAD setup is the new one")
        }
        // Before knob 6 was the channel's filter it was the LFO rate, which took the place of the drums' level.
        func at(_ number: Int, _ target: String) -> Int? {
            bindings.firstIndex { $0.kind == .cc && $0.channel == 0 && $0.number == number && $0.target == target }
        }
        if let six = at(35, "hand.rate"), let second = at(39, "level.1") {
            var new = bindings
            new[six].target = PadsModel.channelFilter; new[second].target = "hand.rate"
            setBindings(new)
            Log.write("midi  knob 6 is the channel's filter, the LFO rate is on the second bank")
        }
        // Before resonance stood beside cutoff, it was knob 2, the envelope knob 3 and the channel's filter knob 6.
        if let two = at(31, "hand.2"), let three = at(32, "hand.3"), let six = at(35, PadsModel.channelFilter) {
            var new = bindings
            new[two].target = "hand.3"; new[three].target = PadsModel.channelFilter; new[six].target = "hand.2"
            setBindings(new)
            Log.write("midi  knobs 5 and 6 are cutoff and resonance, knob 3 is the channel's filter")
        }
    }

    /// Connects every control of the SMC-PAD at once. What other devices were taught stays, unless it was the same
    /// control on screen or the same knob.
    func setUpSMCPad() {
        let new = MIDIManager.smcPad, ids = Set(new.map(\.id)), targets = Set(new.map(\.target))
        setBindings(bindings.filter { !ids.contains($0.id) && !targets.contains($0.target) } + new)
        lastMessage = "SMC-PAD connected"
        onChange?()
    }

    private func fire(_ b: MIDIBinding, value: Int, noteOn: Bool, noteOff: Bool) {
        lastMessage = b.source
        if PadMapWindow.isOpen { PadMapModel.shared.heard(b, down: b.kind == .note ? noteOn : value > 0) }
        if PadsModel.steps[b.target] != nil {
            // An endless knob stands still at 0 or 127 and goes on sending it: that is a notch too.
            let before = lastValue.updateValue(value, forKey: b.id)
            let ticks = b.mode == .relativeTwos ? (value < 64 ? value : value - 128) : b.mode == .relativeOffset ? value - 64
                : value == before ? (value == 127 ? 1 : value == 0 ? -1 : 0) : before.map { value - $0 } ?? 0
            AppModel.shared.pads.turn(b.target, by: ticks)
        } else if let p = Registry.shared.params[b.target] ?? AppModel.shared.pads.param(ofKnob: b.target) {
            switch b.mode {
            case .absolute: p.handAt = CACurrentMediaTime(); p.set(Float(value) / 127)
            case .steady: p.handAt = CACurrentMediaTime(); steady(b, p, value)
            case .relativeTwos: p.handAt = CACurrentMediaTime(); p.relative(value < 64 ? value : value - 128)
            case .relativeOffset: p.handAt = CACurrentMediaTime(); p.relative(value - 64)
            }
        } else if let t = Registry.shared.triggers[b.target] {
            if b.kind == .cc, b.target == "seq.stop" {
                // A key set to stay lit sends "off" with every other press; stopping twice does no harm.
                let now = CACurrentMediaTime()
                if value > 0 { stopKeyAt = now; t.press() } else if now - stopKeyAt > 0.45 { t.press() } else { t.release() }
            } else if b.kind == .cc, b.target == "seq.play" {
                // The same for PLAY: standing still, a late "off" starts it.
                let now = CACurrentMediaTime()
                if value > 0 { playKeyAt = now; t.press() } else {
                    t.release()
                    if now - playKeyAt > 0.45, !AppModel.shared.pads.running { t.press() }
                }
            } else if b.kind == .cc, b.target == "seq.rec" {
                recordKey(t, down: value > 0)
            } else if b.kind == .cc {
                if value > 0 { t.press() } else { t.release() }
            } else if noteOn { t.velocity = felt(value); t.press() } else if noteOff { t.release() }
        }
    }
}
