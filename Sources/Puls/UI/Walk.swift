import AppKit
import SwiftUI

/// Going round the screen from a device. One knob goes from block to block, the other through the controls of the block
/// it is in, one after another as they are read; every block remembers where it was left. A key presses what the frame
/// is on: a button or a menu is clicked; a knob or a fader is taken in hand, and then the first knob turns it finely and
/// the other coarsely until the key is pressed again. In an open menu the knobs walk its rows and the key picks one.
@Observable
final class Walk {
    static let shared = Walk()

    enum Kind { case click, turn(Param), press(Trigger) }
    struct Zone { var name: String; var frame: CGRect; var controls: [(id: UUID, frame: CGRect)] }

    /// Everything on screen that can be walked to. Plain storage: it changes while views are being laid out.
    @ObservationIgnored private var places: [UUID: (frame: CGRect, kind: Kind, name: String)] = [:]
    @ObservationIgnored private var at: UUID?
    /// Where the frame is drawn; none while nobody walks.
    private(set) var shown: CGRect?
    /// A knob is in hand.
    private(set) var holding = false
    private(set) var label = ""
    /// The block it is in: its name and its place.
    private(set) var zone: (name: String, frame: CGRect) = ("", .zero)
    /// The key was pressed this moment.
    private(set) var down = false
    /// The control each block was left at.
    @ObservationIgnored private var left: [String: UUID] = [:]
    @ObservationIgnored private var movedAt = 0.0
    /// A test has blocks of its own.
    @ObservationIgnored var blocks: [(name: String, frame: CGRect)]?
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

    func place(_ id: UUID, _ frame: CGRect, _ kind: Kind, name: String = "") { places[id] = (frame, kind, name) }
    func rename(_ id: UUID, _ name: String) { places[id]?.name = name }
    func remove(_ id: UUID) { places[id] = nil }

    // MARK: Which one is next

    /// Things in the order they are read: rows from the top, each from the left.
    static func reading<T>(_ all: [T], _ frame: (T) -> CGRect) -> [T] {
        var rows: [(y: CGFloat, half: CGFloat, items: [T])] = []
        for item in all.sorted(by: { frame($0).midY < frame($1).midY }) {
            let f = frame(item)
            if let last = rows.last, f.midY - last.y < max(6, min(last.half, f.height / 2)) { rows[rows.count - 1].items.append(item) }
            else { rows.append((f.midY, f.height / 2, [item])) }
        }
        return rows.flatMap { $0.items.sorted { frame($0).minX < frame($1).minX } }
    }

    /// The blocks on screen with what can be walked to in each, in the order they are read.
    var zones: [Zone] {
        let layout = AppModel.shared.layout, spots = Spots.shared.frames
        var boxes = blocks ?? []
        // The blocks' places as they are planned, brought to the window's own size: the whole surface is drawn smaller in a small window.
        if blocks == nil, let (block, plan) = layout.frames.first(where: { $0.key.kind != .pads && $0.value.width > 0 && spots[$0.key.rawValue] != nil }), let real = spots[block.rawValue] {
            let k = real.width / plan.width
            boxes = layout.frames.map { (Walk.name(of: $0.key), CGRect(x: real.minX + ($0.value.minX - plan.minX) * k, y: real.minY + ($0.value.minY - plan.minY) * k, width: $0.value.width * k, height: $0.value.height * k)) }
        }
        if blocks == nil, AppModel.shared.drawerOpen, let f = spots["drawer"] { boxes.append(("DRAWER", f)) }
        // Blocks begin on the same line or on another; how tall one is says nothing about its place.
        boxes.sort { abs($0.frame.minY - $1.frame.minY) > 24 ? $0.frame.minY < $1.frame.minY : $0.frame.minX < $1.frame.minX }
        let top = boxes.map(\.frame.minY).min() ?? .infinity
        var inside = [[(id: UUID, frame: CGRect)]](repeating: [], count: boxes.count), above: [(id: UUID, frame: CGRect)] = [], rest = above
        for c in reachable {
            let middle = CGPoint(x: c.frame.midX, y: c.frame.midY)
            if let i = boxes.firstIndex(where: { $0.frame.contains(middle) }) { inside[i].append(c) } else if middle.y < top { above.append(c) } else { rest.append(c) }
        }
        func zone(_ name: String, _ frame: CGRect?, _ controls: [(id: UUID, frame: CGRect)]) -> Zone? {
            guard let first = controls.first else { return nil }
            return Zone(name: name, frame: frame ?? controls.reduce(first.frame) { $0.union($1.frame) }.insetBy(dx: -8, dy: -6), controls: Walk.reading(controls) { $0.frame })
        }
        let middle = boxes.indices.flatMap { i in
            boxes[i].name == "MIXER" ? strips(inside[i]).map { zone($0.name, $0.frame, $0.controls) } : [zone(boxes[i].name, boxes[i].frame, inside[i])]
        }
        return ([zone("TOP BAR", nil, above)] + middle + [zone("SCREEN", nil, rest)]).compactMap { $0 }
    }

    /// The mixer is too much for one block: each of its strips is one, and what belongs to none of them (the master, the
    /// crossfader) comes last.
    private func strips(_ all: [(id: UUID, frame: CGRect)]) -> [(name: String, frame: CGRect?, controls: [(id: UUID, frame: CGRect)])] {
        var columns: [(name: String, x: CGFloat, controls: [(id: UUID, frame: CGRect)])] = [], rest: [(id: UUID, frame: CGRect)] = []
        for strip in AppModel.shared.strips { if let c = all.first(where: { if case .turn(let p)? = places[$0.id]?.kind { p === strip.fader } else { false } }) { columns.append((strip.name.uppercased(), c.frame.midX, [])) } }
        columns.sort { $0.x < $1.x }
        guard columns.count > 1 else { return [("MIXER", nil, all)] }
        let wide = (columns[columns.count - 1].x - columns[0].x) / CGFloat(columns.count - 1)
        for c in all {
            let i = columns.indices.min { abs(columns[$0].x - c.frame.midX) < abs(columns[$1].x - c.frame.midX) }!
            if abs(columns[i].x - c.frame.midX) < wide * 0.55, c.frame.width < wide * 1.2 { columns[i].controls.append(c) } else { rest.append(c) }
        }
        return columns.map { ("MIXER · " + $0.name, nil, $0.controls) } + [("MIXER · MASTER", nil, rest)]
    }

    private static func name(of block: Block) -> String {
        switch block.kind {
        case .deckA: "DECK A"
        case .deckB: "DECK B"
        case .fxLeft: "FX 1 / 3"
        case .fxRight: "FX 2 / 4"
        case .mixer: "MIXER"
        case .pads: "PAD"
        case .tabs: "LIBRARY"
        case .seq: "SEQUENCER"
        case .synth: AppModel.shared.instrument(block.n)?.name.uppercased() ?? "SYNTH"
        case .keys: "KEYBOARD" + (block.n > 0 ? " \(block.n + 1)" : "")
        case .input: "INPUT" + (block.n > 0 ? " \(block.n + 1)" : "")
        case .keypad: "KEYPAD \(block.n + 1)"
        case .drums: "DRUMS"
        }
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

    /// `across` goes through the controls of a block, `down` from block to block; negative goes back.
    func move(across: Int = 0, down: Int = 0) {
        let steps = across + down
        guard steps != 0 else { return }
        // Knob 7 to the left comes back out of a submenu; otherwise both knobs walk the rows.
        if menus > 0, across < 0, row.inside { key(123); return }
        if menus > 0 { for _ in 0..<min(4, abs(steps)) { key(steps > 0 ? 125 : 126) }; return }
        let now = CACurrentMediaTime()
        if holding, let at, case .turn(let p)? = places[at]?.kind {
            p.handAt = now; p.relative(across != 0 ? steps : steps * 4); AppModel.shared.saveSoon()
            show(at); return
        }
        // The first movement only shows where the frame stands.
        guard shown != nil, let at, places[at] != nil else {
            if let at, places[at] != nil { show(at) } else if let first = start() { show(first) }
            return
        }
        let all = zones
        guard let z = all.firstIndex(where: { $0.controls.contains { $0.id == at } }) else { if let first = start() { show(first) }; return }
        if down != 0 {
            // One block at a time: a block is a large step, and a turned knob must not run past it.
            let next = min(all.count - 1, max(0, z + steps.signum()))
            guard next != z else { show(at); return }
            let controls = all[next].controls
            show(left[all[next].name].flatMap { id in controls.contains { $0.id == id } ? id : nil } ?? controls[0].id)
        } else {
            let controls = all[z].controls, i = controls.firstIndex { $0.id == at } ?? 0
            // Turned fast in a block with much in it, it goes faster.
            let far = min(6, abs(steps)) * (now - movedAt < 0.05 && controls.count > 16 ? 2 : 1)
            show(controls[min(controls.count - 1, max(0, i + steps.signum() * far))].id)
        }
        movedAt = now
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
        down = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.11) { self.down = false }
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
        until = CACurrentMediaTime() + (holding ? 12 : 8)
        let text: String
        switch place.kind {
        case .turn(let p): text = p.name + "  " + p.display
        case .press(let t): text = t.name
        case .click: text = place.name
        }
        if text != label { label = text }
        if let z = zones.first(where: { $0.controls.contains { $0.id == id } }) {
            left[z.name] = id
            if zone.name != z.name || zone.frame != z.frame { zone = (z.name, z.frame) }
        }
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

    /// The frame on the synth's cutoff.
    func look() {
        let cutoff = AppModel.shared.synth.knobs["cutoff"]
        if let id = places.first(where: { if case .turn(let p) = $0.value.kind { p === cutoff } else { false } })?.key { show(id) } else { move(down: 1); move(down: 1) }
    }

    /// Goes round a real window: which controls the four directions reach, a button, a knob, and a menu's row.
    func tryOut() {
        func say(_ text: String) { print("walk: " + text); fflush(stdout) }
        func after(_ seconds: Double, _ run: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: run) }
        let all = zones
        guard start() != nil else { say("nothing to walk to"); return }
        say("on screen \(reachable.count), in blocks \(all.reduce(0) { $0 + $1.controls.count })")
        for z in all { say("  \(z.name): \(z.controls.count) at \(Int(z.frame.minX)),\(Int(z.frame.minY))") }
        // From one end to the other: every block comes up once, and one that was left comes back where it was.
        show(all[0].controls[0].id)
        for _ in 1..<all.count { move(across: 1); move(down: 1) }
        let end = zone.name; for _ in 1..<all.count { move(down: -1) }
        say("blocks to \(end), back to \(zone.name), where it was left \(at == all[0].controls[min(1, all[0].controls.count - 1)].id)")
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
    var name = ""
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { Walk.shared.place(id, $0, kind, name: name) }
            .onChange(of: name) { Walk.shared.rename(id, name) }
            .onDisappear { Walk.shared.remove(id) }
    }
}

extension View {
    func walkable(_ kind: Walk.Kind = .click, name: String = "") -> some View { modifier(Walkable(kind: kind, name: name)) }
}

/// The frame round what the device's knobs have walked to, and a thin one round the block it is in. It glides to the
/// next one from wherever it is, so the eye keeps it; with Reduce Motion on it is simply there.
struct WalkFrame: View {
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let walk = Walk.shared
        GeometryReader { geo in
            if let f = walk.shown {
                let r = f.insetBy(dx: -4, dy: -4), tint: Color = walk.holding ? .green : .white, z = walk.zone.frame
                let below = r.minY < 40
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Color.white.opacity(0.4), lineWidth: 1.5)
                        .frame(width: z.width, height: z.height).position(x: z.midX, y: z.midY)
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(tint.opacity(walk.holding ? 0.18 : 0.10))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(tint, lineWidth: 3))
                        .shadow(color: .black.opacity(0.9), radius: 3)
                        .frame(width: r.width, height: r.height)
                        .scaleEffect(walk.down && !still ? 0.95 : 1).animation(.easeOut(duration: 0.1), value: walk.down)
                        .position(x: r.midX, y: r.midY)
                    HStack(spacing: 6) {
                        Text(walk.zone.name).foregroundStyle(.black.opacity(walk.label.isEmpty ? 1 : 0.55))
                        if !walk.label.isEmpty { Text(walk.label).foregroundStyle(.black).monospacedDigit() }
                    }
                    .font(.system(size: 13, weight: .bold, design: .rounded)).lineLimit(1).fixedSize()
                    .padding(.horizontal, 10).padding(.vertical, 3).background(Capsule().fill(tint))
                    .position(x: min(geo.size.width - 130, max(130, r.midX)), y: below ? r.maxY + 15 : r.minY - 15)
                }
                .animation(still ? nil : .spring(response: 0.22, dampingFraction: 1), value: f)
                .transition(.opacity)
            }
        }
        .allowsHitTesting(false)
    }
}
