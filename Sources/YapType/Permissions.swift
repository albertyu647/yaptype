import AVFoundation
import AppKit
import ServiceManagement

/// What macOS lets yaptype do, and where in System Settings to change it. Nothing here asks on its
/// own: the setup window asks when you click its buttons.
enum Permissions {
    static var microphone: AVAuthorizationStatus { AVCaptureDevice.authorizationStatus(for: .audio) }
    static var accessibility: Bool { AXIsProcessTrusted() }
    static var inputMonitoring: Bool { CGPreflightListenEventAccess() }

    static func askMicrophone(_ done: @escaping @MainActor (Bool) -> Void) {
        AVCaptureDevice.requestAccess(for: .audio) { ok in DispatchQueue.main.async { done(ok) } }
    }

    /// Shows macOS's own "would like to control this computer" box and puts yaptype in the list.
    static func askAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func askInputMonitoring() { _ = CGRequestListenEventAccess() }

    enum Pane: String {
        case microphone = "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
        case accessibility = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        case inputMonitoring = "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
        case keyboard = "x-apple.systempreferences:com.apple.Keyboard-Settings.extension"
    }

    static func open(_ pane: Pane) {
        if let url = URL(string: pane.rawValue) { NSWorkspace.shared.open(url) }
    }

    /// System Settings → Keyboard → "Press 🌐 key to": 0 Do Nothing, 1 Change Input Source,
    /// 2 Show Emoji & Symbols, 3 Start Dictation. nil: never changed (macOS's default does something).
    static var globeKeyAction: Int? {
        CFPreferencesAppSynchronize("com.apple.HIToolbox" as CFString)
        return CFPreferencesCopyAppValue("AppleFnUsageType" as CFString, "com.apple.HIToolbox" as CFString) as? Int
    }

    static var globeKeyDoesNothing: Bool { globeKeyAction == 0 }

    static var globeKeyActionName: String {
        switch globeKeyAction {
        case 1: return "Change Input Source"
        case 2: return "Show Emoji & Symbols"
        case 3: return "Start Dictation"
        default: return "do something else"
        }
    }

    // MARK: open at login

    static var opensAtLogin: Bool { SMAppService.mainApp.status == .enabled }

    static func setOpensAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            YapLog.write("login item: \(error.localizedDescription)")
        }
    }
}

/// yaptype has to live in Applications: run from the disk image or Downloads, it disappears when the
/// image is ejected, and macOS may run it from a hidden temporary copy.
enum AppMover {
    static var isInApplications: Bool {
        let path = Bundle.main.bundlePath
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return path.hasPrefix("/Applications/") || path.hasPrefix(home + "/Applications/")
    }

    /// Where it's running from, in words.
    static var whereItIs: String {
        let path = Bundle.main.bundlePath
        if path.hasPrefix("/Volumes/") || path.contains("/AppTranslocation/") { return "the disk image you downloaded" }
        if path.contains("/Downloads/") { return "your Downloads folder" }
        return "a folder outside Applications"
    }

    /// Copy to /Applications (or ~/Applications if that isn't writable), then quit and open the copy.
    static func moveAndRelaunch() throws {
        let fm = FileManager.default
        var dest = URL(fileURLWithPath: "/Applications/yaptype.app")
        if !fm.isWritableFile(atPath: "/Applications") {
            let mine = fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
            try fm.createDirectory(at: mine, withIntermediateDirectories: true)
            dest = mine.appendingPathComponent("yaptype.app")
        }
        if fm.fileExists(atPath: dest.path) { try fm.trashItem(at: dest, resultingItemURL: nil) }
        // A plain copy keeps its attributes, including the approval you gave when you first opened it.
        try fm.copyItem(at: Bundle.main.bundleURL, to: dest)
        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
        relaunch.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", dest.path]
        try relaunch.run()
        NSApp.terminate(nil)
    }
}
