import AppKit
import Carbon
import InputMethodKit

// YapTypeIM: a palette input method (the kind Apple's dictation and accent popup use). It sits next to the
// keyboard layout without replacing it and writes yaptype's live text into the focused field as marked
// (underlined, provisional) text, then commits the final text. yaptype talks to it over a local message port.
// It never looks at key presses and never logs what was said.

let portName = "app.yaptype.im"

enum IMLog {
    static let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/YapTypeIM.log")
    static func write(_ s: String) {
        let line = ISO8601DateFormatter().string(from: Date()) + " " + s + "\n"
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close()
        } else {
            try? line.data(using: .utf8)!.write(to: url)
        }
    }
}

@objc(YapTypeIMController)
final class YapTypeIMController: IMKInputController {
    static weak var active: YapTypeIMController?
    private static var activations = 0
    /// Changes every time a field gains focus, so yaptype can tell when the field it wrote into lost it.
    private(set) var fieldID = 0
    private(set) var marked = ""          // what this controller currently shows as marked text
    private(set) var committedEarly = false

    var appID: String { (client() as IMKTextInput?)?.bundleIdentifier() ?? "" }
    private var clientApp: String { appID }

    func reset() {
        marked = ""
        committedEarly = false
    }

    override func activateServer(_ sender: Any!) {
        super.activateServer(sender)
        YapTypeIMController.activations += 1
        fieldID = YapTypeIMController.activations
        YapTypeIMController.active = self
        IMLog.write("activate \(clientApp)")
    }

    override func deactivateServer(_ sender: Any!) {
        IMLog.write("deactivate \(clientApp) marked=\(marked.count)")
        if !marked.isEmpty { commitMarked() }
        if YapTypeIMController.active === self { YapTypeIMController.active = nil }
        super.deactivateServer(sender)
    }

    /// The app wants any composition finished (a click elsewhere, a shortcut): keep what is shown.
    override func commitComposition(_ sender: Any!) {
        if !marked.isEmpty { IMLog.write("app asked to commit \(marked.count) chars"); commitMarked() }
    }

    /// Never take key presses.
    override func recognizedEvents(_ sender: Any!) -> Int { 0 }
    override func handle(_ event: NSEvent!, client sender: Any!) -> Bool { false }

    func show(_ text: String) -> Bool {
        guard let c = client() else { return false }
        let len = (text as NSString).length
        let attrs = (mark(forStyle: kTSMHiliteConvertedText, at: NSRange(location: 0, length: len)) as? [NSAttributedString.Key: Any]) ?? [:]
        c.setMarkedText(NSAttributedString(string: text, attributes: attrs),
                        selectionRange: NSRange(location: len, length: 0),
                        replacementRange: NSRange(location: NSNotFound, length: 0))
        marked = text
        return true
    }

    func commit(_ text: String) -> Bool {
        guard let c = client() else { return false }
        c.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        marked = ""
        return true
    }

    /// The field's text around the caret, for noticing edits to dictated text. Native fields answer for
    /// any range; Chrome and Electron only for about 100 characters each side of the selection, and
    /// nothing for a range that reaches past that, so ask for less until they answer.
    func read() -> [String: Any]? {
        guard let c = client() else { return nil }
        let sel = c.selectedRange()
        let total = c.length()
        let known = total > 0 && total != NSNotFound
        guard sel.location != NSNotFound else { return ["text": "", "text_at": 0, "sel": [-1, 0], "length": known ? total : -1] }
        func get(_ start: Int, _ length: Int) -> String? {
            guard length > 0, start >= 0 else { return nil }
            var actual = NSRange(location: NSNotFound, length: 0)
            let s = c.string(from: NSRange(location: start, length: length), actualRange: &actual)
            return (s?.isEmpty ?? true) ? nil : s
        }
        let caret = sel.location, end = sel.location + sel.length
        // Whole field when the app allows it.
        if known, let s = get(0, total), (s as NSString).length == total {
            return ["text": s, "text_at": 0, "sel": [caret, sel.length], "length": total]
        }
        var before = "", after = ""
        for r in [1_500, 400, 100, 90, 75, 60, 30, 10] where r <= caret || r == 10 {
            let n = min(r, caret)
            if n == 0 { break }
            if let s = get(caret - n, n) { before = s; break }
        }
        let selected = sel.length > 0 ? (get(caret, sel.length) ?? "") : ""
        for r in [1_500, 400, 100, 75, 50, 25, 10, 3, 1] {
            let n = known ? min(r, total - end) : r
            if n <= 0 { break }
            if let s = get(end, n) { after = s; break }
        }
        let at = caret - (before as NSString).length
        return ["text": before + selected + after, "text_at": at, "sel": [caret, sel.length], "length": known ? total : -1]
    }

    /// Where the caret is on screen (Cocoa coordinates), the way apps report it for input-method popups.
    /// Apps answer one of two questions; Chrome sometimes answers the first with garbage, so both are
    /// asked and anything impossible is thrown away.
    func caretRect() -> NSRect? {
        guard let c = client() else { return nil }
        let sel = c.selectedRange()
        guard sel.location != NSNotFound else { return nil }
        let index = sel.location + sel.length
        func sane(_ r: NSRect) -> Bool {
            let values = [r.origin.x, r.origin.y, r.size.width, r.size.height]
            return values.allSatisfy { $0.isFinite && ($0 == 0 || abs($0) > 1e-3) && abs($0) < 100_000 }
                && r.size.height > 1 && r.size.height < 500 && r.size.width >= 0
        }
        var line = NSRect.zero
        _ = c.attributes(forCharacterIndex: index, lineHeightRectangle: &line)
        if sane(line) { return NSRect(x: line.minX, y: line.minY, width: 1, height: line.height) }
        var actual = NSRange(location: NSNotFound, length: 0)
        let r = c.firstRect(forCharacterRange: NSRange(location: index, length: 0), actualRange: &actual)
        return sane(r) ? r : nil
    }

    private func commitMarked() {
        _ = commit(marked)
        committedEarly = true
    }
}

/// Requests from yaptype: {"op": "status" | "begin" | "show" | "commit" | "clear" | "read", "text": "..."} -> JSON reply.
/// "read" returns the focused field's text near the caret (never logged).
/// "begin" ties the dictation to the field that is focused right then; "show" and "commit" only ever
/// write to that field, and stop once the app has closed the provisional text itself.
enum Bridge {
    static var port: CFMessagePort?
    static weak var session: YapTypeIMController?

    static func start() {
        var ctx = CFMessagePortContext(version: 0, info: nil, retain: nil, release: nil, copyDescription: nil)
        var shouldFree: DarwinBoolean = false
        port = CFMessagePortCreateLocal(nil, portName as CFString, { _, _, data, _ in
            let reply = Bridge.handle(data as Data?)
            return Unmanaged.passRetained(reply as CFData)
        }, &ctx, &shouldFree)
        guard let port else { IMLog.write("could not open the message port (another YapTypeIM running?)"); return }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMessagePortCreateRunLoopSource(nil, port, 0), .commonModes)
    }

    static func handle(_ data: Data?) -> Data {
        let req = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        let op = req["op"] as? String ?? "status"
        let text = req["text"] as? String ?? ""
        let active = YapTypeIMController.active
        var ok = false
        var early = false
        var extra: [String: Any] = [:]
        // The session's field is usable while it still has focus and the app hasn't closed our text.
        let live: YapTypeIMController? = {
            guard let s = session, s === active else { return nil }
            return s.committedEarly ? nil : s
        }()
        switch op {
        case "status":
            ok = active != nil
        case "begin":
            session = active
            session?.reset()
            ok = session != nil
            IMLog.write("begin \(ok ? active!.appID : "-")")
        case "show":
            early = session?.committedEarly ?? false
            ok = live?.show(text) ?? false
        case "commit":
            early = session?.committedEarly ?? false
            ok = live?.commit(text) ?? false
            IMLog.write("commit \(text.count) chars ok=\(ok) early=\(early)")
            session = nil
        case "clear":
            if let l = live, !l.marked.isEmpty { _ = l.commit("") }
            ok = true
            session = nil
        case "read":
            if let r = active?.read() { extra = r; ok = true }
        case "caret":
            if let r = active?.caretRect() {
                extra = ["rect": [r.origin.x, r.origin.y, r.size.width, r.size.height]]
                ok = true
            }
        default:
            break
        }
        var reply: [String: Any] = ["ok": ok, "active": active != nil, "app": active?.appID ?? "", "committed_early": early,
                                    "field": active?.fieldID ?? 0]
        reply.merge(extra) { _, new in new }
        return (try? JSONSerialization.data(withJSONObject: reply)) ?? Data()
    }
}

let connection = Bundle.main.infoDictionary?["InputMethodConnectionName"] as? String ?? "app.yaptype.inputmethod_Connection"
let server = IMKServer(name: connection, bundleIdentifier: Bundle.main.bundleIdentifier)
Bridge.start()
IMLog.write("YapTypeIM started (server \(server != nil))")
NSApplication.shared.run()
