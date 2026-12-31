import SwiftUI

/// What the PAD MAP window shows of an M-VAVE SMC-PAD: the bank it is on, the control last touched, and the steps of
/// a "how do I" the player follows. The words come from what the controls are connected to now, not from a list of their own.
@Observable final class PadMapModel {
    static let shared = PadMapModel()

    enum Control: Equatable { case knob(Int), pad(Int), key(Int) }
    /// The keys down the right side, from the top; the ones that send something with the number they send.
    static let keys: [(name: String, cc: Int?)] = [("BT", nil), ("PAD BANK", nil), ("KNOB BANK", nil), ("<", 25), (">", 26), ("▶", 27), ("❚❚", 28), ("●", 29), ("SHIFT", nil), ("NOTE REPEAT", 24)]

    struct Step { let controls: [Control]; let text: String }
    struct Job { let name: String; let steps: [Step] }
    private static let all = (0..<16).map { Control.pad($0) }
    private static let less = Control.key(3), more = Control.key(4), play = Control.key(5), rec = Control.key(7), act = Control.key(9)
    static let jobs: [Job] = [
        Job(name: "Record a beat", steps: [
            Step(controls: [less, more], text: "Press < or > until the pads are on DRUMS."), Step(controls: [rec], text: "Press ●. Its light blinks while it counts, without a sound."),
            Step(controls: all, text: "When the light stays on, play your beat."), Step(controls: [rec], text: "Press ● again. The beat goes on.")]),
        Job(name: "Add a synth", steps: [
            Step(controls: [more], text: "Press > for the synth. The drums go on."), Step(controls: [rec], text: "Press ● and wait for the count."),
            Step(controls: all, text: "Play your notes."), Step(controls: [rec], text: "Press ● to end the recording."), Step(controls: [.knob(4), .knob(5)], text: "Open CUTOFF with knob 5, add RESO with knob 6.")]),
        Job(name: "Erase one sound", steps: [
            Step(controls: [rec], text: "Hold ● and keep it down."), Step(controls: all, text: "Strike the pad whose sound should go, then let ● go."),
            Step(controls: [play], text: "Wrong one? Hold ▶ while it plays: it comes back.")]),
        Job(name: "Empty the pattern", steps: [
            Step(controls: [rec], text: "Hold ● for a second and let go without striking a pad."), Step(controls: [play], text: "Changed your mind? Hold ▶ while it plays.")]),
        Job(name: "Repeat by itself", steps: [
            Step(controls: [act], text: "Press NOTE REPEAT: REPEAT is on."), Step(controls: [.knob(0)], text: "Knob 1 picks how many hits to the bar."),
            Step(controls: all, text: "Hold a pad: it strikes in time."), Step(controls: [more], text: "Hold >: with LATCH on it goes on after you let go.")]),
        Job(name: "Play the ARP", steps: [
            Step(controls: [act], text: "On a synth, hold NOTE REPEAT: the ARP is on."), Step(controls: all, text: "Hold a few pads together."), Step(controls: [.knob(0)], text: "Knob 1 is its speed.")]),
        Job(name: "Keep a loop", steps: [
            Step(controls: [less], text: "Hold <: the pads are on LOOPS."), Step(controls: all, text: "Press an empty pad: it keeps the loop that plays."),
            Step(controls: all, text: "Hold a full pad: its loop plays until you let go."), Step(controls: [less], text: "Hold < again to go back.")]),
        Job(name: "Guitar or voice", steps: [
            Step(controls: [more], text: "Press > until the pads are on INPUT."), Step(controls: [.knob(0)], text: "Knob 1 is the length: 1, 2 or 4 bars."),
            Step(controls: [rec], text: "Press ● and wait for the count, then play or sing.")]),
        Job(name: "Walk the screen", steps: [
            Step(controls: [.knob(7)], text: "Knob 8 goes from block to block."), Step(controls: [.knob(6)], text: "Knob 7 goes through the controls of the block."),
            Step(controls: [act], text: "NOTE REPEAT presses a button, or takes a knob in hand. Held, it puts a knob back to its default.")]),
    ]

    var knobBank = 0
    var padBank = 0
    var shown = Control.knob(4)
    /// The control in the hand, bright for a moment.
    private(set) var touched: Control?
    private(set) var job: Int?
    private(set) var step = 0
    @ObservationIgnored private var fade: DispatchWorkItem?
    @ObservationIgnored private var lastAt = 0.0
    @ObservationIgnored private var last: Control?

    var asked: [Control] { job.map { PadMapModel.jobs[$0].steps[step].controls } ?? [] }

    func begin(_ index: Int?) { job = index == job ? nil : index; step = 0; last = nil }
    func go(_ by: Int) {
        guard let job else { return }
        if step + by >= PadMapModel.jobs[job].steps.count { begin(nil) } else { step = max(0, step + by) }
    }
    func press(_ control: Control) {
        shown = control; begin(nil)
        if control == .key(1) { padBank = 1 - padBank } else if control == .key(2) { knobBank = 1 - knobBank }
    }

    /// The control of the device a message came from.
    static func control(_ kind: MIDIBinding.Kind, _ channel: Int, _ number: Int) -> (control: Control, bank: Int)? {
        if kind == .note, channel == 9, (36..<68).contains(number) { return (.pad((number - 36) % 16), (number - 36) / 16) }
        guard kind == .cc, channel == 0 else { return nil }
        if (30..<46).contains(number) { return (.knob((number - 30) % 8), (number - 30) / 8) }
        return keys.firstIndex { $0.cc == number }.map { (.key($0), 0) }
    }

    /// Something was moved or pressed on the device.
    func heard(_ b: MIDIBinding, down: Bool) {
        guard let (control, bank) = PadMapModel.control(b.kind, b.channel, b.number) else { return }
        var isKnob = false
        switch control {
        case .knob: isKnob = true; if knobBank != bank { knobBank = bank }
        case .pad: if down, padBank != bank { padBank = bank }
        case .key: break
        }
        guard down || isKnob else { return }
        // A knob sends dozens of numbers in one turn: they are one touch.
        let now = CACurrentMediaTime(), fresh = control != last || now - lastAt > 0.8 || !isKnob
        last = control; lastAt = now
        if touched != control { touched = control }
        fade?.cancel()
        let end = DispatchWorkItem { [weak self] in self?.touched = nil }
        fade = end
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: end)
        if job == nil { if shown != control { shown = control } } else if fresh, asked.contains(control) { go(1) }
    }

    // MARK: words

    private static let knobWords: [String: (String, String)] = [
        "cutoff": ("CUTOFF", "Opens and closes the synth's own filter: dark to the left, bright to the right."),
        "reso": ("RESO", "Brings out the note the filter stands on. High up it sings by itself."),
        "env": ("ENV", "How far each note opens the filter: for basses with a bite."),
        "ar": ("RELEASE", "How long the sound takes to end when a pad is let go."),
        "aa": ("ATTACK", "How slowly the sound comes in."),
        "lfoRate": ("LFO RATE", "How fast the wobble is. It is heard when LFO→CUT is up."),
        "lfoCut": ("LFO→CUT", "How far the LFO moves the filter: the wobble."),
        "volume": ("LEVEL", "How loud this synth is."),
        "lo": ("LOW", "The bass of the drums' channel."), "mid": ("MID", "The middle of the drums' channel."), "hi": ("HIGH", "The top of the drums' channel."),
        "tone": ("TONE", "Darker or brighter."), "trim": ("TRIM", "How loud the guitar or the microphone comes in."),
        "comp": ("COMP", "Brings quiet and loud closer together."), "drive": ("DRIVE", "Warmth and dirt."), "gate": ("GATE", "Silences the hum while you do not play."),
    ]

    /// A knob as it is connected now: its short name, what it does, and the control it turns.
    static func knob(_ i: Int, bank: Int, app: AppModel) -> (name: String, text: String, param: Param?) {
        guard let b = app.midi.bindings.first(where: { $0.kind == .cc && $0.channel == 0 && $0.number == 30 + bank * 8 + i }) else { return ("–", "Not connected. SET UP SMC-PAD in the MIDI tab connects everything.", nil) }
        let input = app.pads.inputInHand
        switch b.target {
        case "step.speed":
            if input != nil { return ("LOOP", "How long the recording is: 1, 2 or 4 bars.", nil) }
            return ("REPEAT", "How many hits to the bar a held pad makes. While the ARP runs, the ARP's speed. NOTE REPEAT switches it on.", nil)
        case "step.gate": return ("GATE", "How long a repeated note lasts.", nil)
        case "step.arp": return ("ARP WAY", "The way the ARP goes through the notes: up, down, both, or by chance.", nil)
        case "walk.x": return ("CONTROL", "Walks through the controls of the block on screen. With a knob in hand it turns it finely.", nil)
        case "walk.y": return ("BLOCK", "Walks the screen from block to block. With a knob in hand it turns it coarsely.", nil)
        default: break
        }
        guard let p = app.pads.param(ofKnob: b.target) ?? Registry.shared.params[b.target] else { return ("–", "Nothing to turn here now.", nil) }
        if b.target == PadsModel.channelFilter { return ("FILTER", "Always this knob: the filter of the mixer channel the pads play into. It is off in the middle; left takes the top away, right the bass.", p) }
        for (n, unit) in app.fx.enumerated() where unit.mix === p { return ("FX \(n + 1)", "How much of effect unit \(n + 1) is heard.", p) }
        for strip in app.strips where strip.fader === p { return ("LEVEL", "The fader of the channel the pads play into.", p) }
        if let w = knobWords[p.id.split(separator: ".").last.map(String.init) ?? ""] { return (w.0, w.1, p) }
        return (p.name.uppercased(), Registry.shared.title(p.id), p)
    }

    static func pad(_ i: Int, bank: Int, app: AppModel) -> (name: String, text: String, color: Color) {
        let pads = app.pads
        if bank == 1 { return (DrumKit.names[i], "The second bank is always the drums, whatever the pads play.", Theme.families[DrumKit.family(i)]) }
        let text: String = switch pads.target {
        case .drums: "Plays this drum. Held with REPEAT on it goes on in time. Struck while ● is held, it is erased."
        case .input: "While you record a guitar or a voice the pads go on playing the drums."
        case .instrument(let n): app.instrument(n)?.kit != nil ? "Plays this drum of the second kit." : "A note of the KEY and SCALE you picked; the white ones are the key's own note. With LATCH one press holds it, the next ends it."
        case .loops: "Empty: a press keeps the loop that plays. Full: held, its loop plays; let go, the old one is back."
        case .split: "The two lower rows are the drums, the two upper ones notes or effects."
        case .fx: "Held, the effect is on. The last pad of a row is the whole unit."
        case .stage: "The top row goes to a scene; the others put the desk as you saved it."
        }
        return (pads.label(i), text, pads.color(i))
    }

    static func key(_ i: Int) -> (press: String, hold: String?) {
        switch i {
        case 0: ("Bluetooth of the device. Sends nothing to Puls.", nil)
        case 1: ("First or second bank of the pads. The second is always the drums.", nil)
        case 2: ("First or second bank of the knobs. Knobs 7 and 8 are the same on both.", nil)
        case 3: ("The pads go to what stands before: drums, synths, inputs, LOOPS, SPLIT, FX, STAGE.", "LOOPS, and back again.")
        case 4: ("The pads go to the next one.", "LATCH on or off.")
        case 5: ("The sequencer starts from the top.", "While it plays: takes back the last recording or erasing.")
        case 6: ("Everything stops: sequencer, recording, loops and latched notes.", nil)
        case 7: ("Records what you play: counted in while its light blinks. On INPUT, records the guitar or the voice. Again: ends it.", "Erases: a pad struck meanwhile loses its sound; let go without one, the whole pattern is emptied.")
        case 8: ("Belongs to the device. With < the light script, with ● the factory program.", nil)
        default: ("REPEAT on or off. While the walk's frame is on screen: presses what is in it.", "On a synth the ARP. In the walk: a knob back to its default.")
        }
    }
}

/// PAD MAP: the SMC-PAD drawn as it is connected now. What is touched on the device lights up here.
struct PadMapView: View {
    @Environment(AppModel.self) private var app
    private let map = PadMapModel.shared

    var body: some View {
        let pads = app.pads, targets = pads.targets
        VStack(spacing: 12) {
            HStack(spacing: 6) {
                Text("PADS PLAY").font(Theme.label(11)).foregroundStyle(Theme.dim)
                ForEach(Array(targets.enumerated()), id: \.offset) { _, t in
                    Chip(text: pads.name(of: t).uppercased(), on: t == pads.target, tint: Zone.pads.color) { pads.go(to: t) }.fixedSize()
                }
                Spacer(minLength: 0)
            }
            .frame(height: 24)
            HStack(alignment: .top, spacing: 14) {
                device.aspectRatio(1.5, contentMode: .fit)
                words.frame(width: 270).frame(maxHeight: .infinity)
            }
            HStack(spacing: 6) {
                Text("HOW DO I").font(Theme.label(11)).foregroundStyle(Theme.dim)
                ForEach(PadMapModel.jobs.indices, id: \.self) { i in
                    Chip(text: PadMapModel.jobs[i].name, on: map.job == i, tint: .yellow) { map.begin(i) }
                }
            }
            .frame(height: 26)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(white: 0.05))
    }

    /// Everything on the device, in shares of its size.
    private var device: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 20).fill(LinearGradient(colors: [Color(white: 0.17), Color(white: 0.09)], startPoint: .top, endPoint: .bottom))
                    .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Color(white: 0.3), lineWidth: 1))
                ForEach(0..<8, id: \.self) { i in
                    PadMapKnob(i: i).frame(width: w * 0.135, height: h * 0.225).position(x: w * (0.095 + Double(i % 2) * 0.145), y: h * (0.86 - Double(i / 2) * 0.24))
                }
                ForEach(0..<16, id: \.self) { i in
                    PadMapPad(i: i).frame(width: w * 0.112, height: h * 0.215).position(x: w * (0.395 + Double(i % 4) * 0.12), y: h * (0.86 - Double(i / 4) * 0.24))
                }
                ForEach(0..<10, id: \.self) { i in
                    PadMapKey(i: i).frame(width: w * 0.145, height: h * 0.075).position(x: w * 0.905, y: h * (0.085 + Double(i) * 0.0922))
                }
            }
        }
    }

    @ViewBuilder private var words: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let job = map.job {
                let steps = PadMapModel.jobs[job].steps
                title(PadMapModel.jobs[job].name)
                part("Step \(map.step + 1) of \(steps.count)", steps[map.step].text)
                Text("Do it on the pad: the next step comes by itself.").font(Theme.label(11)).foregroundStyle(Theme.dim)
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    Chip(text: "BACK") { map.go(-1) }.frame(width: 70).disabled(map.step == 0)
                    Chip(text: map.step == steps.count - 1 ? "DONE" : "NEXT", on: true, tint: .yellow) { map.go(1) }.frame(width: 70)
                }
                .frame(height: 28)
            } else {
                switch map.shown {
                case .knob(let i):
                    let k = PadMapModel.knob(i, bank: map.knobBank, app: app), other = PadMapModel.knob(i, bank: 1 - map.knobBank, app: app)
                    title("Knob \(i + 1): \(k.name)")
                    if let p = k.param { Text(p.text(p.value)).font(Theme.mono(15)).foregroundStyle(Zone.pads.color) }
                    part("Turn it", k.text)
                    if i < 6 { part("On knob bank \(2 - map.knobBank)", other.name == "–" ? other.text : "\(other.name). \(other.text)") }
                case .pad(let i):
                    let p = PadMapModel.pad(i, bank: map.padBank, app: app)
                    title("Pad \(i + 1)" + (p.name.isEmpty ? "" : ": \(p.name)"))
                    part("Press it", p.text)
                case .key(let i):
                    let k = PadMapModel.key(i)
                    title(PadMapModel.keys[i].name)
                    part("Press it", k.press)
                    if let hold = k.hold { part("Hold it", hold) }
                }
                Spacer(minLength: 0)
                Text("Touch something on the pad, or click it here.").font(Theme.label(11)).foregroundStyle(Theme.dim)
            }
        }
        .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color(white: 0.1)))
    }
    private func title(_ s: String) -> some View { Text(s).font(.system(size: 21, weight: .bold)).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true) }
    private func part(_ head: String, _ s: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(head).font(Theme.label(12)).foregroundStyle(.yellow)
            Text(s).font(.system(size: 14)).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The rim of a control: bright while it is touched, yellow when a step asks for it, white when it is the one described.
private func rim(_ c: PadMapModel.Control) -> (color: Color, width: CGFloat) {
    let map = PadMapModel.shared
    if map.touched == c { return (.white, 4) }
    if map.job != nil { return map.asked.contains(c) ? (.yellow, 4) : (.black.opacity(0.6), 1.5) }
    return map.shown == c ? (.yellow, 3) : (.black.opacity(0.6), 1.5)
}

private struct PadMapKnob: View {
    let i: Int
    @Environment(AppModel.self) private var app
    var body: some View {
        let map = PadMapModel.shared, k = PadMapModel.knob(i, bank: map.knobBank, app: app), edge = rim(.knob(i)), empty = k.name == "–"
        Button { map.press(.knob(i)) } label: {
            VStack(spacing: 3) {
                ZStack {
                    Circle().fill(RadialGradient(colors: [Color(white: 0.34), Color(white: 0.13)], center: .init(x: 0.35, y: 0.25), startRadius: 1, endRadius: 40))
                    // Where the control stands, for the ones that have a place.
                    if let p = k.param {
                        Capsule().fill(Zone.pads.color).frame(width: 3, height: 10).frame(maxHeight: .infinity, alignment: .top).padding(.top, 4)
                            .rotationEffect(.degrees(-135 + Double(p.value) * 270))
                    }
                    Text("\(i + 1)").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                    Circle().strokeBorder(edge.color, lineWidth: edge.width)
                }
                .aspectRatio(1, contentMode: .fit)
                Text(k.name).font(Theme.label(12)).foregroundStyle(empty ? Theme.faint : Zone.pads.color).lineLimit(1).minimumScaleFactor(0.6)
            }
            .opacity(empty ? 0.5 : 1).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel("Knob \(i + 1), \(k.name)")
    }
}

private struct PadMapPad: View {
    let i: Int
    @Environment(AppModel.self) private var app
    var body: some View {
        let map = PadMapModel.shared, p = PadMapModel.pad(i, bank: map.padBank, app: app), edge = rim(.pad(i))
        Button { map.press(.pad(i)) } label: {
            RoundedRectangle(cornerRadius: 8).fill(p.color.opacity(map.touched == .pad(i) ? 1 : 0.8))
                .overlay(alignment: .topLeading) { Text("\(i + 1)").font(Theme.label(10)).foregroundStyle(.black.opacity(0.7)).padding(6) }
                .overlay { Text(p.name).font(Theme.label(12)).foregroundStyle(.black).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.6).padding(.horizontal, 4) }
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(edge.color, lineWidth: edge.width) }
        }
        .buttonStyle(.plain).accessibilityLabel("Pad \(i + 1), \(p.name)")
    }
}

private struct PadMapKey: View {
    let i: Int
    var body: some View {
        let map = PadMapModel.shared, edge = rim(.key(i)), name = PadMapModel.keys[i].name
        Button { map.press(.key(i)) } label: {
            RoundedRectangle(cornerRadius: 6).fill(Color(white: 0.88))
                .overlay {
                    Text(name + (i == 1 ? " \(map.padBank + 1)" : i == 2 ? " \(map.knobBank + 1)" : "")).font(.system(size: name.count < 3 ? 14 : 11, weight: .semibold))
                        .foregroundStyle(i == 7 ? Color.red : .black).lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 4)
                }
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(edge.color, lineWidth: edge.width) }
        }
        .buttonStyle(.plain).accessibilityLabel(name)
    }
}

/// PAD MAP in a window of its own, beside Puls or on another display while the pads are played.
final class PadMapWindow: NSObject, NSWindowDelegate {
    static let shared = PadMapWindow()
    private var window: NSWindow?
    /// Whether the map is on screen: only then does it listen.
    static private(set) var isOpen = false

    func open() {
        if let window { window.orderFront(nil); return }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 660),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        w.title = "Puls — Pad map"
        w.isReleasedWhenClosed = false
        w.backgroundColor = NSColor(white: 0.05, alpha: 1)
        w.appearance = NSAppearance(named: .darkAqua)
        w.contentMinSize = NSSize(width: 900, height: 560)
        w.delegate = self
        w.contentView = NSHostingView(rootView: PadMapView().environment(AppModel.shared).preferredColorScheme(.dark))
        w.center()
        // The keyboard stays with Puls: the keys go on playing.
        w.orderFront(nil)
        window = w; PadMapWindow.isOpen = true
    }

    func windowWillClose(_ notification: Notification) { window?.contentView = nil; window = nil; PadMapWindow.isOpen = false; PadMapModel.shared.begin(nil) }
}
