import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Types text into whatever field has focus by posting keyboard events (needs Accessibility).
enum Typer {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    static func promptForAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    /// Password fields turn on Secure Input, which blocks synthetic typing.
    static var secureInputOn: Bool { IsSecureEventInputEnabled() }

    private static let source = CGEventSource(stateID: .combinedSessionState)

    /// Test mode: instead of posting key events, apply them to this string (what the field would show).
    static var dryRunBuffer: String?
    static var log: ((String) -> Void)?

    static func type(_ text: String) {
        guard !text.isEmpty else { return }
        if dryRunBuffer != nil { dryRunBuffer! += text; log?("type \(text.debugDescription)"); return }
        // Up to 16 UTF-16 units per event; split on character boundaries so emoji stay whole.
        var chunk: [UniChar] = []
        func flush() {
            guard !chunk.isEmpty else { return }
            post(unicode: chunk)
            chunk.removeAll()
            usleep(1500)
        }
        for ch in text {
            let units = Array(String(ch).utf16)
            if chunk.count + units.count > 16 { flush() }
            chunk += units
        }
        flush()
    }

    static func backspace(_ count: Int) {
        guard count > 0 else { return }
        if dryRunBuffer != nil { dryRunBuffer!.removeLast(min(count, dryRunBuffer!.count)); log?("backspace \(count)"); return }
        for _ in 0..<count {
            key(CGKeyCode(kVK_Delete))
            usleep(800)
        }
    }

    private static func post(unicode: [UniChar]) {
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { continue }
            unicode.withUnsafeBufferPointer { e.keyboardSetUnicodeString(stringLength: $0.count, unicodeString: $0.baseAddress) }
            e.flags = []
            e.setIntegerValueField(.eventSourceUserData, value: yapEventMarker)
            e.post(tap: .cgSessionEventTap)
        }
    }

    private static func key(_ code: CGKeyCode) {
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { continue }
            e.flags = []
            e.setIntegerValueField(.eventSourceUserData, value: yapEventMarker)
            e.post(tap: .cgSessionEventTap)
        }
    }

    /// Fallback when typing is not possible: leave the text on the clipboard.
    static func copyToClipboard(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }
}
