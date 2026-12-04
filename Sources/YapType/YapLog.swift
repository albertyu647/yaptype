import AVFoundation
import AppKit

/// ~/Library/Logs/yaptype.log: permission state and key events, never what was said.
enum YapLog {
    static let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/yaptype.log")

    static func write(_ s: String) {
        let line = ISO8601DateFormatter().string(from: Date()) + " " + s + "\n"
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close()
        } else {
            try? line.data(using: .utf8)!.write(to: url)
        }
    }

    /// Keep the log small: past 1 MB, only its last 256 KB stays.
    static func trim() {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 1_000_000,
              let data = try? Data(contentsOf: url) else { return }
        try? data.suffix(256_000).write(to: url)
    }

    static func permissions(fnRunning: Bool) {
        let mic: String
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: mic = "granted"
        case .denied: mic = "denied"
        case .restricted: mic = "restricted"
        case .notDetermined: mic = "not asked yet"
        @unknown default: mic = "unknown"
        }
        write("permissions: microphone=\(mic) accessibility=\(AXIsProcessTrusted()) inputMonitoring=\(CGPreflightListenEventAccess()) fnListener=\(fnRunning) inFieldText=\(FieldWriter.isSelected)")
    }
}
