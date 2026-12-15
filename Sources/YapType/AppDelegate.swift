import AppKit
import SwiftUI
import YapCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let statusLine = NSMenuItem(title: "Starting…", action: nil, keyEquivalent: "")
    private let hud = HUD()
    private let fn = FnKeyMonitor()
    private let recorder = Recorder()
    private var engine: SpeechEngine?
    private var wordList: [WordListEntry] = [] { didSet { state.wordList = wordList } }
    private var current: Dictation?
    private var finishing: Dictation?
    private var fnDownAt = Date()
    private var loadTask: Task<Void, Never>?
    private var vocabTask: Task<Void, Never>?
    private var watcher: EditWatcher?
    private let suggestions = SuggestionPanel()
    private let locator = FieldLocator()
    private var heldOffers: [Correction] = []
    private let diskQueue = DispatchQueue(label: "yaptype.recordings", qos: .utility)
    private let state = AppState.shared
    private static let showNote = Notification.Name("app.yaptype.show")

    func applicationDidFinishLaunching(_ note: Notification) {
        if handOffToRunningCopy() { return }
        YapLog.trim()
        YapLog.write("yaptype \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?") started")
        installMainMenu()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        setIcon(listening: false)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        wordList = Settings.loadWordList()

        fn.key = Settings.talkKey
        fn.onFnDown = { [weak self] in MainActor.assumeIsolated { self?.fnDown() } }
        fn.onFnUp = { [weak self] in MainActor.assumeIsolated { self?.fnUp() } }
        fn.onOtherKey = { [weak self] in MainActor.assumeIsolated { self?.otherKey() } }

        suggestions.onChoice = { [weak self] c, choice in self?.handleSuggestion(c, choice) }
        hud.placement = { [weak self] in self?.locator.context() ?? (nil, []) }
        suggestions.placement = { [weak self] in
            // The card shows after you're done with the text, maybe in another app by then: look afresh.
            let here = FieldLocator()
            here.begin(app: NSWorkspace.shared.frontmostApplication)
            var ctx = here.context()
            if let pill = self?.hud.visibleFrame { ctx.avoid.append(pill) }
            return ctx
        }
        wireState()

        DistributedNotificationCenter.default().addObserver(forName: Self.showNote, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.showMainWindow() }
        }

        state.refresh()
        YapLog.permissions(fnRunning: fn.isRunning)
        if SpeechEngine.isDownloaded(Settings.model) { loadModel() }
        if Settings.inFieldText && FieldWriter.isEnabled { FieldWriter.select() }
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        let limit = Settings.recordingLimitMB
        diskQueue.async { Recordings.enforceLimits(limitMB: limit) }
        refreshStatus()
        if state.needsSetup { showSetup() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainWindow()
        return true
    }

    /// Opening yaptype again while it runs (from Applications, Spotlight, Launchpad) shows its window
    /// instead of starting a second copy that would type everything twice.
    private func handOffToRunningCopy() -> Bool {
        let me = ProcessInfo.processInfo.processIdentifier
        func others() -> [NSRunningApplication] {
            NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
                .filter { $0.processIdentifier != me && !$0.isTerminated }
        }
        // A copy that is quitting (after "Move to Applications") gets a moment to finish.
        for _ in 0..<20 where !others().isEmpty { Thread.sleep(forTimeInterval: 0.1) }
        guard !others().isEmpty else { return false }
        DistributedNotificationCenter.default().postNotificationName(Self.showNote, object: nil, userInfo: nil, deliverImmediately: true)
        NSApp.terminate(nil)
        return true
    }

    private func tick() {
        let was = (state.keyListening, state.model)
        state.refresh()
        if was.0 != state.keyListening { YapLog.permissions(fnRunning: fn.isRunning) }
        refreshStatus()
    }

    private func wireState() {
        state.startKeyListener = { [weak self] in self?.fn.start() ?? false }
        state.downloadModel = { [weak self] in self?.loadModel() }
        state.modelChanged = { [weak self] in self?.loadModel() }
        state.wordListChanged = { [weak self] list in self?.setWordList(list) }
        state.talkKeyChanged = { [weak self] key in
            Settings.talkKey = key
            self?.fn.key = key
            self?.state.talkKey = key
            self?.state.talkKeySeenAt = nil
            self?.refreshStatus()
        }
        state.liveTextChanged = { [weak self] on in
            if on { self?.state.requestLiveText() } else { FieldWriter.turnOff(); self?.state.liveTextPending = false }
        }
        // Install the input method and ask macOS to turn it on: you confirm in System Settings, and
        // AppState.refresh notices when you did.
        state.requestLiveText = { [weak self] in
            guard let self else { return }
            if FieldWriter.isEnabled { FieldWriter.select(); state.liveText = true; return }
            do {
                if try FieldWriter.install() { state.liveText = true } else { state.liveTextPending = true }
            } catch {
                YapLog.write("live text: \(error.localizedDescription)")
                hud.show(.problem("Couldn't turn on words in the text box: \(error.localizedDescription)"))
            }
        }
    }

    // MARK: windows

    private func showMainWindow() {
        if state.needsSetup { showSetup() } else { showSettings(.general) }
    }

    private func showSetup() {
        Windows.onClose["setup"] = { [weak self] in self?.state.setupStep = nil }
        Windows.show("setup", title: "Set up yaptype") {
            SetupView(state: state) { [weak self] atLogin in self?.finishSetup(openAtLogin: atLogin) }
        }
    }

    private func finishSetup(openAtLogin: Bool) {
        Settings.setupDone = true
        if openAtLogin { Permissions.setOpensAtLogin(true) }
        Windows.close("setup")
        YapLog.write("setup finished")
        hud.show(.done("yaptype is ready. Hold \(Settings.talkKey.name) in any app and talk."))
    }

    private func showSettings(_ tab: SettingsTab) {
        Windows.close("settings")
        state.refreshUsage()
        Windows.show("settings", title: "yaptype Settings") {
            SettingsView(state: state, tab: tab) { [weak self] in
                Windows.close("settings")
                self?.showSetup()
            }
        }
    }

    @objc private func openSetup() { showSetup() }
    @objc private func openSettings() { showSettings(.general) }
    @objc private func openDictionary() { showSettings(.dictionary) }
    @objc private func openAbout() { showSettings(.about) }

    // MARK: model

    private func loadModel() {
        let model = Settings.model
        engine = nil
        loadTask?.cancel()
        let downloaded = SpeechEngine.isDownloaded(model) && SpeechEngine.vocabularyModelDownloaded
        if !downloaded {
            let needMB = Int64(model.downloadMB + 1000)
            let home = URL(fileURLWithPath: NSHomeDirectory())
            if let free = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage,
               free < needMB * 1_000_000 {
                state.model = .failed("Your Mac needs about \(String(format: "%.1f", Double(needMB) / 1000)) GB of free space for the voice model. Free some up (empty the Trash, delete old downloads), then click Try again.")
                refreshStatus()
                return
            }
        }
        state.model = downloaded ? .preparing : .downloading(0)
        refreshStatus()
        YapLog.write(downloaded ? "loading \(model.rawValue)" : "downloading \(model.rawValue)")
        @Sendable func report(_ f: Double) {
            DispatchQueue.main.async {
                let s = AppState.shared
                if case .downloading(let old) = s.model { s.model = f >= 0.999 ? .preparing : .downloading(max(old, f)) }
            }
        }
        loadTask = Task { @MainActor in
            do {
                if !SpeechEngine.vocabularyModelDownloaded {
                    try await SpeechEngine.downloadVocabularyModel { report($0 * 0.15) }
                }
                let e = try await SpeechEngine.load(model) { report(0.15 + $0 * 0.85) }
                guard !Task.isCancelled else { return }
                do { try await e.setVocabulary(Self.boostList(self.wordList)) } catch { YapLog.write("dictionary boost: \(error.localizedDescription)") }
                self.engine = e
                self.state.model = .ready
                YapLog.write("model ready")
                if Settings.setupDone && !Windows.anyOpen {
                    self.hud.show(.done("yaptype is ready. Hold \(Settings.talkKey.name) and talk."))
                }
            } catch {
                guard !Task.isCancelled else { return }
                YapLog.write("model failed: \(error.localizedDescription)")
                self.state.model = .failed(downloaded
                    ? "The voice model didn't load (\(error.localizedDescription)). Click Try again."
                    : "The download stopped (\(error.localizedDescription)). Check that your Mac is connected to the internet, then click Try again.")
            }
            self.refreshStatus()
        }
    }

    /// Which "heard as" forms get replaced every time. A single everyday word ("block" for "blog") is one
    /// you'll sometimes really mean, so it is never swapped blindly: it only nudges the recognizer toward
    /// your word, which weighs how the audio actually sounded. Forms that aren't words ("Hobswat") or are
    /// several words ("java script") are always replaced.
    static func rewriteList(_ list: [WordListEntry]) -> [WordListEntry] {
        list.map { e in
            var e = e
            e.spokenForms = e.spokenForms.filter { !isEverydayWord($0, for: e.output) }
            return e
        }
    }

    /// A lowercase dictionary word you could mean on its own ("block", "cloud", "scale"). Not: names and
    /// acronyms ("KG", "Claud"), several words, a spelling-only fix ("wifi" → "Wi-Fi"), or a filter entry
    /// whose output is in brackets, which should always replace.
    private static func isEverydayWord(_ form: String, for output: String) -> Bool {
        let letters = { (s: String) in s.lowercased().filter(\.isLetter) }
        guard !output.contains("["), letters(form) != letters(output),
              form == form.lowercased(), !form.contains(" "), form.allSatisfy(\.isLetter) else { return false }
        return SpellCheck.isKnown(form)
    }

    /// Entries with an everyday-word "heard as" form rely on the recognizer's boosting (see `rewriteList`).
    static func boostList(_ list: [WordListEntry]) -> [WordListEntry] {
        list.map { e in
            var e = e
            if rewriteList([e])[0].spokenForms.count < e.spokenForms.count { e.boost = true }
            return e
        }
    }

    // MARK: talk key

    private func fnDown() {
        state.talkKeySeenAt = Date()
        guard current == nil else { return }
        // While setup is open, holding the key before the "Try it" step only tests the key.
        if let s = state.setupStep, s != .tryIt { return }
        guard state.mic == .authorized, Permissions.accessibility else {
            YapLog.permissions(fnRunning: fn.isRunning)
            showSetup()
            return
        }
        guard let engine else {
            switch state.model {
            case .downloading(let f): hud.show(.problem("Still downloading the voice model (\(Int(f * 100))%)…"))
            case .preparing: hud.show(.loading("Getting the voice model ready…"))
            default: showSetup()
            }
            return
        }
        guard !recorder.isStarting else {
            // The last start is still waiting on macOS; another one would only queue up behind it.
            hud.show(.problem("The microphone isn't answering yet. Try again in a moment."))
            YapLog.write("mic: still waiting for macOS to start the microphone")
            return
        }
        // The microphone first: it takes about 0.2 s to hear anything, and what's said before that is lost.
        // Everything below (the word list, asking the app where its text field is) runs meanwhile; the
        // recorder holds the sound until the dictation is attached.
        let asked = Date()
        let started = WeakDictation()
        recorder.start(keyAt: fn.lastDownAt) { [weak self] error in
            MainActor.assumeIsolated {
                started.slow?.cancel()
                let ms = Int(Date().timeIntervalSince(asked) * 1000)
                if ms > 1000 { YapLog.write("mic: macOS took \(ms) ms to start the microphone") }
                guard let self, let d = started.value else { return }
                if let error {
                    YapLog.write("mic: didn't start: \(error.localizedDescription)")
                    if self.current === d { self.recorder.stop(); self.current = nil; self.setIcon(listening: false); d.cancel() }
                    self.hud.show(.problem("The microphone didn't start: \(error.localizedDescription)"))
                } else if self.current === d, ms > 1000 {
                    self.hud.show(.listening(preview: ""))
                }
            }
        }
        let d = Dictation(engine: engine, hud: hud,
                          cleanup: TextCleanup(removeFillers: Settings.removeFillers, wordList: Self.rewriteList(wordList),
                                               voiceCommands: Settings.voiceCommands, format: Settings.format),
                          finalCheck: Settings.finalCheck,
                          allowField: Settings.inFieldText && FieldWriter.isEnabled)
        d.onFinished = { [weak self, weak d] text, audio, info in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.finishing = nil
                var info = info
                info["app"] = d?.target?.localizedName ?? ""
                let dir = self.saveRecording(text: text, audio: audio, info: info)
                self.watchEdits(text: text, info: info, app: d?.target, recordingDir: dir)
            }
        }
        current = d
        started.value = d
        recorder.attach { chunk in d.append(chunk) }
        fnDownAt = fn.lastDownAt ?? Date()
        locator.begin(app: NSWorkspace.shared.frontmostApplication)
        if d.allowsField { FieldWriter.reconnectIfNeeded(for: NSWorkspace.shared.frontmostApplication) }
        hud.show(.listening(preview: ""))
        setIcon(listening: true)
        // Normally the microphone is on in a few tenths of a second. If macOS is slow, say so.
        let slow = DispatchWorkItem { [weak self, weak d] in
            guard let self, let d, self.current === d else { return }
            self.hud.show(.loading("Waiting for the microphone…"))
        }
        if recorder.isStarting {
            started.slow = slow
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, 1 - Date().timeIntervalSince(asked)), execute: slow)
        }
    }

    private func fnUp() {
        guard let d = current else { return }
        recorder.stop(keepReady: Settings.keepMicReady)
        setIcon(listening: false)
        current = nil
        let held = Date().timeIntervalSince(fnDownAt)
        if held < 0.3 && !d.hasTypedAnything {
            d.cancel()  // a tap, not a dictation
            return
        }
        d.finish()
        finishing = d
    }

    private func otherKey() {
        if let d = current {
            // fn used as a modifier (fn+arrow, fn+F5…) right after pressing it: not a dictation.
            if Date().timeIntervalSince(fnDownAt) < 0.8 && !d.hasTypedAnything {
                recorder.stop(keepReady: Settings.keepMicReady)
                current = nil
                setIcon(listening: false)
                d.cancel()
            } else {
                d.userPressedKey()
            }
        }
        finishing?.userPressedKey()
    }

    // MARK: learning from your corrections

    /// After the text lands, watch that field for words you change (see EditWatcher).
    /// A new dictation that lands ends the previous watch (fn on its own, e.g. fn+arrow while editing, doesn't).
    private func watchEdits(text: String, info: [String: Any], app: NSRunningApplication?, recordingDir: URL?) {
        let delivered = info["delivered"] as? Bool == true
        if delivered { watcher?.stop("new dictation") }
        if !heldOffers.isEmpty {
            suggestions.offer(heldOffers)
            heldOffers = []
        }
        guard Settings.learnFromEdits, delivered, let app else { return }
        let w = EditWatcher(dictated: text, app: app)
        w.recordingDir = recordingDir
        w.onDone = { [weak self, weak w] found in
            guard let self else { return }
            if let w, self.watcher === w { self.watcher = nil }
            if let w, let dir = w.recordingDir { self.saveAfterEdits(w, found, to: dir) }
            let already = w?.settledKeys ?? []
            self.offerCorrections(found.filter { !already.contains(CorrectionFilter.pairKey($0)) })
        }
        w.onSettled = { [weak self] settled in self?.offerCorrections(settled) }
        watcher = w
        w.start()
    }

    private func offerCorrections(_ found: [Correction]) {
        guard !found.isEmpty else { return }
        let filter = CorrectionFilter(isKnownWord: SpellCheck.isKnown, guesses: SpellCheck.guesses, ignored: Settings.ignoredCorrections, wordList: wordList)
        var worth: [Correction] = []
        for c in found {
            let v = filter.verdict(c)
            YapLog.write("edits: \(v.offer ? "offering" : "skipping") a changed spot, \(v.why)")
            if v.offer, worth.count < 3 { worth.append(c) }
        }
        guard !worth.isEmpty else { return }
        // Don't pop up in the middle of a dictation: wait until it's done.
        if current != nil || finishing != nil {
            heldOffers += worth
        } else {
            suggestions.offer(worth)
        }
    }

    private func handleSuggestion(_ c: Correction, _ choice: SuggestionPanel.Choice) {
        switch choice {
        case .add:
            addToWordList(c)
        case .notNow:
            YapLog.write("edits: not now")
        case .never:
            Settings.ignoredCorrections.insert(CorrectionFilter.pairKey(c))
            YapLog.write("edits: won't offer that one again")
        }
    }

    /// Add "heard" as another way of hearing "fixed": to its entry if it has one, else a new entry.
    /// Words the spelling dictionary doesn't know also get acoustic boosting.
    private func addToWordList(_ c: Correction) {
        var list = WordList.load(Settings.wordListURL)
        if list.isEmpty && FileManager.default.fileExists(atPath: Settings.wordListURL.path) && !wordList.isEmpty {
            hud.show(.problem("Couldn't read the dictionary file, so nothing was added"))
            return
        }
        if let i = list.firstIndex(where: { $0.output == c.fixed }) {
            if !list[i].spokenForms.contains(where: { $0.caseInsensitiveCompare(c.heard) == .orderedSame }) {
                list[i].spokenForms.append(c.heard)
            }
        } else {
            let unknown = c.fixed.split(separator: " ").contains { !SpellCheck.isKnown(String($0)) }
            list.append(WordListEntry(output: c.fixed, spokenForms: [c.heard], boost: unknown))
        }
        if setWordList(list) {
            YapLog.write("edits: added to the dictionary (\(list.count) entries)")
            hud.show(.done("Added “\(c.fixed)” to your dictionary"))
        }
    }

    /// Save the dictionary and give it to the recognizer (after a moment, so typing in Settings doesn't
    /// rebuild the boosting on every keystroke).
    @discardableResult
    private func setWordList(_ list: [WordListEntry]) -> Bool {
        do {
            try WordList.save(list, to: Settings.wordListURL)
        } catch {
            hud.show(.problem("Couldn't save the dictionary: \(error.localizedDescription)"))
            return false
        }
        wordList = list
        vocabTask?.cancel()
        vocabTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled, let engine = self.engine else { return }
            do { try await engine.setVocabulary(Self.boostList(self.wordList)) } catch { YapLog.write("dictionary boost: \(error.localizedDescription)") }
        }
        return true
    }

    // MARK: recordings

    /// "Keep recordings": the audio plus notes (meta.json) with the live text, the final-check text and,
    /// once you're done with it, what you changed (see saveAfterEdits). Stays on this Mac, within the
    /// limits in Recordings.
    @discardableResult
    private func saveRecording(text: String, audio: [Float], info: [String: Any]) -> URL? {
        finishing = nil
        guard Settings.saveRecordings, audio.count > 8_000 else { return nil }
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let dir = Settings.recordingsDir.appendingPathComponent(stamp, isDirectory: true)
        var meta = info
        meta["text"] = text
        meta["model"] = Settings.model.rawValue
        meta["final_check"] = Settings.finalCheck
        let limit = Settings.recordingLimitMB
        diskQueue.async {
            Recordings.save(audio: audio, meta: meta, to: dir)
            Recordings.enforceLimits(limitMB: limit)
        }
        return dir
    }

    /// Add to the recording's notes what happened to the text afterwards: the words you changed and the
    /// dictation as you left it. That is the answer key for judging yaptype later (live text vs final
    /// check, one model vs another), without anyone having to label anything.
    private func saveAfterEdits(_ w: EditWatcher, _ found: [Correction], to dir: URL) {
        let filter = CorrectionFilter(isKnownWord: SpellCheck.isKnown, guesses: SpellCheck.guesses,
                                      ignored: Settings.ignoredCorrections, wordList: wordList)
        var after: [String: Any] = [
            "watch_ended": w.endReason,
            "watched_seconds": w.watchedSeconds,
            "changed": found.map { ["heard": $0.heard, "fixed": $0.fixed, "offered": filter.worthOffering($0)] as [String: Any] },
        ]
        if let kept = w.keptText { after["kept_text"] = kept }
        diskQueue.async {
            let url = dir.appendingPathComponent("meta.json")
            guard let data = try? Data(contentsOf: url),
                  var meta = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
            meta["after_edits"] = after
            if let out = try? JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted, .sortedKeys]) {
                try? out.write(to: url)
            }
        }
    }

    // MARK: menu bar

    private func setIcon(listening: Bool) {
        let img = BrandGlyph.image(listening: listening)
        img.accessibilityDescription = listening ? "yaptype, listening" : "yaptype"
        statusItem.button?.image = img
    }

    private func refreshStatus() {
        let key = Settings.talkKey.name
        if state.mic != .authorized || !state.accessibility || !state.keyListening {
            statusLine.title = "Setup isn't finished"
        } else {
            switch state.model {
            case .missing: statusLine.title = "The voice model isn't downloaded yet"
            case .downloading(let f): statusLine.title = "Downloading the voice model… \(Int(f * 100))%"
            case .preparing: statusLine.title = "Getting the voice model ready…"
            case .failed: statusLine.title = "The voice model needs attention"
            case .ready: statusLine.title = "Ready: hold \(key) and talk"
            }
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        refreshStatus()
        menu.removeAllItems()
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        if state.needsSetup || state.model != .ready {
            menu.addItem(item(state.needsSetup ? "Finish setup…" : "Open yaptype…", state.needsSetup ? #selector(openSetup) : #selector(openSettings)))
        }
        menu.addItem(.separator())
        menu.addItem(item("Settings…", #selector(openSettings), ","))
        menu.addItem(item("Dictionary…", #selector(openDictionary)))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit yaptype", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    private func item(_ title: String, _ action: Selector, _ key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = self
        return i
    }

    /// The app menu, Edit and Window menus for while a window is open (copy and paste in the
    /// dictionary fields, ⌘W to close).
    private func installMainMenu() {
        let main = NSMenu()
        let appMenu = NSMenu()
        appMenu.addItem(item("About yaptype", #selector(openAbout)))
        appMenu.addItem(item("Settings…", #selector(openSettings), ","))
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "Hide yaptype", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"))
        appMenu.addItem(NSMenuItem(title: "Quit yaptype", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        let edit = NSMenu(title: "Edit")
        edit.addItem(NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"))
        edit.addItem(NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "Z"))
        edit.addItem(.separator())
        edit.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        edit.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        edit.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        edit.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        let window = NSMenu(title: "Window")
        window.addItem(NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        window.addItem(NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"))
        for m in [appMenu, edit, window] {
            let holder = NSMenuItem()
            holder.submenu = m
            main.addItem(holder)
        }
        NSApp.mainMenu = main
    }
}

/// The dictation a microphone start belongs to, filled in once it exists.
@MainActor private final class WeakDictation {
    weak var value: Dictation?
    var slow: DispatchWorkItem?
}
