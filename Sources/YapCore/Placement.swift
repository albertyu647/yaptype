import CoreGraphics

/// Where to put a floating panel (the status pill, the word-list card) so it doesn't cover the text
/// you're working on: the first spot, in order of preference, that stays clear of everything in `avoid`.
public enum PanelPlacement {
    public enum Anchor: Int, CaseIterable, Sendable {
        case bottomCenter, topCenter, bottomLeft, bottomRight, topLeft, topRight
    }

    /// The panel's frame at an anchor inside a screen's visible area (Cocoa coordinates: y grows upward).
    public static func frame(_ a: Anchor, size: CGSize, in f: CGRect, inset: CGFloat = 24) -> CGRect {
        let x: CGFloat
        switch a {
        case .bottomCenter, .topCenter: x = f.midX - size.width / 2
        case .bottomLeft, .topLeft: x = f.minX + inset
        case .bottomRight, .topRight: x = f.maxX - inset - size.width
        }
        let y: CGFloat
        switch a {
        case .bottomCenter, .bottomLeft, .bottomRight: y = f.minY + inset
        case .topCenter, .topLeft, .topRight: y = f.maxY - inset / 2 - size.height
        }
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    /// Pick a spot. `keep`: the anchor the panel is at now; it stays there while that is still clear, so
    /// the panel doesn't jump around as you talk. If no spot is clear, the one covering the least wins.
    public static func choose(size: CGSize, in visible: CGRect, avoid: [CGRect], keep: Anchor? = nil,
                              order: [Anchor] = Anchor.allCases) -> (anchor: Anchor, frame: CGRect) {
        let zones = avoid.filter { !$0.isNull && !$0.isEmpty }.map { $0.insetBy(dx: -10, dy: -10) }
        func covered(_ r: CGRect) -> CGFloat {
            zones.reduce(0) { sum, z in
                let i = r.intersection(z)
                return sum + (i.isNull ? 0 : i.width * i.height)
            }
        }
        if let k = keep {
            let r = frame(k, size: size, in: visible)
            if covered(r) == 0 { return (k, r) }
        }
        var best: (Anchor, CGRect, CGFloat)?
        for a in order {
            let r = frame(a, size: size, in: visible)
            let c = covered(r)
            if c == 0 { return (a, r) }
            if best == nil || c < best!.2 { best = (a, r, c) }
        }
        return (best!.0, best!.1)
    }
}
