import Foundation

/// Cuts a live 16 kHz mono stream into phrases at pauses, so each finished phrase can be
/// transcribed and typed while the user keeps talking.
///
/// Works on 20 ms frames. A frame counts as speech when its level is well above the recent
/// noise floor (the 10th percentile of the last ~10 s of frame levels). Levels are relative,
/// so a quiet microphone does not stop it from finding pauses. A phrase is closed in the
/// middle of a pause once the pause has lasted `pauseSeconds` and the phrase is at least
/// `minPhraseSeconds` long. Very long phrases are cut at their quietest recent frame.
///
/// This only decides *where to cut*. It never decides that there was no speech: whatever the
/// recognizer hears is kept.
public struct PhraseSegmenter {
    public struct Config: Sendable {
        public var pauseSeconds: Double = 0.5
        public var minPhraseSeconds: Double = 1.0
        public var maxPhraseSeconds: Double = 20.0
        public var marginDB: Float = 10
        public var absoluteFloorDB: Float = -70
        public var hangoverFrames = 3
        public init() {}
    }

    public static let sampleRate = 16_000
    public static let frame = 320  // 20 ms

    public let config: Config
    private var pending: [Float] = []
    private var levels: [Float] = []  // dBFS per frame, whole recording
    private var floorDB: Float?
    private var hang = 0
    private var silentRun = 0
    private var phraseStartFrame = 0
    private var phraseHasSpeech = false
    public private(set) var framesSeen = 0
    public private(set) var anySpeech = false

    public init(config: Config = Config()) {
        self.config = config
    }

    /// Feed new audio. Returns the sample indices where phrases were closed.
    public mutating func feed(_ samples: [Float]) -> [Int] {
        pending.append(contentsOf: samples)
        var cuts: [Int] = []
        let need = Int((config.pauseSeconds / 0.02).rounded())
        let minFrames = Int(config.minPhraseSeconds / 0.02)
        let maxFrames = Int(config.maxPhraseSeconds / 0.02)
        var offset = 0
        while pending.count - offset >= Self.frame {
            var sum: Float = 0
            for i in offset..<(offset + Self.frame) { sum += pending[i] * pending[i] }
            offset += Self.frame
            let db = 10 * log10(sum / Float(Self.frame) + 1e-12)
            levels.append(db)
            let i = framesSeen
            framesSeen += 1
            if i % 10 == 0 || floorDB == nil {
                let recent = levels.suffix(500).sorted()
                floorDB = recent[recent.count / 10]
            }
            let threshold = max((floorDB ?? -90) + config.marginDB, config.absoluteFloorDB)
            var speech = false
            if db > threshold {
                speech = true
                hang = config.hangoverFrames
            } else if hang > 0 {
                speech = true
                hang -= 1
            }
            if speech {
                phraseHasSpeech = true
                anySpeech = true
                silentRun = 0
            } else {
                silentRun += 1
                if phraseHasSpeech, silentRun == need, i - phraseStartFrame >= minFrames {
                    let cut = i - need / 2
                    cuts.append(cut * Self.frame)
                    phraseStartFrame = cut
                    phraseHasSpeech = false
                }
            }
            if i - phraseStartFrame >= maxFrames {
                // Too long without a pause: cut at the quietest frame of the last 2 s.
                let lo = max(phraseStartFrame + minFrames, i - 100)
                var best = i
                var bestDB = Float.greatestFiniteMagnitude
                for f in lo...i where levels[f] < bestDB {
                    bestDB = levels[f]
                    best = f
                }
                cuts.append(best * Self.frame)
                phraseStartFrame = best
                phraseHasSpeech = true
            }
        }
        pending.removeFirst(offset)
        return cuts
    }

    /// True when any frame between these sample indices was speech-level.
    public func hasSpeech(from start: Int, to end: Int) -> Bool {
        guard let floorDB else { return false }
        let a = max(0, start / Self.frame)
        let b = min(levels.count, end / Self.frame)
        guard a < b else { return false }
        let threshold = max(floorDB + config.marginDB, config.absoluteFloorDB)
        return levels[a..<b].contains { $0 > threshold }
    }
}

/// Offline helper: the phrases a live session would have produced for a whole recording,
/// fed in `chunk`-sized pieces like a microphone would.
public func phraseRanges(of samples: [Float], config: PhraseSegmenter.Config = .init(), chunk: Int = 1600) -> [Range<Int>] {
    var seg = PhraseSegmenter(config: config)
    var cuts: [Int] = []
    var i = 0
    while i < samples.count {
        let j = min(samples.count, i + chunk)
        cuts += seg.feed(Array(samples[i..<j]))
        i = j
    }
    var ranges: [Range<Int>] = []
    var start = 0
    for c in cuts where c > start {
        ranges.append(start..<min(c, samples.count))
        start = c
    }
    if start < samples.count { ranges.append(start..<samples.count) }
    return ranges
}
