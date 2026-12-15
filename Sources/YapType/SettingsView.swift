import AppKit
import SwiftUI
import YapCore

enum SettingsTab: String { case general, dictionary, recordings, about }

let repoURL = URL(string: "https://github.com/albertyu647/yaptype")!

struct SettingsView: View {
    @ObservedObject var state: AppState
    @State var tab: SettingsTab
    var runSetup: () -> Void

    var body: some View {
        TabView(selection: $tab) {
            GeneralTab(state: state, runSetup: runSetup).tabItem { Label("General", systemImage: "gearshape") }.tag(SettingsTab.general)
            DictionaryTab(state: state).tabItem { Label("Dictionary", systemImage: "character.book.closed") }.tag(SettingsTab.dictionary)
            RecordingsTab(state: state).tabItem { Label("Recordings", systemImage: "waveform") }.tag(SettingsTab.recordings)
            AboutTab().tabItem { Label("About", systemImage: "info.circle") }.tag(SettingsTab.about)
        }
        .padding(12)
        .frame(width: 620, height: 560)
        .tint(brand)
    }
}

struct GeneralTab: View {
    @ObservedObject var state: AppState
    var runSetup: () -> Void
    @AppStorage(Settings.Key.inFieldText) private var inField = true
    @AppStorage(Settings.Key.finalCheck) private var finalCheck = true
    @AppStorage(Settings.Key.keepMicReady) private var keepMicReady = 30.0
    @AppStorage(Settings.Key.voiceCommands) private var voiceCommands = true
    @AppStorage(Settings.Key.removeFillers) private var removeFillers = true
    @AppStorage(Settings.Key.formatAddresses) private var formatAddresses = true
    @AppStorage(Settings.Key.formatTimes) private var formatTimes = true
    @AppStorage(Settings.Key.formatNumbers) private var formatNumbers = true
    @AppStorage(Settings.Key.formatDates) private var formatDates = true
    @AppStorage(Settings.Key.formatCorrections) private var formatCorrections = true
    @AppStorage(Settings.Key.formatRepeats) private var formatRepeats = true
    @AppStorage(Settings.Key.dateStyle) private var dateStyle = DateStyle.monthDay.rawValue
    @AppStorage(Settings.Key.learnFromEdits) private var learn = true
    @AppStorage(Settings.Key.model) private var model = ModelChoice.parakeetUltra.rawValue
    @State private var atLogin = Permissions.opensAtLogin

    var body: some View {
        Form {
            Section {
                Picker("Hold this key to talk", selection: Binding(get: { state.talkKey }, set: { state.talkKeyChanged($0) })) {
                    ForEach(TalkKey.allCases) { Text($0.longName).tag($0) }
                }
                if state.talkKey == .fn && state.globeAction != 0 && state.globeAction != nil {
                    Text("Your 🌐 key is set to “\(Permissions.globeKeyActionName)”, which pops up when you talk. In Keyboard settings, set “Press 🌐 key to” to “Do Nothing”.")
                        .font(.callout).foregroundStyle(.orange)
                    Button("Open Keyboard settings") { Permissions.open(.keyboard) }
                }
                toggle("Show words in the text box while I talk", $inField,
                       "Off: words show in a small bubble, and are typed each time you pause.")
                    .onChange(of: inField) { _, on in state.liveTextChanged(on) }
                if inField && !state.liveText {
                    HStack {
                        Text(state.liveTextPending
                             ? "Waiting for you to click Enable in System Settings. Until then, words show in the bubble."
                             : "macOS hasn't allowed this yet, so words show in the bubble.")
                            .font(.callout).foregroundStyle(.orange)
                        Spacer()
                        Button(state.liveTextPending ? "Ask again" : "Turn on") { state.requestLiveText() }
                    }
                }
                toggle("Double-check when I let go", $finalCheck,
                       "Reads the whole recording once more and fixes words the live pass got wrong. Slightly more accurate.")
                Picker(selection: $keepMicReady) {
                    Text("Off").tag(0.0)
                    Text("15 seconds").tag(15.0)
                    Text("30 seconds").tag(30.0)
                    Text("1 minute").tag(60.0)
                    Text("5 minutes").tag(300.0)
                } label: {
                    Text("Keep the microphone ready after talking")
                    Text("The next dictation then starts instantly and keeps your first word, even if you start talking as you press the key. The microphone dot stays on meanwhile; nothing is recorded or saved. Not used with Bluetooth headsets, where it would lower the sound quality.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            } header: { Text("Talking") }

            Section {
                toggle("Spoken punctuation", $voiceCommands,
                       "Say “comma”, “period”, “question mark”, “exclamation mark”, “colon”, “semicolon”, “dot dot dot”, or “open quote” … “close quote”.")
                toggle("Remove “um” and “uh”", $removeFillers, nil)
                toggle("Offer to remember words I correct", $learn,
                       "When you fix a word yaptype wrote, it asks whether to add it to your dictionary.")
            } header: { Text("Text") }

            Section {
                toggle("Emails and web addresses", $formatAddresses,
                       "“john dot smith at gmail dot com” → john.smith@gmail.com, “example dot com slash pricing” → example.com/pricing")
                toggle("Numbers", $formatNumbers,
                       "“forty five seconds” → 45 seconds, “seven percent” → 7%. Numbers under ten stay as words unless a unit follows.")
                toggle("Times", $formatTimes, "“ten thirty a m” → 10:30 AM")
                toggle("Dates", $formatDates, nil)
                if formatDates {
                    Picker("Write dates as", selection: $dateStyle) {
                        Text("October 15, 2026").tag(DateStyle.monthDay.rawValue)
                        Text("15 October 2026").tag(DateStyle.dayMonth.rawValue)
                    }
                }
                toggle("Fix it when I correct myself", $formatCorrections,
                       "“Tuesday, no, Wednesday” → Wednesday. Also “sorry”, “actually”, “I mean”, between two days, dates, times or numbers.")
                toggle("Remove words I say twice by accident", $formatRepeats, "“we we should” → we should")
            } header: { Text("Smart formatting") }

            Section {
                Toggle("Open yaptype when I log in", isOn: $atLogin)
                    .onChange(of: atLogin) { _, on in Permissions.setOpensAtLogin(on) }
                Picker("Voice model", selection: $model) {
                    ForEach(ModelChoice.offered, id: \.rawValue) { m in
                        Text(m == .parakeetUltra ? "\(m.displayName) (recommended)" : "\(m.displayName), smaller").tag(m.rawValue)
                    }
                }
                .onChange(of: model) { _, _ in state.modelChanged() }
                modelStatus
                Button("Run setup again…") { runSetup() }
            } header: { Text("App") }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder private var modelStatus: some View {
        switch state.model {
        case .downloading(let f): ProgressView(value: f) { Text("Downloading the voice model… \(Int(f * 100))%").font(.callout) }
        case .preparing: Text("Getting the voice model ready…").font(.callout).foregroundStyle(.secondary)
        case .failed(let why): Text(why).font(.callout).foregroundStyle(.orange)
        case .missing: Button("Download the voice model") { state.downloadModel() }
        case .ready: EmptyView()
        }
    }

    private func toggle(_ title: String, _ value: Binding<Bool>, _ note: String?) -> some View {
        Toggle(isOn: value) {
            Text(title)
            if let note { Text(note).font(.callout).foregroundStyle(.secondary) }
        }
    }
}

struct DictionaryTab: View {
    @ObservedObject var state: AppState
    @State private var word = ""
    @State private var heard = ""
    @State private var search = ""
    @FocusState private var wordFocused: Bool

    private var shown: [Int] {
        state.wordList.indices.filter {
            search.isEmpty || state.wordList[$0].output.localizedCaseInsensitiveContains(search)
                || state.wordList[$0].spokenForms.contains { $0.localizedCaseInsensitiveContains(search) }
        }.reversed()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Words yaptype should always spell your way: names, brands, jargon. If it keeps writing something else instead, put that under “Heard as”.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField("Word, e.g. Kubernetes", text: $word).focused($wordFocused)
                TextField("Heard as (optional), e.g. cooper netties", text: $heard)
                Button("Add") { add() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).disabled(word.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .textFieldStyle(.roundedBorder)
            .onSubmit { add() }
            HStack {
                Text("\(state.wordList.count) words · changes work right away").font(.callout).foregroundStyle(.secondary)
                Spacer()
                TextField("Search", text: $search).textFieldStyle(.roundedBorder).frame(width: 160)
            }
            List {
                HStack {
                    Text("Word").frame(width: 170, alignment: .leading)
                    Text("Heard as")
                    Spacer()
                }
                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(shown, id: \.self) { i in
                    HStack {
                        Text(state.wordList[i].output).fontWeight(.medium).frame(width: 170, alignment: .leading).lineLimit(1)
                        Text(state.wordList[i].spokenForms.joined(separator: ", ")).foregroundStyle(.secondary).lineLimit(1)
                        Spacer()
                        Button { remove(i) } label: { Image(systemName: "minus.circle.fill").foregroundStyle(.secondary) }
                            .buttonStyle(.plain).help("Remove \(state.wordList[i].output)")
                    }
                }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))
        }
        .padding(8)
    }

    private func add() {
        let w = word.trimmingCharacters(in: .whitespaces)
        guard !w.isEmpty else { return }
        let forms = heard.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var list = state.wordList
        if let i = list.firstIndex(where: { $0.output == w }) {
            for f in forms where !list[i].spokenForms.contains(f) { list[i].spokenForms.append(f) }
        } else {
            list.append(WordListEntry(output: w, spokenForms: forms))
        }
        state.wordListChanged(list)
        word = ""; heard = ""; wordFocused = true
    }

    private func remove(_ i: Int) {
        var list = state.wordList
        list.remove(at: i)
        state.wordListChanged(list)
    }
}

struct RecordingsTab: View {
    @ObservedObject var state: AppState
    @AppStorage(Settings.Key.saveRecordings) private var keep = false
    @AppStorage(Settings.Key.recordingLimitMB) private var limit = 1000
    @State private var confirmDelete = false

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $keep) {
                    Text("Keep recordings of my dictations")
                    Text("For comparing models or reporting a problem. Off unless you turn it on. Recordings never leave this Mac.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("So recordings can't fill your disk, yaptype deletes old audio by itself:")
                    Text("• after 7 days\n• after 30 days if you corrected that dictation (those are the useful ones)\n• oldest first, whenever recordings go over the limit below")
                        .foregroundStyle(.secondary)
                    Text("Audio is compressed without losing anything. The text of each dictation is tiny and stays until you delete it.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                Picker("Space limit", selection: $limit) {
                    Text("250 MB").tag(250)
                    Text("1 GB").tag(1000)
                    Text("5 GB").tag(5000)
                }
            } header: { Text("Automatic cleanup") }
            Section {
                LabeledContent("Using", value: "\(ByteCountFormatter.string(fromByteCount: state.usage.bytes, countStyle: .file)) for \(state.usage.count) dictation\(state.usage.count == 1 ? "" : "s")")
                HStack {
                    Button("Show in Finder") { NSWorkspace.shared.open(Settings.recordingsDir) }
                    Spacer()
                    Button("Move all recordings to the Trash…", role: .destructive) { confirmDelete = true }
                        .disabled(state.usage.count == 0)
                }
            } header: { Text("On this Mac") }
        }
        .formStyle(.grouped)
        .onAppear { state.refreshUsage() }
        .onChange(of: limit) { _, mb in
            DispatchQueue.global(qos: .utility).async {
                Recordings.enforceLimits(limitMB: mb)
                DispatchQueue.main.async { state.refreshUsage() }
            }
        }
        .confirmationDialog("Move all \(state.usage.count) recordings to the Trash?", isPresented: $confirmDelete) {
            Button("Move to Trash", role: .destructive) {
                try? Recordings.deleteAll()
                state.refreshUsage()
            }
        } message: {
            Text("Their audio and text go to the Trash. Your dictionary and settings stay.")
        }
    }
}

struct AboutTab: View {
    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96)
            Text("yaptype").font(.system(size: 26, weight: .bold, design: .rounded))
            Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?")")
                .foregroundStyle(.secondary)
            Text("Talk, and it types. Free and open source.\nSpeech recognition runs on this Mac: nothing you say is sent anywhere.")
                .multilineTextAlignment(.center)
            HStack {
                Link("Website and source code", destination: repoURL)
                Text("·").foregroundStyle(.secondary)
                Link("Report a problem", destination: repoURL.appendingPathComponent("issues"))
                Text("·").foregroundStyle(.secondary)
                Button("Show log file") { NSWorkspace.shared.activateFileViewerSelecting([YapLog.url]) }.buttonStyle(.link)
            }
            Spacer()
            Text("Speech model: NVIDIA Parakeet (CC BY 4.0), run with FluidAudio (Apache 2.0). The log file never contains what you said.")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding()
        .frame(maxWidth: .infinity)
    }
}
