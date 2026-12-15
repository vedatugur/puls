import SwiftUI
import AppKit

/// Set PULS_CHANGES=1 to print every view that re-evaluates and why. Used to find what keeps the window busy.
enum Debug {
    static let changes = ProcessInfo.processInfo.environment["PULS_CHANGES"] != nil
    static let noStage = ProcessInfo.processInfo.environment["PULS_NOSTAGE"] != nil
}

/// The one place colours, type and radii for the control surface come from.
enum Theme {
    static let panel = Color(red: 0.03, green: 0.035, blue: 0.055).opacity(0.72)
    static let stroke = Color.white.opacity(0.10)
    static let text = Color.white.opacity(0.94)
    static let dim = Color.white.opacity(0.62)
    static let faint = Color.white.opacity(0.30)
    static let well = Color.white.opacity(0.07)
    static let radius: CGFloat = 12
    static let press = Animation.easeOut(duration: 0.1)

    static func label(_ size: CGFloat = 9) -> Font { .system(size: size, weight: .semibold, design: .rounded) }
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .medium) -> Font { .system(size: size, weight: weight, design: .monospaced) }
}

/// A layout that takes exactly the space it is offered and never measures what is inside it.
///
/// SwiftUI's stacks and frames ask their children how big they want to be and where their
/// alignment guides are, and each nested level asks again for every question it is asked.
/// Twenty levels deep, one layout pass became millions of calls and the whole window
/// stuttered. A box answers for itself, so the questions stop there.
struct Box: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for v in subviews { v.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size)) }
    }
}

extension View {
    /// Puts the view in a `Box`: it fills the space it is given and stops layout questions from going deeper.
    func boxed() -> some View { Box { self } }
}

/// A hosting view that lets every click through to whatever is behind it, and keeps its
/// own redraws to itself: it never reports a new size or asks the views above it to lay out.
final class DisplayHost<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric) }
    override func invalidateIntrinsicContentSize() {}
    override var needsUpdateConstraints: Bool { get { false } set {} }
}

/// The plain view an island sits in. It has no size of its own and never tells the window
/// above it that anything changed, whatever the SwiftUI world inside it does.
final class IslandView<Content: View>: NSView {
    let host: DisplayHost<Content>

    init(_ content: Content) {
        host = DisplayHost(rootView: content)
        super.init(frame: .zero)
        host.sizingOptions = []
        host.autoresizingMask = [.width, .height]
        addSubview(host)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric) }
    override func invalidateIntrinsicContentSize() {}
    override var needsUpdateConstraints: Bool { get { false } set {} }
    // The host inside follows this view's size through its resizing mask, so no layout pass is ever needed here.
    override var needsLayout: Bool { get { false } set {} }
    /// Set for a control that is moved by hand; display-only islands leave it empty and let clicks through.
    var hand: Hand?
    /// Set for a surface that wants to know where it is pressed (the sequencer's grid).
    var touch: Touch?

    /// Where an event is in the window, in points from the top-left: the same space SwiftUI's global frames use.
    private func place(_ event: NSEvent) -> CGPoint {
        let height = window?.contentView?.bounds.height ?? 0
        return CGPoint(x: event.locationInWindow.x, y: height - event.locationInWindow.y)
    }
    private var origin: NSPoint = .zero
    /// The value the control had when the press began; kept here because the hand is replaced on every redraw.
    private var from: Float?

    override func hitTest(_ point: NSPoint) -> NSView? { (hand != nil || touch != nil) && frame.contains(point) ? self : nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        if let touch { touch.down(place(event), event.clickCount, event.modifierFlags.contains(.shift)); return }
        guard let hand else { return }
        origin = event.locationInWindow
        from = hand.press(event.clickCount)
    }

    override func mouseDragged(with event: NSEvent) {
        if let touch { touch.move(place(event)); return }
        guard let from, let hand else { return }
        // The surface may be drawn scaled to fit the window: hand over the move in the control's own points.
        let shown = convert(bounds, to: nil)
        let k = shown.width > 0 ? bounds.width / shown.width : 1
        hand.move(from, CGSize(width: (event.locationInWindow.x - origin.x) * k, height: -(event.locationInWindow.y - origin.y) * k))
    }

    override func mouseUp(with event: NSEvent) {
        if let touch { touch.up(place(event)); return }
        guard from != nil else { return }
        from = nil
        hand?.release()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        host.frame = bounds
    }
}

/// A press on a surface, with where it is: window points from the top-left, the click count and whether Shift is held.
struct Touch {
    let down: (CGPoint, Int, Bool) -> Void
    let move: (CGPoint) -> Void
    let up: (CGPoint) -> Void
}

/// How a knob or fader takes the mouse. The island hands these over straight from the window,
/// so a drag never waits on the layout of the views around it.
struct Hand {
    /// A press with its click count; answers the value the drag starts from, or nothing when no drag starts.
    let press: (Int) -> Float?
    /// The starting value, and how far the pointer is from where it went down (the control's own points, y downward).
    let move: (Float, CGSize) -> Void
    let release: () -> Void

    /// The usual hand of a control bound to a value: double click resets, a click while MIDI learn is on picks it.
    static func on(_ param: Param, began: @escaping () -> Void = {}, ended: @escaping () -> Void = {}, value: @escaping (Float, CGSize) -> Float) -> Hand {
        Hand(
            press: { clicks in
                if AppModel.shared.midi.learning { AppModel.shared.midi.learnTarget = param.id; return nil }
                if clicks == 2 { param.reset(); AppModel.shared.saveSoon(); return nil }
                param.held = true
                began()
                return param.value
            },
            move: { from, t in param.set(value(from, t)) },
            release: {
                param.held = false
                ended()
                AppModel.shared.saveSoon()
            })
    }
}

/// Something that redraws many times a second, kept in a small SwiftUI world of its own.
///
/// A meter or a waveform that redraws inside the main window makes every container above
/// it check its layout again, sixty times a second, all the way to the window. Inside an
/// island the redraw stays inside; the main window sees a still rectangle. An island only
/// shows things: presses pass through it to the gestures attached around it.
struct Island<Content: View>: NSViewRepresentable {
    let hand: Hand?
    let touch: Touch?
    let content: Content

    init(hand: Hand? = nil, touch: Touch? = nil, @ViewBuilder _ content: () -> Content) {
        self.hand = hand
        self.touch = touch
        self.content = content()
    }

    func makeNSView(context: Context) -> IslandView<Content> {
        let v = IslandView(content)
        v.hand = hand
        v.touch = touch
        return v
    }

    func updateNSView(_ nsView: IslandView<Content>, context: Context) {
        nsView.host.rootView = content
        nsView.hand = hand
        nsView.touch = touch
    }

    /// The island takes the space it is offered; SwiftUI never has to ask the view inside.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: IslandView<Content>, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}

/// A translucent panel: the stage shows through it, dimmed enough to keep the controls readable.
struct Panel<Content: View>: View {
    let title: String
    let zone: Zone
    var trailing: AnyView?
    @ViewBuilder var content: Content

    init(_ title: String, _ zone: Zone, trailing: AnyView? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.zone = zone
        self.trailing = trailing
        self.content = content()
    }

    var body: some View {
        let _ = Debug.changes ? Self._printChanges() : ()
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle().fill(zone.color).frame(width: 6, height: 6).shadow(color: zone.color, radius: 3)
                Text(title).font(Theme.label(10)).tracking(1.2).foregroundStyle(Theme.dim)
                Spacer(minLength: 4)
                if let trailing { trailing }
            }
            .frame(height: 18)
            content.boxed()
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).fill(Theme.panel))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.stroke, lineWidth: 1))
    }
}

/// In MIDI learn mode every control wears this: tap it, then move the hardware control.
struct Learnable: ViewModifier {
    let id: String
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content.overlay {
            if app.midi.learning {
                let selected = app.midi.learnTarget == id
                let bound = app.midi.binding(for: id) != nil
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(selected ? Color.yellow : (bound ? Color.green : Color.white.opacity(0.45)),
                                  style: StrokeStyle(lineWidth: selected ? 2 : 1, dash: selected || bound ? [] : [3, 3]))
                    .background(RoundedRectangle(cornerRadius: 6).fill(selected ? Color.yellow.opacity(0.18) : Color.black.opacity(0.01)))
                    .contentShape(Rectangle())
                    .onTapGesture { app.midi.learnTarget = id }
            }
        }
    }
}

/// What a knob looks like. It lives in an island and watches the value itself, so a knob
/// turned by a script, by sync or by MIDI redraws alone, without the window around it.
struct KnobFace: View {
    let param: Param
    let size: CGFloat
    let label: String?
    let showValue: Bool

    var body: some View {
        let v = CGFloat(param.value)
        let color = param.zone.color
        let from = param.bipolar ? min(0.5, v) : 0
        let to = param.bipolar ? max(0.5, v) : v
        VStack(spacing: 1) {
            ZStack {
                Circle().trim(from: 0, to: 0.75).rotation(.degrees(135))
                    .stroke(Color.white.opacity(0.14), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                Circle().trim(from: from * 0.75, to: max(from * 0.75 + 0.001, to * 0.75)).rotation(.degrees(135))
                    .stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .shadow(color: color.opacity(0.9), radius: 3)
                Circle()
                    .fill(RadialGradient(colors: [Color(white: 0.26), Color(white: 0.06)], center: UnitPoint(x: 0.35, y: 0.3),
                                         startRadius: 0, endRadius: size * 0.5))
                    .padding(size * 0.15)
                Capsule().fill(Color.white).frame(width: 2, height: size * 0.17)
                    .offset(y: -size * 0.21)
                    .rotationEffect(.degrees(-135 + 270 * v))
            }
            .frame(width: size, height: size)
            Text(showValue ? param.display : (label ?? param.name))
                .font(Theme.label(8.5))
                .foregroundStyle(showValue ? color : Theme.dim)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: size + 6, height: 11)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement()
        .accessibilityLabel("\(Registry.zoneName(param.zone)) \(param.name)")
        .accessibilityValue(param.display)
        .accessibilityAdjustableAction { direction in
            param.set(param.value + (direction == .increment ? 0.05 : -0.05))
        }
    }
}

struct Knob: View {
    let param: Param
    var size: CGFloat = 42
    var label: String?
    @State private var start: Float?
    @State private var hover = false

    var body: some View {
        let _ = Debug.changes ? Self._printChanges() : ()
        // This shell never reads the value: it only takes the hand. The face redraws on its own.
        Island(hand: Hand.on(param, began: { start = param.value }, ended: { start = nil }) { from, t in
            let fine = NSEvent.modifierFlags.contains(.shift)
            return from + Float(-t.height + t.width * 0.4) / (fine ? 900 : 170)
        }) { KnobFace(param: param, size: size, label: label, showValue: start != nil || hover) }
            .frame(width: size + 6, height: size + 12)
            .onHover { hover = $0 }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { param.frame = $0 }
            .onDisappear { param.frame = .zero; param.held = false }
            .modifier(Learnable(id: param.id))
            .help("\(param.name): sürükle ya da üstünde iki parmakla kaydır. Shift ince ayar, çift tık varsayılan.")
    }
}

struct VFaderFace: View {
    let param: Param
    let cap: CGFloat
    let inverted: Bool

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height, w = geo.size.width
            let travel = max(1, h - cap)
            let y = (inverted ? CGFloat(param.value) : 1 - CGFloat(param.value)) * travel
            let color = param.zone.color
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 2).fill(Color.white.opacity(0.10)).frame(width: 4, height: h).frame(maxWidth: .infinity)
                if param.bipolar {
                    let mid = travel / 2 + cap / 2
                    RoundedRectangle(cornerRadius: 2).fill(color.opacity(0.8))
                        .frame(width: 4, height: abs(y + cap / 2 - mid))
                        .offset(y: min(y + cap / 2, mid))
                        .frame(maxWidth: .infinity)
                    Rectangle().fill(Color.white.opacity(0.35)).frame(width: w * 0.7, height: 1).offset(y: mid).frame(maxWidth: .infinity)
                } else {
                    RoundedRectangle(cornerRadius: 2).fill(color.opacity(0.8))
                        .frame(width: 4, height: max(0, h - y - cap / 2))
                        .offset(y: y + cap / 2)
                        .frame(maxWidth: .infinity)
                }
                RoundedRectangle(cornerRadius: 4)
                    .fill(LinearGradient(colors: [Color(white: 0.38), Color(white: 0.14)], startPoint: .top, endPoint: .bottom))
                    .overlay(Rectangle().fill(color).frame(height: 2).shadow(color: color, radius: 3))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.white.opacity(0.25), lineWidth: 1))
                    .frame(width: w, height: cap)
                    .offset(y: y)
            }
        }
    }
}

struct VFader: View {
    let param: Param
    var cap: CGFloat = 20
    /// A DJ tempo fader runs the other way: pull it toward you to speed up.
    var inverted = false
    @State private var start: Float?

    var body: some View {
        let _ = Debug.changes ? Self._printChanges() : ()
        GeometryReader { geo in
            let travel = max(1, geo.size.height - cap)
            Island(hand: Hand.on(param) { from, t in
                let fine: CGFloat = NSEvent.modifierFlags.contains(.shift) ? 0.2 : 1
                return from + (inverted ? 1 : -1) * Float(t.height / travel * fine)
            }) { VFaderFace(param: param, cap: cap, inverted: inverted) }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { param.frame = $0 }
            .onDisappear { param.frame = .zero; param.held = false }
        .modifier(Learnable(id: param.id))
    }
}

struct HFaderFace: View {
    let param: Param
    let cap: CGFloat

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let travel = max(1, w - cap)
            let x = CGFloat(param.value) * travel
            let color = param.zone.color
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2).fill(Color.white.opacity(0.10)).frame(width: w, height: 4).frame(maxHeight: .infinity)
                Rectangle().fill(Color.white.opacity(0.35)).frame(width: 1, height: h * 0.7).offset(x: w / 2).frame(maxHeight: .infinity)
                RoundedRectangle(cornerRadius: 4)
                    .fill(LinearGradient(colors: [Color(white: 0.38), Color(white: 0.14)], startPoint: .top, endPoint: .bottom))
                    .overlay(Rectangle().fill(color).frame(width: 2).shadow(color: color, radius: 3))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.white.opacity(0.25), lineWidth: 1))
                    .frame(width: cap, height: h)
                    .offset(x: x)
            }
        }
    }
}

struct HFader: View {
    let param: Param
    var cap: CGFloat = 34
    @State private var start: Float?

    var body: some View {
        let _ = Debug.changes ? Self._printChanges() : ()
        GeometryReader { geo in
            let travel = max(1, geo.size.width - cap)
            Island(hand: Hand.on(param) { from, t in from + Float(t.width / travel) }) { HFaderFace(param: param, cap: cap) }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { param.frame = $0 }
            .onDisappear { param.frame = .zero; param.held = false }
        .modifier(Learnable(id: param.id))
    }
}

/// A button that lights up. Reports press and release, so held buttons (cue, nudge) work.
struct Pad: View {
    let trigger: Trigger
    var label: String?
    var symbol: String?
    var tint: Color?
    @State private var pointerDown = false

    var body: some View {
        let _ = Debug.changes ? Self._printChanges() : ()
        Button {
            // A pointer press was already handled on the way down; anything else (VoiceOver,
            // a keyboard activation) arrives here as a whole click.
            if pointerDown { pointerDown = false } else { trigger.press(); trigger.release() }
        } label: {
            Group {
                if let symbol { Image(systemName: symbol).font(.system(size: 11, weight: .bold)) }
                else { Text(label ?? trigger.name).font(Theme.label(9.5)).lineLimit(1).minimumScaleFactor(0.6) }
            }
            .padding(.horizontal, 3)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(PadStyle(on: trigger.isOn, tint: tint ?? trigger.zone.color) { pressed in
            if pressed {
                pointerDown = true
                trigger.press()
            } else {
                trigger.release()
                DispatchQueue.main.async { pointerDown = false }
            }
        })
        .accessibilityLabel("\(Registry.zoneName(trigger.zone)) \(trigger.name)")
        .accessibilityValue(trigger.isOn ? "açık" : "kapalı")
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { trigger.frame = $0 }
        .onDisappear { trigger.frame = .zero }
        .modifier(Learnable(id: trigger.id))
    }
}

struct PadStyle: ButtonStyle {
    let on: Bool
    let tint: Color
    let changed: (Bool) -> Void

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        configuration.label
            .foregroundStyle(on ? Color.black : Theme.text)
            .background(RoundedRectangle(cornerRadius: 6).fill(on ? tint : Color.white.opacity(pressed ? 0.24 : 0.08)))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(on ? tint : tint.opacity(0.35), lineWidth: 1))
            .shadow(color: on ? tint.opacity(0.75) : .clear, radius: 6)
            .scaleEffect(pressed ? 0.96 : 1)
            .animation(Theme.press, value: pressed)
            .onChange(of: pressed) { _, now in changed(now) }
    }
}

/// A plain button for things that are not performance controls (menus, settings).
struct Chip: View {
    let text: String
    var on = false
    var tint: Color = .white
    let action: () -> Void

    var body: some View {
        let _ = Debug.changes ? Self._printChanges() : ()
        Button(action: action) {
            Text(text).font(Theme.label(9.5)).lineLimit(1).minimumScaleFactor(0.6)
                .foregroundStyle(on ? Color.black : Theme.text)
                .padding(.horizontal, 7)
                .frame(maxHeight: .infinity)
                .frame(minWidth: 22)
                .background(RoundedRectangle(cornerRadius: 6).fill(on ? tint : Color.white.opacity(0.08)))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(on ? tint : Color.white.opacity(0.16), lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A level meter. `level` is read every frame, outside SwiftUI's change tracking.
struct Meter: View {
    let level: () -> Float
    var color: Color = .green

    var body: some View {
        let _ = Debug.changes ? Self._printChanges() : ()
        Island { drawing }
    }

    private var drawing: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
            Canvas { ctx, size in
                let db = linToDb(level())
                let v = CGFloat(min(1, max(0, (db + 48) / 51)))
                let segs = max(6, Int(size.height / 4))
                let lit = Int(v * CGFloat(segs))
                for i in 0..<segs {
                    let y = size.height - CGFloat(i + 1) * (size.height / CGFloat(segs))
                    let rect = CGRect(x: 0, y: y + 0.5, width: size.width, height: size.height / CGFloat(segs) - 1)
                    let frac = Double(i) / Double(segs)
                    let c: Color = frac > 0.92 ? .red : (frac > 0.78 ? .yellow : color)
                    ctx.fill(Path(rect), with: .color(i < lit ? c : Color.white.opacity(0.08)))
                }
            }
        }
    }
}

/// A row of mutually exclusive choices.
struct Segments: View {
    let options: [String]
    let selected: Int
    var tint: Color = .white
    let pick: (Int) -> Void

    var body: some View {
        let _ = Debug.changes ? Self._printChanges() : ()
        HStack(spacing: 2) {
            ForEach(options.indices, id: \.self) { i in
                Chip(text: options[i], on: i == selected, tint: tint) { pick(i) }
            }
        }
    }
}
