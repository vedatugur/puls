import SwiftUI

/// The 4×4 pads. Pad 1 is bottom-left, as on a drum machine; in step mode the grid reads
/// like text instead, step 1 at the top left.
struct PadsView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let pads = app.pads
        VStack(spacing: 5) {
            Segments(options: PadsModel.Mode.allCases.map(\.title), selected: pads.mode.rawValue, tint: Zone.pads.color) {
                pads.mode = PadsModel.Mode(rawValue: $0) ?? .drum
                app.saveSoon()
            }
            .frame(height: 20)
            controls.frame(height: 20)
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
                let now = timeline.date.timeIntervalSinceReferenceDate
                VStack(spacing: 4) {
                    ForEach(0..<4, id: \.self) { row in
                        HStack(spacing: 4) {
                            ForEach(0..<4, id: \.self) { col in
                                PadCell(pad: (3 - row) * 4 + col, now: now)
                            }
                        }
                    }
                }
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

struct PadCell: View {
    let pad: Int
    let now: Double
    @Environment(AppModel.self) private var app
    @State private var down = false

    var body: some View {
        let pads = app.pads
        let _ = pads.gridVersion
        let color = pads.color(pad)
        let lit = pads.lit(pad)
        let glow = pads.glow(pad, now: now)
        let label = pads.label(pad)
        let stepNumber = (3 - pad / 4) * 4 + pad % 4
        let playhead = pads.mode == .steps && pads.running && pads.drums.currentStep == stepNumber
        let base: Double = lit ? 0.72 : (pads.mode == .steps && stepNumber % 4 == 0 ? 0.22 : 0.13)
        let bright = lit || glow > 0.45
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(color.opacity(min(1, base + glow * 0.8)))
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(playhead ? Color.white : color.opacity(pads.enabled(pad) ? 0.7 : 0.2), lineWidth: playhead ? 2 : 1)
            Text(label)
                .font(Theme.label(pads.mode == .steps ? 12 : 8.5))
                .foregroundStyle(bright ? Color.black : Theme.text.opacity(pads.enabled(pad) ? 1 : 0.3))
                .lineLimit(2).minimumScaleFactor(0.6).multilineTextAlignment(.leading)
                .padding(5)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .shadow(color: color.opacity(glow * 0.8), radius: 7)
        .scaleEffect(down ? 0.96 : 1)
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
        .accessibilityLabel("Pad \(pad + 1) \(label)")
        .accessibilityAction {
            pads.triggers[pad].press()
            pads.triggers[pad].release()
        }
    }
}
