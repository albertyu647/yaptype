import AppKit
import YapCore

/// The card that asks whether to add a word you corrected to the dictionary. It floats above the
/// status pill, takes clicks without taking focus from the app you're typing in, and goes away on
/// its own after a while (but not while the pointer is on it).
@MainActor
final class SuggestionPanel {
    enum Choice { case add, notNow, never }

    var onChoice: ((Correction, Choice) -> Void)?

    private let panel: NSPanel
    private let pairLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(wrappingLabelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")
    private var queue: [Correction] = []
    private var current: Correction?
    private var timer: Timer?
    private var remaining: TimeInterval = 0
    static let showFor: TimeInterval = 15
    /// The screen the text is on and the areas to keep clear (the text box, caret, pointer, status pill).
    var placement: (() -> (screen: NSScreen?, avoid: [NSRect]))?
    static let width: CGFloat = 380

    init() {
        panel = CardPanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 150),
                          styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

        let bg = NSVisualEffectView()
        bg.material = .hudWindow
        bg.blendingMode = .behindWindow
        bg.state = .active
        bg.wantsLayer = true
        bg.roundCorners(14)
        panel.contentView = bg

        let title = NSTextField(labelWithString: "Add to your dictionary?")
        title.font = .systemFont(ofSize: 12, weight: .semibold)
        title.textColor = .secondaryLabelColor
        countLabel.font = .systemFont(ofSize: 11)
        countLabel.textColor = .tertiaryLabelColor
        countLabel.alignment = .right
        let header = NSStackView(views: [title, NSView(), countLabel])
        header.orientation = .horizontal

        pairLabel.font = .systemFont(ofSize: 16, weight: .medium)
        pairLabel.lineBreakMode = .byTruncatingMiddle
        detailLabel.font = .systemFont(ofSize: 12)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.preferredMaxLayoutWidth = Self.width - 36

        let never = Self.button("Don't ask again", #selector(neverTapped), target: self)
        never.bezelStyle = .inline
        never.isBordered = false
        never.contentTintColor = .secondaryLabelColor
        never.font = .systemFont(ofSize: 12)
        let later = Self.button("Not now", #selector(laterTapped), target: self)
        let add = PrimaryButton(title: "Add", target: self, action: #selector(addTapped))
        let buttons = NSStackView(views: [never, NSView(), later, add])
        buttons.orientation = .horizontal
        buttons.spacing = 8

        let stack = NSStackView(views: [header, pairLabel, detailLabel, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.setCustomSpacing(12, after: detailLabel)
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 18, bottom: 14, right: 18)
        stack.translatesAutoresizingMaskIntoConstraints = false
        bg.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: bg.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: bg.trailingAnchor),
            stack.topAnchor.constraint(equalTo: bg.topAnchor),
            stack.bottomAnchor.constraint(equalTo: bg.bottomAnchor),
            header.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -36),
            buttons.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -36),
            pairLabel.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor, constant: -36),
        ])
    }

    var isShowing: Bool { current != nil }

    /// Queue corrections; the first shows right away unless a card is already up.
    func offer(_ corrections: [Correction]) {
        for c in corrections where !queue.contains(where: { $0.heard == c.heard && $0.fixed == c.fixed })
            && !(current?.heard == c.heard && current?.fixed == c.fixed) {
            queue.append(c)
        }
        if current == nil { showNext() }
    }

    private func showNext() {
        guard !queue.isEmpty else {
            current = nil
            timer?.invalidate()
            panel.orderOut(nil)
            return
        }
        let c = queue.removeFirst()
        current = c
        let pair = NSMutableAttributedString()
        pair.append(NSAttributedString(string: c.heard, attributes: [
            .foregroundColor: NSColor.secondaryLabelColor,
            .strikethroughStyle: NSUnderlineStyle.single.rawValue,
            .strikethroughColor: NSColor.tertiaryLabelColor,
        ]))
        pair.append(NSAttributedString(string: "  →  ", attributes: [.foregroundColor: NSColor.tertiaryLabelColor]))
        pair.append(NSAttributedString(string: c.fixed, attributes: [
            .foregroundColor: NSColor.labelColor, .font: NSFont.systemFont(ofSize: 16, weight: .semibold),
        ]))
        pairLabel.attributedStringValue = pair
        detailLabel.stringValue = "You changed this after yaptype typed it. Add it to your dictionary, and yaptype writes “\(c.fixed)” the next time it hears “\(c.heard)”."
        countLabel.stringValue = queue.isEmpty ? "" : "1 of \(queue.count + 1)"
        // The next card in a row takes the same spot: your pointer is still where you clicked.
        if panel.isVisible { placeInSameSpot() } else { place() }
        panel.orderFrontRegardless()
        remaining = Self.showFor
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    private func tick() {
        // Hold still while the pointer is on the card.
        if panel.frame.contains(NSEvent.mouseLocation) { remaining = max(remaining, 4); return }
        remaining -= 1
        if remaining <= 0 { choose(.notNow) }
    }

    private func choose(_ choice: Choice) {
        guard let c = current else { return }
        onChoice?(c, choice)
        showNext()
    }

    @objc private func addTapped() { choose(.add) }
    @objc private func laterTapped() { choose(.notNow) }
    @objc private func neverTapped() { choose(.never) }

    private func place() {
        guard let content = panel.contentView else { return }
        let ctx = placement?()
        guard let screen = ctx?.screen ?? NSScreen.main else { return }
        content.layoutSubtreeIfNeeded()
        let height = max(120, content.fittingSize.height)
        let (_, frame) = PanelPlacement.choose(size: CGSize(width: Self.width, height: height), in: screen.visibleFrame,
                                               avoid: ctx?.avoid ?? [])
        panel.setFrame(frame, display: true)
        panel.invalidateShadow()
    }

    /// Keep the card's top edge and left side where they are; only its height follows the new text.
    private func placeInSameSpot() {
        guard let content = panel.contentView else { return }
        content.layoutSubtreeIfNeeded()
        let height = max(120, content.fittingSize.height)
        let old = panel.frame
        panel.setFrame(NSRect(x: old.minX, y: old.maxY - height, width: Self.width, height: height), display: true)
        panel.invalidateShadow()
    }

    private static func button(_ title: String, _ action: Selector, target: AnyObject) -> NSButton {
        let b = FirstClickButton(title: title, target: target, action: action)
        b.bezelStyle = .rounded
        b.controlSize = .regular
        return b
    }

    /// Test helper: the card as the screen shows it.
    func capture(to url: URL) { panel.capture(to: url) }

    /// Test helper: draw the card into a PNG (works without screen-recording permission).
    func snapshot(to url: URL) {
        guard let v = panel.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}

/// Never becomes the key window, so the app you're typing in keeps keyboard focus.
private final class CardPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// The main action, drawn in the accent color even though the card is never the active window
/// (standard buttons turn gray there).
private final class PrimaryButton: NSButton {
    convenience init(title: String, target: AnyObject, action: Selector) {
        self.init(frame: .zero)
        self.target = target
        self.action = action
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 6
        attributedTitle = NSAttributedString(string: title, attributes: [
            .foregroundColor: NSColor.white, .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
        ])
        setButtonType(.momentaryChange)
    }

    override var intrinsicContentSize: NSSize {
        let s = super.intrinsicContentSize
        return NSSize(width: s.width + 30, height: 26)
    }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.backgroundColor = (isHighlighted ? NSColor.controlAccentColor.blended(withFraction: 0.25, of: .black)
                                                : NSColor.controlAccentColor)?.cgColor
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Reacts to the first click even though its window isn't active.
private final class FirstClickButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
