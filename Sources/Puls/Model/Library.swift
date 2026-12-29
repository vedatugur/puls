import Foundation
import AVFoundation
import AppKit
import Observation

struct LibTrack: Identifiable, Hashable {
    let id: String
    let url: URL
    var title: String
    var artist: String
    var duration: Double = 0
    var bpm: Double = 0
    var key: String = ""
}

/// Keys the way DJs write them: a number round the wheel (1-12) and A for minor, B for major.
/// Neighbours on the wheel mix well, which is why the library colours them by their place on it.
enum Camelot {
    private static let minor = ["A♭m", "E♭m", "B♭m", "Fm", "Cm", "Gm", "Dm", "Am", "Em", "Bm", "F♯m", "D♭m"]
    private static let major = ["B", "F♯", "D♭", "A♭", "E♭", "B♭", "F", "C", "G", "D", "A", "E"]

    static func parse(_ key: String) -> (number: Int, minor: Bool)? {
        guard let letter = key.last, letter == "A" || letter == "B", let n = Int(key.dropLast()), n >= 1, n <= 12 else { return nil }
        return (n, letter == "A")
    }

    /// The key by its note name: "8A" is A minor.
    static func name(_ key: String) -> String {
        guard let k = parse(key) else { return "" }
        return (k.minor ? minor : major)[k.number - 1]
    }

    /// Where the key sits on the wheel, as a hue from 0 to 1.
    static func hue(_ key: String) -> Double? {
        guard let k = parse(key) else { return nil }
        return (Double(k.number - 1) / 12 + 0.5).truncatingRemainder(dividingBy: 1)
    }

    /// Whether two keys mix without clashing: the same key, a step either way round the wheel,
    /// or the relative major or minor.
    static func compatible(_ a: String, _ b: String) -> Bool {
        guard let x = parse(a), let y = parse(b) else { return false }
        if x.number == y.number { return true }
        let step = abs(x.number - y.number)
        return x.minor == y.minor && (step == 1 || step == 11)
    }

    /// For sorting: round the wheel, minor before major.
    static func order(_ key: String) -> Int { parse(key).map { $0.number * 2 + ($0.minor ? 0 : 1) } ?? 99 }
}

/// The music folders the user pointed the app at, and the tracks found in them.
@Observable
final class Library {
    enum SortKey: String { case title, artist, bpm, key, duration }

    var folders: [URL] = []
    var tracks: [LibTrack] = []
    var query = ""
    var scanning = false
    var sortKey: SortKey = .artist
    var ascending = true

    @ObservationIgnored private var scanToken = 0

    /// "Artist - Title.mp3" → ("Artist", "Title"); otherwise the file name is the title.
    static func names(for url: URL) -> (artist: String, title: String) {
        let base = url.deletingPathExtension().lastPathComponent
        if let r = base.range(of: " - ") {
            return (String(base[..<r.lowerBound]).trimmingCharacters(in: .whitespaces),
                    String(base[r.upperBound...]).trimmingCharacters(in: .whitespaces))
        }
        return ("", base)
    }

    var filtered: [LibTrack] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let list = q.isEmpty ? tracks : tracks.filter {
            $0.title.lowercased().contains(q) || $0.artist.lowercased().contains(q) || $0.key.lowercased() == q
        }
        let asc = ascending
        return list.sorted { a, b in
            let less: Bool
            switch sortKey {
            case .title: less = a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
            case .artist:
                let c = a.artist.localizedCaseInsensitiveCompare(b.artist)
                less = c == .orderedSame ? a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending : c == .orderedAscending
            case .bpm: less = a.bpm < b.bpm
            case .key: less = Camelot.order(a.key) < Camelot.order(b.key)
            case .duration: less = a.duration < b.duration
            }
            return asc ? less : !less
        }
    }

    func sort(by key: SortKey) {
        if sortKey == key { ascending.toggle() } else { sortKey = key; ascending = true }
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        panel.message = "Choose your music folder"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls where !folders.contains(url) { folders.append(url) }
        rescan()
        AppModel.shared.saveSoon()
    }

    func remove(_ folder: URL) {
        folders.removeAll { $0 == folder }
        rescan()
        AppModel.shared.saveSoon()
    }

    func rescan() {
        scanToken += 1
        let token = scanToken
        let roots = folders
        let known = AppModel.shared.store.tracks
        scanning = true
        DispatchQueue.global(qos: .utility).async {
            var found: [LibTrack] = []
            var seen = Set<String>()
            for root in roots {
                guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey],
                                                                  options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
                for case let url as URL in walker where TrackLoader.extensions.contains(url.pathExtension.lowercased()) {
                    guard seen.insert(url.path).inserted else { continue }
                    let (artist, title) = Library.names(for: url)
                    var t = LibTrack(id: url.path, url: url, title: title, artist: artist)
                    if let meta = known[url.path] { t.bpm = meta.bpm; t.key = meta.key }
                    found.append(t)
                }
            }
            DispatchQueue.main.async {
                guard token == self.scanToken else { return }
                self.tracks = found
                self.scanning = false
                Task { await self.readTags(token: token) }
            }
        }
    }

    /// Fills in tags and durations in the background, a batch at a time.
    private func readTags(token: Int) async {
        let list = tracks
        var batch: [(String, String?, String?, Double)] = []
        for t in list {
            if token != scanToken { return }
            let asset = AVURLAsset(url: t.url)
            var title: String?, artist: String?
            var seconds = 0.0
            if let d = try? await asset.load(.duration) { seconds = d.seconds.isFinite ? d.seconds : 0 }
            if let items = try? await asset.load(.commonMetadata) {
                for item in items {
                    guard let key = item.commonKey, let value = try? await item.load(.stringValue) else { continue }
                    if key == .commonKeyTitle { title = value } else if key == .commonKeyArtist { artist = value }
                }
            }
            batch.append((t.id, title, artist, seconds))
            if batch.count >= 40 {
                let chunk = batch
                batch.removeAll()
                await MainActor.run { self.apply(chunk, token: token) }
            }
        }
        let chunk = batch
        await MainActor.run { self.apply(chunk, token: token) }
        analyzeMissing(token: token)
    }

    /// How many tracks still wait for their tempo and key; shown beside the count.
    private(set) var analysing = 0

    /// Works out tempo and key for the tracks that have none yet, one at a time and quietly:
    /// in the background, and never while a deck is playing. What it finds is kept, so each
    /// track is only ever analysed once and loads faster on a deck afterwards.
    private func analyzeMissing(token: Int) {
        let waiting = tracks.filter { $0.bpm <= 0 }.map(\.url)
        analysing = waiting.count
        guard !waiting.isEmpty else { return }
        DispatchQueue.global(qos: .utility).async {
            for url in waiting {
                while DispatchQueue.main.sync(execute: { AppModel.shared.decks.contains { $0.playing } }) { Thread.sleep(forTimeInterval: 2) }
                if DispatchQueue.main.sync(execute: { token != self.scanToken }) { return }
                var found: (bpm: Double, grid: Double, key: String)?
                if let track = try? TrackLoader.load(url: url, sampleRate: 44_100) {
                    let a = TrackLoader.analyze(track)
                    if a.bpm > 0 { found = (a.bpm, a.gridOffset, a.key) }
                }
                DispatchQueue.main.async {
                    guard token == self.scanToken else { return }
                    self.analysing = max(0, self.analysing - 1)
                    guard let found else { return }
                    self.noteAnalysis(path: url.path, bpm: found.bpm, key: found.key)
                    let store = AppModel.shared.store
                    if store.tracks[url.path] == nil {
                        store.tracks[url.path] = TrackMeta(bpm: found.bpm, grid: found.grid, cues: [Double?](repeating: nil, count: 8), cue: 0, edited: false, key: found.key)
                        store.tracksDirty = true
                        // What was found is written with the next save, so it is never worked out twice.
                        AppModel.shared.saveSoon()
                    }
                }
            }
        }
    }

    private func apply(_ chunk: [(String, String?, String?, Double)], token: Int) {
        guard token == scanToken else { return }
        var index: [String: Int] = [:]
        for (i, t) in tracks.enumerated() { index[t.id] = i }
        for (id, title, artist, seconds) in chunk {
            guard let i = index[id] else { continue }
            if let title, !title.isEmpty { tracks[i].title = title }
            if let artist, !artist.isEmpty { tracks[i].artist = artist }
            tracks[i].duration = seconds
        }
    }

    func noteAnalysis(path: String, bpm: Double, key: String) {
        guard let i = tracks.firstIndex(where: { $0.id == path }) else { return }
        tracks[i].bpm = bpm
        tracks[i].key = key
    }
}

struct TrackMeta: Codable {
    var bpm: Double
    var grid: Double
    var cues: [Double?]
    var cue: Double
    var edited: Bool
    var key: String
}

/// Everything remembered between runs.
/// An out that was added to the mixer, as the session remembers it.
struct SavedOut: Codable { var index: Int; var name: String }

/// An instrument as the session remembers it. Its knobs are with all the others, by id.
struct SavedInstrument: Codable {
    var index: Int
    var name: String
    var out: Int
    var waves: [Int]
    var preset: Int
    var arp: [Int]
    var octave: Int
    /// The drum kit it is, for an instrument that is one.
    var kit: KitModel.Saved?
    /// The performer's own preset on it.
    var own: String?
}

/// An input that was added, as the session remembers it. Its knobs are with all the others, by id.
struct SavedInput: Codable { var index: Int; var name: String; var kind: Int; var source: Int; var out: Int }
/// A loop an input recorded: which input, which pattern, how many bars, and whether it plays.
/// The sound itself is a file beside the session (Donguler/input<n>-<pattern>.wav).
struct SavedLoop: Codable { var input: Int; var slot: Int; var bars: Int; var on: Bool }

struct Session: Codable {
    var params: [String: Float] = [:]
    var midi: [MIDIBinding] = []
    var folders: [String] = []
    var buffer = 128
    var outputUID: String?
    var inputUID: String?
    var fxTypes: [[Int]] = []
    var fxAssign: [[Bool]] = []
    var inputKind = 0
    var inputSource = 0
    var scene = 0
    var mods: [[ModSlot]] = []
    var waves: [Int] = [0, 0]
    var preset = 0
    var keylock: [Bool] = [true, true]
    var quantize: [Bool] = [true, true]
    var xfSides: [Int] = [-1, 1, 0, 0, 0]
    var padSamples: [String] = []
    var padVariants: [Int] = []
    var plugins: [SavedPlugin] = []
    var padGrid: [Int] = []
    var seq: SeqState?
    var padMode = 0
    var padRepeat = 1
    /// The repeat speed counted from one strike to the bar; `padRepeat` is the older count, from four.
    var padRate: Int?
    var padNotes: [Int] = []
    var padSetup: PadsModel.Setup?
    var outs: [SavedOut] = []
    var instruments: [SavedInstrument] = []
    var routes: [Int] = [0, 1, 3, 4]
    var keys = 0
    var inputs: [SavedInput] = []
    var loops: [SavedLoop] = []
    var keyMap: [MIDIManager.KeyBinding] = []
    var pages: [Int] = []
    /// Whether the synth panel shows its piano keyboard (nil in older sessions: shown).
    var keyboardShown: Bool?
    var keypads: [[Int]] = []
    /// The tempo of the desk's own clock, and in a project the blocks' places (it may have panels of its own instruments).
    var bpm: Double?
    var panes: Data?
    /// The performances recorded as moves.
    var takes: [SavedTake]?

    init() {}

    /// Reads whatever an older or newer version saved; anything missing keeps its default.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        outs = get(.outs, outs)
        instruments = get(.instruments, instruments)
        routes = get(.routes, routes)
        keys = get(.keys, keys)
        inputs = get(.inputs, inputs)
        loops = get(.loops, loops)
        keyMap = get(.keyMap, keyMap)
        pages = get(.pages, pages)
        keyboardShown = try? c.decodeIfPresent(Bool.self, forKey: .keyboardShown)
        keypads = get(.keypads, keypads)
        bpm = try? c.decodeIfPresent(Double.self, forKey: .bpm)
        panes = try? c.decodeIfPresent(Data.self, forKey: .panes)
        takes = try? c.decodeIfPresent([SavedTake].self, forKey: .takes)
        params = get(.params, params)
        midi = get(.midi, midi)
        folders = get(.folders, folders)
        buffer = get(.buffer, buffer)
        outputUID = try? c.decodeIfPresent(String.self, forKey: .outputUID)
        inputUID = try? c.decodeIfPresent(String.self, forKey: .inputUID)
        fxTypes = get(.fxTypes, fxTypes)
        fxAssign = get(.fxAssign, fxAssign)
        inputKind = get(.inputKind, inputKind)
        inputSource = get(.inputSource, inputSource)
        scene = get(.scene, scene)
        mods = get(.mods, mods)
        waves = get(.waves, waves)
        preset = get(.preset, preset)
        keylock = get(.keylock, keylock)
        quantize = get(.quantize, quantize)
        xfSides = get(.xfSides, xfSides)
        padSamples = get(.padSamples, padSamples)
        padVariants = get(.padVariants, padVariants)
        plugins = get(.plugins, plugins)
        padGrid = get(.padGrid, padGrid)
        seq = try? c.decodeIfPresent(SeqState.self, forKey: .seq)
        padMode = get(.padMode, padMode)
        padRepeat = get(.padRepeat, padRepeat)
        padRate = try? c.decodeIfPresent(Int.self, forKey: .padRate)
        padNotes = get(.padNotes, padNotes)
        padSetup = try? c.decodeIfPresent(PadsModel.Setup.self, forKey: .padSetup)
    }
}

/// Whether the app is running as a test: its own self-test or screen test, a sandbox copy, or inside
/// `swift test`. Every one of these keeps its data in a folder of its own and never touches the performer's.
enum Host {
    static let underXCTest = NSClassFromString("XCTestCase") != nil || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    static let testing: Bool = {
        let args = CommandLine.arguments
        return underXCTest || args.contains("--sandbox") || args.contains("--uitest") || args.contains("--selftest") || args.contains("--smoke")
    }()
}

final class Store {
    var tracks: [String: TrackMeta] = [:]
    var tracksDirty = false
    private let dir: URL

    init() {
        // Test runs and screenshots keep their own data: they must never write over the performer's
        // session, patterns or files. `--uitest` and `--sandbox` use a folder beside the real one.
        let args = CommandLine.arguments
        let name = Host.testing ? "Puls-Deneme" : "Puls"
        _ = args
        dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: dir.appendingPathComponent("tracks.json")),
           let decoded = try? JSONDecoder().decode([String: TrackMeta].self, from: data) {
            tracks = decoded
        }
    }

    var scenesFolder: URL { dir.appendingPathComponent("Scenes", isDirectory: true) }

    func file(_ name: String) -> URL { dir.appendingPathComponent(name) }

    /// A named folder inside the app's own data folder, created if it is not there yet.
    func folder(_ name: String) -> URL {
        let url = dir.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// The tests start from an untouched desk every time and leave nothing behind: what one run
    /// added (an out, an instrument) must not be there for the next.
    private let blank = Host.underXCTest || CommandLine.arguments.contains("--uitest") || CommandLine.arguments.contains("--selftest")

    func loadSession() -> Session? {
        if blank { return nil }
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("session.json")) else { return nil }
        return try? JSONDecoder().decode(Session.self, from: data)
    }

    func save(_ session: Session) {
        if blank { return }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(session) { try? data.write(to: dir.appendingPathComponent("session.json"), options: .atomic) }
        if tracksDirty, let data = try? JSONEncoder().encode(tracks) {
            try? data.write(to: dir.appendingPathComponent("tracks.json"), options: .atomic)
            tracksDirty = false
        }
    }
}
