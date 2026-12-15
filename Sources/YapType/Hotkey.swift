import AppKit
import CoreGraphics

/// Marker put on every key event yaptype types, so the tap can tell them from the user's own typing.
let yapEventMarker: Int64 = 0x5941_5054  // "YAPT"

/// Watches the talk key (fn, right Option or right Command) with an event tap, and reports any real key
/// press, so a dictation can be cancelled when fn was meant as a modifier (fn+arrow, fn+F-key) and so
/// live edits can stop when the user starts typing.
///
/// With Accessibility allowed, the tap is an ordinary (pass-through) tap, which needs nothing else.
/// Otherwise it falls back to a listen-only tap, which needs Input Monitoring.
/// The tap runs on its own thread, so a busy main thread can never hold up anyone's typing.
final class FnKeyMonitor: @unchecked Sendable {
    var onFnDown: (() -> Void)?
    var onFnUp: (() -> Void)?
    var onOtherKey: (() -> Void)?

    /// Which key counts as the talk key (read on the tap thread).
    var key: TalkKey {
        get { lock.withLock { _key } }
        set { lock.withLock { _key = newValue; keyDown = false } }
    }

    private let lock = NSLock()
    private var _key: TalkKey = .fn
    private var tap: CFMachPort?
    private var thread: Thread?
    private var keyDown = false
    private var _downAt: Date?
    /// When the talk key last went down (read by the recorder's log, to time the first sound).
    var lastDownAt: Date? { lock.withLock { _downAt } }

    var isRunning: Bool { lock.withLock { tap != nil } }

    /// Returns false while macOS doesn't allow it yet (call again later; it's cheap).
    func start() -> Bool {
        if isRunning { return true }
        let trusted = AXIsProcessTrusted()
        guard trusted || CGPreflightListenEventAccess() else { return false }
        let mask = (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            Unmanaged<FnKeyMonitor>.fromOpaque(refcon!).takeUnretainedValue().handle(type: type, event: event)
            return Unmanaged.passUnretained(event)
        }
        let me = Unmanaged.passUnretained(self).toOpaque()
        var made = trusted
            ? CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                eventsOfInterest: CGEventMask(mask), callback: callback, userInfo: me)
            : nil
        if made == nil, CGPreflightListenEventAccess() {
            made = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                     eventsOfInterest: CGEventMask(mask), callback: callback, userInfo: me)
        }
        guard let tap = made else { return false }
        lock.withLock { self.tap = tap }
        let t = Thread {
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            CFRunLoopRun()
        }
        t.name = "yaptype key tap"
        t.qualityOfService = .userInteractive
        t.start()
        thread = t
        YapLog.write("key tap running (\(trusted ? "accessibility" : "input monitoring"))")
        return true
    }

    private func main(_ f: (() -> Void)?) {
        guard let f else { return }
        DispatchQueue.main.async(execute: f)
    }

    private func handle(type: CGEventType, event: CGEvent) {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap = lock.withLock({ tap }) { CGEvent.tapEnable(tap: tap, enable: true) }
        case .flagsChanged:
            let k = key
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            let (wanted, down): (Int64, Bool)
            switch k {
            case .fn: (wanted, down) = (63, event.flags.contains(.maskSecondaryFn))
            case .rightOption: (wanted, down) = (61, event.flags.rawValue & 0x40 != 0)  // NX_DEVICERALTKEYMASK
            case .rightCommand: (wanted, down) = (54, event.flags.rawValue & 0x10 != 0)  // NX_DEVICERCMDKEYMASK
            }
            // Arrow keys also carry the fn flag, so check the key itself.
            guard code == wanted else {
                if lock.withLock({ keyDown }) { main(onOtherKey) }  // another modifier while holding it
                return
            }
            let was = lock.withLock { () -> Bool in
                let w = keyDown
                keyDown = down
                if down && !w { _downAt = Date() }
                return w
            }
            if down && !was {
                main(onFnDown)
            } else if !down && was {
                main(onFnUp)
            }
        case .keyDown:
            if event.getIntegerValueField(.eventSourceUserData) == yapEventMarker { return }
            main(onOtherKey)
        default:
            break
        }
    }
}
