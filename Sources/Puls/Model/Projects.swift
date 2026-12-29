import AppKit

/// Projects: the music on the desk under a name. Puls opens with a clean desk; what was made is kept as a
/// project when it is saved, by hand or when Puls asks on closing. The performer's settings (what a device's keys
/// do, the sound card, the music folders, own kits and grooves, the blocks' places) belong to no project and stay.
///
/// A project is a folder: `session.json` and the input loops' sound files. Opening one starts Puls again with it,
/// so a project always arrives on a desk nothing else is left on.
@Observable
final class Projects {
    /// How the last run ended and what the next one opens. Written beside the session.
    struct State: Codable, Equatable {
        /// The open project; none for a desk that has not been saved yet.
        var project: String?
        /// Puls is running. Still so at a start: the last run did not end by itself.
        var running = false
        /// There was something the project (or a clean desk) did not have.
        var changed = false
        /// What to open at the next start, once; empty for a clean desk.
        var next: String?
    }

    enum Start: Equatable { case first, clean, open(String), recover }

    /// The open project's name.
    private(set) var current: String?
    private(set) var names: [String] = []

    @ObservationIgnored private var state = State()
    @ObservationIgnored private var base: Data?
    /// The plug-ins as they were once all of them had loaded, and the ones the session asked for until then.
    @ObservationIgnored private var plugBase: Data?
    @ObservationIgnored private var asked: [SavedPlugin] = []
    /// An input recorded a loop: its sound is in no text to compare.
    @ObservationIgnored var loopRecorded = false
    /// Set while Puls is closing to open again with something else: nothing more is asked.
    @ObservationIgnored private var leaving = false
    @ObservationIgnored private var app: AppModel { AppModel.shared }

    /// Test runs keep the old way, one session, unless they are there to try this.
    let on = !Host.testing || CommandLine.arguments.contains("--projects")

    // MARK: Pure parts, which the self-test tries on its own

    static func start(_ state: State?, hasSession: Bool) -> Start {
        guard let state else { return hasSession ? .first : .clean }
        if let next = state.next { return next.isEmpty ? .clean : .open(next) }
        return state.running && state.changed ? .recover : .clean
    }

    /// The music of a session, without the settings and without what is only being looked at.
    static func music(_ s: Session) -> Data {
        var s = s
        let none = Session()
        s.midi = none.midi; s.keyMap = none.keyMap; s.folders = none.folders; s.buffer = none.buffer
        s.outputUID = nil; s.inputUID = nil; s.inputKind = none.inputKind; s.inputSource = none.inputSource
        s.pages = none.pages; s.keys = none.keys; s.keyboardShown = nil; s.scene = none.scene; s.panes = nil
        s.padMode = none.padMode; s.padNotes = none.padNotes; s.padRate = nil; s.padRepeat = none.padRepeat
        s.keypads = none.keypads; s.plugins = none.plugins
        if var seq = s.seq {
            seq.edit = 0; seq.lane = nil; seq.base = 0; seq.noteLength = 0
            for i in (seq.lanes ?? []).indices { seq.lanes?[i].pattern = nil }
            s.seq = seq
        }
        if let had = s.padSetup {
            var setup = PadsModel.Setup()
            setup.off = had.off; setup.grooveNames = had.grooveNames; setup.kitInstrument = had.kitInstrument; setup.kitSound = had.kitSound
            setup.snaps = had.snaps; setup.notes = had.notes; setup.chords = had.chords
            setup.noteLevels = had.noteLevels; setup.drumLevels = had.drumLevels; setup.tints = had.tints
            s.padSetup = setup
        }
        return encoded(s)
    }

    /// The plug-ins and their settings, to compare. An Audio Unit writes the same settings in another order every time.
    static func settings(of plugins: [SavedPlugin]) -> Data {
        func flat(_ v: Any) -> String {
            switch v {
            case let d as [String: Any]: "{" + d.keys.sorted().map { "\($0)=\(flat(d[$0]!))" }.joined(separator: ";") + "}"
            case let a as [Any]: "[" + a.map(flat).joined(separator: ",") + "]"
            case let b as Data: b.base64EncodedString()
            default: "\(v)"
            }
        }
        return encoded(plugins.map { p in
            var p = p
            if p.format == nil, let state = p.state, let list = try? PropertyListSerialization.propertyList(from: state, options: [], format: nil) { p.state = Data(flat(list).utf8) }
            return p
        })
    }

    /// A project's music on the performer's settings of today.
    static func joined(_ project: Session, settings: Session) -> Session {
        var s = project
        s.midi = settings.midi; s.keyMap = settings.keyMap; s.folders = settings.folders; s.buffer = settings.buffer
        s.outputUID = settings.outputUID; s.inputUID = settings.inputUID
        s.inputKind = settings.inputKind; s.inputSource = settings.inputSource
        if let mine = settings.padSetup {
            var setup = s.padSetup ?? PadsModel.Setup()
            setup.kits = mine.kits; setup.grooves = mine.grooves
            setup.drumForce = mine.drumForce; setup.noteForce = mine.noteForce; setup.drumsShown = mine.drumsShown
            s.padSetup = setup
        }
        return s
    }

    static func safe(_ name: String) -> String {
        let s = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        return String((s.hasPrefix(".") ? String(s.drop { $0 == "." }) : s).prefix(80))
    }

    /// A name no project has yet: "Night", "Night 2", …
    static func free(_ name: String, among names: [String]) -> String {
        let taken = Set(names.map { $0.lowercased() })
        guard taken.contains(name.lowercased()) else { return name }
        return (2...).lazy.map { "\(name) \($0)" }.first { !taken.contains($0.lowercased()) }!
    }

    private static func encoded<T: Encodable>(_ value: T) -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? enc.encode(value)) ?? Data()
    }

    // MARK: Files

    private var folder: URL { app.store.folder("Projects") }
    private var stateFile: URL { app.store.file("state.json") }
    private func home(_ name: String) -> URL { folder.appendingPathComponent(name, isDirectory: true) }

    func refresh() {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        names = files.filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent("session.json").path) }.map(\.lastPathComponent)
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private func read(_ name: String) -> Session? {
        guard let data = try? Data(contentsOf: home(name).appendingPathComponent("session.json")) else { return nil }
        return try? JSONDecoder().decode(Session.self, from: data)
    }

    /// Writes a project whole beside the old one and then takes its place: a full disk leaves the old one as it was.
    private func write(_ s: Session, as name: String) throws {
        let fm = FileManager.default
        let new = folder.appendingPathComponent(".new-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: new) }
        try fm.createDirectory(at: new, withIntermediateDirectories: true)
        try Projects.encoded(s).write(to: new.appendingPathComponent("session.json"))
        InputModel.loopWrites.sync {}
        for loop in s.loops {
            let from = InputModel.loopFile(loop.input, loop.slot)
            if fm.fileExists(atPath: from.path) { try fm.copyItem(at: from, to: new.appendingPathComponent(from.lastPathComponent)) }
        }
        for f in (s.takes ?? []).flatMap({ $0.tape ?? [] }) {
            let from = TakeModel.folder.appendingPathComponent(f.name)
            if fm.fileExists(atPath: from.path) { try fm.copyItem(at: from, to: new.appendingPathComponent(f.name)) }
        }
        if fm.fileExists(atPath: home(name).path) { _ = try fm.replaceItemAt(home(name), withItemAt: new) } else { try fm.moveItem(at: new, to: home(name)) }
    }

    private func writeState() {
        guard on else { return }
        try? Projects.encoded(state).write(to: stateFile, options: .atomic)
    }

    // MARK: Starting

    /// What this start puts on the desk: the session to restore, and whether it is only its settings.
    func begin() -> (session: Session, settingsOnly: Bool)? {
        let last = app.store.loadSession()
        guard on else { return last.map { ($0, false) } }
        refresh()
        state = (try? Data(contentsOf: stateFile)).flatMap { try? JSONDecoder().decode(State.self, from: $0) } ?? State()
        let known = FileManager.default.fileExists(atPath: stateFile.path)
        let project = state.project
        var result: (Session, Bool)? = last.map { ($0, true) }
        var changed = false
        switch Projects.start(known ? state : nil, hasSession: last != nil) {
        case .first:
            // The first start of a version with projects: the desk as it stood until now is not lost, it is the first project.
            if let last {
                let name = Projects.free("My desk until \(Projects.today())", among: names)
                do { try write(last, as: name); Log.write("app   the desk until now is kept as the project \(name)") } catch {
                    // It could not be kept: then it stays on the desk.
                    Log.write("app   the desk until now could not be kept as a project: \(error.localizedDescription)")
                    result = (last, false); changed = true
                }
            }
        case .clean: break
        case .open(let name):
            if let s = read(name) {
                for loop in s.loops {
                    let to = InputModel.loopFile(loop.input, loop.slot)
                    try? FileManager.default.removeItem(at: to)
                    try? FileManager.default.copyItem(at: home(name).appendingPathComponent(to.lastPathComponent), to: to)
                }
                for f in (s.takes ?? []).flatMap({ $0.tape ?? [] }) {
                    let to = TakeModel.folder.appendingPathComponent(f.name)
                    if !FileManager.default.fileExists(atPath: to.path) { try? FileManager.default.copyItem(at: home(name).appendingPathComponent(f.name), to: to) }
                }
                current = name
                result = (Projects.joined(s, settings: last ?? Session()), false)
                if let panes = s.panes { app.layout.use(panes) }
            } else {
                say("The project “\(name)” could not be opened", "Its file is missing or cannot be read. Puls opens with a clean desk.")
            }
        case .recover:
            let alert = NSAlert()
            alert.messageText = "Bring back your last work?"
            alert.informativeText = "Puls did not close properly last time, and there was something you had not saved" + (project.map { " in “\($0)”." } ?? ".")
            alert.addButton(withTitle: "Bring It Back")
            alert.addButton(withTitle: "Clean Desk")
            // The window is up but not yet laid out: it waits unseen for the answer.
            let windows = NSApp.windows
            windows.forEach { $0.alphaValue = 0 }
            defer { windows.forEach { $0.alphaValue = 1 } }
            if alert.runModal() == .alertFirstButtonReturn {
                current = project
                result = last.map { ($0, false) }
                changed = true
            } else if let last {
                // Said no to, but not thrown away: one copy stays until the next time.
                try? Projects.encoded(last).write(to: app.store.file("session-last.json"), options: .atomic)
            }
        }
        // Sound of performances nothing on the desk plays any more; a week is left to come back for it.
        let used = Set((result?.1 == false ? result?.0.takes ?? [] : []).flatMap { ($0.tape ?? []).map(\.name) })
        for file in (try? FileManager.default.contentsOfDirectory(at: TakeModel.folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] where !used.contains(file.lastPathComponent) {
            if let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, date.timeIntervalSinceNow < -7 * 86_400 { try? FileManager.default.removeItem(at: file) }
        }
        state = State(project: current, running: true, changed: changed)
        writeState()
        Log.write("app   opens \(current.map { "the project \($0)" } ?? (result?.1 == false ? "the last desk" : "a clean desk"))")
        return result
    }

    /// The desk stands as it was opened: from here on a difference is something to save.
    func opened(_ plugins: [SavedPlugin]) {
        asked = plugins
        loopRecorded = false
        plugBase = nil
        base = state.changed ? nil : Projects.music(app.sessionNow())
    }

    /// Plug-ins load after the desk is up: they are compared from the moment they are all there.
    func tick() {
        guard on, plugBase == nil, app.frames % 30 == 0, !app.plugins.slots.contains(where: \.loading) else { return }
        plugBase = Projects.settings(of: app.plugins.saved)
    }

    /// Whether there is something on the desk that is saved nowhere.
    func changed(_ s: Session? = nil) -> Bool {
        guard on else { return false }
        guard let base else { return true }
        let s = s ?? app.sessionNow()
        if loopRecorded || Projects.music(s) != base { return true }
        return plugBase.map { $0 != Projects.settings(of: s.plugins) } ?? false
    }

    /// With every write of the session: whether the next start would have something to ask for.
    func noted(_ s: Session) {
        guard on, !leaving else { return }
        let now = changed(s)
        if now != state.changed { state.changed = now; writeState() }
    }

    // MARK: Saving and opening

    /// Saves under a name; answers whether it is on the disk.
    @discardableResult
    func save(as name: String) -> Bool {
        var s = app.sessionNow()
        // Plug-ins still loading are saved as they were asked for.
        if plugBase == nil { s.plugins = asked }
        s.panes = app.layout.kept
        do { try write(s, as: name) } catch {
            say("“\(name)” could not be saved", error.localizedDescription)
            return false
        }
        Log.write("app   saved the project \(name)")
        current = name
        base = Projects.music(s)
        if plugBase != nil { plugBase = Projects.settings(of: s.plugins) }
        loopRecorded = false
        state.project = name; state.changed = false
        writeState()
        refresh()
        return true
    }

    /// The Save command: the open project, or a name for one that has none yet.
    func save() {
        if let current { save(as: current) } else { saveAs() }
    }

    func saveAs() {
        guard let name = TextPrompt.ask(title: "Save this project", info: "The patterns, sounds, mixer and effects are kept under this name. Open it later from PROJECT.",
                                        value: Projects.free(current ?? Projects.suggestion(), among: names)) else { return }
        let clean = Projects.safe(name)
        save(as: Projects.free(clean.isEmpty ? Projects.suggestion() : clean, among: names))
    }

    /// Opens a project, or a clean desk for none: asks about what is not saved, then starts Puls again with it.
    func open(_ name: String?) {
        guard on, mayLeave(title: name == nil ? "Save this project before starting a new one?" : "Save this project before opening “\(name!)”?") else { return }
        leaving = true
        state = State(project: nil, running: false, changed: false, next: name ?? "")
        writeState()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        // Waits for this copy to be gone: two would write over one another's session.
        p.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.1; done; shift; exec /usr/bin/open \"$@\"", "puls",
                       "\(ProcessInfo.processInfo.processIdentifier)", Bundle.main.bundlePath]
            + (CommandLine.arguments.count > 1 ? ["--args"] + CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("--then-open=") } : [])
        do { try p.run() } catch {
            leaving = false
            say("Puls could not start again", "Close it and open it: \(name ?? "a clean desk") comes then.")
            return
        }
        NSApp.terminate(nil)
    }

    /// Whether Puls may go: nothing unsaved, or the performer said what to do with it.
    func mayLeave(title: String = "Save this project before closing?") -> Bool {
        guard on, !leaving else { return true }
        // A show puts things on the desk that are not the performer's: they go first.
        app.engine.stopAll()
        app.endRecording()
        app.takes.stop()
        guard changed() else { return true }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = current.map { "“\($0)” has changes that are not saved." } ?? "Puls opens with a clean desk next time. Saved, you find this again under PROJECT."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        if current == nil {
            field.stringValue = Projects.free(Projects.suggestion(), among: names)
            alert.accessoryView = field
            alert.window.initialFirstResponder = field
        }
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: "Don’t Save").hasDestructiveAction = true
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            if let current { return save(as: current) }
            let clean = Projects.safe(field.stringValue)
            return save(as: Projects.free(clean.isEmpty ? Projects.suggestion() : clean, among: names))
        case .alertThirdButtonReturn:
            Log.write("app   closed without saving")
            return true
        default: return false
        }
    }

    /// Puls ended by itself: the next start has nothing to ask.
    func ended() {
        guard on, !leaving else { return }
        state = State(project: current, running: false, changed: false)
        writeState()
    }

    func showInFinder() { NSWorkspace.shared.open(folder) }

    private func say(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.runModal()
    }

    private static func today() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "d MMM"
        return f.string(from: Date())
    }
    private static func suggestion() -> String { "Project " + today() }
}
