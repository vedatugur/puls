import Foundation

/// What is plugged into the instrument input. It decides how the strip treats the signal.
enum InputKind: Int, CaseIterable, Codable {
    case guitar, vocal, line

    var title: String {
        switch self {
        case .guitar: "GUITAR / BASS"
        case .vocal: "VOCAL"
        case .line: "LINE"
        }
    }
}

/// The instrument input before it reaches its mixer channel: trim, gate, compressor, amp drive and tone.
final class InputStrip {
    var kind: InputKind = .guitar
    /// 0 = first input, 1 = second input, 2 = both as stereo. Line always uses both.
    var source = 0
    /// Which input of the sound card this strip listens to (0 is the first). The mixer hands the
    /// strip that channel and the one after it, so `source` stays 0.
    var channel = 0
    var trimDB: Float = 0
    var gateAmount: Float = 0.25
    var compAmount: Float = 0.3
    var drive: Float = 0
    var tone: Float = 0.5
    /// Off by default: a laptop microphone next to its own speakers howls.
    var monitor = false

    /// Peak of the trimmed input and current compressor gain reduction in dB, for the panel.
    private(set) var level: Float = 0
    private(set) var reduction: Float = 0

    /// The latest mono input, for the tuner.
    let tunerRing = StereoRing(capacityPow2: 8192)

    private var sr: Float
    private var hp = [Biquad(), Biquad()]
    private var preHp = [Biquad(), Biquad()]
    private var cabLp = [Biquad(), Biquad()]
    private var cabPeak = [Biquad(), Biquad()]
    private var lowShelf = [Biquad(), Biquad()]
    private var highShelf = [Biquad(), Biquad()]
    private var gateEnv: Float = 0
    private var gateGain: Float = 0
    private var gateOpen = false
    private var compEnv: Float = 0
    private var lastTone: Float = -1
    private var lastKind: InputKind?
    private var trim = Smooth(1, ms: 20)

    init(sr: Float) {
        self.sr = sr
        configure()
    }

    func setSampleRate(_ v: Float) { sr = v; lastTone = -1; lastKind = nil; configure() }

    private func configure() {
        for c in 0..<2 {
            hp[c].setHighpass(kind == .line ? 20 : 70, q: 0.7, sr: sr)
            preHp[c].setHighpass(140, q: 0.7, sr: sr)
            cabLp[c].setLowpass(5200, q: 0.8, sr: sr)
            cabPeak[c].setPeak(2300, q: 1.1, gainDB: 4, sr: sr)
            let t = (tone - 0.5) * 2
            lowShelf[c].setLowShelf(300, gainDB: -t * 7, sr: sr)
            highShelf[c].setHighShelf(3000, gainDB: t * 9, sr: sr)
        }
        lastTone = tone
        lastKind = kind
        trim = Smooth(trim.y, ms: 20, sr: sr)
    }

    func process(_ inL: UnsafePointer<Float>, _ inR: UnsafePointer<Float>,
                 _ outL: UnsafeMutablePointer<Float>, _ outR: UnsafeMutablePointer<Float>, _ n: Int, keep: Bool = false) {
        if tone != lastTone || kind != lastKind { configure() }
        let mono = kind != .line
        let src = source
        let targetTrim = dbToLin(trimDB)
        let gateOn = gateAmount > 0.02
        let openThr = dbToLin(-80 + gateAmount * 50)
        let closeThr = openThr * 0.5
        let envRel = 1 - expf(-1 / (0.05 * sr))
        let gAtk = 1 - expf(-1 / (0.001 * sr)), gRel = 1 - expf(-1 / (0.08 * sr))
        let compOn = compAmount > 0.02
        let thr = dbToLin(-6 - compAmount * 30)
        let makeup = dbToLin(compAmount * 11)
        let cAtk = 1 - expf(-1 / (0.005 * sr)), cRel = 1 - expf(-1 / (0.12 * sr))
        let driveOn = drive > 0.02
        let amp = kind == .guitar
        let pre: Float = amp ? 1 + drive * 60 : 1 + drive * 8
        let post: Float = amp ? 0.5 / (1 + drive * 1.5) : 1 / (1 + drive * 1.2)
        var peak: Float = 0
        var red: Float = 1

        for i in 0..<n {
            let g = trim.next(targetTrim)
            var a: Float, b: Float
            if mono {
                let x = src == 1 ? inR[i] : (src == 2 ? (inL[i] + inR[i]) * 0.5 : inL[i])
                a = x * g; b = a
            } else {
                a = inL[i] * g; b = inR[i] * g
            }
            a = hp[0].process(a); b = hp[1].process(b)
            let mag = max(abs(a), abs(b))
            if mag > peak { peak = mag }
            tunerRing.write((a + b) * 0.5, 0)

            if gateOn {
                gateEnv = mag > gateEnv ? mag : gateEnv + (mag - gateEnv) * envRel
                if gateEnv > openThr { gateOpen = true } else if gateEnv < closeThr { gateOpen = false }
                let target: Float = gateOpen ? 1 : 0
                gateGain += (target - gateGain) * (target > gateGain ? gAtk : gRel)
                a *= gateGain; b *= gateGain
            }
            if compOn {
                let m2 = max(abs(a), abs(b))
                compEnv += (m2 - compEnv) * (m2 > compEnv ? cAtk : cRel)
                var gr: Float = 1
                if compEnv > thr { gr = powf(compEnv / thr, -0.75) }
                if gr < red { red = gr }
                a *= gr * makeup; b *= gr * makeup
            }
            if driveOn {
                if amp {
                    a = preHp[0].process(a); b = preHp[1].process(b)
                    a = fastTanh(a * pre + 0.15) - 0.149; b = fastTanh(b * pre + 0.15) - 0.149
                    a = cabPeak[0].process(cabLp[0].process(a)) * post
                    b = cabPeak[1].process(cabLp[1].process(b)) * post
                } else {
                    a = fastTanh(a * pre) * post; b = fastTanh(b * pre) * post
                }
            }
            a = highShelf[0].process(lowShelf[0].process(a))
            b = highShelf[1].process(lowShelf[1].process(b))
            outL[i] = a; outR[i] = b
        }
        level = max(peak, level * 0.9)
        reduction = linToDb(red)
        // The loop recorder takes the sound even when it is not to be heard, and silences it itself.
        if !monitor, !keep {
            memset(outL, 0, n * 4); memset(outR, 0, n * 4)
        }
    }
}

/// Finds the pitch of a monophonic signal (YIN). Runs on the main thread from the tuner ring.
enum PitchDetector {
    static let noteNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

    struct Reading {
        var frequency: Float
        var note: String
        var cents: Float
    }

    static func detect(ring: StereoRing, sr: Float) -> Reading? {
        let n = 4096
        let half = n / 2
        var x = [Float](repeating: 0, count: n)
        let start = ring.written - n
        guard start >= 0 else { return nil }
        var energy: Float = 0
        for i in 0..<n { x[i] = ring.l[(start + i) & ring.mask]; energy += x[i] * x[i] }
        guard energy / Float(n) > 1e-5 else { return nil }
        let minLag = Int(sr / 1200), maxLag = min(half - 1, Int(sr / 28))
        var d = [Float](repeating: 0, count: maxLag + 1)
        for lag in 1...maxLag {
            var s: Float = 0
            var i = 0
            while i < half { let df = x[i] - x[i + lag]; s += df * df; i += 2 }
            d[lag] = s
        }
        var running: Float = 0
        var best = -1
        var cmnd = [Float](repeating: 1, count: maxLag + 1)
        for lag in 1...maxLag {
            running += d[lag]
            cmnd[lag] = running > 0 ? d[lag] * Float(lag) / running : 1
        }
        var lag = minLag
        while lag < maxLag {
            if cmnd[lag] < 0.15 {
                while lag + 1 < maxLag && cmnd[lag + 1] < cmnd[lag] { lag += 1 }
                best = lag
                break
            }
            lag += 1
        }
        guard best > 1, best < maxLag else { return nil }
        let a = cmnd[best - 1], b = cmnd[best], c = cmnd[best + 1]
        let denom = a - 2 * b + c
        let shift = abs(denom) > 1e-9 ? 0.5 * (a - c) / denom : 0
        let freq = sr / (Float(best) + shift)
        let midi = 69 + 12 * log2f(freq / 440)
        let nearest = midi.rounded()
        let idx = ((Int(nearest) % 12) + 12) % 12
        return Reading(frequency: freq, note: noteNames[idx], cents: (midi - nearest) * 100)
    }
}
