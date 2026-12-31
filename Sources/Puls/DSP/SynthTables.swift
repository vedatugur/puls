import Accelerate
import Foundation

/// The waves the synth's oscillators read. Each is kept nineteen times over, with fewer and fewer harmonics, half an
/// octave apart: a note reads the one whose harmonics all fit under half the sample rate, so high notes stay clean
/// where a drawn saw or square folds back into tones that are not in the note.
final class WaveBank {
    static let shared = WaveBank()
    static let size = 2048, frames = 16, levels = 19
    static let names = ["MORPH", "SYNC", "VOICE", "BELL", "ORGAN", "GLASS", "PULSE", "GROWL"]
    /// A knob position kept as a number of a list. The divisor is fixed, so a list can grow and old sounds keep their place.
    static func index(_ v: Float, _ count: Int) -> Int { min(count - 1, max(0, Int((v * 32).rounded()))) }
    static func value(_ i: Int) -> Float { Float(i) / 32 }

    private static let stride = size + 1
    /// saw and triangle
    let plain: UnsafeMutablePointer<Float>
    /// table, frame, level
    let tables: UnsafeMutablePointer<Float>

    /// The most harmonics level `m` holds.
    private static func harmonics(_ m: Int) -> Int { max(1, Int(512 / powf(2, Float(m) / 2))) }
    /// The level for a note of `dt` cycles a sample.
    @inline(__always) static func level(_ dt: Float) -> Int { min(levels - 1, max(0, Int((2 * log2f(max(1e-6, 1024 * dt))).rounded(.up)))) }

    @inline(__always) func saw(_ level: Int) -> UnsafeMutablePointer<Float> { plain + level * WaveBank.stride }
    @inline(__always) func triangle(_ level: Int) -> UnsafeMutablePointer<Float> { plain + (WaveBank.levels + level) * WaveBank.stride }
    @inline(__always) func frame(_ table: Int, _ frame: Int, _ level: Int) -> UnsafeMutablePointer<Float> {
        tables + ((table * WaveBank.frames + frame) * WaveBank.levels + level) * WaveBank.stride
    }
    @inline(__always) static func read(_ w: UnsafeMutablePointer<Float>, _ t: Float) -> Float {
        let x = t * Float(size), i = min(size - 1, max(0, Int(x))), f = x - Float(i)
        return w[i] + (w[i + 1] - w[i]) * f
    }

    /// One cycle of a table at a position, for the screen.
    func look(_ table: Int, _ position: Float, _ t: Float) -> Float {
        let at = min(1, max(0, position)) * Float(WaveBank.frames - 1), k = min(WaveBank.frames - 2, Int(at)), f = at - Float(k)
        return WaveBank.read(frame(table, k, 2), t) * (1 - f) + WaveBank.read(frame(table, k + 1, 2), t) * f
    }

    private init() {
        let size = WaveBank.size, half = 512
        plain = allocFloats(2 * WaveBank.levels * WaveBank.stride)
        tables = allocFloats(WaveBank.names.count * WaveBank.frames * WaveBank.levels * WaveBank.stride)
        let back = vDSP_DFT_zop_CreateSetup(nil, vDSP_Length(size), .INVERSE)!, forth = vDSP_DFT_zop_CreateSetup(back, vDSP_Length(size), .FORWARD)!
        defer { vDSP_DFT_DestroySetup(back); vDSP_DFT_DestroySetup(forth) }
        var re = [Float](repeating: 0, count: size), im = re, outR = re, outI = re

        /// Harmonic n is c[n]·cos(2πnt) + s[n]·sin(2πnt). Writes every level of it.
        func write(_ c: [Float], _ s: [Float], to: (Int) -> UnsafeMutablePointer<Float>, even: Bool) {
            var gain: Float = 1
            for m in 0..<WaveBank.levels {
                for i in 0..<size { re[i] = 0; im[i] = 0 }
                // The real part of Σ (c − js)·e^(j2πnt).
                for n in 1...min(half, WaveBank.harmonics(m)) { re[n] = c[n]; im[n] = -s[n] }
                vDSP_DFT_Execute(back, re, im, &outR, &outI)
                let to = to(m)
                if m == 0, even {
                    // Every frame as loud as a saw, unless its peak would stand too high.
                    var power: Float = 0, peak: Float = 0
                    for v in outR { power += v * v; peak = max(peak, abs(v)) }
                    gain = min(0.56 / max(1e-6, sqrtf(power / Float(size))), 1.5 / max(1e-6, peak))
                }
                for i in 0..<size { to[i] = outR[i] * gain }
                to[size] = to[0]
            }
        }
        /// The harmonics of a drawn cycle.
        func harmonics(_ f: (Float) -> Float) -> ([Float], [Float]) {
            for i in 0..<size { re[i] = f(Float(i) / Float(size)); im[i] = 0 }
            vDSP_DFT_Execute(forth, re, im, &outR, &outI)
            let k = 2 / Float(size)
            return ((0...half).map { outR[$0] * k }, (0...half).map { -outI[$0] * k })
        }
        let none = [Float](repeating: 0, count: half + 1)
        func made(_ f: (Int) -> Float) -> [Float] { [0] + (1...half).map(f) }
        let saw = made { -2 / (.pi * Float($0)) }
        write(none, saw, to: { self.saw($0) }, even: false)
        write(made { $0 % 2 == 1 ? 8 / (.pi * .pi * Float($0 * $0)) : 0 }, none, to: { self.triangle($0) }, even: false)

        let sine = made { $0 == 1 ? 1 : 0 }
        let tri = made { $0 % 2 == 1 ? ($0 % 4 == 1 ? 0.81 : -0.81) / Float($0 * $0) : 0 }
        let rise = made { 0.64 / Float($0) }, square = made { $0 % 2 == 1 ? 1.27 / Float($0) : 0 }
        let narrow = made { 1.27 * sinf(.pi * Float($0) * 0.12) / Float($0) }
        let shapes = [sine, tri, rise, square, narrow]
        // The five vowels as the first three rings of a mouth, in harmonics of a low note.
        let mouths: [[Float]] = [[7, 11, 24], [4.4, 18, 25], [2.6, 21, 28], [4.2, 7.6, 24], [2.9, 6, 22]]
        let bars = [1, 2, 3, 4, 6, 8, 10, 12, 16]
        for k in 0..<WaveBank.frames {
            let x = Float(k) / Float(WaveBank.frames - 1)
            func put(_ table: Int, _ w: ([Float], [Float])) { write(w.0, w.1, to: { self.frame(table, k, $0) }, even: true) }
            let place = x * 4, part = min(3, Int(place)), mix = place - Float(part)
            put(0, (none, made { shapes[part][$0] * (1 - mix) + shapes[part + 1][$0] * mix }))
            // A saw started over by the note while it runs up to six times as fast.
            put(1, harmonics { t in let y = t * (1 + 5 * x); return 2 * (y - y.rounded(.down)) - 1 })
            let mouth = (0..<3).map { mouths[part][$0] + (mouths[part + 1][$0] - mouths[part][$0]) * mix }
            put(2, (none, made { n in
                let rings = zip(mouth, [1, 0.7, 0.35] as [Float]).reduce(Float(0)) { $0 + $1.1 / (1 + powf((Float(n) - $1.0) / 1.1, 2)) }
                return (rings + 0.03) / powf(Float(n), 0.35) * (n % 4 < 2 ? 1 : -1)
            }))
            put(3, harmonics { t in sinf(2 * .pi * t + 3.2 * x * sinf(2 * .pi * 7 * t) + 1.2 * x * sinf(2 * .pi * 3 * t)) })
            put(4, (none, made { n in
                guard let i = bars.firstIndex(of: n) else { return 0 }
                return i == 0 ? 1 : min(1, max(0, x * 9 - Float(i) + 1)) * 0.8
            }))
            let middle = powf(28, x)
            put(5, (none, made { n in (n == 1 ? 0.5 : 0) + expf(-powf(log2f(Float(n) / middle) * 2.2, 2)) * (n % 2 == 1 ? 1 : 0.35) }))
            let wide = 0.5 - 0.46 * x
            put(6, (made { 1.27 * sinf(.pi * Float($0) * wide) / Float($0) }, none))
            // A sine folded back on itself, further and further, off its middle.
            put(7, harmonics { t in sinf(.pi / 2 * (1 + 6 * x) * sinf(2 * .pi * t) + 0.9 * x) })
        }
    }
}

/// What may move what in a synth, on top of the fixed ways (filter envelope and LFO to the cutoff, LFO to the pitch).
enum SynthMod {
    static let slots = 6
    static let sources = ["OFF", "LFO 1", "LFO 2", "F ENV", "A ENV", "VELO", "KEY", "WHEEL", "RANDOM"]
    static let targets = ["PITCH", "OSC 2", "POS 1", "POS 2", "FM", "PW", "MIX", "NOISE", "CUTOFF", "RESO", "DRIVE", "LEVEL", "PAN"]
    static let shapes = ["SINE", "TRI", "SAW", "SQR", "S&H"]

    struct Slot { var source = 0, target = 8; var amount: Float = 0 }

    /// An LFO at a place in its cycle, −1...1. `turn` counts the cycles: S&H holds a new level in each.
    static func lfo(_ shape: Int, _ t: Float, turn: Int) -> Float {
        switch shape {
        case 1: return t < 0.25 ? 4 * t : t < 0.75 ? 2 - 4 * t : 4 * t - 4
        case 2: return 1 - 2 * t
        case 3: return t < 0.5 ? 1 : -1
        case 4:
            var h = UInt32(truncatingIfNeeded: turn) &* 2_654_435_761
            h ^= h >> 15; h = h &* 2_246_822_519; h ^= h >> 13
            return Float(h & 0xFFFF) / 32767.5 - 1
        default: return sinf(2 * .pi * t)
        }
    }
}

/// The two slow, opposite delays of an old string machine: one voice becomes many, wide.
struct SynthChorus {
    private static let size = 4096
    private let l = allocFloats(SynthChorus.size), r = allocFloats(SynthChorus.size)
    private var w = 0, phase: Float = 0, on = false

    mutating func run(_ outL: UnsafeMutablePointer<Float>, _ outR: UnsafeMutablePointer<Float>, _ n: Int, amount: Float, sr: Float) {
        guard amount > 0.001 else { on = false; return }
        if !on { on = true; memset(l, 0, SynthChorus.size * 4); memset(r, 0, SynthChorus.size * 4) }
        let mask = SynthChorus.size - 1, step = 0.55 / sr, middle = 0.0035 * sr, deep = 0.0017 * sr
        let wet = 0.75 * min(1, amount * 1.4), level = 1 / sqrtf(1 + wet * wet)
        func tap(_ d: UnsafeMutablePointer<Float>, _ back: Float) -> Float {
            let i = Int(back), f = back - Float(i)
            return d[(w - i) & mask] * (1 - f) + d[(w - i - 1) & mask] * f
        }
        for i in 0..<n {
            l[w] = outL[i]; r[w] = outR[i]
            phase += step; if phase >= 1 { phase -= 1 }
            let s = SynthMod.lfo(1, phase, turn: 0) * deep * (0.4 + 0.6 * amount)
            let a = tap(l, middle + s), b = tap(r, middle - s), c = tap(r, middle * 1.31 + s), d = tap(l, middle * 1.31 - s)
            outL[i] = (outL[i] + (a * 0.7 + c * 0.5) * wet) * level
            outR[i] = (outR[i] + (b * 0.7 + d * 0.5) * wet) * level
            w = (w + 1) & mask
        }
    }
    func free() { l.deallocate(); r.deallocate() }
}
