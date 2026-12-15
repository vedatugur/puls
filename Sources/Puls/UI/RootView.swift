import SwiftUI
import AppKit
import MetalKit

/// A view that shows the stage.
struct StageView: NSViewRepresentable {
    let behindControls: Bool

    static func makeView() -> MTKView {
        let r = StageRenderer.shared
        let v = MTKView(frame: .zero, device: r.device)
        v.colorPixelFormat = .bgra8Unorm
        v.framebufferOnly = true
        v.preferredFramesPerSecond = 60
        v.autoResizeDrawable = true
        v.delegate = r
        return v
    }

    func makeNSView(context: Context) -> MTKView {
        let v = StageView.makeView()
        if behindControls { StageRenderer.shared.controlView = v }
        return v
    }

    func updateNSView(_ nsView: MTKView, context: Context) {}
}

/// The stage on its own, for a projector or a second display.
final class StageWindow: NSObject, NSWindowDelegate {
    static let shared = StageWindow()
    private var window: NSWindow?

    func toggle() {
        if window == nil { open() } else { close() }
    }

    private func open() {
        let main = NSApp.windows.first { $0.isVisible && $0.contentView != nil }
        let other = NSScreen.screens.first { $0 != main?.screen }
        let w: NSWindow
        if let other {
            // A second display is connected: cover it completely.
            w = NSWindow(contentRect: other.frame, styleMask: [.borderless], backing: .buffered, defer: false, screen: other)
            w.setFrame(other.frame, display: true)
            w.level = .normal
            w.collectionBehavior = [.fullScreenAuxiliary, .canJoinAllSpaces]
        } else {
            // One display: open a movable window, ready to drag to a projector when one is plugged in.
            w = NSWindow(contentRect: NSRect(x: 120, y: 120, width: 960, height: 540),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            w.title = "Puls — Sahne"
        }
        w.isReleasedWhenClosed = false
        w.backgroundColor = .black
        w.delegate = self
        let view = StageView.makeView()
        w.contentView = view
        StageRenderer.shared.primary = view
        w.orderFront(nil)
        window = w
        AppModel.shared.stage.stageWindowOpen = true
    }

    private func close() {
        window?.delegate = nil
        window?.close()
        cleanup()
    }

    private func cleanup() {
        StageRenderer.shared.primary = nil
        window = nil
        AppModel.shared.stage.stageWindowOpen = false
    }

    func windowWillClose(_ notification: Notification) { cleanup() }
}

/// The computer keyboard: letters play the synth, a few keys run the decks and the stage.
final class Keys {
    static let shared = Keys()
    private var monitor: Any?

    private static let notes: [UInt16: Int] = [0: 0, 13: 1, 1: 2, 14: 3, 2: 4, 3: 5, 17: 6, 5: 7, 16: 8, 4: 9, 32: 10, 38: 11, 40: 12, 31: 13, 37: 14, 35: 15]
    private static let triggers: [UInt16: String] = [
        18: "deckA.play", 19: "deckA.cue", 20: "deckA.sync", 21: "deckA.loop",
        26: "deckB.play", 28: "deckB.cue", 25: "deckB.sync", 29: "deckB.loop",
        48: "stage.hideUI",
    ]

    func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [unowned self] e in
            self.handle(e) ? nil : e
        }
    }

    private func handle(_ e: NSEvent) -> Bool {
        // In the code tab: ⌘S saves (and updates what is playing), ⌘↩ runs.
        if e.type == .keyDown, e.modifierFlags.intersection([.command, .control, .option]) == .command,
           AppModel.shared.tab == .code, AppModel.shared.stage.uiVisible {
            if e.keyCode == 1 { CodePanel.save(AppModel.shared); return true }
            if e.keyCode == 36 { AppModel.shared.scripts.run(); return true }
        }
        if let responder = NSApp.keyWindow?.firstResponder, responder is NSTextView { return false }
        if !e.modifierFlags.intersection([.command, .control, .option]).isEmpty { return false }
        let app = AppModel.shared
        let down = e.type == .keyDown
        if let semi = Keys.notes[e.keyCode] {
            if !down { app.synth.noteUp(key: Int(e.keyCode)) }
            else if !e.isARepeat { app.synth.noteDown(key: Int(e.keyCode), note: 48 + app.synth.octave * 12 + semi) }
            return true
        }
        if let id = Keys.triggers[e.keyCode], let t = Registry.shared.triggers[id] {
            if !down { t.release() } else if !e.isARepeat { t.press() }
            return true
        }
        guard down else { return [6, 7, 123, 124, 33, 30, 53].contains(e.keyCode) }
        switch e.keyCode {
        case 6: if !e.isARepeat { app.synth.shiftOctave(-1) }
        case 7: if !e.isARepeat { app.synth.shiftOctave(1) }
        case 123: app.crossfader.set(app.crossfader.value - 0.04)
        case 124: app.crossfader.set(app.crossfader.value + 0.04)
        case 33, 30:
            let n = max(1, StageRenderer.shared.scenes.count)
            if !e.isARepeat { app.stage.scene = (app.stage.scene + (e.keyCode == 30 ? 1 : n - 1)) % n }
        case 53:
            guard !app.stage.uiVisible else { return false }
            app.stage.uiVisible = true
        default: return false
        }
        return true
    }
}

struct TopBar: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        HStack(spacing: 10) {
            Color.clear.frame(width: 70)
            Text("PULS").font(.system(size: 15, weight: .heavy, design: .rounded)).tracking(4).foregroundStyle(Theme.text)
            tempo
            Spacer(minLength: 8)
            HStack(spacing: 4) {
                ForEach(app.sceneButtons.indices, id: \.self) { i in
                    Pad(trigger: app.sceneButtons[i], label: StageModel.sceneNames[i]).frame(width: 54)
                }
            }
            .frame(height: 24)
            Pad(trigger: app.showButton, label: app.showButton.isOn ? "■ GÖSTERİ" : "▶ GÖSTERİ", tint: .white).frame(width: 82, height: 24)
                .help("Uygulama iki dakikalık bir parçayı kendi kendine çalar")
            Pad(trigger: app.hideUI, label: "GİZLE").frame(width: 54, height: 24).help("Arayüzü gizle, sahne tam ekran kalsın (Tab)")
            Chip(text: app.stage.stageWindowOpen ? "2. EKRAN AÇIK" : "2. EKRAN", on: app.stage.stageWindowOpen, tint: Zone.stage.color) {
                StageWindow.shared.toggle()
            }
            .frame(height: 24)
            Chip(text: "MIDI ÖĞREN", on: app.midi.learning, tint: .yellow) {
                app.midi.learning.toggle()
                if app.midi.learning { app.tab = .midi }
            }
            .frame(height: 24)
            Pad(trigger: app.record, label: app.recording ? "● KAYIT" : "REC", tint: .red).frame(width: 60, height: 24)
            Circle().fill(app.audioRunning ? Color.green : Color.red).frame(width: 7, height: 7)
                .help(app.audioError.isEmpty ? app.audioSummary : app.audioError)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).fill(Theme.panel))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.stroke, lineWidth: 1))
    }

    private var tempo: some View {
        HStack(spacing: 8) {
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
                let clock = app.mixer.clock
                let master = app.mixer.masterDeck
                let beatInBar = Int(clock.beat.rounded(.down)) & 3
                HStack(spacing: 8) {
                    Text(String(format: "%.1f", clock.bpm)).font(Theme.mono(17, .bold)).foregroundStyle(Theme.text).frame(width: 62, alignment: .trailing)
                    Text("BPM").font(Theme.label(8.5)).foregroundStyle(Theme.faint)
                    HStack(spacing: 4) {
                        ForEach(0..<4, id: \.self) { i in
                            RoundedRectangle(cornerRadius: 2)
                                .fill(i == beatInBar ? (i == 0 ? Color.white : Zone.stage.color) : Color.white.opacity(0.14))
                                .frame(width: 14, height: 8)
                        }
                    }
                    Text(master >= 0 ? "MASTER \(master == 0 ? "A" : "B")" : "SERBEST")
                        .font(Theme.label(8.5)).foregroundStyle(master == 0 ? Zone.deckA.color : (master == 1 ? Zone.deckB.color : Theme.faint))
                        .frame(width: 58, alignment: .leading)
                }
            }
            if !app.decks[0].playing && !app.decks[1].playing {
                HStack(spacing: 3) {
                    Chip(text: "−") { app.setManualBPM(app.manualBPM - 1) }
                    Chip(text: "+") { app.setManualBPM(app.manualBPM + 1) }
                    Chip(text: "TAP") { app.tapTempo() }
                }
                .frame(height: 22)
                .help("Deck çalmıyorken arpej ve efektlerin tempoyu aldığı yer")
            }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var app

    /// The control surface is laid out for at least this width and scaled down to fit a smaller window.
    static let designWidth: CGFloat = 1512

    var body: some View {
        GeometryReader { geo in
            let scale = min(1, geo.size.width / RootView.designWidth)
            let design = CGSize(width: geo.size.width / scale, height: geo.size.height / scale)
            ZStack {
                StageView(behindControls: true)
                if app.stage.uiVisible {
                    surface(design)
                        .frame(width: design.width, height: design.height)
                        .scaleEffect(scale)
                        .frame(width: geo.size.width, height: geo.size.height)
                } else {
                    VStack {
                        Spacer()
                        Text("Tab ya da Esc: arayüzü geri getir").font(Theme.label(10)).foregroundStyle(Color.white.opacity(0.35)).padding(10)
                    }
                }
            }
            .onChange(of: geo.size, initial: true) { _, size in VisualBus.shared.windowSize = size }
        }
        .background(Color.black)
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
        .onAppear { Keys.shared.install() }
    }

    private func surface(_ size: CGSize) -> some View {
        let fxHeight: CGFloat = 104
        let upper = max(400, (size.height - 62) * 0.57)
        return VStack(spacing: 8) {
            TopBar().frame(height: 38)
            HStack(spacing: 8) {
                VStack(spacing: 8) {
                    DeckView(model: app.decks[0])
                    FXUnitView(units: [app.fx[0], app.fx[2]]).frame(height: fxHeight)
                }
                MixerView().frame(width: 426)
                VStack(spacing: 8) {
                    DeckView(model: app.decks[1])
                    FXUnitView(units: [app.fx[1], app.fx[3]]).frame(height: fxHeight)
                }
            }
            .frame(height: upper)
            HStack(spacing: 8) {
                SynthView(synth: app.synth).frame(width: max(830, size.width * 0.55))
                InputView().frame(width: 196)
                TabsView()
            }
        }
        .padding(8)
    }
}
