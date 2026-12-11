import AppKit
import YapCore

// edittest: checks the edit tracker and filter on scripted field views (no app, no UI).

func known(_ w: String) -> Bool {
    let r = NSSpellChecker.shared.checkSpelling(of: w, startingAt: 0, language: "en", wrap: false, inSpellDocumentWithTag: 0, wordCount: nil)
    return r.location == NSNotFound
}
func guesses(_ w: String) -> [String] {
    NSSpellChecker.shared.guesses(forWordRange: NSRange(location: 0, length: (w as NSString).length), in: w, language: "en", inSpellDocumentWithTag: 0) ?? []
}
// `edittest --format-json in.json out.json`: smart-format every text in a {id: text} or {id: {"text": …}} file.
if CommandLine.arguments.count == 4, CommandLine.arguments[1] == "--format-json" {
    let data = try! Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))
    let obj = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
    var out: [String: Any] = [:]
    for (k, v) in obj {
        if let t = v as? String { out[k] = SmartFormat().apply(t) }
        else if var d = v as? [String: Any], let t = d["text"] as? String { d["text"] = SmartFormat().apply(t); out[k] = d }
    }
    try! JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: CommandLine.arguments[3]))
    exit(0)
}

let filter = CorrectionFilter(isKnownWord: known, guesses: guesses)
var failures = 0

func check(_ name: String, dictated: String, views: [(String, Bool, Bool)], expect: [String]) {
    var t = EditTracker(dictated: dictated)
    for (v, cs, ce) in views { t.observe(v, cutStart: cs, cutEnd: ce) }
    let offered = t.corrections.filter(filter.worthOffering).map { "\($0.heard)→\($0.fixed)" }
    let all = t.corrections.map { "\($0.heard)→\($0.fixed)" }
    let ok = offered == expect
    if !ok { failures += 1 }
    print("\(ok ? "ok  " : "FAIL") \(name): offered \(offered)  (all candidates \(all))")
}
func full(_ s: String) -> (String, Bool, Bool) { (s, false, false) }
/// A Chrome-style view: 100 characters each side of `caret`.
func window(_ s: String, caret: Int) -> (String, Bool, Bool) {
    let a = Array(s)
    let lo = max(0, caret - 100), hi = min(a.count, caret + 100)
    return (String(a[lo..<hi]), lo > 0, hi < a.count)
}

let d1 = "Please talk to Dorvro about the zenoscale rollout."
check("fix a middle word, typed letter by letter", dictated: d1, views: [
    full("Hey team. " + d1),
    full("Hey team. Please talk to  about the zenoscale rollout."),
    full("Hey team. Please talk to Da about the zenoscale rollout."),
    full("Hey team. Please talk to Darv about the zenoscale rollout."),
    full("Hey team. Please talk to Darvaro about the zenoscale rollout."),
    full(""),  // sent
], expect: ["Dorvro→Darvaro"])

check("fix the last word, then keep typing", dictated: "can you check with Mirkenny", views: [
    full("can you check with Mirkenny"),
    full("can you check with Mirgeniy"),
    full("can you check with Mirgeniy and get back to me today"),
], expect: ["Mirkenny→Mirgeniy"])

check("fix the first word after text typed before it", dictated: "cloud should handle the migration", views: [
    full("Hi, cloud should handle the migration"),
    full("Hi, Claude should handle the migration"),
], expect: ["cloud→Claude"])

check("wording change is not offered", dictated: "I think their going to ship it tomorrow", views: [
    full("I think they're going to ship it tomorrow"),
], expect: [])

check("content change is not offered", dictated: "send it to the team on Monday please", views: [
    full("send it to the team on Tuesday please"),
], expect: [])

check("change then undo", dictated: d1, views: [
    full("Please talk to Darvaro about the zenoscale rollout."),
    full(d1),
], expect: [])

check("a typo left while editing is not offered", dictated: "please send the report before lunch", views: [
    full("please send thes report before lunch"),
], expect: [])

check("a lowercase made-up term is still offered", dictated: "the auto catchy job and the j-dock image", views: [
    full("the autokachi job and the jdock image"),
], expect: ["auto catchy→autokachi", "j-dock→jdock"])

check("capitals only", dictated: "push it to github before lunch", views: [
    full("push it to GitHub before lunch"),
], expect: ["github→GitHub"])

check("two words into one", dictated: "the auto catchy run failed again", views: [
    full("the autokachi run failed again"),
], expect: ["auto catchy→autokachi"])

check("sentence-start capital is not offered", dictated: "we shipped it and then it broke", views: [
    full("we shipped it. And then it broke"),
], expect: [])

let long = "So the plan for this week is pretty simple. First I want to talk to Dorvro about the rollout, then we look at the numbers together, and after that we can decide whether the zenoscale change goes out on Thursday or waits until next week when everyone is back."
let pos = (long as NSString).range(of: "Dorvro").location
var edited = long.replacingOccurrences(of: "Dorvro", with: "Darvaro")
check("Chrome: only 100 characters around the caret", dictated: long, views: [
    window(long, caret: long.count),
    window(long.replacingOccurrences(of: "Dorvro", with: "Dar"), caret: pos + 3),
    window(edited, caret: pos + 7),
    window(edited, caret: edited.count),
    ("", false, false),
], expect: ["Dorvro→Darvaro"])

edited = long.replacingOccurrences(of: "zenoscale", with: "ZenoScale").replacingOccurrences(of: "Dorvro", with: "Darvaro")
check("Chrome: two fixes far apart", dictated: long, views: [
    window(long.replacingOccurrences(of: "Dorvro", with: "Darvaro"), caret: pos + 7),
    window(edited, caret: (edited as NSString).range(of: "ZenoScale").location + 9),
    window(edited, caret: edited.count),
], expect: ["Dorvro→Darvaro", "zenoscale→ZenoScale"])

let e2 = long.replacingOccurrences(of: "Dorvro", with: "Darvaro").replacingOccurrences(of: "Thursday", with: "Thurzday")
let e3 = e2.replacingOccurrences(of: "Thurzday", with: "Thursday")
check("Chrome: a later view that starts on an edited word keeps earlier fixes", dictated: long, views: [
    window(long.replacingOccurrences(of: "Dorvro", with: "Darvaro"), caret: pos + 7),
    ("Thurzday or waits until next week when everyone is back.", false, false),
    (e3, false, false),
], expect: ["Dorvro→Darvaro"])

check("other text in the field is ignored", dictated: d1, views: [
    full("Notes from Dorvro: " + d1),
    full("Notes from Darvaro: " + d1),
], expect: [])

var kept = EditTracker(dictated: d1)
kept.observe("Hey team. Please talk to Darvaro about the zenoscale rollout. Thanks!")
let keptOK = kept.latestText == "Please talk to Darvaro about the zenoscale rollout."
print(keptOK ? "ok   keeps the dictation as edited, without the text around it" : "FAIL kept text \(kept.latestText ?? "nil")")
if !keptOK { failures += 1 }

var t = EditTracker(dictated: d1)
let overlap = t.observe("Totally different message about lunch plans")
print(overlap == 0 ? "ok   unrelated text lines up with nothing" : "FAIL unrelated text overlap \(overlap)")
if overlap != 0 { failures += 1 }

// Panel placement (screen 1440×875 visible, origin 0,0; Cocoa y grows upward).
let screenRect = CGRect(x: 0, y: 0, width: 1440, height: 875)
let pill = CGSize(width: 300, height: 40)
func place(_ name: String, avoid: [CGRect], keep: PanelPlacement.Anchor? = nil, expect: PanelPlacement.Anchor) {
    let (a, f) = PanelPlacement.choose(size: pill, in: screenRect, avoid: avoid, keep: keep)
    let clear = !avoid.contains { $0.insetBy(dx: -10, dy: -10).intersects(f) }
    let ok = a == expect && (clear || avoid.isEmpty)
    if !ok { failures += 1 }
    print("\(ok ? "ok  " : "FAIL") placement, \(name): \(a) \(clear ? "clear" : "covers something")")
}
let composer = CGRect(x: 420, y: 20, width: 600, height: 90)     // a chat box at the bottom middle
place("nothing in the way", avoid: [], expect: .bottomCenter)
place("chat box at the bottom", avoid: [composer], expect: .topCenter)
place("chat box at the bottom, pointer at the top middle", avoid: [composer, CGRect(x: 700, y: 800, width: 60, height: 60)], expect: .bottomLeft)
place("stays at the top while that's still clear", avoid: [], keep: .topCenter, expect: .topCenter)
place("moves when the caret band reaches it", avoid: [CGRect(x: 0, y: 790, width: 1440, height: 80)], keep: .topCenter, expect: .bottomCenter)

// Spoken punctuation, on what the speech model actually wrote for these phrases.
let tc = TextCleanup(removeFillers: true, wordList: [], voiceCommands: true)
func spoken(_ raw: String, _ expect: String, ends: Bool? = nil) {
    let r = tc.applyDetailed(raw)
    let ok = r.text == expect && (ends == nil || r.endsWithSpokenMark == ends!)
    if !ok { failures += 1 }
    print("\(ok ? "ok  " : "FAIL") spoken: \(raw.debugDescription) → \(r.text.debugDescription)\(ok ? "" : "  (wanted \(expect.debugDescription))")")
}
spoken("Is it ready? Question mark I think we can ship it today exclamation mark.", "Is it ready? I think we can ship it today!", ends: true)
spoken("Hello comma, how are you doing? Period. See you tomorrow.", "Hello, how are you doing. See you tomorrow.")
spoken("The free trial period lasts 30 days period.", "The free trial period lasts 30 days.", ends: true)
spoken("He said open quote this is fine close quote and then he left.", "He said \"this is fine\" and then he left.")
spoken("Wait exclamation point that is huge news exclamation point.", "Wait! That is huge news!")
spoken("First we test semicolon then we ship full stop.", "First we test; then we ship.")
spoken("I was thinking dot dot dot maybe not.", "I was thinking... maybe not.")
spoken("Okay. Comma. Then we ship it.", "Okay, then we ship it.")
spoken("Add a comma after the name and check the colon in the title.", "Add a comma after the name and check the colon in the title.")
spoken("Punctuations would be things like exclamation mark and question mark.", "Punctuations would be things like exclamation mark and question mark.", ends: false)
spoken("Do you see that question mark?", "Do you see that question mark?")
spoken("It takes a 30-day period of time over that period.", "It takes a 30-day period of time over that period.")
spoken("the production one site, comma.", "the production one site,", ends: true)
spoken("Question mark.", "?", ends: true)

// Across a pause: the mark you said survives, and a mark said after the pause replaces the model's guess.
func joined(_ prev: String, _ next: String, keepEnd: Bool, _ expect: String) {
    let (drop, add) = TextCleanup.join(previous: prev, next: next, keepEnd: keepEnd)
    let got = String(prev.dropLast(drop)) + add
    let ok = got == expect
    if !ok { failures += 1 }
    print("\(ok ? "ok  " : "FAIL") pause: \(prev.debugDescription) + \(next.debugDescription) → \(got.debugDescription)")
}
joined("Is it ready.", "?", keepEnd: false, "Is it ready?")
joined("Is it ready.", "? Then we ship it.", keepEnd: false, "Is it ready? Then we ship it.")
joined("Is it ready?", "then we ship it.", keepEnd: true, "Is it ready? Then we ship it.")
joined("First this,", "Then that.", keepEnd: true, "First this, then that.")
joined("We could ship it?", "and then test.", keepEnd: false, "We could ship it and then test.")

let d9 = "I am building Yap type this week."
check("words joined into a name (Yap type → yaptype)", dictated: d9, views: [
    full(d9),
    full("I am building yaptype this week."),
], expect: ["Yap type→yaptype"])

for (heard, fixed, offer) in [("cash", "cache", true), ("block", "blog", true), ("run", "ran", false), ("today", "tomorrow", false)] {
    let d = "I think it was the \(heard) issue again."
    check("\(heard) → \(fixed) \(offer ? "offered" : "not offered")", dictated: d, views: [
        full(d), full(d.replacingOccurrences(of: " \(heard) ", with: " \(fixed) ")),
    ], expect: offer ? ["\(heard)→\(fixed)"] : [])
}

// Fitting dictated words to the text around the caret.
func fitCheck(_ before: String, _ after: String?, _ text: String, _ expect: String) {
    let got = CaretContext(before: before, after: after).fit(text, final: true, isKnownWord: known)
    let ok = got == expect
    if !ok { failures += 1 }
    print("\(ok ? "ok  " : "FAIL") caret: \(before.debugDescription)|\((after ?? "?").debugDescription) + \(text.debugDescription) → \(got.debugDescription)\(ok ? "" : "  (expected \(expect.debugDescription))")")
}
fitCheck("", "", "Hello there.", "Hello there. ")
fitCheck("I wrote this", "", "And then left.", " and then left. ")
fitCheck("I wrote this.", "", "then I left.", " Then I left. ")
fitCheck("I wrote this. ", "", "then I left.", "Then I left. ")
fitCheck("Hey team, ", "", "The rollout is done.", "the rollout is done. ")
fitCheck("Hey team, ", "", "Claude is done.", "Claude is done. ")
fitCheck("Hey team, ", "", "I think so.", "I think so. ")
fitCheck("Hey team, ", "", "FAQ page is down.", "FAQ page is down. ")
fitCheck("Notes:\n", "", "buy milk", "Buy milk")
fitCheck("He said (", ")", "Maybe later", "maybe later")
fitCheck("Please talk to ", "about it.", "The team.", "the team ")
fitCheck("Please talk to", " about it.", "The team.", " the team")
fitCheck("I said \"", "", "go home.", "I said".isEmpty ? "" : "go home. ")
fitCheck("Hello ", "world.", "Big.", "big ")
fitCheck("Is it ready?", nil, "yes it is.", " Yes it is. ")
fitCheck("She said \"", "\"", "Go home.", "Go home.")

// Smart formatting: every case in format-cases.txt.
let casesURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("format-cases.txt")
for line in (try? String(contentsOf: casesURL, encoding: .utf8))?.components(separatedBy: "\n") ?? [] {
    guard !line.hasPrefix("#"), let sep = line.range(of: "  =>  ") else { continue }
    var input = String(line[..<sep.lowerBound])
    let expect = String(line[sep.upperBound...])
    var options = FormatOptions()
    if input.hasPrefix("dayMonth: ") { input.removeFirst(10); options.dateStyle = .dayMonth }
    let got = SmartFormat(options).apply(input)
    let ok = got == expect
    if !ok { failures += 1 }
    print("\(ok ? "ok  " : "FAIL") format: \(input.debugDescription) → \(got.debugDescription)\(ok ? "" : "  (expected \(expect.debugDescription))")")
}

print(failures == 0 ? "\nall passed" : "\n\(failures) failed")
exit(failures == 0 ? 0 : 1)
