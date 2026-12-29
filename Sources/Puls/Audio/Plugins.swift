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
        let keep = !Host.testing
        _ = args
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
/// Sampled sounds that are already on this Mac, played by Apple's own sampler: the 128 instruments of the
/// sound bank that comes with macOS (a violin, pianos, flutes...), and GarageBand's or Logic's sampler
/// instruments when they are installed. Nothing is downloaded. A sound is known by a short id:
/// "gm:40" is instrument 40 of the bank, "file:/path/Piano.exs" a sampler instrument file.
enum ReadySounds {
    static let bank = "/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls"
    static var available: Bool { FileManager.default.fileExists(atPath: bank) }

    /// The bank's instruments in their standard order, eight to a family.
    static let families = ["Piano", "Tuned percussion", "Organ", "Guitar", "Bass", "Strings", "Ensemble", "Brass",
                           "Reed", "Pipe", "Synth lead", "Synth pad", "Synth effects", "World", "Percussive", "Sound effects"]
    static let names = [
        "Grand Piano", "Bright Piano", "Electric Grand", "Honky-tonk Piano", "Electric Piano 1", "Electric Piano 2", "Harpsichord", "Clavinet",
        "Celesta", "Glockenspiel", "Music Box", "Vibraphone", "Marimba", "Xylophone", "Tubular Bells", "Dulcimer",
        "Drawbar Organ", "Percussive Organ", "Rock Organ", "Church Organ", "Reed Organ", "Accordion", "Harmonica", "Tango Accordion",
        "Nylon Guitar", "Steel Guitar", "Jazz Guitar", "Clean Guitar", "Muted Guitar", "Overdriven Guitar", "Distortion Guitar", "Guitar Harmonics",
        "Acoustic Bass", "Finger Bass", "Pick Bass", "Fretless Bass", "Slap Bass 1", "Slap Bass 2", "Synth Bass 1", "Synth Bass 2",
        "Violin", "Viola", "Cello", "Contrabass", "Tremolo Strings", "Pizzicato Strings", "Harp", "Timpani",
        "String Ensemble 1", "String Ensemble 2", "Synth Strings 1", "Synth Strings 2", "Choir Aahs", "Voice Oohs", "Synth Voice", "Orchestra Hit",
        "Trumpet", "Trombone", "Tuba", "Muted Trumpet", "French Horn", "Brass Section", "Synth Brass 1", "Synth Brass 2",
        "Soprano Sax", "Alto Sax", "Tenor Sax", "Baritone Sax", "Oboe", "English Horn", "Bassoon", "Clarinet",
        "Piccolo", "Flute", "Recorder", "Pan Flute", "Blown Bottle", "Shakuhachi", "Whistle", "Ocarina",
        "Square Lead", "Saw Lead", "Calliope Lead", "Chiff Lead", "Charang Lead", "Voice Lead", "Fifths Lead", "Bass and Lead",
        "New Age Pad", "Warm Pad", "Polysynth Pad", "Choir Pad", "Bowed Pad", "Metallic Pad", "Halo Pad", "Sweep Pad",
        "Rain", "Soundtrack", "Crystal", "Atmosphere", "Brightness", "Goblins", "Echoes", "Sci-fi",
        "Sitar", "Banjo", "Shamisen", "Koto", "Kalimba", "Bagpipe", "Fiddle", "Shanai",
        "Tinkle Bell", "Agogo", "Steel Drums", "Woodblock", "Taiko Drum", "Melodic Tom", "Synth Drum", "Reverse Cymbal",
        "Guitar Fret Noise", "Breath Noise", "Seashore", "Bird Tweet", "Telephone Ring", "Helicopter", "Applause", "Gunshot",
    ]
    /// The ones most people reach for first.
    static let favourites = [40, 41, 42, 48, 45, 46, 0, 4, 19, 24, 73, 71, 56, 52, 104, 110]

    /// GarageBand's and Logic's sampler instruments on this Mac, by name: the ones Apple's sampler can
    /// actually play (some of GarageBand's, its pianos among them, are packed in a way it cannot read).
    /// Trying them takes a moment, so `warm` does it once in the background as the app starts.
    static let files: [(name: String, path: String)] = {
        let l = UnsafeMutablePointer<Float>.allocate(capacity: 512), r = UnsafeMutablePointer<Float>.allocate(capacity: 512)
        defer { l.deallocate(); r.deallocate() }
        return listed.filter { file in
            guard let unit = unit("file:" + file.path, sampleRate: 48_000) else { return false }
            var peak: Float = 0
            for note in [45, 60, 72] as [UInt8] { unit.note(note, velocity: 110, offset: 0) }
            for _ in 0..<24 {
                unit.generate(l, r, 512)
                for i in 0..<512 { peak = max(peak, abs(l[i]), abs(r[i])) }
                if peak > 0.003 { return true }
            }
            return false
        }
    }()

    static func warm() { DispatchQueue.global(qos: .utility).async { _ = files } }

    private static let listed: [(name: String, path: String)] = {
        var found: [(String, String)] = []
        for root in ["/Library/Application Support/Logic/Sampler Instruments", "/Library/Application Support/GarageBand/Instrument Library/Sampler/Sampler Instruments"] {
            guard let walker = FileManager.default.enumerator(atPath: root) else { continue }
            for case let item as String in walker where item.hasSuffix(".exs") && found.count < 400 {
                found.append((((item as NSString).lastPathComponent as NSString).deletingPathExtension, root + "/" + item))
            }
        }
        return found.sorted { $0.0.localizedStandardCompare($1.0) == .orderedAscending }
    }()

    /// The name a person sees for a sound id.
    static func title(_ id: String) -> String {
        if id.hasPrefix("gm:"), let n = Int(id.dropFirst(3)), n >= 0, n < names.count { return names[n] }
        if id.hasPrefix("file:") { return ((String(id.dropFirst(5)) as NSString).lastPathComponent as NSString).deletingPathExtension }
        return id
    }

    /// The sound a file means by a plain name: 'violin', 'Grand Piano', 'String Ensemble' (a GarageBand one wins over the bank's).
    static func find(_ name: String) -> String? {
        let wanted = name.lowercased().trimmingCharacters(in: .whitespaces)
        if wanted.hasPrefix("gm:") || wanted.hasPrefix("file:") { return name }
        if let f = files.first(where: { $0.name.lowercased() == wanted }) { return "file:" + f.path }
        if wanted == "piano" { return files.first { $0.name.lowercased().contains("grand piano") }.map { "file:" + $0.path } ?? "gm:0" }
        if wanted == "strings" { return files.first { $0.name.lowercased().contains("string ensemble") }.map { "file:" + $0.path } ?? "gm:48" }
        if let i = names.firstIndex(where: { $0.lowercased() == wanted }) { return "gm:\(i)" }
        if let i = names.firstIndex(where: { $0.lowercased().contains(wanted) }) { return "gm:\(i)" }
        return nil
    }

    static let samplerInfo: PluginInfo? = {
        let d = AudioComponentDescription(componentType: kAudioUnitType_MusicDevice, componentSubType: kAudioUnitSubType_Sampler,
                                          componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
        return AVAudioUnitComponentManager.shared().components(matching: d).first.map { PluginInfo($0) }
    }()

    /// Apple's sampler with a sound in it, ready to play. Opened at once, on the thread that asks.
    static func unit(_ id: String, sampleRate: Double) -> PluginUnit? {
        // One sampler is made at a time, start to finish (see `PluginUnit.lifecycle`).
        PluginUnit.lifecycle.lock(); defer { PluginUnit.lifecycle.unlock() }
        guard let info = samplerInfo, let unit = try? PluginUnit(av: AVAudioUnitSampler(), info: info, sampleRate: sampleRate) else { return nil }
        unit.gain = 6
        return unit.setSound(id) ? unit : nil
    }
}

final class PluginUnit {
    static let maxFrames = 4096
    /// The tempo plug-ins are told, set by the mixer each block.
    static var tempo: Double = 120

    let info: PluginInfo
    // An Audio Unit, driven through the plain Audio Unit calls: they work the same for every
    // unit, old or new, and need nothing connected around it.
    /// Let go inside `deinit`, under the lifecycle lock: its own teardown disposes the Audio Unit.
    private var av: AVAudioUnit?
    private let au: AudioUnit?
    // A VST3, behind the C face in CVST3.
    private let vst: OpaquePointer?
    private let out: UnsafeMutableAudioBufferListPointer
    fileprivate let scratchL: UnsafeMutablePointer<Float>, scratchR: UnsafeMutablePointer<Float>
    private var sampleTime: Float64 = 0
    private var window: NSWindow?
    private var sizeWatch: NSObjectProtocol?
    private var askWatch: NSKeyValueObservation?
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

    /// Audio Units are started and shut down one at a time. CoreAudio aborts the process when one is
    /// initialised on a thread while another is being torn down on a different one, which is what happens
    /// when the session puts a sampled sound back while the GarageBand sounds are tried and let go in
    /// the background.
    static let lifecycle = NSRecursiveLock()

    deinit {
        watch(nil)
        window?.close()
        PluginUnit.lifecycle.lock(); defer { PluginUnit.lifecycle.unlock() }
        if let au, ready { AudioUnitUninitialize(au) }
        av = nil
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
        PluginUnit.lifecycle.lock(); defer { PluginUnit.lifecycle.unlock() }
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
        if gain != 1 { for i in 0..<n { l[i] *= gain; r[i] *= gain } }
    }

    /// A note for the instrument, a number of samples into the next block. Velocity 0 lets the note go.
    func note(_ note: UInt8, velocity: UInt8, offset: Int) {
        if let vst { vst3_note(vst, Int32(note), Int32(velocity), Int32(max(0, offset))); return }
        if let au { MusicDeviceMIDIEvent(au, velocity > 0 ? 0x90 : 0x80, UInt32(note), UInt32(velocity), UInt32(max(0, offset))) }
    }

    /// The pitch wheel, -1...1: a string pushed or slid. How far it goes is the instrument's own setting,
    /// two semitones on most.
    func bend(_ value: Float, offset: Int) {
        if let vst { vst3_bend(vst, value, Int32(max(0, offset))); return }
        let wheel = UInt32(min(16_383, max(0, Int((value * 8192).rounded()) + 8192)))
        if let au { MusicDeviceMIDIEvent(au, 0xE0, wheel & 0x7F, wheel >> 7, UInt32(max(0, offset))) }
    }

    /// The ready sound in Apple's sampler (see `ReadySounds`), if this unit is playing one.
    private(set) var sound: String?
    /// How much louder an instrument is made on its way out. Apple's sampler plays far quieter than the
    /// synth it stands in for; its ready sounds are brought up to sit beside the other instruments.
    var gain: Float = 1

    /// Puts a ready sound into Apple's sampler. Answers whether the sampler took it.
    @discardableResult
    func setSound(_ id: String) -> Bool {
        guard let au, info.subtype == kAudioUnitSubType_Sampler else { return false }
        let gm = id.hasPrefix("gm:")
        let path = gm ? ReadySounds.bank : String(id.dropFirst(5))
        guard gm || id.hasPrefix("file:"), FileManager.default.fileExists(atPath: path) else { return false }
        let url = URL(fileURLWithPath: path) as CFURL
        var data = AUSamplerInstrumentData(fileURL: Unmanaged.passUnretained(url),
                                           instrumentType: UInt8(gm ? kInstrumentType_DLSPreset : kInstrumentType_EXS24),
                                           bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB), bankLSB: UInt8(kAUSampler_DefaultBankLSB),
                                           presetID: UInt8(gm ? min(127, max(0, Int(id.dropFirst(3)) ?? 0)) : 0))
        let status = AudioUnitSetProperty(au, kAUSamplerProperty_LoadInstrument, kAudioUnitScope_Global, 0, &data, UInt32(MemoryLayout<AUSamplerInstrumentData>.size))
        if status == noErr { sound = id }
        return status == noErr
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

    // MARK: What a performance keeps of a plug-in

    /// Which plug-in this is: a move recorded on one means nothing to another.
    var ident: String { info.format == .vst3 ? "vst3 " + info.uid : "au \(info.type) \(info.subtype) \(info.manufacturer)" }
    private var watcher: AUEventListenerRef?
    private var told: ((UInt32, Float) -> Void)?

    /// The settings the plug-in lets its host turn. What it keeps to itself (a page, a loaded sound) is not among them.
    var turnable: [UInt32] {
        if let vst {
            return (0..<min(4000, vst3_param_count(vst))).compactMap { i in
                var id: UInt32 = 0
                var name = [CChar](repeating: 0, count: 8)
                return vst3_param_info(vst, i, &id, &name, 8) == 1 ? id : nil
            }
        }
        guard let au else { return [] }
        var size: UInt32 = 0
        guard AudioUnitGetPropertyInfo(au, kAudioUnitProperty_ParameterList, kAudioUnitScope_Global, 0, &size, nil) == noErr, size > 0 else { return [] }
        var ids = [AudioUnitParameterID](repeating: 0, count: Int(size) / MemoryLayout<AudioUnitParameterID>.size)
        guard AudioUnitGetProperty(au, kAudioUnitProperty_ParameterList, kAudioUnitScope_Global, 0, &ids, &size) == noErr else { return [] }
        return ids.prefix(4000).filter { id in
            var info = AudioUnitParameterInfo(), size = UInt32(MemoryLayout<AudioUnitParameterInfo>.size)
            guard AudioUnitGetProperty(au, kAudioUnitProperty_ParameterInfo, kAudioUnitScope_Global, id, &info, &size) == noErr else { return false }
            if info.flags.contains(.flag_CFNameRelease) { info.cfNameString?.release() }
            return info.flags.contains(.flag_IsWritable) && !info.flags.contains(.flag_MeterReadOnly)
        }
    }

    func setting(_ id: UInt32) -> Float {
        if vst != nil { return Float(parameter(id)) }
        var v: Float = 0
        if let au { AudioUnitGetParameter(au, id, kAudioUnitScope_Global, 0, &v) }
        return v
    }

    /// Turns one, and lets the plug-in's own panel know.
    func turn(_ id: UInt32, _ value: Float) {
        if vst != nil { setParameter(id, Double(value)); return }
        guard let au else { return }
        var p = AudioUnitParameter(mAudioUnit: au, mParameterID: id, mScope: kAudioUnitScope_Global, mElement: 0)
        AUParameterSet(nil, nil, &p, value, 0)
    }

    /// Tells of every setting turned from now on, on the main thread. Nil ends it.
    func watch(_ told: ((UInt32, Float) -> Void)?) {
        if let watcher { AUListenerDispose(watcher) }
        watcher = nil
        self.told = told
        if let vst {
            vst3_watch(vst, told == nil ? nil : Unmanaged.passUnretained(self).toOpaque(), told == nil ? nil : { context, id, value in
                guard let context else { return }
                let unit = Unmanaged<PluginUnit>.fromOpaque(context).takeUnretainedValue()
                if Thread.isMainThread { unit.told?(id, Float(value)) } else { DispatchQueue.main.async { [weak unit] in unit?.told?(id, Float(value)) } }
            })
            return
        }
        guard told != nil, let au else { return }
        var ref: AUEventListenerRef?
        AUEventListenerCreate({ context, _, event, _, value in
            guard let context, event.pointee.mEventType == .parameterValueChange else { return }
            Unmanaged<PluginUnit>.fromOpaque(context).takeUnretainedValue().told?(event.pointee.mArgument.mParameter.mParameterID, value)
        }, Unmanaged.passUnretained(self).toOpaque(), CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue, 0.01, 0.005, &ref)
        guard let ref else { return }
        for id in turnable {
            var e = AudioUnitEvent()
            e.mEventType = .parameterValueChange
            e.mArgument.mParameter = AudioUnitParameter(mAudioUnit: au, mParameterID: id, mScope: kAudioUnitScope_Global, mElement: 0)
            AUEventListenerAddEventType(ref, Unmanaged.passUnretained(self).toOpaque(), &e)
        }
        watcher = ref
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
                // The size the plug-in asks for; some (Kontakt) only say it through the controller, and many
                // change it afterwards (another page, a bigger skin). The window follows the view, so a large
                // panel is never shown cut off.
                let asked = controller?.preferredContentSize ?? .zero
                if ProcessInfo.processInfo.environment["PULS_PANEL"] != nil {
                    FileHandle.standardError.write("PANEL \(self.info.name): frame \(view.frame.size) fitting \(view.fittingSize) asked \(asked) mask \(view.autoresizingMask.rawValue) subviews \(view.subviews.map { $0.frame.size })\n".data(using: .utf8)!)
                }
                let size = asked.width > 50 ? asked : (view.frame.size.width > 50 ? view.frame.size : NSSize(width: 480, height: 320))
                view.setFrameSize(size)
                self.show(view, size: size, resizable: true)
                view.postsFrameChangedNotifications = true
                self.sizeWatch = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: view, queue: .main) { [weak self, weak view] _ in
                    guard let window = self?.window, let view, view.frame.width > 50, view.frame.height > 50 else { return }
                    let now = window.contentRect(forFrameRect: window.frame).size
                    if abs(now.width - view.frame.width) > 1 || abs(now.height - view.frame.height) > 1 { window.setContentSize(view.frame.size) }
                }
                if let controller {
                    self.askWatch = controller.observe(\.preferredContentSize, options: [.new]) { [weak self] c, _ in
                        DispatchQueue.main.async {
                            let want = c.preferredContentSize
                            if want.width > 50, want.height > 50 { self?.window?.setContentSize(want) }
                        }
                    }
                }
            }
        }
    }

    /// For the tests: the size of the open plug-in window's inside, and how many views sit in it.
    var panel: (size: NSSize, views: Int)? { window?.contentView.map { ($0.frame.size, $0.subviews.count) } }

    func closeWindow() {
        if let vst { vst3_close_view(vst) }
        if let sizeWatch { NotificationCenter.default.removeObserver(sizeWatch) }
        sizeWatch = nil; askWatch = nil
        window?.close(); window = nil
    }
}

/// The insert effects of the mixer: one on every out and one on the master. The audio thread reads
/// them under a lock it only tries for, so swapping one in never stalls the sound. (An instrument's
/// plug-in lives with the instrument, in the mixer.)
final class PluginRack {
    static let masterInsert = Mixer.maxOuts
    static let insertCount = Mixer.maxOuts + 1
    private var lock = os_unfair_lock_s()
    private var inserts = [PluginUnit?](repeating: nil, count: PluginRack.insertCount)

    func setInsert(_ index: Int, _ unit: PluginUnit?) {
        guard index >= 0, index < PluginRack.insertCount else { return }
        os_unfair_lock_lock(&lock)
        let old = inserts[index]
        inserts[index] = unit
        os_unfair_lock_unlock(&lock)
        _ = old
    }

    // MARK: Audio thread

    func process(insert index: Int, _ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int) {
        guard os_unfair_lock_trylock(&lock) else { return }
        inserts[index]?.process(l, r, n)
        os_unfair_lock_unlock(&lock)
    }
}
