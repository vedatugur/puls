import Foundation
import Observation
import CoreGraphics

/// A block of the control surface. Most there is one of (the decks, the mixer); a synth panel, a
/// keyboard and an input panel exist once for every instrument and every input.
struct Block: Hashable, Codable {
    enum Kind: String, CaseIterable, Codable { case deckA, fxLeft, mixer, deckB, fxRight, synth, pads, input, tabs, seq, keys, keypad, drums }

    var kind: Kind
    /// Which instrument (synth, keys) or which input this block is for; 0 for the first, and for blocks there is one of.
    var n = 0

    static let deckA = Block(kind: .deckA), deckB = Block(kind: .deckB), fxLeft = Block(kind: .fxLeft), fxRight = Block(kind: .fxRight)
    static let mixer = Block(kind: .mixer), pads = Block(kind: .pads), tabs = Block(kind: .tabs), seq = Block(kind: .seq)
    /// The drum machine as an instrument: its kit, its sixteen sounds and its out.
    static let drums = Block(kind: .drums)
    /// The first instrument's synth panel and the first input's panel.
    static let synth = Block(kind: .synth), input = Block(kind: .input)
    static func synth(of instrument: Int) -> Block { Block(kind: .synth, n: instrument) }
    static func keys(of instrument: Int) -> Block { Block(kind: .keys, n: instrument) }
    static func input(of input: Int) -> Block { Block(kind: .input, n: input) }
    static func keypad(of index: Int) -> Block { Block(kind: .keypad, n: index) }

    /// The nine blocks the surface starts with, in the order the standard arrangement places them.
    static let standard: [Block] = [.deckA, .fxLeft, .mixer, .deckB, .fxRight, .synth, .pads, .input, .tabs]

    /// The name the block is stored and pointed at by: "mixer", "synth", "synth:2" (the third instrument's).
    var rawValue: String { n == 0 ? kind.rawValue : "\(kind.rawValue):\(n)" }

    init(kind: Kind, n: Int = 0) { self.kind = kind; self.n = n }

    init?(rawValue: String) {
        let parts = rawValue.split(separator: ":", maxSplits: 1).map(String.init)
        guard let first = parts.first, let kind = Kind(rawValue: first) else { return nil }
        self.kind = kind
        n = parts.count > 1 ? (Int(parts[1]) ?? 0) : 0
    }

    init(from decoder: Decoder) throws {
        let name = try decoder.singleValueContainer().decode(String.self)
        guard let block = Block(rawValue: name) else { throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "unknown block \(name)")) }
        self = block
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }

    var title: String {
        switch kind {
        case .deckA: return "Deck A"
        case .deckB: return "Deck B"
        case .fxLeft: return "FX 1 / 3"
        case .fxRight: return "FX 2 / 4"
        case .mixer: return "Mixer"
        case .pads: return "Pads"
        case .tabs: return "Tabs"
        case .seq: return "Sequencer"
        case .synth: return (n > 0 ? "Instrument: " : "Synth panel: ") + (AppModel.shared.instrument(n)?.name ?? "SYNTH")
        case .keys: return "Keyboard: " + (AppModel.shared.instrument(n)?.name ?? "SYNTH")
        case .input: return "Input: " + (AppModel.shared.input(at: n)?.name ?? "INPUT")
        case .keypad: return "Keypad \(n + 1)"
        case .drums: return "Drums: the kit and its sounds"
        }
    }

    /// The smallest size the block is laid out at. In a smaller place it is laid out at this size
    /// and drawn smaller to fit; the lines between blocks stop at `Arrangement.floor` of it.
    var least: CGSize {
        switch kind {
        case .deckA, .deckB: CGSize(width: 520, height: 360)
        case .fxLeft, .fxRight: CGSize(width: 500, height: 100)
        case .mixer: CGSize(width: 400, height: 470)
        // The main synth block is the whole panel; an instrument's own block is a small card.
        case .synth: n > 0 ? (AppModel.shared.instrument(n)?.kit != nil ? CGSize(width: 300, height: 230) : CGSize(width: 270, height: 132)) : CGSize(width: 540, height: 330)
        case .pads: CGSize(width: 250, height: 320)
        case .input: CGSize(width: 190, height: 320)
        case .tabs: CGSize(width: 420, height: 320)
        case .seq: CGSize(width: 780, height: 300)
        case .keys: CGSize(width: 420, height: 130)
        case .keypad: CGSize(width: 250, height: 290)
        case .drums: CGSize(width: 320, height: 310)
        }
    }
}

/// One piece of the surface: a block, or a row or column of further pieces. The surface is one
/// such piece, so the whole arrangement is a tree, and the lines between pieces can be dragged.
struct Pane: Codable, Equatable {
    enum Axis: String, Codable {
        /// The pieces sit side by side.
        case row
        /// The pieces sit one above the other.
        case column
    }

    var block: Block?
    var axis: Axis = .row
    var children: [Pane] = []
    /// The piece's share of its row's width or its column's height, against its neighbours' weights.
    var weight: Double = 1

    static func leaf(_ block: Block, _ weight: Double = 1) -> Pane { Pane(block: block, weight: weight) }
    static func split(_ axis: Axis, _ weight: Double = 1, _ children: [Pane]) -> Pane { Pane(block: nil, axis: axis, children: children, weight: weight) }

    var blocks: [Block] { block.map { [$0] } ?? children.flatMap(\.blocks) }

    /// Every block at most once, and at least one of them.
    var valid: Bool {
        let all = blocks
        return !all.isEmpty && Set(all).count == all.count
    }

    subscript(path: [Int]) -> Pane {
        get { path.isEmpty ? self : children[path[0]][Array(path.dropFirst())] }
        set { if path.isEmpty { self = newValue } else { children[path[0]][Array(path.dropFirst())] = newValue } }
    }

    func path(to target: Block) -> [Int]? {
        if block == target { return [] }
        for (i, child) in children.enumerated() { if let rest = child.path(to: target) { return [i] + rest } }
        return nil
    }

    /// Puts the tree back in its plainest form after a change: no empty rows, no row holding a
    /// single piece, no row directly inside a row.
    mutating func tidy() {
        guard block == nil else { return }
        for i in children.indices { children[i].tidy() }
        children.removeAll { $0.block == nil && $0.children.isEmpty }
        var flat: [Pane] = []
        for child in children {
            if child.block == nil, child.axis == axis {
                let total = child.children.reduce(0) { $0 + $1.weight }
                for var inner in child.children {
                    inner.weight = total > 0 ? inner.weight / total * child.weight : child.weight
                    flat.append(inner)
                }
            } else {
                flat.append(child)
            }
        }
        children = flat
        if children.count == 1 {
            let mine = weight
            self = children[0]
            weight = mine
        }
    }

    /// Takes a block out. Answers false when it is not here, or is the only thing here.
    mutating func remove(_ target: Block) -> Bool {
        for i in children.indices {
            if children[i].block == target { children.remove(at: i); return true }
            if children[i].remove(target) { return true }
        }
        return false
    }

    /// Puts a block on one side of another: in the same row when the row runs that way, otherwise
    /// the two share the place the other had.
    mutating func insert(_ new: Block, beside target: Block, _ edge: Arrangement.Edge, share: Double = 0.5) -> Bool {
        let need: Axis = edge == .left || edge == .right ? .row : .column
        let first = edge == .left || edge == .top
        let share = min(0.8, max(0.2, share))
        if block == target {
            self = .split(need, weight, first ? [.leaf(new, share), .leaf(target, 1 - share)] : [.leaf(target, 1 - share), .leaf(new, share)])
            return true
        }
        for i in children.indices {
            if children[i].block == target, axis == need {
                let whole = children[i].weight
                children[i].weight = whole * (1 - share)
                children.insert(.leaf(new, whole * share), at: first ? i : i + 1)
                return true
            }
            if children[i].insert(new, beside: target, edge, share: share) { return true }
        }
        return false
    }

    /// The arrangement the app starts with, with the nine first blocks in a given order
    /// (the order the old fixed places listed them in).
    static func standard(_ order: [Block] = Block.standard) -> Pane {
        let b = order.count == 9 ? order : Block.standard
        return .split(.column, 1, [
            .split(.row, 478, [
                .split(.column, 527, [.leaf(b[0], 366), .leaf(b[1], 104)]),
                .leaf(b[2], 426),
                .split(.column, 527, [.leaf(b[3], 366), .leaf(b[4], 104)]),
            ]),
            .split(.row, 352, [.leaf(b[5], 556), .leaf(b[6], 268), .leaf(b[7], 196), .leaf(b[8], 452)]),
        ])
    }
}

/// Where every block sits and how big it is, the arrangements saved under a name, and the two
/// things done by hand: dragging a line between blocks, and dragging a block to another place.
@Observable
final class Arrangement {
    enum Edge: String { case left, right, top, bottom, center }

    /// The room between two pieces; the line that is dragged lives in it.
    static let gap: CGFloat = 8
    /// A line cannot be dragged so far that a block would be drawn below this share of its size.
    static let floor: CGFloat = 0.55

    /// A line between two neighbours.
    struct Divider: Identifiable, Equatable {
        let id: String
        /// The row or column the line is in, and the piece it follows.
        let path: [Int]
        let index: Int
        let axis: Pane.Axis
        let rect: CGRect
    }

    /// A block being carried to another place.
    struct Drag: Equatable {
        var block: Block
        /// Where the pointer is, in window points.
        var point: CGPoint
        /// The block it is over and the side of it, or a side of the whole surface.
        var target: Block?
        var edge: Edge = .center
        var whole = false
        /// Where the block would land, in window points.
        var landing: CGRect?
        /// The pointer has moved far enough for this to be a drag and not a click.
        var moved = false
    }

    private(set) var tree: Pane = .standard()
    /// The bottom row, put aside while the sequencer sits in its place.
    private(set) var stash: Pane?
    /// One block shown over the whole surface for a while; the arrangement itself is untouched.
    var zoomed: Block?
    private(set) var drag: Drag?
    /// Arranging: every block can be picked up anywhere on it, and its controls rest meanwhile.
    var arranging = false
    /// A line is being dragged: the surface follows without easing.
    private(set) var resizing = false
    /// Saved arrangements by name.
    private(set) var views: [String: Data] = [:]

    // What the surface last drew, in its own points: read to find what the pointer is over.
    @ObservationIgnored private(set) var frames: [Block: CGRect] = [:]
    @ObservationIgnored private(set) var dividers: [Divider] = []
    @ObservationIgnored private var lengths: [String: [CGFloat]] = [:]
    @ObservationIgnored private var area: CGRect = .zero
    /// How much smaller than its own points the surface is drawn in the window.
    @ObservationIgnored var surfaceScale: CGFloat = 1
    @ObservationIgnored private var grabbed: (path: [Int], index: Int, first: CGFloat, second: CGFloat, least: (CGFloat, CGFloat))?
    @ObservationIgnored private var dragStart: CGPoint = .zero
    @ObservationIgnored private var resizeStart: CGPoint = .zero
    @ObservationIgnored private var resizeAxis: Pane.Axis = .row

    /// Test runs keep to themselves: they start from the standard arrangement and store nothing.
    @ObservationIgnored private let stored = !Host.testing

    private struct Saved: Codable { var tree: Pane; var stash: Pane? }

    init() {
        guard stored else { return }
        let d = UserDefaults.standard
        if let data = d.data(forKey: "puls.panes"), let saved = try? JSONDecoder().decode(Saved.self, from: data), saved.tree.valid {
            tree = saved.tree
            stash = saved.stash
        } else if let old = d.stringArray(forKey: "puls.layout"), let blocks = Arrangement.nine(old) {
            // An arrangement from before the blocks could be resized: the same blocks in the same places.
            tree = .standard(blocks)
        }
        if let saved = d.dictionary(forKey: "puls.paneViews") as? [String: Data] {
            views = saved.filter { (try? JSONDecoder().decode(Saved.self, from: $0.value))?.tree.valid == true }
        } else if let old = d.dictionary(forKey: "puls.views") as? [String: [String]] {
            for (name, names) in old {
                if let blocks = Arrangement.nine(names), let data = try? JSONEncoder().encode(Saved(tree: .standard(blocks), stash: nil)) { views[name] = data }
            }
        }
    }

    private static func nine(_ names: [String]) -> [Block]? {
        let blocks = names.compactMap(Block.init(rawValue:))
        return blocks.count == 9 && Set(blocks).count == 9 && !blocks.contains(.seq) ? blocks : nil
    }

    // MARK: What is where

    var shown: [Block] { tree.blocks }
    /// Every block there could be right now: the nine first, and a synth panel and a keyboard for
    /// every instrument, an input panel for every input. (The sequencer comes and goes with its own button.)
    static var known: [Block] {
        let app = AppModel.shared
        var all = Block.standard
        for instrument in app.instruments {
            if instrument.index > 0 { all.append(.synth(of: instrument.index)) }
            all.append(.keys(of: instrument.index))
        }
        for input in app.inputs where input.index > 0 { all.append(.input(of: input.index)) }
        for pad in app.keypads { all.append(.keypad(of: pad.index)) }
        all.append(.drums)
        return all
    }

    /// Blocks that are not on the surface and can be brought to it.
    var closed: [Block] {
        let here = Set(tree.blocks + (stash?.blocks ?? []))
        return Arrangement.known.filter { !here.contains($0) }
    }

    /// Takes a block off the surface because what it showed is gone (an instrument or input was removed).
    func forget(_ block: Block) {
        if tree.blocks.contains(block) { close(block) }
    }

    /// After a session is read: blocks of instruments and inputs that are not there are taken off.
    func reconcile() {
        let known = Set(Arrangement.known + [.seq])
        for block in tree.blocks where !known.contains(block) { close(block) }
    }
    /// The bottom row is put aside under the sequencer.
    var hasStash: Bool { stash != nil }
    var isDefault: Bool { tree == .standard() && stash == nil }
    /// The name of the saved arrangement on screen, if the current one is one of them.
    var current: String? {
        guard let now = try? JSONEncoder().encode(Saved(tree: tree, stash: stash)) else { return nil }
        return views.first { $0.value == now }?.key
    }

    /// How much a block has to be drawn smaller to sit in a place: 1 when it fits as designed.
    static func scale(_ block: Block, in place: CGSize) -> CGFloat {
        max(0.2, min(1, place.width / block.least.width, place.height / block.least.height))
    }

    // MARK: Sizes

    /// The smallest a piece may be made by dragging lines.
    static func least(_ pane: Pane) -> CGSize {
        if let block = pane.block { return CGSize(width: block.least.width * floor, height: block.least.height * floor) }
        var along: CGFloat = 0, across: CGFloat = 0
        for child in pane.children {
            let s = least(child)
            along += pane.axis == .row ? s.width : s.height
            across = max(across, pane.axis == .row ? s.height : s.width)
        }
        along += gap * CGFloat(max(0, pane.children.count - 1))
        return pane.axis == .row ? CGSize(width: along, height: across) : CGSize(width: across, height: along)
    }

    /// How a row's width (or a column's height) is shared out: by weight, but nobody below their least.
    static func share(_ pane: Pane, of total: CGFloat) -> [CGFloat] {
        let n = pane.children.count
        guard n > 0 else { return [] }
        let room = max(0, total - gap * CGFloat(n - 1))
        let leasts = pane.children.map { pane.axis == .row ? least($0).width : least($0).height }
        let need = leasts.reduce(0, +)
        if need >= room { return leasts.map { need > 0 ? $0 / need * room : room / CGFloat(n) } }
        var result = [CGFloat](repeating: 0, count: n)
        var held = [Bool](repeating: false, count: n)
        while true {
            let taken = (0..<n).reduce(CGFloat(0)) { $0 + (held[$1] ? leasts[$1] : 0) }
            let weights = (0..<n).reduce(0.0) { $0 + (held[$1] ? 0 : max(0.0001, pane.children[$1].weight)) }
            var again = false
            for i in 0..<n {
                if held[i] { result[i] = leasts[i]; continue }
                result[i] = (room - taken) * CGFloat(max(0.0001, pane.children[i].weight) / weights)
                if result[i] < leasts[i] { held[i] = true; again = true }
            }
            if !again { return result }
        }
    }

    private static func key(_ path: [Int]) -> String { path.map(String.init).joined(separator: ".") }

    private func place(_ pane: Pane, _ rect: CGRect, _ path: [Int]) {
        if let block = pane.block { frames[block] = rect; return }
        let row = pane.axis == .row
        let sizes = Arrangement.share(pane, of: row ? rect.width : rect.height)
        lengths[Arrangement.key(path)] = sizes
        var at = row ? rect.minX : rect.minY
        for (i, child) in pane.children.enumerated() {
            let r = row ? CGRect(x: at, y: rect.minY, width: sizes[i], height: rect.height) : CGRect(x: rect.minX, y: at, width: rect.width, height: sizes[i])
            place(child, r, path + [i])
            at += sizes[i]
            if i < pane.children.count - 1 {
                // The line takes the gap and a little of each neighbour's edge, so it is easy to catch.
                let line = row ? CGRect(x: at - 2, y: rect.minY, width: Arrangement.gap + 4, height: rect.height)
                               : CGRect(x: rect.minX, y: at - 2, width: rect.width, height: Arrangement.gap + 4)
                dividers.append(Divider(id: Arrangement.key(path) + "/\(i)", path: path, index: i, axis: pane.axis, rect: line))
                at += Arrangement.gap
            }
        }
    }

    /// Works out where every block goes inside `rect` (the surface's own points). Called by the surface as it draws.
    func plan(in rect: CGRect) {
        frames = [:]; dividers = []; lengths = [:]
        area = rect
        if let zoomed, tree.blocks.contains(zoomed) { frames[zoomed] = rect; return }
        place(tree, rect, [])
    }

    // MARK: Dragging a line

    /// A line is caught at a point of the window; `resize(to:)` then follows the pointer.
    func beginResize(_ divider: Divider, at point: CGPoint) {
        resizeStart = point
        resizeAxis = divider.axis
        beginResize(divider)
    }

    func resize(to point: CGPoint) {
        let moved = resizeAxis == .row ? point.x - resizeStart.x : point.y - resizeStart.y
        resize(by: moved / max(0.01, surfaceScale))
    }

    func beginResize(_ divider: Divider) {
        guard let sizes = lengths[Arrangement.key(divider.path)], divider.index + 1 < sizes.count else { return }
        var pane = tree[divider.path]
        guard pane.children.count == sizes.count else { return }
        // From here on the weights of this row are its sizes in points, so a drag moves exactly what it shows.
        for i in pane.children.indices { pane.children[i].weight = Double(sizes[i]) }
        tree[divider.path] = pane
        let row = pane.axis == .row
        let a = Arrangement.least(pane.children[divider.index]), b = Arrangement.least(pane.children[divider.index + 1])
        grabbed = (divider.path, divider.index, sizes[divider.index], sizes[divider.index + 1], (row ? a.width : a.height, row ? b.width : b.height))
        resizing = true
    }

    /// Moves the grabbed line `delta` points (the surface's own) from where it was grabbed.
    func resize(by delta: CGFloat) {
        guard let g = grabbed else { return }
        let both = g.first + g.second
        let first = min(max(g.first + delta, g.least.0), max(g.least.0, both - g.least.1))
        var pane = tree[g.path]
        guard g.index + 1 < pane.children.count else { return }
        pane.children[g.index].weight = Double(first)
        pane.children[g.index + 1].weight = Double(both - first)
        if pane != tree[g.path] { tree[g.path] = pane }
    }

    func endResize() {
        guard grabbed != nil else { return }
        grabbed = nil
        resizing = false
        persist()
    }

    // MARK: Carrying a block

    /// What the pointer is over, at a point in the surface's own points.
    func target(at p: CGPoint, carrying block: Block) -> (target: Block?, edge: Edge, whole: Bool, landing: CGRect?) {
        // The rim of the whole surface: the block becomes a full row or column there.
        let rim: CGFloat = 14
        if area.insetBy(dx: -rim, dy: -rim).contains(p), tree.blocks.count > 1 {
            var edge: Edge?
            if p.x < area.minX + rim { edge = .left } else if p.x > area.maxX - rim { edge = .right }
            else if p.y < area.minY + rim { edge = .top } else if p.y > area.maxY - rim { edge = .bottom }
            if let edge {
                let w = area.width * 0.28, h = area.height * 0.3
                let landing: CGRect = switch edge {
                case .left: CGRect(x: area.minX, y: area.minY, width: w, height: area.height)
                case .right: CGRect(x: area.maxX - w, y: area.minY, width: w, height: area.height)
                case .top: CGRect(x: area.minX, y: area.minY, width: area.width, height: h)
                default: CGRect(x: area.minX, y: area.maxY - h, width: area.width, height: h)
                }
                return (nil, edge, true, landing)
            }
        }
        guard let (over, f) = frames.first(where: { $0.key != block && $0.value.insetBy(dx: -Arrangement.gap / 2, dy: -Arrangement.gap / 2).contains(p) }) else { return (nil, .center, false, nil) }
        // The nearest side when the pointer is in the outer third, the middle otherwise.
        let x = (p.x - f.minX) / max(1, f.width), y = (p.y - f.minY) / max(1, f.height)
        let sides: [(Edge, CGFloat)] = [(.left, x), (.right, 1 - x), (.top, y), (.bottom, 1 - y)]
        let near = sides.min { $0.1 < $1.1 }!
        let edge: Edge = near.1 < 0.3 ? near.0 : .center
        let landing: CGRect = switch edge {
        case .left: CGRect(x: f.minX, y: f.minY, width: f.width / 2, height: f.height)
        case .right: CGRect(x: f.midX, y: f.minY, width: f.width / 2, height: f.height)
        case .top: CGRect(x: f.minX, y: f.minY, width: f.width, height: f.height / 2)
        case .bottom: CGRect(x: f.minX, y: f.midY, width: f.width, height: f.height / 2)
        case .center: f
        }
        return (over, edge, false, landing)
    }

    func beginDrag(_ block: Block, at point: CGPoint) {
        dragStart = point
        drag = Drag(block: block, point: point)
    }

    func drag(to point: CGPoint) {
        guard var d = drag else { return }
        d.point = point
        if !d.moved, hypot(point.x - dragStart.x, point.y - dragStart.y) > 5 { d.moved = true }
        if d.moved {
            let k = surfaceScale
            let found = target(at: CGPoint(x: point.x / k, y: point.y / k), carrying: d.block)
            d.target = found.target; d.edge = found.edge; d.whole = found.whole
            d.landing = found.landing.map { CGRect(x: $0.minX * k, y: $0.minY * k, width: $0.width * k, height: $0.height * k) }
        }
        if d != drag { drag = d }
    }

    /// Lets the block go. Answers whether it was carried at all (false: it was only clicked).
    @discardableResult
    func endDrag() -> Bool {
        guard let d = drag else { return false }
        drag = nil
        guard d.moved else { return false }
        if d.whole { dock(d.block, edge: d.edge) } else if let target = d.target { move(d.block, to: target, d.edge) }
        return true
    }

    // MARK: Changes

    /// Puts a block on a side of another, or, with `.center`, makes the two change places.
    func move(_ block: Block, to target: Block, _ edge: Edge) {
        guard block != target, tree.blocks.contains(block), tree.blocks.contains(target) else { return }
        var next = tree
        if edge == .center {
            guard let a = next.path(to: block), let b = next.path(to: target) else { return }
            next[a].block = target
            next[b].block = block
        } else {
            guard next.remove(block) else { return }
            next.tidy()
            guard next.insert(block, beside: target, edge) else { return }
            next.tidy()
        }
        commit(next)
    }

    /// Makes a block a full row or column along one side of the whole surface.
    func dock(_ block: Block, edge: Edge) {
        guard edge != .center, tree.blocks.count > 1 else { return }
        var next = tree
        guard next.remove(block) else { return }
        next.tidy()
        let axis: Pane.Axis = edge == .left || edge == .right ? .row : .column
        var rest = next
        rest.weight = 0.7
        let piece = Pane.leaf(block, 0.3)
        next = .split(axis, 1, edge == .left || edge == .top ? [piece, rest] : [rest, piece])
        next.tidy()
        commit(next)
    }

    /// Takes a block off the surface; "+ BLOK" brings it back. The last block stays.
    /// Shares a row out again by what each of its pieces needs, so none is drawn small beside a
    /// neighbour with room to spare.
    static func balance(_ tree: inout Pane, rowOf block: Block) {
        guard let path = tree.path(to: block), !path.isEmpty else { return }
        let parent = Array(path.dropLast())
        guard tree[parent].axis == .row else { return }
        for i in tree[parent].children.indices { tree[parent].children[i].weight = Double(least(tree[parent].children[i]).width) }
    }

    /// The row a block sits in is shared out again by what each block needs.
    func balanceRow(of block: Block) {
        var next = tree
        Arrangement.balance(&next, rowOf: block)
        commit(next)
    }

    func close(_ block: Block) {
        var next = tree
        guard next.blocks.count > 1, next.remove(block) else { return }
        next.tidy()
        commit(next)
    }

    /// Brings a block onto the surface. It shares the place of a block of its own kind when there
    /// is one (a keyboard goes under its synth panel, a second input beside the first), otherwise
    /// of the biggest block, and takes the share of that place that fits its size.
    func open(_ block: Block) {
        guard !tree.blocks.contains(block), stash?.blocks.contains(block) != true else { return }
        var next = tree
        let here = frames.filter { next.blocks.contains($0.key) }
        let family: [Block.Kind] = block.kind == .keys ? [.synth, .keys] : ([.keypad, .drums].contains(block.kind) ? [.keypad, .drums, .pads] : [block.kind])
        let kin = here.filter { family.contains($0.key.kind) }.max { $0.value.width * $0.value.height < $1.value.width * $1.value.height }
        let biggest = here.max { $0.value.width * $0.value.height < $1.value.width * $1.value.height }
        // A second keyboard goes beside the first: two instruments are played side by side.
        if block.kind == .keys, let other = next.blocks.last(where: { $0.kind == .keys }) {
            _ = next.insert(block, beside: other, .right, share: 0.5)
            next.tidy()
            commit(next)
            return
        }
        // The drum block stands beside the pads, and the row they share is given out again by what each
        // block needs: an instrument beside its hand, neither drawn small.
        if block.kind == .drums, next.blocks.contains(.pads) {
            _ = next.insert(block, beside: .pads, .right, share: 0.5)
            next.tidy()
            Arrangement.balance(&next, rowOf: block)
            commit(next)
            return
        }
        guard let host = kin ?? biggest ?? next.blocks.first.map({ ($0, CGRect(x: 0, y: 0, width: 2, height: 1)) }) else { return }
        // Under the host when that leaves both closer to their own shape, beside it otherwise.
        let a = block.least, b = host.0.least, place = host.1.size
        let stacked = min(place.width / max(a.width, b.width), place.height / (a.height + b.height))
        let sideBySide = min(place.width / (a.width + b.width), place.height / max(a.height, b.height))
        let below = stacked >= sideBySide
        _ = next.insert(block, beside: host.0, below ? .bottom : .right,
                        share: below ? Double(a.height / (a.height + b.height)) : Double(a.width / (a.width + b.width)))
        next.tidy()
        commit(next)
    }

    /// Shows or hides the sequencer. It opens in the place of the bottom row, which is put aside
    /// and comes back when the sequencer closes; from there it can be moved and sized like any block.
    func setSequencer(_ on: Bool) {
        let here = tree.blocks.contains(.seq)
        guard on != here else { return }
        var next = tree
        if on {
            if next.block == nil, next.axis == .column, next.children.count >= 2 {
                let row = next.children.removeLast()
                stash = row
                next.children.append(.leaf(.seq, row.weight))
            } else {
                var rest = next
                rest.weight = 0.57
                next = .split(.column, 1, [rest, .leaf(.seq, 0.43)])
            }
        } else {
            if let row = stash {
                if next.block == nil, next.axis == .column, next.children.last?.block == .seq {
                    next.children[next.children.count - 1] = row
                } else {
                    _ = next.remove(.seq)
                    next.tidy()
                    var rest = next
                    rest.weight = 0.57
                    var back = row
                    back.weight = 0.43
                    next = .split(.column, 1, [rest, back])
                }
                stash = nil
            } else if next.block == .seq {
                next = .standard()
            } else {
                _ = next.remove(.seq)
            }
            if zoomed == .seq { zoomed = nil }
        }
        next.tidy()
        commit(next)
    }

    /// Brings the row the sequencer put aside back while the sequencer stays: all three on screen.
    func restoreStash() {
        guard var row = stash else { return }
        var rest = tree
        rest.weight = 0.62
        row.weight = 0.38
        stash = nil
        var next = Pane.split(.column, 1, [rest, row])
        next.tidy()
        commit(next)
    }

    private func commit(_ changed: Pane) {
        var next = changed
        // The sequencer sat in the bottom row's place; once it is carried elsewhere that place is
        // free again, and the row that was put aside comes back to it.
        if var row = stash, next.blocks.contains(.seq), !(next.block == nil && next.axis == .column && next.children.last?.block == .seq) {
            var rest = next
            rest.weight = 0.6
            row.weight = 0.4
            next = .split(.column, 1, [rest, row])
            next.tidy()
            stash = nil
        }
        guard next.valid else { return }
        if let z = zoomed, !next.blocks.contains(z) { zoomed = nil }
        tree = next
        persist()
    }

    func reset() {
        let seq = tree.blocks.contains(.seq)
        stash = nil
        zoomed = nil
        tree = .standard()
        if seq { setSequencer(true) } else { persist() }
    }

    func save(as name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, let data = try? JSONEncoder().encode(Saved(tree: tree, stash: stash)) else { return }
        views[name] = data
        persist()
    }

    func apply(_ name: String) {
        guard let data = views[name], let saved = try? JSONDecoder().decode(Saved.self, from: data), saved.tree.valid else { return }
        zoomed = nil
        tree = saved.tree
        stash = saved.stash
        // Whether the sequencer is open is the sequencer's to say; the surface brings the two in line.
        AppModel.shared.seq.open = tree.blocks.contains(.seq)
        persist()
    }

    func delete(_ name: String) {
        views[name] = nil
        persist()
    }

    /// The arrangement on screen as a project keeps it, and back.
    var kept: Data? { try? JSONEncoder().encode(Saved(tree: tree, stash: stash)) }
    func use(_ data: Data) {
        guard let saved = try? JSONDecoder().decode(Saved.self, from: data), saved.tree.valid else { return }
        tree = saved.tree
        stash = saved.stash
    }

    private func persist() {
        guard stored else { return }
        if let data = try? JSONEncoder().encode(Saved(tree: tree, stash: stash)) { UserDefaults.standard.set(data, forKey: "puls.panes") }
        UserDefaults.standard.set(views, forKey: "puls.paneViews")
    }
}
