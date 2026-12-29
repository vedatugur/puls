import Foundation

/// What happened, in a text file beside the session: what a device sent, what Puls did with it, and when the sequencer
/// and a recording started and ended. It stays on this Mac. A test run writes to its own folder.
enum Log {
    static let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent(Host.testing ? "Puls-Deneme" : "Puls", isDirectory: true).appendingPathComponent("log.txt")

    private static let queue = DispatchQueue(label: "puls.log", qos: .utility)
    /// Past this many bytes the file becomes log-old.txt, in place of the one before, and a new one begins.
    private static let limit: UInt64 = 1_000_000
    private static var handle: FileHandle?
    private static let time: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()

    /// Not for the runs that only measure or render something from the command line: the log is the performer's.
    private static let on = Host.testing || !CommandLine.arguments.contains { $0.hasPrefix("--") }

    /// From any thread but the audio thread.
    static func write(_ text: String) {
        guard on else { return }
        let now = Date()
        queue.async {
            if handle == nil { open() }
            guard let handle else { return }
            try? handle.write(contentsOf: Data("\(time.string(from: now))  \(text)\n".utf8))
            if let size = try? handle.offset(), size > limit {
                try? handle.close()
                self.handle = nil
                let old = file.deletingLastPathComponent().appendingPathComponent("log-old.txt")
                try? FileManager.default.removeItem(at: old)
                try? FileManager.default.moveItem(at: file, to: old)
            }
        }
    }

    /// Waits until everything so far is in the file.
    static func flush() { queue.sync {} }

    private static func open() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: file.path) { FileManager.default.createFile(atPath: file.path, contents: nil) }
        handle = try? FileHandle(forWritingTo: file)
        _ = try? handle?.seekToEnd()
    }
}
