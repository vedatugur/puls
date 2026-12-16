import Foundation
import Accelerate

// Small DSP building blocks shared by the synth, the effects and the mixer.
// Everything here is value types with no allocation, safe to call from the audio thread.

@inline(__always) func clampf(_ x: Float, _ lo: Float, _ hi: Float) -> Float { x < lo ? lo : (x > hi ? hi : x) }
@inline(__always) func mixf(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }
@inline(__always) func dbToLin(_ db: Float) -> Float { powf(10, db * 0.05) }
@inline(__always) func linToDb(_ x: Float) -> Float { 20 * log10f(max(x, 1e-9)) }
@inline(__always) func fastTanh(_ x: Float) -> Float {
    // Padé approximant, accurate to ~1e-3 on [-4, 4] and clamped outside.
    if x > 4 { return 1 }
    if x < -4 { return -1 }
    let x2 = x * x
    return x * (135135 + x2 * (17325 + x2 * (378 + x2))) / (135135 + x2 * (62370 + x2 * (3150 + x2 * 28)))
}

/// Allocates a zeroed float buffer that lives for the life of the app or its owner.
func allocFloats(_ n: Int) -> UnsafeMutablePointer<Float> {
    let p = UnsafeMutablePointer<Float>.allocate(capacity: max(n, 1))
    p.initialize(repeating: 0, count: max(n, 1))
    return p
}

struct Biquad {
    var b0: Float = 1, b1: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0
    var z1: Float = 0, z2: Float = 0

    @inline(__always) mutating func process(_ x: Float) -> Float {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }

    mutating func reset() { z1 = 0; z2 = 0 }

    private mutating func set(_ b0: Float, _ b1: Float, _ b2: Float, _ a0: Float, _ a1: Float, _ a2: Float) {
        let inv = 1 / a0
        self.b0 = b0 * inv; self.b1 = b1 * inv; self.b2 = b2 * inv
        self.a1 = a1 * inv; self.a2 = a2 * inv
    }

    mutating func setLowpass(_ f: Float, q: Float, sr: Float) {
        let w = 2 * Float.pi * min(f, sr * 0.45) / sr, c = cosf(w), al = sinf(w) / (2 * q)
        set((1 - c) / 2, 1 - c, (1 - c) / 2, 1 + al, -2 * c, 1 - al)
    }

    mutating func setHighpass(_ f: Float, q: Float, sr: Float) {
        let w = 2 * Float.pi * min(f, sr * 0.45) / sr, c = cosf(w), al = sinf(w) / (2 * q)
        set((1 + c) / 2, -(1 + c), (1 + c) / 2, 1 + al, -2 * c, 1 - al)
    }

    mutating func setPeak(_ f: Float, q: Float, gainDB: Float, sr: Float) {
        let a = powf(10, gainDB / 40)
        let w = 2 * Float.pi * min(f, sr * 0.45) / sr, c = cosf(w), al = sinf(w) / (2 * q)
        set(1 + al * a, -2 * c, 1 - al * a, 1 + al / a, -2 * c, 1 - al / a)
    }

    mutating func setLowShelf(_ f: Float, gainDB: Float, sr: Float) {
        let a = powf(10, gainDB / 40)
        let w = 2 * Float.pi * min(f, sr * 0.45) / sr, c = cosf(w), s = sinf(w)
        let al = s / 2 * sqrtf(2), sq = 2 * sqrtf(a) * al
        set(a * ((a + 1) - (a - 1) * c + sq), 2 * a * ((a - 1) - (a + 1) * c), a * ((a + 1) - (a - 1) * c - sq),
            (a + 1) + (a - 1) * c + sq, -2 * ((a - 1) + (a + 1) * c), (a + 1) + (a - 1) * c - sq)
    }

    mutating func setHighShelf(_ f: Float, gainDB: Float, sr: Float) {
        let a = powf(10, gainDB / 40)
        let w = 2 * Float.pi * min(f, sr * 0.45) / sr, c = cosf(w), s = sinf(w)
        let al = s / 2 * sqrtf(2), sq = 2 * sqrtf(a) * al
        set(a * ((a + 1) + (a - 1) * c + sq), -2 * a * ((a - 1) + (a + 1) * c), a * ((a + 1) + (a - 1) * c - sq),
            (a + 1) - (a - 1) * c + sq, 2 * ((a - 1) - (a + 1) * c), (a + 1) - (a - 1) * c - sq)
    }
}

/// Zero-delay-feedback state variable filter (Simper). Stable under fast cutoff sweeps.
struct SVF {
    var ic1: Float = 0, ic2: Float = 0
    var a1: Float = 0, a2: Float = 0, a3: Float = 0, k: Float = 1

    mutating func set(_ f: Float, q: Float, sr: Float) {
        let g = tanf(Float.pi * clampf(f, 10, sr * 0.45) / sr)
        k = 1 / max(q, 0.05)
        a1 = 1 / (1 + g * (g + k))
        a2 = g * a1
        a3 = g * a2
    }

    @inline(__always) mutating func lowpass(_ v0: Float) -> Float {
        let v3 = v0 - ic2
        let v1 = a1 * ic1 + a2 * v3
        let v2 = ic2 + a2 * ic1 + a3 * v3
        ic1 = 2 * v1 - ic1
        ic2 = 2 * v2 - ic2
        return v2
    }

    @inline(__always) mutating func highpass(_ v0: Float) -> Float {
        let v3 = v0 - ic2
        let v1 = a1 * ic1 + a2 * v3
        let v2 = ic2 + a2 * ic1 + a3 * v3
        ic1 = 2 * v1 - ic1
        ic2 = 2 * v2 - ic2
        return v0 - k * v1 - v2
    }

    /// The band around the set frequency, at the level it came in with.
    @inline(__always) mutating func bandpass(_ v0: Float) -> Float {
        let v3 = v0 - ic2
        let v1 = a1 * ic1 + a2 * v3
        let v2 = ic2 + a2 * ic1 + a3 * v3
        ic1 = 2 * v1 - ic1
        ic2 = 2 * v2 - ic2
        return k * v1
    }

    mutating func reset() { ic1 = 0; ic2 = 0 }
}

/// One-pole smoother for control values read on the audio thread.
struct Smooth {
    var y: Float
    var coef: Float

    init(_ v: Float = 0, ms: Float = 12, sr: Float = 48000) {
        y = v
        coef = 1 - expf(-1 / (ms * 0.001 * sr))
    }

    @inline(__always) mutating func next(_ target: Float) -> Float {
        y += (target - y) * coef
        return y
    }
}

/// Multiplies a stereo block by a gain that ramps linearly from `from` to `to`.
@inline(__always) func rampGain(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int, from: Float, to: Float) {
    if from == to {
        if from == 1 { return }
        var g = from
        vDSP_vsmul(l, 1, &g, l, 1, vDSP_Length(n))
        vDSP_vsmul(r, 1, &g, r, 1, vDSP_Length(n))
        return
    }
    var start = from
    var step = (to - from) / Float(n)
    var s2 = start, st2 = step
    vDSP_vrampmul(l, 1, &start, &step, l, 1, vDSP_Length(n))
    vDSP_vrampmul(r, 1, &s2, &st2, r, 1, vDSP_Length(n))
}

@inline(__always) func blockPeak(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, _ n: Int) -> Float {
    var a: Float = 0, b: Float = 0
    vDSP_maxmgv(l, 1, &a, vDSP_Length(n))
    vDSP_maxmgv(r, 1, &b, vDSP_Length(n))
    return max(a, b)
}

/// Single-producer single-consumer ring of stereo frames. The writer and the reader
/// each own one index, so no lock is needed between two threads.
/// The last moments of sound on several channels at once: written by one thread, read by another.
final class ChannelRing {
    let channels: Int
    let mask: Int
    let data: UnsafeMutablePointer<Float>
    /// Total frames ever written. Read by the consumer to find the newest data.
    var written: Int = 0

    init(channels: Int, capacityPow2: Int) {
        self.channels = channels
        mask = capacityPow2 - 1
        data = allocFloats(channels * capacityPow2)
    }

    @inline(__always) func channel(_ c: Int) -> UnsafeMutablePointer<Float> { data + c * (mask + 1) }
}

final class StereoRing {
    let capacity: Int
    let mask: Int
    let l: UnsafeMutablePointer<Float>
    let r: UnsafeMutablePointer<Float>
    /// Total frames ever written. Read by the consumer to find the newest data.
    var written: Int = 0

    init(capacityPow2: Int) {
        capacity = capacityPow2
        mask = capacityPow2 - 1
        l = allocFloats(capacityPow2)
        r = allocFloats(capacityPow2)
    }

    @inline(__always) func write(_ a: Float, _ b: Float) {
        let i = written & mask
        l[i] = a
        r[i] = b
        written &+= 1
    }
}

/// xorshift noise, cheap enough for the audio thread.
struct Noise {
    var s: UInt32 = 0x1234_5678
    @inline(__always) mutating func next() -> Float {
        s ^= s << 13
        s ^= s >> 17
        s ^= s << 5
        return Float(Int32(bitPattern: s)) * (1.0 / 2_147_483_648.0)
    }
}
