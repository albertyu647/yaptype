import AppKit
import FluidAudio
import YapCore

/// `yaptype --simulate clip.wav [--one-stage]`: plays a recording through the real dictation code in
/// real time (no microphone, no key events) and prints what would have been typed, and when.
/// `--simulate-field clip.wav`: the same, but writes into the real focused field through YapTypeIM.
/// Refuses to run unless TextEdit is the frontmost app, so a test can't write anywhere else.
/// `--watch-edits` (with --simulate-field): afterwards, watch TextEdit for corrections the way the app
/// does, and print what it would offer once the dictated text leaves the field.
@MainActor
final class SimulateDelegate: NSObject, NSApplicationDelegate {
    let path: String
    let finalCheck: Bool
    var field = false
    var watchEdits = false
    var watcher: EditWatcher?
    let hud = HUD()
    var t0 = Date()

    init(path: String, finalCheck: Bool) {
        self.path = path
        self.finalCheck = finalCheck
    }

    func say(_ s: String) {
        print(String(format: "%6.2f s  ", Date().timeIntervalSince(t0)) + s)
        fflush(stdout)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        HUD.silent = true
        Task { @MainActor in
            do {
                let audio = try AudioConverter().resampleAudioFile(URL(fileURLWithPath: self.path))
                let engine = try await SpeechEngine.load(Settings.model)
                try? await engine.setVocabulary(AppDelegate.boostList(Settings.loadWordList()))
                if self.field {
                    // `--test-app ID`: the test script has checked that app is showing a test page.
                    let allowed = ["com.apple.TextEdit"] + (CommandLine.arguments.firstIndex(of: "--test-app").flatMap {
                        $0 + 1 < CommandLine.arguments.count ? [CommandLine.arguments[$0 + 1]] : nil } ?? [])
                    guard let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier, allowed.contains(front) else {
                        print("refusing: TextEdit (or the --test-app) must be the frontmost app for --simulate-field"); exit(2)
                    }
                } else {
                    Typer.dryRunBuffer = ""
                }
                Typer.log = { [weak self] s in self?.say(s) }
                let d = Dictation(engine: engine, hud: self.hud,
                                  cleanup: TextCleanup(removeFillers: true, wordList: AppDelegate.rewriteList(Settings.loadWordList()), voiceCommands: Settings.voiceCommands, format: Settings.format),
                                  finalCheck: self.finalCheck, allowField: self.field)
                d.trace = { [weak self] s in self?.say(s) }
                d.onFinished = { [weak self, weak d] text, _, info in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.say("done: \(info["release_to_done_ms"] ?? "?") ms after release")
                        if !self.field { print("\nFIELD NOW SHOWS:\n\(Typer.dryRunBuffer ?? "")") }
                        print("\nINFO: \(info.filter { $0.key != "live_text" && $0.key != "final_text" })")
                        if let live = info["live_text"] { print("\nLIVE TEXT WAS:\n\(live)") }
                        if self.watchEdits, info["delivered"] as? Bool == true, let app = d?.target {
                            print("\nDELIVERED:\n\(text)")
                            self.say("watching for edits")
                            let w = EditWatcher(dictated: text, app: app)
                            w.onDone = { found in
                                let filter = CorrectionFilter(isKnownWord: SpellCheck.isKnown, guesses: SpellCheck.guesses, ignored: Settings.ignoredCorrections,
                                                              wordList: Settings.loadWordList())
                                self.say("watch ended: \(found.count) changed spots")
                                for c in found { print("  \(filter.worthOffering(c) ? "OFFER" : "skip ") \(c.heard) → \(c.fixed)") }
                                fflush(stdout)
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { exit(0) }
                            }
                            self.watcher = w
                            w.start()
                            return
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { exit(0) }
                    }
                }
                self.t0 = Date()
                self.say("fn down (\(String(format: "%.1f", Double(audio.count) / 16_000)) s of audio)")
                var i = 0
                let step = 1_600  // 100 ms, like a microphone
                Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { timer in
                    MainActor.assumeIsolated {
                        if i >= audio.count {
                            timer.invalidate()
                            self.say("fn up")
                            d.finish()
                            return
                        }
                        let j = min(audio.count, i + step)
                        d.append(Array(audio[i..<j]))
                        i = j
                    }
                }
            } catch {
                print("simulate failed: \(error)")
                exit(1)
            }
        }
    }
}
