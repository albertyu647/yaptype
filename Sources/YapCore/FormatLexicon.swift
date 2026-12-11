import Foundation

/// The word lists smart formatting works from. Covering something new usually means adding to a list
/// here, not writing a rule: a domain ending, a cue word for a correction, a word that's fine said twice.
enum FormatLexicon {
    // MARK: addresses

    /// Spoken glue inside an email, web address or path, and what it becomes.
    static let addressGlue: [String: String] = [
        "dot": ".", "at": "@", "slash": "/", "dash": "-", "hyphen": "-", "underscore": "_",
    ]

    /// Domain endings that mark a run of words as a web address or email.
    static let domainEndings: Set<String> = [
        "com", "org", "net", "io", "ai", "dev", "co", "app", "edu", "gov", "info", "biz", "xyz", "tech",
        "uk", "ca", "au", "de", "fr", "nl", "es", "it", "jp", "in", "us", "me", "tv", "gg", "sh", "so",
        "cloud", "site", "online", "store", "page", "blog", "ly", "fm", "to", "studio", "design",
    ]

    /// Words that are never part of an address, so "the dot com era" stays as it is.
    static let notAddressWords: Set<String> = [
        "the", "a", "an", "this", "that", "these", "those", "my", "your", "our", "their", "his", "her", "its",
        "of", "to", "in", "on", "for", "with", "and", "or", "but", "is", "was", "are", "be",
    ]

    /// Single-word names before "at" that are really "me at google.com", not an email.
    static let notEmailNames: Set<String> = [
        "me", "us", "you", "him", "her", "them", "it", "we", "i", "they", "he", "she", "one", "work", "home",
        "here", "there", "look", "looking", "be", "is", "are", "was", "were", "meet", "see", "find", "stay",
        "staying", "working", "live", "lives", "living", "job", "intern", "interned", "worked", "works",
    ]

    /// Words that, somewhere in the sentence, make a single-word "name at domain" an email.
    static let emailCues: Set<String> = [
        "email", "e-mail", "emails", "emailed", "mail", "address", "send", "sending", "sent", "contact", "reach",
        "write", "cc", "bcc", "forward", "inbox", "gmail",
    ]

    // MARK: numbers in words

    static let units = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
                        "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen",
                        "eighteen", "nineteen"]
    static let tens = ["twenty": 20, "thirty": 30, "forty": 40, "fifty": 50]
    static let unitOrdinals = ["first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth",
                               "ninth", "tenth", "eleventh", "twelfth", "thirteenth", "fourteenth", "fifteenth",
                               "sixteenth", "seventeenth", "eighteenth", "nineteenth"]
    static let tensOrdinals = ["twentieth": 20, "thirtieth": 30]

    /// "zero" … "fifty-nine" (also "twenty one"), for minutes and hours.
    static let cardinals: [String: Int] = {
        var m: [String: Int] = [:]
        for (i, w) in units.enumerated() { m[w] = i }
        for (w, v) in tens {
            m[w] = v
            for i in 1...9 { m["\(w) \(units[i])"] = v + i; m["\(w)-\(units[i])"] = v + i }
        }
        return m
    }()

    /// Every tens word, for spoken numbers in general.
    static let allTens = ["twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70,
                          "eighty": 80, "ninety": 90]
    static let scales = ["thousand": 1_000, "million": 1_000_000, "billion": 1_000_000_000]

    /// Units after which even a small number is written in digits ("five minutes" → "5 minutes").
    /// "one" stays a word ("one second", "one day").
    static let measureUnits: Set<String> = [
        "second", "seconds", "sec", "secs", "minute", "minutes", "min", "mins", "hour", "hours", "hr", "hrs",
        "day", "days", "week", "weeks", "month", "months", "year", "years", "ms", "millisecond", "milliseconds",
        "kb", "mb", "gb", "tb", "gig", "gigs", "megabytes", "gigabytes", "terabytes", "pixels", "px", "k",
        "percent", "dollars", "dollar", "cents", "euros", "pounds", "kg", "kilos", "kilograms", "grams", "lbs",
        "km", "kilometers", "kilometres", "miles", "meters", "metres", "feet", "foot", "inches", "inch", "cm", "mm",
        "degrees", "times", "x", "points", "pts", "slides", "pages", "steps", "words", "characters",
    ]

    /// "first" … "thirty-first", for days of the month.
    static let ordinals: [String: Int] = {
        var m: [String: Int] = [:]
        for (i, w) in unitOrdinals.enumerated() { m[w] = i + 1 }
        for (w, v) in tensOrdinals { m[w] = v }
        for (w, v) in tens where v <= 30 {
            for i in 1...9 where v + i <= 31 { m["\(w) \(unitOrdinals[i - 1])"] = v + i; m["\(w)-\(unitOrdinals[i - 1])"] = v + i }
        }
        return m
    }()

    // MARK: dates and times

    static let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September",
                         "October", "November", "December"]
    static let weekdays: Set<String> = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
                                        "today", "tomorrow", "yesterday", "tonight"]

    // MARK: self-corrections and repeats

    /// Said between two things of the same kind, these replace the first with the second
    /// ("Tuesday no Wednesday" → "Wednesday"). Several words are matched in order.
    static let correctionCues: [[String]] = [
        ["no"], ["sorry"], ["actually"], ["wait"], ["i", "mean"], ["or", "rather"], ["make", "that"],
    ]

    /// Words people say twice on purpose, so a repeat is kept ("very very", "that that", "bye bye").
    static let fineTwice: Set<String> = [
        "that", "had", "is", "bye", "no", "yes", "yeah", "yep", "very", "really", "so", "ha", "haha", "go", "blah",
        "bla", "knock", "now", "well", "many", "much", "more", "too", "far", "long", "again", "over", "round",
        "out", "tick", "tock", "boo", "choo", "chop", "ding", "dong", "hush", "night", "wow", "please", "come",
        "there", "in", "hey", "hi", "okay", "ok", "all", "do", "done", "same", "big", "little", "one", "two",
    ]
}
