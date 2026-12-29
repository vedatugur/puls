import QuartzCore
import SwiftUI
import Observation

/// The part of the instrument a control belongs to. It decides the control's colour on
/// screen and the colour of the light it throws on the stage.
enum Zone: Int, CaseIterable {
    case deckA, deckB, synth, input, fx1, fx2, mixer, master, stage, fx3, fx4, pads

    static let effects: [Zone] = [.fx1, .fx2, .fx3, .fx4]

    /// Hue 0...1.
    var hue: Double {
        switch self {
        case .deckA: 0.52
        case .deckB: 0.90
        case .synth: 0.27
        case .input: 0.08
        case .fx1: 0.74
        case .fx2: 0.63
        case .mixer: 0.14
        case .master: 0.0
        case .stage: 0.45
        case .fx3: 0.48
        case .fx4: 0.97
        case .pads: 0.04
        }
    }

    /// The part's colour in the look in use: its own hue, as strong and bright as the look has it,
    /// or the look's one hue for every part.
    var color: Color {
        let skin = Theme.skin
        if let one = skin.oneHue { return Color(hue: one, saturation: self == .master ? 0.35 : skin.saturation, brightness: skin.brightness) }
        return self == .master ? Color(white: 0.95) : Color(hue: hue, saturation: self == .mixer ? skin.saturation * 0.7 : skin.saturation, brightness: skin.brightness)
    }
}

/// A continuous control: a knob or a fader. Every change, whatever its source (mouse,
/// keyboard, MIDI, sync), goes through `set`, which applies it to the sound and tells the
/// stage about it. That single path is what lets any control drive the visuals.
@Observable
final class Param: Identifiable {
    let id: String
    let name: String
    let zone: Zone
    let def: Float
    let bipolar: Bool
    private(set) var value: Float

    @ObservationIgnored var apply: (Float) -> Void
    @ObservationIgnored var text: (Float) -> String
    /// Where the control sits in the window, top-left origin.
    @ObservationIgnored var frame: CGRect = .zero
    /// True while a finger or the mouse is on the control.
    @ObservationIgnored var held = false
    /// When the hand last moved it by scrolling or from a controller.
    @ObservationIgnored var handAt: Double = 0
    /// The performer is moving this control right now: a script keeps its hands off.
    var inHand: Bool { held || CACurrentMediaTime() - handAt < 0.7 }
    /// Handles a relative encoder or jog wheel; defaults to stepping the value.
    @ObservationIgnored var onRelative: ((Int) -> Void)?
    /// Not written to the saved session (tempo of a track that is no longer loaded, for example).
    @ObservationIgnored var transient = false

    init(_ id: String, _ name: String, _ zone: Zone, _ def: Float, bipolar: Bool = false,
         text: @escaping (Float) -> String = { "\(Int(($0 * 100).rounded()))" },
         apply: @escaping (Float) -> Void) {
        self.id = id
        self.name = name
        self.zone = zone
        self.def = def
        self.bipolar = bipolar
        self.value = def
        self.text = text
        self.apply = apply
        Registry.shared.add(self)
    }

    func set(_ v: Float, quiet: Bool = false) {
        let c = min(1, max(0, v))
        guard c != value else { return }
        let old = value
        value = c
        apply(c)
        if TakeModel.listening, !quiet { AppModel.shared.takes.moved(self) }
        if !quiet { VisualBus.shared.touch(id: id, frame: frame, hue: Float(zone.hue), delta: abs(c - old), value: c) }
    }

    func reset() { set(def) }

    func relative(_ ticks: Int) {
        if let onRelative { onRelative(ticks) } else { set(value + Float(ticks) / 127) }
    }

    var display: String { text(value) }
}

/// A button: play, cue, a hot cue pad, an effect on/off. Like `Param`, every press goes
/// through one path so MIDI, the keyboard and the mouse behave the same and all light the stage.
@Observable
final class Trigger: Identifiable {
    let id: String
    let name: String
    let zone: Zone
    var isOn = false

    @ObservationIgnored var down: () -> Void
    @ObservationIgnored var up: () -> Void
    @ObservationIgnored var frame: CGRect = .zero
    /// How hard the last press was, 0...1. MIDI pads set it; the mouse leaves it at the pad's own value.
    @ObservationIgnored var velocity: Float = 1

    init(_ id: String, _ name: String, _ zone: Zone, down: @escaping () -> Void, up: @escaping () -> Void = {}) {
        self.id = id
        self.name = name
        self.zone = zone
        self.down = down
        self.up = up
        Registry.shared.add(self)
    }

    func press() {
        let inside = TakeModel.listening && AppModel.shared.takes.will(self, down: true)
        down()
        if TakeModel.listening { AppModel.shared.takes.did(inside) }
        VisualBus.shared.hit(frame: frame, hue: Float(zone.hue), strength: 1)
    }

    func release() {
        let inside = TakeModel.listening && AppModel.shared.takes.will(self, down: false)
        up()
        if TakeModel.listening { AppModel.shared.takes.did(inside) }
    }
}

/// Every control by id, so MIDI mappings, shortcuts and the saved session can find them.
final class Registry {
    static let shared = Registry()
    private(set) var params: [String: Param] = [:]
    private(set) var triggers: [String: Trigger] = [:]
    private(set) var paramOrder: [String] = []

    func add(_ p: Param) {
        if params[p.id] == nil { paramOrder.append(p.id) }
        params[p.id] = p
    }

    func add(_ t: Trigger) { triggers[t.id] = t }

    /// Forgets every control whose id starts with a prefix: those of an out or an instrument that was removed.
    func remove(prefix: String) {
        for id in params.keys where id.hasPrefix(prefix) { params[id] = nil }
        for id in triggers.keys where id.hasPrefix(prefix) { triggers[id] = nil }
        paramOrder.removeAll { $0.hasPrefix(prefix) }
    }

    /// A readable name for a control id, used in the mapping lists.
    func title(_ id: String) -> String {
        if let p = params[id] { return "\(Registry.zoneName(p.zone)) \(p.name)" }
        if let t = triggers[id] { return "\(Registry.zoneName(t.zone)) \(t.name)" }
        if let name = PadsModel.knobTitle(id) { return name }
        return id
    }

    static func zoneName(_ z: Zone) -> String {
        switch z {
        case .deckA: "Deck A"
        case .deckB: "Deck B"
        case .synth: "Synth"
        case .input: "Input"
        case .fx1: "FX 1"
        case .fx2: "FX 2"
        case .mixer: "Mixer"
        case .master: "Master"
        case .stage: "Stage"
        case .fx3: "FX 3"
        case .fx4: "FX 4"
        case .pads: "Pad"
        }
    }
}
