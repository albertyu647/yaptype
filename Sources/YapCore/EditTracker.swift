import Foundation

/// A word yaptype wrote that you changed afterwards: "Dorvro" → "Darvaro".
public struct Correction: Equatable, Sendable {
    public var heard: String
    public var fixed: String
    /// Where `heard` sits in the dictated text, in words.
    public var words: Range<Int>
    /// The fixed text starts a sentence (so a capital letter there means nothing).
    public var startsSentence: Bool

    public init(heard: String, fixed: String, words: Range<Int>, startsSentence: Bool) {
        self.heard = heard
        self.fixed = fixed
        self.words = words
        self.startsSentence = startsSentence
    }
}

/// Follows what happens to one dictation's text in the field after yaptype wrote it, and finds the
/// words you replaced. It only ever compares against the dictated words: text you type before or
/// after them, and edits anywhere else in the field, are ignored.
///
/// Feed it views of the field as they come (the whole field, or a stretch around the caret, which is
/// all Chrome and Electron apps give). Each view is lined up word by word with the dictated text; a
/// run of 1–3 dictated words replaced by 1–3 other words, with unchanged dictated words around it,
/// is a candidate. The latest view of each spot wins, so half-typed words get replaced as you type.
public struct EditTracker {
    struct Token {
        let raw: String
        let key: String  // lowercased, without leading/trailing punctuation
    }

    let dictated: [Token]
    /// Latest state per dictated word range.
    private var found: [Range<Int>: Correction] = [:]
    public private(set) var views = 0
    public private(set) var lastOverlap = 0
    /// The dictated stretch as it last stood, edits included (from the last view that showed all of it).
    public private(set) var latestText: String?

    public init(dictated: String) {
        self.dictated = Self.tokenize(dictated)
    }

    public var wordCount: Int { dictated.count }
    public var corrections: [Correction] { found.values.sorted { $0.words.lowerBound < $1.words.lowerBound } }

    static func tokenize(_ s: String) -> [Token] {
        s.split(whereSeparator: { $0.isWhitespace }).map { raw in
            let r = String(raw)
            return Token(raw: r, key: trimPunctuation(r).lowercased())
        }
    }

    static let edgePunctuation = CharacterSet.punctuationCharacters.union(.symbols)

    static func trimPunctuation(_ s: String) -> String {
        s.trimmingCharacters(in: edgePunctuation)
    }

    /// How many dictated words a view lines up with, without recording anything.
    public func overlap(_ text: String) -> Int {
        let pairs = Self.lcs(dictated.map(\.key), Self.tokenize(text).map(\.key))
        return pairs.count >= min(3, max(1, (dictated.count + 1) / 2)) ? pairs.count : 0
    }

    /// Look at one view of the field. `cutStart`/`cutEnd`: the view begins or ends mid-field (its edge
    /// word may be cut in half). Returns how many dictated words it lined up with (0: none of the
    /// dictated text is in this view).
    @discardableResult
    public mutating func observe(_ text: String, cutStart: Bool = false, cutEnd: Bool = false) -> Int {
        views += 1
        var view = Self.tokenize(text)
        if cutStart, !view.isEmpty, !(text.first?.isWhitespace ?? true) { view.removeFirst() }
        if cutEnd, !view.isEmpty, !(text.last?.isWhitespace ?? true) { view.removeLast() }
        let pairs = Self.lcs(dictated.map(\.key), view.map(\.key))
        lastOverlap = pairs.count
        let n = dictated.count
        // Enough of the dictation must be here to trust the line-up.
        guard !pairs.isEmpty, pairs.count >= min(3, max(1, (n + 1) / 2)) else { return 0 }

        // The whole dictation is in this view: remember it as it stands now.
        let jStart = pairs.first!.1 - pairs.first!.0, jEnd = pairs.last!.1 + (n - 1 - pairs.last!.0)
        if jStart >= 0, jEnd < view.count, jStart <= jEnd {
            latestText = view[jStart...jEnd].map(\.raw).joined(separator: " ")
        }

        var fresh: [Correction] = []
        // Same word, different capitals ("claude" → "Claude"): a candidate of its own.
        for (i, j) in pairs where Self.trimPunctuation(dictated[i].raw) != Self.trimPunctuation(view[j].raw) {
            fresh.append(Correction(heard: Self.trimPunctuation(dictated[i].raw), fixed: Self.trimPunctuation(view[j].raw),
                                    words: i..<(i + 1), startsSentence: Self.startsSentence(view, j)))
        }
        // Gaps between lined-up words.
        let anchors = [(-1, -1)] + pairs + [(n, view.count)]
        for k in 0..<(anchors.count - 1) {
            let (pi, pj) = anchors[k], (ni, nj) = anchors[k + 1]
            let old = (pi + 1)..<ni, new = (pj + 1)..<nj
            guard !old.isEmpty, !new.isEmpty else { continue }  // pure insertions and deletions
            let leading = k == 0, trailing = k == anchors.count - 2
            if let c = bestReplacement(old: old, new: new, view: view, leading: leading, trailing: trailing) {
                fresh.append(c)
            }
        }

        // This view covers the dictated words from its first to its last lined-up word, plus about
        // as many words past each end as it shows there. Within that, it is the latest word on what changed.
        let lo = pairs.first!.0, hi = pairs.last!.0
        let coverLo = max(0, lo - pairs.first!.1)
        let coverHi = min(n - 1, hi + (view.count - 1 - pairs.last!.1))
        for key in found.keys where key.lowerBound >= coverLo && key.upperBound - 1 <= coverHi {
            found[key] = nil
        }
        for c in fresh {
            // Drop older entries that overlap this one.
            for key in found.keys where key.overlaps(c.words) { found[key] = nil }
            found[c.words] = c
        }
        return pairs.count
    }

    /// The most likely replacement inside one gap. A gap at the start or end can hold text typed
    /// before or after the dictation too, so only the part next to the lined-up words is tried there.
    private func bestReplacement(old: Range<Int>, new: Range<Int>, view: [Token], leading: Bool, trailing: Bool) -> Correction? {
        var best: (score: Double, o: Range<Int>, n: Range<Int>)?
        func consider(_ o: Range<Int>, _ nw: Range<Int>) {
            let heard = o.map { dictated[$0].raw }.joined(separator: " ")
            let fixed = nw.map { view[$0].raw }.joined(separator: " ")
            let s = Similarity.score(Self.trimPunctuation(heard), Self.trimPunctuation(fixed))
            if s > (best?.score ?? -1) { best = (s, o, nw) }
        }
        if leading && trailing { return nil }
        if !leading && !trailing {
            guard old.count <= 3, new.count <= 3 else { return nil }  // a rewrite, not a misheard word
            consider(old, new)
        } else if leading {
            // Ends at the first lined-up word: try the last 1–3 words on each side.
            for a in 1...min(3, old.count) {
                for b in 1...min(3, new.count) { consider((old.upperBound - a)..<old.upperBound, (new.upperBound - b)..<new.upperBound) }
            }
        } else {
            for a in 1...min(3, old.count) {
                for b in 1...min(3, new.count) { consider(old.lowerBound..<(old.lowerBound + a), new.lowerBound..<(new.lowerBound + b)) }
            }
        }
        guard let b = best, b.score >= Similarity.threshold else { return nil }
        let heard = Self.trimPunctuation(b.o.map { dictated[$0].raw }.joined(separator: " "))
        let fixed = Self.trimPunctuation(b.n.map { view[$0].raw }.joined(separator: " "))
        guard heard != fixed, !heard.isEmpty, !fixed.isEmpty else { return nil }
        return Correction(heard: heard, fixed: fixed, words: b.o, startsSentence: Self.startsSentence(view, b.n.lowerBound))
    }

    static func startsSentence(_ view: [Token], _ j: Int) -> Bool {
        guard j > 0 else { return true }
        let prev = view[j - 1].raw
        return prev.hasSuffix(".") || prev.hasSuffix("?") || prev.hasSuffix("!") || prev.hasSuffix(":")
    }

    /// Longest common subsequence of two word lists, as matched index pairs.
    static func lcs(_ a: [String], _ b: [String]) -> [(Int, Int)] {
        let n = a.count, m = b.count
        guard n > 0, m > 0 else { return [] }
        var dp = [Int32](repeating: 0, count: (n + 1) * (m + 1))
        let w = m + 1
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                dp[i * w + j] = a[i] == b[j] ? dp[(i + 1) * w + j + 1] + 1 : max(dp[(i + 1) * w + j], dp[i * w + j + 1])
            }
        }
        var out: [(Int, Int)] = []
        var i = 0, j = 0
        while i < n, j < m {
            if a[i] == b[j] {
                out.append((i, j)); i += 1; j += 1
            } else if dp[(i + 1) * w + j] >= dp[i * w + j + 1] {
                i += 1
            } else {
                j += 1
            }
        }
        return out
    }
}

/// How alike two spellings are, as letters and as rough sounds (0…1).
public enum Similarity {
    public static let threshold = 0.45

    public static func score(_ a: String, _ b: String) -> Double {
        let la = letters(a), lb = letters(b)
        guard !la.isEmpty, !lb.isEmpty else { return 0 }
        let spelling = ratio(la, lb)
        let sound = ratio(soundKey(la), soundKey(lb))
        // Sound alone is too loose for short keys, so it needs some shared spelling too.
        return max(spelling, spelling >= 0.2 ? sound * 0.9 : 0)
    }

    static func letters(_ s: String) -> [Character] {
        s.lowercased().filter { $0.isLetter || $0.isNumber }.map { $0 }
    }

    /// Consonant classes (Soundex groups), vowels dropped after the first letter, repeats merged.
    static func soundKey(_ s: [Character]) -> [Character] {
        func cls(_ c: Character) -> Character? {
            switch c {
            case "b", "f", "p", "v": return "1"
            case "c", "g", "j", "k", "q", "s", "x", "z": return "2"
            case "d", "t": return "3"
            case "l": return "4"
            case "m", "n": return "5"
            case "r": return "6"
            default: return c.isNumber ? c : nil
            }
        }
        var out: [Character] = []
        for (i, c) in s.enumerated() {
            if i == 0, cls(c) == nil { out.append(c); continue }
            guard let k = cls(c) else { continue }
            if out.last != k { out.append(k) }
        }
        return out
    }

    static func ratio(_ a: [Character], _ b: [Character]) -> Double {
        let m = max(a.count, b.count)
        guard m > 0 else { return 1 }
        return 1 - Double(levenshtein(a, b)) / Double(m)
    }

    static func levenshtein(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0...b.count), cur = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            cur[0] = i
            for j in 1...b.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            swap(&prev, &cur)
        }
        return prev[b.count]
    }
}

/// Which corrections are worth offering for the word list. Swaps between ordinary lowercase words
/// ("their" → "there", "a" → "the") are wording, not misheard terms, so they are left alone.
public struct CorrectionFilter {
    /// Whether a word is in the spelling dictionary.
    public var isKnownWord: (String) -> Bool
    /// The spelling dictionary's suggestions for a word it doesn't know.
    public var guesses: (String) -> [String]
    /// Pairs you said never to offer again ("heard→fixed", lowercased).
    public var ignored: Set<String> = []
    public var wordList: [WordListEntry] = []

    public init(isKnownWord: @escaping (String) -> Bool, guesses: @escaping (String) -> [String] = { _ in [] },
                ignored: Set<String> = [], wordList: [WordListEntry] = []) {
        self.isKnownWord = isKnownWord
        self.guesses = guesses
        self.ignored = ignored
        self.wordList = wordList
    }

    public static func pairKey(_ c: Correction) -> String { c.heard.lowercased() + "→" + c.fixed.lowercased() }

    public func worthOffering(_ c: Correction) -> Bool { verdict(c).offer }

    /// Whether to offer a correction, and in a few words why (never the words themselves, so it can be logged).
    public func verdict(_ c: Correction) -> (offer: Bool, why: String) {
        let heard = c.heard, fixed = c.fixed
        let shape = "\(heard.split(separator: " ").count) word(s) → \(fixed.split(separator: " ").count)"
        func no(_ why: String) -> (Bool, String) { (false, "\(shape): \(why)") }
        guard !heard.contains("["), !fixed.contains("[") else { return no("the filter word") }
        guard fixed.filter(\.isLetter).count >= 2 else { return no("too short") }
        guard heard.count <= 40, fixed.count <= 40 else { return no("too long") }
        guard !ignored.contains(Self.pairKey(c)) else { return no("you said don't ask again") }
        if wordList.contains(where: { $0.output == fixed && $0.spokenForms.contains { $0.caseInsensitiveCompare(heard) == .orderedSame } }) {
            return no("already in the word list")
        }
        // Changing what the word list itself wrote is a word-list edit, not a new mishearing.
        if wordList.contains(where: { $0.output.caseInsensitiveCompare(heard) == .orderedSame }) { return no("the word list wrote that word") }
        let caseOnly = heard.caseInsensitiveCompare(fixed) == .orderedSame
        let similarity = Similarity.score(heard, fixed)
        if !caseOnly, similarity < Similarity.threshold { return no(String(format: "spellings not alike (%.2f)", similarity)) }

        let fixedWords = fixed.split(separator: " ").map(String.init)
        let looksLikeTerm = fixedWords.enumerated().contains { i, w in
            let letters = w.filter(\.isLetter)
            if w.contains(where: \.isNumber) { return true }
            if letters.dropFirst().contains(where: \.isUppercase) { return true }  // GitHub, iOS
            if letters.first?.isUppercase == true, !(i == 0 && c.startsSentence) { return true }  // a name mid-sentence
            return !isKnownWord(w)
        }
        if caseOnly {
            return looksLikeTerm && fixed != fixed.lowercased() ? (true, "\(shape): capitals of a name or term") : no("capital at a sentence start")
        }
        let heardWords = heard.split(separator: " ").map(String.init)
        // The same letters, joined or split ("Yap type" → "yaptype", "Linked In" → "LinkedIn"): a name or
        // term the recognizer broke into words, never a typo.
        let letters = { (s: String) in s.lowercased().filter(\.isLetter) }
        if heardWords.count != fixedWords.count, letters(heard) == letters(fixed) {
            return (true, "\(shape): words joined or split into a term")
        }
        // A lowercase non-word that is a misspelling of the word yaptype wrote ("the" → "thes") is a typo
        // made while editing, not a term.
        if fixed == fixed.lowercased(), !fixedWords.contains(where: { $0.contains(where: \.isNumber) }),
           heardWords.allSatisfy(isKnownWord),
           fixedWords.contains(where: { w in !isKnownWord(w) && guesses(w).contains { $0.caseInsensitiveCompare(heard) == .orderedSame || heardWords.contains($0) } }) {
            return no("looks like a typo of the original word")
        }
        let heardWasNonsense = heardWords.contains { !isKnownWord($0) }
        if looksLikeTerm { return (true, "\(shape): a name or term") }
        if heardWasNonsense { return (true, "\(shape): the app wrote a non-word") }
        // Two real words that sound the same but are spelled differently ("cash" → "cache", "block" → "blog")
        // are a mishearing, not a change of mind. Only the vowels changing ("run" → "ran") is grammar.
        if heardWords.count == 1, fixedWords.count == 1 {
            let h = Similarity.letters(heard), f = Similarity.letters(fixed)
            let consonants = { (s: [Character]) in s.filter { !"aeiouy".contains($0) } }
            if Similarity.soundKey(h) == Similarity.soundKey(f), consonants(h) != consonants(f) {
                return (true, "\(shape): sounds the same, spelled differently")
            }
        }
        return no("ordinary dictionary words on both sides (wording)")
    }
}
