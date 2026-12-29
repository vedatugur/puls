import AppKit
import SwiftUI

/// Going round the screen from a device: one knob walks left and right, another up and down, a key presses what the
/// frame is on. A button or a menu is clicked; a knob or a fader is taken in hand, and both knobs then turn it until
/// the key is pressed again. In an open menu the knobs walk its rows and the key picks one.
@Observable
final class Walk {
    static let shared = Walk()

    enum Kind { case click, turn(Param), press(Trigger) }
    enum Way { case left, right, up, down }

    /// Everything on screen that can be walked to. Plain storage: it changes while views are being laid out.
    @ObservationIgnored private var places: [UUID: (frame: CGRect, kind: Kind)] = [:]
    @ObservationIgnored private var at: UUID?
    /// Where the frame is drawn; none while nobody walks.
    private(set) var shown: CGRect?
    /// A knob is in hand.
    private(set) var holding = false
    private(set) var label = ""
    @ObservationIgnored private var until = 0.0
    @ObservationIgnored private var menus = 0
    /// The menu that is open, and the row the knobs are on, inside a submenu too.
    @ObservationIgnored private weak var menu: NSMenu?
    private var row: (item: NSMenuItem?, inside: Bool) {
        var item = menu?.highlightedItem, inside = false
        while let next = item?.submenu?.highlightedItem { item = next; inside = true }
        return (item, inside)
    }
    @ObservationIgnored private var number = 90_000
    @ObservationIgnored private var watching: [NSObjectProtocol] = []

    /// A test without a window says how large the screen is.
    @ObservationIgnored var area: CGSize?

    var walking: Bool { shown != nil || menus > 0 }

    init() {
        let center = NotificationCenter.default
        watching = [center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { [weak self] note in self?.menus += 1; self?.menu = note.object as? NSMenu },
                    center.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: nil) { [weak self] _ in self.map { $0.menus = max(0, $0.menus - 1) } }]
    }

    func place(_ id: UUID, _ frame: CGRect, _ kind: Kind) { places[id] = (frame, kind) }
    func remove(_ id: UUID) { places[id] = nil }

    // MARK: Which one is next

    /// The nearest one that way. What lies straight ahead comes before what lies aside.
    static func next(from: CGRect, _ way: Way, among all: [(id: UUID, frame: CGRect)]) -> UUID? {
        let flat = way == .left || way == .right
        var best: (id: UUID, score: CGFloat)?
        for (id, f) in all {
            let ahead: CGFloat, aside: CGFloat
            switch way {
            case .right: ahead = f.midX - from.midX
            case .left: ahead = from.midX - f.midX
            case .down: ahead = f.midY - from.midY
            case .up: ahead = from.midY - f.midY
            }
            guard ahead > 2 else { continue }
            // How far apart the two are across the way: none while they overlap.
            if flat { aside = max(0, max(f.minY - from.maxY, from.minY - f.maxY)) } else { aside = max(0, max(f.minX - from.maxX, from.minX - f.maxX)) }
            // Along a row only what is really in the row counts as straight ahead.
            let shared = flat ? min(f.maxY, from.maxY) - max(f.minY, from.minY) : min(f.maxX, from.maxX) - max(f.minX, from.minX)
            let least = max(1, flat ? min(f.height, from.height) : min(f.width, from.width))
            let off = shared > least * 0.3 ? 0 : 40 + aside * 4
            let middle = abs(flat ? f.midY - from.midY : f.midX - from.midX) * 0.2
            let score = ahead + off + middle
            if best == nil || score < best!.score { best = (id, score) }
        }
        return best?.id
    }

    private var window: NSWindow? { NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true } }

    private var reachable: [(id: UUID, frame: CGRect)] {
        let size = area ?? window?.contentView?.bounds.size ?? .zero
        let screen = CGRect(origin: .zero, size: size)
        return places.compactMap { id, p in
            p.frame.width > 3 && p.frame.height > 3 && screen.contains(CGPoint(x: p.frame.midX, y: p.frame.midY)) ? (id, p.frame) : nil
        }
    }

    /// Puts the frame on one of them.
    func start(at id: UUID) { show(id) }

    // MARK: From the device

    /// Steps to the right or down (negative: left or up).
    func move(across: Int = 0, down: Int = 0) {
        let steps = across + down
        guard steps != 0 else { return }
        // Knob 7 to the left comes back out of a submenu; otherwise both knobs walk the rows.
        if menus > 0, across < 0, row.inside { key(123); return }
        if menus > 0 { for _ in 0..<min(4, abs(steps)) { key(steps > 0 ? 125 : 126) }; return }
        let now = CACurrentMediaTime()
        if holding, let at, case .turn(let p)? = places[at]?.kind {
            p.handAt = now; p.relative(steps * 2); AppModel.shared.saveSoon()
            show(at); return
        }
        // The first movement only shows where the frame stands.
        guard shown != nil, let from = at.flatMap({ places[$0]?.frame }) else {
            if let at, places[at] != nil { show(at) } else if let first = start() { show(first) }
            return
        }
        var frame = from, id = at
        for _ in 0..<min(6, abs(steps)) {
            let way: Way = across != 0 ? (steps > 0 ? .right : .left) : (steps > 0 ? .down : .up)
            guard let next = Walk.next(from: frame, way, among: reachable.filter { $0.id != id }), let f = places[next]?.frame else { break }
            id = next; frame = f
        }
        if let id { show(id) }
    }

    /// The first time the frame comes up at what the pads play.
    private func start() -> UUID? {
        let home = AppModel.shared.pads.nextTarget.frame
        let from = home.width > 0 ? home : CGRect(x: (window?.frame.width ?? 0) / 2, y: (window?.frame.height ?? 0) / 2, width: 1, height: 1)
        return reachable.min { hypot($0.frame.midX - from.midX, $0.frame.midY - from.midY) < hypot($1.frame.midX - from.midX, $1.frame.midY - from.midY) }?.id
    }

    /// The key. Answers whether there was anything to press: with no frame up it is the key's own turn.
    func press() -> Bool {
        if menus > 0 { key(row.item?.hasSubmenu == true ? 124 : 36); return true }
        guard shown != nil, let at, let place = places[at] else { return false }
        switch place.kind {
        case .turn: holding.toggle()
        case .press(let t): t.press(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { t.release() }
        case .click: click(CGPoint(x: place.frame.midX, y: place.frame.midY))
        }
        Log.write("walk  pressed at \(Int(place.frame.midX)), \(Int(place.frame.midY))\(label.isEmpty ? "" : " " + label)")
        show(at)
        return true
    }

    /// The key held: a knob or a fader goes back to its default, as a double-click does; on anything else it is the
    /// right mouse button. An open menu closes instead. Answers whether there was anything to do.
    func other() -> Bool {
        if menus > 0 { key(53); return true }
        guard shown != nil, let at, let place = places[at] else { return false }
        if case .turn(let p) = place.kind {
            p.handAt = CACurrentMediaTime(); p.reset(); AppModel.shared.saveSoon()
            Log.write("walk  \(p.name) back to its default")
        } else {
            click(CGPoint(x: place.frame.midX, y: place.frame.midY), right: true)
            Log.write("walk  right button at \(Int(place.frame.midX)), \(Int(place.frame.midY))\(label.isEmpty ? "" : " " + label)")
        }
        show(at)
        return true
    }

    func hide() { shown = nil; holding = false }

    private func show(_ id: UUID) {
        guard let place = places[id] else { return }
        at = id
        until = CACurrentMediaTime() + (holding ? 10 : 5)
        let text: String
        switch place.kind {
        case .turn(let p): text = p.name + "  " + p.display
        case .press(let t): text = t.name
        case .click: text = ""
        }
        if text != label { label = text }
        if shown != place.frame { shown = place.frame }
    }

    /// Every frame: the frame follows what it is on, and goes when nobody walks any more.
    func tick() {
        guard shown != nil else { return }
        if menus > 0 { until = CACurrentMediaTime() + 5 }
        guard CACurrentMediaTime() < until, let at, let place = places[at], place.frame.width > 0 else { shown = nil; holding = false; return }
        if place.frame != shown { shown = place.frame }
        if case .turn(let p) = place.kind { let text = p.name + "  " + p.display; if text != label { label = text } }
    }

    // MARK: Trying it

    /// Goes round a real window: which controls the four directions reach, a button, a knob, and a menu's row.
    func tryOut() {
        func say(_ text: String) { print("walk: " + text); fflush(stdout) }
        func after(_ seconds: Double, _ run: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: run) }
        let all = reachable
        guard let first = start() else { say("nothing to walk to"); return }
        var seen: Set<UUID> = [first], queue = [first]
        while let id = queue.popLast() {
            guard let from = places[id]?.frame else { continue }
            for way in [Way.left, .right, .up, .down] {
                if let next = Walk.next(from: from, way, among: all.filter { $0.id != id }), seen.insert(next).inserted { queue.append(next) }
            }
        }
        say("on screen \(all.count), reached \(seen.count)")
        for (id, f) in all where !seen.contains(id) { say("  not reached: \(f)") }
        let app = AppModel.shared
        func place(of param: Param) -> UUID? { places.first { if case .turn(let p) = $0.value.kind { p === param } else { false } }?.key }
        // A knob is taken, turned and left.
        if let id = place(of: app.synth.knobs["cutoff"]!) {
            let was = app.synth.knobs["cutoff"]!.value
            show(id); _ = press(); move(across: 5); let now = app.synth.knobs["cutoff"]!.value; _ = press()
            say("knob \(was) -> \(now), let go \(!holding)")
        }
        after(1) {
            // The key beside ◀: the pads' first target, a plain button.
            app.pads.go(to: .stage)
            after(0.5) {
                self.show(self.places.first { if case .press(let t) = $0.value.kind { t === app.pads.prevTarget } else { false } }!.key)
                self.move(across: 1)
                _ = self.press()
                after(0.6) {
                    say("button: the pads are on \(app.pads.name(of: app.pads.target))")
                    app.pads.go(to: .instrument(0))
                    after(0.6) { self.tryMenu(say, after) }
                }
            }
        }
    }

    private func tryMenu(_ say: @escaping (String) -> Void, _ after: @escaping (Double, @escaping () -> Void) -> Void) {
        let pads = AppModel.shared.pads, spot = Spots.shared.frames["pads.repeat"] ?? .zero
        say("REPEAT key at \(spot)")
        guard let id = places.filter({ spot.insetBy(dx: -2, dy: -2).contains($0.value.frame) }).max(by: { $0.value.frame.midY < $1.value.frame.midY })?.key else { say("no menu found"); return }
        let was = pads.repeatChoice
        show(id); _ = press()
        after(0.8) {
            say("menu open: \(self.menus)")
            for _ in 0..<4 { self.move(down: 1) }
            after(0.4) {
                _ = self.press()
                after(0.6) { say("menu: choice \(was) -> \(pads.repeatChoice), open \(self.menus)"); self.tryRight(say, after)
                }
            }
        }
    }

    /// A pad's own menu, a submenu in it, a row of that; then the menu again, closed by holding.
    private func tryRight(_ say: @escaping (String) -> Void, _ after: @escaping (Double, @escaping () -> Void) -> Void) {
        let pads = AppModel.shared.pads
        guard let id = places.first(where: { if case .press(let t) = $0.value.kind { t === pads.triggers[0] } else { false } })?.key else { say("no pad found"); return }
        let was = pads.padNote[0]
        show(id); _ = other()
        after(0.8) {
            self.move(down: 1)
            after(0.3) {
                say("pad menu open \(self.menus), row \(self.row.item?.title ?? "-")"); _ = self.press()
                after(0.6) {
                    for _ in 0..<3 { self.move(down: 1) }
                    after(0.4) {
                        say("submenu \(self.row.inside), row \(self.row.item?.title ?? "-")"); _ = self.press()
                        after(0.6) {
                            say("pad note \(was) -> \(pads.padNote[0]), open \(self.menus)"); pads.padNote[0] = was
                            self.show(id); _ = self.other()
                            after(0.8) {
                                let open = self.menus; _ = self.other()
                                after(0.5) { say("closed by holding: \(open) -> \(self.menus)"); self.takeKnob(); say("done") }
                            }
                        }
                    }
                }
            }
        }
    }

    private func takeKnob() {
        let cutoff = AppModel.shared.synth.knobs["cutoff"]!
        guard let id = places.first(where: { if case .turn(let p) = $0.value.kind { p === cutoff } else { false } })?.key else { return }
        show(id); _ = press()
    }

    // MARK: Pressing

    /// Through the application's own queue, as the mouse's clicks come: a menu it opens then runs outside this call.
    private func click(_ p: CGPoint, right: Bool = false) {
        guard let window, let height = window.contentView?.bounds.height else { return }
        for type in right ? [NSEvent.EventType.rightMouseDown, .rightMouseUp] : [.leftMouseDown, .leftMouseUp] {
            number += 1
            guard let e = NSEvent.mouseEvent(with: type, location: NSPoint(x: p.x, y: height - p.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: number, clickCount: 1, pressure: type == .leftMouseUp || type == .rightMouseUp ? 0 : 1) else { return }
            NSApp.postEvent(e, atStart: false)
        }
    }

    private func key(_ code: UInt16) {
        let text = [125: "\u{F701}", 126: "\u{F700}", 123: "\u{F702}", 124: "\u{F703}", 36: "\r", 53: "\u{1b}"][code] ?? ""
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: (123...126).contains(code) ? [.function, .numericPad] : [], timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window?.windowNumber ?? 0, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code) else { return }
            NSApp.postEvent(e, atStart: false)
        }
    }
}

/// Puts a control on the way of the walk for as long as it is on screen.
struct Walkable: ViewModifier {
    var kind: Walk.Kind = .click
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { Walk.shared.place(id, $0, kind) }
            .onDisappear { Walk.shared.remove(id) }
    }
}

extension View {
    func walkable(_ kind: Walk.Kind = .click) -> some View { modifier(Walkable(kind: kind)) }
}

/// The frame round what the device's knobs have walked to.
struct WalkFrame: View {
    var body: some View {
        let walk = Walk.shared
        GeometryReader { geo in
            if let f = walk.shown {
                let r = f.insetBy(dx: -4, dy: -4), tint: Color = walk.holding ? .green : .white
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(tint.opacity(walk.holding ? 0.18 : 0.10))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(tint, lineWidth: 3))
                    .shadow(color: .black.opacity(0.9), radius: 3)
                    .frame(width: r.width, height: r.height).position(x: r.midX, y: r.midY)
                if !walk.label.isEmpty {
                    let below = r.minY < 40
                    Text(walk.label).font(.system(size: 13, weight: .bold, design: .rounded)).foregroundStyle(.black).lineLimit(1).fixedSize()
                        .padding(.horizontal, 9).padding(.vertical, 3).background(Capsule().fill(tint))
                        .position(x: min(geo.size.width - 90, max(90, r.midX)), y: below ? r.maxY + 15 : r.minY - 15)
                }
            }
        }
        .allowsHitTesting(false)
    }
}
