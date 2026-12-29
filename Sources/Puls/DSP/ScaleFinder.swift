import Foundation

/// Listens to a sound and says which note it rests on and which scale it moves in. It is given mono samples as they
/// come; what it has heard so far can be asked at any time. Not for the sound thread.
final class ScaleFinder {
    struct Guess: Equatable {
        /// 0 is C.
        var root: Int
        /// Which of the scales it was given.
        var scale: Int
        /// 0…1, how well it fits against the others.
        var sure: Double
    }

    private struct Note { var t: Double; var pitch: Double; var weight: Double; var low: Bool }
    private let dec: Int, rate: Double
    private static let n = 8192, hop = 2048
    private let fft = FFT(n: ScaleFinder.n)
    private var wait: [Float] = [], left: Float = 0, count = 0
    private var mag = [Float](repeating: 0, count: ScaleFinder.n / 2)
    private var notes: [Note] = [], loudest: Float = 0, time = 0.0
    /// Seconds in which something with a pitch was heard, and since when there has been nothing.
    private(set) var heard = 0.0
    private(set) var quiet = 0.0

    init(sampleRate: Double) {
        dec = max(1, Int((sampleRate / 11025).rounded()))
        rate = sampleRate / Double(dec)
    }

    func add(_ samples: UnsafeBufferPointer<Float>) {
        for s in samples {
            left += s; count += 1
            if count == dec { wait.append(left / Float(dec)); left = 0; count = 0 }
        }
        while wait.count >= ScaleFinder.n {
            frame()
            wait.removeFirst(ScaleFinder.hop)
        }
    }

    private func frame() {
        let n = ScaleFinder.n, step = Double(ScaleFinder.hop) / rate
        wait.withUnsafeBufferPointer { ip in mag.withUnsafeMutableBufferPointer { op in fft.magnitudes(ip.baseAddress!, op.baseAddress!) } }
        time += step
        let lowBin = Int(60 * Double(n) / rate), highBin = min(n / 2 - 12, Int(2000 * Double(n) / rate))
        var top: Float = 0
        for k in lowBin..<highBin { top = max(top, mag[k]) }
        loudest = max(loudest * 0.998, top)
        guard top > loudest * 0.04, top > 1e-4 else { quiet += step; return }
        var peaks: [(f: Double, m: Double)] = []
        for k in max(lowBin, 12)..<highBin where mag[k] > top * 0.06 && mag[k] >= mag[k - 1] && mag[k] > mag[k + 1] {
            // A note stands well over what is round it; a drum does not.
            var round: Float = 0
            for d in 5...11 { round += mag[k - d] + mag[k + d] }
            guard mag[k] > 5 * round / 14 else { continue }
            let a = Double(mag[k - 1]), b = Double(mag[k]), c = Double(mag[k + 1]), bend = a - 2 * b + c
            peaks.append(((Double(k) + (bend < 0 ? 0.5 * (a - c) / bend : 0)) * rate / Double(n), b))
        }
        guard !peaks.isEmpty else { quiet += step; return }
        quiet = 0; heard += step
        var first = true
        for p in peaks {
            var w = sqrt(p.m / Double(top))
            // The overtones of a lower note are part of that note.
            for h in 2...7 where peaks.contains(where: { abs($0.f * Double(h) / p.f - 1) < 0.012 && $0.m > p.m * 0.25 }) { w *= 0.03; break }
            notes.append(Note(t: time, pitch: 69 + 12 * log2(p.f / 440), weight: w, low: first && p.f < 400))
            first = false
        }
        if notes.count > 20_000 { notes.removeFirst(notes.count - 20_000) }
    }

    /// The best first, each with a root or a scale of its own. Nothing until enough was heard.
    func guesses(_ scales: [[Int]], usual: [Double] = [], limit: Int = 3) -> [Guess] {
        guard heard > 1.5, let last = notes.last?.t else { return [] }
        // An instrument tuned a little high or low is taken as it is tuned.
        var x = 0.0, y = 0.0
        for e in notes { x += cos(2 * .pi * e.pitch) * e.weight; y += sin(2 * .pi * e.pitch) * e.weight }
        let off = atan2(y, x) / (2 * .pi)
        var all = [Double](repeating: 0, count: 12), low = all, end = all
        for e in notes {
            let c = ((Int((e.pitch - off).rounded()) % 12) + 12) % 12
            all[c] += e.weight
            if e.low { low[c] += e.weight }
            if e.t > last - 1.3 { end[c] += e.weight }
        }
        func share(_ v: [Double]) -> [Double] { let s = v.reduce(0, +); return s > 0 ? v.map { $0 / s } : v }
        all = share(all); low = share(low); end = share(end)
        // How much each note was used, with a long one not drowning the others.
        let used = share(all.map { sqrt(max(0, $0 - 0.02)) })
        guard used.contains(where: { $0 > 0 }) else { return [] }
        var list: [(guess: Guess, score: Double)] = []
        for (s, steps) in scales.enumerated() where steps.count < 12 {
            for root in 0..<12 {
                let inside = Set(steps.map { ($0 + root) % 12 })
                var score = 0.0
                for c in 0..<12 { score += inside.contains(c) ? used[c] : -2.2 * used[c] }
                score -= 0.09 * Double(inside.filter { all[$0] < 0.015 }.count)
                // Where it rests: the note it ends on, the one under everything, the one it stays on, and its fifth.
                score += 0.55 * end[root] + 0.5 * low[root] + 1.0 * all[root] + 0.35 * all[(root + 7) % 12]
                // Two that fit alike: the one more music is in.
                score += s < usual.count ? usual[s] : 0
                list.append((Guess(root: root, scale: s, sure: 0), score))
            }
        }
        list.sort { $0.score > $1.score }
        // The part of all that was heard: a set of notes that leaves much out is not sure of itself.
        let top = list.prefix(limit), sum = top.reduce(0) { $0 + exp($1.score * 9) }
        return top.map { var g = $0.guess; g.sure = exp($0.score * 9) / sum; return g }
    }

    /// The plain chords that lie in a scale, on its own notes from the root up.
    static func chords(root: Int, steps: [Int], names: [String]) -> [String] {
        let inside = Set(steps)
        return steps.compactMap { s in
            guard inside.contains((s + 7) % 12) else { return nil }
            let name = names[(root + s) % 12]
            return inside.contains((s + 4) % 12) ? name : (inside.contains((s + 3) % 12) ? name + "m" : nil)
        }
    }
}
