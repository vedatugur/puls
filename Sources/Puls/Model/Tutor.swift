import Foundation
import Observation
import QuartzCore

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

    /// Where the pointed-at control is in the window, or nil when there is none on screen.
    var frame: CGRect? {
        guard !target.isEmpty else { return nil }
        let r = Registry.shared.params[target]?.frame ?? Registry.shared.triggers[target]?.frame ?? .zero
        return r.width > 0 ? r : nil
    }

    /// Called every frame: captions go away on their own.
    func tick() {
        if !text.isEmpty, CACurrentMediaTime() > until {
            text = ""
            target = ""
        }
    }
}
