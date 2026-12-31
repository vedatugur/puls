import AudioToolbox
import AVFoundation

/// LISTEN's own ear to the outside. Opening an input for the mixer starts the whole sound over, which is heard as a
/// gap and holds the screen; this one is opened beside it, away from both, at the low rate the key finder needs.
final class EarInput {
    static let rate = 22050.0
    let ring = StereoRing(capacityPow2: 1 << 18)
    private let work = DispatchQueue(label: "puls.ear", qos: .userInitiated)
    private var queue: AudioQueueRef?
    private var channels = 1, channel = 0

    /// `uid` is the input device, none for the system's; `channel` the one of its inputs to hear. Answers on the main thread.
    func start(uid: String?, channel wanted: Int, done: @escaping (Bool) -> Void) {
        work.async { [self] in
            close()
            let devices = AudioDevices.all(), standard = AudioDevices.defaultDevice(input: true)
            let device = devices.first { $0.uid == uid && $0.inputs > 0 } ?? devices.first { $0.id == standard && $0.inputs > 0 }
            guard let device else { DispatchQueue.main.async { done(false) }; return }
            channels = min(8, device.inputs); channel = min(wanted, channels - 1)
            var format = AudioStreamBasicDescription(mSampleRate: EarInput.rate, mFormatID: kAudioFormatLinearPCM,
                                                     mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                                                     mBytesPerPacket: UInt32(4 * channels), mFramesPerPacket: 1, mBytesPerFrame: UInt32(4 * channels),
                                                     mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 32, mReserved: 0)
            let heard: AudioQueueInputCallback = { me, queue, buffer, _, _, _ in
                guard let me else { return }
                let ear = Unmanaged<EarInput>.fromOpaque(me).takeUnretainedValue()
                let from = buffer.pointee.mAudioData.assumingMemoryBound(to: Float.self), frames = Int(buffer.pointee.mAudioDataByteSize) / (4 * ear.channels)
                for i in 0..<frames { let x = from[i * ear.channels + ear.channel]; ear.ring.write(x, x) }
                AudioQueueEnqueueBuffer(queue, buffer, 0, nil)
            }
            var made: AudioQueueRef?
            guard AudioQueueNewInput(&format, heard, Unmanaged.passUnretained(self).toOpaque(), nil, nil, 0, &made) == noErr, let made else {
                DispatchQueue.main.async { done(false) }; return
            }
            var id = device.uid as CFString
            AudioQueueSetProperty(made, kAudioQueueProperty_CurrentDevice, &id, UInt32(MemoryLayout<CFString>.size))
            let size = UInt32(4 * channels) * UInt32(EarInput.rate / 5)
            for _ in 0..<3 {
                var buffer: AudioQueueBufferRef?
                if AudioQueueAllocateBuffer(made, size, &buffer) == noErr, let buffer { AudioQueueEnqueueBuffer(made, buffer, 0, nil) }
            }
            queue = made
            let ok = AudioQueueStart(made, nil) == noErr
            if !ok { close() }
            DispatchQueue.main.async { done(ok) }
        }
    }

    func stop() { work.async { [self] in close() } }

    private func close() {
        guard let q = queue else { return }
        queue = nil
        AudioQueueStop(q, true)
        AudioQueueDispose(q, true)
    }
}
