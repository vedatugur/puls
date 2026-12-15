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

    func setTrack(_ t: TrackBuffer?) {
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

    private func nextSegment(nominal: Double, search: Bool, _ t: TrackBuffer) {
        contPos = segPos + segJ
        xfLeft = overlap
        var start = Int(nominal.rounded())
        if search { start += bestOffset(reference: contPos, around: start, t) }
        segPos = start
        segJ = 0
    }

    /// Finds where, near `around`, the track best continues what was playing at `reference`.
    private func bestOffset(reference: Int, around: Int, _ t: TrackBuffer) -> Int {
        let n = vDSP_Length(overlap)
        guard reference >= 0, reference + overlap < t.frames,
              around - seekHalf >= 0, around + seekHalf + overlap < t.frames else { return 0 }
        var best: Float = -Float.greatestFiniteMagnitude
        var arg = 0
        var d = -seekHalf
        let ref = t.l + reference
        while d <= seekHalf {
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
        if wantStretch && !stretching {
            stretching = true
            segPos = Int(position.rounded()); segJ = 0
            contPos = segPos; xfLeft = 0
        } else if !wantStretch && stretching {
            stretching = false
            position = Double(segPos + segJ)
            rate = speed
        }

        if stretching {
            for i in 0..<n {
                if segJ >= hop { nextSegment(nominal: position, search: true, t) }
                let idx = segPos + segJ
                var a = at(t.l, idx, frames), b = at(t.r, idx, frames)
                if xfLeft > 0 {
                    let g = Float(xfLeft) / Float(overlap)
                    let ci = contPos + (overlap - xfLeft)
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
