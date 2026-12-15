import Foundation
import YapCore

/// The key you hold to talk.
enum TalkKey: String, CaseIterable, Identifiable {
    case fn, rightOption, rightCommand
    var id: String { rawValue }

    var name: String {
        switch self {
        case .fn: return "fn"
        case .rightOption: return "right Option"
        case .rightCommand: return "right Command"
        }
    }

    var longName: String {
        switch self {
        case .fn: return "fn / 🌐 (bottom-left key on Mac keyboards)"
        case .rightOption: return "Right Option ⌥"
        case .rightCommand: return "Right Command ⌘"
        }
    }
}

/// User choices, kept in UserDefaults. SwiftUI views bind to the same keys with @AppStorage.
enum Settings {
    private static let d = UserDefaults.standard

    enum Key {
        static let finalCheck = "finalCheck", model = "model", removeFillers = "removeFillers"
        static let saveRecordings = "saveRecordings", recordingLimitMB = "recordingLimitMB"
        static let inFieldText = "inFieldText", voiceCommands = "voiceCommands", learnFromEdits = "learnFromEdits"
        static let talkKey = "talkKey", setupDone = "setupDone", keepMicReady = "keepMicReady"
        static let formatAddresses = "formatAddresses", formatTimes = "formatTimes", formatNumbers = "formatNumbers", formatDates = "formatDates"
        static let formatCorrections = "formatCorrections", formatRepeats = "formatRepeats", dateStyle = "dateStyle"
    }

    /// Smart formatting: each kind has its own switch, all on unless turned off.
    static var format: FormatOptions {
        var o = FormatOptions()
        func on(_ k: String) -> Bool { d.object(forKey: k) as? Bool ?? true }
        o.addresses = on(Key.formatAddresses)
        o.times = on(Key.formatTimes)
        o.numbers = on(Key.formatNumbers)
        o.dates = on(Key.formatDates)
        o.corrections = on(Key.formatCorrections)
        o.repeats = on(Key.formatRepeats)
        o.dateStyle = DateStyle(rawValue: d.string(forKey: Key.dateStyle) ?? "") ?? .monthDay
        return o
    }

    /// true: after you let go, the whole recording is transcribed again in one pass and any
    /// differences replace the live text (stage two). false: the live text is final.
    static var finalCheck: Bool {
        get { d.object(forKey: Key.finalCheck) as? Bool ?? true }
        set { d.set(newValue, forKey: Key.finalCheck) }
    }

    static var model: ModelChoice {
        get { ModelChoice(rawValue: d.string(forKey: Key.model) ?? "") ?? .parakeetUltra }
        set { d.set(newValue.rawValue, forKey: Key.model) }
    }

    static var removeFillers: Bool {
        get { d.object(forKey: Key.removeFillers) as? Bool ?? true }
        set { d.set(newValue, forKey: Key.removeFillers) }
    }

    /// Off unless you turn it on: months of everything you said shouldn't pile up on disk by default.
    static var saveRecordings: Bool {
        get { d.object(forKey: Key.saveRecordings) as? Bool ?? false }
        set { d.set(newValue, forKey: Key.saveRecordings) }
    }

    /// Most audio the recordings folder may hold; the oldest audio goes first past this.
    static var recordingLimitMB: Int {
        get { d.object(forKey: Key.recordingLimitMB) as? Int ?? 1000 }
        set { d.set(newValue, forKey: Key.recordingLimitMB) }
    }

    /// true: words appear in the field itself while you talk (through YapTypeIM, yaptype's input method).
    static var inFieldText: Bool {
        get { d.object(forKey: Key.inFieldText) as? Bool ?? true }
        set { d.set(newValue, forKey: Key.inFieldText) }
    }

    /// true: spoken punctuation turns into marks ("question mark" → "?").
    static var voiceCommands: Bool {
        get { d.object(forKey: Key.voiceCommands) as? Bool ?? true }
        set { d.set(newValue, forKey: Key.voiceCommands) }
    }

    /// true: after a dictation, notice words you change in it and offer to add them to the dictionary.
    static var learnFromEdits: Bool {
        get { d.object(forKey: Key.learnFromEdits) as? Bool ?? true }
        set { d.set(newValue, forKey: Key.learnFromEdits) }
    }

    /// Seconds the microphone stays on after a dictation, so the next one starts at once (0: off).
    static var keepMicReady: TimeInterval {
        get { d.object(forKey: Key.keepMicReady) as? Double ?? 30 }
        set { d.set(newValue, forKey: Key.keepMicReady) }
    }

    static var talkKey: TalkKey {
        get { TalkKey(rawValue: d.string(forKey: Key.talkKey) ?? "") ?? .fn }
        set { d.set(newValue.rawValue, forKey: Key.talkKey) }
    }

    /// The setup window was finished once (it still comes back if a permission or the model goes missing).
    static var setupDone: Bool {
        get { d.bool(forKey: Key.setupDone) }
        set { d.set(newValue, forKey: Key.setupDone) }
    }

    /// Corrections you said never to offer again ("heard→fixed", lowercased).
    static var ignoredCorrections: Set<String> {
        get { Set(d.stringArray(forKey: "ignoredCorrections") ?? []) }
        set { d.set(Array(newValue).sorted(), forKey: "ignoredCorrections") }
    }

    static var supportDir: URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("yaptype", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static var recordingsDir: URL {
        let url = supportDir.appendingPathComponent("Recordings", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static var wordListURL: URL { supportDir.appendingPathComponent("dictionary.json") }

    /// The dictionary, started from a short list of words most people say (see StarterDictionary).
    static func loadWordList() -> [WordListEntry] {
        if !FileManager.default.fileExists(atPath: wordListURL.path) {
            try? WordList.save(StarterDictionary.entries, to: wordListURL)
        }
        return WordList.load(wordListURL)
    }
}

/// What a new dictionary starts with: product names speech models usually split or misspell.
/// Only spellings nobody means otherwise go under "heard as" ("chat GPT", never "cloud"):
/// those are replaced every time. The rest rely on acoustic boosting, which only steps in when the
/// audio really sounds like the word.
enum StarterDictionary {
    static let entries: [WordListEntry] = [
        WordListEntry(output: "Claude", spokenForms: ["Claud"]),
        WordListEntry(output: "ChatGPT", spokenForms: ["chat GPT", "chat G P T", "chat GBT"]),
        WordListEntry(output: "OpenAI", spokenForms: ["open AI", "open A I"]),
        WordListEntry(output: "Anthropic", spokenForms: []),
        WordListEntry(output: "Gemini", spokenForms: []),
        WordListEntry(output: "GitHub", spokenForms: ["git hub", "get hub"]),
        WordListEntry(output: "macOS", spokenForms: ["Mac OS", "Mac O S"]),
        WordListEntry(output: "iPhone", spokenForms: ["I phone"]),
        WordListEntry(output: "iPad", spokenForms: ["I pad"]),
        WordListEntry(output: "AirPods", spokenForms: ["air pods"]),
        WordListEntry(output: "FaceTime", spokenForms: ["face time"]),
        WordListEntry(output: "YouTube", spokenForms: ["you tube"]),
        WordListEntry(output: "LinkedIn", spokenForms: ["linked in"]),
        WordListEntry(output: "WhatsApp", spokenForms: ["whats app", "what's app"]),
        WordListEntry(output: "Gmail", spokenForms: ["G mail", "gee mail"]),
        WordListEntry(output: "PowerPoint", spokenForms: ["power point"]),
        WordListEntry(output: "JavaScript", spokenForms: ["java script"]),
        WordListEntry(output: "TypeScript", spokenForms: ["type script"]),
        WordListEntry(output: "Wi-Fi", spokenForms: ["wifi", "wi fi"]),
        WordListEntry(output: "Figma", spokenForms: []),
        // Not "Slack" or "Notion": boosting could capitalize the everyday words too.
    ]
}
