import AppKit
import ApplicationServices
import YapCore

/// After a dictation lands in a field, keeps an eye on that same field for a while and notices
/// when you change words yaptype wrote (see EditTracker). It stops when the dictated text leaves the
/// field (you sent it or deleted it), when focus moves to another field or app, when you start a new
/// dictation, or after three minutes. Nothing it reads is stored or logged.
///
/// Two ways to read the field:
///   accessibility  the field's whole text (native apps; Electron apps such as Claude and Slack once
///                  asked to turn their accessibility on)
///   input method   YapTypeIM asks the field for the text near the caret (works in Chrome, which hides
///                  its fields from accessibility unless a screen reader is running)
@MainActor
final class EditWatcher {
    enum Reader {
        case accessibility(AXUIElement)
        case inputMethod(field: Int)
    }

    private let app: NSRunningApplication
    private var tracker: EditTracker
    private let dictatedLength: Int
    private var reader: Reader?
    private var timer: Timer?
    private let started = Date()
    private var lastView = ""
    // Apps drop and retake focus for a moment (the Claude app does on clicks in its message box), and
    // fields can read empty for a moment while they redraw. Only a change that lasts ends the watch.
    private var awaySince: Date?
    private var awayWhy = ""
    private var awayGrace: TimeInterval = 0
    private var goneSince: Date?
    // Accessibility: where the dictation sat when it was written (UTF-16), to read only around it in long documents.
    private var spanStart = 0, spanEnd = 0, startLength = 0
    private(set) var finished = false
    /// Why the watch ended, and the dictation as you left it (for the recording's notes).
    private(set) var endReason = ""
    var keptText: String? { tracker.latestText }
    var watchedSeconds: Int { Int(Date().timeIntervalSince(started)) }
    /// The recording this dictation was saved to, if recordings are kept.
    var recordingDir: URL?

    var onDone: ((_ corrections: [Correction]) -> Void)?
    /// Changed spots that have sat still for `settleTime`, handed over while the watch goes on, so the
    /// offer to remember a word comes right after you fix it instead of when you leave the field.
    var onSettled: ((_ corrections: [Correction]) -> Void)?
    /// Changed spots already handed to `onSettled` (CorrectionFilter.pairKey).
    private(set) var settledKeys: Set<String> = []
    private var lastChange = Date()
    static let settleTime: TimeInterval = 2

    static let pollInterval: TimeInterval = 0.4
    static let maxDuration: TimeInterval = 180
    nonisolated static let focusGrace: TimeInterval = 3
    nonisolated static let appGrace: TimeInterval = 6
    nonisolated static let goneGrace: TimeInterval = 1.5

    /// Apps whose text yaptype never reads back.
    static let privateApps: Set<String> = [
        "com.1password.1password", "com.agilebits.onepassword7", "com.bitwarden.desktop", "com.apple.keychainaccess",
        "com.apple.Passwords", "com.lastpass.LastPass", "com.dashlane.dashlanephonefinal",
        "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.mitchellh.ghostty",
    ]

    init(dictated: String, app: NSRunningApplication) {
        self.app = app
        self.tracker = EditTracker(dictated: dictated)
        self.dictatedLength = (dictated as NSString).length
    }

    func start() {
        guard let id = app.bundleIdentifier, !Self.privateApps.contains(id), tracker.wordCount >= 2 else {
            finish("not watched here", report: false)
            return
        }
        // Give the app a moment to apply the text it was just sent.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.attach() }
    }

    func stop(_ reason: String) {
        finalLook()
        finish(reason, report: true)
    }

    // MARK: reading

    private func attach() {
        guard !finished else { return }
        if Typer.secureInputOn { finish("password field", report: false); return }
        if let el = Self.focusedElement(pid: app.processIdentifier), let v = Self.value(of: el) {
            let caret = Self.selection(of: el)?.location ?? (v as NSString).length
            spanEnd = caret
            spanStart = max(0, caret - dictatedLength)
            startLength = (v as NSString).length
            if look(at: v, accessibility: true) > 0 {
                reader = .accessibility(el)
            }
        }
        if reader == nil, let r = FieldWriter.read(), r.ok, r.app == app.bundleIdentifier, look(at: r) > 0 {
            reader = .inputMethod(field: r.field)
        }
        guard let reader else { finish("field can't be read", report: false); return }
        switch reader {
        case .accessibility: YapLog.write("edits: watching through accessibility (\(tracker.wordCount) words)")
        case .inputMethod: YapLog.write("edits: watching through the input method (\(tracker.wordCount) words)")
        }
        timer = Timer.scheduledTimer(withTimeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
    }

    private func poll() {
        guard !finished, let reader else { return }
        if Date().timeIntervalSince(started) > Self.maxDuration { finalLook(); finish("time limit", report: true); return }
        if Typer.secureInputOn { finish("password field", report: false); return }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else {
            away("switched apps", grace: Self.appGrace); return
        }
        switch reader {
        case .accessibility(let original):
            guard let now = Self.focusedElement(pid: app.processIdentifier) else { away("no focused field"); return }
            var el = original
            if !CFEqual(now, original) {
                // Some web views hand out a new element for the same field: follow it if it's a text box
                // that still holds the dictation.
                guard Self.isTextBox(now), let v = Self.value(of: now), tracker.overlap(v) > 0 else {
                    away("focus moved to \(Self.role(of: now))"); return
                }
                el = now
                self.reader = .accessibility(now)
            }
            guard let v = Self.value(of: el) else { away("field stopped answering"); return }
            back()
            see(v) { self.look(at: v, accessibility: true) }
        case .inputMethod(let field):
            guard let r = FieldWriter.read(), r.ok, r.app == app.bundleIdentifier else { away("focus moved"); return }
            if r.field != field {
                guard tracker.overlap(r.text) > 0 else { away("focus moved to another field"); return }
                self.reader = .inputMethod(field: r.field)
            }
            back()
            see(r.text) { self.look(at: r) }
        }
    }

    /// Look at the field's text if it changed; end the watch once the dictation has been gone a moment.
    private func see(_ text: String, _ look: () -> Int) {
        if text != lastView { lastChange = Date() }
        defer { handOverSettled() }
        if text != lastView {
            if look() == 0 {
                if goneSince == nil {
                    goneSince = Date()
                    YapLog.write("edits: dictation not in the field (\((text as NSString).length) chars there)")
                }
            } else if goneSince != nil {
                goneSince = nil
                YapLog.write("edits: dictation back in the field")
            }
        }
        if let g = goneSince, Date().timeIntervalSince(g) > Self.goneGrace { finish("dictated text gone", report: true) }
    }

    private func handOverSettled() {
        guard !finished, goneSince == nil, Date().timeIntervalSince(lastChange) >= Self.settleTime else { return }
        let new = tracker.corrections.filter { !settledKeys.contains(CorrectionFilter.pairKey($0)) }
        guard !new.isEmpty else { return }
        for c in new { settledKeys.insert(CorrectionFilter.pairKey(c)) }
        onSettled?(new)
    }

    private func away(_ why: String, grace: TimeInterval = EditWatcher.focusGrace) {
        if let since = awaySince {
            if Date().timeIntervalSince(since) > awayGrace { finish(awayWhy, report: true) }
        } else {
            awaySince = Date()
            awayWhy = why
            awayGrace = grace
            YapLog.write("edits: \(why), waiting \(Int(grace)) s for it to come back")
        }
    }

    private func back() {
        guard awaySince != nil else { return }
        awaySince = nil
        YapLog.write("edits: back in the field")
    }

    /// One more read before stopping (a word fixed by dictating over it shows up only now).
    private func finalLook() {
        guard !finished, let reader else { return }
        switch reader {
        case .accessibility(let el):
            if let v = Self.value(of: el), v != lastView, tracker.overlap(v) > 0 { look(at: v, accessibility: true) }
        case .inputMethod:
            if let r = FieldWriter.read(), r.ok, r.app == app.bundleIdentifier, r.text != lastView, tracker.overlap(r.text) > 0 {
                look(at: r)
            }
        }
    }

    /// One view of the field into the tracker. Long documents are read only around the dictation.
    @discardableResult
    private func look(at value: String, accessibility: Bool) -> Int {
        lastView = value
        let ns = value as NSString
        guard ns.length > 6_000 else { return tracker.observe(value) }
        let grown = max(0, ns.length - startLength)
        let lo = max(0, spanStart - 1_500), hi = min(ns.length, spanEnd + grown + 1_500)
        guard lo < hi else { return tracker.observe(value) }
        let part = ns.substring(with: NSRange(location: lo, length: hi - lo))
        return tracker.observe(part, cutStart: lo > 0, cutEnd: hi < ns.length)
    }

    @discardableResult
    private func look(at r: FieldWriter.Reply) -> Int {
        lastView = r.text
        guard !r.text.isEmpty else { return 0 }
        let end = r.textAt + (r.text as NSString).length
        let cutEnd = r.length < 0 ? true : end < r.length
        return tracker.observe(r.text, cutStart: r.textAt > 0, cutEnd: cutEnd)
    }

    private func finish(_ reason: String, report: Bool) {
        guard !finished else { return }
        if report { finalLook() }
        finished = true
        endReason = reason
        timer?.invalidate()
        timer = nil
        let found = report ? tracker.corrections : []
        if reader != nil {
            YapLog.write("edits: stopped (\(reason)) after \(Int(Date().timeIntervalSince(started))) s, \(tracker.views) looks, \(found.count) changed spots")
        }
        onDone?(found)
    }

    // MARK: accessibility

    private static var askedForAccessibility: Set<pid_t> = []

    static func focusedElement(pid: pid_t) -> AXUIElement? {
        let appEl = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appEl, 0.3)
        if !askedForAccessibility.contains(pid) {
            // Electron apps build their accessibility tree only when asked (other apps ignore this).
            askedForAccessibility.insert(pid)
            AXUIElementSetAttributeValue(appEl, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        }
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appEl, kAXFocusedUIElementAttribute as CFString, &v) == .success,
              let ref = v, CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
        let el = ref as! AXUIElement
        AXUIElementSetMessagingTimeout(el, 0.3)
        var sub: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, kAXSubroleAttribute as CFString, &sub) == .success,
           (sub as? String) == (kAXSecureTextFieldSubrole as String) { return nil }
        return el
    }

    static func role(of el: AXUIElement) -> String {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &v) == .success, let r = v as? String else { return "something without a role" }
        return r
    }

    static func isTextBox(_ el: AXUIElement) -> Bool {
        ["AXTextArea", "AXTextField", "AXComboBox", "AXSearchField"].contains(role(of: el))
    }

    static func value(of el: AXUIElement) -> String? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXValueAttribute as CFString, &v) == .success else { return nil }
        return v as? String
    }

    static func selection(of el: AXUIElement) -> NSRange? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXSelectedTextRangeAttribute as CFString, &v) == .success,
              let ref = v, CFGetTypeID(ref) == AXValueGetTypeID() else { return nil }
        var r = CFRange()
        guard AXValueGetValue(ref as! AXValue, .cfRange, &r) else { return nil }
        return NSRange(location: r.location, length: r.length)
    }
}

enum SpellCheck {
    static func isKnown(_ word: String) -> Bool {
        let w = word.trimmingCharacters(in: .punctuationCharacters)
        guard !w.isEmpty else { return true }
        let r = NSSpellChecker.shared.checkSpelling(of: w, startingAt: 0, language: "en", wrap: false,
                                                    inSpellDocumentWithTag: 0, wordCount: nil)
        return r.location == NSNotFound
    }

    static func guesses(_ word: String) -> [String] {
        let w = word.trimmingCharacters(in: .punctuationCharacters)
        return NSSpellChecker.shared.guesses(forWordRange: NSRange(location: 0, length: (w as NSString).length), in: w,
                                             language: "en", inSpellDocumentWithTag: 0) ?? []
    }
}
