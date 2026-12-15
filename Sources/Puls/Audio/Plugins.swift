import AVFoundation
import AudioToolbox
import CoreAudioKit
import AppKit
import os

/// An Audio Unit found on this Mac.
struct PluginInfo: Identifiable, Hashable {
    let id: String
    let name: String
    let maker: String
    let instrument: Bool
    let type: UInt32, subtype: UInt32, manufacturer: UInt32

    var description: AudioComponentDescription {
        AudioComponentDescription(componentType: type, componentSubType: subtype, componentManufacturer: manufacturer, componentFlags: 0, componentFlagsMask: 0)
    }

    init(_ c: AVAudioUnitComponent) {
        let d = c.audioComponentDescription
        type = d.componentType; subtype = d.componentSubType; manufacturer = d.componentManufacturer
        id = "\(type)-\(subtype)-\(manufacturer)"
        name = c.name
        maker = c.manufacturerName
        instrument = type == kAudioUnitType_MusicDevice
    }
}

enum PluginCatalog {
    private static func list(_ types: [UInt32]) -> [PluginInfo] {
        var found: [PluginInfo] = []
        for type in types {
            let d = AudioComponentDescription(componentType: type, componentSubType: 0, componentManufacturer: 0, componentFlags: 0, componentFlagsMask: 0)
            found += AVAudioUnitComponentManager.shared().components(matching: d).map(PluginInfo.init)
        }
        return found.sorted { ($0.maker, $0.name) < ($1.maker, $1.name) }
    }

    /// Effects that take sound in and give sound out.
    static func effects() -> [PluginInfo] { list([kAudioUnitType_Effect, kAudioUnitType_MusicEffect]) }
    /// Instruments that are played with notes.
    static func instruments() -> [PluginInfo] { list([kAudioUnitType_MusicDevice]) }
}

/// Hands a unit the block of sound its `PluginUnit` set aside for it.
private let pluginInput: AURenderCallback = { refCon, _, _, _, frames, data in
    let unit = Unmanaged<PluginUnit>.fromOpaque(refCon).takeUnretainedValue()
    guard let data else { return noErr }
    let buffers = UnsafeMutableAudioBufferListPointer(data)
    let bytes = Int(frames) * MemoryLayout<Float>.size
    if buffers.count > 0 {
        if buffers[0].mData == nil { buffers[0].mData = UnsafeMutableRawPointer(unit.scratchL) } else { memcpy(buffers[0].mData, unit.scratchL, bytes) }
        buffers[0].mDataByteSize = UInt32(bytes)
    }
    if buffers.count > 1 {
        if buffers[1].mData == nil { buffers[1].mData = UnsafeMutableRawPointer(unit.scratchR) } else { memcpy(buffers[1].mData, unit.scratchR, bytes) }
        buffers[1].mDataByteSize = UInt32(bytes)
    }
    return noErr
}

/// One loaded Audio Unit, rendered from inside the mixer's own audio callback: the mixer hands
/// it a block of sound (or, for an instrument, notes) and takes a block back.
final class PluginUnit {
    static let maxFrames = 4096

    let info: PluginInfo
    let av: AVAudioUnit
    /// The unit itself, driven through the plain Audio Unit calls: they work the same for every
    /// unit, old or new, and need nothing connected around it.
    private let au: AudioUnit
    private let out: UnsafeMutableAudioBufferListPointer
    fileprivate let scratchL: UnsafeMutablePointer<Float>, scratchR: UnsafeMutablePointer<Float>
    private var sampleTime: Float64 = 0
    private var window: NSWindow?
    private var ready = false
    /// Off: sound passes through untouched (an instrument falls silent).
    var enabled = true
    /// What the unit answered the last time it was asked for sound; 0 is success.
    private(set) var lastStatus: OSStatus = 0

    init(av: AVAudioUnit, info: PluginInfo, sampleRate: Double) throws {
        self.av = av
        self.info = info
        au = av.audioUnit
        out = AudioBufferList.allocate(maximumBuffers: 2)
        scratchL = .allocate(capacity: PluginUnit.maxFrames)
        scratchR = .allocate(capacity: PluginUnit.maxFrames)
        scratchL.initialize(repeating: 0, count: PluginUnit.maxFrames)
        scratchR.initialize(repeating: 0, count: PluginUnit.maxFrames)
        try prepare(sampleRate: sampleRate)
    }

    deinit {
        if ready { AudioUnitUninitialize(au) }
        free(out.unsafeMutablePointer)
        scratchL.deallocate(); scratchR.deallocate()
    }

    private func check(_ status: OSStatus, _ what: String) throws {
        if status != noErr { throw NSError(domain: "Puls", code: Int(status), userInfo: [NSLocalizedDescriptionKey: "\(what): \(status)"]) }
    }

    /// Sets the unit up for stereo sound at a sample rate. Called before it is first used and when the sound card changes.
    func prepare(sampleRate: Double) throws {
        if ready { AudioUnitUninitialize(au); ready = false }
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2) else { throw NSError(domain: "Puls", code: 1) }
        var asbd = format.streamDescription.pointee
        let size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        try check(AudioUnitSetProperty(au, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, &asbd, size), "çıkış biçimi")
        if !info.instrument {
            try check(AudioUnitSetProperty(au, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &asbd, size), "giriş biçimi")
            // The unit asks for its input through this; it is handed the block the mixer set aside.
            var callback = AURenderCallbackStruct(inputProc: pluginInput, inputProcRefCon: Unmanaged.passUnretained(self).toOpaque())
            try check(AudioUnitSetProperty(au, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &callback,
                                           UInt32(MemoryLayout<AURenderCallbackStruct>.size)), "giriş bağlantısı")
        }
        var frames = UInt32(PluginUnit.maxFrames)
        _ = AudioUnitSetProperty(au, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &frames, UInt32(MemoryLayout<UInt32>.size))
        try check(AudioUnitInitialize(au), "başlatma")
        ready = true
    }

    private func render(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int) -> Bool {
        let bytes = UInt32(n * MemoryLayout<Float>.size)
        out.count = 2
        out[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: bytes, mData: UnsafeMutableRawPointer(l))
        out[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: bytes, mData: UnsafeMutableRawPointer(r))
        var flags = AudioUnitRenderActionFlags()
        var stamp = AudioTimeStamp()
        stamp.mFlags = .sampleTimeValid
        stamp.mSampleTime = sampleTime
        let status = AudioUnitRender(au, &flags, &stamp, 0, UInt32(n), out.unsafeMutablePointer)
        sampleTime += Float64(n)
        lastStatus = status
        guard status == noErr else { return false }
        // A unit may answer in buffers of its own rather than the ones it was offered.
        if let data = out[0].mData, data != UnsafeMutableRawPointer(l) { memcpy(l, data, Int(bytes)) }
        if let data = out[1].mData, data != UnsafeMutableRawPointer(r) { memcpy(r, data, Int(bytes)) }
        return true
    }

    /// An effect: the block goes through the unit, in place. On any failure the sound passes untouched.
    func process(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int) {
        guard enabled, n <= PluginUnit.maxFrames else { return }
        let bytes = n * MemoryLayout<Float>.size
        memcpy(scratchL, l, bytes); memcpy(scratchR, r, bytes)
        if !render(l, r, n) { memcpy(l, scratchL, bytes); memcpy(r, scratchR, bytes) }
    }

    /// An instrument: fills the block with what the unit plays.
    func generate(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int) {
        let bytes = n * MemoryLayout<Float>.size
        guard enabled, n <= PluginUnit.maxFrames, render(l, r, n) else { memset(l, 0, bytes); memset(r, 0, bytes); return }
    }

    /// A note for the instrument, a number of samples into the next block. Velocity 0 lets the note go.
    func note(_ note: UInt8, velocity: UInt8, offset: Int) {
        MusicDeviceMIDIEvent(au, velocity > 0 ? 0x90 : 0x80, UInt32(note), UInt32(velocity), UInt32(max(0, offset)))
    }

    /// Everything the unit remembers (its preset and settings), to be saved with the session.
    var state: Data? {
        get { av.auAudioUnit.fullState.flatMap { try? PropertyListSerialization.data(fromPropertyList: $0, format: .binary, options: 0) } }
        set {
            guard let newValue, let plist = try? PropertyListSerialization.propertyList(from: newValue, options: [], format: nil) as? [String: Any] else { return }
            av.auAudioUnit.fullState = plist
        }
    }

    /// Opens the unit's own window: its maker's panel when it has one, the system's plain one otherwise.
    func openWindow() {
        if let window { window.makeKeyAndOrderFront(nil); return }
        av.auAudioUnit.requestViewController { [weak self] controller in
            DispatchQueue.main.async {
                guard let self else { return }
                let view: NSView = controller?.view ?? AUGenericView(audioUnit: self.au)
                let size = view.frame.size.width > 50 ? view.frame.size : NSSize(width: 480, height: 320)
                let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
                w.title = self.info.name
                w.isReleasedWhenClosed = false
                w.contentView = view
                w.center()
                w.makeKeyAndOrderFront(nil)
                self.window = w
            }
        }
    }

    func closeWindow() { window?.close(); window = nil }
}

/// The places plug-ins sit in the mixer: one insert on each of the five channels and on the
/// master, and one instrument that can take the synth's place. The audio thread reads them under
/// a lock it only tries for, so swapping one in never stalls the sound.
final class PluginRack {
    static let insertCount = 6          // channels 0...4, then the master
    private var lock = os_unfair_lock_s()
    private var inserts = [PluginUnit?](repeating: nil, count: PluginRack.insertCount)
    private var instrument: PluginUnit?

    func setInsert(_ index: Int, _ unit: PluginUnit?) {
        os_unfair_lock_lock(&lock)
        let old = inserts[index]
        inserts[index] = unit
        os_unfair_lock_unlock(&lock)
        _ = old
    }

    func setInstrument(_ unit: PluginUnit?) {
        os_unfair_lock_lock(&lock)
        let old = instrument
        instrument = unit
        os_unfair_lock_unlock(&lock)
        _ = old
    }

    // MARK: Audio thread

    func process(insert index: Int, _ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int) {
        guard os_unfair_lock_trylock(&lock) else { return }
        inserts[index]?.process(l, r, n)
        os_unfair_lock_unlock(&lock)
    }

    /// Plays the notes the synth just produced on the instrument plug-in, if there is one, and
    /// puts its sound in place of the synth's. Answers whether it did.
    func play(notes: UnsafeMutablePointer<UInt32>, count: Int, _ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int) -> Bool {
        guard os_unfair_lock_trylock(&lock) else { return false }
        defer { os_unfair_lock_unlock(&lock) }
        guard let instrument, instrument.enabled else { return false }
        for i in 0..<count {
            let e = notes[i]
            instrument.note(UInt8((e >> 16) & 0x7F), velocity: UInt8((e >> 24) & 0x7F), offset: Int(e & 0xFFFF))
        }
        instrument.generate(l, r, n)
        return true
    }
}
