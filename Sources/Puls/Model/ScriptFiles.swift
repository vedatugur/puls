import Foundation
import AppKit
import Observation

/// The performance files on disk and the one open in the editor.
@Observable
final class ScriptFiles {
    var files: [String] = []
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
        for (name, source) in DefaultScripts.all where !FileManager.default.fileExists(atPath: url(name).path) {
            try? source.write(to: url(name), atomically: true, encoding: .utf8)
        }
        refresh()
        if current.isEmpty { open(DefaultScripts.showName) }
    }

    func refresh() {
        let found = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        files = found.filter { $0.pathExtension == "js" }.map { $0.deletingPathExtension().lastPathComponent }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    func open(_ name: String) {
        guard let source = try? String(contentsOf: url(name), encoding: .utf8) else { return }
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
        return true
    }

    func create() {
        var n = 1
        while FileManager.default.fileExists(atPath: url("yeni-\(n)").path) { n += 1 }
        let name = "yeni-\(n)"
        try? "// Yeni performans. ⌘S ile kaydet, ÇALIŞTIR ile başlat.\n\nbpm(124);\n".write(to: url(name), atomically: true, encoding: .utf8)
        refresh()
        open(name)
    }

    /// Puts the built-in version of a bundled script back.
    func restoreDefault() {
        guard let source = DefaultScripts.all.first(where: { $0.name == current })?.source else { return }
        text = source
        save()
    }

    var hasDefault: Bool { DefaultScripts.all.contains { $0.name == current } }

    /// Saves and runs what is in the editor. If this file is already running, the new
    /// version takes over on the next bar line instead of restarting.
    func run() {
        save()
        let engine = ScriptEngine.shared
        engine.run(text, name: current, onTheBar: engine.running && engine.name == current && current != DefaultScripts.showName)
        app.showButton.isOn = engine.running && engine.name == DefaultScripts.showName
    }

    /// Picks up a change made in another editor: reloads the text and, if the file is the
    /// one running, swaps the new version in on the next bar.
    func watch() {
        guard !current.isEmpty, let now = stamp(current), let before = modified, now > before else { return }
        guard !dirty, let source = try? String(contentsOf: url(current), encoding: .utf8) else { modified = now; return }
        text = source
        savedText = source
        modified = now
        let engine = ScriptEngine.shared
        if engine.running, engine.name == current { engine.run(source, name: current, onTheBar: true) }
    }

    func reveal() { NSWorkspace.shared.open(folder) }
}
