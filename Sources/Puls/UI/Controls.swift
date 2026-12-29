import SwiftUI
import AppKit

/// Set PULS_CHANGES=1 to print every view that re-evaluates and why. Used to find what keeps the window busy.
enum Debug {
    static let changes = ProcessInfo.processInfo.environment["PULS_CHANGES"] != nil
    static let noStage = ProcessInfo.processInfo.environment["PULS_NOSTAGE"] != nil
    /// How many times the deck waveforms were brought up to date since launch. A test reads it to
    /// make sure they keep moving; PULS_FPS=1 also prints the rate once a second.
    private(set) static var updates = 0
    static var moved = 0
    private static let fps = ProcessInfo.processInfo.environment["PULS_FPS"] != nil
    private static var counted = 0
    private static var last = 0.0
    static func drew() { updates += 1 }
    /// Called once a frame.
    static func tick() {
        guard fps else { return }
        let now = CACurrentMediaTime()
        if now - last >= 1 {
            if last > 0 { print("waveform redraws/s \(updates - counted), island moves \(moved)"); fflush(stdout) }
            moved = 0
            counted = updates; last = now
        }
    }
}

/// A look for the whole surface: what the blocks are made of, how buttons are lit, the colours
/// of the parts, the room behind, the type. GLASS is the one the app was drawn in; the others
/// change these numbers and nothing else, so every control is in the same place in all of them.
struct Skin {
    let name: String
    let about: String
    /// The stage behind the blocks shows through them, blurred.
    var blur = true
    var panelTop = Color(red: 0.11, green: 0.12, blue: 0.17), panelBottom = Color(red: 0.02, green: 0.024, blue: 0.04)
    /// How solid the panel is, with the blur and without it.
    var panelOpacity: (top: Double, bottom: Double, solidTop: Double, solidBottom: Double) = (0.56, 0.72, 0.78, 0.86)
    /// The light band under the top edge, the rim (top, upper side, lower side, bottom) and the shadow.
    var sheen = 0.11
    var rim: (top: Double, upper: Double, lower: Double, bottom: Double) = (0.42, 0.10, 0.05, 0.16)
    var rimColor = Color.white
    var shadow = 0.5
    var radius: CGFloat = 12
    /// A button that is off: its fill from top to bottom, its rim, and the gloss across a lit one.
    var key: (top: Double, bottom: Double, rim: Double, gloss: Double) = (0.16, 0.045, 0.34, 0.42)
    /// Outlined buttons with no fill of their own.
    var keyHollow = false
    var text = Color.white.opacity(0.94), dim = Color.white.opacity(0.62), faint = Color.white.opacity(0.30)
    var well = Color.white.opacity(0.07), stroke = Color.white.opacity(0.10)
    var design: Font.Design = .rounded
    /// The colour of each part of the desk: how strong, how bright, and one hue for all when set.
    var saturation = 0.78
    var brightness = 1.0
    var oneHue: Double?
    /// The room behind the blocks when the stage is off: its floor and its lights.
    var floor = Color(red: 0.012, green: 0.014, blue: 0.028)
    var lights: [(color: Color, at: UnitPoint, reach: CGFloat)] = [
        (Color(red: 0.20, green: 0.16, blue: 0.52).opacity(0.55), UnitPoint(x: 0.12, y: 0.05), 760),
        (Color(red: 0.0, green: 0.36, blue: 0.42).opacity(0.42), UnitPoint(x: 0.92, y: 0.95), 720),
        (Color(red: 0.45, green: 0.10, blue: 0.34).opacity(0.25), UnitPoint(x: 0.62, y: 0.42), 520),
    ]

    static let all: [Skin] = [
        Skin(name: "GLASS", about: "Panes of dark glass lit from above; the stage shows through, blurred"),
        {
            var s = Skin(name: "FLAT", about: "Matte and plain: no blur, no gloss, no shadows")
            s.blur = false
            s.panelTop = Color(red: 0.045, green: 0.05, blue: 0.07); s.panelBottom = s.panelTop
            s.panelOpacity = (0.9, 0.9, 0.9, 0.9)
            s.sheen = 0; s.rim = (0.12, 0.12, 0.12, 0.12); s.shadow = 0
            s.key = (0.085, 0.085, 0.17, 0)
            s.floor = .black; s.lights = []
            return s
        }(),
        {
            var s = Skin(name: "NEON", about: "Black with glowing outlines: every button is a line of light until it is on")
            s.blur = false
            s.panelTop = Color(red: 0.0, green: 0.0, blue: 0.01); s.panelBottom = s.panelTop
            s.panelOpacity = (0.82, 0.82, 0.82, 0.82)
            s.sheen = 0; s.rim = (0.5, 0.5, 0.5, 0.5); s.rimColor = Color(red: 0.25, green: 0.9, blue: 1.0); s.shadow = 0
            s.radius = 6
            s.key = (0, 0, 0.55, 0.2); s.keyHollow = true
            s.saturation = 1.0
            s.design = .monospaced
            s.well = Color.white.opacity(0.05)
            s.floor = .black
            s.lights = [(Color(red: 0.0, green: 0.5, blue: 0.6).opacity(0.25), UnitPoint(x: 0.5, y: 1.0), 900)]
            return s
        }(),
        {
            var s = Skin(name: "WARM", about: "Like a hardware desk: warm grey metal, cream lettering, softer colours")
            s.blur = false
            s.panelTop = Color(red: 0.2, green: 0.175, blue: 0.15); s.panelBottom = Color(red: 0.105, green: 0.09, blue: 0.08)
            s.panelOpacity = (0.96, 0.96, 0.96, 0.96)
            s.sheen = 0.06; s.rim = (0.3, 0.1, 0.03, 0.02); s.rimColor = Color(red: 1.0, green: 0.92, blue: 0.8); s.shadow = 0.6
            s.radius = 8
            s.key = (0.2, 0.06, 0.3, 0.3)
            s.text = Color(red: 1.0, green: 0.95, blue: 0.86).opacity(0.95); s.dim = Color(red: 1.0, green: 0.93, blue: 0.82).opacity(0.62); s.faint = Color(red: 1.0, green: 0.93, blue: 0.82).opacity(0.32)
            s.well = Color.black.opacity(0.28); s.stroke = Color(red: 1.0, green: 0.9, blue: 0.75).opacity(0.12)
            s.saturation = 0.58; s.brightness = 0.96
            s.floor = Color(red: 0.05, green: 0.04, blue: 0.035)
            s.lights = [(Color(red: 0.6, green: 0.32, blue: 0.1).opacity(0.3), UnitPoint(x: 0.2, y: 0.0), 800), (Color(red: 0.5, green: 0.2, blue: 0.1).opacity(0.2), UnitPoint(x: 0.9, y: 1.0), 700)]
            return s
        }(),
        {
            var s = Skin(name: "MONO", about: "One colour: an amber terminal. Parts are told apart by place, not by colour")
            s.blur = false
            s.panelTop = Color(red: 0.03, green: 0.022, blue: 0.0); s.panelBottom = Color(red: 0.012, green: 0.008, blue: 0.0)
            s.panelOpacity = (0.92, 0.92, 0.92, 0.92)
            s.sheen = 0; s.rim = (0.35, 0.25, 0.2, 0.2); s.rimColor = Color(red: 1.0, green: 0.7, blue: 0.1); s.shadow = 0
            s.radius = 4
            s.key = (0.1, 0.04, 0.3, 0.15)
            s.text = Color(red: 1.0, green: 0.78, blue: 0.3); s.dim = Color(red: 1.0, green: 0.72, blue: 0.25).opacity(0.7); s.faint = Color(red: 1.0, green: 0.7, blue: 0.2).opacity(0.38)
            s.well = Color(red: 1.0, green: 0.65, blue: 0.1).opacity(0.07); s.stroke = Color(red: 1.0, green: 0.65, blue: 0.1).opacity(0.18)
            s.design = .monospaced
            s.oneHue = 0.105; s.saturation = 0.85
            s.floor = .black; s.lights = []
            return s
        }(),
    ]
}

/// The one place colours, type and radii for the control surface come from: the look in use.
enum Theme {
    /// The look in use. Changed by `AppModel.setSkin`, which also has the whole surface drawn again.
    static var skin: Skin = {
        // For measuring what a part of the look costs: PULS_LOOK=noshadow,nosheen,nogloss switches parts of GLASS off.
        var s = Skin.all[0]
        let off = ProcessInfo.processInfo.environment["PULS_LOOK"] ?? ""
        if off.contains("noshadow") { s.shadow = 0 }
        if off.contains("nosheen") { s.sheen = 0 }
        if off.contains("nogloss") { s.key.gloss = 0 }
        if off.contains("nolights") { s.lights = [] }
        return s
    }()
    static var stroke: Color { skin.stroke }
    static var text: Color { skin.text }
    static var dim: Color { skin.dim }
    static var faint: Color { skin.faint }
    static var well: Color { skin.well }
    static var radius: CGFloat { skin.radius }
    static let press = Animation.easeOut(duration: 0.1)

    /// With GLASS the stage behind the blocks shows through, blurred. Off with `PULS_NOBLUR`, for
    /// measuring what the blur costs.
    static var blur: Bool { skin.blur && ProcessInfo.processInfo.environment["PULS_NOBLUR"] == nil }

    /// A colour by hue that follows the look: as strong as the look has its colours, and in a
    /// look of one hue that hue, told apart from its neighbours by brightness alone.
    static func hue(_ h: Double, _ saturation: Double = 0.8, _ brightness: Double = 1) -> Color {
        if let one = skin.oneHue { return Color(hue: one, saturation: skin.saturation, brightness: brightness * (0.55 + 0.45 * ((h * 2.7).truncatingRemainder(dividingBy: 1)))) }
        return Color(hue: h, saturation: saturation * skin.saturation / 0.78, brightness: brightness * skin.brightness)
    }
    /// The four families of drum sounds: kicks and basses, snares and claps, toms and percussion, cymbals.
    static var families: [Color] { [hue(0.02, 0.85), hue(0.13, 0.85), hue(0.33, 0.7, 0.95), hue(0.55, 0.75)] }

    static func label(_ size: CGFloat = 9) -> Font { .system(size: size, weight: .semibold, design: skin.design) }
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

/// A hosting view that lets every click through to whatever is behind it and has no size of its own.
final class DisplayHost<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric) }
}

/// Where an island sits in the control surface. It is only a placeholder there: it takes the
/// mouse, and it says where the island's own SwiftUI world, which lives in the window's
/// `IslandLayer`, should be drawn.
///
/// Why the two are apart: a SwiftUI view that redraws inside the control surface makes the
/// whole surface lay itself out again, sixty times a second for a moving waveform. In the
/// layer, beside the surface in the view tree instead of inside it, the same redraw touches
/// nothing else. (Stopping the redraw from being reported upward does not work: that report
/// is also what makes it happen, and the island freezes.)
/// How big an island's content is in its own points and how big it is shown, for an island that
/// scales its content itself (see `IslandView.inside`).
@Observable
final class IslandScale {
    var local: CGSize = .zero
    var shown: CGSize = .zero
    var inside = false
}

/// An island's content, drawn as it is, or scaled by SwiftUI when the island asks for that.
struct IslandBody<Content: View>: View {
    let content: Content
    let box: IslandScale

    var body: some View {
        if box.inside, box.local.width > 0, box.local.height > 0, box.shown.width > 0 {
            content
                .frame(width: box.local.width, height: box.local.height)
                .scaleEffect(x: box.shown.width / box.local.width, y: box.shown.height / box.local.height, anchor: .topLeading)
                .frame(width: box.shown.width, height: box.shown.height, alignment: .topLeading)
        } else {
            content
        }
    }
}

final class IslandView<Content: View>: NSView {
    let host: DisplayHost<IslandBody<Content>>
    let box = IslandScale()
    /// For a large drawing (the sequencer's grid). Islands are normally shown smaller by giving
    /// their holder bounds larger than its frame, which AppKit scales. SwiftUI does not know of
    /// that scaling: it clips a canvas to the size it is shown at plus a margin, in the canvas's
    /// own points, so a large canvas shown small lost its right and bottom part. Such an island
    /// keeps a holder of the size it is shown at and lets SwiftUI do the scaling, which it then
    /// accounts for.
    var inside = false { didSet { box.inside = inside } }
    /// Clips the island to what is visible of the placeholder, inside a scrolling list for example.
    private let holder = NSView()
    private weak var layerView: IslandLayer?
    private var placed = (onScreen: CGRect.null, visible: CGRect.null, size: CGSize(width: -1, height: -1))

    init(_ content: Content) {
        host = DisplayHost(rootView: IslandBody(content: content, box: box))
        super.init(frame: .zero)
        host.sizingOptions = []
        // An island under the title bar would otherwise be pushed down by the window's safe area.
        host.safeAreaRegions = []
        holder.clipsToBounds = true
        holder.addSubview(host)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric) }
    override func invalidateIntrinsicContentSize() {}

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window {
            layerView = IslandLayer.view(in: window)
            layerView?.add(holder)
            IslandPump.shared.add(self)
            follow()
        } else {
            IslandPump.shared.remove(self)
            holder.removeFromSuperview()
            layerView = nil
            placed = (.null, .null, CGSize(width: -1, height: -1))
        }
    }

    /// Puts the island where the placeholder is now. Called once a frame: the placeholder can
    /// move without being told (a panel resized, a list scrolled, the window scaled).
    func follow() {
        guard let layerView, window != nil else { return }
        let visible = visibleRect
        let hide = visible.isEmpty || isHiddenOrHasHiddenAncestor
        if holder.isHidden != hide { holder.isHidden = hide }
        if hide { return }
        // The surface may be drawn scaled to fit the window: the island keeps its own size
        // (bounds) and is shown at the placeholder's size on screen (frame).
        if inside {
            let shown = layerView.convert(convert(bounds, to: nil), from: nil)
            if placed.onScreen != shown {
                holder.frame = shown
                holder.bounds = CGRect(origin: .zero, size: shown.size)
                host.frame = holder.bounds
                box.shown = shown.size
                placed.onScreen = shown
                Debug.moved += 1
            }
            if placed.size != bounds.size { box.local = bounds.size; placed.size = bounds.size; Debug.moved += 1 }
            return
        }
        let onScreen = layerView.convert(convert(visible, to: nil), from: nil)
        // Compared with what was asked for last time, not with what the view now reports: the
        // system rounds a frame to whole pixels, so the reported one never equals the computed
        // one and every island would be moved, and laid out again, on every frame.
        if placed.onScreen != onScreen { holder.frame = onScreen; placed.onScreen = onScreen; Debug.moved += 1 }
        if placed.visible != visible { holder.bounds = visible; placed.visible = visible; Debug.moved += 1 }
        if placed.size != bounds.size { host.frame = bounds; placed.size = bounds.size; Debug.moved += 1 }
    }

    /// Set for a control that is moved by hand; display-only islands leave it empty and let clicks through.
    var hand: Hand?
    /// Set for a surface that wants to know where it is pressed (the sequencer's grid).
    var touch: Touch?
    /// The pointer's shape over this island (a line between blocks shows which way it moves).
    var cursor: NSCursor? { didSet { if cursor !== oldValue { window?.invalidateCursorRects(for: self) } } }
    override func resetCursorRects() { if let cursor { addCursorRect(bounds, cursor: cursor) } }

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
}

/// The layer of a window where the islands' SwiftUI worlds live: above the control surface
/// and beside it in the view tree. Clicks go straight through it. One more view can be kept
/// on top of all the islands (the captions of a performance).
final class IslandLayer: NSView {
    private var top: NSView?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    static func view(in window: NSWindow) -> IslandLayer? {
        guard let content = window.contentView, let frame = content.superview else { return nil }
        if let found = frame.subviews.first(where: { $0 is IslandLayer }) as? IslandLayer { return found }
        let layer = IslandLayer(frame: content.frame)
        frame.addSubview(layer, positioned: .above, relativeTo: content)
        IslandPump.shared.layers.add(layer)
        return layer
    }

    /// Covers the window's content exactly. Done by hand once a frame: the layer can be made before
    /// the window has its size, and resizing masks scale from that first size, which may be nothing.
    func fit() {
        guard let content = window?.contentView else { return }
        guard fitted != content.frame else { return }
        fitted = content.frame
        frame = content.frame
        top?.frame = bounds
        for board in boards { board.frame = bounds }
    }

    func add(_ island: NSView) {
        if let top { addSubview(island, positioned: .below, relativeTo: top) } else { addSubview(island) }
    }

    private var boards: [NSView] = []
    private var fitted = CGRect.null

    /// The shared drawing boards, one per rate, each over the whole window.
    func installBoards() {
        guard boards.isEmpty else { return }
        for fps in Drawing.rates {
            let host = DisplayHost(rootView: DrawingBoard(fps: fps))
            host.sizingOptions = []
            host.safeAreaRegions = []
            host.frame = bounds
            add(host)
            boards.append(host)
        }
        fitted = .null
    }

    /// Keeps a view over the whole layer, above every island.
    func setTop(_ view: NSView) {
        top?.removeFromSuperview()
        top = view
        view.frame = bounds
        addSubview(view)
        fitted = .null
    }
}

/// Once a frame, lets every island follow its placeholder.
final class IslandPump {
    static let shared = IslandPump()
    private var follows: [ObjectIdentifier: () -> Void] = [:]
    let layers = NSHashTable<IslandLayer>.weakObjects()

    func add<Content: View>(_ island: IslandView<Content>) {
        follows[ObjectIdentifier(island)] = { [weak island] in island?.follow() }
    }

    func remove(_ island: NSView) { follows[ObjectIdentifier(island)] = nil }
    var count: Int { follows.count }

    func run() {
        Debug.tick()
        for layer in layers.allObjects { layer.fit() }
        // A copy: following can add or remove islands.
        for follow in Array(follows.values) { follow() }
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
    let cursor: NSCursor?
    /// A large drawing that SwiftUI should scale itself (see `IslandView.inside`).
    let inside: Bool
    let content: Content

    init(hand: Hand? = nil, touch: Touch? = nil, cursor: NSCursor? = nil, inside: Bool = false, @ViewBuilder _ content: () -> Content) {
        self.hand = hand
        self.touch = touch
        self.cursor = cursor
        self.inside = inside
        self.content = content()
    }

    func makeNSView(context: Context) -> IslandView<Content> {
        let v = IslandView(content)
        v.hand = hand
        v.touch = touch
        v.cursor = cursor
        v.inside = inside
        return v
    }

    func updateNSView(_ nsView: IslandView<Content>, context: Context) {
        nsView.host.rootView = IslandBody(content: content, box: nsView.box)
        nsView.inside = inside
        nsView.hand = hand
        nsView.touch = touch
        nsView.cursor = cursor
    }

    /// The island takes the space it is offered; SwiftUI never has to ask the view inside.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: IslandView<Content>, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}

/// The back of a block: a pane of dark glass, lit from above. The stage behind it shows through
/// blurred; a bright rim runs along the top edge and fades down the sides, a soft sheen lies under
/// that rim, and the pane throws a shadow on what is behind it. Those four things are what make a
/// flat rectangle read as a thick, lit object.
struct GlassBack: View {
    var radius: CGFloat = Theme.radius

    var body: some View {
        let skin = Theme.skin
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let blur = Theme.blur
        ZStack {
            if blur { shape.fill(.ultraThinMaterial) }
            shape.fill(LinearGradient(colors: [skin.panelTop.opacity(blur ? skin.panelOpacity.top : skin.panelOpacity.solidTop),
                                               skin.panelBottom.opacity(blur ? skin.panelOpacity.bottom : skin.panelOpacity.solidBottom)], startPoint: .top, endPoint: .bottom))
            if skin.sheen > 0 {
                shape.fill(LinearGradient(stops: [.init(color: Color.white.opacity(skin.sheen), location: 0), .init(color: .clear, location: 0.2)], startPoint: .top, endPoint: .bottom))
            }
        }
        .overlay(shape.strokeBorder(LinearGradient(stops: [.init(color: skin.rimColor.opacity(skin.rim.top), location: 0), .init(color: skin.rimColor.opacity(skin.rim.upper), location: 0.25),
                                                           .init(color: skin.rimColor.opacity(skin.rim.lower), location: 0.8), .init(color: skin.rimColor.opacity(skin.rim.bottom), location: 1)],
                                                   startPoint: .top, endPoint: .bottom), lineWidth: 1))
        .shadow(color: Color.black.opacity(skin.shadow), radius: skin.shadow > 0 ? 9 : 0, y: skin.shadow > 0 ? 5 : 0)
    }
}

/// The face of a button: a key lit from above. Off, it is a shallow raised key (lighter at the
/// top, a bright top edge); pressed, the light turns over and it reads as pushed in; on, it is
/// lit from inside in its colour with a gloss across the top half. A look can make keys hollow:
/// an outline until they are on.
struct KeyFace: View {
    var on = false
    var tint: Color = .white
    var pressed = false
    /// The colour of the rim while the key is off; none for a plain key.
    var edge: Color?
    var radius: CGFloat = 6

    var body: some View {
        let skin = Theme.skin
        let shape = RoundedRectangle(cornerRadius: min(radius, max(2, skin.radius)), style: .continuous)
        let top = skin.keyHollow ? (pressed ? 0.18 : 0) : (pressed ? skin.key.bottom + 0.03 : skin.key.top)
        let bottom = skin.keyHollow ? (pressed ? 0.18 : 0) : (pressed ? skin.key.top + 0.04 : skin.key.bottom)
        let off = LinearGradient(colors: [Color.white.opacity(top), Color.white.opacity(bottom)], startPoint: .top, endPoint: .bottom)
        shape.fill(on ? AnyShapeStyle(tint) : AnyShapeStyle(off))
            .overlay(shape.fill(LinearGradient(colors: [Color.white.opacity(on ? skin.key.gloss : 0), .clear], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.6))))
            .overlay(shape.strokeBorder(LinearGradient(colors: on ? [Color.white.opacity(skin.keyHollow ? 0.3 : 0.85), tint.opacity(0.9)]
                                                               : (skin.keyHollow ? [(edge ?? skin.rimColor).opacity(skin.key.rim), (edge ?? skin.rimColor).opacity(skin.key.rim)]
                                                                                 : [Color.white.opacity(pressed ? 0.12 : skin.key.rim), (edge ?? .white).opacity(edge == nil ? 0.08 : 0.4)]),
                                                       startPoint: .top, endPoint: .bottom), lineWidth: 1))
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
            // The header takes the block's width and never sets it: a long name or a full row of
            // pickers shortens the title instead of pushing the block's contents out over its neighbour.
            Color.clear.frame(height: 18).overlay {
                HStack(spacing: 6) {
                    Circle().fill(zone.color).frame(width: 6, height: 6).shadow(color: zone.color, radius: 3)
                    Text(title).font(Theme.label(10)).tracking(1.2).foregroundStyle(Theme.dim).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 4)
                    if let trailing { trailing.layoutPriority(1) }
                }
            }
            content.boxed()
        }
        .padding(10)
        .background(GlassBack())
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
                    .strokeBorder(selected ? Color.yellow : (bound ? Color.green : Color.white.opacity(0.7)),
                                  style: StrokeStyle(lineWidth: selected ? 2.5 : (bound ? 1.5 : 1), dash: selected || bound ? [] : [3, 3]))
                    .background(RoundedRectangle(cornerRadius: 6).fill(selected ? Color.yellow.opacity(0.28) : (bound ? Color.green.opacity(0.12) : Color.black.opacity(0.01))))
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
                    .fill(RadialGradient(colors: [Color(white: 0.34), Color(white: 0.05)], center: UnitPoint(x: 0.35, y: 0.26),
                                         startRadius: 0, endRadius: size * 0.5))
                    .overlay(Circle().strokeBorder(LinearGradient(colors: [Color.white.opacity(0.5), Color.white.opacity(0.02)], startPoint: .top, endPoint: .bottom), lineWidth: 1))
                    .shadow(color: Color.black.opacity(0.65), radius: 2.5, y: 2.5)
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
            .modifier(Placed(key: "p." + param.id, set: { param.frame = $0 }, clear: { param.frame = .zero; param.held = false })).walkable(.turn(param))
            .modifier(Learnable(id: param.id))
            // No tooltip: it opened over the knob while it was being turned. The value stands under the knob instead.
            .accessibilityHint("Drag, or two-finger scroll over it. Shift for fine adjustment, double-click for the default.")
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
                    .fill(LinearGradient(colors: [Color(white: 0.46), Color(white: 0.2), Color(white: 0.11)], startPoint: .top, endPoint: .bottom))
                    .overlay(Rectangle().fill(color).frame(height: 2).shadow(color: color, radius: 3))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(LinearGradient(colors: [Color.white.opacity(0.6), Color.white.opacity(0.08)], startPoint: .top, endPoint: .bottom), lineWidth: 1))
                    .shadow(color: Color.black.opacity(0.6), radius: 3, y: 3)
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
        .modifier(Placed(key: "p." + param.id, set: { param.frame = $0 }, clear: { param.frame = .zero; param.held = false })).walkable(.turn(param))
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
        .modifier(Placed(key: "p." + param.id, set: { param.frame = $0 }, clear: { param.frame = .zero; param.held = false })).walkable(.turn(param))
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
        .accessibilityValue(trigger.isOn ? "on" : "off")
        .modifier(Placed(key: "t." + trigger.id, set: { trigger.frame = $0 }, clear: { trigger.frame = .zero })).walkable(.press(trigger))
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
            .background(KeyFace(on: on, tint: tint, pressed: pressed, edge: tint))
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
                .background(KeyFace(on: on, tint: tint))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).walkable(name: text)
    }
}

/// A level meter. `level` is read every frame, outside SwiftUI's change tracking.
struct Meter: View {
    let level: () -> Float
    var color: Color = .green

    var body: some View {
        Drawn(fps: 30) { ctx, size, _ in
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

/// Tells a control (or a named place) where it is on screen, and takes that back when the view
/// goes away. When the surface is drawn again the new view of a control appears before the old
/// one goes, so the old one's leaving must not wipe what the new one just wrote: only the view
/// that wrote last may clear.
struct Placed: ViewModifier {
    let key: String
    let set: (CGRect) -> Void
    let clear: () -> Void
    @State private var mine = UUID()
    private static var owners: [String: UUID] = [:]

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { Placed.owners[key] = mine; set($0) }
            .onDisappear { if Placed.owners[key] == mine { Placed.owners[key] = nil; clear() } }
    }
}

extension View {
    /// Names this view as a place a caption can point at (see `Spots`).
    func spot(_ name: String) -> some View {
        modifier(Placed(key: "s." + name, set: { Spots.shared.frames[name] = $0 }, clear: { Spots.shared.frames[name] = nil }))
    }
}

/// Everything that is drawn again and again (waveforms, meters, the keyboard, the pads) is drawn
/// on three shared boards, one per rate: 60, 30 and 10 times a second. A board is one canvas over
/// the whole window, in the island layer. Before this each such piece had a SwiftUI world of its
/// own, and several hundred small updates a second cost far more than the drawing itself.
@Observable
final class Drawing {
    static let shared = Drawing()
    static let rates = [60, 30, 10]

    struct Item {
        var fps: Int
        var paused = true
        /// Where it is in the window, and its own size before any scaling of the surface.
        var frame: CGRect = .zero
        var size: CGSize = .zero
        var draw: (inout GraphicsContext, CGSize, Date) -> Void
    }

    @ObservationIgnored private(set) var items: [UUID: Item] = [:]
    /// How many pieces each board has to draw; a board with none stops its clock.
    private(set) var live: [Int: Int] = [:]

    /// Called while a view is being built: only the plain storage is touched.
    func set(_ id: UUID, fps: Int, draw: @escaping (inout GraphicsContext, CGSize, Date) -> Void) {
        if items[id] != nil { items[id]!.draw = draw; items[id]!.fps = fps } else { items[id] = Item(fps: fps, draw: draw) }
    }

    func place(_ id: UUID, frame: CGRect, size: CGSize) {
        items[id]?.frame = frame
        items[id]?.size = size
    }

    func setPaused(_ id: UUID, _ paused: Bool) {
        items[id]?.paused = paused
        count()
    }

    func remove(_ id: UUID) {
        items[id] = nil
        count()
    }

    private func count() {
        var now: [Int: Int] = [:]
        for item in items.values where !item.paused { now[item.fps, default: 0] += 1 }
        if now != live { live = now }
    }
}

/// The place of one drawn piece in the control surface. It draws nothing itself: it says where
/// the piece is and hands its drawing to the board of its rate.
struct Drawn: View {
    var fps = 30
    var paused = false
    let draw: (inout GraphicsContext, CGSize, Date) -> Void
    @State private var id = UUID()

    var body: some View {
        let _ = Drawing.shared.set(id, fps: fps, draw: draw)
        Color.clear
            .onGeometryChange(for: [CGRect].self) { [$0.frame(in: .global), CGRect(origin: .zero, size: $0.size)] } action: {
                Drawing.shared.place(id, frame: $0[0], size: $0[1].size)
            }
            .onChange(of: paused, initial: true) { _, now in Drawing.shared.setPaused(id, now) }
            .onChange(of: fps) { Drawing.shared.setPaused(id, paused) }
            .onDisappear { Drawing.shared.remove(id) }
    }
}

/// One of the shared boards.
struct DrawingBoard: View {
    let fps: Int

    var body: some View {
        let drawing = Drawing.shared
        TimelineView(.animation(minimumInterval: 1.0 / Double(fps), paused: (drawing.live[fps] ?? 0) == 0)) { timeline in
            Canvas { ctx, _ in
                // Reading the time is what makes this drawing new each tick: without it the system
                // takes the canvas for unchanged and never draws it again.
                let now = timeline.date
                for item in drawing.items.values where item.fps == fps && !item.paused && item.frame.width > 0 && item.size.width > 0 {
                    var piece = ctx
                    piece.clip(to: Path(item.frame))
                    piece.translateBy(x: item.frame.minX, y: item.frame.minY)
                    piece.scaleBy(x: item.frame.width / item.size.width, y: item.frame.height / item.size.height)
                    item.draw(&piece, item.size, now)
                }
            }
        }
    }
}

/// The label of a menu, drawn like a `Chip` so it reads as something to press.
/// The entries that put a sampled sound of this Mac in an instrument's place: the favourites, then the whole
/// bank family by family, then GarageBand's own instruments when they are installed.
struct ReadySoundItems: View {
    let slot: String

    var body: some View {
        let plugins = AppModel.shared.plugins
        let current = plugins.sound(of: slot)
        func entry(_ id: String) -> some View {
            Button((current == id ? "✓ " : "   ") + ReadySounds.title(id)) { plugins.loadSound(slot, id) }
        }
        return Group {
            Section("Your saved sounds") {
                ForEach(plugins.savedSounds, id: \.self) { name in
                    Button((plugins.slot(slot)?.name == name ? "✓ " : "   ") + name) { plugins.loadSavedSound(slot, name) }
                }
                Button("Save this sound…") {
                    if let name = TextPrompt.ask(title: "Save this sound", info: "The plug-in and everything set up inside it is kept under this name, for any instrument.", value: plugins.slot(slot)?.name ?? "") {
                        plugins.saveSound(slot, as: name)
                    }
                }.disabled(plugins.slot(slot)?.loaded != true)
                if !plugins.savedSounds.isEmpty {
                    Menu("Delete a saved sound") { ForEach(plugins.savedSounds, id: \.self) { name in Button(name) { plugins.deleteSound(name) } } }
                }
            }
            if ReadySounds.available {
                Section("Sampled sounds on this Mac") {
                    ForEach(ReadySounds.favourites, id: \.self) { n in entry("gm:\(n)") }
                    Menu("All 128 sounds") {
                        ForEach(ReadySounds.families.indices, id: \.self) { f in
                            Menu(ReadySounds.families[f]) { ForEach(f * 8..<f * 8 + 8, id: \.self) { n in entry("gm:\(n)") } }
                        }
                    }
                    if !ReadySounds.files.isEmpty {
                        Menu("GarageBand instruments") { ForEach(ReadySounds.files, id: \.path) { file in entry("file:" + file.path) } }
                    }
                }
            }
        }
    }
}

struct MenuChip: View {
    let text: String
    var body: some View {
        Text(text + " ▾").font(Theme.label(9.5)).lineLimit(1).foregroundStyle(Theme.text)
            .padding(.horizontal, 7).frame(maxHeight: .infinity).frame(minWidth: 22)
            .background(KeyFace())
            .contentShape(Rectangle())
    }
}

/// Where the scroll wheel goes when it is over one of the app's own lists.
final class ScrollAreas {
    static let shared = ScrollAreas()
    var areas: [UUID: (frame: CGRect, scroll: (CGFloat) -> Void)] = [:]

    /// Scrolls the list under a point of the window; answers whether there was one.
    func scroll(at point: CGPoint, by delta: CGFloat) -> Bool {
        guard let area = areas.values.first(where: { $0.frame.contains(point) }) else { return false }
        area.scroll(delta)
        return true
    }
}

/// A list of rows of one height that scrolls on its own, without the system's scroll view.
/// The control surface is drawn scaled down when the window is narrower than it was designed
/// for, and the system's scroll view does not follow that: its contents turn into a blank slab.
/// Only the rows in view are built, and the list moves a whole row at a time, so no row is
/// ever half outside the list where it could take a click meant for something else.
struct RowList<Item, ID: Hashable, Row: View>: View {
    let items: [Item]
    let id: KeyPath<Item, ID>
    var rowHeight: CGFloat = 24
    var spacing: CGFloat = 0
    @ViewBuilder let row: (Item) -> Row
    @State private var first = 0
    @State private var pending: CGFloat = 0
    @State private var area = UUID()

    var body: some View {
        GeometryReader { geo in
            let step = rowHeight + spacing
            let fits = max(1, Int((geo.size.height + spacing) / step))
            let last = max(0, items.count - fits)
            let start = min(last, max(0, first))
            let shown = Array(items[min(start, items.count)..<min(items.count, start + fits)])
            ZStack(alignment: .topLeading) {
                VStack(spacing: spacing) {
                    ForEach(shown, id: id) { item in row(item).frame(height: rowHeight) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                if items.count > fits {
                    // Where the view is in the list.
                    let track = geo.size.height
                    let thumb = max(18, track * CGFloat(fits) / CGFloat(items.count))
                    Capsule().fill(Color.white.opacity(0.28))
                        .frame(width: 3, height: thumb)
                        .offset(x: geo.size.width - 4, y: (track - thumb) * CGFloat(start) / CGFloat(max(1, last)))
                        .allowsHitTesting(false)
                }
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                ScrollAreas.shared.areas[area] = (frame, { delta in
                    // Fingers moving up bring later rows in; a row is passed for every row's height of travel.
                    pending -= delta
                    let rows = Int(pending / step)
                    guard rows != 0 else { return }
                    pending -= CGFloat(rows) * step
                    first = min(max(0, items.count - fits), max(0, first + rows))
                })
            }
            .onChange(of: items.count) { first = min(max(0, items.count - fits), first) }
        }
        .onDisappear { ScrollAreas.shared.areas[area] = nil }
    }
}
