import Foundation
import Observation
import CoreGraphics

/// The blocks of the control surface. Each sits in one of the surface's places; dragging a
/// block onto another makes the two change places.
enum Block: String, CaseIterable, Codable {
    case deckA, fxLeft, mixer, deckB, fxRight, synth, pads, input, tabs

    var title: String {
        switch self {
        case .deckA: "Deck A"
        case .deckB: "Deck B"
        case .fxLeft: "FX 1 / 3"
        case .fxRight: "FX 2 / 4"
        case .mixer: "Mixer"
        case .synth: "Synth"
        case .pads: "Pad'ler"
        case .input: "Enstrüman girişi"
        case .tabs: "Sekmeler"
        }
    }

    /// The smallest size the block is laid out at. In a smaller place it is drawn at this size
    /// and scaled down to fit; below `Arrangement.smallest` of its size it is not allowed there.
    var least: CGSize {
        switch self {
        case .deckA, .deckB: CGSize(width: 520, height: 380)
        case .fxLeft, .fxRight: CGSize(width: 500, height: 100)
        case .mixer: CGSize(width: 400, height: 470)
        case .synth: CGSize(width: 540, height: 330)
        case .pads: CGSize(width: 250, height: 320)
        case .input: CGSize(width: 190, height: 320)
        case .tabs: CGSize(width: 420, height: 320)
        }
    }
}

/// Which block is in which place, and the arrangements saved under a name.
@Observable
final class Arrangement {
    /// A block may be drawn this much smaller than it was designed, no more: below that its
    /// knobs and words stop being usable.
    static let smallest: CGFloat = 0.62

    /// The block in each place, in the order the surface lists its places.
    private(set) var order: [Block] = Block.allCases
    /// Saved arrangements by name.
    private(set) var views: [String: [String]] = [:]
    /// The name of the saved arrangement on screen, if the current one is one of them.
    var current: String? { views.first { $0.value == order.map(\.rawValue) }?.key }
    var isDefault: Bool { order == Block.allCases }

    /// The size of every place, set by the surface each time it is laid out.
    @ObservationIgnored var places: [CGSize] = []

    /// Test runs keep to themselves: they start from the default arrangement and store nothing.
    @ObservationIgnored private let stored = !(CommandLine.arguments.contains("--sandbox") || CommandLine.arguments.contains("--uitest"))

    init() {
        guard stored else { return }
        let d = UserDefaults.standard
        if let saved = d.stringArray(forKey: "puls.layout"), let blocks = Arrangement.blocks(saved) { order = blocks }
        if let saved = d.dictionary(forKey: "puls.views") as? [String: [String]] { views = saved.filter { Arrangement.blocks($0.value) != nil } }
    }

    /// A stored arrangement is only taken if it names every block exactly once.
    private static func blocks(_ names: [String]) -> [Block]? {
        let blocks = names.compactMap(Block.init(rawValue:))
        return blocks.count == Block.allCases.count && Set(blocks).count == blocks.count ? blocks : nil
    }

    /// How much a block has to be scaled to sit in a place: 1 when it fits as designed.
    static func scale(_ block: Block, in place: CGSize) -> CGFloat {
        min(1, place.width / block.least.width, place.height / block.least.height)
    }

    func fits(_ block: Block, place index: Int) -> Bool {
        guard index < places.count else { return true }
        return Arrangement.scale(block, in: places[index]) >= Arrangement.smallest
    }

    /// Makes two blocks change places. Answers false, and changes nothing, when one of them
    /// would be too small to use in the other's place.
    @discardableResult
    func swap(_ a: Block, _ b: Block) -> Bool {
        guard a != b, let i = order.firstIndex(of: a), let j = order.firstIndex(of: b) else { return false }
        guard fits(a, place: j), fits(b, place: i) else { return false }
        order.swapAt(i, j)
        persist()
        return true
    }

    func reset() {
        order = Block.allCases
        persist()
    }

    func save(as name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        views[name] = order.map(\.rawValue)
        persist()
    }

    func apply(_ name: String) {
        guard let saved = views[name], let blocks = Arrangement.blocks(saved) else { return }
        order = blocks
        persist()
    }

    func delete(_ name: String) {
        views[name] = nil
        persist()
    }

    private func persist() {
        guard stored else { return }
        UserDefaults.standard.set(order.map(\.rawValue), forKey: "puls.layout")
        UserDefaults.standard.set(views, forKey: "puls.views")
    }
}
