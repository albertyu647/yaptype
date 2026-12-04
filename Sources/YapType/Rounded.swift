import AppKit

extension NSVisualEffectView {
    /// Round the corners of a frosted panel. A layer corner radius only clips what the view draws; the
    /// "behind window" blur is drawn by the window server over the whole rectangle and needs a mask
    /// image instead, or its square corners show past the curve.
    func roundCorners(_ radius: CGFloat) {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        maskImage = image
    }
}

extension NSWindow {
    /// Test helper: capture this window as the screen shows it (its own window, so no screen-recording
    /// permission is needed), transparent corners included.
    /// (The SDK hides CGWindowListCreateImage in favor of ScreenCaptureKit; it still exists, so for this
    /// test-only helper it is looked up at runtime.)
    func capture(to url: URL) {
        typealias Create = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return }
        let create = unsafeBitCast(sym, to: Create.self)
        let options = CGWindowImageOption([.boundsIgnoreFraming, .bestResolution]).rawValue
        guard let cg = create(.null, CGWindowListOption.optionIncludingWindow.rawValue, UInt32(windowNumber), options)?.takeRetainedValue()
        else { return }
        try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?.write(to: url)
    }
}
