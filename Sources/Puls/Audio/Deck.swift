import Foundation
import Accelerate
import os

/// The audio side of one deck: reads a track at any speed and direction, loops, jumps
/// without clicks, and keeps the pitch when the tempo changes (key lock).
///
/// Controls are plain properties written on the main thread and read on the audio thread.
final class Deck {
    let index: Int
    var sr: Double

    // Track facts, set when a track is loaded or its grid is edited.
    var bpm: Double = 0
    var gridOffset: Double = 0
    private(set) var frames: Int = 0

    // Controls.
    var playing = false
    /// Speed set by the tempo fader, 1 = original tempo.
    var tempo: Double = 1
    /// Temporary speed offset from the nudge buttons or a jog wheel.
    var bend: Double = 0
    var keylock = false
    var loopActive = false
    var loopStart: Double = 0
    var loopEnd: Double = 0
    var scratching = false
    var scratchTarget: Double = 0
    /// Set with a seek that puts the track down after a scratch: the platter's run-out is dropped.
    var landing = false
    /// Follow the other deck's tempo and beat.
    var sync = false
    /// Set to ask for an immediate beat alignment with the other deck.
    var phaseSyncRequest = false

    // Written by the mixer on the audio thread.
    var syncTrim: Double = 0
    var pendingShift: Double = 0

    // State the UI reads.
    private(set) var position: Double = 0
    private(set) var ended = false

    private var lock = os_unfair_lock_s()
    private var track: TrackBuffer?
    private var seekTo: Double = -1
    private var rate: Double = 0

    private var ghostPos: Double = 0
    private var ghostRate: Double = 0
    private var ghostLeft = 0
    private let ghostLen = 256

    // Key lock (overlap-add time stretch).
    private var stretching = false
    private var segPos = 0
    private var segJ = 0
    private var contPos = 0
    private var xfLeft = 0
    private var hop: Int
    private var overlap: Int
    private var seekHalf: Int
    /// How long the splice into the piece now playing lasts.
    private var xfLen = 1
    /// Where the piece now playing must end, because an attack follows; none when far off.
    private var cutAt = Double.greatestFiniteMagnitude
    /// How far before an attack the piece that carries it begins.
    private var pre: Int { Int(sr * 0.002) }
    private var stretchSpeed: Double = 1
    /// How far into the track key lock has played; attacks before this have been heard.
    private var heardTo = 0

    init(index: Int, sr: Double) {
        self.index = index
        self.sr = sr
        hop = Int(sr * 0.032); overlap = Int(sr * 0.008); seekHalf = Int(sr * 0.012)
    }

    func setSampleRate(_ v: Double) {
        sr = v
        hop = Int(sr * 0.032); overlap = Int(sr * 0.008); seekHalf = Int(sr * 0.012)
    }

    // MARK: Main thread

    var loaded: Bool { frames > 0 }
    /// Frames per beat at the track's own tempo.
    var beatLength: Double { bpm > 0 ? sr * 60 / bpm : 0 }
    var effectiveBPM: Double { bpm * tempo }
    /// The place in the track that is being heard right now. With key lock on this runs a little
    /// ahead of or behind `position`, which is where the deck is on average.
    var heard: Double { stretching ? Double(segPos + segJ) : position }

    func setTrack(_ t: TrackBuffer?) {
        t?.findOnsets()
        os_unfair_lock_lock(&lock)
        let old = track
        track = t
        frames = t?.frames ?? 0
        position = 0; rate = 0; seekTo = -1; ghostLeft = 0; stretching = false
        playing = false; ended = false; loopActive = false; scratching = false
        syncTrim = 0; pendingShift = 0
        os_unfair_lock_unlock(&lock)
        _ = old
    }

    /// A jump has been asked for and the audio thread has not made it yet.
    var seekPending: Bool { seekTo >= 0 }

    func seek(_ pos: Double) {
        seekTo = max(0, pos)
        ended = false
    }

    /// Beat phase 0..<1 at a position, or nil without a grid.
    func beatPhase(at pos: Double) -> Double? {
        let len = beatLength
        guard len > 0 else { return nil }
        let b = (pos - gridOffset) / len
        return b - b.rounded(.down)
    }

    /// The nearest beat to a position.
    func snapToBeat(_ pos: Double) -> Double {
        let len = beatLength
        guard len > 0 else { return pos }
        return gridOffset + ((pos - gridOffset) / len).rounded() * len
    }

    // MARK: Audio thread

    @inline(__always) private func hermite(_ buf: UnsafeMutablePointer<Float>, _ pos: Double, _ frames: Int) -> Float {
        if pos < 0 { return 0 }
        let ip = Int(pos)
        if ip < 1 || ip >= frames - 2 { return ip < frames ? buf[ip] : 0 }
        let f = Float(pos - Double(ip))
        let xm1 = buf[ip - 1], x0 = buf[ip], x1 = buf[ip + 1], x2 = buf[ip + 2]
        let c = (x1 - xm1) * 0.5, v = x0 - x1, w = c + v, a = w + v + (x2 - x0) * 0.5, b = w + a
        return ((a * f - b) * f + c) * f + x0
    }

    @inline(__always) private func at(_ buf: UnsafeMutablePointer<Float>, _ i: Int, _ frames: Int) -> Float {
        i >= 0 && i < frames ? buf[i] : 0
    }

    private func jump(to target: Double, _ t: TrackBuffer) {
        if stretching {
            position = target
            nextSegment(nominal: target, search: false, t)
        } else {
            ghostPos = position; ghostRate = rate; ghostLeft = ghostLen
            position = target
        }
    }

    /// The next attack at or after a frame: one found in the sound, or the next beat of the grid,
    /// whichever comes first. A kick under a loud bass is easy for the detector to miss, and the
    /// beat is exactly what two synced decks must agree on.
    @inline(__always) private func attack(atOrAfter frame: Int, _ t: TrackBuffer) -> Int {
        var found = t.onset(atOrAfter: frame)
        let beat = beatLength
        if beat > 0 {
            let next = Int((gridOffset + ((Double(frame) - gridOffset) / beat).rounded(.up) * beat).rounded())
            if next >= frame && next < found { found = next }
        }
        return found
    }

    /// The last attack before a frame, found in the sound or on the grid.
    @inline(__always) private func attack(before frame: Int, _ t: TrackBuffer) -> Int {
        var found = t.onset(before: frame)
        let beat = beatLength
        if beat > 0 {
            let last = Int((gridOffset + ((Double(frame) - gridOffset) / beat).rounded(.up) * beat - beat).rounded())
            if last < frame && last > found { found = last }
        }
        return found
    }

    /// Key lock plays the track in short pieces, each begun near where the deck counts itself to be
    /// (`nominal`), at the spot that best continues the sound so far. That choice may sit up to 12 ms
    /// either way, which a held note never shows but a kick does: two decks' kicks would flam. So a
    /// piece that carries an attack is begun exactly where the deck counts it, the piece before it is
    /// kept from running ahead into that attack, and no piece begins so far back that an attack
    /// already heard would sound a second time.
    private func nextSegment(nominal: Double, search: Bool, _ t: TrackBuffer) {
        contPos = segPos + segJ
        var start = Int(nominal.rounded())
        xfLen = overlap
        cutAt = .greatestFiniteMagnitude
        if search {
            if contPos > heardTo { heardTo = contPos }
            let next = attack(atOrAfter: heardTo, t)
            let gap = next == Int.max ? Int.max : next - start
            // Not before the last attack already heard (a little after it, so its body is not cut into).
            let done = attack(before: heardTo, t)
            let floor = done == Int.min ? -seekHalf : max(-seekHalf, done + 1 - start)
            if gap <= pre + overlap {
                // The attack is next: this piece starts on the deck's own count, and the splice is
                // over before the sound so far would have reached the attack a second time.
                if gap < pre { start = max(0, next - pre) }
                xfLen = min(overlap, max(32, next - contPos - 16))
            } else if gap < hop + seekHalf + pre + overlap {
                // An attack is within reach: only spots that keep what is heard behind the count,
                // and the piece ends just before the attack.
                let behind = Int((Double(hop) * max(0, 1 - stretchSpeed)).rounded(.up)) + 1
                start += bestOffset(reference: contPos, around: start, from: min(floor, -behind), to: -behind, t)
                cutAt = Double(next - pre)
            } else {
                start += bestOffset(reference: contPos, around: start, from: min(floor, seekHalf), to: seekHalf, t)
            }
        } else {
            heardTo = start
        }
        segPos = start
        segJ = 0
        xfLeft = xfLen
    }

    /// Finds where, between `from` and `to` frames of `around`, the track best continues what was playing at `reference`.
    private func bestOffset(reference: Int, around: Int, from: Int, to: Int, _ t: TrackBuffer) -> Int {
        let n = vDSP_Length(overlap)
        guard reference >= 0, reference + overlap < t.frames,
              around + from >= 0, around + to + overlap < t.frames, from <= to else { return min(0, to) }
        var best: Float = -Float.greatestFiniteMagnitude
        var arg = min(0, to)
        var d = from
        let ref = t.l + reference
        while d <= to {
            let cand = t.l + around + d
            var dot: Float = 0, energy: Float = 0
            vDSP_dotpr(ref, 1, cand, 1, &dot, n)
            vDSP_svesq(cand, 1, &energy, n)
            let score = dot / sqrtf(energy + 1e-6)
            if score > best { best = score; arg = d }
            d += 2
        }
        return arg
    }

    func render(_ outL: UnsafeMutablePointer<Float>, _ outR: UnsafeMutablePointer<Float>, _ n: Int) {
        guard os_unfair_lock_trylock(&lock) else {
            memset(outL, 0, n * 4); memset(outR, 0, n * 4)
            return
        }
        defer { os_unfair_lock_unlock(&lock) }
        guard let t = track, t.frames > 4 else {
            memset(outL, 0, n * 4); memset(outR, 0, n * 4)
            return
        }
        let frames = t.frames
        let last = Double(frames - 1)
        if seekTo >= 0 {
            let target = min(seekTo, last)
            seekTo = -1
            jump(to: target, t)
            // Let go by hand on a stopped deck: it stands exactly there, with no run-out past the beat.
            if landing { landing = false; if !playing { rate = 0 } }
        }
        if pendingShift != 0 {
            let target = min(max(0, position + pendingShift), last)
            pendingShift = 0
            jump(to: target, t)
        }

        let scratch = scratching
        let speed = tempo * (1 + bend + syncTrim)
        let loopLen = loopEnd - loopStart
        let looping = loopActive && loopLen > 8
        let wantStretch = keylock && playing && !scratch && abs(speed - 1) > 0.0005 && abs(rate - speed) < 0.02
        stretchSpeed = speed
        if wantStretch && !stretching {
            stretching = true
            segPos = Int(position.rounded()); segJ = 0
            contPos = segPos; xfLeft = 0
            xfLen = overlap; cutAt = .greatestFiniteMagnitude; heardTo = segPos
        } else if !wantStretch && stretching {
            stretching = false
            position = Double(segPos + segJ)
            rate = speed
        }

        if stretching {
            for i in 0..<n {
                if segJ >= hop || position >= cutAt { nextSegment(nominal: position, search: true, t) }
                let idx = segPos + segJ
                var a = at(t.l, idx, frames), b = at(t.r, idx, frames)
                if xfLeft > 0 {
                    let g = Float(xfLeft) / Float(xfLen)
                    let ci = contPos + (xfLen - xfLeft)
                    a = a * (1 - g) + at(t.l, ci, frames) * g
                    b = b * (1 - g) + at(t.r, ci, frames) * g
                    xfLeft -= 1
                }
                outL[i] = a; outR[i] = b
                segJ += 1
                position += speed
                if looping && position >= loopEnd {
                    position -= loopLen
                    nextSegment(nominal: position, search: false, t)
                }
                if position >= last {
                    position = last; playing = false; ended = true; stretching = false; rate = 0
                    if i + 1 < n { memset(outL + i + 1, 0, (n - i - 1) * 4); memset(outR + i + 1, 0, (n - i - 1) * 4) }
                    return
                }
            }
            rate = speed
            return
        }

        let target: Double = scratch ? min(8, max(-8, (scratchTarget - position) / (0.035 * sr))) : (playing ? speed : 0)
        if !scratch && !playing && abs(rate) < 1e-4 && ghostLeft == 0 {
            rate = 0
            memset(outL, 0, n * 4); memset(outR, 0, n * 4)
            return
        }
        let slew = scratch ? 1 - exp(-1 / (0.004 * sr)) : 1 - exp(-1 / (0.012 * sr))
        for i in 0..<n {
            if rate != target {
                rate += (target - rate) * slew
                if abs(rate - target) < 1e-4 {
                    rate = target
                    // At original speed, land on whole frames so playback is bit-exact.
                    if target == 1 && !scratch { position = position.rounded() }
                }
            }
            var a = hermite(t.l, position, frames), b = hermite(t.r, position, frames)
            if ghostLeft > 0 {
                let g = Float(ghostLeft) / Float(ghostLen)
                a = a * (1 - g) + hermite(t.l, ghostPos, frames) * g
                b = b * (1 - g) + hermite(t.r, ghostPos, frames) * g
                ghostPos += ghostRate
                ghostLeft -= 1
            }
            outL[i] = a; outR[i] = b
            position += rate
            if looping && rate > 0 && position >= loopEnd {
                ghostPos = position; ghostRate = rate; ghostLeft = ghostLen
                position -= loopLen
            }
            if position >= last {
                position = last
                if playing { playing = false; ended = true }
                if rate > 0 { rate = 0 }
            } else if position < 0 {
                position = 0
                if rate < 0 { rate = 0 }
            }
        }
    }
}
