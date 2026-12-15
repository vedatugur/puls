import Foundation
import QuartzCore
import Observation
import simd

/// What the stage knows about the performance right now. Controls report here when they
/// change; the renderer adds what it hears in the audio; scenes read the result.
final class VisualBus {
    static let shared = VisualBus()

    struct Features {
        var bass: Float = 0, mid: Float = 0, high: Float = 0, level: Float = 0
        var kick: Float = 0, beat: Float = 0, bar: Float = 0, bpm: Float = 120
        var chA: Float = 0, chB: Float = 0, chSynth: Float = 0, chInput: Float = 0
        var notes: Float = 0
        var beatCount: Float = 0
    }

    var features = Features()
    var windowSize = CGSize(width: 1, height: 1)
    var keyboardFrame = CGRect.zero
    var keyboardLow = 36
    var keyboardCount = 37

    private struct Spot {
        var x: Float, y: Float, heat: Float, hue: Float, value: Float
        var lastRipple: Double
    }

    private struct Ripple {
        var x: Float = 0, y: Float = 0
        var t0: Double = -100
        var hue: Float = 0, strength: Float = 0, kind: Float = 0
    }

    private struct NoteLight {
        var note = -1
        var x: Float = 0, vel: Float = 0
        var t0: Double = -100
        var off: Double = -1
    }

    private var spots: [String: Spot] = [:]
    private var ripples = [Ripple](repeating: Ripple(), count: 16)
    private var rippleIndex = 0
    private var notes = [NoteLight](repeating: NoteLight(), count: 16)
    private var noteIndex = 0
    private var lastFrame = CACurrentMediaTime()

    private func place(_ frame: CGRect) -> (Float, Float)? {
        guard windowSize.width > 1, frame.width > 0 else { return nil }
        return (Float(frame.midX / windowSize.width), Float(frame.midY / windowSize.height))
    }

    private func addRipple(_ x: Float, _ y: Float, _ hue: Float, _ strength: Float, _ kind: Float) {
        ripples[rippleIndex] = Ripple(x: x, y: y, t0: CACurrentMediaTime(), hue: hue, strength: strength, kind: kind)
        rippleIndex = (rippleIndex + 1) % ripples.count
    }

    /// A knob or fader moved.
    func touch(id: String, frame: CGRect, hue: Float, delta: Float, value: Float) {
        guard let (x, y) = place(frame) else { return }
        let now = CACurrentMediaTime()
        var s = spots[id] ?? Spot(x: x, y: y, heat: 0, hue: hue, value: value, lastRipple: 0)
        s.x = x; s.y = y; s.value = value; s.hue = hue
        s.heat = min(1, s.heat + 0.1 + delta * 4)
        if now - s.lastRipple > 0.16 {
            s.lastRipple = now
            addRipple(x, y, hue, min(1, 0.3 + delta * 6), 0)
        }
        spots[id] = s
    }

    /// A button was pressed.
    func hit(frame: CGRect, hue: Float, strength: Float) {
        guard let (x, y) = place(frame) else { return }
        addRipple(x, y, hue, strength, 1)
    }

    /// Where a note sits across the screen: over its key when the keyboard is visible.
    private func noteX(_ note: Int) -> Float {
        if keyboardFrame.width > 0, windowSize.width > 1 {
            let f = (Float(note - keyboardLow) + 0.5) / Float(keyboardCount)
            let x = Float(keyboardFrame.minX) + min(1, max(0, f)) * Float(keyboardFrame.width)
            return x / Float(windowSize.width)
        }
        return min(1, max(0, Float(note - 24) / 72))
    }

    func noteOn(_ note: Int, velocity: Float) {
        notes[noteIndex] = NoteLight(note: note, x: noteX(note), vel: velocity, t0: CACurrentMediaTime(), off: -1)
        noteIndex = (noteIndex + 1) % notes.count
    }

    func noteOff(_ note: Int) {
        let now = CACurrentMediaTime()
        for i in notes.indices where notes[i].note == note && notes[i].off < 0 { notes[i].off = now }
    }

    func heldNotes() -> [Int] { notes.filter { $0.note >= 0 && $0.off < 0 }.map(\.note) }

    /// Writes the current lights into the uniform arrays: 12 spots, 16 + 16 ripples, 16 notes.
    func fill(spots outSpots: UnsafeMutablePointer<SIMD4<Float>>, ripA: UnsafeMutablePointer<SIMD4<Float>>,
              ripB: UnsafeMutablePointer<SIMD4<Float>>, notes outNotes: UnsafeMutablePointer<SIMD4<Float>>) {
        let now = CACurrentMediaTime()
        let dt = Float(min(0.1, now - lastFrame))
        lastFrame = now
        let decay = expf(-dt / 0.7)
        for key in spots.keys {
            spots[key]!.heat *= decay
            if spots[key]!.heat < 0.004 { spots[key] = nil }
        }
        let hot = spots.values.sorted { $0.heat > $1.heat }
        for i in 0..<12 {
            outSpots[i] = i < hot.count ? SIMD4(hot[i].x, hot[i].y, hot[i].heat, hot[i].hue) : SIMD4(0, 0, 0, 0)
        }
        for i in 0..<16 {
            let r = ripples[i]
            let age = Float(now - r.t0)
            ripA[i] = SIMD4(r.x, r.y, age < 4 ? age : -1, r.hue)
            ripB[i] = SIMD4(r.strength, r.kind, 0, 0)
        }
        var activity: Float = 0
        for i in 0..<16 {
            let n = notes[i]
            let age = Float(now - n.t0)
            let rel: Float = n.off < 0 ? -1 : Float(now - n.off)
            let alive = n.note >= 0 && age < 30 && (rel < 0 || rel < 3)
            outNotes[i] = alive ? SIMD4(n.x, n.vel, age, rel) : SIMD4(0, 0, -1, -1)
            if alive { activity += rel < 0 ? 1 : max(0, 1 - rel) }
        }
        features.notes = min(1, activity / 4)
    }
}

/// One modulation of a stage macro: a signal and how much of it to add.
struct ModSlot: Codable, Equatable {
    var source = ""
    var amount: Float = 0
}

/// A stage macro: a knob plus up to two signals that move it. Scenes read the result.
@Observable
final class Macro: Identifiable {
    let id: Int
    let name: String
    let hint: String
    let knob: Param
    var mods: [ModSlot]

    init(id: Int, name: String, hint: String, def: Float, mods: [ModSlot]) {
        self.id = id
        self.name = name
        self.hint = hint
        self.mods = mods + [ModSlot](repeating: ModSlot(), count: max(0, 2 - mods.count))
        knob = Param("stage.\(name.lowercased())", name, .stage, def) { _ in }
    }
}

/// Stage settings the user changes: which scene, how the screen is used, and the macro routing.
@Observable
final class StageModel {
    static let sceneNames = ["NEON", "AKIŞ", "GEO"]
    static let sceneHints = ["Lazer ve neon ışık", "Akışkan mürekkep", "Tek renk geometri"]

    /// Signals a macro can follow, besides any knob or fader.
    static let signals: [(id: String, name: String)] = [
        ("bass", "Bas"), ("mid", "Orta"), ("high", "Tiz"), ("level", "Ses seviyesi"), ("kick", "Kick"),
        ("beat", "Vuruş"), ("bar", "Ölçü"), ("chA", "Deck A sesi"), ("chB", "Deck B sesi"),
        ("chSynth", "Synth sesi"), ("chInput", "Giriş sesi"), ("notes", "Çalınan notalar"),
    ]

    var scene = 0
    /// Bars between automatic scene changes; 0 = never.
    var autoBars = 0
    var uiVisible = true
    /// Whether the visuals are drawn behind the controls. Off, the controls sit on plain black;
    /// the stage window and the full-screen stage (GİZLE) still show them.
    var backdrop: Bool = UserDefaults.standard.object(forKey: "puls.backdrop") as? Bool ?? true {
        didSet { UserDefaults.standard.set(backdrop, forKey: "puls.backdrop") }
    }
    var stageWindowOpen = false
    let macros: [Macro]
    let dim: Param
    let bright: Param

    init() {
        macros = [
            Macro(id: 0, name: "HUE", hint: "Renk kayması", def: 0, mods: [ModSlot(source: "mixer.xfader", amount: 0.3)]),
            Macro(id: 1, name: "WARP", hint: "Bükülme", def: 0.3, mods: [ModSlot(source: "bass", amount: 0.5)]),
            Macro(id: 2, name: "ZOOM", hint: "Yakınlık", def: 0.5, mods: [ModSlot(source: "kick", amount: 0.3)]),
            Macro(id: 3, name: "DENSITY", hint: "Yoğunluk", def: 0.5, mods: [ModSlot(source: "high", amount: 0.3)]),
            Macro(id: 4, name: "GLOW", hint: "Parlama", def: 0.5, mods: [ModSlot(source: "level", amount: 0.3)]),
            Macro(id: 5, name: "SPEED", hint: "Hız", def: 0.5, mods: []),
            Macro(id: 6, name: "TRAILS", hint: "İz bırakma", def: 0.6, mods: []),
            Macro(id: 7, name: "STROBE", hint: "Vuruşta çakma", def: 0, mods: []),
        ]
        dim = Param("stage.dim", "ARKA PLAN", .stage, 0.5) { _ in }
        bright = Param("stage.bright", "PARLAKLIK", .stage, 0.6) { _ in }
    }

    static func signalName(_ id: String) -> String {
        if id.isEmpty { return "—" }
        if let s = signals.first(where: { $0.id == id }) { return s.name }
        return Registry.shared.title(id)
    }

    private func signal(_ id: String, _ f: VisualBus.Features) -> Float {
        switch id {
        case "": return 0
        case "bass": return f.bass
        case "mid": return f.mid
        case "high": return f.high
        case "level": return f.level
        case "kick": return f.kick
        case "beat": return 1 - f.beat
        case "bar": return 1 - f.bar
        case "chA": return f.chA
        case "chB": return f.chB
        case "chSynth": return f.chSynth
        case "chInput": return f.chInput
        case "notes": return f.notes
        default: return Registry.shared.params[id]?.value ?? 0
        }
    }

    /// The eight macro values for this frame.
    func macroValues() -> [Float] {
        let f = VisualBus.shared.features
        return macros.map { m in
            var v = m.knob.value
            for slot in m.mods where !slot.source.isEmpty { v += signal(slot.source, f) * slot.amount }
            return min(1, max(0, v))
        }
    }
}
