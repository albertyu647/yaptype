import Foundation

/// One word-list entry: what to write, and what the recognizer tends to write instead.
public struct WordListEntry: Codable, Sendable, Equatable {
    /// The text to output ("Kubernetes", "ChatGPT", "[redacted]").
    public var output: String
    /// Mishearings to replace with `output` (whole words, any case).
    public var spokenForms: [String]
    /// Whether to also use acoustic boosting for this term (names and jargon, not filters).
    public var boost: Bool

    public init(output: String, spokenForms: [String], boost: Bool = true) {
        self.output = output
        self.spokenForms = spokenForms
        self.boost = boost
    }
}

public enum WordList {
    public static func load(_ url: URL) -> [WordListEntry] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([WordListEntry].self, from: data)) ?? []
    }

    public static func save(_ entries: [WordListEntry], to url: URL) throws {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(entries).write(to: url)
    }
}

/// Light, predictable cleanup. No language model: nothing gets reworded.
public struct TextCleanup: Sendable {
    public var removeFillers = true
    public var wordList: [WordListEntry] = []
    /// Spoken punctuation ("question mark" → "?"), see VoiceCommands.
    public var voiceCommands = true
    /// Emails, web addresses, times, dates, self-corrections and repeated words (see SmartFormat).
    public var format: FormatOptions

    public init(removeFillers: Bool = true, wordList: [WordListEntry] = [], voiceCommands: Bool = true,
                format: FormatOptions = .off) {
        self.removeFillers = removeFillers
        self.wordList = wordList
        self.voiceCommands = voiceCommands
        self.format = format
    }

    static let fillerPattern = try! NSRegularExpression(
        pattern: #"(?i)(^|[\s,.;:!?])(?:uh+|um+|uhm+|erm+|hmm+|mm+(?:-?h?m+)*)(?:[,.;:!?]+)?(?=\s|$)"#)

    /// Clean one phrase's text.
    public func apply(_ input: String) -> String { applyDetailed(input).text }

    /// Clean one phrase's text, and say whether it ends with punctuation you spoke (which joining the
    /// next phrase must keep).
    public func applyDetailed(_ input: String) -> (text: String, endsWithSpokenMark: Bool) {
        var s = input
        if removeFillers {
            let r = NSRange(s.startIndex..., in: s)
            s = Self.fillerPattern.stringByReplacingMatches(in: s, range: r, withTemplate: "$1")
            // Tidy what the removal leaves behind: doubled spaces, ", ," and a leading comma.
            s = s.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
            s = s.replacingOccurrences(of: #"\s+([,.;:!?])"#, with: "$1", options: .regularExpression)
            s = s.replacingOccurrences(of: #"([,;:])\s*([,.;:!?])"#, with: "$2", options: .regularExpression)
            s = s.replacingOccurrences(of: #"^[\s,;:]+"#, with: "", options: .regularExpression)
        }
        // A phrase that was only fillers ends up as stray punctuation.
        if s.range(of: #"^[\p{P}\s]*$"#, options: .regularExpression) != nil { return ("", false) }
        var endsWithMark = false
        if voiceCommands {
            (s, endsWithMark) = VoiceCommands.apply(s)
        }
        for entry in wordList {
            for form in entry.spokenForms where !form.isEmpty {
                let escaped = NSRegularExpression.escapedPattern(for: form)
                let pattern = #"(?i)(?<![\p{L}\p{N}])"# + escaped + #"(?![\p{L}\p{N}])"#
                if let re = try? NSRegularExpression(pattern: pattern) {
                    let r = NSRange(s.startIndex..., in: s)
                    s = re.stringByReplacingMatches(
                        in: s, range: r, withTemplate: NSRegularExpression.escapedTemplate(for: entry.output))
                }
            }
        }
        if format != .off { s = SmartFormat(format).apply(s) }
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return (s, endsWithMark)
    }

    static let continuationWords: Set<String> = [
        "and", "but", "or", "so", "because", "cause", "which", "that", "to", "with", "for", "of", "in", "on",
        "at", "if", "then", "when", "where", "who", "like", "than", "as", "from", "into", "about", "is", "are",
        "was", "were", "it", "the", "a", "an", "my", "your", "our", "their", "this", "these", "those",
    ]

    /// Words that, capitalized at the start of a phrase, are almost always just the recognizer
    /// starting a new chunk, not a proper noun.
    static let commonStarters: Set<String> = continuationWords.union([
        "we", "you", "he", "she", "they", "there", "here", "now", "also", "just", "not", "no", "yes", "yeah",
        "okay", "ok", "can", "could", "would", "should", "will", "do", "does", "did", "have", "has", "had",
        "be", "been", "what", "how", "why", "until", "after", "before", "while", "since", "maybe", "even",
        "still", "only", "all", "some", "any", "each", "every", "more", "most", "other", "make", "let", "see",
    ])

    /// Join a new phrase onto what has already been written, undoing what a pause makes the
    /// recognizer do mid-sentence: a period or question mark at the pause, and a capital letter
    /// after it. The recognizer's own casing is the main signal: a phrase it starts in lowercase
    /// continues the sentence.
    /// Returns (characters to remove from the end of `previous`, text to append).
    /// `keepEnd`: `previous` ends with punctuation you spoke, so it stays (and sets the next word's case).
    public static func join(previous: String, next: String, keepEnd: Bool = false) -> (dropLast: Int, append: String) {
        guard !next.isEmpty else { return (0, "") }
        guard !previous.isEmpty else { return (0, next) }
        // The phrase starts with punctuation you spoke after a pause ("…is it ready" / "question mark"):
        // it replaces the mark the model guessed at the pause and attaches without a space.
        if let f = next.unicodeScalars.first, ".,;:!?".unicodeScalars.contains(f) {
            var drop = 0
            if !keepEnd {
                for ch in previous.reversed() {
                    guard ".,;:!?".contains(ch), !previous.hasSuffix("...") else { break }
                    drop += 1
                }
            }
            return (drop, next)
        }
        if keepEnd {
            let endsSentence = previous.hasSuffix(".") || previous.hasSuffix("?") || previous.hasSuffix("!")
            var nextText = next
            if endsSentence, let idx = nextText.firstIndex(where: \.isLetter) {
                nextText.replaceSubrange(idx...idx, with: nextText[idx].uppercased())
            } else if !endsSentence, commonStarters.contains(next.split(separator: " ").first.map { String($0).lowercased() } ?? ""),
                      !next.hasPrefix("I ") && !next.hasPrefix("I'") {
                nextText = nextText.prefix(1).lowercased() + nextText.dropFirst()
            }
            return (0, " " + nextText)
        }
        var nextText = next
        var drop = 0
        let first = next.split(separator: " ").first.map(String.init) ?? ""
        let firstWord = first.lowercased().trimmingCharacters(in: .punctuationCharacters)
        let startsLower = next.first?.isLowercase ?? false
        let prevEndsSentence = previous.hasSuffix(".") || previous.hasSuffix("?") || previous.hasSuffix("!")
        if prevEndsSentence, !previous.hasSuffix("..") {
            let continues = startsLower || (previous.hasSuffix(".") && continuationWords.contains(firstWord))
            if continues {
                drop = 1
                if !startsLower, !isAcronymStart(nextText), first != "I", !first.hasPrefix("I'") {
                    nextText = nextText.prefix(1).lowercased() + nextText.dropFirst()
                }
            }
        } else if !startsLower, commonStarters.contains(firstWord), first != "I", !first.hasPrefix("I'"),
            !isAcronymStart(nextText)
        {
            // No sentence end before it, so the capital is only the start of a new chunk.
            nextText = nextText.prefix(1).lowercased() + nextText.dropFirst()
        }
        return (drop, " " + nextText)
    }

    private static func isAcronymStart(_ s: String) -> Bool {
        let word = s.split(separator: " ").first ?? ""
        return word.count > 1 && word.allSatisfy { $0.isUppercase || !$0.isLetter }
    }

    /// The whole dictation as one string, built the same way the live typing builds it.
    public static func joinAll(_ phrases: [String]) -> String {
        var out = ""
        for p in phrases where !p.isEmpty {
            let (drop, add) = join(previous: out, next: p)
            if drop > 0 { out.removeLast(drop) }
            out += add
        }
        if let f = out.first, f.isLowercase { out = f.uppercased() + out.dropFirst() }
        return out
    }
}
