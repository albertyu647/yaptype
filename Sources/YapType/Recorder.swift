import AVFoundation

/// Microphone capture as 16 kHz mono Float32 chunks. The engine runs only while fn is held,
/// so the mic indicator is on only while you dictate.
///
/// Starting and stopping happen on a queue of their own, never on the main thread: asking macOS for the
/// microphone can take many seconds (after headphones connect or disconnect, or when the audio system is
/// busy), and on the main thread that froze yaptype until macOS called it not responding.
final class Recorder: @unchecked Sendable {
    /// Called on a background audio thread with new 16 kHz samples.
    var onSamples: (([Float]) -> Void)?

    private var engine = AVAudioEngine()
    private var converter: AVAudioConverter?
    private let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
    private var isRunning = false  // only touched on `queue`
    private let queue = DispatchQueue(label: "yaptype.microphone", qos: .userInteractive)
    private let lock = NSLock()
    private var pendingStarts = 0
    /// A start that hasn't finished yet (macOS is slow to hand over the microphone).
    var isStarting: Bool { lock.withLock { pendingStarts > 0 } }

    static func requestPermission(_ done: @escaping (Bool) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: done(true)
        case .notDetermined: AVCaptureDevice.requestAccess(for: .audio) { ok in DispatchQueue.main.async { done(ok) } }
        default: done(false)
        }
    }

    /// Start the microphone; `done` runs on the main thread with nil once it's listening, or the error.
    func start(_ done: @escaping @Sendable (Error?) -> Void) {
        lock.withLock { pendingStarts += 1 }
        queue.async { [self] in
            var failure: Error?
            do { try startNow() } catch { failure = error }
            lock.withLock { pendingStarts -= 1 }
            DispatchQueue.main.async { done(failure) }
        }
    }

    /// Stop after any start still in progress.
    func stop() {
        queue.async { [self] in stopNow() }
    }

    private func startNow() throws {
        guard !isRunning else { return }
        engine = AVAudioEngine()  // fresh each time, so a newly plugged-in or chosen mic is picked up
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw NSError(domain: "yaptype", code: 2, userInfo: [NSLocalizedDescriptionKey: "No microphone input"])
        }
        converter = AVAudioConverter(from: format, to: target)
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            self?.convert(buffer)
        }
        engine.prepare()
        try engine.start()
        isRunning = true
    }

    /// Stop the audio first, then take the tap off. The other order changes the audio graph while macOS's
    /// audio thread is still delivering sound to it, and once in a while that thread calls into the
    /// removed tap and crashes the app (crash report of 15 Dec 2026: EXC_BAD_ACCESS at 0 on
    /// com.apple.audio.IOThread.client, while this queue was in AVAudioEngine.stop).
    private func stopNow() {
        guard isRunning else { return }
        isRunning = false
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        engine.reset()
    }

    private func convert(_ buffer: AVAudioPCMBuffer) {
        guard let converter else { return }
        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 32)
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
        var fed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if fed {
                status.pointee = .noDataNow
                return nil
            }
            fed = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, out.frameLength > 0, let ch = out.floatChannelData else { return }
        onSamples?(Array(UnsafeBufferPointer(start: ch[0], count: Int(out.frameLength))))
    }
}
