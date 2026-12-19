import Foundation
import AppKit
import Observation
import UniformTypeIdentifiers

/// What a file says it is, beyond a layer: a whole piece the SHOW chip can start, or a guided
/// tour the TUTORIAL chip can start. A file says so with `// @show` or `// @tutorial` on a line
/// of its own among its first lines; the two files named `show` and `tutorial` are one by name.
enum ScriptKind: String {
    case show, tutorial

    static func of(name: String, source: String) -> ScriptKind? {
        var seen = 0
        for line in source.split(separator: "\n", omittingEmptySubsequences: false) {
            seen += 1
            if seen > 12 { break }
            let words = line.trimmingCharacters(in: .whitespaces)
            guard words.hasPrefix("//") else { continue }
            let tag = words.dropFirst(2).trimmingCharacters(in: .whitespaces).lowercased()
            if tag == "@show" { return .show }
            if tag == "@tutorial" { return .tutorial }
        }
        switch (name as NSString).lastPathComponent {
        case DefaultScripts.showName: return .show
        case DefaultScripts.tutorialName: return .tutorial
        default: return nil
        }
    }
}

/// The performance files on disk and the one open in the editor. Files can sit in
/// folders; a file's name is its path inside the Performanslar folder without ".js".
@Observable
final class ScriptFiles {
    var files: [String] = []
    /// Which of the files are shows and which are tutorials.
    private(set) var kinds: [String: ScriptKind] = [:]
    var current = ""
    var text = ""
    private(set) var savedText = ""

    @ObservationIgnored private var modified: Date?
    @ObservationIgnored private var app: AppModel { AppModel.shared }

    var folder: URL { app.store.folder("Performanslar") }
    var dirty: Bool { text != savedText }

    private func url(_ name: String) -> URL { folder.appendingPathComponent(name + ".js") }

    /// Copies the built-in scripts into the folder the first time, then opens the show.
    func prepare() {
        // A built-in file is written when it is missing, and replaced by a newer built-in version as
        // long as the copy on disk is still the one the app wrote. One the performer changed is theirs:
        // it is left alone, except that the first time this check runs the old copy is set aside
        // under `yedek/` instead, because nothing recorded yet whether it had been changed.
        let recordURL = folder.appendingPathComponent(".hazir.json")
        var written = (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: recordURL))) ?? [:]
        let firstCheck = !FileManager.default.fileExists(atPath: recordURL.path)
        // The built-in files were renamed when the app turned to English. An old copy the performer
        // never changed is taken away (the new name replaces it); one they changed stays, as theirs.
        for (old, _) in DefaultScripts.renamed {
            let file = url(old)
            if let onDisk = try? String(contentsOf: file, encoding: .utf8), written[old] == onDisk {
                try? FileManager.default.removeItem(at: file)
                if current == old { current = "" }
            }
            written[old] = nil
        }
        for (name, source) in DefaultScripts.all {
            let file = url(name)
            let onDisk = try? String(contentsOf: file, encoding: .utf8)
            if onDisk == source { written[name] = source; continue }
            if let onDisk {
                let untouched = written[name] == onDisk
                guard untouched || firstCheck else { continue }
                if !untouched {
                    let backup = folder.appendingPathComponent("yedek/\(name)-eski.js")
                    try? FileManager.default.createDirectory(at: backup.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try? onDisk.write(to: backup, atomically: true, encoding: .utf8)
                }
            }
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? source.write(to: file, atomically: true, encoding: .utf8)
            written[name] = source
        }
        if let data = try? JSONEncoder().encode(written) { try? data.write(to: recordURL, options: .atomic) }
        refresh()
        if current.isEmpty { open(DefaultScripts.showName) }
    }

    func refresh() {
        var found: [String] = []
        let base = folder.standardizedFileURL.path
        if let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for case let file as URL in walker where file.pathExtension == "js" {
                let path = file.standardizedFileURL.path
                guard path.hasPrefix(base) else { continue }
                found.append(String(path.dropFirst(base.count + 1).dropLast(3)))
            }
        }
        files = found.sorted { a, b in
            // Files at the top level first, then folder by folder.
            let da = a.contains("/"), db = b.contains("/")
            return da == db ? a.localizedStandardCompare(b) == .orderedAscending : !da
        }
        var marked: [String: ScriptKind] = [:]
        for name in files {
            guard let source = name == current ? text : try? String(contentsOf: url(name), encoding: .utf8) else { continue }
            marked[name] = ScriptKind.of(name: name, source: source)
        }
        kinds = marked
    }

    /// What a file is: a show, a tutorial, or (nil) a layer like any other.
    func kind(of name: String) -> ScriptKind? {
        if let k = kinds[name] { return k }
        // Before the folder has been read (a render from the command line), the built-in files still know.
        guard !files.contains(name), let source = DefaultScripts.all.first(where: { $0.name == name })?.source else { return nil }
        return ScriptKind.of(name: name, source: source)
    }

    /// The files of a kind, the built-in one first.
    func list(_ kind: ScriptKind) -> [String] {
        let first = kind == .show ? DefaultScripts.showName : DefaultScripts.tutorialName
        let found = files.filter { kinds[$0] == kind }
        return found.filter { $0 == first } + found.filter { $0 != first }
    }

    /// The folders that hold files, in order, with "" for the top level.
    var groups: [(folder: String, files: [String])] {
        var order: [String] = []
        var map: [String: [String]] = [:]
        for f in files {
            let dir = (f as NSString).deletingLastPathComponent
            if map[dir] == nil { order.append(dir) }
            map[dir, default: []].append(f)
        }
        return order.map { ($0, map[$0] ?? []) }
    }

    func source(of name: String) -> String? {
        if name == current { return text }
        return try? String(contentsOf: url(name), encoding: .utf8)
    }

    func open(_ name: String) {
        guard let source = try? String(contentsOf: url(name), encoding: .utf8) else { return }
        if dirty { save() }
        current = name
        text = source
        savedText = source
        modified = stamp(name)
    }

    private func stamp(_ name: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url(name).path))?[.modificationDate] as? Date
    }

    @discardableResult
    func save() -> Bool {
        guard !current.isEmpty else { return false }
        do { try text.write(to: url(current), atomically: true, encoding: .utf8) } catch { return false }
        savedText = text
        modified = stamp(current)
        let kind = ScriptKind.of(name: current, source: text)
        if kinds[current] != kind { kinds[current] = kind }
        return true
    }

    /// Writes a new file and opens it. Used for new files, imports and what Claude writes.
    @discardableResult
    func write(_ source: String, as wanted: String) -> String {
        var name = wanted
        var n = 2
        while FileManager.default.fileExists(atPath: url(name).path) { name = "\(wanted)-\(n)"; n += 1 }
        try? FileManager.default.createDirectory(at: url(name).deletingLastPathComponent(), withIntermediateDirectories: true)
        try? source.write(to: url(name), atomically: true, encoding: .utf8)
        refresh()
        open(name)
        return name
    }

    func create(in dir: String = "") {
        write("// A new layer. Save with ⌘S, start with ▶: it comes in on the next bar.\n\n", as: dir.isEmpty ? "new" : dir + "/new")
    }

    func createFolder() {
        var n = 1
        while FileManager.default.fileExists(atPath: folder.appendingPathComponent("folder-\(n)").path) { n += 1 }
        create(in: "folder-\(n)")
    }

    func delete(_ name: String) {
        app.engine.stop(name)
        // To the Trash for the performer; for good in a test run, which must leave nothing in the performer's Trash.
        if Host.testing { try? FileManager.default.removeItem(at: url(name)) }
        else { try? FileManager.default.trashItem(at: url(name), resultingItemURL: nil) }
        refresh()
        if current == name {
            current = ""; text = ""; savedText = ""
            if let first = files.first { open(first) }
        }
    }

    /// Puts the built-in version of a bundled script back.
    func restoreDefault() {
        guard let source = DefaultScripts.all.first(where: { $0.name == current })?.source else { return }
        text = source
        save()
    }

    var hasDefault: Bool { DefaultScripts.all.contains { $0.name == current } }

    /// Saves and runs what is in the editor as a layer.
    func run() {
        guard !current.isEmpty else { return }
        save()
        app.engine.run(text, name: current, onTheBar: kind(of: current) == nil)
    }

    /// Runs a file from the list without opening it.
    func toggle(_ name: String) {
        if app.engine.isRunning(name) || app.engine.isQueued(name) { app.engine.stop(name); return }
        guard let source = source(of: name) else { return }
        app.engine.run(source, name: name, onTheBar: kind(of: name) == nil)
    }

    /// Picks up a change made in another editor: reloads the text and, if the file is
    /// running, swaps the new version in on the next bar.
    func watch() {
        guard !current.isEmpty, let now = stamp(current), let before = modified, now > before else { return }
        guard !dirty, let source = try? String(contentsOf: url(current), encoding: .utf8) else { modified = now; return }
        text = source
        savedText = source
        modified = now
        if app.engine.isRunning(current) { app.engine.run(source, name: current) }
    }

    func reveal() { NSWorkspace.shared.open(folder) }

    // MARK: Import and export

    /// Brings in performance files (.js) and snapshots (.json) chosen in a file dialog.
    func importFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [UTType(filenameExtension: "js") ?? .plainText, .json]
        panel.prompt = "Import"
        panel.message = "Choose performance files (.js) or snapshots (.json)"
        guard panel.runModal() == .OK else { return }
        var last: String?
        for file in panel.urls {
            if file.pathExtension.lowercased() == "json" {
                let target = app.snapshots.folder.appendingPathComponent(file.lastPathComponent)
                try? FileManager.default.removeItem(at: target)
                try? FileManager.default.copyItem(at: file, to: target)
            } else if let source = try? String(contentsOf: file, encoding: .utf8) {
                last = write(source, as: file.deletingPathExtension().lastPathComponent)
            }
        }
        app.snapshots.refresh()
        refresh()
        if let last { open(last) }
    }

    /// Saves a copy of the open file wherever the user chooses.
    func exportCurrent() {
        guard !current.isEmpty else { return }
        save()
        let panel = NSSavePanel()
        panel.nameFieldStringValue = (current as NSString).lastPathComponent + ".js"
        panel.prompt = "Export"
        guard panel.runModal() == .OK, let target = panel.url else { return }
        try? text.write(to: target, atomically: true, encoding: .utf8)
    }
}
