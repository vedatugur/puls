import AVFoundation

/// The guitar and the voice of a performance. A performance is kept as moves, but what comes in from outside is sound:
/// each input that is heard is written to a file of its own, after its strip and its loops and before the mixer, so
/// that played back it goes through the outs, the effects and the faders again as they move.
///
/// A live input arrives a little after the moment it was played (`Mixer.inputLag`); a loop does not. On the tape the
/// loops are held back by the same time, and the whole is started that much further in: both land where they belong.
final class InputTape {
    struct File: Codable, Equatable {
        var input: Int
        var name: String
        /// Where in the file the performance's first beat is, in seconds; below zero the file starts later.
        var from: Double
    }

    private final class Track {
        let ring = StereoRing(capacityPow2: 1 << 18)
        let late = StereoRing(capacityPow2: 1 << 16)
        let url: URL
        let file: AVAudioFile
        /// How far the ring is written to the file, or for a playing one how far the file is read into the ring.
        var done = 0
        var peak: Float = 0
        // Playing only.
        var at = 0.0
        var from = 0.0
        var ended = false
        init(url: URL, file: AVAudioFile) { self.url = url; self.file = file }
    }

    private var lock = os_unfair_lock_s()
    private var tracks = [Track?](repeating: nil, count: Mixer.maxInputs)
    private var timer: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "puls.inputtape")
    private(set) var recording = false
    /// Something is on the tape that plays: the desk's own input loops keep silent meanwhile, theirs are on it.
    private(set) var playing = false
    private var lag = 0
    private var rate = 48000.0
    /// The transport where the performance began, and where the first block of the tape did.
    private var beganAt = 0.0, firstAt = 0.0, firstPace = 0.0
    private var started = false
    private var gain: Float = 0
    private var closing = false

    private static func settings(_ rate: Double) -> [String: Any] {
        [AVFormatIDKey: kAudioFormatAppleLossless, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2, AVEncoderBitDepthHintKey: 24]
    }

    /// The beats between the start and the first block. More than a block or two is no wait but the transport put
    /// somewhere else in between (the sequencer started at the same moment): then there was none.
    static func gap(_ from: Double, _ to: Double) -> Double { to > from && to - from < 0.25 ? to - from : 0 }

    // MARK: Recording

    func record(inputs: [Int], in folder: URL, transport: Double, lag: Int, sampleRate: Double) {
        guard !recording else { return }
        unload()
        let id = UUID().uuidString.prefix(8)
        var next = [Track?](repeating: nil, count: Mixer.maxInputs)
        for k in inputs where next.indices.contains(k) {
            let url = folder.appendingPathComponent("\(id)-input\(k + 1).caf")
            if let file = try? AVAudioFile(forWriting: url, settings: InputTape.settings(sampleRate)) { next[k] = Track(url: url, file: file) }
        }
        guard next.contains(where: { $0 != nil }) else { return }
        self.lag = min(60_000, max(0, lag)); rate = sampleRate; beganAt = transport; started = false
        os_unfair_lock_lock(&lock)
        tracks = next
        recording = true
        os_unfair_lock_unlock(&lock)
        every(0.1) { [weak self] in self?.write() }
    }

    /// Ends it. An input that made no sound leaves no file.
    func endRecording() -> [File] {
        guard recording else { return [] }
        os_unfair_lock_lock(&lock)
        recording = false
        os_unfair_lock_unlock(&lock)
        timer?.cancel(); timer = nil
        queue.sync { write() }
        let from = Double(lag) / rate - (started && firstPace > 0 ? InputTape.gap(beganAt, firstAt) / firstPace / rate : 0)
        var files: [File] = []
        for (k, t) in tracks.enumerated() {
            guard let t else { continue }
            if t.peak > 0.001 { files.append(File(input: k, name: t.url.lastPathComponent, from: from)) } else { try? FileManager.default.removeItem(at: t.url) }
        }
        // The files are closed with their tracks.
        tracks = [Track?](repeating: nil, count: Mixer.maxInputs)
        return files
    }

    private func write() {
        for t in tracks.compactMap({ $0 }) {
            let count = min(t.ring.written - t.done, t.ring.capacity)
            guard count > 0, let buf = AVAudioPCMBuffer(pcmFormat: t.file.processingFormat, frameCapacity: AVAudioFrameCount(count)), let ch = buf.floatChannelData else { continue }
            for i in 0..<count {
                let j = (t.done + i) & t.ring.mask
                ch[0][i] = t.ring.l[j]; ch[1][i] = t.ring.r[j]
                t.peak = max(t.peak, abs(ch[0][i]), abs(ch[1][i]))
            }
            buf.frameLength = AVAudioFrameCount(count)
            try? t.file.write(from: buf)
            t.done += count
        }
    }

    // MARK: Playing

    /// Opens the files and reads their beginning, ready for `play`.
    func load(_ files: [File], in folder: URL) {
        guard !recording else { return }
        unload()
        var next = [Track?](repeating: nil, count: Mixer.maxInputs)
        for f in files where next.indices.contains(f.input) {
            let url = folder.appendingPathComponent(f.name)
            guard let file = try? AVAudioFile(forReading: url), file.processingFormat.channelCount == 2 else { Log.write("take  the sound of input \(f.input + 1) is missing: \(f.name)"); continue }
            let t = Track(url: url, file: file)
            t.from = f.from * file.processingFormat.sampleRate
            t.at = t.from
            // Nothing before this is ever played.
            if t.from > 0 { file.framePosition = min(file.length, AVAudioFramePosition(t.from)); t.done = Int(file.framePosition); t.ring.written = t.done }
            next[f.input] = t
        }
        tracks = next
        queue.sync { read() }
    }

    func play(transport: Double) {
        guard !recording, tracks.contains(where: { $0 != nil }) else { return }
        beganAt = transport; started = false; closing = false; gain = 0
        os_unfair_lock_lock(&lock)
        playing = true
        os_unfair_lock_unlock(&lock)
        every(0.05) { [weak self] in self?.read() }
    }

    /// Lets the sound go within a block, without a click.
    func stop() { if playing { closing = true } else { unload() } }

    private func unload() {
        timer?.cancel(); timer = nil
        os_unfair_lock_lock(&lock)
        playing = false; closing = false
        os_unfair_lock_unlock(&lock)
        queue.sync {}
        tracks = [Track?](repeating: nil, count: Mixer.maxInputs)
    }

    private func read() {
        for t in tracks.compactMap({ $0 }) where !t.ended {
            // As much as fits without running over what is still to be heard.
            while t.ring.written - max(0, Int(t.at)) < t.ring.capacity - 20_000 {
                guard let buf = AVAudioPCMBuffer(pcmFormat: t.file.processingFormat, frameCapacity: 16_384), (try? t.file.read(into: buf)) != nil, buf.frameLength > 0,
                      let ch = buf.floatChannelData else { t.ended = true; break }
                for i in 0..<Int(buf.frameLength) { t.ring.write(ch[0][i], ch[1][i]) }
            }
        }
    }

    private func every(_ seconds: Double, _ work: @escaping () -> Void) {
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + seconds, repeating: seconds)
        t.setEventHandler(handler: work)
        t.resume()
        timer = t
    }

    // MARK: Audio thread

    /// Once a block, before the inputs.
    func begin(transport: Double, beatsPerSample: Double, sampleRate: Double, _ n: Int) {
        guard recording || playing, !started, os_unfair_lock_trylock(&lock) else { return }
        defer { os_unfair_lock_unlock(&lock) }
        started = true
        firstAt = transport; firstPace = beatsPerSample
        guard playing, beatsPerSample > 0 else { return }
        let late = InputTape.gap(beganAt, transport) / beatsPerSample
        for t in tracks { if let t { t.at = t.from + late * t.file.processingFormat.sampleRate / sampleRate } }
    }

    func push(_ k: Int, live: (UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>), loops: (UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>), _ n: Int) {
        guard os_unfair_lock_trylock(&lock) else { return }
        defer { os_unfair_lock_unlock(&lock) }
        guard recording, started, let t = tracks[k] else { return }
        for i in 0..<n {
            t.late.write(loops.0[i], loops.1[i])
            let j = t.late.written - 1 - lag
            let a = j >= 0 ? t.late.l[j & t.late.mask] : 0, b = j >= 0 ? t.late.r[j & t.late.mask] : 0
            t.ring.write(live.0[i] + a, live.1[i] + b)
        }
    }

    /// Lays an input's tape on what is there.
    func add(_ k: Int, _ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int, sampleRate: Double) {
        guard os_unfair_lock_trylock(&lock) else { return }
        defer { os_unfair_lock_unlock(&lock) }
        guard playing, started, let t = tracks[k] else { return }
        let step = t.file.processingFormat.sampleRate / sampleRate, slope = (closing ? -1 : 1) / Float(n)
        var g = gain
        for i in 0..<n {
            g = min(1, max(0, g + slope))
            let i0 = Int(t.at.rounded(.down)), f = Float(t.at - Double(i0))
            if i0 >= 0, i0 + 1 < t.ring.written {
                let a = i0 & t.ring.mask, b = (i0 + 1) & t.ring.mask
                l[i] += (t.ring.l[a] + (t.ring.l[b] - t.ring.l[a]) * f) * g
                r[i] += (t.ring.r[a] + (t.ring.r[b] - t.ring.r[a]) * f) * g
            }
            t.at += step
        }
    }

    /// Once a block, after the inputs.
    func end() {
        guard playing, started else { return }
        gain = closing ? 0 : 1
        if closing { playing = false }
    }
}
