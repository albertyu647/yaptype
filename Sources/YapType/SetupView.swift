import AVFoundation
import AppKit
import SwiftUI
import YapCore

enum SetupStep: Int, CaseIterable, Identifiable {
    case welcome, move, microphone, accessibility, inputMonitoring, talkKey, model, liveText, tryIt, done
    var id: Int { rawValue }

    var label: String {
        switch self {
        case .welcome: return "Welcome"
        case .move: return "Move to Applications"
        case .microphone: return "Microphone"
        case .accessibility: return "Typing for you"
        case .inputMonitoring: return "Noticing the key"
        case .talkKey: return "Talk key"
        case .model: return "Voice model"
        case .liveText: return "Words as you talk"
        case .tryIt: return "Try it"
        case .done: return "Done"
        }
    }

    /// Steps that move on by themselves once done (you're usually in System Settings when they finish).
    var autoAdvances: Bool { [.microphone, .accessibility, .inputMonitoring, .talkKey, .model, .liveText].contains(self) }
}

let brand = Color(red: 0x34 / 255, green: 0x8F / 255, blue: 0x6B / 255)

/// Markdown in a plain string ("Click **Allow**").
func md(_ s: String) -> Text { Text(LocalizedStringKey(s)) }

struct SetupView: View {
    @ObservedObject var state: AppState
    var finish: (_ openAtLogin: Bool) -> Void
    @State private var step: SetupStep = .welcome
    @State private var openAtLogin = true

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                ScrollView { content.frame(maxWidth: .infinity, alignment: .leading).padding(28) }
                Divider()
                footer.padding(.horizontal, 20).padding(.vertical, 14)
            }
        }
        .frame(width: 760, height: 540)
        .tint(brand)
        .onAppear {
            step = state.setupStep ?? state.firstOpenStep
            state.setupStep = step
        }
        .onChange(of: step) { _, s in state.setupStep = s }
        .onChange(of: state.isDone(step)) { was, now in
            guard !was, now, step.autoAdvances else { return }
            // Come back from System Settings to show it worked, then move on.
            Windows.front("setup")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                if state.isDone(step) { next() }
            }
        }
    }

    // MARK: frame

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 30, height: 30)
                Text("yaptype").font(.system(size: 17, weight: .bold, design: .rounded))
            }
            .padding(.bottom, 14)
            ForEach(state.steps) { s in
                Button { if canVisit(s) { step = s } } label: {
                    HStack(spacing: 8) {
                        Image(systemName: icon(s))
                            .foregroundStyle(s == step ? brand : (state.isDone(s) && s.rawValue < step.rawValue ? .green : .secondary))
                            .frame(width: 16)
                        Text(s.label).foregroundStyle(s == step ? .primary : .secondary)
                            .fontWeight(s == step ? .semibold : .regular)
                        Spacer()
                    }
                    .padding(.vertical, 5).padding(.horizontal, 8)
                    .background(s == step ? brand.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer()
            Text("Everything runs on this Mac.").font(.caption).foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(width: 210)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.5))
    }

    private func icon(_ s: SetupStep) -> String {
        if s == step { return "arrow.right.circle.fill" }
        if s.rawValue < step.rawValue || (s != .welcome && s != .done && state.isDone(s)) {
            return state.isDone(s) ? "checkmark.circle.fill" : "exclamationmark.circle"
        }
        return "circle"
    }

    private func canVisit(_ s: SetupStep) -> Bool {
        s.rawValue <= step.rawValue || state.steps.filter { $0.rawValue < s.rawValue }.allSatisfy { state.isDone($0) }
    }

    private var footer: some View {
        HStack {
            if let i = state.steps.firstIndex(of: step), step != .welcome, step != .done {
                Text("Step \(i) of \(state.steps.count - 2)").font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if step != .welcome && step != .done {
                Button("Back") { back() }
            }
            switch step {
            case .welcome:
                Button("Start setup") { next() }.keyboardShortcut(.defaultAction).controlSize(.large).buttonStyle(.borderedProminent)
            case .done:
                Button("Finish") { finish(openAtLogin) }.keyboardShortcut(.defaultAction).controlSize(.large).buttonStyle(.borderedProminent)
            case .liveText:
                if !state.isDone(.liveText) {
                    Button("Skip") { Settings.inFieldText = false; next() }
                        .help("Words show in a small bubble instead, and are typed each time you pause. You can turn this on later in Settings.")
                }
                Button("Next") { next() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).disabled(!state.isDone(step))
            case .tryIt:
                if !state.isDone(.tryIt) { Button("Skip") { next() } }
                Button("Next") { next() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).disabled(!state.isDone(step))
            case .move:
                Button("Keep it where it is") { state.moveSkipped = true; next() }
            default:
                Button("Next") { next() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).disabled(!state.isDone(step))
            }
        }
    }

    private func next() {
        let s = state.steps
        if let i = s.firstIndex(of: step), i + 1 < s.count { step = s[i + 1] }
    }

    private func back() {
        let s = state.steps
        if let i = s.firstIndex(of: step), i > 0 { step = s[i - 1] }
    }

    // MARK: steps

    @ViewBuilder private var content: some View {
        switch step {
        case .welcome: welcome
        case .move: move
        case .microphone: microphone
        case .accessibility: accessibility
        case .inputMonitoring: inputMonitoring
        case .talkKey: talkKey
        case .model: model
        case .liveText: liveText
        case .tryIt: tryIt
        case .done: done
        }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 18) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 84, height: 84)
            Text("Talk, and it types.").font(.system(size: 28, weight: .bold, design: .rounded))
            md("Hold a key, say what you want to write, and let go. Your words appear wherever you're typing: email, Slack, ChatGPT, Notes, anywhere.")
                .font(.title3).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 8) {
                bullet("lock.fill", "Runs entirely on this Mac. Nothing you say is sent anywhere.")
                bullet("gift.fill", "Free. No account, no subscription.")
                bullet("clock.fill", "Setup takes about 3 minutes: two switches in System Settings and one download.")
            }
            md("Every step tells you exactly what to click. You can't break anything.").foregroundStyle(.secondary)
        }
    }

    private var move: some View {
        StepPage(title: "Move yaptype to Applications",
                 why: "yaptype is running from \(AppMover.whereItIs). It needs to be in your Applications folder to keep working after you restart your Mac.") {
            Numbered(["Click **Move to Applications** below.",
                      "yaptype closes and opens again by itself, from Applications. Setup continues where you left off."])
            Button("Move to Applications") {
                do { try AppMover.moveAndRelaunch() } catch { moveError = error.localizedDescription }
            }
            .controlSize(.large).buttonStyle(.borderedProminent)
            if let moveError {
                Problem("That didn't work (\(moveError)). Instead: open the yaptype disk image, drag **yaptype** onto the **Applications** folder next to it, then open yaptype from Applications.")
            }
        }
    }
    @State private var moveError: String?

    private var microphone: some View {
        StepPage(title: "Let yaptype hear you",
                 why: "yaptype only listens while you hold the talk key, and the audio never leaves your Mac.") {
            if state.mic == .denied || state.mic == .restricted {
                md("The microphone is switched off for yaptype. To switch it on:")
                Numbered(["Click **Open Microphone settings** below.",
                          "Find **yaptype** in the list and click its switch so it turns on (blue).",
                          "Come back to this window. It updates by itself."])
                Button("Open Microphone settings") { Permissions.open(.microphone) }
                    .controlSize(.large).buttonStyle(.borderedProminent)
            } else {
                Numbered(["Click **Allow microphone** below.",
                          "macOS asks: *“yaptype” would like to access the microphone.* Click **Allow**."])
                Button("Allow microphone") { Permissions.askMicrophone { _ in state.refresh() } }
                    .controlSize(.large).buttonStyle(.borderedProminent)
                    .disabled(state.mic == .authorized)
            }
            Status(done: state.mic == .authorized, waiting: "Waiting for the microphone switch…", ok: "Microphone allowed")
        }
    }

    private var accessibility: some View {
        StepPage(title: "Let yaptype type for you",
                 why: "This lets yaptype put your words into other apps and notice when you hold the talk key. macOS calls this permission “Accessibility”.") {
            Numbered(["Click **Open Accessibility settings** below.",
                      "If macOS shows a box saying yaptype *would like to control this computer*, click **Open System Settings**.",
                      "In the list, find **yaptype** and click its switch so it turns on (blue).",
                      "If your Mac asks, type your Mac password or use Touch ID.",
                      "Come back to this window. It moves on by itself."])
            Button("Open Accessibility settings") {
                Permissions.askAccessibility()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { Permissions.open(.accessibility) }
            }
            .controlSize(.large).buttonStyle(.borderedProminent)
            .disabled(state.accessibility)
            Hint("yaptype isn't in the list? Click the **+** button under the list, choose **Applications** on the left, select **yaptype** and click **Open**. Already on but not working? Select yaptype, click **−** to remove it, then click the button above again.")
            Status(done: state.accessibility, waiting: "Waiting for the Accessibility switch…", ok: "yaptype can type for you")
        }
    }

    private var inputMonitoring: some View {
        StepPage(title: "One more switch",
                 why: "On this Mac, yaptype also needs “Input Monitoring” to notice when you hold the talk key. It only looks for that one key.") {
            Numbered(["Click **Open Input Monitoring settings** below.",
                      "If macOS shows a box about receiving keystrokes, click **Open System Settings**.",
                      "Find **yaptype** in the list and click its switch so it turns on (blue).",
                      "If macOS asks to **Quit & Reopen** yaptype, click it. yaptype opens again right here."])
            Button("Open Input Monitoring settings") {
                Permissions.askInputMonitoring()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { Permissions.open(.inputMonitoring) }
            }
            .controlSize(.large).buttonStyle(.borderedProminent)
            .disabled(state.keyListening)
            Status(done: state.keyListening, waiting: "Waiting for the Input Monitoring switch…", ok: "yaptype can notice the talk key")
        }
    }

    private var talkKey: some View {
        StepPage(title: "Your talk key",
                 why: "Hold this key while you talk. Let go when you're done.") {
            Picker("", selection: Binding(get: { state.talkKey }, set: { state.talkKeyChanged($0) })) {
                ForEach(TalkKey.allCases) { Text($0.longName).tag($0) }
            }
            .pickerStyle(.radioGroup).labelsHidden()
            if state.talkKey == .fn && state.globeAction != 0 {
                Problem("Your Mac is set to **\(Permissions.globeKeyActionName)** when you press 🌐. That would pop up every time you talk. To turn it off:")
                Numbered(["Click **Open Keyboard settings** below.",
                          "Find **Press 🌐 key to** and choose **Do Nothing** from its menu.",
                          "Come back to this window."])
                Button("Open Keyboard settings") { Permissions.open(.keyboard) }.buttonStyle(.borderedProminent)
            } else {
                md("**Now test it:** press and hold **\(state.talkKey.name)** for a second, then let go.")
                Status(done: state.talkKeySeenAt != nil, waiting: "Waiting for you to hold \(state.talkKey.name)…",
                       ok: "Got it. That's your talk key.")
                Hint("Nothing happens? Many non-Apple keyboards don't send the fn key to the Mac. Pick **Right Option** above instead.")
            }
        }
    }

    private var model: some View {
        StepPage(title: "Download the voice model",
                 why: "This is the speech recognizer. It runs on your Mac's own chip, so after this download yaptype works without the internet.") {
            switch state.model {
            case .missing:
                Numbered(["Click **Download** below. It's about \(Settings.model.downloadMB + 100) MB, from Hugging Face.",
                          "Keep this window open. On a typical connection it takes 1–3 minutes."])
                Button("Download") { state.downloadModel() }.controlSize(.large).buttonStyle(.borderedProminent)
            case .downloading(let f):
                ProgressView(value: f) { Text("Downloading… \(Int(f * 100))%") }
                Hint("You can keep using your Mac. Don't close this window.")
            case .preparing:
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Getting the model ready for your Mac. The first time takes up to a minute.")
                }
            case .ready:
                EmptyView()
            case .failed(let why):
                Problem(why)
                Button("Try again") { state.downloadModel() }.controlSize(.large).buttonStyle(.borderedProminent)
            }
            Status(done: state.model == .ready, waiting: nil, ok: "Voice model ready")
        }
    }

    private var tryIt: some View {
        StepPage(title: "Try it", why: "Let's make sure everything works together.") {
            Numbered(["Click inside the box below, so you see a blinking cursor.",
                      "Hold **\(state.talkKey.name)** and say: *“Hello, this is my first try, exclamation mark.”*",
                      "Let go. Your words appear in the box."])
            TextEditor(text: $state.tryText)
                .font(.title3)
                .frame(height: 96)
                .padding(6)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.4)))
            Status(done: state.isDone(.tryIt), waiting: nil, ok: "It works. It works the same way in any app.")
            if !state.isDone(.tryIt) {
                Hint("Nothing appeared? Click in the box first, then hold the key the whole time you talk. A small bubble at the bottom of the screen shows that yaptype is listening.")
            }
        }
    }

    private var liveText: some View {
        StepPage(title: "Show your words as you talk",
                 why: "yaptype can write your words straight into the text box while you talk, the way Apple's dictation does. macOS asks you once before it allows this.") {
            Numbered(["Click **Turn on** below.",
                      "System Settings opens and asks if yaptype may enable “yaptype live text”. Click **Enable**."])
            if !state.liveText {
                Button(state.liveTextPending ? "Ask again" : "Turn on") {
                    Settings.inFieldText = true
                    state.requestLiveText()
                }
                .controlSize(.large).buttonStyle(.borderedProminent)
            }
            Status(done: state.liveText,
                   waiting: state.liveTextPending ? "Waiting for you to click Enable in System Settings…" : nil,
                   ok: "Turned on")
            if state.liveTextPending && !state.liveText {
                Hint("Don't see it? Look for the System Settings window, or click **Ask again**.")
            }
            Hint("macOS warns that the developer “can access anything you type”. It shows that for every input method. yaptype's doesn't receive your key presses: it writes the words you dictate and reads the text around them, so yaptype can notice when you fix a word. Nothing leaves your Mac.")
        }
    }

    private var done: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("You're all set.").font(.system(size: 28, weight: .bold, design: .rounded))
            HStack(spacing: 8) {
                md("yaptype lives in the menu bar at the top right of your screen. Look for")
                Image(nsImage: BrandGlyph.image(listening: false)).renderingMode(.template)
                Text("· click it for settings and your dictionary.")
            }
            VStack(alignment: .leading, spacing: 8) {
                bullet("keyboard", "Hold **\(state.talkKey.name)**, talk, let go. In any app.")
                bullet("textformat", "Say “comma”, “period”, “question mark” or “exclamation mark” for punctuation.")
                bullet("character.book.closed", "Fix a word it got wrong, and yaptype offers to remember it.")
            }
            Toggle("Open yaptype when I log in", isOn: $openAtLogin)
        }
    }

    private func bullet(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(brand).frame(width: 18)
            md(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: building blocks

struct StepPage<C: View>: View {
    let title: String
    let why: String
    @ViewBuilder var content: C

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.system(size: 24, weight: .bold, design: .rounded))
            md(why).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            content
        }
    }
}

struct Numbered: View {
    let items: [String]
    init(_ items: [String]) { self.items = items }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(items.enumerated()), id: \.offset) { i, s in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(i + 1)").font(.callout.weight(.bold)).foregroundStyle(.white)
                        .frame(width: 22, height: 22).background(brand, in: Circle())
                    md(s).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

struct Status: View {
    let done: Bool
    let waiting: String?
    let ok: String

    var body: some View {
        if done {
            Label(ok, systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.headline)
        } else if let waiting {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(waiting).foregroundStyle(.secondary)
            }
        }
    }
}

struct Hint: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "questionmark.circle").foregroundStyle(.secondary)
            md(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct Problem: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            md(text).fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// The menu bar mark: a speech bubble with sound bars and a text cursor (the app icon, in one color).
enum BrandGlyph {
    static func image(listening: Bool) -> NSImage {
        let img = NSImage(size: NSSize(width: 20, height: 16), flipped: true) { _ in
            let bubble = NSBezierPath(roundedRect: NSRect(x: 1, y: 1, width: 18, height: 11.5), xRadius: 3.5, yRadius: 3.5)
            let tail = NSBezierPath()
            tail.move(to: NSPoint(x: 4.5, y: 12)); tail.line(to: NSPoint(x: 4.5, y: 15.5)); tail.line(to: NSPoint(x: 8.5, y: 12))
            tail.close()
            NSColor.black.set()
            if listening {
                bubble.fill(); tail.fill()
                NSGraphicsContext.current?.compositingOperation = .destinationOut
            } else {
                bubble.lineWidth = 1.4; bubble.stroke()
                tail.fill()
            }
            for (x, h) in [(5.0, 3.0), (7.6, 5.4), (10.2, 2.2)] {
                NSBezierPath(roundedRect: NSRect(x: x - 0.75, y: 6.75 - h / 2, width: 1.5, height: h), xRadius: 0.75, yRadius: 0.75).fill()
            }
            NSBezierPath(roundedRect: NSRect(x: 13.6, y: 3.6, width: 1.6, height: 6.3), xRadius: 0.8, yRadius: 0.8).fill()
            return true
        }
        img.isTemplate = true
        return img
    }
}
