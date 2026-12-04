import AVFoundation
import AppKit
import SwiftUI
import YapCore

enum ModelPhase: Equatable {
    case missing, downloading(Double), preparing, ready, failed(String)
}

/// What the windows show: permissions, the model, the dictionary. AppDelegate owns the real work and
/// plugs it in through the closures.
@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    @Published var mic = Permissions.microphone
    @Published var accessibility = Permissions.accessibility
    @Published var keyListening = false
    @Published var globeAction: Int? = Permissions.globeKeyAction
    @Published var talkKey = Settings.talkKey
    @Published var talkKeySeenAt: Date?
    @Published var model: ModelPhase = .missing
    @Published var wordList: [WordListEntry] = []
    @Published var setupStep: SetupStep?
    @Published var showInputMonitoringStep = false
    @Published var moveSkipped = false
    @Published var tryText = ""
    @Published var usage: (bytes: Int64, count: Int) = (0, 0)
    /// Words-in-the-text-box is switched on in macOS (you clicked Enable in System Settings).
    @Published var liveText = FieldWriter.isEnabled
    /// yaptype asked macOS to turn it on and is waiting for that click.
    @Published var liveTextPending = false

    var startKeyListener: () -> Bool = { false }
    var downloadModel: () -> Void = {}
    var wordListChanged: ([WordListEntry]) -> Void = { _ in }
    var talkKeyChanged: (TalkKey) -> Void = { _ in }
    var modelChanged: () -> Void = {}
    var liveTextChanged: (Bool) -> Void = { _ in }
    var requestLiveText: () -> Void = {}

    /// For screenshots: show this state instead of asking macOS.
    var frozen = false

    func refresh() {
        guard !frozen else { return }
        mic = Permissions.microphone
        accessibility = Permissions.accessibility
        if !keyListening { keyListening = startKeyListener() }
        // Accessibility alone normally lets yaptype notice the talk key; if it didn't, ask for Input Monitoring too.
        if accessibility && !keyListening { showInputMonitoringStep = true }
        if setupStep != nil { globeAction = Permissions.globeKeyAction }
        // Also while it's wanted but not on yet: Enable can be clicked any time, even after a restart.
        if liveTextPending || setupStep == .liveText || Windows.anyOpen || (Settings.inFieldText && !liveText) {
            let on = FieldWriter.isEnabled
            if on != liveText {
                liveText = on
                if on {
                    liveTextPending = false
                    if Settings.inFieldText { FieldWriter.select() }
                    YapLog.write("live text: turned on")
                }
            }
        }
    }

    var globeOK: Bool { talkKey != .fn || globeAction == 0 }

    var steps: [SetupStep] {
        SetupStep.allCases.filter { s in
            switch s {
            case .move: return !AppMover.isInApplications && !moveSkipped
            case .inputMonitoring: return showInputMonitoringStep
            default: return true
            }
        }
    }

    func isDone(_ s: SetupStep) -> Bool {
        switch s {
        case .welcome, .done: return true
        case .move: return AppMover.isInApplications
        case .microphone: return mic == .authorized
        case .accessibility: return accessibility
        case .inputMonitoring: return keyListening
        case .talkKey: return keyListening && globeOK && talkKeySeenAt != nil
        case .model: return model == .ready
        case .liveText: return liveText
        case .tryIt: return !tryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    /// Something dictation needs is missing, so the setup window should come up.
    var needsSetup: Bool {
        !Settings.setupDone || mic != .authorized || !accessibility || !keyListening || model == .missing
    }

    /// First step that isn't done yet.
    var firstOpenStep: SetupStep {
        if !Settings.setupDone && setupStep == nil && !frozen { return .welcome }
        return steps.first { $0 != .welcome && !isDone($0) } ?? .done
    }

    func refreshUsage() {
        guard !frozen else { return }
        DispatchQueue.global(qos: .utility).async {
            let u = Recordings.usage()
            DispatchQueue.main.async { self.usage = u }
        }
    }
}

/// The app's two windows. While one is open yaptype shows in the Dock, so it's easy to find again.
@MainActor
enum Windows {
    private static var open: [String: NSWindow] = [:]
    static var onClose: [String: () -> Void] = [:]

    static func show<V: View>(_ id: String, title: String, content: () -> V) {
        if let w = open[id] { bringFront(w); return }
        let host = NSHostingController(rootView: content())
        let w = NSWindow(contentViewController: host)
        w.styleMask = [.titled, .closable, .miniaturizable]
        w.title = title
        w.isReleasedWhenClosed = false
        w.center()
        open[id] = w
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
            MainActor.assumeIsolated {
                open[id] = nil
                onClose[id]?()
                if open.isEmpty { NSApp.setActivationPolicy(.accessory) }
            }
        }
        NSApp.setActivationPolicy(.regular)
        bringFront(w)
    }

    static func bringFront(_ w: NSWindow) {
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    static func front(_ id: String) { if let w = open[id] { bringFront(w) } }
    static func close(_ id: String) { open[id]?.close() }
    static func window(_ id: String) -> NSWindow? { open[id] }
    static var anyOpen: Bool { !open.isEmpty }
}
