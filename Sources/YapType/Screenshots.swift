import AppKit
import SwiftUI
import YapCore

/// `yaptype --screenshots DIR`: opens each window in a typical state and saves a PNG of it (for the
/// README). Shows made-up state, asks macOS for nothing, changes no settings.
@MainActor
final class ScreenshotDelegate: NSObject, NSApplicationDelegate {
    let dir: URL
    init(dir: URL) { self.dir = dir }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .aqua)
        NSApp.setActivationPolicy(.regular)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let s = AppState.shared
        s.frozen = true
        s.mic = .authorized
        s.accessibility = true
        s.keyListening = true
        s.globeAction = 0
        s.talkKeySeenAt = Date()
        s.model = .ready
        s.moveSkipped = true
        s.wordList = StarterDictionary.entries + [
            WordListEntry(output: "Kubernetes", spokenForms: ["cooper netties"]),
            WordListEntry(output: "Siobhan", spokenForms: ["Shivon", "Chevonne"]),
        ]
        s.usage = (5_300_000, 56)

        var shots: [(String, () -> Void)] = []
        func setup(_ name: String, _ step: SetupStep, _ tweak: @escaping () -> Void = {}) {
            shots.append((name, {
                tweak()
                s.setupStep = step
                Windows.show("setup", title: "Set up yaptype") { SetupView(state: s) { _ in } }
            }))
        }
        func settings(_ name: String, _ tab: SettingsTab) {
            shots.append((name, { Windows.show("settings", title: "yaptype Settings") { SettingsView(state: s, tab: tab) {} } }))
        }
        setup("setup-welcome", .welcome)
        setup("setup-accessibility", .accessibility) { s.accessibility = false }
        setup("setup-model", .model) { s.accessibility = true; s.model = .downloading(0.42) }
        setup("setup-try", .tryIt) { s.model = .ready; s.liveText = true; s.tryText = "Hello, this is my first try!" }
        settings("settings-general", .general)
        settings("settings-dictionary", .dictionary)
        settings("settings-recordings", .recordings)

        func run(_ i: Int) {
            guard i < shots.count else { NSApp.terminate(nil); return }
            shots[i].1()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                let id = shots[i].0.hasPrefix("setup") ? "setup" : "settings"
                if let w = Windows.window(id) {
                    w.capture(to: self.dir.appendingPathComponent(shots[i].0 + ".png"))
                    print("saved \(shots[i].0).png")
                }
                Windows.close(id)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { run(i + 1) }
            }
        }
        run(0)
    }
}
