import SwiftUI
import AppKit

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
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle().fill(zone.color).frame(width: 6, height: 6).shadow(color: zone.color, radius: 3)
                Text(title).font(Theme.label(10)).tracking(1.2).foregroundStyle(Theme.dim)
                Spacer(minLength: 4)
                if let trailing { trailing }
            }
            content
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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

struct Knob: View {
    let param: Param
    var size: CGFloat = 42
    var label: String?
    @State private var start: Float?
    @State private var hover = false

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
            Text(start != nil || hover ? param.display : (label ?? param.name))
                .font(Theme.label(8.5))
                .foregroundStyle(start != nil ? color : Theme.dim)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: size + 6)
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { g in
                    if start == nil { start = param.value }
                    let fine = NSEvent.modifierFlags.contains(.shift)
                    let d = Float(-g.translation.height + g.translation.width * 0.4) / (fine ? 900 : 170)
                    param.set((start ?? 0) + d)
                }
                .onEnded { _ in
                    start = nil
                    AppModel.shared.saveSoon()
                }
        )
        .simultaneousGesture(TapGesture(count: 2).onEnded { param.reset() })
        .onHover { hover = $0 }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { param.frame = $0 }
        .modifier(Learnable(id: param.id))
        .accessibilityElement()
        .accessibilityLabel("\(Registry.zoneName(param.zone)) \(param.name)")
        .accessibilityValue(param.display)
        .accessibilityAdjustableAction { direction in
            param.set(param.value + (direction == .increment ? 0.05 : -0.05))
        }
        .help("\(param.name): sürükle. Shift ince ayar, çift tık varsayılan.")
    }
}

struct VFader: View {
    let param: Param
    var cap: CGFloat = 20
    /// A DJ tempo fader runs the other way: pull it toward you to speed up.
    var inverted = false
    @State private var start: Float?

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
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        if start == nil { start = param.value }
                        let fine = NSEvent.modifierFlags.contains(.shift) ? 0.2 : 1.0
                        param.set((start ?? 0) + (inverted ? 1 : -1) * Float(g.translation.height / travel * fine))
                    }
                    .onEnded { _ in start = nil; AppModel.shared.saveSoon() }
            )
            .simultaneousGesture(TapGesture(count: 2).onEnded { param.reset() })
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { param.frame = $0 }
        .modifier(Learnable(id: param.id))
    }
}

struct HFader: View {
    let param: Param
    var cap: CGFloat = 34
    @State private var start: Float?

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
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        if start == nil { start = param.value }
                        param.set((start ?? 0) + Float(g.translation.width / travel))
                    }
                    .onEnded { _ in start = nil }
            )
            .simultaneousGesture(TapGesture(count: 2).onEnded { param.reset() })
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { param.frame = $0 }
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
        HStack(spacing: 2) {
            ForEach(options.indices, id: \.self) { i in
                Chip(text: options[i], on: i == selected, tint: tint) { pick(i) }
            }
        }
    }
}
