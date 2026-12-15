import SwiftUI
import AppKit

@main
struct PulsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    init() {
        let args = CommandLine.arguments
        if args.contains("--selftest") { exit(SelfTest.run()) }
        if let i = args.firstIndex(of: "--write-demo"), i + 1 < args.count {
            exit(SelfTest.writeDemo(to: URL(fileURLWithPath: args[i + 1])))
        }
        if let i = args.firstIndex(of: "--analyze"), i + 1 < args.count {
            exit(SelfTest.analyze(Array(args[(i + 1)...])))
        }
        if let i = args.firstIndex(of: "--ask"), i + 1 < args.count {
            // Asks Claude for a file from the command line, to try the magic button without the window.
            let app = AppModel.shared
            app.scripts.prepare()
            app.assistant.prompt = args[i + 1]
            app.assistant.ask()
            while app.assistant.busy { RunLoop.main.run(until: Date().addingTimeInterval(0.2)) }
            print(app.assistant.status)
            if !app.assistant.failed { print("----\n" + app.scripts.text) }
            exit(app.assistant.failed ? 1 : 0)
        }
        if let i = args.firstIndex(of: "--preview"), i + 3 < args.count {
            exit(Preview.render(statePath: args[i + 1], outPath: args[i + 2], sampleRate: Double(args[i + 3]) ?? 48000))
        }
        if let i = args.firstIndex(of: "--render-show"), i + 1 < args.count {
            exit(SelfTest.renderShow(to: URL(fileURLWithPath: args[i + 1])))
        }
        if let i = args.firstIndex(of: "--shots"), i + 1 < args.count {
            let dir = URL(fileURLWithPath: args[i + 1])
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            for line in StageRenderer.shared.renderStills(to: dir) { print(line) }
            exit(0)
        }
    }

    var body: some Scene {
        Window("Puls", id: "main") {
            RootView()
                .environment(AppModel.shared)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1512, height: 945)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = CommandLine.arguments
        NSApp.setActivationPolicy(.regular)
        // The control test works on its own window from the back: it must not take the screen.
        if args.contains("--uitest") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { UITest.run() }
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        AppModel.shared.io.muted = args.contains("--mute")
        AppModel.shared.start()
        if args.contains("--demo") { runDemo() }
        if let i = args.firstIndex(of: "--run"), i + 1 < args.count {
            let name = args[i + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                let app = AppModel.shared
                app.scripts.open(name)
                app.scripts.run()
                app.tab = .code
            }
        }
        if args.contains("--show") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { AppModel.shared.toggleShow() }
        }
    }

    /// Loads the built-in loops and starts a small performance, to see the app alive at a glance.
    private func runDemo() {
        let app = AppModel.shared
        app.decks.forEach { $0.loadDemo() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            app.decks[0].play.press()
            app.decks[1].syncButton.press()
            app.decks[1].play.press()
            app.strips[0].setFX(0, true)
            app.fx[0].slots[1].on.press()
            app.synth.apply(preset: 3)
            app.synth.arp.press()
            app.synth.latch.press()
            for (i, n) in [57, 60, 64].enumerated() { app.synth.noteDown(key: 900 + i, note: n) }
            for i in 0..<3 { app.synth.noteUp(key: 900 + i) }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppModel.shared.saveNow()
        AppModel.shared.io.stop()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
