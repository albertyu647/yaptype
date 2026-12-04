import AVFoundation
import AppKit
import YapCore

// `yaptype --install-im path/to/YapTypeIM.app`: the same install the menu item does, for testing.
if let i = CommandLine.arguments.firstIndex(of: "--install-im"), i + 1 < CommandLine.arguments.count {
    do {
        try FieldWriter.install(from: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
        print("installed; enabled=\(FieldWriter.isEnabled) selected=\(FieldWriter.isSelected)")
        exit(0)
    } catch {
        print("install failed: \(error.localizedDescription)"); exit(1)
    }
}

// `open -n -a yaptype.app --args --permissions` (so macOS checks yaptype itself): print what's granted, ask nothing.
if CommandLine.arguments.contains("--permissions") {
    let mic = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    print("microphone=\(mic) accessibility=\(AXIsProcessTrusted()) inputMonitoring=\(CGPreflightListenEventAccess())")
    exit(0)
}

// `open -n -a yaptype.app --args --placement-test`: after 2 s, print where the focused text box and caret
// of the app in front are, and where the status pill would go (asks for nothing, shows nothing).
if CommandLine.arguments.contains("--placement-test") {
    Thread.sleep(forTimeInterval: 2)
    MainActor.assumeIsolated {
        let front = NSWorkspace.shared.frontmostApplication
        let loc = FieldLocator()
        loc.begin(app: front)
        let ctx = loc.context()
        print("app: \(front?.localizedName ?? "?")")
        print("field: \(FieldLocator.fieldFrame(pid: front?.processIdentifier ?? 0).map { NSStringFromRect($0) } ?? "none")")
        print("caret (input method): \(FieldWriter.caret().map { NSStringFromRect($0.rect) } ?? "none")")
        print("caret (accessibility): \(FieldLocator.caretFrame(pid: front?.processIdentifier ?? 0).map { NSStringFromRect($0) } ?? "none")")
        print("screen: \(ctx.screen.map { NSStringFromRect($0.visibleFrame) } ?? "none")")
        if let s = ctx.screen {
            let (a, f) = PanelPlacement.choose(size: CGSize(width: 300, height: 40), in: s.visibleFrame, avoid: ctx.avoid)
            let clear = !ctx.avoid.contains { $0.insetBy(dx: -10, dy: -10).intersects(f) }
            print("pill: \(a) \(NSStringFromRect(f)) \(clear ? "clear of the text" : "COVERS the text")")
        }
    }
    exit(0)
}

let app = NSApplication.shared
let args = CommandLine.arguments
let delegate: NSApplicationDelegate
if let i = args.firstIndex(where: { $0 == "--simulate" || $0 == "--simulate-field" }), i + 1 < args.count {
    let field = args[i] == "--simulate-field"
    delegate = MainActor.assumeIsolated {
        let d = SimulateDelegate(path: args[i + 1], finalCheck: !args.contains("--one-stage"))
        d.field = field
        d.watchEdits = args.contains("--watch-edits")
        return d
    }
} else if let i = args.firstIndex(of: "--screenshots"), i + 1 < args.count {
    delegate = MainActor.assumeIsolated { ScreenshotDelegate(dir: URL(fileURLWithPath: args[i + 1])) }
} else if args.contains("--ui-test") {
    delegate = MainActor.assumeIsolated { UITestDelegate() }
} else {
    delegate = MainActor.assumeIsolated { AppDelegate() }
}
app.delegate = delegate
// yaptype shows in the Dock while it runs (and in the menu bar); the test modes stay out of the way.
app.setActivationPolicy(delegate is AppDelegate ? .regular : .accessory)
app.run()
