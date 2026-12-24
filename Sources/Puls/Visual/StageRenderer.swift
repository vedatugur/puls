import Foundation
import MetalKit
import QuartzCore
import Accelerate
import ImageIO
import UniformTypeIdentifiers

/// Draws the stage. One renderer feeds every stage view: the view behind the controls and
/// the full-screen window on a second display show the same picture.
final class StageRenderer: NSObject, MTKViewDelegate {
    static let shared = StageRenderer()

    struct SceneInfo {
        let name: String
        let hint: String
        var error: String?
    }

    let device: MTLDevice?
    private let queue: MTLCommandQueue?
    private var scenePipes: [MTLRenderPipelineState?] = []
    private var compositePipes: [MTLPixelFormat: MTLRenderPipelineState] = [:]
    private var compositeLib: MTLLibrary?
    private(set) var scenes: [SceneInfo] = []
    private var targets: [Int: [MTLTexture]] = [:]
    private var targetSize = (0, 0)
    private var flip = 0
    private var uniformBuf: MTLBuffer?
    private var specTex: MTLTexture?
    private var waveTex: MTLTexture?

    /// The view whose frames advance the scene. Other views only show the result.
    weak var primary: MTKView?
    /// The view behind the controls, which is dimmed while the controls are visible.
    weak var controlView: MTKView?
    var renderScale: CGFloat = 0.6

    private var shown = 0
    private var from = 0
    private var transition: Float = 1
    private var time: Double = 0
    private var lastTime = CACurrentMediaTime()
    private var frame: Float = 0
    private var dimNow: Float = 0.5

    // Audio analysis.
    private let fft = FFT(n: 2048)
    private var samples = [Float](repeating: 0, count: 2048)
    private var mags = [Float](repeating: 0, count: 1024)
    private var bins = [Float](repeating: 0, count: 128)
    private var binRange: [(Int, Int)] = []
    private var bassAvg: Float = 0
    private var kick: Float = 0
    private var lastKick: Double = 0
    private var lastFlash = 0
    private var lastDrumFlash = 0
    private var lastBar = -1
    private var half16 = [UInt16](repeating: 0, count: 512)

    static let uniformCount = 7 + 12 + 16 + 16 + 16

    override init() {
        device = MTLCreateSystemDefaultDevice()
        queue = device?.makeCommandQueue()
        super.init()
        guard let device else { return }
        uniformBuf = device.makeBuffer(length: StageRenderer.uniformCount * 16, options: .storageModeShared)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r16Float, width: 128, height: 1, mipmapped: false)
        specTex = device.makeTexture(descriptor: d)
        d.width = 512
        waveTex = device.makeTexture(descriptor: d)
        compositeLib = try? device.makeLibrary(source: Shaders.composite, options: nil)
        loadScenes()
    }

    // MARK: Scenes

    /// Compiles the built-in scenes and any `.metal` files in the user's Scenes folder.
    func loadScenes() {
        guard let device else { return }
        var sources: [(String, String, String)] = [
            ("NEON", "Lasers and neon light", Shaders.neon),
            ("FLOW", "Flowing ink", Shaders.flow),
            ("GEO", "One-colour geometry", Shaders.geo),
        ]
        let folder = Store().scenesFolder
        if let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
            for f in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where f.pathExtension == "metal" {
                if let text = try? String(contentsOf: f, encoding: .utf8) {
                    sources.append((f.deletingPathExtension().lastPathComponent.uppercased(), "Your scene", text))
                }
            }
        }
        var pipes: [MTLRenderPipelineState?] = []
        var infos: [SceneInfo] = []
        for (name, hint, body) in sources {
            var info = SceneInfo(name: name, hint: hint, error: nil)
            do {
                let lib = try device.makeLibrary(source: Shaders.header + "\n" + body + "\n" + Shaders.footer, options: nil)
                let desc = MTLRenderPipelineDescriptor()
                desc.vertexFunction = lib.makeFunction(name: "vmain")
                desc.fragmentFunction = lib.makeFunction(name: "fmain")
                desc.colorAttachments[0].pixelFormat = .rgba16Float
                pipes.append(try device.makeRenderPipelineState(descriptor: desc))
            } catch {
                info.error = error.localizedDescription
                pipes.append(nil)
            }
            infos.append(info)
        }
        scenePipes = pipes
        scenes = infos
        targets.removeAll()
    }

    func openScenesFolder() {
        let folder = Store().scenesFolder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let example = folder.appendingPathComponent("ornek.metal")
        if !FileManager.default.fileExists(atPath: example.path) {
            try? Shaders.template.write(to: example, atomically: true, encoding: .utf8)
        }
        NSWorkspace.shared.open(folder)
    }

    private func compositePipe(_ format: MTLPixelFormat) -> MTLRenderPipelineState? {
        if let p = compositePipes[format] { return p }
        guard let device, let lib = compositeLib else { return nil }
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = lib.makeFunction(name: "cvert")
        desc.fragmentFunction = lib.makeFunction(name: "cfrag")
        desc.colorAttachments[0].pixelFormat = format
        let p = try? device.makeRenderPipelineState(descriptor: desc)
        compositePipes[format] = p
        return p
    }

    private func sceneTargets(_ index: Int, _ cmd: MTLCommandBuffer) -> [MTLTexture]? {
        if let t = targets[index] { return t }
        guard let device, targetSize.0 > 0 else { return nil }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: targetSize.0, height: targetSize.1, mipmapped: true)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .private
        var pair: [MTLTexture] = []
        for _ in 0..<2 {
            guard let tex = device.makeTexture(descriptor: d) else { return nil }
            let rp = MTLRenderPassDescriptor()
            rp.colorAttachments[0].texture = tex
            rp.colorAttachments[0].loadAction = .clear
            rp.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
            rp.colorAttachments[0].storeAction = .store
            cmd.makeRenderCommandEncoder(descriptor: rp)?.endEncoding()
            cmd.makeBlitCommandEncoder().map { $0.generateMipmaps(for: tex); $0.endEncoding() }
            pair.append(tex)
        }
        targets[index] = pair
        return pair
    }

    // MARK: Listening

    private func listen(dt: Float) {
        let app = AppModel.shared
        let mixer = app.mixer
        let ring = mixer.scope
        let end = ring.written
        for i in 0..<2048 {
            let idx = (end - 2048 + i) & ring.mask
            samples[i] = (ring.l[idx] + ring.r[idx]) * 0.5
        }
        samples.withUnsafeBufferPointer { ip in mags.withUnsafeMutableBufferPointer { op in fft.magnitudes(ip.baseAddress!, op.baseAddress!) } }
        let sr = mixer.sr
        if binRange.isEmpty {
            for b in 0..<128 {
                let f0 = 30 * pow(16000.0 / 30.0, Double(b) / 128), f1 = 30 * pow(16000.0 / 30.0, Double(b + 1) / 128)
                let k0 = max(1, Int(f0 / sr * 2048)), k1 = max(k0 + 1, Int(f1 / sr * 2048))
                binRange.append((k0, min(1023, k1)))
            }
        }
        var bass: Float = 0, mid: Float = 0, high: Float = 0
        for b in 0..<128 {
            var m: Float = 0
            for k in binRange[b].0..<max(binRange[b].0 + 1, binRange[b].1) { m = max(m, mags[min(1023, k)]) }
            let v = min(1, max(0, (linToDb(m) + 66) / 60))
            bins[b] = v > bins[b] ? v : bins[b] + (v - bins[b]) * min(1, dt * 9)
            if b < 30 { bass += bins[b] } else if b < 86 { mid += bins[b] } else { high += bins[b] }
        }
        var raw: Float = 0
        let kickTop = max(3, Int(130 / sr * 2048))
        for k in 1...kickTop { raw += mags[k] }
        let now = CACurrentMediaTime()
        if raw > bassAvg * 1.6 + 0.01 && now - lastKick > 0.13 { kick = 1; lastKick = now }
        bassAvg += (raw - bassAvg) * min(1, dt * 3)
        kick *= expf(-dt / 0.16)

        var f = VisualBus.shared.features
        f.bass = bass / 30; f.mid = mid / 56; f.high = min(1, high / 42 * 1.4)
        f.level = min(1, max(mixer.masterPeakL, mixer.masterPeakR))
        f.kick = kick
        let clock = mixer.clock
        f.beat = Float(clock.beat - clock.beat.rounded(.down))
        let bar = clock.beat / 4
        f.bar = Float(bar - bar.rounded(.down))
        f.bpm = clock.bpm
        f.beatCount = Float(Int(clock.beat.rounded(.down)) & 1023)
        f.chA = min(1, mixer.strips[0].peak); f.chB = min(1, mixer.strips[1].peak)
        f.chSynth = min(1, max(mixer.strips[2].peak, mixer.strips[4].peak)); f.chInput = min(1, mixer.strips[3].peak)
        VisualBus.shared.features = f

        // Notes the synth actually started (the arpeggiator's included), and the ones that ended.
        let synth = mixer.synth
        let count = synth.flashCount
        if count - lastFlash > 32 { lastFlash = count - 32 }
        while lastFlash < count {
            let v = synth.flashes[lastFlash & 63]
            VisualBus.shared.noteOn(Int(v & 0xFF), velocity: Float((v >> 8) & 0x7F) / 127)
            lastFlash += 1
        }
        for n in VisualBus.shared.heldNotes() where !synth.isNoteActive(n) { VisualBus.shared.noteOff(n) }

        // Drum hits the sequencer or a script played light the pad they belong to.
        let drums = mixer.drums
        let drumCount = drums.flashCount
        if drumCount - lastDrumFlash > 32 { lastDrumFlash = drumCount - 32 }
        while lastDrumFlash < drumCount {
            let v = drums.flashes[lastDrumFlash & 63]
            lastDrumFlash += 1
            guard v & (1 << 16) == 0 else { continue }
            let pad = Int(v & 0xFF)
            guard pad < app.pads.triggers.count else { continue }
            VisualBus.shared.hit(frame: app.pads.triggers[pad].frame, hue: [0.02, 0.13, 0.33, 0.55][DrumKit.family(pad)],
                                 strength: 0.35 + 0.65 * Float((v >> 8) & 0x7F) / 127)
        }

        // Change scene on its own every few bars, when asked to.
        let stage = app.stage
        let barIndex = Int(bar.rounded(.down))
        if stage.autoBars > 0, barIndex != lastBar, barIndex % stage.autoBars == 0, lastBar >= 0, mixer.masterDeck >= 0 {
            stage.scene = (stage.scene + 1) % max(1, scenes.count)
        }
        lastBar = barIndex

        upload(bins, to: specTex, count: 128)
        var wave = [Float](repeating: 0, count: 512)
        for i in 0..<512 { wave[i] = samples[i * 4] }
        upload(wave, to: waveTex, count: 512)
    }

    private func upload(_ values: [Float], to tex: MTLTexture?, count: Int) {
        guard let tex else { return }
        // To half floats through Accelerate: Swift has no Float16 on an Intel Mac.
        values.withUnsafeBytes { from in
            half16.withUnsafeMutableBytes { to in
                var a = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: from.baseAddress!), height: 1, width: vImagePixelCount(count), rowBytes: count * 4)
                var b = vImage_Buffer(data: to.baseAddress!, height: 1, width: vImagePixelCount(count), rowBytes: count * 2)
                vImageConvert_PlanarFtoPlanar16F(&a, &b, 0)
            }
        }
        half16.withUnsafeBytes { raw in
            tex.replace(region: MTLRegionMake2D(0, 0, count, 1), mipmapLevel: 0, withBytes: raw.baseAddress!, bytesPerRow: count * 2)
        }
    }

    /// Stands in for the music when rendering stills from the command line.
    private func pretend(at t: Double) {
        var f = VisualBus.Features()
        let beat = t * 124 / 60
        f.beat = Float(beat - beat.rounded(.down))
        f.bar = Float(beat / 4 - (beat / 4).rounded(.down))
        f.beatCount = Float(Int(beat))
        f.kick = expf(-f.beat * 3.2)
        f.bass = 0.35 + 0.5 * f.kick
        f.mid = 0.45 + 0.2 * Float(sin(t * 2.1))
        f.high = 0.4 + 0.3 * Float(sin(t * 5.3) * 0.5 + 0.5)
        f.level = 0.75
        f.chA = 0.7; f.chB = 0.4; f.chSynth = 0.5
        VisualBus.shared.features = f
        var spec = [Float](repeating: 0, count: 128), wave = [Float](repeating: 0, count: 512)
        for b in 0..<128 {
            let x = Float(b) / 128
            spec[b] = max(0, (0.85 - x * 0.6) * (0.6 + 0.4 * sinf(x * 23 + Float(t) * 3)) + (b < 14 ? f.kick * 0.3 : 0))
        }
        for i in 0..<512 {
            let x = Float(i) / 512
            wave[i] = sinf(x * 40 + Float(t) * 8) * 0.4 * (0.4 + f.kick) + sinf(x * 190) * 0.15
        }
        upload(spec, to: specTex, count: 128)
        upload(wave, to: waveTex, count: 512)
    }

    // MARK: Frame

    private func writeUniforms(dt: Float) {
        guard let buf = uniformBuf else { return }
        let p = buf.contents().bindMemory(to: SIMD4<Float>.self, capacity: StageRenderer.uniformCount)
        let f = VisualBus.shared.features
        let app = AppModel.shared
        let m = app.stage.macroValues()
        let reduced: Float = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 1 : 0
        p[0] = SIMD4(Float(targetSize.0), Float(targetSize.1), Float(time), dt)
        p[1] = SIMD4(f.bass, f.mid, f.high, f.level)
        p[2] = SIMD4(f.beat, f.bar, f.bpm, f.kick)
        p[3] = SIMD4(f.chA, f.chB, f.chSynth, f.chInput)
        p[4] = SIMD4(app.crossfader.value, f.beatCount, frame, reduced)
        p[5] = SIMD4(m[0], m[1], m[2], m[3])
        p[6] = SIMD4(m[4], m[5], m[6], m[7])
        VisualBus.shared.fill(spots: p + 7, ripA: p + 19, ripB: p + 35, notes: p + 51)
    }

    private func renderScene(_ index: Int, _ cmd: MTLCommandBuffer) {
        guard index < scenePipes.count, let pipe = scenePipes[index], let pair = sceneTargets(index, cmd) else { return }
        let write = pair[flip], read = pair[1 - flip]
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = write
        rp.colorAttachments[0].loadAction = .dontCare
        rp.colorAttachments[0].storeAction = .store
        guard let enc = cmd.makeRenderCommandEncoder(descriptor: rp) else { return }
        enc.setRenderPipelineState(pipe)
        enc.setFragmentBuffer(uniformBuf, offset: 0, index: 0)
        enc.setFragmentTexture(read, index: 0)
        enc.setFragmentTexture(specTex, index: 1)
        enc.setFragmentTexture(waveTex, index: 2)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        if let blit = cmd.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: write)
            blit.endEncoding()
        }
    }

    /// Advances the stage by one frame.
    private func step(dt: Float, width: Int, height: Int, live: Bool, _ cmd: MTLCommandBuffer) {
        if (width, height) != targetSize {
            targetSize = (width, height)
            targets.removeAll()
        }
        time += Double(dt)
        frame += 1
        if live { listen(dt: dt) } else { pretend(at: time) }
        let want = min(max(0, AppModel.shared.stage.scene), max(0, scenes.count - 1))
        if want != shown {
            from = shown
            shown = want
            transition = 0
        }
        if transition < 1 {
            transition = min(1, transition + dt / 0.9)
            // Once a scene has fully taken over, let go of the other scenes' frames.
            if transition >= 1 { for key in targets.keys where key != shown { targets[key] = nil } }
        }
        writeUniforms(dt: dt)
        flip = 1 - flip
        renderScene(shown, cmd)
        if transition < 1 { renderScene(from, cmd) }
    }

    private func composite(to rp: MTLRenderPassDescriptor, format: MTLPixelFormat, aspect: Double, dim: Float, _ cmd: MTLCommandBuffer) {
        guard let pipe = compositePipe(format), let enc = cmd.makeRenderCommandEncoder(descriptor: rp) else { return }
        defer { enc.endEncoding() }
        guard let a = targets[transition < 1 ? from : shown]?[flip] else { return }
        let b = targets[shown]?[flip] ?? a
        let sceneAspect = Double(targetSize.0) / Double(max(1, targetSize.1))
        // Fill the view: crop whichever axis is too long.
        let sx = Float(aspect < sceneAspect ? aspect / sceneAspect : 1)
        let sy = Float(aspect < sceneAspect ? 1 : sceneAspect / aspect)
        let app = AppModel.shared
        let f = VisualBus.shared.features
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        var u: [SIMD4<Float>] = [
            SIMD4(transition < 1 ? transition * transition * (3 - 2 * transition) : 0, dim, 0.7 + app.stage.bright.value * 1.6, 0.9),
            SIMD4(reduced ? 0 : f.kick, Float(time), sx, sy),
        ]
        enc.setRenderPipelineState(pipe)
        enc.setFragmentBytes(&u, length: 32, index: 0)
        enc.setFragmentTexture(a, index: 0)
        enc.setFragmentTexture(b, index: 1)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let queue, let drawable = view.currentDrawable, let rp = view.currentRenderPassDescriptor,
              let cmd = queue.makeCommandBuffer() else { return }
        let size = view.drawableSize
        guard size.width > 8, size.height > 8 else { return }
        let lead = primary ?? view
        if view === lead {
            let now = CACurrentMediaTime()
            let dt = Float(min(0.05, max(0.001, now - lastTime)))
            lastTime = now
            // Behind the controls a softer picture is enough; on its own the stage gets full detail,
            // capped so a 5K display does not cost more than it shows.
            let alone = view !== controlView || !AppModel.shared.stage.uiVisible
            let scale = alone ? min(1, 2560 / size.width) : renderScale * (view.window?.backingScaleFactor == 1 ? 1.4 : 1)
            let w = max(64, Int(size.width * min(1, scale))), h = max(64, Int(size.height * min(1, scale)))
            step(dt: dt, width: w, height: h, live: true, cmd)
            // The controls fade the stage behind them; with the controls hidden it runs at full strength.
            let stage = AppModel.shared.stage
            let target: Float = stage.uiVisible ? 0.12 + stage.dim.value * 0.75 : 1
            dimNow += (target - dimNow) * min(1, dt * 6)
        }
        let dim: Float = view === controlView ? dimNow : 1
        composite(to: rp, format: view.colorPixelFormat, aspect: Double(size.width / size.height), dim: dim, cmd)
        cmd.present(drawable)
        cmd.commit()
    }

    // MARK: Stills

    /// Renders each scene for a few seconds with pretend music and controls, and saves a PNG.
    /// Used from the command line to look at scenes without opening the app.
    func renderStills(to dir: URL, width: Int = 1512, height: Int = 945, seconds: Double = 4) -> [String] {
        guard let device, let queue else { return ["No Metal"] }
        var out: [String] = []
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        #if arch(x86_64)
        d.storageMode = .managed      // an Intel Mac's graphics card has memory of its own
        #else
        d.storageMode = .shared
        #endif
        guard let final = device.makeTexture(descriptor: d) else { return ["no texture"] }
        let bus = VisualBus.shared
        bus.windowSize = CGSize(width: width, height: height)
        bus.keyboardFrame = CGRect(x: 20, y: Double(height) - 130, width: Double(width) * 0.42, height: 120)
        for (i, info) in scenes.enumerated() {
            if let e = info.error { out.append("\(info.name): DID NOT COMPILE\n\(e)"); continue }
            AppModel.shared.stage.scene = i
            shown = i; from = i; transition = 1; time = 0
            let frames = Int(seconds * 60)
            for fr in 0..<frames {
                let t = Double(fr) / 60
                // Pretend performance: a filter sweep on deck A, a button now and then, a few notes.
                if fr % 2 == 0 {
                    bus.touch(id: "demo.filter", frame: CGRect(x: 640, y: 300, width: 44, height: 44), hue: 0.52, delta: 0.01, value: Float(t / seconds))
                }
                if fr > frames / 2, fr % 3 == 0 {
                    bus.touch(id: "demo.xf", frame: CGRect(x: 730 + Double(fr - frames / 2) * 0.8, y: 520, width: 30, height: 20), hue: 0.14, delta: 0.01, value: 0.5)
                }
                if fr % 31 == 5 { bus.hit(frame: CGRect(x: 1100, y: 250, width: 60, height: 30), hue: 0.9, strength: 1) }
                if fr % 29 == 3 { bus.noteOn(48 + (fr / 29 * 5) % 24, velocity: 0.9) }
                if fr % 29 == 20 { for n in bus.heldNotes() { bus.noteOff(n) } }
                guard let cmd = queue.makeCommandBuffer() else { continue }
                step(dt: 1.0 / 60, width: width, height: height, live: false, cmd)
                if fr == frames - 1 {
                    let rp = MTLRenderPassDescriptor()
                    rp.colorAttachments[0].texture = final
                    rp.colorAttachments[0].loadAction = .clear
                    rp.colorAttachments[0].storeAction = .store
                    composite(to: rp, format: .bgra8Unorm, aspect: Double(width) / Double(height), dim: 1, cmd)
                }
                #if arch(x86_64)
                if fr == frames - 1, let blit = cmd.makeBlitCommandEncoder() { blit.synchronize(resource: final); blit.endEncoding() }
                #endif
                cmd.commit()
                if fr == frames - 1 { cmd.waitUntilCompleted() }
                _ = t
            }
            let bytesPerRow = width * 4
            var data = [UInt8](repeating: 0, count: bytesPerRow * height)
            final.getBytes(&data, bytesPerRow: bytesPerRow, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
            let url = dir.appendingPathComponent("scene-\(i + 1)-\(info.name.lowercased()).png")
            let space = CGColorSpaceCreateDeviceRGB()
            let info2 = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            if let provider = CGDataProvider(data: Data(data) as CFData),
               let img = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow,
                                 space: space, bitmapInfo: info2, provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
               let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) {
                CGImageDestinationAddImage(dest, img, nil)
                CGImageDestinationFinalize(dest)
                out.append("\(info.name): \(url.path)")
            } else {
                out.append("\(info.name): could not be saved")
            }
        }
        return out
    }
}
