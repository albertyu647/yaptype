import Foundation

/// Speech-level loudness normalization: measure the level of the loud (speech) frames and scale the
/// clip so speech sits at `targetDB` dBFS, never boosting by more than `maxGainDB`. Hard-clips at ±1.
public enum Loudness {
    /// Level of the 90th-percentile 20 ms frame, in dBFS (roughly "how loud the speech is").
    public static func speechLevelDB(_ x: [Float]) -> Float {
        let frame = 320
        guard x.count >= frame else { return -120 }
        var levels: [Float] = []
        var i = 0
        while i + frame <= x.count {
            var s: Float = 0
            for j in i..<(i + frame) { s += x[j] * x[j] }
            levels.append(10 * log10(s / Float(frame) + 1e-12))
            i += frame
        }
        levels.sort()
        return levels[min(levels.count - 1, Int(0.9 * Float(levels.count)))]
    }

    public static func normalize(_ x: [Float], targetDB: Float = -20, maxGainDB: Float = 30) -> [Float] {
        let gainDB = min(maxGainDB, targetDB - speechLevelDB(x))
        let g = pow(10, gainDB / 20)
        return x.map { max(-1, min(1, $0 * g)) }
    }
}
