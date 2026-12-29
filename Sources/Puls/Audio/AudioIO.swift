import Foundation
import AVFoundation
import CoreAudio
import AudioToolbox
import CSupport

struct AudioDevice: Identifiable, Hashable {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let inputs: Int
    let outputs: Int
}

enum AudioDevices {
    private static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String {
        var addr = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(id, &addr, 0, nil, &size, $0)
        }
        guard status == noErr, let value else { return "" }
        return value.takeRetainedValue() as String
    }

    private static func channels(_ id: AudioObjectID, _ scope: AudioObjectPropertyScope) -> Int {
        var addr = address(kAudioDevicePropertyStreamConfiguration, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    static func all() -> [AudioDevice] {
        var addr = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        let sys = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(sys, &addr, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(sys, &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.map {
            AudioDevice(id: $0, uid: string($0, kAudioDevicePropertyDeviceUID), name: string($0, kAudioObjectPropertyName),
                        inputs: channels($0, kAudioObjectPropertyScopeInput), outputs: channels($0, kAudioObjectPropertyScopeOutput))
        }
    }

    static func defaultDevice(input: Bool) -> AudioDeviceID {
        var addr = address(input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice)
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id)
        return id
    }

    static func setBufferSize(_ id: AudioDeviceID, frames: UInt32) {
        var addr = address(kAudioDevicePropertyBufferFrameSize)
        var value = frames
        AudioObjectSetPropertyData(id, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
    }

    /// How late a device is one way, beyond its buffer: its own latency, its stream's and its safety margin, in its samples.
    static func latency(_ id: AudioDeviceID, input: Bool) -> Int {
        let scope = input ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput
        func number(_ of: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> Int {
            var addr = address(selector, scope), value: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
            return AudioObjectGetPropertyData(of, &addr, 0, nil, &size, &value) == noErr ? Int(value) : 0
        }
        var addr = address(kAudioDevicePropertyStreams, scope), size = UInt32(MemoryLayout<AudioObjectID>.size), stream = AudioObjectID(0)
        let hasStream = AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &stream) == noErr && stream != 0
        return number(id, kAudioDevicePropertyLatency, scope) + number(id, kAudioDevicePropertySafetyOffset, scope)
            + (hasStream ? number(stream, kAudioStreamPropertyLatency, kAudioObjectPropertyScopeGlobal) : 0)
    }

    static func bufferSize(_ id: AudioDeviceID) -> Int {
        var addr = address(kAudioDevicePropertyBufferFrameSize)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value)
        return Int(value)
    }
}

/// Connects the mixer to the sound hardware. Output starts on its own; the instrument
/// input is only opened when asked, because opening it makes macOS ask for the microphone.
final class AudioIO {
    let mixer: Mixer
    private var engine = AVAudioEngine()
    private var source: AVAudioSourceNode?
    private var sink: AVAudioSinkNode?
    private let inRing = ChannelRing(channels: Mixer.maxInputChannels, capacityPow2: 1 << 15)
    private var inRead: Double = 0
    private var inRate: Double = 48000
    private var inBlock = 128
    /// The two ways' own latency, in seconds.
    private var inDelay = 0.0, outDelay = 0.0
    private var inActive = false
    private var observer: NSObjectProtocol?

    var bufferFrames: UInt32 = 128
    var outputUID: String?
    var inputUID: String?
    var wantsInput = false
    /// Keeps the mix running but sends silence to the speakers (for trying the app quietly).
    var muted = false

    private(set) var running = false
    private(set) var sampleRate: Double = 48000
    private(set) var actualBuffer = 0
    private(set) var cueAvailable = false
    private(set) var outputName = ""
    private(set) var inputName = ""
    private(set) var lastError: String?
    var onChange: (() -> Void)?

    init(mixer: Mixer) {
        self.mixer = mixer
    }

    private func setDevice(_ unit: AudioUnit?, _ id: AudioDeviceID) {
        guard let unit else { return }
        var dev = id
        AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &dev,
                             UInt32(MemoryLayout<AudioDeviceID>.size))
    }

    /// Starts or restarts the engine with the current device choices.
    @discardableResult
    func start() -> Bool {
        stop()
        lastError = nil
        engine = AVAudioEngine()
        let devices = AudioDevices.all()
        let outID = devices.first(where: { $0.uid == outputUID && $0.outputs > 0 })?.id ?? AudioDevices.defaultDevice(input: false)
        let outDevice = devices.first(where: { $0.id == outID })
        outputName = outDevice?.name ?? "?"

        var failure: String?
        let err = PulsTry {
            if self.outputUID != nil { self.setDevice(self.engine.outputNode.audioUnit, outID) }
            AudioDevices.setBufferSize(outID, frames: self.bufferFrames)
            let hw = self.engine.outputNode.outputFormat(forBus: 0)
            guard hw.sampleRate > 0, hw.channelCount > 0 else { failure = "No audio output found"; return }
            self.sampleRate = hw.sampleRate
            self.mixer.setSampleRate(hw.sampleRate)

            let stereo = AVAudioFormat(standardFormatWithSampleRate: hw.sampleRate, channels: 2)!
            let multi = hw.channelCount >= 4
            let node = self.makeSource(format: multi ? hw : stereo)
            self.engine.attach(node)
            self.source = node
            if multi {
                self.engine.connect(node, to: self.engine.outputNode, format: hw)
            } else {
                self.engine.connect(node, to: self.engine.mainMixerNode, format: stereo)
                self.engine.mainMixerNode.outputVolume = self.muted ? 0 : 1
            }
            self.cueAvailable = multi

            if self.wantsInput { self.attachInput(devices) }
            self.engine.prepare()
        }
        if let err { failure = err.localizedDescription }
        if failure == nil {
            do { try engine.start() } catch { failure = error.localizedDescription }
        }
        if let failure {
            lastError = failure
            running = false
            return false
        }
        running = true
        actualBuffer = AudioDevices.bufferSize(outID)
        outDelay = Double(actualBuffer + AudioDevices.latency(outID, input: false)) / sampleRate
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.start()
            self.onChange?()
        }
        return true
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        if running { engine.stop() }
        running = false
        inActive = false
        mixer.inputLive = false
    }

    private func attachInput(_ devices: [AudioDevice]) {
        let inID = devices.first(where: { $0.uid == inputUID && $0.inputs > 0 })?.id ?? AudioDevices.defaultDevice(input: true)
        guard let dev = devices.first(where: { $0.id == inID }), dev.inputs > 0 else {
            inputName = "No input device"
            return
        }
        if inputUID != nil { setDevice(engine.inputNode.audioUnit, inID) }
        let fmt = engine.inputNode.outputFormat(forBus: 0)
        guard fmt.sampleRate > 0, fmt.channelCount > 0 else {
            inputName = "No input device"
            return
        }
        inputName = dev.name
        inRate = fmt.sampleRate
        inDelay = Double(AudioDevices.latency(inID, input: true)) / inRate
        let ring = inRing
        let node = AVAudioSinkNode { [weak self] _, frameCount, abl -> OSStatus in
            let bufs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: abl))
            let n = Int(frameCount)
            guard bufs.count > 0, bufs[0].mData != nil else { return noErr }
            // Every input of the sound card, up to eight; a card with fewer repeats its last one, so
            // "input 2" of a one-input microphone is still that microphone.
            let at = ring.written
            for c in 0..<ring.channels {
                guard let from = bufs[min(c, bufs.count - 1)].mData?.assumingMemoryBound(to: Float.self) else { continue }
                let to = ring.channel(c)
                for i in 0..<n { to[(at &+ i) & ring.mask] = from[i] }
            }
            ring.written = at &+ n
            self?.inBlock = n
            return noErr
        }
        engine.attach(node)
        engine.connect(engine.inputNode, to: node, format: fmt)
        sink = node
        inRead = Double(inRing.written)
        inActive = true
    }

    /// Copies the newest input into the mixer's input buffers, converting the sample rate
    /// and absorbing clock drift between the input and output devices.
    private func pullInput(_ n: Int) {
        guard inActive else { mixer.inputLive = false; return }
        let ring = inRing
        let ratio = inRate / sampleRate
        let need = Double(n) * ratio
        let target = Double(inBlock) * 1.25 + 48
        // From the moment a sound leaves for the speakers to the moment what was played to it is read here.
        mixer.inputLag = Int(min(0.5, outDelay + inDelay + (need + target) / inRate) * sampleRate)
        let avail = Double(ring.written) - inRead
        if avail < need + 2 || avail > need + target * 6 {
            inRead = Double(ring.written) - need - target
            if inRead < 0 {
                inRead = Double(ring.written)
                memset(mixer.inBuf, 0, Mixer.maxInputChannels * Mixer.maxFrames * 4)
                mixer.inputLive = true
                return
            }
        }
        let error = (Double(ring.written) - inRead - need) - target
        let rate = ratio * (1 + min(0.003, max(-0.003, error * 2e-5)))
        var pos = inRead
        let mask = ring.mask
        for c in 0..<ring.channels {
            let from = ring.channel(c), to = mixer.input(channel: c)
            pos = inRead
            for i in 0..<n {
                let ip = Int(pos)
                let f = Float(pos - Double(ip))
                let a0 = from[ip & mask], a1 = from[(ip + 1) & mask]
                to[i] = a0 + (a1 - a0) * f
                pos += rate
            }
        }
        inRead = pos
        mixer.inputLive = true
    }

    private func makeSource(format: AVAudioFormat) -> AVAudioSourceNode {
        let mixer = self.mixer
        return AVAudioSourceNode(format: format) { [unowned self] _, _, frameCount, abl -> OSStatus in
            let bufs = UnsafeMutableAudioBufferListPointer(abl)
            let total = Int(frameCount)
            guard bufs.count >= 2, let d0 = bufs[0].mData, let d1 = bufs[1].mData else {
                for b in bufs { if let d = b.mData { memset(d, 0, Int(b.mDataByteSize)) } }
                return noErr
            }
            let l = d0.assumingMemoryBound(to: Float.self), r = d1.assumingMemoryBound(to: Float.self)
            var cl: UnsafeMutablePointer<Float>?, cr: UnsafeMutablePointer<Float>?
            if bufs.count >= 4 {
                cl = bufs[2].mData?.assumingMemoryBound(to: Float.self)
                cr = bufs[3].mData?.assumingMemoryBound(to: Float.self)
                for c in 4..<bufs.count { if let d = bufs[c].mData { memset(d, 0, total * 4) } }
            }
            var done = 0
            while done < total {
                let n = min(Mixer.maxFrames, total - done)
                self.pullInput(n)
                mixer.render(n, l + done, r + done, cueL: cl.map { $0 + done }, cueR: cr.map { $0 + done })
                done += n
            }
            return noErr
        }
    }
}
