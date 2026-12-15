import Foundation
import AVFoundation
import Accelerate

/// A whole track decoded into memory as stereo floats at the engine's sample rate.
final class TrackBuffer {
    let l: UnsafeMutablePointer<Float>
    let r: UnsafeMutablePointer<Float>
    let frames: Int
    let sampleRate: Double

    init(frames: Int, sampleRate: Double) {
        self.frames = frames
        self.sampleRate = sampleRate
        // Padding on both sides lets the readers interpolate past the ends without bounds checks.
        l = allocFloats(frames + 16)
        r = allocFloats(frames + 16)
    }

    deinit { l.deallocate(); r.deallocate(); onsets?.deallocate() }

    var duration: Double { Double(frames) / sampleRate }

    /// Where the track's sharp attacks start (kicks, snares, hats), in frames, in rising order.
    /// Key lock reads these so that it never moves an attack off its place.
    private(set) var onsets: UnsafeMutablePointer<Int32>?
    private(set) var onsetCount = 0

    /// Finds the attacks, once: a millisecond of sound several times louder than the loudest
    /// millisecond of the 30 before it, either as it is or in its top end alone (a hat over a held
    /// bass). Measuring against the loudest, not the average, keeps a low bass note from counting
    /// as an attack on every swing of its wave.
    func findOnsets() {
        guard onsets == nil, frames > 0 else { return }
        let w = max(16, Int(sampleRate * 0.001))
        let n = frames / w
        var plain = [Float](repeating: 0, count: n), sharp = plain
        var diff = [Float](repeating: 0, count: w)
        for i in 0..<n {
            var s: Float = 0
            vDSP_svesq(l + i * w, 1, &s, vDSP_Length(w)); plain[i] = s
            vDSP_vsub(l + i * w, 1, l + i * w + 1, 1, &diff, 1, vDSP_Length(w))
            vDSP_svesq(diff, 1, &s, vDSP_Length(w)); sharp[i] = s
        }
        let floorPlain = (plain.max() ?? 0) * 0.004, floorSharp = (sharp.max() ?? 0) * 0.004
        var found: [Int32] = []
        var last = -1000
        let back = 30
        if n > back + 2 {
            for i in (back + 2)..<n where i - last >= back {
                guard plain[i] > floorPlain || sharp[i] > floorSharp else { continue }
                var beforePlain: Float = 0, beforeSharp: Float = 0
                for k in (i - back - 1)...(i - 2) { beforePlain = max(beforePlain, plain[k]); beforeSharp = max(beforeSharp, sharp[k]) }
                if (plain[i] > floorPlain && plain[i] > 3 * beforePlain) || (sharp[i] > floorSharp && sharp[i] > 3 * beforeSharp) {
                    found.append(Int32(i * w)); last = i
                }
            }
        }
        let store = UnsafeMutablePointer<Int32>.allocate(capacity: max(1, found.count))
        for (i, f) in found.enumerated() { store[i] = f }
        onsetCount = found.count
        onsets = store
    }

    /// The first attack at or after a frame, or `Int.max` when there is none. Audio thread.
    @inline(__always) func onset(atOrAfter frame: Int) -> Int {
        guard let onsets, onsetCount > 0 else { return Int.max }
        var lo = 0, hi = onsetCount
        while lo < hi {
            let mid = (lo + hi) / 2
            if Int(onsets[mid]) < frame { lo = mid + 1 } else { hi = mid }
        }
        return lo < onsetCount ? Int(onsets[lo]) : Int.max
    }

    /// The last attack before a frame, or `Int.min` when there is none. Audio thread.
    @inline(__always) func onset(before frame: Int) -> Int {
        guard let onsets, onsetCount > 0 else { return Int.min }
        var lo = 0, hi = onsetCount
        while lo < hi {
            let mid = (lo + hi) / 2
            if Int(onsets[mid]) < frame { lo = mid + 1 } else { hi = mid }
        }
        return lo > 0 ? Int(onsets[lo - 1]) : Int.min
    }
}

/// What analysis finds in a track: tempo, where the beats are, the key and the waveform to draw.
struct TrackAnalysis {
    var bpm: Double = 0
    /// Position of a downbeat, in frames.
    var gridOffset: Double = 0
    var key: String = ""
    var keyName: String = ""
    /// Frames covered by one waveform bin.
    var binFrames: Int = 128
    var low: [Float] = []
    var mid: [Float] = []
    var high: [Float] = []
    var overview: [Float] = []
    /// What each band is multiplied by before the three are compared: one over its average level in
    /// this track. A slice is then coloured by how it differs from the track's usual sound, so a kick,
    /// a hat and a bass note stand apart even in a track that is mostly bass.
    var balance: (low: Float, mid: Float, high: Float) = (1, 1, 1)
    /// The three bands along the whole track, one value per point of the overview, each already
    /// measured against its own usual level (about 1 where the band is as strong as usual).
    var overviewLow: [Float] = []
    var overviewMid: [Float] = []
    var overviewHigh: [Float] = []
}

final class FFT {
    let n: Int
    private let log2n: vDSP_Length
    private let setup: FFTSetup
    private var window: [Float]
    private var work: [Float]
    private var real: [Float]
    private var imag: [Float]

    init(n: Int) {
        self.n = n
        log2n = vDSP_Length(log2(Double(n)).rounded())
        setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
        window = [Float](repeating: 0, count: n)
        vDSP_hann_window(&window, vDSP_Length(n), Int32(vDSP_HANN_NORM))
        work = [Float](repeating: 0, count: n)
        real = [Float](repeating: 0, count: n / 2)
        imag = [Float](repeating: 0, count: n / 2)
    }

    deinit { vDSP_destroy_fftsetup(setup) }

    /// Writes n/2 magnitudes of the windowed input into `out`.
    func magnitudes(_ input: UnsafePointer<Float>, _ out: UnsafeMutablePointer<Float>) {
        vDSP_vmul(input, 1, window, 1, &work, 1, vDSP_Length(n))
        real.withUnsafeMutableBufferPointer { rp in
            imag.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                work.withUnsafeBufferPointer { wp in
                    wp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: n / 2) {
                        vDSP_ctoz($0, 2, &split, 1, vDSP_Length(n / 2))
                    }
                }
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvabs(&split, 1, out, 1, vDSP_Length(n / 2))
            }
        }
        var scale = 2 / Float(n)
        vDSP_vsmul(out, 1, &scale, out, 1, vDSP_Length(n / 2))
    }
}

enum TrackLoader {
    enum LoadError: LocalizedError {
        case unreadable(String)
        var errorDescription: String? {
            switch self { case .unreadable(let why): "Could not open the file: \(why)" }
        }
    }

    static let extensions: Set<String> = ["mp3", "wav", "aif", "aiff", "m4a", "aac", "flac", "caf", "alac", "mp4"]

    /// Decodes a file and converts it to the engine's sample rate.
    static func load(url: URL, sampleRate: Double) throws -> TrackBuffer {
        let file = try AVAudioFile(forReading: url)
        let inFmt = file.processingFormat
        let length = AVAudioFrameCount(max(0, file.length))
        guard length > 0, let inBuf = AVAudioPCMBuffer(pcmFormat: inFmt, frameCapacity: length + 4096) else {
            throw LoadError.unreadable("empty or an unsupported format")
        }
        try file.read(into: inBuf)
        guard inBuf.frameLength > 0 else { throw LoadError.unreadable("no audio data") }

        var source = inBuf
        if abs(inFmt.sampleRate - sampleRate) > 0.5 {
            guard let outFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate,
                                             channels: inFmt.channelCount, interleaved: false),
                  let conv = AVAudioConverter(from: inFmt, to: outFmt) else {
                throw LoadError.unreadable("the sample rate could not be converted")
            }
            conv.sampleRateConverterQuality = AVAudioQuality.high.rawValue
            let cap = AVAudioFrameCount(Double(inBuf.frameLength) * sampleRate / inFmt.sampleRate) + 8192
            guard let outBuf = AVAudioPCMBuffer(pcmFormat: outFmt, frameCapacity: cap) else {
                throw LoadError.unreadable("not enough memory")
            }
            var fed = false
            var err: NSError?
            let status = conv.convert(to: outBuf, error: &err) { _, outStatus in
                if fed { outStatus.pointee = .endOfStream; return nil }
                fed = true
                outStatus.pointee = .haveData
                return inBuf
            }
            if status == .error { throw LoadError.unreadable(err?.localizedDescription ?? "conversion error") }
            source = outBuf
        }

        guard let data = source.floatChannelData else { throw LoadError.unreadable("no channel data") }
        let frames = Int(source.frameLength)
        let track = TrackBuffer(frames: frames, sampleRate: sampleRate)
        let chans = Int(source.format.channelCount)
        memcpy(track.l, data[0], frames * 4)
        memcpy(track.r, data[chans > 1 ? 1 : 0], frames * 4)
        return track
    }

    // MARK: Analysis

    static func analyze(_ t: TrackBuffer) -> TrackAnalysis {
        var a = TrackAnalysis()
        waveform(t, &a)
        tempo(t, &a)
        key(t, &a)
        return a
    }

    private static func waveform(_ t: TrackBuffer, _ a: inout TrackAnalysis) {
        let sr = Float(t.sampleRate)
        let bin = max(32, Int((t.sampleRate / 375).rounded()))
        let count = t.frames / bin
        a.binFrames = bin
        var low = [Float](repeating: 0, count: count)
        var mid = [Float](repeating: 0, count: count)
        var high = [Float](repeating: 0, count: count)
        var lp = Biquad(), mhp = Biquad(), mlp = Biquad(), hhp = Biquad()
        lp.setLowpass(200, q: 0.7, sr: sr)
        mhp.setHighpass(200, q: 0.7, sr: sr)
        mlp.setLowpass(2500, q: 0.7, sr: sr)
        hhp.setHighpass(2500, q: 0.7, sr: sr)
        var top: Float = 1e-6
        for b in 0..<count {
            var pl: Float = 0, pm: Float = 0, ph: Float = 0
            let base = b * bin
            for i in 0..<bin {
                let x = (t.l[base + i] + t.r[base + i]) * 0.5
                let lo = abs(lp.process(x)), mi = abs(mlp.process(mhp.process(x))), hi = abs(hhp.process(x))
                if lo > pl { pl = lo }
                if mi > pm { pm = mi }
                if hi > ph { ph = hi }
            }
            low[b] = pl; mid[b] = pm; high[b] = ph
            top = max(top, pl, pm, ph)
        }
        let inv = 1 / top
        for b in 0..<count { low[b] *= inv; mid[b] *= inv; high[b] *= inv }
        a.low = low; a.mid = mid; a.high = high
        // The usual level of each band, over the parts of the track where something sounds.
        var sums: (Float, Float, Float) = (0, 0, 0), sounding: Float = 0
        for b in 0..<count where max(low[b], mid[b], high[b]) > 0.03 {
            sums.0 += low[b]; sums.1 += mid[b]; sums.2 += high[b]; sounding += 1
        }
        if sounding > 0 {
            a.balance = (min(40, sounding / max(1e-4, sums.0)), min(40, sounding / max(1e-4, sums.1)), min(40, sounding / max(1e-4, sums.2)))
        }
        let balance = a.balance

        let points = 1200
        var ov = [Float](repeating: 0, count: points)
        var ovLow = [Float](repeating: 0, count: points), ovMid = ovLow, ovHigh = ovLow
        if count > 0 {
            for p in 0..<points {
                let s = p * count / points, e = max(s + 1, (p + 1) * count / points)
                var m: Float = 0, l: Float = 0, mi: Float = 0, hi: Float = 0
                var n: Float = 0
                for b in s..<min(e, count) {
                    m = max(m, low[b], mid[b] * 0.9, high[b] * 0.8)
                    // The average over the stretch, not its loudest moment: a hat in every bar must not
                    // paint the whole track as treble.
                    l += low[b]; mi += mid[b]; hi += high[b]; n += 1
                }
                ov[p] = m
                if n > 0 { ovLow[p] = l / n * balance.low; ovMid[p] = mi / n * balance.mid; ovHigh[p] = hi / n * balance.high }
            }
        }
        a.overview = ov
        a.overviewLow = ovLow; a.overviewMid = ovMid; a.overviewHigh = ovHigh
    }

    /// Samples between the start of an analysis frame and the onset that frame reports.
    static let onsetLead = 665.0

    private static func tempo(_ t: TrackBuffer, _ a: inout TrackAnalysis) {
        let n = 1024, hop = 512
        let frameCount = (t.frames - n) / hop
        guard frameCount > 200 else { return }
        let fps = t.sampleRate / Double(hop)
        let fft = FFT(n: n)
        var mono = [Float](repeating: 0, count: n)
        var mag = [Float](repeating: 0, count: n / 2)
        var prev = [Float](repeating: 0, count: n / 2)
        var flux = [Float](repeating: 0, count: frameCount)
        var lowFlux = [Float](repeating: 0, count: frameCount)
        var bass = [Float](repeating: 0, count: frameCount)
        for f in 0..<frameCount {
            let base = f * hop
            for i in 0..<n { mono[i] = (t.l[base + i] + t.r[base + i]) * 0.5 }
            mono.withUnsafeBufferPointer { ip in mag.withUnsafeMutableBufferPointer { op in fft.magnitudes(ip.baseAddress!, op.baseAddress!) } }
            var s: Float = 0, lowS: Float = 0
            for k in 1..<(n / 2) {
                let v = log1pf(mag[k] * 200)
                let d = v - prev[k]
                if d > 0 {
                    s += d
                    if k <= 6 { lowS += d }
                }
                prev[k] = v
            }
            flux[f] = s
            lowFlux[f] = lowS
            bass[f] = mag[1] + mag[2] + mag[3] + mag[4]
        }

        /// Removes the slow-moving level so only onsets remain.
        func onsets(_ x: [Float]) -> [Float] {
            var env = [Float](repeating: 0, count: frameCount)
            let half = 18
            var running: Float = 0
            var winCount = 0
            for f in 0..<min(half, frameCount) { running += x[f]; winCount += 1 }
            for f in 0..<frameCount {
                if f + half < frameCount { running += x[f + half]; winCount += 1 }
                if f - half - 1 >= 0 { running -= x[f - half - 1]; winCount -= 1 }
                env[f] = max(0, x[f] - running / Float(max(1, winCount)))
            }
            return env
        }
        let env = onsets(flux)
        let lowEnv = onsets(lowFlux)
        let bins = 32

        /// Folds an onset envelope onto one beat. A right tempo piles the onsets into one bin.
        func fold(_ x: [Float], _ bpm: Double, from: Int = 0, to: Int = -1) -> (score: Float, peak: Int, contrast: Float) {
            let end = to < 0 ? frameCount : to
            var hist = [Float](repeating: 0, count: bins)
            let beatsPerFrame = bpm / 60 / fps
            var ph = (Double(from) * beatsPerFrame).truncatingRemainder(dividingBy: 1)
            for f in from..<end {
                hist[Int(ph * Double(bins)) % bins] += x[f]
                ph += beatsPerFrame
                if ph >= 1 { ph -= 1 }
            }
            var best: Float = -1
            var arg = 0
            var total: Float = 0
            for b in 0..<bins {
                let v = hist[b] + 0.5 * (hist[(b + 1) % bins] + hist[(b + bins - 1) % bins])
                total += hist[b]
                if v > best { best = v; arg = b }
            }
            return (best, arg, total > 0 ? best / (total * 2 / Float(bins)) : 0)
        }

        // Scan every tempo a DJ would count the track at, over a stretch short enough that a
        // slightly wrong tempo still lines its beats up, then refine on the whole track.
        let span = min(frameCount, Int(150 * fps))
        let from = (frameCount - span) / 2, to = from + span
        var bpm = 120.0
        var top: Float = -1
        var c = 78.0
        while c < 156 {
            let s = fold(env, c, from: from, to: to).score
            if s > top { top = s; bpm = c }
            c += 0.05
        }
        var center = bpm
        top = -1
        c = center - 0.05
        while c <= center + 0.05 {
            let s = fold(env, c, from: from, to: to).score
            if s > top { top = s; bpm = c }
            c += 0.005
        }
        center = bpm
        top = -1
        c = center - 0.03
        while c <= center + 0.03 {
            let s = fold(env, c).score
            if s > top { top = s; bpm = c }
            c += 0.001
        }
        // Most produced music sits on a whole tempo; prefer it when it scores as well.
        let whole = bpm.rounded()
        if abs(whole - bpm) < 0.08, fold(env, whole).score >= top * 0.97 { bpm = whole }
        bpm = (bpm * 100).rounded() / 100

        // The beat sits where the low end hits (the kick), when the track has one.
        let lowFold = fold(lowEnv, bpm)
        let useLow = lowFold.contrast > 2.5
        let source = useLow ? lowEnv : env
        let peakBin = useLow ? lowFold.peak : fold(env, bpm).peak
        let peakCenter = (Double(peakBin) + 0.5) / Double(bins)
        let beatsPerFrame = bpm / 60 / fps
        var sumW = 0.0, sumD = 0.0
        for f in 0..<frameCount {
            var d = (Double(f) * beatsPerFrame).truncatingRemainder(dividingBy: 1) - peakCenter
            if d > 0.5 { d -= 1 } else if d < -0.5 { d += 1 }
            if abs(d) < 0.07 {
                let w = Double(source[f])
                sumW += w; sumD += w * d
            }
        }
        var phase = peakCenter + (sumW > 0 ? sumD / sumW : 0)
        if phase < 0 { phase += 1 }

        let period = t.sampleRate * 60 / bpm
        var offset = (phase * period + onsetLead).truncatingRemainder(dividingBy: period)
        if offset < 0 { offset += period }
        // A beat that lands a hair before the start of the file is the first beat.
        if period - offset < t.sampleRate * 0.004 { offset = 0 }
        // Pick the beat of the bar that carries the most bass as the downbeat.
        var sums = [Float](repeating: 0, count: 4)
        var k = 0
        var pos = offset
        while pos < Double(t.frames) {
            let f = Int((pos - onsetLead) / Double(hop))
            if f >= 0 && f < frameCount { sums[k % 4] += bass[f] }
            pos += period; k += 1
        }
        var down = 0
        for i in 1..<4 where sums[i] > sums[down] * 1.15 { down = i }
        a.bpm = bpm
        a.gridOffset = offset + Double(down) * period
    }

    private static let camelotMajor = [8, 3, 10, 5, 12, 7, 2, 9, 4, 11, 6, 1]
    private static let camelotMinor = [5, 12, 7, 2, 9, 4, 11, 6, 1, 8, 3, 10]

    private static func key(_ t: TrackBuffer, _ a: inout TrackAnalysis) {
        let dec = max(1, Int((t.sampleRate / 11025).rounded()))
        let rate = t.sampleRate / Double(dec)
        let n = 4096
        let total = t.frames / dec
        guard total > n * 4 else { return }
        let fft = FFT(n: n)
        var buf = [Float](repeating: 0, count: n)
        var mag = [Float](repeating: 0, count: n / 2)
        var chroma = [Double](repeating: 0, count: 12)
        var binClass = [Int](repeating: -1, count: n / 2)
        for k in 1..<(n / 2) {
            let f = Double(k) * rate / Double(n)
            if f >= 55 && f <= 1760 {
                let pitch = 69 + 12 * log2(f / 440)
                binClass[k] = ((Int(pitch.rounded()) % 12) + 12) % 12
            }
        }
        var start = 0
        let inv = 1 / Float(dec * 2)
        while start + n <= total {
            for i in 0..<n {
                var s: Float = 0
                let base = (start + i) * dec
                for d in 0..<dec { s += t.l[base + d] + t.r[base + d] }
                buf[i] = s * inv
            }
            buf.withUnsafeBufferPointer { ip in mag.withUnsafeMutableBufferPointer { op in fft.magnitudes(ip.baseAddress!, op.baseAddress!) } }
            for k in 1..<(n / 2) where binClass[k] >= 0 { chroma[binClass[k]] += Double(mag[k]) }
            start += n
        }
        let major = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88]
        let minor = [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17]
        func corr(_ profile: [Double], _ rot: Int) -> Double {
            let mp = profile.reduce(0, +) / 12, mc = chroma.reduce(0, +) / 12
            var num = 0.0, dp = 0.0, dc = 0.0
            for i in 0..<12 {
                let x = profile[i] - mp, y = chroma[(i + rot) % 12] - mc
                num += x * y; dp += x * x; dc += y * y
            }
            return dp > 0 && dc > 0 ? num / sqrt(dp * dc) : 0
        }
        var best = -2.0, tonic = 0, isMinor = false
        for rot in 0..<12 {
            let ma = corr(major, rot), mi = corr(minor, rot)
            if ma > best { best = ma; tonic = rot; isMinor = false }
            if mi > best { best = mi; tonic = rot; isMinor = true }
        }
        a.key = isMinor ? "\(camelotMinor[tonic])A" : "\(camelotMajor[tonic])B"
        a.keyName = PitchDetector.noteNames[tonic] + (isMinor ? "m" : "")
    }
}

/// Builds a short loop in code so the decks can be tried, and tested, without any music files.
enum DemoTrack {
    static func make(variant: Int, sampleRate: Double) -> (track: TrackBuffer, bpm: Double, title: String) {
        let bpm: Double = variant == 0 ? 124 : 126
        let root: Double = variant == 0 ? 55.0 : 43.65
        let beats = 128
        let beatLen = sampleRate * 60 / bpm
        let frames = Int(Double(beats) * beatLen)
        let t = TrackBuffer(frames: frames, sampleRate: sampleRate)
        var noise = Noise()
        noise.s = variant == 0 ? 0x9E37_79B9 : 0x7F4A_7C15
        let sr = Float(sampleRate)

        func add(_ start: Double, _ length: Double, _ body: (_ i: Int, _ time: Float) -> (Float, Float)) {
            let s = Int(start), n = min(Int(length * sampleRate), frames - s)
            guard s >= 0, n > 0 else { return }
            for i in 0..<n {
                let (a, b) = body(i, Float(i) / sr)
                t.l[s + i] += a; t.r[s + i] += b
            }
        }

        let chord: [Double] = variant == 0 ? [1, 1.189, 1.498] : [1, 1.26, 1.498]
        let bassPattern: [Double] = variant == 0 ? [1, 1, 1.498, 1, 1.189, 1, 1.498, 2] : [1, 2, 1, 1.498, 1, 2, 1.335, 1]
        for beat in 0..<beats {
            let bar = beat / 4
            let pos = Double(beat) * beatLen
            // Kick on every beat.
            var kph: Float = 0
            add(pos, 0.32) { _, time in
                let f = 46 + 120 * expf(-time * 38)
                kph += f / sr
                let v = sinf(2 * .pi * kph) * expf(-time * 8) * 0.9 + (time < 0.003 ? 0.3 : 0)
                return (v, v)
            }
            // Hats on the off-beat, with quieter sixteenths later in the phrase.
            var hp: Float = 0
            for sub in 0..<4 where sub == 2 || (bar % 8 >= 4 && sub % 2 == 1) {
                let gain: Float = sub == 2 ? 0.22 : 0.09
                add(pos + Double(sub) * beatLen / 4, 0.05) { _, time in
                    let x = noise.next()
                    let y = x - hp; hp = x
                    let v = y * expf(-time * 70) * gain
                    return (v * 0.8, v)
                }
            }
            // Clap on two and four.
            if beat % 4 == 1 || beat % 4 == 3 {
                var bp = SVF(); bp.set(1500, q: 1.2, sr: sr)
                add(pos, 0.16) { _, time in
                    let v = bp.highpass(noise.next()) * expf(-time * 28) * 0.2
                    return (v, v * 0.9)
                }
            }
            // Bass on the off sixteenths.
            if bar >= 4 {
                for sub in [1, 2, 3] {
                    let f = Float(root * bassPattern[(beat * 4 + sub) % bassPattern.count])
                    var ph: Float = 0, lp: Float = 0
                    add(pos + Double(sub) * beatLen / 4, beatLen / 4 / sampleRate * 0.9) { _, time in
                        ph += f / sr; if ph >= 1 { ph -= 1 }
                        let cut = 0.04 + 0.25 * expf(-time * 18)
                        lp += ((2 * ph - 1) - lp) * cut
                        let v = lp * 0.45 * min(1, time * 400)
                        return (v, v)
                    }
                }
            }
            // A chord stab once a bar in the second half of each phrase.
            if bar % 8 >= 2 && beat % 4 == 2 {
                var phs = [Float](repeating: 0, count: 3)
                var lp: Float = 0
                add(pos + beatLen / 2, 0.6) { _, time in
                    var s: Float = 0
                    for c in 0..<3 {
                        phs[c] += Float(root * 4 * chord[c]) / sr
                        if phs[c] >= 1 { phs[c] -= 1 }
                        s += 2 * phs[c] - 1
                    }
                    lp += (s - lp) * (0.05 + 0.3 * expf(-time * 6))
                    let v = lp * 0.09 * expf(-time * 4)
                    return (v, v * 0.7)
                }
            }
        }
        return (t, bpm, variant == 0 ? "Demo A — 124 BPM" : "Demo B — 126 BPM")
    }
}
