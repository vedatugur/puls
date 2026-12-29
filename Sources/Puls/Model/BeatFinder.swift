import Foundation

/// Finds the tempo, the first beat and the loop in a rhythm somebody played freely, without a click.
/// Nothing but arithmetic on the times of the strikes, so it can be tried on any rhythm.
enum BeatFinder {
    struct Hit { var t: Double; var pad: Int; var vel: Float }
    struct Found {
        var bpm: Double
        /// 1, 2 or 4 bars.
        var bars: Int
        /// pad → step → how hard.
        var cells: [Int: [Int: Float]]
        /// How far the played strikes lay from the steps they were put on, in seconds.
        var loose: Double
    }
    static let slowest = 65.0, fastest = 185.0

    /// The strikes on a sixteenth grid of about `bpm`, counted from the first. The grid follows a hand that
    /// drifts; the tempo is the straight line through what was played.
    private static func grid(_ hits: [Hit], _ bpm: Double) -> (steps: [Int], bpm: Double, loose: Double) {
        var step = 15 / bpm, steps: [Int] = []
        for _ in 0..<2 {
            // The first strikes together say where the grid lies: one early strike must not shift it all.
            let head = hits.prefix(8)
            var x = 0.0, y = 0.0
            for h in head { let a = 2 * Double.pi * (h.t - hits[0].t) / step; x += cos(a); y += sin(a) }
            var origin = hits[0].t + atan2(y, x) / (2 * .pi) * step
            steps = []
            for h in hits {
                let place = (h.t - origin) / step, k = place.rounded()
                origin += 0.2 * (place - k) * step
                steps.append(Int(k))
            }
            let n = Double(hits.count), mk = Double(steps.reduce(0, +)) / n, mt = hits.reduce(0) { $0 + $1.t } / n
            var top = 0.0, low = 0.0
            for (h, k) in zip(hits, steps) { top += (Double(k) - mk) * (h.t - mt); low += (Double(k) - mk) * (Double(k) - mk) }
            guard low > 0, top > 0 else { break }
            // It may lean a little toward what was played, never go off to another tempo.
            step = min(max(top / low, 15 / bpm * 0.96), 15 / bpm * 1.04)
        }
        let n = Double(hits.count)
        let at = zip(hits, steps).reduce(0) { $0 + $1.0.t - Double($1.1) * step } / n
        let loose = sqrt(zip(hits, steps).reduce(0) { let e = $1.0.t - at - Double($1.1) * step; return $0 + e * e } / n)
        let first = steps.first ?? 0
        return (steps.map { $0 - first }, 15 / step, loose)
    }

    private static func isKick(_ pad: Int) -> Bool { pad <= 1 }
    private static func isSnare(_ pad: Int) -> Bool { pad >= 4 && pad <= 6 }

    /// Where in the bar the first strike lies, and how much the rhythm looks like one heard that way.
    private static func downbeat(_ hits: [Hit], _ steps: [Int]) -> (shift: Int, score: Double) {
        var best = (shift: 0, score: -Double.infinity)
        for shift in 0..<16 {
            var score = shift == 0 ? 1.2 : (shift % 4 == 0 ? 0.5 : (shift % 2 == 0 ? 0.2 : 0))
            var on = 0.0
            for (h, k) in zip(hits, steps) {
                let at = ((k + shift) % 16 + 16) % 16
                on += at % 4 == 0 ? 1 : (at % 2 == 0 ? 0.6 : 0.1)
                if isKick(h.pad) { on += at == 0 ? 0.9 : (at == 8 ? 0.35 : (at % 4 == 0 ? 0.1 : 0)) }
                if isSnare(h.pad) { on += at == 4 || at == 12 ? 0.9 : (at == 8 ? 0.2 : (at == 0 ? -0.5 : 0)) }
            }
            score += 2.2 * on / Double(hits.count)
            if score > best.score { best = (shift, score) }
        }
        return best
    }

    /// The part of the strikes that come back on the same pad after so many steps.
    private static func returns(_ hits: [Hit], _ steps: [Int], after n: Int) -> Double? {
        let all = Set(zip(hits, steps).map { $0.0.pad * 100_000 + $0.1 }), last = steps.max() ?? 0
        var asked = 0.0, found = 0.0
        for (h, k) in zip(hits, steps) where k + n <= last { asked += 1; if all.contains(h.pad * 100_000 + k + n) { found += 1 } }
        return asked >= 3 ? found / asked : nil
    }

    /// `near`: hear it at about this tempo only. `shift`: move everything so many steps later in the bar.
    static func find(_ played: [Hit], near: Double? = nil, shift moved: Int = 0) -> Found? {
        // One pad twice within a few hundredths of a second is one strike that bounced.
        var hits: [Hit] = [], last: [Int: Double] = [:]
        for h in played.sorted(by: { $0.t < $1.t }) {
            if let before = last[h.pad], h.t - before < 0.045 { continue }
            last[h.pad] = h.t
            hits.append(h)
        }
        guard hits.count >= 4, let end = hits.last?.t, end - hits[0].t > 0.8 else { return nil }
        // How well every pair of near strikes fits whole steps of a tempo.
        var gaps: [Double] = []
        for i in hits.indices { for j in (i + 1)..<max(i + 1, hits.count) where hits[j].t - hits[i].t < 2.5 && hits[j].t - hits[i].t > 0.045 { gaps.append(hits[j].t - hits[i].t) } }
        guard !gaps.isEmpty else { return nil }
        func fit(_ bpm: Double) -> Double { let w = 2 * Double.pi * bpm / 15; return gaps.reduce(0) { $0 + cos($1 * w) } / Double(gaps.count) }
        let low = near.map { $0 * 0.96 } ?? slowest, high = near.map { $0 * 1.04 } ?? fastest
        let tempos = Array(stride(from: low, through: high, by: 0.25)), fits = tempos.map(fit)
        var best: (score: Double, bpm: Double, steps: [Int], shift: Int, loose: Double)?
        for i in tempos.indices where (i == 0 || fits[i] >= fits[i - 1]) && (i == tempos.count - 1 || fits[i] >= fits[i + 1]) {
            let g = grid(hits, tempos[i]), down = downbeat(hits, g.steps)
            var score = 2.5 * fits[i] + down.score
            // A rhythm that comes back after one bar, or two, is a loop of that length.
            let bar = returns(hits, g.steps, after: 16), two = returns(hits, g.steps, after: 32)
            score += 1.6 * max(bar ?? 0, 0.8 * (two ?? 0))
            // A hand is some 20 ms loose; far more than that is the wrong grid.
            score -= g.loose * 12
            // Most music is near the middle.
            let away = log2(g.bpm / 112) / 0.5
            score -= 0.55 * away * away
            if best == nil || score > best!.score { best = (score, g.bpm, g.steps, down.shift, g.loose) }
        }
        guard let best else { return nil }
        let shift = best.shift + moved
        let from = Int((Double(shift) / 16).rounded(.down)) * 16      // the bar the first strike is in begins the loop
        let steps = best.steps.map { $0 + shift - from }
        let final = steps.max() ?? 0, first = steps.first ?? 0
        // The shortest loop that what was played agrees with.
        var bars = 1
        if final >= 16 {
            func agrees(_ n: Int) -> Bool { (returns(hits, steps, after: n * 16) ?? 1) >= 0.72 }
            // One strike past the end closes the loop; it does not open another bar.
            let whole = Double(final) / 16
            bars = agrees(1) ? 1 : (whole <= 2.1 || agrees(2) ? 2 : 4)
        }
        let length = bars * 16
        var cells: [Int: [Int: (count: Double, vel: Float)]] = [:]
        for (h, k) in zip(hits, steps) {
            let was = cells[h.pad]?[k % length] ?? (0, 0)
            cells[h.pad, default: [:]][k % length] = (was.count + 1, was.vel + h.vel)
        }
        var kept: [Int: [Int: Float]] = [:]
        for (pad, row) in cells {
            for (step, sum) in row {
                // Played in at least half of the rounds that came to it: a slip is left out.
                var rounds = 0.0, at = step
                while at <= final { if at >= first { rounds += 1 }; at += length }
                if sum.count >= rounds * 0.5 { kept[pad, default: [:]][step] = sum.vel / Float(sum.count) }
            }
        }
        return Found(bpm: best.bpm, bars: bars, cells: kept, loose: best.loose)
    }
}
