<p align="center">
  <img src=".github/assets/logo.jpg" width="96" alt="yaptype logo: a speech bubble with sound bars and a green text cursor">
</p>

<h1 align="center">yaptype</h1>

<p align="center">
  Hold a key, talk, and your words appear in the text box you're typing in, as you speak. Free, open source, and it runs entirely on your Mac.
</p>

<p align="center">
  <a href="https://github.com/albertyu647/yaptype/releases/latest/download/yaptype-1.0.5.dmg"><b>Download for Mac (12 MB)</b></a> ·
  <a href="#install-step-by-step">Install</a> ·
  <a href="#how-it-compares">How it compares</a> ·
  <a href="#architecture">Architecture</a>
</p>

<p align="center">
  <img src=".github/assets/banner.jpg" alt="yaptype: voice goes into an on-device model and lands as text in your text box">
</p>

## Why

There are a lot of speech-to-text apps for the Mac, and plenty of them already run locally. I used Superwhisper, Wispr Flow, Apple's built-in dictation, MacWhisper and Handy before writing this one. If one of them works for you, keep using it.

What I wanted was narrow: hold a key, talk, watch the words land in the box I'm typing in while I'm still talking, have them be right (names and jargon included), and not send my voice anywhere. Each of those apps got part of the way. The cloud ones are accurate, but the audio leaves the Mac and they're a subscription. Most local ones wait until you stop, then paste everything through the clipboard, so you talk blind for 30 seconds and hope. Apple's dictation shows the words live, but in my use it stumbled on names and you can't teach it words. yaptype is my attempt at all of it at once.

<table>
  <tr>
    <td><img src="docs/screenshots/setup-welcome.png" width="400" alt="Setup window, welcome step"></td>
    <td><img src="docs/screenshots/setup-accessibility.png" width="400" alt="Setup window, Accessibility step with numbered instructions"></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/settings-dictionary.png" width="400" alt="Settings, Dictionary tab"></td>
    <td><img src="docs/screenshots/settings-recordings.png" width="400" alt="Settings, Recordings tab with automatic cleanup"></td>
  </tr>
</table>

## What's different

- **Words appear inside the text box while you talk.** yaptype ships a small macOS input method, so your words show as underlined, provisional text right where you're typing, in native apps, Electron apps and Chrome alike. Nothing sits in a separate window, and nothing waits for you to stop.
- **A second pass fixes the live text.** Live text is transcribed phrase by phrase, cut at your pauses. When you let go, yaptype reads the whole recording again and swaps only the words that changed, in one undo step. On my own dictations (57 of them, median 6 seconds each), the final text was in place a median of 0.24 s after letting go (90th percentile 0.33 s). In a small listening test on my recordings, the second pass took word errors from 6.2% to 4.6%.
- **It learns the words you correct.** After a dictation, yaptype keeps watching that text box for a few minutes. If you replace a word it wrote ("Dorvro" → "Darvaro"), it asks whether to add the correction to your dictionary. A spell-checker filter skips typo fixes and rewrites, so it doesn't ask about every edit. Wispr Flow has a similar auto-learn feature, but it runs in the cloud; yaptype does this locally and asks before adding anything.
- **The clipboard is left alone.** Text goes in through the input method, or as typed keys in the few places an input method can't reach. The clipboard is only used as a last resort, for example when you switch apps before the text lands, and yaptype tells you when it does.
- **Spoken punctuation that knows when you're talking about punctuation.** "Is it ready question mark" becomes "Is it ready?". "Add a comma after that" stays as words, and so do "the trial period" and "colon cancer".
- **Smart formatting, with rules instead of an AI rewrite.** "john dot smith at gmail dot com" becomes john.smith@gmail.com, "ten thirty a m" becomes 10:30 AM, "the fifteenth of October" becomes October 15, "forty five seconds" becomes 45 seconds, "Tuesday, no, Wednesday" becomes Wednesday, and "we we should" becomes "we should". Each kind is one general rule over word lists and only fires on clear evidence, so "we met at the office" and "the dot com bubble" stay as said. Across 541 of my own saved dictations it changed 15 spots, all of them correctly, and accuracy on the listening test was unchanged. Each kind has its own switch.
- **Text fits where your cursor is.** Dictate right after a word and yaptype adds the space; after a period it starts with a capital; mid-sentence it starts lowercase (names and "I" keep theirs); dropped into the middle of a sentence, it leaves off the closing period.
- **A dictionary with acoustic boosting.** Names and jargon you add are boosted in the recognizer itself (FluidAudio's vocabulary boosting), and "heard as" spellings are replaced afterwards. It starts with words most people say and models often split: ChatGPT, GitHub, macOS, Claude, YouTube and so on.
- **Your first word isn't cut off.** The microphone starts the instant you press the key, before anything else, and sound that arrives early is held for the dictation. Between dictations it stays on for 30 seconds by default, so the next one starts with no delay and keeps the 0.4 s before you pressed the key, in case you started talking a little early. While it's on, the orange microphone dot shows; nothing is saved. It's skipped for Bluetooth headsets, where an open microphone lowers sound quality, and you can change or turn it off in Settings.
- **Its windows stay out of your way.** The listening bubble and the "add to dictionary?" card avoid the text box, the lines around your cursor, and the mouse pointer.
- **Setup is guided, step by step.** Each permission gets its own page with numbered instructions. The page notices when you've flipped the switch in System Settings and moves on by itself. It ends with a test box where you dictate your first sentence.
- **Recordings are off by default, and capped when on.** They're for comparing models or reporting bugs. When on, audio is stored losslessly compressed (about 3× smaller than WAV, same samples). It's deleted after 7 days, or 30 days for dictations you corrected, and the oldest goes first past a space limit (1 GB by default).
- **It's small.** One native Swift app. On my Mac it uses about 35 MB of memory, plus the speech model loaded on the Neural Engine.

## How it compares

As of December 2026, from each product's own site and docs. Corrections are welcome: open an issue.

| | yaptype | [Superwhisper](https://superwhisper.com) | [Wispr Flow](https://wisprflow.ai) | [Apple Dictation](https://support.apple.com/guide/mac-help/use-dictation-mh40584/mac) | [MacWhisper](https://goodsnooze.gumroad.com/l/macwhisper) | [Handy](https://github.com/cjpais/Handy) |
|---|---|---|---|---|---|---|
| Price | Free | Free tier; Pro $8.49/mo or $249.99 once | Free tier with a weekly cap; Pro $15/mo | Free, built in | Dictation needs Pro, about €59–64 once | Free |
| Open source | Yes, MIT | No | No | No | No | Yes, MIT |
| Speech recognized on your Mac | Always | Local or cloud models | No, cloud only | For supported languages and Macs, else Apple's servers | Yes | Yes |
| Account needed | No | Not stated | Yes | No | No | No |
| Words show while you talk | Yes, in the text box | In its own window (Realtime, Pro) | Inserted when you stop | Yes, in the text box | Not documented | No, after you stop |
| How text gets in | Input method, no clipboard | Clipboard paste, then restored | Clipboard paste, then restored | System text input | Not documented | Clipboard paste, then restored |
| Your own words | Dictionary with acoustic boosting | Vocabulary hints and replacements | Dictionary | No | Custom vocabulary | Custom words |
| Learns from your corrections | Yes, asks first | No | Yes, automatic | No | Not documented | No |
| Spoken punctuation | Yes, ignores "add a comma" | Only through your own replacements | Not documented | Yes | Not documented | No |
| Hold-to-talk key | fn, right ⌥ or right ⌘ | Right ⌘ by default | fn | Press fn (toggle) | Configurable | Configurable, fn works |

What yaptype doesn't do: there's no AI rewriting of your text (Superwhisper, Wispr Flow, MacWhisper and Handy offer that), no file or meeting transcription (MacWhisper's main job), no iPhone or Windows version, and it's built and tested for English only.

## Install, step by step

You need a Mac with Apple silicon (M1 or later) and macOS 15 or later.

1. **Download** [yaptype-1.0.5.dmg](https://github.com/albertyu647/yaptype/releases/latest/download/yaptype-1.0.5.dmg).
2. **Open the file you downloaded** (it's in your Downloads folder). A window shows **yaptype** and an **Applications** folder.
3. **Drag yaptype onto Applications.**
4. **Open your Applications folder and double-click yaptype.**
5. **The first time only, macOS may stop it.** yaptype isn't notarized by Apple, because that needs a paid Apple Developer account. The code is all here to read or build yourself. If you see *"yaptype.app" Not Opened*:
   1. Click **Done**.
   2. Open **System Settings** (Apple menu  → System Settings) and click **Privacy & Security** in the sidebar.
   3. Scroll down to the message *"yaptype.app" was blocked…* and click **Open Anyway**.
   4. Enter your Mac password if asked, then click **Open Anyway** once more.

   Apple explains this in [Open a Mac app from an unknown developer](https://support.apple.com/guide/mac-help/open-a-mac-app-from-an-unknown-developer-mh40616/mac).
6. **Follow the setup window.** It takes about 3 minutes:
   - allow the microphone,
   - turn on yaptype under Accessibility,
   - check your talk key,
   - download the voice model (about 700 MB, once, from Hugging Face),
   - turn on words-as-you-talk: System Settings asks whether yaptype may enable **yaptype live text**, and you click **Enable**,
   - dictate one test sentence.

After that, yaptype sits in the Dock and the menu bar. Hold **fn** in any app, talk, and let go.

**If something goes wrong:**
- **Holding fn opens the emoji picker or switches keyboards.** In System Settings → Keyboard, set **Press 🌐 key to** to **Do Nothing**. Setup checks for this.
- **Your keyboard has no fn key**, which is common on non-Apple keyboards. Pick **Right Option** or **Right Command** in setup or in Settings.
- **Words show in a bubble instead of in the text box.** macOS hasn't allowed yaptype's input method yet. In yaptype's **Settings → General**, click **Turn on** next to *Show words in the text box*, then click **Enable** when System Settings asks. macOS warns that the developer "can access anything you type"; it says that about every input method. yaptype's doesn't receive your key presses. It writes the words you dictate and reads the text around them to notice corrections.
- **A switch is on but nothing happens.** In System Settings → Privacy & Security → Accessibility, select yaptype, click **−**, then run **Settings → Run setup again** in yaptype.

**Uninstall:** quit yaptype from its menu-bar icon, drag it from Applications to the Trash, then delete these folders in your Library:
- `Application Support/yaptype` (your dictionary and settings)
- `Input Methods/YapTypeIM.app`
- `Application Support/FluidAudio/Models` (the voice model, about 700 MB; other apps built on FluidAudio may share it)

## Architecture

```mermaid
flowchart LR
    K[Hold fn] --> M[Microphone<br/>16 kHz]
    M --> S[Pause detector<br/>cuts phrases]
    S --> P[Parakeet on the<br/>Neural Engine]
    P --> C[Cleanup<br/>fillers, punctuation,<br/>dictionary, formatting]
    C --> F[Input method<br/>live underlined text]
    R[Let go] --> W[Whole recording,<br/>one more pass]
    W --> D[Diff: swap only<br/>changed words]
    D --> F
    F --> E[Edit watcher<br/>offers to learn fixes]
```

**An input method, not the clipboard.** macOS input methods (the mechanism behind Chinese and Japanese keyboards) can show provisional text in any text field and replace it freely before committing. yaptype's input method is a "palette" type, so your keyboard layout stays as it is. It gets its text from the app over a local message port. That's what puts live words in Chrome, Slack and native fields without pasting, and lets the final pass replace them as one undoable edit.

**Two passes, because phrases lack context.** Transcribing at each pause keeps the live text quick, but a phrase cut at a pause loses context at its edges. Parakeet is fast enough to re-read the whole recording after you let go, so the final text is the better of the two at almost no wait, and only the words that differ get replaced.

**Parakeet through FluidAudio.** [FluidAudio](https://github.com/FluidInference/FluidAudio) runs NVIDIA's Parakeet TDT models as CoreML on the Neural Engine, which leaves the CPU and GPU free. The default is [Parakeet Ultra](https://huggingface.co/FluidInference/parakeet-ultra-coreml), a post-trained Parakeet TDT 0.6B v3. Parakeet v2 (English, smaller) is the alternative in Settings.

**Learning from edits needs a filter.** People edit dictated text for many reasons. The edit tracker aligns the text you left with what yaptype wrote (longest common subsequence over words) and keeps replacements of 1–3 words that sound like the original. It then drops anything the macOS spell checker calls a typo fix or a normal word swap, so what gets offered looks like a misheard word.

**One permission when macOS allows it.** yaptype first watches the talk key with an event tap that only needs Accessibility, and asks for Input Monitoring only if macOS won't deliver key events that way. The tap runs on its own thread, so a busy app can never delay your typing.

**Privacy by default.** Audio is processed in memory. The log file records permission states and timings, never what you said. Recordings are opt-in and cleaned up automatically.

## Build from source

```sh
git clone https://github.com/albertyu647/yaptype && cd yaptype
./package.sh                 # builds and signs dist/yaptype.app (Swift 6 toolchain, macOS 15+)
open dist/yaptype.app
./dev.sh                     # day to day: build, replace /Applications/yaptype.app and restart it
./make-dmg.sh                # optional: dist/yaptype-1.0.5.dmg (installs dmgbuild into .build/ the first time)

swift build -c release --product edittest && .build/release/edittest   # text, formatting and edit-tracking checks
```

Without the release signing key, `package.sh` signs ad-hoc. The app works the same, but macOS asks for the permissions again after every rebuild, because it ties them to the signature.

Developer flags: `yaptype --simulate clip.wav [--one-stage]` plays a recording through the real dictation code and prints what would be typed. `yaptype --screenshots DIR` saves the window images above. `yapbench` compares models and modes on a set of clips.

## Project structure

```
Sources/YapType/      the app: setup and settings windows, dictation, input-method client, edit watcher
Sources/YapCore/      speech engine, phrase segmenter, text cleanup, spoken punctuation, edit tracker
Sources/YapTypeIM/    the input method that shows live text in other apps' fields
Sources/yapbench/     benchmark: models and live vs final pass on your own clips
Sources/edittest/     checks for edit tracking, spoken punctuation, formatting and panel placement;
                      format-cases.txt is the table of "model writes => yaptype writes" cases
art/                  app icon and the disk image window's background (SVG sources and renders)
package.sh            build and sign the app
dev.sh                build, install over /Applications/yaptype.app and restart (for development)
make-dmg.sh           build the disk image
dmg-settings.py       the disk image window's layout
```

## Tech stack

Swift 6, AppKit and SwiftUI, InputMethodKit, Accessibility API, AVFoundation, CoreML through [FluidAudio](https://github.com/FluidInference/FluidAudio), NVIDIA [Parakeet TDT](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3) models.

## Notes

macOS only turns on a third-party input method after you click Enable in System Settings → Keyboard. That pane keeps its own cached list of installed input methods and doesn't always refresh it, and when the list is stale it drops the request without showing anything (the system log says `Invalid value on inputSourceToBeEnabled`). Before asking, yaptype checks that cache and clears it if yaptype is missing ([FieldWriter.swift](Sources/YapType/FieldWriter.swift)).

MIT license. The speech models are licensed CC BY 4.0 by their authors (NVIDIA, and moondream for Parakeet Ultra) and are downloaded from Hugging Face on first run, not bundled. FluidAudio is Apache 2.0. Not affiliated with Apple, NVIDIA, or any app named above.
