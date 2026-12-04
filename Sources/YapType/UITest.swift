import AppKit
import YapCore

/// `yaptype --ui-test`: shows the status pill in each state for a moment, then quits.
/// No permissions are requested and the fn key is not watched.
@MainActor
final class UITestDelegate: NSObject, NSApplicationDelegate {
    let hud = HUD()
    let card = SuggestionPanel()
    var item: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item?.button?.image = NSImage(systemSymbolName: "waveform.circle.fill", accessibilityDescription: "yaptype")
        let states: [HUD.State] = [
            .listening(preview: ""),
            .listening(preview: "Okay, in that session, does that have something that will keep in mind of the usage limit"),
            .finishing(seconds: 0),
            .finishing(seconds: 4),
            .done("Done · 35.1 s"),
            .problem("You switched apps: text copied to clipboard"),
        ]
        for (i, s) in states.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 1.0) {
                self.hud.show(s)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    self.hud.snapshot(to: URL(fileURLWithPath: "../shots/hud\(i).png"))
                    self.hud.capture(to: URL(fileURLWithPath: "../shots/hud\(i)-screen.png"))
                }
                print("state \(i): \(s)")
                fflush(stdout)
            }
        }
        let t = Double(states.count)
        DispatchQueue.main.asyncAfter(deadline: .now() + t) {
            self.card.offer([Correction(heard: "Dorvro", fixed: "Darvaro", words: 0..<1, startsSentence: false),
                             Correction(heard: "auto catchy", fixed: "autokachi", words: 3..<5, startsSentence: false)])
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                self.card.snapshot(to: URL(fileURLWithPath: "../shots/card.png"))
                self.card.capture(to: URL(fileURLWithPath: "../shots/card-screen.png"))
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + t + 1.5) { exit(0) }
    }
}
