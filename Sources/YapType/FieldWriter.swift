import AppKit
import Carbon

/// Writes live text straight into the focused field through YapTypeIM, yaptype's input method
/// (Sources/YapTypeIM). It shows provisional text the way macOS dictation does, and commits the
/// final text in one step: no backspacing, one undo.
enum FieldWriter {
    static let sourceID = "app.yaptype.inputmethod"
    static let portName = "app.yaptype.im"
    static let bundleID = "app.yaptype.inputmethod"

    static var installedURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Input Methods/YapTypeIM.app")
    }
    static var bundledURL: URL? { Bundle.main.url(forResource: "YapTypeIM", withExtension: "app") }

    static func source() -> TISInputSource? {
        let filter = [kTISPropertyInputSourceID as String: sourceID] as CFDictionary
        guard let list = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource] else { return nil }
        return list.first
    }

    private static func flag(_ s: TISInputSource, _ key: CFString) -> Bool {
        guard let p = TISGetInputSourceProperty(s, key) else { return false }
        return CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(p).takeUnretainedValue())
    }

    static var isEnabled: Bool { source().map { flag($0, kTISPropertyInputSourceIsEnabled) } ?? false }
    static var isSelected: Bool { source().map { flag($0, kTISPropertyInputSourceIsSelected) } ?? false }

    enum InstallError: LocalizedError {
        case notBundled, register(OSStatus), notFound
        var errorDescription: String? {
            switch self {
            case .notBundled: return "YapTypeIM.app is missing from yaptype.app"
            case .register(let rc): return "macOS refused to register the input method (\(rc))"
            case .notFound: return "macOS doesn't list the input method after registering it"
            }
        }
    }

    /// Copy YapTypeIM into ~/Library/Input Methods, register it, turn it on and select it
    /// (a palette input method: the keyboard layout stays as it is).
    static func install(from bundle: URL? = nil) throws {
        guard let src = bundle ?? bundledURL else { throw InstallError.notBundled }
        let fm = FileManager.default
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) { app.forceTerminate() }
        try fm.createDirectory(at: installedURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: installedURL.path) { try fm.removeItem(at: installedURL) }
        try fm.copyItem(at: src, to: installedURL)
        let rc = TISRegisterInputSource(installedURL as CFURL)
        guard rc == noErr else { throw InstallError.register(rc) }
        guard let s = source() else { throw InstallError.notFound }
        if !flag(s, kTISPropertyInputSourceIsEnabled) { TISEnableInputSource(s) }
        select()
    }

    static func select() {
        guard let s = source(), flag(s, kTISPropertyInputSourceIsEnabled), !flag(s, kTISPropertyInputSourceIsSelected) else { return }
        TISSelectInputSource(s)
    }

    /// Turn it off again (yaptype falls back to typing).
    static func turnOff() {
        guard let s = source() else { return }
        TISDeselectInputSource(s)
        TISDisableInputSource(s)
    }

    struct Reply {
        var ok = false, active = false, committedEarly = false
        var app = ""
        /// Which focused field this is (changes whenever focus moves to another field).
        var field = 0
        /// "read": the field's text near the caret, where it starts, the selection, and the field's length (-1 unknown).
        var text = "", textAt = 0, selection = NSRange(location: NSNotFound, length: 0), length = -1
        /// "caret": the caret's rectangle on screen.
        var rect: NSRect?
    }

    @discardableResult
    static func send(_ op: String, _ text: String = "") -> Reply? {
        guard let remote = CFMessagePortCreateRemote(nil, portName as CFString) else { return nil }
        defer { CFMessagePortInvalidate(remote) }
        guard let body = try? JSONSerialization.data(withJSONObject: ["op": op, "text": text]) else { return nil }
        var out: Unmanaged<CFData>?
        let rc = CFMessagePortSendRequest(remote, 0, body as CFData, 0.5, 0.5, CFRunLoopMode.defaultMode.rawValue, &out)
        guard rc == kCFMessagePortSuccess, let data = out?.takeRetainedValue() as Data?,
              let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var r = Reply(ok: j["ok"] as? Bool ?? false, active: j["active"] as? Bool ?? false,
                      committedEarly: j["committed_early"] as? Bool ?? false,
                      app: j["app"] as? String ?? "", field: j["field"] as? Int ?? 0)
        r.text = j["text"] as? String ?? ""
        r.textAt = j["text_at"] as? Int ?? 0
        r.length = j["length"] as? Int ?? -1
        if let sel = j["sel"] as? [Int], sel.count == 2, sel[0] >= 0 { r.selection = NSRange(location: sel[0], length: sel[1]) }
        if let a = j["rect"] as? [Double], a.count == 4 { r.rect = NSRect(x: a[0], y: a[1], width: a[2], height: a[3]) }
        return r
    }

    static func status() -> Reply? { send("status") }
    /// Tie this dictation to the field that has focus now.
    static func begin() -> Reply? { send("begin") }
    @discardableResult static func show(_ text: String) -> Reply? { send("show", text) }
    @discardableResult static func commit(_ text: String) -> Reply? { send("commit", text) }
    @discardableResult static func clear() -> Reply? { send("clear") }
    /// The focused field's text near the caret (YapTypeIM must be selected).
    static func read() -> Reply? { send("read") }
    /// The focused field's caret on screen (YapTypeIM must be selected).
    static func caret() -> (rect: NSRect, app: String)? {
        guard let r = send("caret"), r.ok, let rect = r.rect else { return nil }
        return (rect, r.app)
    }
}
