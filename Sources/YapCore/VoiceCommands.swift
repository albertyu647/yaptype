import Foundation

/// Spoken punctuation: "is it ready question mark" → "Is it ready?".
///
/// The speech model writes the command as words and guesses its own punctuation around them
/// ("Is it ready? Question mark I think…", "doing? Period. See you…"), so a command replaces the
/// mark the model guessed before it and drops whatever it put after the command words.
///
/// Talking *about* punctuation keeps the words: a command right after "the", "a", "that", "like",
/// "and"… ("add a comma", "do you see that question mark", "things like exclamation mark") stays as
/// typed, and "period" also stays when it's a noun ("the trial period", "a 30-day period", "period of time").
public enum VoiceCommands {
    enum Kind { case endsSentence, pause, openQuote, closeQuote }

    struct Command {
        let words: [String]
        let mark: String
        let kind: Kind
    }

    static let commands: [Command] = [
        Command(words: ["question", "mark"], mark: "?", kind: .endsSentence),
        Command(words: ["exclamation", "mark"], mark: "!", kind: .endsSentence),
        Command(words: ["exclamation", "point"], mark: "!", kind: .endsSentence),
        Command(words: ["full", "stop"], mark: ".", kind: .endsSentence),
        Command(words: ["period"], mark: ".", kind: .endsSentence),
        Command(words: ["comma"], mark: ",", kind: .pause),
        Command(words: ["coma"], mark: ",", kind: .pause),
        Command(words: ["semicolon"], mark: ";", kind: .pause),
        Command(words: ["semi-colon"], mark: ";", kind: .pause),
        Command(words: ["semi", "colon"], mark: ";", kind: .pause),
        Command(words: ["colon"], mark: ":", kind: .pause),
        Command(words: ["dot", "dot", "dot"], mark: "...", kind: .pause),
        Command(words: ["ellipsis"], mark: "...", kind: .pause),
        Command(words: ["open", "quote"], mark: "\"", kind: .openQuote),
        Command(words: ["begin", "quote"], mark: "\"", kind: .openQuote),
        Command(words: ["close", "quote"], mark: "\"", kind: .closeQuote),
        Command(words: ["end", "quote"], mark: "\"", kind: .closeQuote),
        Command(words: ["unquote"], mark: "\"", kind: .closeQuote),
    ].sorted { $0.words.count > $1.words.count }  // longest first: "semi colon" before "colon"

    /// Words that, right before a punctuation name, mean you're talking about the mark itself.
    static let talkingAbout: Set<String> = [
        "a", "an", "the", "this", "that", "these", "those", "like", "and", "or", "say", "says", "said", "saying",
        "called", "word", "of", "with", "without", "use", "using", "add", "put", "type", "insert", "remove", "delete",
        "no", "any", "each", "every", "one", "extra", "another", "your", "my", "his", "her", "their", "our", "its",
        "missing", "single", "double", "big", "little",
    ]

    /// Words before "period" that make it a span of time, not a full stop.
    static let periodNouns: Set<String> = [
        "trial", "grace", "time", "waiting", "billing", "notice", "probation", "honeymoon", "free", "test", "testing",
        "pay", "payment", "reporting", "holding", "hold", "rest", "study", "review", "lock", "lockout", "warranty",
        "contract", "transition", "cooling", "sample", "same", "given", "short", "long", "initial", "whole", "entire",
        "specific", "certain", "fiscal", "accounting", "school", "class", "first", "second", "third", "last", "next",
        "previous", "current", "dry", "quiet", "busy", "peak", "incubation", "recovery", "sprint", "evaluation",
        "observation", "retention", "settlement", "vesting", "cliff", "lookback", "rolling", "trading", "measurement",
        "reference", "base", "baseline", "cooldown", "election", "comment", "adjustment", "renewal",
    ]

    static let trailingMarks = CharacterSet(charactersIn: ".,;:!?")

    static func key(_ token: Substring) -> String {
        token.trimmingCharacters(in: CharacterSet.punctuationCharacters.subtracting(CharacterSet(charactersIn: "-")))
            .lowercased()
    }

    /// Apply the commands. `endsWithMark`: the text ends with a mark you spoke (so joining the next
    /// phrase must keep it). A text that starts with a spoken mark begins with it, unspaced ("? Then…"),
    /// for the previous phrase to absorb.
    public static func apply(_ text: String) -> (text: String, endsWithMark: Bool) {
        let toks = text.split(whereSeparator: { $0.isWhitespace })
        guard !toks.isEmpty else { return (text, false) }
        let keys = toks.map(key)
        var out: [String] = []
        var capitalizeNext = false, lowercaseNext = false, openQuote = false, endsWithMark = false
        var i = 0
        while i < toks.count {
            if let cmd = commands.first(where: { matches($0, keys, i) }), allowed(cmd, toks, keys, i) {
                switch cmd.kind {
                case .openQuote:
                    openQuote = true
                case .closeQuote:
                    if out.isEmpty { out.append(cmd.mark) } else { out[out.count - 1] += cmd.mark }
                case .endsSentence, .pause:
                    if out.isEmpty {
                        out.append(cmd.mark)
                    } else {
                        // Replace the mark the model guessed before the command.
                        var prev = out[out.count - 1]
                        while let last = prev.unicodeScalars.last, trailingMarks.contains(last), !prev.hasSuffix("...") {
                            prev.removeLast()
                        }
                        out[out.count - 1] = prev + cmd.mark
                    }
                }
                capitalizeNext = cmd.kind == .endsSentence
                lowercaseNext = cmd.kind == .pause
                i += cmd.words.count
                endsWithMark = i == toks.count && cmd.kind != .openQuote
                continue
            }
            var t = String(toks[i])
            if capitalizeNext {
                t = capitalizeFirst(t)
            } else if lowercaseNext, TextCleanup.commonStarters.contains(keys[i]), t.first?.isUppercase == true, t != "I", !t.hasPrefix("I'") {
                // The model capitalized after the sentence break it guessed; after a comma it's mid-sentence.
                t = t.prefix(1).lowercased() + t.dropFirst()
            }
            if openQuote { t = "\"" + t; openQuote = false }
            capitalizeNext = false
            lowercaseNext = false
            endsWithMark = false
            out.append(t)
            i += 1
        }
        return (out.joined(separator: " "), endsWithMark)
    }

    static func matches(_ c: Command, _ keys: [String], _ i: Int) -> Bool {
        guard i + c.words.count <= keys.count else { return false }
        for (k, w) in c.words.enumerated() where keys[i + k] != w { return false }
        return true
    }

    static func allowed(_ c: Command, _ toks: [Substring], _ keys: [String], _ i: Int) -> Bool {
        // A mark the model put right before the command means a break: it's a command whatever came before.
        let prevBroken = i == 0 || toks[i - 1].unicodeScalars.last.map { trailingMarks.contains($0) } == true
        if !prevBroken, talkingAbout.contains(keys[i - 1]) {
            // "He said open quote…" is how quotes get dictated.
            let quote = c.kind == .openQuote || c.kind == .closeQuote
            if !(quote && ["say", "says", "said", "saying"].contains(keys[i - 1])) { return false }
        }
        if c.words == ["period"] {
            if i + 1 < keys.count, keys[i + 1] == "of" { return false }
            if !prevBroken {
                let prev = keys[i - 1]
                if periodNouns.contains(prev) || prev.contains(where: \.isNumber) || prev.contains("-") { return false }
            }
        }
        // "colon cancer", "colon health": the body part.
        if c.words == ["colon"], !prevBroken, i + 1 < keys.count, keys[i + 1] == "cancer" || keys[i + 1] == "health" { return false }
        return true
    }

    static func capitalizeFirst(_ s: String) -> String {
        guard let idx = s.firstIndex(where: \.isLetter) else { return s }
        return s.replacingCharacters(in: idx...idx, with: s[idx].uppercased())
    }
}
