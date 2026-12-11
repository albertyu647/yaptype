import Foundation

/// How smart formatting writes dates.
public enum DateStyle: String, CaseIterable, Sendable, Codable {
    case monthDay  // October 15, 2026
    case dayMonth  // 15 October 2026
}

/// Which kinds of smart formatting are on.
public struct FormatOptions: Sendable, Equatable {
    public var addresses = true
    public var times = true
    public var numbers = true
    public var dates = true
    public var corrections = true
    public var repeats = true
    public var dateStyle = DateStyle.monthDay

    public init() {}

    public static let off: FormatOptions = {
        var o = FormatOptions()
        o.addresses = false; o.times = false; o.numbers = false; o.dates = false; o.corrections = false; o.repeats = false
        return o
    }()
}

/// Writes what you said the way you'd type it: "john dot smith at gmail dot com" → john.smith@gmail.com,
/// "10.30am" → 10:30 AM, "the 15th of October" → October 15, "Tuesday no Wednesday" → Wednesday,
/// "we we" → we. The speech model already writes most numbers, money and percentages; this fills the gaps.
///
/// Each kind is one general rule over the word lists in FormatLexicon, and only fires on clear evidence
/// (a domain ending, a number before "am", two things of the same kind around "no"), so ordinary
/// sentences pass through untouched.
public struct SmartFormat: Sendable {
    public var options: FormatOptions

    public init(_ options: FormatOptions = FormatOptions()) {
        self.options = options
    }

    public func apply(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        return text.components(separatedBy: "\n").map(applyLine).joined(separator: "\n")
    }

    private func applyLine(_ line: String) -> String {
        var s = line
        if options.addresses { s = Self.join(Self.addresses(Self.tokens(s))) }
        if options.times { s = Self.times(s) }
        if options.numbers { s = Self.join(Self.numbers(Self.tokens(s))) }
        if options.dates { s = Self.dates(s, style: options.dateStyle) }
        if options.repeats { s = Self.join(Self.repeats(Self.tokens(s))) }
        if options.corrections { s = Self.join(Self.corrections(Self.tokens(s))) }
        return s
    }

    // MARK: tokens

    /// A word with the punctuation stuck to its ends ("(Tuesday," → "(", "Tuesday", ",").
    struct Token: Equatable {
        var lead = "", core = "", trail = ""
        var text: String { lead + core + trail }
        var lower: String { core.lowercased() }
    }

    static let edge = Set(",.;:!?\"'()“”‘’[]")

    static func tokens(_ s: String) -> [Token] {
        s.split(separator: " ", omittingEmptySubsequences: false).map { w in
            var core = Substring(w)
            var lead = "", trail = ""
            while let c = core.first, edge.contains(c) { lead.append(c); core = core.dropFirst() }
            while let c = core.last, edge.contains(c) { trail.insert(c, at: trail.startIndex); core = core.dropLast() }
            return Token(lead: lead, core: String(core), trail: trail)
        }
    }

    static func join(_ t: [Token]) -> String { t.map(\.text).joined(separator: " ") }

    // MARK: emails, web addresses, paths

    static let atomPattern = try! NSRegularExpression(pattern: #"^[A-Za-z0-9][A-Za-z0-9._-]*$"#)

    static func isAtom(_ t: Token) -> Bool {
        !t.core.isEmpty && FormatLexicon.addressGlue[t.lower] == nil && !FormatLexicon.notAddressWords.contains(t.lower)
            && atomPattern.firstMatch(in: t.core, range: NSRange(t.core.startIndex..., in: t.core)) != nil
    }

    /// The symbol a bare spoken glue word stands for ("dot" → "."), or nil.
    static func glue(_ t: Token) -> String? {
        t.lead.isEmpty && t.trail.isEmpty ? FormatLexicon.addressGlue[t.lower] : nil
    }

    static func isEnding(_ s: String) -> Bool { FormatLexicon.domainEndings.contains(s.lowercased()) }

    /// A domain already written with dots whose last part is a domain ending ("gmail.com").
    static func isWrittenDomain(_ t: Token) -> Bool {
        let parts = t.core.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count >= 2 && parts.allSatisfy { !$0.isEmpty } && isEnding(String(parts.last!))
            && atomPattern.firstMatch(in: t.core, range: NSRange(t.core.startIndex..., in: t.core)) != nil
    }

    static func addresses(_ input: [Token]) -> [Token] {
        var t = input
        let sentenceHasEmailCue = t.contains { FormatLexicon.emailCues.contains($0.lower) }
        var i = 0
        while i < t.count {
            // The domain ending: "com" after a spoken "dot", or a word like "gmail.com".
            var start: Int
            var domain: [String]
            var spoken = false
            if i >= 2, glue(t[i - 1]) == ".", isEnding(t[i].core), t[i].lead.isEmpty, isAtom(t[i - 2]), t[i - 2].trail.isEmpty {
                start = i - 2; domain = [t[i - 2].core, ".", t[i].core]; spoken = true
            } else if isWrittenDomain(t[i]) {
                start = i; domain = [t[i].core]
            } else {
                i += 1; continue
            }
            // More of the domain to the left: "mail dot google dot com".
            while start >= 2, let g = glue(t[start - 1]), g == "." || g == "-", isAtom(t[start - 2]),
                  t[start - 2].trail.isEmpty, t[start].lead.isEmpty {
                domain.insert(contentsOf: [t[start - 2].core, g], at: 0); start -= 2; spoken = true
            }
            var whole = domain.joined().lowercased()
            // An email: "<name> at <domain>".
            if start >= 2, glue(t[start - 1]) == "@", isAtom(t[start - 2]), t[start - 2].trail.isEmpty, t[start].lead.isEmpty {
                var k = start - 2
                var local = [t[k].core]
                while k >= 2, let g = glue(t[k - 1]), g == "." || g == "_" || g == "-", isAtom(t[k - 2]),
                      t[k - 2].trail.isEmpty, t[k].lead.isEmpty {
                    local.insert(contentsOf: [t[k - 2].core, g], at: 0); k -= 2
                }
                let name = local.joined()
                let shaped = local.count > 1 || name.contains(where: { ".-_".contains($0) || $0.isNumber })
                if shaped || (sentenceHasEmailCue && !FormatLexicon.notEmailNames.contains(name.lowercased())) {
                    whole = name.lowercased() + "@" + whole; start = k; spoken = true
                }
            }
            // A path or a second ending to the right: "slash pricing", "co dot uk".
            var end = i
            while end + 2 < t.count, t[end].trail.isEmpty, let g = glue(t[end + 1]), isAtom(t[end + 2]) || !t[end + 2].core.isEmpty {
                let next = t[end + 2]
                guard next.lead.isEmpty, next.core.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]*$"#, options: .regularExpression) != nil else { break }
                if g == "." && !whole.contains("/") && !isEnding(next.core) { break }
                if g == "@" { break }
                if (g == "-" || g == "_") && !whole.contains("/") { break }
                whole += g + (whole.contains("/") || g == "/" ? next.core : next.core.lowercased())
                end += 2; spoken = true
            }
            guard spoken else { i += 1; continue }
            let merged = Token(lead: t[start].lead, core: whole, trail: t[end].trail)
            t.replaceSubrange(start...end, with: [merged])
            i = start + 1
        }
        return t
    }

    // MARK: times

    static let hourWords = (1...12).map { FormatLexicon.units[$0] }
    static let minuteWords: [String: Int] = {
        var m = FormatLexicon.cardinals.filter { $0.value >= 10 && $0.value <= 59 }
        for i in 1...9 { m["oh \(FormatLexicon.units[i])"] = i; m["o \(FormatLexicon.units[i])"] = i }
        return m
    }()

    static func alternation(_ words: some Sequence<String>) -> String {
        words.sorted { $0.count > $1.count }.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
    }

    static let digitTime = try! NSRegularExpression(
        pattern: #"(?<![\d.:$€£])\b(\d{1,2})(?:[.:](\d{2}))?\s?([AaPp])\.?\s?[Mm](\.?)(?![A-Za-z])"#)
    static let wordTime = try! NSRegularExpression(
        pattern: "(?i)\\b(\(alternation(hourWords)))(?:[ -](\(alternation(minuteWords.keys))))?\\s+([ap])\\.?\\s?m(\\.?)(?![a-z])")

    static func times(_ s: String) -> String {
        var out = s
        for (re, words) in [(digitTime, false), (wordTime, true)] {
            let ns = out as NSString
            var pieces: [(NSRange, String)] = []
            for m in re.matches(in: out, range: NSRange(location: 0, length: ns.length)) {
                let h = ns.substring(with: m.range(at: 1)), mm = m.range(at: 2)
                let hour = words ? (hourWords.firstIndex(of: h.lowercased()).map { $0 + 1 } ?? 0) : Int(h) ?? 0
                var minute: Int?
                if mm.location != NSNotFound {
                    let ms = ns.substring(with: mm)
                    minute = words ? minuteWords[ms.lowercased().replacingOccurrences(of: "-", with: " ")] : Int(ms)
                    if minute == nil { continue }
                }
                guard (1...12).contains(hour), (minute ?? 0) < 60 else { continue }
                // "Which one am I?": a bare "am" after a number word is the verb.
                if words, minute == nil, ns.substring(with: m.range).lowercased().hasSuffix(" am") { continue }
                let half = ns.substring(with: m.range(at: 3)).uppercased() + "M"
                var text = "\(hour)" + (minute.map { String(format: ":%02d", $0) } ?? "") + " " + half
                // "a.m." at the end of a sentence also ended the sentence.
                if m.range(at: 4).length > 0 {
                    let after = m.range.location + m.range.length
                    let rest = after < ns.length ? ns.substring(from: after) : ""
                    if rest.isEmpty || rest.range(of: #"^\s+[A-Z]"#, options: .regularExpression) != nil { text += "." }
                }
                pieces.append((m.range, text))
            }
            for (r, text) in pieces.reversed() { out = (out as NSString).replacingCharacters(in: r, with: text) }
        }
        return out
    }

    // MARK: numbers

    /// One spoken number read from `t[i...]`: its value, the index after it, and whether it was a single
    /// word below 100 (which a following one could make into a year: "twenty twenty six").
    static func spokenNumber(_ t: [Token], from i: Int) -> (value: Int, end: Int, small: Bool)? {
        var total = 0, current = 0, j = i, any = false, words = 0
        var lastKind = ""  // "unit", "teen", "tens", "hundred", "scale"
        tokens: while j < t.count {
            let tok = t[j]
            if j > i && (!tok.lead.isEmpty || !t[j - 1].trail.isEmpty) { break }
            if tok.lower == "and", any, lastKind == "hundred" || lastKind == "scale", j + 1 < t.count,
               t[j + 1].lead.isEmpty, tok.trail.isEmpty, isNumberWord(t[j + 1].lower.split(separator: "-").first.map(String.init) ?? "") {
                j += 1; continue
            }
            let parts = tok.lower.split(separator: "-").map(String.init)
            guard !parts.isEmpty, parts.allSatisfy(isNumberWord) else { break }
            var c = current, tot = total, kind = lastKind
            for p in parts {
                if let u = FormatLexicon.units.firstIndex(of: p) {
                    if u < 10 {
                        guard kind == "" || kind == "tens" || kind == "hundred" || kind == "scale" else { break tokens }
                        if kind == "tens" { guard c % 10 == 0 else { break tokens } }
                        kind = "unit"
                    } else {
                        guard kind == "" || kind == "hundred" || kind == "scale" else { break tokens }
                        kind = "teen"
                    }
                    c += u
                } else if let v = FormatLexicon.allTens[p] {
                    guard kind == "" || kind == "hundred" || kind == "scale" else { break tokens }
                    c += v; kind = "tens"
                } else if p == "hundred" {
                    guard (1...99).contains(c % 1000), kind == "unit" || kind == "teen" || kind == "tens" else { break tokens }
                    c *= 100; kind = "hundred"
                } else if let s = FormatLexicon.scales[p] {
                    guard c > 0, kind != "scale" else { break tokens }
                    tot += c * s; c = 0; kind = "scale"
                }
            }
            current = c; total = tot; lastKind = kind; any = true; words += parts.count
            j += 1
            if !tok.trail.isEmpty { break }
        }
        guard any else { return nil }
        return (total + current, j, words == 1 && total == 0 && current < 100)
    }

    static func isNumberWord(_ w: String) -> Bool {
        FormatLexicon.units.contains(w) || FormatLexicon.allTens[w] != nil || w == "hundred" || FormatLexicon.scales[w] != nil
    }

    /// 45, 2026 (a likely year), 2,500.
    static func digits(_ v: Int, year: Bool) -> String {
        if year || v < 1000 || (1900...2099).contains(v) { return String(v) }
        for (word, scale) in [("billion", 1_000_000_000), ("million", 1_000_000)] where v % scale == 0 {
            return "\(v / scale) \(word)"  // "3 million", not 3,000,000
        }
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "en_US")
        return f.string(from: NSNumber(value: v)) ?? String(v)
    }

    /// Spoken numbers in digits: 10 and up always ("forty five" → 45), smaller ones before a unit
    /// ("five minutes" → 5 minutes), "percent" → %, "dollars" → $, "three point five" → 3.5,
    /// "twenty twenty six" → 2026. Two numbers side by side ("ten thirty", "nine eleven") stay as said.
    static func numbers(_ input: [Token]) -> [Token] {
        var t = input
        var i = 0
        while i < t.count {
            guard let first = spokenNumber(t, from: i), t[i].lower != "and" else { i += 1; continue }
            var value = first.value, end = first.end
            var text: String
            var year = false
            // Years said in pairs: "nineteen ninety", "twenty twenty six", "twenty oh five".
            if first.small, (19...20).contains(value), end < t.count, t[end - 1].trail.isEmpty,
               let second = spokenNumber(t, from: end), (10...99).contains(second.value) {
                value = value * 100 + second.value; end = second.end; year = true
            } else if first.small, (19...20).contains(value), end + 1 < t.count, t[end - 1].trail.isEmpty, t[end].lower == "oh",
                      let second = spokenNumber(t, from: end + 1), (1...9).contains(second.value) {
                value = value * 100 + second.value; end = second.end; year = true
            }
            text = digits(value, year: year)
            // Decimals: "three point five".
            var decimal = false
            if end + 1 < t.count, t[end - 1].trail.isEmpty, t[end].lower == "point", t[end].trail.isEmpty {
                var k = end + 1, frac = ""
                while k < t.count, t[k].lead.isEmpty, let u = FormatLexicon.units.firstIndex(of: t[k].lower), u < 10 {
                    frac += String(u); k += 1
                    if !t[k - 1].trail.isEmpty { break }
                }
                if !frac.isEmpty { text += "." + frac; end = k; decimal = true }
            }
            let prevIsNumber = i > 0 && t[i - 1].trail.isEmpty && (isNumberWord(t[i - 1].lower) || isNumber(t[i - 1]))
            let next = end < t.count && t[end - 1].trail.isEmpty ? t[end] : nil
            let nextIsNumber = next.map { isNumberWord($0.lower.split(separator: "-").first.map(String.init) ?? "") || isNumber($0) } ?? false
            // "twenty first" is an ordinal, left to the date rule.
            let nextIsOrdinal = first.small && value % 10 == 0 && value >= 20
                && (next.map { FormatLexicon.unitOrdinals.contains($0.lower) } ?? false)
            if prevIsNumber || nextIsNumber || nextIsOrdinal { i = end; continue }
            let unit = next.map { FormatLexicon.measureUnits.contains($0.lower) } ?? false
            guard decimal || year || value >= 10 || (unit && value >= 2) || (unit && ["percent", "dollars", "dollar"].contains(next!.lower)) else {
                i = end; continue
            }
            let lead = t[i].lead
            var trail = t[end - 1].trail, last = end - 1
            if let n = next, n.lower == "percent" { text += "%"; trail = n.trail; last = end }
            else if let n = next, n.lower == "dollars" || n.lower == "dollar" { text = "$" + text; trail = n.trail; last = end }
            t.replaceSubrange(i...last, with: [Token(lead: lead, core: text, trail: trail)])
            i += 1
        }
        return t
    }

    // MARK: dates

    static let dayGroup = "(\\d{1,2})(?:st|nd|rd|th)?|(\(alternation(FormatLexicon.ordinals.keys)))"
    static let monthGroup = "(\(FormatLexicon.months.joined(separator: "|")))"
    static let yearGroup = "(?:,?\\s+((?:19|20)\\d{2}))?(?![\\d:])"
    /// "the 15th of October", "15 October 2026", "fifteenth of October"
    static let dayFirst = try! NSRegularExpression(
        pattern: "(?<![\\d$€£.,:])\\b(?:[Tt]he\\s+)?(?:\(dayGroup))\\s+(?:of\\s+)?\(monthGroup)\\b\(yearGroup)")
    /// "October 15", "October the fifteenth", "October 15th, 2026"
    static let monthFirst = try! NSRegularExpression(
        pattern: "\\b\(monthGroup)\\s+(?:the\\s+)?(?:\(dayGroup))\\b(?![:.,]\\d)\(yearGroup)")

    static func dates(_ s: String, style: DateStyle) -> String {
        var out = s
        // Groups: dayFirst = day digits 1, day word 2, month 3, year 4; monthFirst = month 1, day 2/3, year 4.
        for (re, monthAt, dayAt) in [(dayFirst, 3, 1), (monthFirst, 1, 2)] {
            let ns = out as NSString
            var pieces: [(NSRange, String)] = []
            for m in re.matches(in: out, range: NSRange(location: 0, length: ns.length)) {
                let month = ns.substring(with: m.range(at: monthAt))
                let day: Int?
                if m.range(at: dayAt).location != NSNotFound {
                    day = Int(ns.substring(with: m.range(at: dayAt)))
                } else {
                    day = FormatLexicon.ordinals[ns.substring(with: m.range(at: dayAt + 1)).lowercased().replacingOccurrences(of: "-", with: " ")]
                        ?? FormatLexicon.ordinals[ns.substring(with: m.range(at: dayAt + 1)).lowercased()]
                }
                guard let d = day, (1...31).contains(d) else { continue }
                let year = m.range(at: 4).location != NSNotFound ? ns.substring(with: m.range(at: 4)) : nil
                let text: String
                switch style {
                case .monthDay: text = "\(month) \(d)" + (year.map { ", \($0)" } ?? "")
                case .dayMonth: text = "\(d) \(month)" + (year.map { " \($0)" } ?? "")
                }
                if text != ns.substring(with: m.range) { pieces.append((m.range, text)) }
            }
            for (r, text) in pieces.reversed() { out = (out as NSString).replacingCharacters(in: r, with: text) }
        }
        return out
    }

    // MARK: repeats

    /// "we we should" → "we should": the same short word twice in a row, unless it's said twice on purpose.
    /// Stumbles are short words; a longer word said twice ("testing testing") is meant.
    static func repeats(_ input: [Token]) -> [Token] {
        var t = input
        var i = 0
        while i + 1 < t.count {
            let a = t[i], b = t[i + 1]
            if a.trail.isEmpty, b.lead.isEmpty, !a.core.isEmpty, a.core.allSatisfy({ $0.isLetter || $0 == "'" || $0 == "’" }), a.core.count <= 4,
               a.lower == b.lower, !FormatLexicon.fineTwice.contains(a.lower) {
                t[i] = Token(lead: a.lead, core: a.core, trail: b.trail)
                t.remove(at: i + 1)
            } else {
                i += 1
            }
        }
        return t
    }

    // MARK: self-corrections

    private enum Kind { case day, month, date, number, time }

    private static func compatible(_ a: Kind, _ b: Kind) -> Bool {
        switch (a, b) {
        case (.day, .day): return true
        case (.month, .month), (.month, .date), (.date, .month), (.date, .date): return true
        case (.number, .number), (.number, .time), (.time, .number), (.time, .time): return true
        default: return false
        }
    }

    static let numberPattern = try! NSRegularExpression(pattern: #"^[$€£]?\d[\d,.:]*(%|[kKmMbB])?$"#)
    static func isNumber(_ t: Token) -> Bool {
        numberPattern.firstMatch(in: t.core, range: NSRange(t.core.startIndex..., in: t.core)) != nil
    }
    static func isMonth(_ t: Token) -> Bool { FormatLexicon.months.contains(t.core) }
    static func isHalfDay(_ t: Token) -> Bool { ["AM", "PM", "A.M", "P.M"].contains(t.core.uppercased()) }

    /// The thing that ends at `e`: its kind and how many words it takes.
    private static func unit(endingAt e: Int, _ t: [Token]) -> (Kind, Int)? {
        guard e >= 0 else { return nil }
        if e >= 1, t[e - 1].trail.isEmpty {
            if isMonth(t[e - 1]), isNumber(t[e]) { return (.date, 2) }
            if isNumber(t[e - 1]), isMonth(t[e]) { return (.date, 2) }
            if isNumber(t[e - 1]), isHalfDay(t[e]) { return (.time, 2) }
        }
        if FormatLexicon.weekdays.contains(t[e].lower) { return (.day, 1) }
        if isNumber(t[e]) { return (.number, 1) }
        if isMonth(t[e]) { return (.month, 1) }
        return nil
    }

    /// The thing that starts at `s`.
    private static func unit(startingAt s: Int, _ t: [Token]) -> Kind? {
        guard s < t.count, t[s].lead.isEmpty else { return nil }
        if s + 1 < t.count, t[s].trail.isEmpty {
            if isMonth(t[s]), isNumber(t[s + 1]) { return .date }
            if isNumber(t[s]), isMonth(t[s + 1]) { return .date }
            if isNumber(t[s]), isHalfDay(t[s + 1]) { return .time }
        }
        if FormatLexicon.weekdays.contains(t[s].lower) { return .day }
        if isNumber(t[s]) { return .number }
        if isMonth(t[s]) { return .month }
        return nil
    }

    /// "Tuesday no Wednesday" → "Wednesday", "at 3 PM, sorry, 4 PM" → "at 4 PM": a correction word between
    /// two things of the same kind drops the first.
    static func corrections(_ input: [Token]) -> [Token] {
        var t = input
        var c = 1
        while c < t.count {
            var fired = false
            for cue in FormatLexicon.correctionCues where c + cue.count < t.count {
                // The cue's words, bare except for commas around it ("Tuesday, no, Wednesday").
                let words = t[c..<(c + cue.count)]
                guard zip(words, cue).allSatisfy({ $0.lower == $1 && $0.lead.isEmpty }),
                      words.dropLast().allSatisfy({ $0.trail.isEmpty }), ["", ","].contains(words.last!.trail),
                      ["", ","].contains(t[c - 1].trail) else { continue }
                guard let (k1, n) = unit(endingAt: c - 1, t), let k2 = unit(startingAt: c + cue.count, t),
                      compatible(k1, k2) else { continue }
                let first = c - n
                let lead = t[first].lead
                t.removeSubrange(first..<(c + cue.count))
                t[first].lead = lead + t[first].lead
                c = first + 1
                fired = true
                break
            }
            if !fired { c += 1 }
        }
        return t
    }
}
