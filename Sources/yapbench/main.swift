import FluidAudio
import Foundation
import YapCore

// yapbench --testset bench/testset.json --out bench/out --models parakeet-ultra,parakeet-v2 [--wordlist dictionary.json]  (yaptype's own dictionary format)
//
// For each model, runs every test clip the two ways the app can work and writes one JSON per system:
//   <model>            the whole clip in one pass (what a final "stage two" pass sees)
//   <model>+live       phrase by phrase, cut at pauses exactly as the app cuts live audio, then joined
//   ...+vocab          the same with your word list (acoustic boosting + replacements)
// Each entry: {"text", "seconds"}; for +live, "seconds" is the work left after the key is released
// (the last phrase), and "total" is all phrase work.

struct Clip: Decodable {
    let id: String
    let wav: String
}

func arg(_ name: String) -> String? {
    let a = CommandLine.arguments
    guard let i = a.firstIndex(of: name), i + 1 < a.count else { return nil }
    return a[i + 1]
}

let testset = arg("--testset") ?? "testset.json"
let outDir = URL(fileURLWithPath: arg("--out") ?? "out", isDirectory: true)
let models = (arg("--models") ?? "parakeet-ultra").split(separator: ",").compactMap { ModelChoice(rawValue: String($0)) }
let wordList = arg("--wordlist").map { WordList.load(URL(fileURLWithPath: $0)) } ?? []
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

let clips = try JSONDecoder().decode([Clip].self, from: Data(contentsOf: URL(fileURLWithPath: testset)))
let converter = AudioConverter()
var audio: [String: [Float]] = [:]
let normalize = CommandLine.arguments.contains("--normalize")
let suffix = normalize ? "+norm" : ""
for c in clips {
    let a = try converter.resampleAudioFile(URL(fileURLWithPath: c.wav))
    audio[c.id] = normalize ? Loudness.normalize(a) : a
}
FileHandle.standardError.write("\(clips.count) clips, word list \(wordList.count) entries\n".data(using: .utf8)!)

func write(_ name: String, _ results: [String: [String: Any]]) throws {
    let data = try JSONSerialization.data(withJSONObject: results, options: [.prettyPrinted, .sortedKeys])
    try data.write(to: outDir.appendingPathComponent("\(name).json"))
}

func run(engine: SpeechEngine, name: String, cleanup: TextCleanup?) async throws {
    var whole: [String: [String: Any]] = [:]
    var live: [String: [String: Any]] = [:]
    for c in clips {
        let samples = audio[c.id]!
        let w = try await engine.transcribe(samples)
        var wt = w.text
        if let cleanup { wt = cleanup.apply(wt) }
        whole[c.id] = ["text": wt, "seconds": w.seconds, "replaced": w.vocabularyReplacements]

        var phrases: [String] = []
        var last = 0.0
        var total = 0.0
        let ranges = phraseRanges(of: samples)
        for r in ranges {
            let t = try await engine.transcribe(Array(samples[r]))
            phrases.append(cleanup.map { $0.apply(t.text) } ?? t.text.trimmingCharacters(in: .whitespaces))
            last = t.seconds
            total += t.seconds
        }
        live[c.id] = ["text": TextCleanup.joinAll(phrases), "seconds": last, "total": total, "phrases": ranges.count]
    }
    try write(name, whole)
    try write(name + "+live", live)
    FileHandle.standardError.write("  wrote \(name) and \(name)+live\n".data(using: .utf8)!)
}

// --timings: write <model>.timings.json with each clip's text and token start/end times, then stop.
if CommandLine.arguments.contains("--timings") {
    for model in models {
        let engine = try await SpeechEngine.load(model)
        var out: [String: [String: Any]] = [:]
        for c in clips {
            let t = try await engine.transcribe(audio[c.id]!, boost: false)
            out[c.id] = ["text": t.text, "tokens": t.tokens.map { [$0.token, $0.startTime, $0.endTime] as [Any] }]
        }
        try write(model.rawValue + ".timings", out)
        FileHandle.standardError.write("  wrote \(model.rawValue).timings\n".data(using: .utf8)!)
    }
    exit(0)
}

for model in models {
    let t0 = Date()
    let engine = try await SpeechEngine.load(model)
    FileHandle.standardError.write("\(model.rawValue): loaded in \(String(format: "%.1f", Date().timeIntervalSince(t0))) s\n".data(using: .utf8)!)
    try await run(engine: engine, name: model.rawValue + suffix, cleanup: nil)
    if !wordList.isEmpty, model != .unified {
        try await engine.setVocabulary(wordList)
        try await run(engine: engine, name: model.rawValue + "+vocab" + suffix, cleanup: TextCleanup(removeFillers: false, wordList: wordList))
    }
}
