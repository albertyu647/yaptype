import AVFoundation
import Foundation

/// Saved dictations ("Keep recordings"), with limits so they can't pile up:
/// - audio is stored losslessly compressed (Apple Lossless, about 3× smaller than WAV, same samples);
/// - audio of a dictation you didn't change goes after 7 days, of one you corrected after 30
///   (corrected ones are the useful test cases);
/// - past the space limit, the oldest audio goes first;
/// - the text notes (meta.json, about 1–2 KB each) stay until you delete them.
enum Recordings {
    static let untouchedDays = 7.0
    static let correctedDays = 30.0

    static func save(audio: [Float], meta: [String: Any], to dir: URL) {
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        do {
            try writeLossless(audio, to: dir.appendingPathComponent("audio.m4a"))
        } catch {
            YapLog.write("recordings: couldn't save audio (\(error.localizedDescription))")
        }
        if let data = try? JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: dir.appendingPathComponent("meta.json"))
        }
    }

    static func writeLossless(_ samples: [Float], to url: URL) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatAppleLossless, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1,
            AVEncoderBitDepthHintKey: 16,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(samples.count)),
              let ch = buf.floatChannelData else { return }
        samples.withUnsafeBufferPointer { ch[0].update(from: $0.baseAddress!, count: samples.count) }
        buf.frameLength = AVAudioFrameCount(samples.count)
        try file.write(from: buf)
    }

    private struct Item {
        let audio: URL, size: Int64, date: Date, corrected: Bool
    }

    private static func audioFiles() -> [Item] {
        let fm = FileManager.default
        let dirs = (try? fm.contentsOfDirectory(at: Settings.recordingsDir, includingPropertiesForKeys: nil)) ?? []
        var items: [Item] = []
        for dir in dirs {
            for name in ["audio.m4a", "audio.wav"] {
                let url = dir.appendingPathComponent(name)
                guard let v = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
                      let size = v.fileSize, let date = v.contentModificationDate else { continue }
                items.append(Item(audio: url, size: Int64(size), date: date, corrected: wasCorrected(dir)))
            }
        }
        return items
    }

    private static func wasCorrected(_ dir: URL) -> Bool {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("meta.json")),
              let meta = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let after = meta["after_edits"] as? [String: Any],
              let changed = after["changed"] as? [Any] else { return false }
        return !changed.isEmpty
    }

    /// Apply the rules above. Runs at launch and after every saved dictation (off the main thread).
    static func enforceLimits(limitMB: Int, now: Date = Date()) {
        let fm = FileManager.default
        var kept: [Item] = []
        var removed = 0
        for item in audioFiles() {
            let days = now.timeIntervalSince(item.date) / 86_400
            if days > (item.corrected ? correctedDays : untouchedDays) {
                try? fm.removeItem(at: item.audio)
                removed += 1
            } else {
                kept.append(item)
            }
        }
        let limit = Int64(limitMB) * 1_000_000
        var total = kept.reduce(0) { $0 + $1.size }
        for item in kept.sorted(by: { $0.date < $1.date }) where total > limit {
            try? fm.removeItem(at: item.audio)
            total -= item.size
            removed += 1
        }
        if removed > 0 { YapLog.write("recordings: deleted \(removed) old audio file(s)") }
    }

    /// Bytes on disk and number of saved dictations.
    static func usage() -> (bytes: Int64, count: Int) {
        let fm = FileManager.default
        let root = Settings.recordingsDir
        let dirs = ((try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey])) ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        var bytes: Int64 = 0
        if let e = fm.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey]) {
            for case let url as URL in e {
                bytes += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
        }
        return (bytes, dirs.count)
    }

    /// Moves every saved dictation to the Trash.
    static func deleteAll() throws {
        let fm = FileManager.default
        for url in try fm.contentsOfDirectory(at: Settings.recordingsDir, includingPropertiesForKeys: nil) {
            try fm.trashItem(at: url, resultingItemURL: nil)
        }
    }
}
