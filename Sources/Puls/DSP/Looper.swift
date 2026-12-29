import Foundation

/// A loop recorder for one input (a guitar, a voice): it waits for the next bar line, records a
/// chosen number of bars of what the input sounds like after its strip, and plays that back round
/// and round on the transport's grid. More can be laid on top (overdub).
///
/// There is one loop for each of the four patterns: the loop that plays is the one of the pattern
/// that is sounding, so a verse and a chorus can each have their own.
///
/// Where the loop is read is worked out from the transport, not counted in samples: when the tempo
/// changes the loop speeds up or slows down with it and stays on the bar.
final class Looper {
    static let slots = 4

    enum Phase: Int { case idle, armed, recording, overdub }

    private var lock = os_unfair_lock()
    private var l = [UnsafeMutablePointer<Float>?](repeating: nil, count: Looper.slots)
    private var r = [UnsafeMutablePointer<Float>?](repeating: nil, count: Looper.slots)
    private var frames = [Int](repeating: 0, count: Looper.slots)
    private var beats = [Double](repeating: 0, count: Looper.slots)
    private var ready = [Bool](repeating: false, count: Looper.slots)
    private var playing = [Bool](repeating: true, count: Looper.slots)
    private var phase = Phase.idle
    private var slot = 0
    private var armBeat = 0.0, endBeat = 0.0
    private var lastIndex = -1
    private var finished = -1
    private var peak: Float = 0

    /// Set by the mixer before each block: whether the sequencer runs, and the pattern that sounds.
    var run = false
    var pattern = 0
    /// The sequencer runs but is still counting in: a recording that waits goes on waiting.
    var counting = false
    /// Whether the input itself is heard (MONITOR). It is recorded either way.
    var heard = true
    /// How many samples late the input arrives, against what the player hears: it is written that much earlier.
    var lag = 0
    /// True while there is anything to do: a loop to play or a recording under way. Read by the
    /// audio thread without the lock, to skip an input that has nothing.
    private(set) var busy = false

    deinit { for i in 0..<Looper.slots { l[i]?.deallocate(); r[i]?.deallocate() } }

    private func refresh() { busy = phase != .idle || ready.contains(true) }

    // MARK: From the main thread

    /// Gets ready to record `bars` bars into a pattern's loop, from the next bar line on.
    /// What that loop held is replaced.
    /// `at` names the bar line itself, for a start that is counted in.
    func arm(slot s: Int, bars: Int, transport: Double, beatsPerSample: Double, at: Double? = nil) {
        guard s >= 0, s < Looper.slots, beatsPerSample > 0 else { return }
        let length = Double(max(1, min(8, bars)) * 4)
        let count = max(64, Int((length / beatsPerSample).rounded()))
        let nl = UnsafeMutablePointer<Float>.allocate(capacity: count), nr = UnsafeMutablePointer<Float>.allocate(capacity: count)
        nl.initialize(repeating: 0, count: count); nr.initialize(repeating: 0, count: count)
        os_unfair_lock_lock(&lock)
        let ol = l[s], or = r[s]
        l[s] = nl; r[s] = nr; frames[s] = count; beats[s] = length; ready[s] = false
        slot = s
        armBeat = (transport / 4).rounded(.down) * 4 + 4
        if armBeat - transport > 3.98 { armBeat -= 4 }             // standing on the line: start now
        if let at { armBeat = at }
        endBeat = armBeat + length
        lastIndex = -1
        phase = .armed
        refresh()
        os_unfair_lock_unlock(&lock)
        ol?.deallocate(); or?.deallocate()
    }

    /// Starts or ends laying more on top of the loop of the pattern that sounds.
    func setOverdub(_ on: Bool) {
        os_unfair_lock_lock(&lock)
        if on, phase == .idle, ready[pattern] { phase = .overdub; slot = pattern; lastIndex = -1 }
        else if !on, phase == .overdub { phase = .idle; finished = slot }
        refresh()
        os_unfair_lock_unlock(&lock)
    }

    /// Calls off a recording that is waiting or under way; a loop being recorded is thrown away.
    func cancel() {
        os_unfair_lock_lock(&lock)
        if phase == .armed || phase == .recording { ready[slot] = false; beats[slot] = 0 }
        phase = .idle
        refresh()
        os_unfair_lock_unlock(&lock)
    }

    func clear(slot s: Int) {
        guard s >= 0, s < Looper.slots else { return }
        os_unfair_lock_lock(&lock)
        if phase != .idle, slot == s { phase = .idle }
        let ol = l[s], or = r[s]
        l[s] = nil; r[s] = nil; frames[s] = 0; beats[s] = 0; ready[s] = false
        refresh()
        os_unfair_lock_unlock(&lock)
        ol?.deallocate(); or?.deallocate()
    }

    func setPlaying(_ on: Bool, slot s: Int) {
        guard s >= 0, s < Looper.slots else { return }
        os_unfair_lock_lock(&lock); playing[s] = on; os_unfair_lock_unlock(&lock)
    }

    /// Puts a saved loop back.
    func load(slot s: Int, left: [Float], right: [Float], bars: Int, playing on: Bool) {
        guard s >= 0, s < Looper.slots, left.count >= 64, left.count == right.count else { return }
        let count = left.count
        let nl = UnsafeMutablePointer<Float>.allocate(capacity: count), nr = UnsafeMutablePointer<Float>.allocate(capacity: count)
        left.withUnsafeBufferPointer { nl.initialize(from: $0.baseAddress!, count: count) }
        right.withUnsafeBufferPointer { nr.initialize(from: $0.baseAddress!, count: count) }
        os_unfair_lock_lock(&lock)
        let ol = l[s], or = r[s]
        l[s] = nl; r[s] = nr; frames[s] = count; beats[s] = Double(max(1, min(8, bars)) * 4); ready[s] = true; playing[s] = on
        refresh()
        os_unfair_lock_unlock(&lock)
        ol?.deallocate(); or?.deallocate()
    }

    /// A copy of a pattern's loop, to save it. Nil when there is none.
    func copy(slot s: Int) -> (left: [Float], right: [Float], bars: Int)? {
        guard s >= 0, s < Looper.slots else { return nil }
        os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }
        guard ready[s], let pl = l[s], let pr = r[s] else { return nil }
        return (Array(UnsafeBufferPointer(start: pl, count: frames[s])), Array(UnsafeBufferPointer(start: pr, count: frames[s])), Int(beats[s] / 4))
    }

    struct Status: Equatable {
        var phase = Phase.idle
        /// The pattern being recorded or overdubbed.
        var slot = 0
        var has = [Bool](repeating: false, count: Looper.slots)
        var bars = [Int](repeating: 0, count: Looper.slots)
        var playing = [Bool](repeating: true, count: Looper.slots)
        /// Beats until the recording starts (armed) or ends (recording).
        var beatsLeft = 0.0
        var level: Float = 0
    }

    func status(transport: Double) -> Status {
        os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }
        var s = Status()
        s.phase = phase; s.slot = slot; s.has = ready; s.playing = playing
        s.bars = beats.map { Int($0 / 4) }
        s.beatsLeft = phase == .armed ? max(0, armBeat - transport) : (phase == .recording ? max(0, endBeat - transport) : 0)
        s.level = peak
        return s
    }

    /// The pattern whose loop was just finished or added to, once: the caller saves it.
    func takeFinished() -> Int? {
        os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }
        guard finished >= 0 else { return nil }
        let f = finished; finished = -1
        return f
    }

    // MARK: On the audio thread

    @inline(__always) private func place(_ t: Double, _ s: Int) -> Double {
        let length = beats[s]
        let within = t - (t / length).rounded(.down) * length
        return within / length * Double(frames[s])
    }

    /// `chL`/`chR` hold the input's sound for this block; the loop is recorded from them and then
    /// added to them. `t0` is the transport at the first sample.
    func process(_ chL: UnsafeMutablePointer<Float>, _ chR: UnsafeMutablePointer<Float>, _ n: Int, transport t0: Double, beatsPerSample bps: Double) {
        guard os_unfair_lock_trylock(&lock) else {
            if !heard { memset(chL, 0, n * 4); memset(chR, 0, n * 4) }
            return
        }
        defer { os_unfair_lock_unlock(&lock) }
        guard run else {
            if !heard { memset(chL, 0, n * 4); memset(chR, 0, n * 4) }
            if counting { return }
            // The sequencer stopped: a recording that had not finished is thrown away.
            if phase == .armed || phase == .recording { ready[slot] = false; beats[slot] = 0; phase = .idle; refresh() }
            else if phase == .overdub { phase = .idle; finished = slot }
            return
        }
        let p = min(Looper.slots - 1, max(0, pattern))
        var top: Float = 0
        let live: Float = heard ? 1 : 0, late = Double(lag) * bps
        for i in 0..<n {
            let t = t0 + Double(i) * bps
            let a = chL[i], b = chR[i]
            // Where the player was when this sample was played.
            let tw = t - late
            // Half a sample of room at both ends: rounding must not skip the first one.
            if phase == .armed, tw >= armBeat - bps * 0.5 { phase = .recording; lastIndex = -1 }
            if phase == .recording, let wl = l[slot], let wr = r[slot] {
                let count = frames[slot]
                // At the tempo it was armed at the place is a whole number give or take rounding: lean past the edge.
                let index = Int(place(tw, slot) + 0.001) % count
                // A tempo a little faster than when it was armed steps over a sample now and then.
                if lastIndex >= 0 {
                    var k = (lastIndex + 1) % count, guardCount = 0
                    while k != index, guardCount < 16 { wl[k] = a; wr[k] = b; k = (k + 1) % count; guardCount += 1 }
                }
                wl[index] = a; wr[index] = b
                lastIndex = index
                if tw + bps >= endBeat - bps * 0.5 { phase = .idle; ready[slot] = true; playing[slot] = true; finished = slot }
            }
            // The loop comes round on the bar line, while the last of the recording is still on its way in.
            if (ready[p] && playing[p]) || (phase == .recording && slot == p && lag > 0 && t >= endBeat - bps * 0.5), let pl = l[p], let pr = r[p] {
                let count = frames[p]
                let pos = place(t, p)
                let i0 = min(count - 1, Int(pos)), i1 = (i0 + 1) % count
                let f = Float(pos - Double(i0))
                let outL = pl[i0] + (pl[i1] - pl[i0]) * f, outR = pr[i0] + (pr[i1] - pr[i0]) * f
                if phase == .overdub, slot == p {
                    // Written after it was read, at or behind the read head: what is laid on is heard a turn later, not now.
                    let w = Int((lag > 0 ? place(tw, p) : pos) + 0.001) % count
                    if w != lastIndex { pl[w] += a; pr[w] += b; lastIndex = w }
                }
                chL[i] = a * live + outL; chR[i] = b * live + outR
                let m = max(abs(outL), abs(outR)); if m > top { top = m }
            } else if !heard { chL[i] = 0; chR[i] = 0 }
        }
        peak = top
        refresh()
    }
}
