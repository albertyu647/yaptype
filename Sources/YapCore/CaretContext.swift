import Foundation

/// The text around the caret when a dictation starts, so the dictated words fit in: a space when the
/// caret sits right after a word, a capital only at the start of a sentence, and a clean join with any
/// text right after the caret.
public struct CaretContext: Sendable, Equatable {
    /// Text before the caret (the end of it is enough).
    public var before: String
    /// Text after the caret, or nil when the field didn't say.
    public var after: String?

    public init(before: String, after: String?) {
        self.before = before
        self.after = after
    }

    /// `text` as it should go into the field here. `final`: the dictation is done, so also fit its end
    /// to what follows (while it is still being spoken, only the start is fitted).
    public func fit(_ text: String, final: Bool, isKnownWord: (String) -> Bool) -> String {
        var t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return text }

        switch startCase {
        case .upper: t = t.prefix(1).uppercased() + t.dropFirst()
        case .lower: t = Self.lowercasedFirstWord(t, isKnownWord: isKnownWord)
        case .keep: break
        }
        if needsSpaceBefore(t) { t = " " + t }

        guard final else { return t }
        if let n = after?.first {
            // Dropped into the middle of a sentence: the model's closing period doesn't belong there.
            if let m = after?.first(where: { !$0.isWhitespace }), m.isLowercase || ",.;:!?".contains(m),
               t.hasSuffix("."), !t.hasSuffix("..") { t.removeLast() }
            if n.isLetter || n.isNumber || "([{“".contains(n) { t += " " }
        } else if Self.endsSentence(t) {
            t += " "  // end of the field: ready for the next sentence
        }
        return t
    }

    private enum Case { case upper, lower, keep }

    private var startCase: Case {
        var trimmed = Substring(before.trimmingCharacters(in: .whitespaces))
        // After a quote mark, keep the model's capital (quoted speech starts with one).
        if let last = trimmed.last, "/-@#$\"“‘'".contains(last) { return .keep }
        // After an opening bracket, it depends on what came before it.
        while let last = trimmed.last, "([{".contains(last) { trimmed = trimmed.dropLast() }
        while let last = trimmed.last, last == " " || last == "\t" { trimmed = trimmed.dropLast() }
        guard let last = trimmed.last else { return .upper }  // empty field, or only spaces before the caret
        if last.isNewline { return .upper }  // a new line or list item
        if Self.endsSentence(String(trimmed)) { return .upper }
        return .lower
    }

    private func needsSpaceBefore(_ t: String) -> Bool {
        guard let last = before.last, !last.isWhitespace, let first = t.first else { return false }
        if ",.;:!?)]}…%".contains(first) { return false }
        if "([{“‘/-@#$".contains(last) { return false }
        if last == "\"" || last == "'" {
            // An opening quote (at the start or after a space) takes the words right after it.
            let prev = before.dropLast().last
            return !(prev == nil || prev!.isWhitespace)
        }
        return true
    }

    static func endsSentence(_ s: String) -> Bool {
        let core = s.trimmingCharacters(in: CharacterSet(charactersIn: "\"”’')]} "))
        return core.last.map { ".!?".contains($0) } ?? false
    }

    /// "The" → "the" mid-sentence, but not names, acronyms or "I" ("Claude", "FAQ", "I'm").
    static func lowercasedFirstWord(_ t: String, isKnownWord: (String) -> Bool) -> String {
        let word = t.prefix { $0.isLetter || $0 == "'" || $0 == "’" }
        guard let f = word.first, f.isUppercase, word.dropFirst().allSatisfy({ !$0.isUppercase }) else { return t }
        let letters = word.filter(\.isLetter)
        if letters == "I" { return t }
        if word.hasPrefix("I'") || word.hasPrefix("I’") { return t }
        guard isKnownWord(word.lowercased()) else { return t }
        return t.prefix(1).lowercased() + t.dropFirst()
    }
}
