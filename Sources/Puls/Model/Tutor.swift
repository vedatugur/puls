import Foundation
import Observation
import QuartzCore

/// Named places on the screen that are not a single control: a waveform, the keyboard, a
/// part of the sequencer. A caption can point at one by its name just as it points at a control.
final class Spots {
    static let shared = Spots()
    var frames: [String: CGRect] = [:]
}

/// Captions a performance writes on the screen as it plays, so the audience and anyone
/// learning the app can see what is being done and where.
@Observable
final class Tutor {
    /// The heading of the current part of the performance.
    var title = ""
    private(set) var text = ""
    /// The id of the control the caption points at, if any.
    private(set) var target = ""
    private(set) var step = 0

    @ObservationIgnored private var until: Double = 0
    /// Where the thing a caption points at is on screen right now. Kept up to date every frame,
    /// because the target may only appear (a tab opening) or move after the caption is shown.
    private(set) var shown: CGRect?

    /// Whether a playing file may show what it does: captions, the yellow frame around a control,
    /// and switching tabs or the pads' mode to where the action is. Off, a file only plays.
    var guiding: Bool = UserDefaults.standard.object(forKey: "puls.guiding") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(guiding, forKey: "puls.guiding")
            if !guiding { clear() }
        }
    }

    func show(_ text: String, target: String, seconds: Double) {
        self.text = text
        self.target = target
        until = CACurrentMediaTime() + seconds
        step += 1
    }

    func clear() {
        text = ""
        target = ""
        title = ""
    }

    /// Where the pointed-at control or place is in the window, or nil when it is not on screen.
    var frame: CGRect? {
        guard !target.isEmpty else { return nil }
        if target == "seq.drums" || target == "seq.roll" || target == "seq.grid" {
            // Parts of the sequencer's grid, worked out from where the grid is.
            let seq = AppModel.shared.seq, f = seq.canvasFrame
            guard seq.open, f.width > 0 else { return nil }
            // The same split the grid itself uses (worked out at its own size; the proportions hold when scaled).
            let l = SequencerView.layout(seq, size: f.size)
            let split = f.minY + (l.rollTop - SeqLayout.gap)
            if target == "seq.grid" { return f }
            return target == "seq.drums" ? CGRect(x: f.minX, y: f.minY, width: f.width, height: split - f.minY)
                                         : CGRect(x: f.minX, y: split + 2, width: f.width, height: f.maxY - split - 2)
        }
        let r = Registry.shared.params[target]?.frame ?? Registry.shared.triggers[target]?.frame ?? Spots.shared.frames[target] ?? .zero
        return r.width > 0 ? r : nil
    }

    /// Called every frame: captions go away on their own.
    func tick() {
        if !text.isEmpty, CACurrentMediaTime() > until {
            text = ""
            target = ""
        }
        let now = text.isEmpty ? nil : frame
        if now != shown { shown = now }
    }
}
