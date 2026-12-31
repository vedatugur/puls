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
            w.title = "Puls — Stage"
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

/// The code panel in a window of its own: room to write, and it can sit on another display.
final class CodeWindow: NSObject, NSWindowDelegate {
    static let shared = CodeWindow()
    private var window: NSWindow?

    func sync(_ open: Bool) {
        if open, window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 720),
                             styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            w.title = "Puls — Kod"
            w.isReleasedWhenClosed = false
            w.backgroundColor = NSColor(white: 0.04, alpha: 1)
            w.appearance = NSAppearance(named: .darkAqua)
            w.contentMinSize = NSSize(width: 640, height: 420)
            w.delegate = self
            w.contentView = NSHostingView(rootView: Panel("CODE", .stage) { CodePanel() }.padding(8)
                .environment(AppModel.shared).preferredColorScheme(.dark))
            w.center()
            w.makeKeyAndOrderFront(nil)
            window = w
        } else if !open, let w = window {
            window = nil
            w.delegate = nil
            w.close()
        }
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        AppModel.shared.codeExpanded = false
    }
}

/// The computer keyboard: letters play the synth, a few keys run the decks and the stage.
final class Keys {
    static let shared = Keys()
    private var monitor: Any?

    /// What is printed on a key, for the list of connected keys.
    static func name(_ e: NSEvent) -> String {
        let special: [UInt16: String] = [49: "Space", 36: "Return", 48: "Tab", 51: "Delete", 53: "Esc", 123: "←", 124: "→", 125: "↓", 126: "↑",
                                         122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"]
        if let known = special[e.keyCode] { return known }
        let text = (e.charactersIgnoringModifiers ?? "").uppercased()
        return text.isEmpty ? "key \(e.keyCode)" : text
    }

    private static let notes: [UInt16: Int] = [0: 0, 13: 1, 1: 2, 14: 3, 2: 4, 3: 5, 17: 6, 5: 7, 16: 8, 4: 9, 32: 10, 38: 11, 40: 12, 31: 13, 37: 14, 35: 15]
    private static let triggers: [UInt16: String] = [
        18: "deckA.play", 19: "deckA.cue", 20: "deckA.sync", 21: "deckA.loop",
        26: "deckB.play", 28: "deckB.cue", 25: "deckB.sync", 29: "deckB.loop",
        48: "stage.hideUI", 9: "stage.backdrop",
    ]

    func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [unowned self] e in
            let taken = self.handle(e)
            self.noteTyping()
            return taken ? nil : e
        }
        // Two fingers on the trackpad (or the wheel) over a knob or fader turn it.
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel]) { [unowned self] e in
            self.scroll(e) ? nil : e
        }
        // A click anywhere outside a text field gives the keyboard back to the synth.
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [unowned self] e in
            if let window = e.window, let editor = window.firstResponder as? NSTextView,
               let hit = window.contentView?.superview?.hitTest(e.locationInWindow) ?? window.contentView?.hitTest(e.locationInWindow),
               !(hit === editor || hit.isDescendant(of: editor) || hit is NSTextField || hit is NSTextView) {
                window.makeFirstResponder(nil)
            }
            self.noteTyping()
            return e
        }
    }

    /// Turns the knob or fader at a point of the window by a scroll; answers which one it was.
    @discardableResult
    static func turn(at point: CGPoint, dx: CGFloat, dy: CGFloat, precise: Bool, natural: Bool, fine: Bool, coasting: Bool = false) -> Param? {
        var found: Param?
        for p in Registry.shared.params.values where p.frame.width > 0 && p.frame.insetBy(dx: -2, dy: -2).contains(point) {
            if found == nil || p.frame.width * p.frame.height < found!.frame.width * found!.frame.height { found = p }
        }
        guard let p = found else { return nil }
        let wide = p.frame.width > p.frame.height * 2
        var d = wide ? dx : dy
        // Fingers (or the wheel) going up or to the right always mean more, whatever the system's scroll direction.
        if wide { d = natural ? d : -d } else { d = natural ? -d : d }
        if p === AppModel.shared.crossfader, precise { crossfade(p, by: d * (fine ? 0.25 : 1), coasting: coasting); return p }
        let step = precise ? d / 320 : d * 0.03
        p.handAt = CACurrentMediaTime()
        p.set(p.value + Float(step * (fine ? 0.2 : 1)))
        return p
    }

    /// Two fingers on the crossfader. It moves about as far as they do, and further when they are quick, so that a slow
    /// blend is slow and a cut is still one flick; it does not run on when they let go; and it stops in the middle.
    private static func crossfade(_ p: Param, by d: CGFloat, coasting: Bool) {
        guard !coasting, d != 0 else { return }
        p.handAt = CACurrentMediaTime()
        if p.value == 0.5 {
            leaving = leaving * d < 0 ? d : leaving + d
            guard abs(leaving) > 12 else { return }
        }
        leaving = 0
        let quick = 1 + 2 * min(1, max(0, (abs(d) - 6) / 24))
        let to = p.value + Float(d / 1000 * quick)
        p.set((p.value - 0.5) * (to - 0.5) < 0 ? 0.5 : to)
    }
    /// How far the fingers have pulled at the crossfader's middle.
    private static var leaving: CGFloat = 0

    private var scrollMonitor: Any?
    private var scrolled: CGFloat = 0
    private var clickMonitor: Any?

    private func noteTyping() {
        DispatchQueue.main.async {
            let typing = NSApp.keyWindow?.firstResponder is NSTextView
            if AppModel.shared.typing != typing { AppModel.shared.typing = typing }
        }
    }

    /// The knob or fader under the pointer, if any. Frames are kept in window points from the top-left.
    private func scroll(_ e: NSEvent) -> Bool {
        guard let window = e.window, window.title == "Puls", let content = window.contentView, AppModel.shared.stage.uiVisible,
              !(content.hitTest(e.locationInWindow) is NSTextView) else { return false }
        let point = CGPoint(x: e.locationInWindow.x, y: content.bounds.height - e.locationInWindow.y)
        if ScrollAreas.shared.scroll(at: point, by: e.hasPreciseScrollingDeltas ? e.scrollingDeltaY : e.scrollingDeltaY * 24) { return true }
        // Over a deck's waveform, two fingers move the track under the needle, as a drag does.
        for (i, spot) in ["deckA.wave", "deckB.wave"].enumerated() {
            guard let f = Spots.shared.frames[spot], f.contains(point), i < AppModel.shared.decks.count else { continue }
            let deck = AppModel.shared.decks[i]
            guard deck.loaded, !deck.gridEdit else { return false }
            // The track goes the way the fingers go, whichever way the system scrolls.
            let sideways = abs(e.scrollingDeltaX) >= abs(e.scrollingDeltaY)
            var d = e.hasPreciseScrollingDeltas ? (sideways ? e.scrollingDeltaX : e.scrollingDeltaY) : e.scrollingDeltaY * 24
            if !e.isDirectionInvertedFromDevice { d = -d }
            deck.scrollScrub(points: Double(d), width: Double(f.width))
            return true
        }
        // Over the sequencer's notes, scrolling moves the roll up and down the keyboard.
        let seq = AppModel.shared.seq
        if seq.open, seq.canvasFrame.contains(point) {
            scrolled += e.hasPreciseScrollingDeltas ? e.scrollingDeltaY / 14 : e.scrollingDeltaY
            let rows = Int(scrolled)
            if rows != 0 {
                scrolled -= CGFloat(rows)
                seq.base = min(96, max(12, seq.base + (e.isDirectionInvertedFromDevice ? -rows : rows)))
            }
            return true
        }
        let fine = e.modifierFlags.contains(.shift)
        guard Keys.turn(at: point, dx: e.scrollingDeltaX, dy: e.scrollingDeltaY, precise: e.hasPreciseScrollingDeltas,
                        natural: e.isDirectionInvertedFromDevice, fine: fine, coasting: !e.momentumPhase.isEmpty) != nil else { return false }
        AppModel.shared.saveSoon()
        return true
    }

    private func handle(_ e: NSEvent) -> Bool {
        // In the code tab: ⌘S saves (and updates what is playing), ⌘↩ runs.
        if e.type == .keyDown, e.modifierFlags.intersection([.command, .control, .option]) == .command,
           AppModel.shared.tab == .code, AppModel.shared.stage.uiVisible {
            if e.keyCode == 1 { CodePanel.save(AppModel.shared); return true }
            if e.keyCode == 36 { AppModel.shared.scripts.run(); return true }
        }
        // With the sequencer open and something picked in it, the editing keys act on the selection.
        let seq = AppModel.shared.seq
        if seq.open, e.type == .keyDown, !(NSApp.keyWindow?.firstResponder is NSTextView), AppModel.shared.stage.uiVisible {
            let command = e.modifierFlags.intersection([.command, .control, .option]) == .command
            let shift = e.modifierFlags.contains(.shift)
            if command {
                switch e.keyCode {
                case 0: seq.tool = .select; seq.selectAll(); return true                 // ⌘A
                case 8: if seq.hasSelection { seq.copySelection(); return true }         // ⌘C
                case 9: if seq.canPaste { seq.paste(); return true }                     // ⌘V
                case 2: if seq.hasSelection { seq.duplicateSelection(); return true }    // ⌘D
                case 6: if seq.canUndo { seq.undo(); return true }                       // ⌘Z
                default: break
                }
            } else if seq.hasSelection, e.modifierFlags.intersection([.command, .control, .option]).isEmpty {
                switch e.keyCode {
                case 51, 117: seq.deleteSelection(); return true
                case 123: if !e.isARepeat { seq.pushUndo() }; seq.moveSelection(steps: shift ? -4 : -1); return true
                case 124: if !e.isARepeat { seq.pushUndo() }; seq.moveSelection(steps: shift ? 4 : 1); return true
                case 126: if !e.isARepeat { seq.pushUndo() }; seq.moveSelection(steps: 0, semitones: shift ? 12 : 1); return true
                case 125: if !e.isARepeat { seq.pushUndo() }; seq.moveSelection(steps: 0, semitones: shift ? -12 : -1); return true
                case 53: seq.clearSelection(); return true
                default: break
                }
            }
        }
        if let window = NSApp.keyWindow, window.firstResponder is NSTextView {
            // Esc leaves the text field: the keys play the synth again.
            if e.type == .keyDown, e.keyCode == 53 { window.makeFirstResponder(nil); return true }
            return false
        }
        if !e.modifierFlags.intersection([.command, .control, .option]).isEmpty { return false }
        let app = AppModel.shared
        let down = e.type == .keyDown
        // Learning, with a control picked on screen: this key is connected to it (Esc leaves learning).
        if app.midi.learning {
            if down, e.keyCode == 53 { app.midi.learning = false; return true }
            if down, !e.isARepeat, app.midi.learnTarget != nil { app.midi.learnKey(code: e.keyCode, name: Keys.name(e)); return true }
        }
        // A key that was connected to a control does that, whatever it did before.
        if app.midi.key(code: e.keyCode, down: down, repeated: e.isARepeat) { return true }
        let synth = app.keysSynth
        if let semi = Keys.notes[e.keyCode] {
            if !down { synth.noteUp(key: Int(e.keyCode)) }
            else if !e.isARepeat { synth.noteDown(key: Int(e.keyCode), note: 48 + synth.octave * 12 + semi) }
            return true
        }
        if let id = Keys.triggers[e.keyCode], let t = Registry.shared.triggers[id] {
            if !down { t.release() } else if !e.isARepeat { t.press() }
            return true
        }
        guard down else { return [6, 7, 123, 124, 33, 30, 53].contains(e.keyCode) }
        switch e.keyCode {
        case 6: if !e.isARepeat { synth.shiftOctave(-1) }
        case 7: if !e.isARepeat { synth.shiftOctave(1) }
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
        let _ = Debug.changes ? Self._printChanges() : ()
        // Four groups, left to right: who we are and the tempo; the stage; what plays by itself; the
        // surface; and the session. A wider gap sets the groups apart, so the bar reads in pieces.
        HStack(spacing: 14) {
            // The window's own three buttons sit over the first 70 points.
            Color.clear.frame(width: 62)
            // The name is always there, first thing after the window's buttons.
            HStack(spacing: 6) {
                // The logo's seven bars (docs/logo/puls-mark.svg), in the same proportions.
                HStack(spacing: 1.6) {
                    ForEach(Array([100, 220, 560, 300, 440, 200, 100].enumerated()), id: \.offset) { _, h in
                        Capsule().frame(width: 2, height: max(2, 16 * CGFloat(h) / 560))
                    }
                }
                .frame(height: 16)
                Text("PULS").font(.system(size: 15, weight: .heavy, design: .rounded)).tracking(4)
            }
            .foregroundStyle(LinearGradient(colors: [Color.white, Color.white.opacity(0.6)], startPoint: .top, endPoint: .bottom))
            .shadow(color: Color.black.opacity(0.6), radius: 2, y: 1)
            .fixedSize()
            .spot("top.logo")
            tempo
            Spacer(minLength: 0)
            // Three menus hold what is reached now and then; what is pressed all the time stays a
            // button (the sequencer, the drawer, the recording). Something that is on and has to be
            // switched off again shows as a button of its own while it is on.
            HStack(spacing: 6) {
                // What plays by itself: the show and the tutorial. While one plays, the key stops it.
                if app.showButton.isOn || app.tutorialButton.isOn {
                    Chip(text: app.showButton.isOn ? "■ STOP SHOW" : "■ STOP TUTORIAL", on: true, tint: app.showButton.isOn ? .white : .yellow) {
                        let playing = app.showButton.isOn ? app.showButton! : app.tutorialButton!
                        playing.press(); playing.release()
                    }
                    .fixedSize().frame(height: 24).help("Stop what is playing by itself")
                }
                Menu {
                    Button((app.showButton.isOn ? "■ Stop the show" : "▶ Show: " + app.picked(.show))) { app.showButton.press(); app.showButton.release() }
                    Button((app.tutorialButton.isOn ? "■ Stop the tutorial" : "▶ Tutorial: " + app.picked(.tutorial))) { app.tutorialButton.press(); app.tutorialButton.release() }
                    Divider()
                    Menu("Which show") { picks(.show) }
                    Menu("Which tutorial") { picks(.tutorial) }
                    Divider()
                    if app.takes.saved.isEmpty { Text("No performance yet: REC records everything you do") } else {
                        Text("Your performances, played live")
                        ForEach(Array(app.takes.saved.enumerated()), id: \.offset) { i, take in
                            Button((app.takes.playing && app.takes.picked == i ? "■ " : "▶ ") + take.name + "  ·  " + TakeKeys.time(Int(take.seconds))) {
                                if app.takes.playing, app.takes.picked == i { app.takes.stop() } else { app.takes.play(i) }
                            }.disabled(app.takes.recording)
                        }
                        Menu("Rename a performance") { ForEach(Array(app.takes.saved.enumerated()), id: \.offset) { i, take in Button(take.name) {
                            if let name = TextPrompt.ask(title: "Rename this performance", info: "Performances are saved with the project.", value: take.name) { app.takes.rename(i, to: name) }
                        } } }
                        Menu("Show the sound file in Finder") { ForEach(Array(app.takes.saved.enumerated()), id: \.offset) { i, take in
                            if let file = take.file, FileManager.default.fileExists(atPath: file) { Button(take.name) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file)]) } }
                        } }
                        Menu("Delete a performance") { ForEach(Array(app.takes.saved.enumerated()), id: \.offset) { i, take in Button(take.name) { app.takes.delete(i) } } }
                    }
                    Divider()
                    Button((app.tutor.captions ? "✓ " : "   ") + "Captions: the text it writes on screen") { app.tutor.captions.toggle() }
                    Button((app.tutor.pointers ? "✓ " : "   ") + "Pointers: the yellow frame around a control") { app.tutor.pointers.toggle() }
                } label: { MenuChip(text: "PLAY") }
                    .menuStyle(.button).buttonStyle(.plain).walkable().menuIndicator(.hidden).fixedSize().frame(height: 24)
                    .spot("top.play")
                    .modifier(Placed(key: "t.play", set: { app.showButton.frame = $0; app.tutorialButton.frame = $0 }, clear: {}))
                    .help("The app plays a piece by itself: a show, or a tutorial that writes on screen what it is doing. Pick which one here; the choice is remembered.")
                // The project on the desk: save it, open another, start clean.
                Menu {
                    Text(app.projects.current.map { "Project: " + $0 } ?? "This project has no name yet")
                    Button("Save") { app.projects.save() }
                    Button("Save as…") { app.projects.saveAs() }
                    Divider()
                    Menu("Open") {
                        ForEach(app.projects.names, id: \.self) { name in
                            Button((app.projects.current == name ? "✓ " : "   ") + name) { app.projects.open(name) }
                        }
                    }.disabled(app.projects.names.isEmpty)
                    Button("New: a clean desk") { app.projects.open(nil) }
                    Divider()
                    Button("Show the projects in Finder") { app.projects.showInFinder() }
                } label: { MenuChip(text: "PROJECT") }
                    .menuStyle(.button).buttonStyle(.plain).walkable().menuIndicator(.hidden).fixedSize().frame(height: 24)
                    .spot("top.project")
                    .help("Save what is on the desk under a name, open a project, or start clean. Puls opens with a clean desk every time and asks before it closes if something is not saved. Opening a project starts Puls again.")
                // The stage: its three looks, the controls hidden, a second screen.
                Menu {
                    ForEach(app.sceneButtons.indices, id: \.self) { i in
                        Button((app.sceneButtons[i].isOn ? "✓ " : "   ") + StageModel.sceneNames[i]) { app.sceneButtons[i].press(); app.sceneButtons[i].release() }
                    }
                    Divider()
                    Button("Hide the controls: the stage alone (Tab)") { app.hideUI.press(); app.hideUI.release() }
                    Button((app.stage.stageWindowOpen ? "✓ " : "   ") + "2nd screen: the stage on another display") { StageWindow.shared.toggle() }
                } label: { MenuChip(text: "STAGE") }
                    .menuStyle(.button).buttonStyle(.plain).walkable().menuIndicator(.hidden).fixedSize().frame(height: 24)
                    .spot("top.stage")
                    .modifier(Placed(key: "t.stage", set: { f in app.sceneButtons.forEach { $0.frame = f }; app.hideUI.frame = f }, clear: {}))
                    .help("The look of the stage behind the controls (NEON, FLOW, GEO), the controls hidden so the stage fills the screen, and the stage on a second display")
                if app.stage.stageWindowOpen {
                    Chip(text: "2ND ON", on: true, tint: Zone.stage.color) { StageWindow.shared.toggle() }.fixedSize().frame(height: 24)
                        .help("The stage is on a second screen. Click to close it.")
                }
                // The surface and the session's switches.
                if app.layout.arranging {
                    Chip(text: "✓ DONE", on: true, tint: .yellow) { app.layout.arranging = false }.fixedSize().frame(height: 24)
                        .spot("top.arrange")
                        .help("Finish arranging the blocks")
                }
                if app.layout.zoomed != nil {
                    Chip(text: "↙ ALL BLOCKS", on: true, tint: .yellow) { app.layout.zoomed = nil }.fixedSize().frame(height: 24)
                        .help("Puts the zoomed block back to its size; the other blocks return")
                }
                if app.midi.learning {
                    Chip(text: "✓ LEARN", on: true, tint: .yellow) { app.midi.learning = false }.fixedSize().frame(height: 24)
                        .help("MIDI learn is on: click a control, then move a control on your device. Click here when finished.")
                }
                Menu {
                    Button((app.layout.arranging ? "✓ " : "   ") + "Arrange the blocks: move, swap and resize them") { app.layout.arranging.toggle() }
                    Menu("Arrangements") { savedViews }
                    Divider()
                    // Blocks that are not on the surface: ones that were closed, and a synth panel or a
                    // keyboard for every instrument, a panel for every input.
                    ForEach(app.layout.closed, id: \.self) { block in Button(block.title) { app.layout.open(block) } }
                    if app.layout.hasStash { Button("The bottom row the sequencer replaced") { app.layout.restoreStash() } }
                    Divider()
                    Button("New instrument with its own keyboard block") {
                        if let instrument = app.addInstrument() { app.layout.open(.keys(of: instrument.index)) }
                    }.disabled(!app.canAddInstrument)
                    Button("Keyboard block for " + app.instruments[0].name) { app.layout.open(.keys(of: 0)) }.disabled(app.layout.frames[.keys(of: 0)] != nil)
                    Button("New instrument (a synth of its own, in a block of its own)") { app.addInstrument(show: true) }.disabled(!app.canAddInstrument)
                    Button("New drum machine (a second kit, with beats and a mixer level of its own)") { app.addDrums(show: true) }.disabled(!app.canAddInstrument)
                    Button("New input (another microphone or instrument; the input block turns to it)") { app.addInput(show: true) }.disabled(!app.canAddInput)
                    Button("New keypad (sixteen pads that play an instrument)") { app.addKeypad(show: true) }.disabled(app.keypads.count >= AppModel.maxKeypads)
                    if !app.keypads.isEmpty { Button("Remove keypad \(app.keypads.count)") { app.removeLastKeypad() } }
                    Divider()
                    Button("   Pad map: what every knob, pad and key of the SMC-PAD does") { PadMapWindow.shared.open() }
                    Button((app.midi.learning ? "✓ " : "   ") + "MIDI learn: give a control to your device") {
                        app.midi.learning.toggle()
                        if app.midi.learning { app.tab = .midi }
                    }
                    Button((app.link.enabled ? "✓ " : "   ") + "Ableton Link: share the tempo on this network") { app.link.enabled.toggle() }
                } label: { MenuChip(text: "LAYOUT") }
                    .menuStyle(.button).buttonStyle(.plain).walkable().menuIndicator(.hidden).fixedSize().frame(height: 24)
                    .spot("top.addBlock").spot("top.more").spot(app.layout.arranging ? "top.layout" : "top.arrange")
                    .help("Arrange the blocks, put a block on the surface (one you closed, a new instrument, an input, a keypad), keep and recall arrangements; also MIDI learn and Ableton Link")
            }
            // What is pressed all the time.
            HStack(spacing: 4) {
                Chip(text: "SEQ", on: app.seq.open, tint: Zone.pads.color) { app.seq.open.toggle() }
                    .frame(width: 46, height: 24)
                    .help("Sequencer: the channels of a pattern on one bar ruler. It opens in place of the bottom row and can be moved and resized like any block. Press again to close it.")
                Chip(text: "☰", on: app.drawerOpen && app.tabsInDrawer, tint: Zone.stage.color) { app.toggleDrawer() }
                    .frame(width: 30, height: 24).spot("top.drawer").accessibilityLabel("Drawer")
                    .help("The library, stage, code, routing, MIDI and settings tabs in a drawer at the right edge: open it when you need it, shut it and the whole surface is for decks, instruments and pads.")
                TakeKeys()
                Pad(trigger: app.record, label: app.takes.recording ? "● " + TakeKeys.time(app.takes.seconds) : app.recording ? "● REC" : "REC", tint: .red).frame(width: 56, height: 24)
                    .help("Records everything: what you do on knobs, pads, patterns, effects and decks, what the inputs play, and the sound as a file in Music › Puls. Press again to finish, then ▶ plays the performance live.")
                Circle().fill(app.audioRunning ? Color.green : Color.red).frame(width: 7, height: 7)
                    .help(app.audioError.isEmpty ? app.audioSummary : app.audioError)
            }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(GlassBack())
    }

    /// The saved arrangements of the blocks: pick one, save this one, go back to the standard.
    @ViewBuilder private var savedViews: some View {
                ForEach(app.layout.views.keys.sorted(), id: \.self) { name in
                    Button((app.layout.current == name ? "✓ " : "   ") + name) { app.layout.apply(name) }
                }
                if !app.layout.views.isEmpty { Divider() }
                Button("Save this arrangement…") {
                    let alert = NSAlert()
                    alert.messageText = "Save view"
                    alert.informativeText = "The blocks' current arrangement is kept under this name."
                    let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
                    field.placeholderString = "e.g. Live set"
                    alert.accessoryView = field
                    alert.addButton(withTitle: "Save")
                    alert.addButton(withTitle: "Cancel")
                    alert.window.initialFirstResponder = field
                    if alert.runModal() == .alertFirstButtonReturn { app.layout.save(as: field.stringValue) }
                }
                Button((app.layout.isDefault ? "✓ " : "   ") + "Standard arrangement") { app.layout.reset() }
                if !app.layout.views.isEmpty {
                    Menu("Delete a saved view") {
                        ForEach(app.layout.views.keys.sorted(), id: \.self) { name in Button(name) { app.layout.delete(name) } }
                    }
                }
    }

    private var tempo: some View {
        HStack(spacing: 8) {
            // Drawn in a canvas so the changing numbers never ask the window to lay itself out again.
            Drawn(fps: 30) { ctx, size, _ in
                    let clock = app.mixer.clock
                    let master = app.mixer.masterDeck
                    let beatInBar = Int(clock.beat.rounded(.down)) & 3
                    ctx.draw(ctx.resolve(Text(String(format: "%.1f", clock.bpm)).font(Theme.mono(17, .bold)).foregroundStyle(Theme.text)),
                             at: CGPoint(x: 62, y: size.height / 2), anchor: .trailing)
                    ctx.draw(ctx.resolve(Text("BPM").font(Theme.label(8.5)).foregroundStyle(Theme.faint)),
                             at: CGPoint(x: 70, y: size.height / 2 + 2), anchor: .leading)
                    let sign = app.seq.recordSign(at: app.mixer.transport)
                    if let sign {
                        let plate = Path(roundedRect: CGRect(x: 91, y: 0, width: size.width - 91, height: size.height), cornerRadius: 7)
                        ctx.fill(plate, with: .color(.red.opacity(0.85 * sign.light)))
                        ctx.stroke(plate, with: .color(.red), lineWidth: 1.5)
                        if let done = sign.done {
                            ctx.fill(Path(CGRect(x: 96, y: size.height - 4, width: (size.width - 101) * done, height: 2)), with: .color(.white))
                        }
                    }
                    for i in 0..<4 {
                        let r = CGRect(x: 96 + CGFloat(i) * 18, y: size.height / 2 - 4, width: 14, height: 8)
                        ctx.fill(Path(roundedRect: r, cornerRadius: 2),
                                 with: .color(i == beatInBar ? (i == 0 || sign != nil ? Color.white : Zone.stage.color) : Color.white.opacity(0.14)))
                    }
                    if let sign {
                        ctx.draw(ctx.resolve(Text(sign.text).font(Theme.mono(11, .bold)).foregroundStyle(Color.white)),
                                 at: CGPoint(x: 171, y: size.height / 2), anchor: .leading)
                        return
                    }
                    let label = master >= 0 ? "MASTER \(master == 0 ? "A" : "B")" : "FREE"
                    let color = master == 0 ? Zone.deckA.color : (master == 1 ? Zone.deckB.color : Theme.faint)
                    ctx.draw(ctx.resolve(Text(label).font(Theme.label(8.5)).foregroundStyle(color)),
                             at: CGPoint(x: 174, y: size.height / 2 + 1), anchor: .leading)
            }
            .frame(width: 232, height: 26)
            if app.link.enabled {
            Chip(text: "LINK \(app.link.peers)", on: true, tint: Theme.hue(0.5, 0.7)) {
                app.link.enabled.toggle()
            }
            .frame(width: 50, height: 22)
            .help("Ableton Link: shares tempo and bar position with Link apps on the same network (Ableton Live, Traktor, another Puls). The number is how many apps are connected. While a deck plays Puls sets the tempo; with no deck playing Puls follows the shared tempo.")
            }
            Chip(text: "METRO", on: app.seq.metronome, tint: .white) { app.seq.metronome.toggle() }.fixedSize().frame(height: 22)
                .modifier(Learnable(id: "seq.metronome")).spot("metronome")
                .contextMenu {
                    ForEach(Sequencer.clickLevels.indices, id: \.self) { i in
                        Button((app.seq.clickLevel == i ? "✓ " : "   ") + Sequencer.clickLevels[i].name) { app.seq.clickLevel = i }
                    }
                }
                .help("Metronome: a click on every beat, higher on the first of the bar. Right-click: how loud. With spare outputs it goes to the headphones only, and never into a recording of the performance.")
            if !app.decks[0].playing && !app.decks[1].playing {
                CatchKeys().frame(height: 22)
                HStack(spacing: 3) {
                    Chip(text: "−") { app.setManualBPM(app.manualBPM - 1) }.frame(width: 24).help("Tempo down 1 BPM")
                    Chip(text: "+") { app.setManualBPM(app.manualBPM + 1) }.frame(width: 24).help("Tempo up 1 BPM")
                    Chip(text: "TAP") { app.tapTempo() }.fixedSize().help("Tap the tempo: press a few times in rhythm")
                }
                .frame(height: 22)
                .help("Where the arpeggiator and the effects take their tempo from while no deck is playing")
            }
        }
    }
}

/// What lies behind the blocks when the stage is switched off: not flat black but a dark room with
/// two faint lights in it, so the glass of the blocks has something to show through.
struct Backdrop: View {
    var body: some View {
        let skin = Theme.skin
        ZStack {
            skin.floor
            ForEach(skin.lights.indices, id: \.self) { i in
                RadialGradient(colors: [skin.lights[i].color, .clear], center: skin.lights[i].at, startRadius: 0, endRadius: skin.lights[i].reach)
            }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var app
    /// The control surface is laid out for at least this width and scaled down to fit a smaller window.
    static let designWidth: CGFloat = 1512

    var body: some View {
        let _ = Debug.changes ? Self._printChanges() : ()
        GeometryReader { geo in
            let scale = min(1, geo.size.width / RootView.designWidth)
            let design = CGSize(width: geo.size.width / scale, height: geo.size.height / scale)
            ZStack {
                // With the controls up, the visuals behind them can be switched off (V); hidden controls always show the stage.
                if Debug.noStage || (app.stage.uiVisible && !app.stage.backdrop) { Backdrop() } else { StageView(behindControls: true) }
                if app.stage.uiVisible {
                    // A change of look draws the whole surface again: every colour is read anew.
                    surface(design)
                        .id(app.skin)
                        .boxed()
                        .frame(width: design.width, height: design.height)
                        .scaleEffect(scale)
                        .frame(width: geo.size.width, height: geo.size.height)
                } else {
                    VStack {
                        Spacer()
                        Text("Tab or Esc: bring the controls back").font(Theme.label(10)).foregroundStyle(Color.white.opacity(0.35)).padding(10)
                    }
                }
            }
            .onChange(of: geo.size, initial: true) { _, size in
                VisualBus.shared.windowSize = size
                app.layout.surfaceScale = min(1, size.width / RootView.designWidth)
            }
            // The sequencer says whether it is open; the arrangement gives it a place or takes it away.
            .onChange(of: app.seq.open, initial: true) { _, open in app.layout.setSequencer(open) }
        }
        .background(Color.black)
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
        .onAppear {
            Keys.shared.install()
            // Captions sit above everything, the islands included: they go on top of the island layer.
            DispatchQueue.main.async {
                guard let window = NSApp.windows.first(where: { $0.title == "Puls" && $0.contentView != nil }),
                      let layer = IslandLayer.view(in: window) else { return }
                let host = DisplayHost(rootView: ZStack { TutorOverlay(); WalkFrame() }.environment(AppModel.shared))
                host.sizingOptions = []
                host.safeAreaRegions = []
                layer.setTop(host)
                layer.installBoards()
            }
        }
    }

    /// The control surface. Every block is given its exact place here, worked out from the tree of
    /// rows and columns in `Arrangement`: with fixed sizes the layout of one block never has to
    /// measure the others, which nested flexible stacks otherwise do over and over.
    private func surface(_ size: CGSize) -> some View {
        let gap = Arrangement.gap
        let w = size.width - gap * 2
        let topH: CGFloat = 38
        let layout = app.layout
        let tree = layout.tree, zoomed = layout.zoomed
        // An open drawer takes a column at the right edge; the blocks share what is left.
        let drawer = app.drawerOpen && app.tabsInDrawer ? AppModel.drawerWidth + gap : 0
        let below = max(200, size.height - gap * 3 - topH)
        let _ = layout.plan(in: CGRect(x: gap, y: gap + topH + gap, width: w - drawer, height: below))
        let frames = layout.frames, dividers = layout.dividers
        // Every block keeps its own spot in this list wherever it sits, and is only moved: it is the
        // same view before and after a change, so its controls stay registered and it glides over.
        return ZStack(alignment: .topLeading) {
            TopBar().boxed().frame(width: w, height: topH).offset(x: gap, y: gap)
            if drawer > 0 {
                TabsView().frame(width: AppModel.drawerWidth, height: below).spot("drawer")
                    .offset(x: gap + w - AppModel.drawerWidth, y: gap + topH + gap)
            }
            ForEach(Array(frames.keys).sorted { $0.rawValue < $1.rawValue }, id: \.self) { block in
                if let f = frames[block] {
                    place(block, f.size).offset(x: f.minX, y: f.minY)
                }
            }
            ForEach(dividers) { divider in
                DividerLine(divider: divider)
                    .frame(width: divider.rect.width, height: divider.rect.height)
                    .offset(x: divider.rect.minX, y: divider.rect.minY)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .animation(layout.resizing ? nil : .easeInOut(duration: 0.25), value: tree)
        .animation(.easeInOut(duration: 0.2), value: zoomed)
    }

    @ViewBuilder private func content(_ block: Block) -> some View {
        switch block.kind {
        case .deckA: DeckView(model: app.decks[0])
        case .deckB: DeckView(model: app.decks[1])
        case .fxLeft: FXUnitView(units: [app.fx[0], app.fx[2]])
        case .fxRight: FXUnitView(units: [app.fx[1], app.fx[3]])
        case .mixer: MixerView()
        case .synth:
            // The main synth block shows the instrument its header is turned to; a block added for an instrument shows that one.
            // With the pads on the drums, the instrument block shows the drums in the synth's place.
            if block.n == 0, app.drumsInFront { DrumsBlock(inFront: true) }
            else if block.n == 0, let kit = app.instrument(app.synthPage), kit.kit != nil { KitBlock(instrument: kit, pages: true).id(app.synthPage) }
            else if let kit = app.instrument(block.n), kit.kit != nil { KitBlock(instrument: kit) }
            else if block.n == 0 { SynthView(synth: (app.instrument(app.synthPage) ?? app.instruments[0]).synth, pages: true).id(app.synthPage) }
            else if let instrument = app.instrument(block.n) { InstrumentCard(instrument: instrument) }
        case .keys: if let instrument = app.instrument(block.n) { KeysBlock(instrument: instrument) }
        case .pads: PadsPanel()
        case .input:
            if block.n == 0 { InputView(input: app.input(at: app.inputPage) ?? app.input, pages: true).id(app.inputPage) }
            else if let input = app.input(at: block.n) { InputView(input: input) }
        case .tabs: TabsView()
        case .keypad: if block.n < app.keypads.count { KeypadBlock(pad: app.keypads[block.n]) }
        case .seq: SequencerView()
        case .drums: DrumsBlock()
        }
    }

    /// One place of the surface with its block in it. A block that is too big for the place is laid
    /// out at the size it needs and drawn smaller. The left of its title is a handle: dragged, it
    /// carries the block to another place; clicked, it opens the block's menu.
    private func place(_ block: Block, _ size: CGSize) -> some View {
        let scale = Arrangement.scale(block, in: size)
        let layout = app.layout
        return content(block)
            .boxed()
            .frame(width: size.width / scale, height: size.height / scale)
            .scaleEffect(scale)
            .frame(width: size.width, height: size.height)
            .spot(block.rawValue)
            .overlay(alignment: .top) {
                // The block the pads are playing wears their colour and says so: the hand's target is never a guess.
                // The tag sits on the top edge, clear of everything drawn inside the block.
                if app.padTargets.contains(block) {
                    ZStack(alignment: .top) {
                        RoundedRectangle(cornerRadius: 12 * scale, style: .continuous).strokeBorder(Zone.pads.color.opacity(0.9), lineWidth: 1.5)
                        Text("PADS PLAY THIS").font(Theme.label(8.5)).foregroundStyle(.black).padding(.horizontal, 7).frame(height: 13)
                            .background(Capsule().fill(Zone.pads.color)).offset(y: -6)
                    }
                    .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .topLeading) {
                Island(touch: Touch(
                    down: { point, _, _ in layout.beginDrag(block, at: point) },
                    move: { point in layout.drag(to: point) },
                    up: { _ in if !layout.endDrag() { BlockMenu.show(block) } }),
                       cursor: .openHand) {
                    // Six dots in the block's left margin: the sign of something that can be picked up.
                    Text("⠿").font(.system(size: 11, weight: .bold)).foregroundStyle(layout.zoomed == block ? Color.yellow : Theme.dim)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        .padding(.leading, 1)
                }
                .frame(width: min(96 * scale, size.width * 0.4), height: 30 * scale)
                .help("\(block.title): drag to move it; drop on the edge or the middle of another block. Click: zoom, close.")
            }
            .overlay {
                if layout.arranging {
                    // The whole block is the handle: nothing in it can be touched by mistake.
                    Island(touch: Touch(
                        down: { point, _, _ in layout.beginDrag(block, at: point) },
                        move: { point in layout.drag(to: point) },
                        up: { _ in if !layout.endDrag() { BlockMenu.show(block) } }),
                           cursor: .openHand) {
                        let carried = layout.drag?.block == block && layout.drag?.moved == true
                        ZStack {
                            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black.opacity(carried ? 0.25 : 0.5))
                            RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.yellow.opacity(carried ? 1 : 0.55), style: StrokeStyle(lineWidth: carried ? 2 : 1, dash: [6, 4]))
                            VStack(spacing: 4) {
                                Text("⠿  " + block.title.uppercased()).font(Theme.label(13)).tracking(1.2).foregroundStyle(Color.white).lineLimit(1).minimumScaleFactor(0.5)
                                Text("drag to move · click for menu").font(Theme.label(9)).foregroundStyle(Color.white.opacity(0.6)).lineLimit(1).minimumScaleFactor(0.5)
                            }
                            .padding(6)
                        }
                    }
                    .modifier(Placed(key: "arrange." + block.rawValue, set: { Spots.shared.frames["arrange." + block.rawValue] = $0 }, clear: { Spots.shared.frames["arrange." + block.rawValue] = nil }))
                }
            }
    }
}

/// The line between two neighbouring blocks: dragged, the two change size together.
private struct DividerLine: View {
    let divider: Arrangement.Divider
    @Environment(AppModel.self) private var app

    var body: some View {
        let layout = app.layout
        let row = divider.axis == .row
        Island(touch: Touch(
            down: { point, _, _ in layout.beginResize(divider, at: point) },
            move: { point in layout.resize(to: point) },
            up: { _ in layout.endResize() }),
               cursor: row ? .resizeLeftRight : .resizeUpDown) {
            Capsule().fill(Color.white.opacity(0.22))
                .frame(width: row ? 3 : 44, height: row ? 44 : 3)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .help("Drag: the blocks on both sides change size together")
    }
}

/// The menu a block's handle opens when it is clicked.
enum BlockMenu {
    private final class Action: NSObject {
        let run: () -> Void
        init(_ run: @escaping () -> Void) { self.run = run }
        @objc func fire() { run() }
    }

    static func show(_ block: Block) {
        let app = AppModel.shared, layout = app.layout
        let menu = NSMenu()
        menu.autoenablesItems = false
        var keep: [Action] = []
        func add(_ title: String, enabled: Bool = true, _ run: @escaping () -> Void) {
            let action = Action(run)
            keep.append(action)
            let item = NSMenuItem(title: title, action: #selector(Action.fire), keyEquivalent: "")
            item.target = action
            item.isEnabled = enabled
            menu.addItem(item)
        }
        add("\(block.title)  ·  drag to move", enabled: false) {}
        menu.addItem(.separator())
        add(layout.zoomed == block ? "Back to its size" : "Zoom (fill the whole surface)") { layout.zoomed = layout.zoomed == block ? nil : block }
        add("Close", enabled: layout.shown.count > 1) {
            if block == .seq { app.seq.open = false } else { layout.close(block) }
        }
        if block == .seq, layout.hasStash { add("Show the bottom row too") { layout.restoreStash() } }
        menu.addItem(.separator())
        add("Back to the standard arrangement") { layout.reset() }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        withExtendedLifetime(keep) {}
    }
}

extension TopBar {
    /// The shows or the tutorials there are, the picked one ticked.
    @ViewBuilder func picks(_ kind: ScriptKind) -> some View {
        let app = AppModel.shared
        let picked = app.picked(kind)
        ForEach(app.scripts.list(kind), id: \.self) { name in
            Button((name == picked ? "✓ " : "   ") + name) { app.pick(name) }
        }
    }
}

/// The captions a performance writes on the screen, and the ring around the control it is talking about.
struct TutorOverlay: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let tutor = app.tutor
        GeometryReader { geo in
            ZStack {
                if app.stage.uiVisible {
                    // Captions and pointers can each be switched off for what a file says; that only changes what is drawn here.
                    let target = tutor.pointerDrawn ? tutor.shown.map { $0.insetBy(dx: -7, dy: -7) } : nil
                    if let hole = target {
                        // The spotlight: everything but the part being talked about goes dim.
                        Path { p in
                            p.addRect(CGRect(origin: .zero, size: geo.size))
                            p.addRoundedRect(in: hole, cornerSize: CGSize(width: 10, height: 10))
                        }
                        .fill(Color.black.opacity(0.52), style: FillStyle(eoFill: true))
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.yellow, lineWidth: 3)
                            .shadow(color: .yellow, radius: 10)
                            .frame(width: hole.width, height: hole.height)
                            .position(x: hole.midX, y: hole.midY)
                    }
                    if let carried = app.layout.drag, carried.moved {
                        if let r = carried.landing {
                            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.yellow.opacity(0.16))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.yellow, lineWidth: 3))
                                .overlay(Text(carried.whole ? "a full row here" : (carried.edge == .center ? "⇄ swap" : "buraya"))
                                    .font(.system(size: 13, weight: .bold, design: .rounded)).foregroundStyle(.yellow))
                                .frame(width: r.width, height: r.height)
                                .position(x: r.midX, y: r.midY)
                        }
                        Text(carried.block.title).font(.system(size: 13, weight: .bold, design: .rounded)).foregroundStyle(.black)
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(Capsule().fill(Color.yellow))
                            .position(x: carried.point.x, y: carried.point.y - 22)
                    }
                    if app.midi.learning {
                        // MIDI learn says, step by step, what to do next.
                        let picked = app.midi.learnTarget
                        VStack(spacing: 3) {
                            Text(picked == nil ? "LEARN  ·  1. Click the control on screen you want to connect"
                                               : "2. Now move a MIDI control, or press a key on the computer keyboard")
                                .font(.system(size: 14, weight: .bold, design: .rounded)).foregroundStyle(.black)
                            Text(picked.map { "Selected: " + Registry.shared.title($0) + (app.midi.binding(for: $0) != nil ? "  (already connected; the new one replaces it)" : "") }
                                 ?? "Everything with a dashed frame can be connected to a MIDI control or to a key; green ones already are. Press LEARN again (or Esc) when done.")
                                .font(.system(size: 11, weight: .medium, design: .rounded)).foregroundStyle(.black.opacity(0.75))
                        }
                        .padding(.horizontal, 16).padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.yellow))
                        .shadow(color: .black.opacity(0.5), radius: 10)
                        .position(x: geo.size.width / 2, y: 74)
                    } else if !tutor.titleDrawn.isEmpty {
                        Text(tutor.titleDrawn).font(.system(size: 13, weight: .bold, design: .rounded)).tracking(1.5).foregroundStyle(.black)
                            .padding(.horizontal, 14).padding(.vertical, 5)
                            .background(Capsule().fill(Color.yellow))
                            .position(x: geo.size.width / 2, y: 64)
                    }
                    if tutor.captionDrawn {
                        let width = min(440, geo.size.width - 40)
                        // The caption sits right beside what it is about: above it when there is room, else below,
                        // and a line joins the two.
                        let above = target.map { $0.minY > 150 } ?? false
                        let x = min(geo.size.width - width / 2 - 16, max(width / 2 + 16, target?.midX ?? geo.size.width / 2))
                        let y: CGFloat = target.map { above ? $0.minY - 58 : min(geo.size.height - 60, $0.maxY + 58) } ?? geo.size.height * 0.5
                        if let hole = target {
                            Path { p in
                                p.move(to: CGPoint(x: x, y: above ? y + 22 : y - 22))
                                p.addLine(to: CGPoint(x: hole.midX, y: above ? hole.minY : hole.maxY))
                            }
                            .stroke(Color.yellow, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                            Circle().fill(Color.yellow).frame(width: 9, height: 9).position(x: hole.midX, y: above ? hole.minY : hole.maxY)
                        }
                        Text(tutor.text).font(.system(size: 15, weight: .semibold, design: .rounded)).foregroundStyle(.white)
                            .multilineTextAlignment(.center).lineLimit(3)
                            .padding(.horizontal, 14).padding(.vertical, 9)
                            .frame(maxWidth: width)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black.opacity(0.94)))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.yellow, lineWidth: 2))
                            .fixedSize(horizontal: false, vertical: true)
                            .spot("tutor.caption")
                            .position(x: x, y: y)
                            .id(tutor.step)
                            .transition(.opacity)
                    }
                }
            }
            .animation(.easeOut(duration: 0.2), value: tutor.step)
            .animation(.easeOut(duration: 0.2), value: tutor.shown)
        }
        // Where the captions' own space is: it has to be the whole window, corner to corner, or
        // every frame it is handed would be drawn somewhere else. A test reads this.
        .spot("tutor.overlay")
        .allowsHitTesting(false)
    }
}

/// ▶ beside REC: plays the last performance (or the one picked) live again.
struct TakeKeys: View {
    @Environment(AppModel.self) private var app
    static func time(_ s: Int) -> String { String(format: "%d:%02d", s / 60, s % 60) }

    var body: some View {
        let t = app.takes
        if t.playing || (!t.saved.isEmpty && !t.recording) {
            Chip(text: t.playing ? "■ " + TakeKeys.time(t.seconds) : "▶", on: t.playing, tint: .white) { t.playing ? t.stop() : t.play(t.picked) }
                .frame(width: t.playing ? 52 : 30, height: 24).modifier(Learnable(id: "take.play")).spot("take.play")
                .help(t.playing ? "Stop the performance: the desk goes back to how it was before" : "Play \(t.saved[min(t.picked, t.saved.count - 1)].name) live, as it was recorded. A knob you hold stays yours, and you can play on top. The others are in the PLAY menu.")
        }
    }
}

/// CATCH beside the tempo and, once it has found a beat, the keys that put it right.
private struct CatchKeys: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let c = app.catcher
        HStack(spacing: 3) {
            Chip(text: c.listening ? "■ DONE" : "CATCH", on: c.listening, tint: Zone.pads.color) { c.press() }.fixedSize()
                .modifier(Learnable(id: "seq.catch")).spot("catch")
                .help("Play a rhythm on the drum pads as you hear it, with no click, twice round or more, then stop. Puls finds its tempo and its first beat, writes it over this pattern and plays it on.")
            if let f = c.found {
                Chip(text: "÷2") { c.scale(0.5) }.fixedSize().help("It went twice too fast: hear it at half the tempo")
                Chip(text: "×2") { c.scale(2) }.fixedSize().help("It went twice too slow: hear it at double the tempo")
                Chip(text: "◀") { c.move(-1) }.fixedSize().help("The rhythm a step earlier in the bar")
                Chip(text: "▶") { c.move(1) }.fixedSize().help("The rhythm a step later in the bar")
                Chip(text: "UNDO") { c.undo() }.fixedSize().help("Take it back: the pattern and the tempo as they were")
                Chip(text: "✓", on: true, tint: Zone.pads.color) { c.keep() }.fixedSize().spot("catch.keep").help("\(Int(f.bpm.rounded())) BPM, \(f.bars) bar\(f.bars > 1 ? "s" : ""): keep it")
            }
        }
    }
}
