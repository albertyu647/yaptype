import AVFoundation
import CoreAudio

/// Microphone capture as 16 kHz mono Float32 chunks.
///
/// macOS takes about 0.2 s from "start the microphone" to the first sound (much longer right after a
/// headset change), and words spoken in that gap are lost. So:
/// - the app starts the microphone first thing when the talk key goes down, before any other work;
/// - sound that arrives before a dictation is attached is held and handed over on `attach`;
/// - after a dictation the microphone can stay on for a while (`stop(keepReady:)`), so the next one
///   starts at once and even gets the last 0.4 s before the key was pressed. Nothing is kept outside a
///   dictation except that 0.4 s, in memory. Not done with Bluetooth mics, since an open Bluetooth mic
///   lowers the headset's sound quality.
///
/// Starting and stopping happen on a queue of their own, never on the main thread: asking macOS for the
/// microphone can take many seconds, and on the main thread that froze yaptype.
final class Recorder: @unchecked Sendable {
    private let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
    private let queue = DispatchQueue(label: "yaptype.microphone", qos: .userInteractive)
    private static let preRoll = 6_400  // 0.4 s at 16 kHz

    // Only touched on `queue`.
    private var engine: AVAudioEngine?
    private var running = false
    private var stale = false  // the audio devices changed: build a new engine next time
    private var bluetooth = false
    private var generation = 0  // bumped by every start, so a delayed stop knows it's out of date
    private var observer: NSObjectProtocol?

    // Shared with the audio thread, under `lock`.
    private let lock = NSLock()
    private var pendingStarts = 0
    private var capturing = false
    private var sink: (([Float]) -> Void)?
    private var held: [Float] = []
    private var ring: [Float] = []
    private var keyAt: Date?

    /// A start that hasn't finished yet (macOS is slow to hand over the microphone).
    var isStarting: Bool { lock.withLock { pendingStarts > 0 } }

    static func requestPermission(_ done: @escaping (Bool) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: done(true)
        case .notDetermined: AVCaptureDevice.requestAccess(for: .audio) { ok in DispatchQueue.main.async { done(ok) } }
        default: done(false)
        }
    }

    /// Start capturing; `done` runs on the main thread with nil once the microphone is on, or the error.
    /// `keyAt` is when the talk key went down, for the log.
    func start(keyAt: Date?, _ done: @escaping @Sendable (Error?) -> Void) {
        lock.withLock {
            pendingStarts += 1
            capturing = true
            sink = nil
            held = ring  // empty unless the microphone was kept on
            ring = []
            self.keyAt = held.isEmpty ? keyAt : nil  // kept on: no wait to time
        }
        queue.async { [self] in
            generation += 1
            var failure: Error?
            if running {
                let had = lock.withLock { held.count }
                YapLog.write("mic: already on, \(had * 1000 / 16_000) ms from before the key")
                lock.withLock { self.keyAt = nil }
            } else {
                do { try startEngine() } catch { failure = error }
            }
            lock.withLock { pendingStarts -= 1 }
            DispatchQueue.main.async { done(failure) }
        }
    }

    /// Where the sound goes from now on, starting with what was held since `start`.
    func attach(_ to: @escaping ([Float]) -> Void) {
        lock.withLock {
            guard capturing else { return }
            if !held.isEmpty { to(held); held = [] }
            sink = to
        }
    }

    /// Stop capturing. The microphone stays on `keepReady` seconds more (0: off now), unless it's Bluetooth.
    func stop(keepReady: TimeInterval = 0) {
        lock.withLock {
            capturing = false
            sink = nil
            held = []
            keyAt = nil
        }
        queue.async { [self] in
            guard running else { return }
            guard keepReady > 0, !bluetooth, !stale else { return stopEngine() }
            let g = generation
            queue.asyncAfter(deadline: .now() + keepReady) { [self] in
                if generation == g, !lock.withLock({ capturing }) { stopEngine() }
            }
        }
    }

    private func startEngine() throws {
        if engine == nil || stale { makeEngine() }
        guard let engine else { return }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            stale = true
            throw NSError(domain: "yaptype", code: 2, userInfo: [NSLocalizedDescriptionKey: "No microphone input"])
        }
        // Each tap has its own converter, so the audio thread never sees one being replaced.
        guard let converter = AVAudioConverter(from: format, to: target) else {
            throw NSError(domain: "yaptype", code: 3, userInfo: [NSLocalizedDescriptionKey: "Can't read this microphone's format"])
        }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            self?.convert(buffer, with: converter)
        }
        engine.prepare()
        do { try engine.start() } catch {
            input.removeTap(onBus: 0)
            stale = true
            throw error
        }
        running = true
        bluetooth = Self.defaultInputIsBluetooth()
    }

    /// Stop the audio first, then take the tap off. The other order changes the audio graph while macOS's
    /// audio thread is still delivering sound to it, which crashed the app once (1.0.3, EXC_BAD_ACCESS at 0
    /// on com.apple.audio.IOThread.client).
    private func stopEngine() {
        guard running, let engine else { return }
        running = false
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        lock.withLock { ring = [] }
    }

    /// A new engine picks up a newly plugged-in or chosen microphone.
    private func makeEngine() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        if let old = engine, running { old.stop(); old.inputNode.removeTap(onBus: 0); running = false }
        let e = AVAudioEngine()
        engine = e
        stale = false
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: e, queue: nil) { [weak self] _ in
            self?.queue.async { self?.devicesChanged(e) }
        }
    }

    /// Headphones plugged in or out, another mic chosen, or the Mac woke up: macOS has stopped the engine.
    private func devicesChanged(_ e: AVAudioEngine) {
        guard e === engine else { return }
        YapLog.write("mic: audio devices changed")
        if running { e.inputNode.removeTap(onBus: 0); running = false }
        stale = true
        lock.withLock { ring = [] }
        if lock.withLock({ capturing }) {
            do { try startEngine() } catch { YapLog.write("mic: didn't restart after the change: \(error.localizedDescription)") }
        }
    }

    /// Audio thread.
    private func convert(_ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter) {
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
        let chunk = Array(UnsafeBufferPointer(start: ch[0], count: Int(out.frameLength)))
        var firstAfter: Date?
        lock.withLock {
            if capturing {
                if let k = keyAt { firstAfter = k; keyAt = nil }
                if let sink { sink(chunk) } else { held += chunk }
            } else {
                ring += chunk
                if ring.count > Self.preRoll { ring.removeFirst(ring.count - Self.preRoll) }
            }
        }
        if let k = firstAfter {
            YapLog.write("mic: first sound \(Int(Date().timeIntervalSince(k) * 1000)) ms after the key")
        }
    }

    private static func defaultInputIsBluetooth() -> Bool {
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr else { return false }
        var transport = UInt32(0)
        size = UInt32(MemoryLayout<UInt32>.size)
        address.mSelector = kAudioDevicePropertyTransportType
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &transport) == noErr else { return false }
        return transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
    }
}
