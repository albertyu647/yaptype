import AppKit
import YapCore

/// One hold-fn-and-talk cycle: record, show the words in the field as you speak, and on release
/// finish the last phrase and (optionally) check the whole recording in one pass.
///
/// Two ways of getting text into the field:
///   .field  YapTypeIM (yaptype's input method) shows everything said so far as provisional, underlined
///           text that updates while you talk, like macOS dictation; release commits the final text.
///   .keys   fallback: each phrase is typed with key events when a pause closes it, the words of the
///           phrase still being spoken show in the status pill, and the final check backspaces and
///           retypes only the part that changed.
final class Dictation {
    private let engine: SpeechEngine
    private let hud: HUD
    private let cleanup: TextCleanup
    private let finalCheck: Bool
    private let targetApp: NSRunningApplication?
    private let allowField: Bool

    private let audioQueue = DispatchQueue(label: "yaptype.audio")
    private var samples: [Float] = []  // guarded by audioQueue
    private var segmenter = PhraseSegmenter()  // guarded by audioQueue
    private var phraseStart = 0  // guarded by audioQueue

    // Main thread only:
    private enum Output { case undecided, field, keys }
    private var output = Output.undecided
    private var typed = ""  // the dictation's text so far (typed with keys, or committed phrases shown in the field)
    private var typedEndsWithSpokenMark = false  // `typed` ends with punctuation you said ("question mark")
    private var shown = ""  // .field: exactly what the field shows as provisional text
    private var fieldLost = false  // .field: the app closed the provisional text early (a click elsewhere)
    private var openStart = 0  // sample index where the phrase being spoken began
    private var pendingPhrases = 0  // closed phrases still being transcribed
    private var chain: Task<Void, Never>?  // phrase transcriptions run and type in order
    private var previewBusy = false
    private var lastPreview = Date.distantPast
    private(set) var userTyped = false
    private var started = Date()
    private var stopped = false
    private var finishTimer: Timer?

    var onFinished: ((_ text: String, _ audio: [Float], _ info: [String: Any]) -> Void)?
    var trace: ((String) -> Void)?

    init(engine: SpeechEngine, hud: HUD, cleanup: TextCleanup, finalCheck: Bool, allowField: Bool = true) {
        self.engine = engine
        self.hud = hud
        self.cleanup = cleanup
        self.finalCheck = finalCheck
        self.allowField = allowField
        self.targetApp = NSWorkspace.shared.frontmostApplication
    }

    var seconds: Double { audioQueue.sync { Double(samples.count) / 16_000 } }

    /// Audio thread.
    func append(_ chunk: [Float]) {
        audioQueue.async {
            self.samples += chunk
            let cuts = self.segmenter.feed(chunk)
            for cut in cuts where cut > self.phraseStart {
                let phrase = Array(self.samples[self.phraseStart..<cut])
                self.phraseStart = cut
                DispatchQueue.main.async { self.enqueuePhrase(phrase, nextStart: cut) }
            }
            if cuts.isEmpty {
                let open = self.samples.count - self.phraseStart
                // A guess from under a second of audio is often wrong (even another language).
                if open > 16_000 {
                    let start = self.phraseStart
                    let snapshot = Array(self.samples[start...])
                    DispatchQueue.main.async { self.maybePreview(snapshot, start: start) }
                }
            }
        }
    }

    func userPressedKey() {
        userTyped = true
    }

    // MARK: where the text goes

    /// Decided once, at the first words: the field (through YapTypeIM) when it is connected to the app
    /// that was in front when fn went down, otherwise key events.
    @MainActor
    private func decideOutput() -> Output {
        guard output == .undecided else { return output }
        if allowField, Typer.dryRunBuffer == nil, !Typer.secureInputOn, let s = FieldWriter.status(), s.active,
           s.app == targetApp?.bundleIdentifier, FieldWriter.begin()?.ok == true
        {
            output = .field
        } else {
            output = .keys
        }
        trace?("output: \(output == .field ? "in the field (input method)" : "key events")")
        return output
    }

    @MainActor
    private func showInField(_ text: String) {
        guard output == .field, !fieldLost, text != shown, canTypeHere else { return }
        let r = FieldWriter.show(text)
        if r?.ok == true {
            shown = text
            trace?("field shows \(text.debugDescription)")
        } else {
            fieldLost = true
            trace?("field lost (\(r?.committedEarly == true ? "app closed the provisional text" : "input method gone"))")
        }
    }

    // MARK: live phrases

    @MainActor
    private func enqueuePhrase(_ audio: [Float], nextStart: Int) {
        openStart = nextStart
        pendingPhrases += 1
        let previous = chain
        chain = Task { @MainActor in
            await previous?.value
            defer { self.pendingPhrases -= 1 }
            guard let t = try? await self.engine.transcribe(audio) else { return }
            self.addPhrase(self.cleanup.applyDetailed(t.text))
        }
    }

    @MainActor
    private func addPhrase(_ phrase: (text: String, endsWithSpokenMark: Bool)) {
        let text = phrase.text
        guard !text.isEmpty else { return }
        let (drop, add) = TextCleanup.join(previous: typed, next: text, keepEnd: typedEndsWithSpokenMark)
        typedEndsWithSpokenMark = phrase.endsWithSpokenMark
        if decideOutput() == .keys, canTypeHere {
            Typer.backspace(drop)
            Typer.type(add.hasPrefix(" ") && typed.isEmpty ? String(add.dropFirst()) : add)
        }
        if drop > 0 { typed.removeLast(min(drop, typed.count)) }
        typed += typed.isEmpty ? add.trimmingCharacters(in: .whitespaces) : add
        showInField(typed)
        if !stopped { hud.show(.listening(preview: output == .field ? "" : tail(typed))) }
    }

    /// The words of the phrase still being spoken, every half second.
    @MainActor
    private func maybePreview(_ audio: [Float], start: Int) {
        guard !stopped, !previewBusy, Date().timeIntervalSince(lastPreview) > 0.5 else { return }
        previewBusy = true
        lastPreview = Date()
        Task { @MainActor in
            defer { self.previewBusy = false }
            guard let t = try? await self.engine.transcribe(audio, boost: false), !self.stopped else { return }
            // Stale if a pause closed this phrase meanwhile (its real transcription is on the way).
            guard start == self.openStart, self.pendingPhrases == 0 else { return }
            let (preview, spokenEnd) = self.cleanup.applyDetailed(t.text)
            // Skip guesses in another script (the model sometimes hears Cyrillic in a short clip).
            guard !preview.isEmpty, preview.unicodeScalars.allSatisfy({ $0.isASCII || CharacterSet.latinLetters.contains($0) || !CharacterSet.letters.contains($0) }) else { return }
            if self.decideOutput() == .field {
                // Mid-sentence: leave off the end mark the model guesses (it flips between . and ?), unless you said it.
                let open = spokenEnd ? preview : preview.replacingOccurrences(of: "[.?!]+$", with: "", options: .regularExpression)
                let (drop, add) = TextCleanup.join(previous: self.typed, next: open, keepEnd: self.typedEndsWithSpokenMark)
                var text = self.typed
                if drop > 0 { text.removeLast(min(drop, text.count)) }
                text += text.isEmpty ? add.trimmingCharacters(in: .whitespaces) : add
                self.showInField(text)
            } else {
                let shown = self.typed.isEmpty ? preview : self.typed + " " + preview
                self.trace?("pill shows \(self.tail(shown).debugDescription)")
                self.hud.show(.listening(preview: self.tail(shown)))
            }
        }
    }

    private func tail(_ s: String) -> String {
        s.count > 70 ? "…" + s.suffix(70) : s
    }

    /// Only write into the app that was in front when dictation started, and never into a password field.
    private var canTypeHere: Bool {
        if Typer.dryRunBuffer != nil { return true }
        guard !Typer.secureInputOn else { return false }
        return NSWorkspace.shared.frontmostApplication?.processIdentifier == targetApp?.processIdentifier
    }

    // MARK: release

    /// fn released: transcribe what is left, then the optional whole-recording check.
    /// Call after the recorder has stopped.
    @MainActor
    func finish() {
        stopped = true
        let releasedAt = Date()
        let (rest, all) = audioQueue.sync { () -> ([Float], [Float]) in
            (Array(self.samples[self.phraseStart...]), self.samples)
        }
        // Phrases the audio queue closed just before release are already queued on the main
        // queue; hop once so they join the chain before the last phrase does.
        DispatchQueue.main.async { self.finishAfterPending(rest: rest, all: all, releasedAt: releasedAt) }
    }

    @MainActor
    private func finishAfterPending(rest: [Float], all: [Float], releasedAt: Date) {
        var elapsed = 0
        hud.show(.finishing(seconds: 0))
        finishTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            elapsed += 1
            self?.hud.show(.finishing(seconds: elapsed))
        }
        let previous = chain
        Task { @MainActor in
            await previous?.value
            if rest.count > 4_000, let t = try? await self.engine.transcribe(rest) {
                self.addPhrase(self.cleanup.applyDetailed(t.text))
            }
            var info: [String: Any] = ["live_text": self.typed, "seconds": Double(all.count) / 16_000]
            if self.finalCheck, all.count > 8_000, let whole = try? await self.engine.transcribe(all) {
                let checked = TextCleanup.joinAll([self.cleanup.apply(whole.text)])
                info["final_text"] = checked
                if self.output == .field {
                    if !checked.isEmpty { self.typed = checked }
                } else {
                    self.replaceTyped(with: checked)
                }
            }
            self.finishTimer?.invalidate()
            info["output"] = self.output == .field ? "field" : "keys"
            self.complete(info: &info, audio: all)
            info["release_to_done_ms"] = Int(Date().timeIntervalSince(releasedAt) * 1000)
            self.onFinished?(self.typed, all, info)
        }
    }

    /// Stage two in key mode: swap in the whole-recording text by fixing only the part that differs.
    @MainActor
    private func replaceTyped(with final: String) {
        guard !final.isEmpty, final != typed else { return }
        guard !userTyped, canTypeHere else { return }  // never fight the user's own edits
        let a = Array(typed), b = Array(final)
        var p = 0
        while p < a.count, p < b.count, a[p] == b[p] { p += 1 }
        Typer.backspace(a.count - p)
        Typer.type(String(b[p...]))
        typed = final
    }

    @MainActor
    private func complete(info: inout [String: Any], audio: [Float]) {
        var text = typed
        let endsSentence = text.last.map { ".!?".contains($0) } ?? false
        guard !text.isEmpty else {
            if output == .field, !shown.isEmpty { FieldWriter.clear() }
            hud.show(.problem("Didn't catch any words. Recording kept."))
            return
        }
        if output == .field {
            if endsSentence { text += " " }
            let r = canTypeHere && !fieldLost ? FieldWriter.commit(text) : nil
            if r?.ok == true {
                info["delivered"] = true
                trace?("field commits \(text.debugDescription)")
                hud.show(.done(String(format: "Done · %.1f s", Double(audio.count) / 16_000)))
            } else {
                // The app ended the provisional text early (you clicked or switched away), or the
                // input method is gone: what was showing stays, the full text goes to the clipboard.
                info["field_problem"] = fieldLost || r?.committedEarly == true ? "closed early" : "not delivered"
                Typer.copyToClipboard(typed)
                hud.show(.problem("Text copied to clipboard (the field closed before yaptype finished)"))
            }
            typed = text
            return
        }
        if canTypeHere {
            if endsSentence { Typer.type(" "); text += " " }
            info["delivered"] = Typer.dryRunBuffer == nil
            hud.show(.done(String(format: "Done · %.1f s", Double(audio.count) / 16_000)))
        } else {
            Typer.copyToClipboard(text)
            hud.show(.problem(Typer.secureInputOn
                ? "Password field: text copied to clipboard instead"
                : "You switched apps: text copied to clipboard"))
        }
        typed = text
    }

    /// fn was part of a shortcut or a stray tap: throw the recording away.
    @MainActor
    func cancel() {
        stopped = true
        chain?.cancel()
        if output == .field, !shown.isEmpty { FieldWriter.clear() }
        hud.show(.hidden)
    }

    var hasTypedAnything: Bool { !typed.isEmpty || !shown.isEmpty }
    /// The app that was in front when fn went down (where the text went).
    var target: NSRunningApplication? { targetApp }
    var duration: TimeInterval { Date().timeIntervalSince(started) }
}

private extension CharacterSet {
    /// Latin-script letters (accents included), so names like "Zoë" still pass.
    static let latinLetters: CharacterSet = {
        var set = CharacterSet()
        for range in [0x41...0x5A, 0x61...0x7A, 0xC0...0x24F, 0x1E00...0x1EFF] {
            for v in range { if let u = Unicode.Scalar(v) { set.insert(u) } }
        }
        return set
    }()
}
