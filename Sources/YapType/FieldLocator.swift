import AppKit
import ApplicationServices
import YapCore

/// Finds where the text you're dictating into is on screen, so yaptype's panels can stay out of its way:
/// the text box (accessibility), the caret (yaptype's input method, which works in Chrome too, else
/// accessibility), and the mouse pointer. All rectangles are in Cocoa screen coordinates.
@MainActor
final class FieldLocator {
    private var pid: pid_t?
    private var bundleID: String?
    private var field: NSRect?

    /// Remember the app and its focused text box (call when a dictation starts).
    func begin(app: NSRunningApplication?) {
        pid = app?.processIdentifier
        bundleID = app?.bundleIdentifier
        field = pid.flatMap { Self.fieldFrame(pid: $0) }
    }

    /// The screen the text is on, and the areas a panel should keep clear of right now.
    func context(refreshField: Bool = false) -> (screen: NSScreen?, avoid: [NSRect]) {
        if refreshField, let pid { field = Self.fieldFrame(pid: pid) }
        let caret = currentCaret()
        let mouse = NSEvent.mouseLocation
        let screen = Self.screen(at: caret.map(Self.center) ?? field.map(Self.center) ?? mouse)
        let visible = screen?.visibleFrame ?? .zero
        var avoid: [NSRect] = []
        // A small box (a chat composer, a search field) is avoided whole; in a big document only the
        // lines around the caret are.
        if let f = field, f.height <= visible.height * 0.4 { avoid.append(f) }
        if let c = caret {
            let line = max(c.height, 16)
            let left = field.map { max($0.minX, visible.minX) } ?? c.minX - 400
            let right = field.map { min($0.maxX, visible.maxX) } ?? c.maxX + 400
            // Text grows downward from the caret as you talk, so keep more room below it.
            avoid.append(NSRect(x: left, y: c.minY - 4 * line, width: max(right - left, c.width), height: c.height + 6 * line))
        }
        avoid.append(NSRect(x: mouse.x - 30, y: mouse.y - 30, width: 60, height: 60))
        return (screen, avoid)
    }

    private func currentCaret() -> NSRect? {
        if let r = FieldWriter.caret(), r.app == bundleID ?? NSWorkspace.shared.frontmostApplication?.bundleIdentifier {
            return r.rect
        }
        guard let pid = pid ?? NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        return Self.caretFrame(pid: pid)
    }

    // MARK: geometry

    static func center(_ r: NSRect) -> NSPoint { NSPoint(x: r.midX, y: r.midY) }

    static func screen(at p: NSPoint) -> NSScreen? {
        NSScreen.screens.first { NSMouseInRect(p, $0.frame, false) } ?? NSScreen.main
    }

    /// Accessibility uses top-left coordinates from the main display's top edge.
    static func cocoa(_ r: CGRect) -> NSRect {
        let h = NSScreen.screens.first?.frame.height ?? 0
        return NSRect(x: r.minX, y: h - r.maxY, width: r.width, height: r.height)
    }

    // MARK: accessibility

    static func fieldFrame(pid: pid_t) -> NSRect? {
        guard AXIsProcessTrusted(), let el = EditWatcher.focusedElement(pid: pid) else { return nil }
        var pv: CFTypeRef?, sv: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXPositionAttribute as CFString, &pv) == .success,
              AXUIElementCopyAttributeValue(el, kAXSizeAttribute as CFString, &sv) == .success,
              let p = pv, let s = sv, CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(s as! AXValue, .cgSize, &size),
              size.width > 0, size.height > 0 else { return nil }
        return cocoa(CGRect(origin: point, size: size))
    }

    static func caretFrame(pid: pid_t) -> NSRect? {
        guard AXIsProcessTrusted(), let el = EditWatcher.focusedElement(pid: pid), let sel = EditWatcher.selection(of: el) else { return nil }
        let end = sel.location + sel.length
        // Some apps answer only for a real character, so also try the one before the caret.
        for r in [CFRange(location: end, length: 0), CFRange(location: max(0, end - 1), length: 1)] {
            var range = r
            guard let arg = AXValueCreate(.cfRange, &range) else { continue }
            var out: CFTypeRef?
            guard AXUIElementCopyParameterizedAttributeValue(el, kAXBoundsForRangeParameterizedAttribute as CFString, arg, &out) == .success,
                  let v = out, CFGetTypeID(v) == AXValueGetTypeID() else { continue }
            var rect = CGRect.zero
            guard AXValueGetValue(v as! AXValue, .cgRect, &rect), rect.height > 0 else { continue }
            return cocoa(rect)
        }
        return nil
    }
}
