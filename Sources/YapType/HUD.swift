import AppKit
import YapCore

/// The small status pill. It sits at the bottom of the screen unless the text you're dictating into
/// (the text box, the caret, the lines around it) or the mouse pointer is there; then it moves to the
/// top or a corner of the screen that text is on. Never takes focus or clicks.
final class HUD {
    enum State: Equatable {
        case hidden
        case loading(String)
        case listening(preview: String)
        case finishing(seconds: Int)
        case done(String)
        case problem(String)
    }

    private let panel: NSPanel
    private let dot = NSView()
    private let label = NSTextField(labelWithString: "")
    private let spinner = NSProgressIndicator()
    private var hideWork: DispatchWorkItem?
    private var pulse: Timer?
    private(set) var state: State = .hidden
    /// The screen the text is on and the areas to keep clear (see FieldLocator).
    var placement: (() -> (screen: NSScreen?, avoid: [NSRect]))?
    private var anchor: PanelPlacement.Anchor?
    private var anchorScreen: NSScreen?

    /// Where the pill is while it's showing.
    var visibleFrame: NSRect? { panel.isVisible ? panel.frame : nil }

    init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 40),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.hidesOnDeactivate = false

        let bg = NSVisualEffectView()
        bg.material = .hudWindow
        bg.blendingMode = .behindWindow
        bg.state = .active
        bg.wantsLayer = true
        bg.roundCorners(20)
        panel.contentView = bg

        dot.wantsLayer = true
        dot.layer?.cornerRadius = 5
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        label.font = .systemFont(ofSize: 14, weight: .medium)
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingHead
        label.maximumNumberOfLines = 1
        for v in [dot, spinner, label] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            bg.addSubview(v)
        }
        NSLayoutConstraint.activate([
            dot.leadingAnchor.constraint(equalTo: bg.leadingAnchor, constant: 16),
            dot.centerYAnchor.constraint(equalTo: bg.centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 10),
            dot.heightAnchor.constraint(equalToConstant: 10),
            spinner.centerXAnchor.constraint(equalTo: dot.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: dot.centerYAnchor),
            label.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 10),
            label.trailingAnchor.constraint(equalTo: bg.trailingAnchor, constant: -16),
            label.centerYAnchor.constraint(equalTo: bg.centerYAnchor),
        ])
    }

    /// Simulate mode: keep the screen clear.
    static var silent = false

    func show(_ new: State) {
        state = new
        if HUD.silent { return }
        hideWork?.cancel()
        pulse?.invalidate()
        spinner.stopAnimation(nil)
        dot.isHidden = false
        dot.alphaValue = 1
        switch new {
        case .hidden:
            panel.orderOut(nil)
            return
        case .loading(let text):
            dot.isHidden = true
            spinner.startAnimation(nil)
            label.stringValue = text
        case .listening(let preview):
            dot.layer?.backgroundColor = NSColor.systemRed.cgColor
            label.stringValue = preview.isEmpty ? "Listening…" : preview
            pulse = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in
                guard let dot = self?.dot else { return }
                NSAnimationContext.runAnimationGroup { $0.duration = 0.5; dot.animator().alphaValue = dot.alphaValue > 0.6 ? 0.35 : 1 }
            }
        case .finishing(let seconds):
            dot.isHidden = true
            spinner.startAnimation(nil)
            label.stringValue = seconds >= 3 ? "Still transcribing… \(seconds) s" : "Finishing…"
        case .done(let text):
            dot.layer?.backgroundColor = NSColor.systemGreen.cgColor
            label.stringValue = text
            schedule(hideAfter: 1.2)
        case .problem(let text):
            dot.layer?.backgroundColor = NSColor.systemOrange.cgColor
            label.stringValue = text
            schedule(hideAfter: 6)
        }
        place()
        panel.orderFrontRegardless()
    }

    /// Test helper: the pill as the screen shows it.
    func capture(to url: URL) { panel.capture(to: url) }

    /// Test helper: draw the pill into a PNG (works without screen-recording permission).
    func snapshot(to url: URL) {
        guard let v = panel.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    private func schedule(hideAfter seconds: Double) {
        let work = DispatchWorkItem { [weak self] in self?.show(.hidden) }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func place() {
        let ctx = placement?()
        guard let screen = ctx?.screen ?? NSScreen.main else { return }
        let text = label.attributedStringValue.size().width
        let width = min(max(180, text + 64), min(640, screen.visibleFrame.width - 40))
        // Stay put while the current spot is still clear, so the pill doesn't hop around as you talk.
        let keep = panel.isVisible && anchorScreen == screen ? anchor : nil
        let (a, frame) = PanelPlacement.choose(size: CGSize(width: width, height: 40), in: screen.visibleFrame,
                                               avoid: ctx?.avoid ?? [], keep: keep)
        anchor = a
        anchorScreen = screen
        panel.setFrame(frame, display: true)
        panel.invalidateShadow()
    }
}
