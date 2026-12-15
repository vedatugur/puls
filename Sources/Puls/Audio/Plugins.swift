import AVFoundation
import AudioToolbox
import CoreAudioKit
import AppKit
import os
import CVST3

/// A plug-in found on this Mac: an Audio Unit or a VST3.
struct PluginInfo: Identifiable, Hashable {
    enum Format: String { case audioUnit = "au", vst3 }

    let id: String
    let name: String
    let maker: String
    let instrument: Bool
    let format: Format
    // An Audio Unit is known by these three numbers.
    let type: UInt32, subtype: UInt32, manufacturer: UInt32
    // A VST3 by the bundle it is in and its class id inside it.
    let path: String, uid: String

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
        format = .audioUnit
        path = ""; uid = ""
    }

    init(vst3 path: String, uid: String, name: String, maker: String, instrument: Bool) {
        self.path = path; self.uid = uid; self.name = name; self.maker = maker; self.instrument = instrument
        id = "vst3-\(path)-\(uid)"
        format = .vst3
        type = 0; subtype = 0; manufacturer = 0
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

    // MARK: VST3

    /// The .vst3 bundles installed on this Mac, plus those in the folder `PULS_VST3` names.
    static func vst3Bundles() -> [String] {
        final class Box { var paths: [String] = [] }
        let box = Box()
        vst3_module_paths(Unmanaged.passUnretained(box).toOpaque()) { context, path in
            guard let context, let path else { return }
            Unmanaged<Box>.fromOpaque(context).takeUnretainedValue().paths.append(String(cString: path))
        }
        if let extra = ProcessInfo.processInfo.environment["PULS_VST3"],
           let names = try? FileManager.default.contentsOfDirectory(atPath: extra) {
            box.paths += names.filter { $0.hasSuffix(".vst3") }.map { extra + "/" + $0 }
        }
        return box.paths
    }

    /// What is inside one bundle, read in this process. Loading a plug-in runs its code, so the
    /// app itself asks a helper process to do this (see `scanVST3`).
    static func readVST3(_ path: String) -> [PluginInfo]? {
        final class Box { var found: [PluginInfo] = [] }
        let box = Box()
        let count = vst3_scan(path, Unmanaged.passUnretained(box).toOpaque()) { context, path, uid, name, vendor, instrument in
            guard let context, let path, let uid, let name, let vendor else { return }
            Unmanaged<Box>.fromOpaque(context).takeUnretainedValue().found.append(
                PluginInfo(vst3: String(cString: path), uid: String(cString: uid), name: String(cString: name), maker: String(cString: vendor), instrument: instrument != 0))
        }
        return count < 0 ? nil : box.found
    }

    /// `Puls --vst3-scan <bundle>`: prints what is inside one bundle, a line each, and leaves.
    static func printVST3(_ path: String) -> Int32 {
        guard let found = readVST3(path) else { return 1 }
        for f in found { print([f.uid, f.instrument ? "1" : "0", f.maker, f.name].joined(separator: "\t")) }
        return 0
    }

    private struct Cached: Codable { var stamp: Double; var items: [[String]] }

    /// Finds every VST3 plug-in. Each bundle is opened in a separate helper process, so one that
    /// crashes or hangs while being looked at cannot take Puls with it; what was found is
    /// remembered until the bundle changes. Call off the main thread.
    static func scanVST3(fresh: Bool = false) -> (found: [PluginInfo], failed: [String]) {
        let args = CommandLine.arguments
        let keep = !(args.contains("--sandbox") || args.contains("--uitest") || args.contains("--selftest"))
        let key = "vst3.catalog"
        var cache: [String: Cached] = [:]
        if keep, !fresh, let data = UserDefaults.standard.data(forKey: key), let c = try? JSONDecoder().decode([String: Cached].self, from: data) { cache = c }
        var next: [String: Cached] = [:]
        var found: [PluginInfo] = [], failed: [String] = []
        guard let me = Bundle.main.executableURL else { return ([], []) }
        for path in vst3Bundles() {
            let stamp = ((try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate]) as? Date)?.timeIntervalSince1970 ?? 0
            var items = cache[path].flatMap { $0.stamp == stamp ? $0.items : nil }
            if items == nil {
                let helper = Process()
                helper.executableURL = me
                helper.arguments = ["--vst3-scan", path]
                let pipe = Pipe()
                helper.standardOutput = pipe
                helper.standardError = FileHandle.nullDevice
                guard (try? helper.run()) != nil else { failed.append(path); continue }
                // A plug-in that puts up a licence window or hangs is given twenty seconds.
                let limit = DispatchTime.now() + 20
                let done = DispatchSemaphore(value: 0)
                var data = Data()
                DispatchQueue.global().async { data = pipe.fileHandleForReading.readDataToEndOfFile(); helper.waitUntilExit(); done.signal() }
                if done.wait(timeout: limit) == .timedOut { helper.terminate(); failed.append(path); continue }
                guard helper.terminationStatus == 0 else { failed.append(path); continue }
                items = String(decoding: data, as: UTF8.self).split(separator: "\n").map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }.filter { $0.count == 4 }
            }
            next[path] = Cached(stamp: stamp, items: items ?? [])
            for item in items ?? [] { found.append(PluginInfo(vst3: path, uid: item[0], name: item[3], maker: item[2], instrument: item[1] == "1")) }
        }
        if keep, let data = try? JSONEncoder().encode(next) { UserDefaults.standard.set(data, forKey: key) }
        return (found.sorted { ($0.maker, $0.name) < ($1.maker, $1.name) }, failed)
    }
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

/// One loaded plug-in, an Audio Unit or a VST3, rendered from inside the mixer's own audio
/// callback: the mixer hands it a block of sound (or, for an instrument, notes) and takes a block back.
final class PluginUnit {
    static let maxFrames = 4096
    /// The tempo plug-ins are told, set by the mixer each block.
    static var tempo: Double = 120

    let info: PluginInfo
    // An Audio Unit, driven through the plain Audio Unit calls: they work the same for every
    // unit, old or new, and need nothing connected around it.
    private let av: AVAudioUnit?
    private let au: AudioUnit?
    // A VST3, behind the C face in CVST3.
    private let vst: OpaquePointer?
    private let out: UnsafeMutableAudioBufferListPointer
    fileprivate let scratchL: UnsafeMutablePointer<Float>, scratchR: UnsafeMutablePointer<Float>
    private var sampleTime: Float64 = 0
    private var window: NSWindow?
    private var ready = false
    /// Off: sound passes through untouched (an instrument falls silent).
    var enabled = true
    /// What the unit answered the last time it was asked for sound; 0 is success.
    private(set) var lastStatus: OSStatus = 0

    private init(info: PluginInfo, av: AVAudioUnit?, vst: OpaquePointer?) {
        self.info = info
        self.av = av
        au = av?.audioUnit
        self.vst = vst
        out = AudioBufferList.allocate(maximumBuffers: 2)
        scratchL = .allocate(capacity: PluginUnit.maxFrames)
        scratchR = .allocate(capacity: PluginUnit.maxFrames)
        scratchL.initialize(repeating: 0, count: PluginUnit.maxFrames)
        scratchR.initialize(repeating: 0, count: PluginUnit.maxFrames)
    }

    convenience init(av: AVAudioUnit, info: PluginInfo, sampleRate: Double) throws {
        self.init(info: info, av: av, vst: nil)
        try prepare(sampleRate: sampleRate)
    }

    /// Opens a VST3. This runs the plug-in's own start-up code, on the thread it is called from (the main one).
    convenience init(vst3 info: PluginInfo, sampleRate: Double) throws {
        var reason = [CChar](repeating: 0, count: 256)
        guard let plugin = vst3_open(info.path, info.uid, sampleRate, Int32(PluginUnit.maxFrames), &reason, 256) else {
            throw NSError(domain: "Puls", code: 2, userInfo: [NSLocalizedDescriptionKey: String(cString: reason)])
        }
        self.init(info: info, av: nil, vst: plugin)
        ready = true
    }

    deinit {
        window?.close()
        if let au, ready { AudioUnitUninitialize(au) }
        if let vst { vst3_close(vst) }
        free(out.unsafeMutablePointer)
        scratchL.deallocate(); scratchR.deallocate()
    }

    private func check(_ status: OSStatus, _ what: String) throws {
        if status != noErr { throw NSError(domain: "Puls", code: Int(status), userInfo: [NSLocalizedDescriptionKey: "\(what): \(status)"]) }
    }

    /// Sets the unit up for stereo sound at a sample rate. Called before it is first used and when the sound card changes.
    func prepare(sampleRate: Double) throws {
        if let vst {
            ready = vst3_prepare(vst, sampleRate, Int32(PluginUnit.maxFrames)) == 1
            if !ready { throw NSError(domain: "Puls", code: 3, userInfo: [NSLocalizedDescriptionKey: "the plug-in did not accept this audio format"]) }
            return
        }
        guard let au else { return }
        if ready { AudioUnitUninitialize(au); ready = false }
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2) else { throw NSError(domain: "Puls", code: 1) }
        var asbd = format.streamDescription.pointee
        let size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        try check(AudioUnitSetProperty(au, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, &asbd, size), "output format")
        if !info.instrument {
            try check(AudioUnitSetProperty(au, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &asbd, size), "input format")
            // The unit asks for its input through this; it is handed the block the mixer set aside.
            var callback = AURenderCallbackStruct(inputProc: pluginInput, inputProcRefCon: Unmanaged.passUnretained(self).toOpaque())
            try check(AudioUnitSetProperty(au, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &callback,
                                           UInt32(MemoryLayout<AURenderCallbackStruct>.size)), "input connection")
        }
        var frames = UInt32(PluginUnit.maxFrames)
        _ = AudioUnitSetProperty(au, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &frames, UInt32(MemoryLayout<UInt32>.size))
        try check(AudioUnitInitialize(au), "start-up")
        ready = true
    }

    /// One block out of the plug-in. For an effect its input is what sits in the scratch buffers.
    private func render(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int) -> Bool {
        if let vst {
            guard ready else { return false }
            vst3_set_tempo(vst, PluginUnit.tempo)
            let done = info.instrument ? vst3_process(vst, nil, nil, l, r, Int32(n)) : vst3_process(vst, scratchL, scratchR, l, r, Int32(n))
            lastStatus = done == 1 ? 0 : -1
            return done == 1
        }
        guard let au else { return false }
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
        if let vst { vst3_note(vst, Int32(note), Int32(velocity), Int32(max(0, offset))); return }
        if let au { MusicDeviceMIDIEvent(au, velocity > 0 ? 0x90 : 0x80, UInt32(note), UInt32(velocity), UInt32(max(0, offset))) }
    }

    /// Everything the unit remembers (its preset and settings), to be saved with the session.
    var state: Data? {
        get {
            if let vst {
                var bytes: UnsafeMutableRawPointer?
                var size: Int32 = 0
                guard vst3_get_state(vst, &bytes, &size) == 1, let bytes else { return nil }
                defer { vst3_free(bytes) }
                return Data(bytes: bytes, count: Int(size))
            }
            return av?.auAudioUnit.fullState.flatMap { try? PropertyListSerialization.data(fromPropertyList: $0, format: .binary, options: 0) }
        }
        set {
            guard let newValue else { return }
            if let vst {
                newValue.withUnsafeBytes { _ = vst3_set_state(vst, $0.baseAddress, Int32($0.count)) }
                return
            }
            guard let plist = try? PropertyListSerialization.propertyList(from: newValue, options: [], format: nil) as? [String: Any] else { return }
            av?.auAudioUnit.fullState = plist
        }
    }

    /// The knobs of a VST3, for the plain panel: (id, name), at most the first 48 a person would turn.
    var parameters: [(id: UInt32, name: String)] {
        guard let vst else { return [] }
        var found: [(UInt32, String)] = []
        var name = [CChar](repeating: 0, count: 128)
        for i in 0..<vst3_param_count(vst) where found.count < 48 {
            var id: UInt32 = 0
            if vst3_param_info(vst, i, &id, &name, 128) == 1 { found.append((id, String(cString: name))) }
        }
        return found
    }
    func parameter(_ id: UInt32) -> Double { vst.map { vst3_param_get($0, id) } ?? 0 }
    func setParameter(_ id: UInt32, _ value: Double) { if let vst { vst3_param_set(vst, id, value) } }
    func parameterText(_ id: UInt32) -> String {
        guard let vst else { return "" }
        var text = [CChar](repeating: 0, count: 128)
        vst3_param_text(vst, id, &text, 128)
        return String(cString: text)
    }

    private func show(_ view: NSView, size: NSSize, resizable: Bool) {
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: resizable ? [.titled, .closable, .resizable] : [.titled, .closable], backing: .buffered, defer: false)
        w.title = info.name
        w.isReleasedWhenClosed = false
        w.contentView = view
        w.center()
        w.makeKeyAndOrderFront(nil)
        window = w
    }

    /// Opens the unit's own window: its maker's panel when it has one, a plain one with its knobs otherwise.
    func openWindow() {
        if let window { window.makeKeyAndOrderFront(nil); return }
        if let vst {
            let holder = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 320))
            show(holder, size: holder.frame.size, resizable: false)
            var width: Int32 = 0, height: Int32 = 0
            if vst3_open_view(vst, Unmanaged.passUnretained(holder).toOpaque(), &width, &height) == 1 {
                if width > 50, height > 50 { window?.setContentSize(NSSize(width: Int(width), height: Int(height))); window?.center() }
            } else {
                let plain = PluginPlainPanel.view(for: self)
                window?.contentView = plain
                window?.setContentSize(plain.fittingSize)
                window?.center()
            }
            return
        }
        guard let av, let au else { return }
        av.auAudioUnit.requestViewController { [weak self] controller in
            DispatchQueue.main.async {
                guard let self else { return }
                let view: NSView = controller?.view ?? AUGenericView(audioUnit: au)
                self.show(view, size: view.frame.size.width > 50 ? view.frame.size : NSSize(width: 480, height: 320), resizable: true)
            }
        }
    }

    /// For the tests: the size of the open plug-in window's inside, and how many views sit in it.
    var panel: (size: NSSize, views: Int)? { window?.contentView.map { ($0.frame.size, $0.subviews.count) } }

    func closeWindow() {
        if let vst { vst3_close_view(vst) }
        window?.close(); window = nil
    }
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
