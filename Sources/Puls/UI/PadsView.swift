import SwiftUI

/// The 4×4 pads. Pad 1 is bottom-left, as on a drum machine; in step mode the grid reads
/// like text instead, step 1 at the top left.
struct PadsView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let _ = Debug.changes ? Self._printChanges() : ()
        let pads = app.pads
        VStack(spacing: 5) {
            Segments(options: PadsModel.Mode.allCases.map(\.title), selected: pads.mode.rawValue, tint: Zone.pads.color) {
                pads.mode = PadsModel.Mode(rawValue: $0) ?? .drum
                app.saveSoon()
            }
            .frame(height: 20)
            controls.boxed().frame(height: 20)
            // The pads are drawn in one canvas: redrawing it costs no layout. The hit areas
            // on top never change, so the thirty redraws a second stay cheap.
            ZStack {
                Island {
                    TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
                        Canvas { ctx, size in PadsView.draw(&ctx, size, pads, timeline.date.timeIntervalSinceReferenceDate) }
                    }
                }
                VStack(spacing: PadsView.gap) {
                    ForEach(0..<4, id: \.self) { row in
                        HStack(spacing: PadsView.gap) {
                            ForEach(0..<4, id: \.self) { col in
                                PadCell(pad: (3 - row) * 4 + col)
                            }
                        }
                    }
                }
            }
        }
    }

    static let gap: CGFloat = 4

    static func draw(_ ctx: inout GraphicsContext, _ size: CGSize, _ pads: PadsModel, _ now: Double) {
        let w = (size.width - gap * 3) / 4, h = (size.height - gap * 3) / 4
        let step = pads.drums.currentStep
        for row in 0..<4 {
            for col in 0..<4 {
                let pad = (3 - row) * 4 + col
                let rect = CGRect(x: CGFloat(col) * (w + gap), y: CGFloat(row) * (h + gap), width: w, height: h)
                let color = pads.color(pad)
                let lit = pads.lit(pad)
                let glow = pads.glow(pad, now: now)
                let stepNumber = row * 4 + col
                let playhead = pads.mode == .steps && pads.running && step == stepNumber
                let base: Double = lit ? 0.72 : (pads.mode == .steps && stepNumber % 4 == 0 ? 0.22 : 0.13)
                let enabled = pads.enabled(pad)
                let shape = Path(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 9, style: .continuous)
                ctx.fill(shape, with: .color(color.opacity(min(1, base + glow * 0.8))))
                ctx.stroke(shape, with: .color(playhead ? Color.white : color.opacity(enabled ? 0.7 : 0.2)), lineWidth: playhead ? 2 : 1)
                let bright = lit || glow > 0.45
                let text = Text(pads.label(pad))
                    .font(Theme.label(pads.mode == .steps ? 12 : 8.5))
                    .foregroundStyle(bright ? Color.black : Theme.text.opacity(enabled ? 1 : 0.3))
                ctx.draw(ctx.resolve(text), in: CGRect(x: rect.minX + 5, y: rect.maxY - 26, width: rect.width - 8, height: 22))
            }
        }
    }

    @ViewBuilder private var controls: some View {
        let pads = app.pads
        HStack(spacing: 4) {
            Pad(trigger: pads.run, label: pads.running ? "■ DİZİ" : "▶ DİZİ").frame(width: 52)
                .help("Adım diziciyi başlat ya da durdur; tempoyu çalan deck'ten alır")
            if pads.mode == .steps {
                Chip(text: "◀") { pads.selectSound(-1) }
                Text(DrumKit.names[pads.selected]).font(Theme.label(9.5)).foregroundStyle(pads.color(0)).lineLimit(1)
                    .minimumScaleFactor(0.7).frame(maxWidth: .infinity)
                Chip(text: "▶") { pads.selectSound(1) }
                Chip(text: "SİL") { pads.clear(pads.selected) }.help("Bu sesin adımlarını temizle")
            } else {
                Chip(text: "TEKRAR", on: pads.repeatOn, tint: Zone.pads.color) { pads.setRepeat(on: !pads.repeatOn) }
                    .help("Açıkken basılı tutulan davul pad'i tempoya kilitli tekrar eder")
                Segments(options: PadsModel.repeatNames, selected: pads.repeatRate, tint: .white) { pads.setRepeat(rate: $0) }
            }
        }
    }
}

/// The part of a pad that takes the hand: presses, drops, MIDI learn. It draws nothing.
struct PadCell: View {
    let pad: Int
    @Environment(AppModel.self) private var app
    @State private var down = false

    var body: some View {
        let _ = Debug.changes ? Self._printChanges() : ()
        let pads = app.pads
        Color.clear
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        guard !down else { return }
                        down = true
                        // Hit lower on the pad to play harder.
                        let t = pads.triggers[pad]
                        t.velocity = Float(min(1, max(0.35, 0.4 + g.location.y / max(1, t.frame.height) * 0.65)))
                        t.press()
                    }
                    .onEnded { _ in
                        down = false
                        pads.triggers[pad].release()
                    }
            )
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { pads.triggers[pad].frame = $0 }
            .modifier(Learnable(id: pads.triggers[pad].id))
            .dropDestination(for: URL.self) { urls, _ in
                guard pads.mode == .drum, let url = urls.first else { return false }
                pads.load(url, on: pad)
                return true
            }
            .contextMenu {
                if pads.mode == .drum, !pads.custom[pad].isEmpty {
                    Button("Kendi sesimi kaldır, hazır sese dön") { pads.resetSound(pad) }
                }
            }
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Pad \(pad + 1)")
            .accessibilityAction {
                pads.triggers[pad].press()
                pads.triggers[pad].release()
            }
    }
}
