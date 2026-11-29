# MacDictate

**Local, push-to-talk voice dictation for Apple Silicon Macs.** Hold **Ctrl+Option** anywhere on macOS, speak, release — your words are transcribed **100% offline on-device** using NVIDIA Parakeet TDT 0.6B v2 (INT8 ONNX) on Microsoft ONNX Runtime and inserted into whatever app has focus. No cloud account, no API key, no network access, no transcript history, and no audio written to disk.

Companion macOS project to [WinDictate](https://github.com/WebisityStudio/windictate) (Windows).

- **Platform:** Apple Silicon Macs (M1 or newer), macOS 14+
- **Language:** English
- **Engine:** Microsoft ONNX Runtime `1.32.0` (MIT, telemetry explicitly disabled) + NVIDIA Parakeet TDT 0.6B v2 INT8 ONNX (CC-BY-4.0 weights + MIT `onnx-asr` export/preprocessor), verified by SHA-256 on every start
- **UI:** Native AppKit menu bar item (`LSUIElement`), non-activating click-through **Glass Pill** or **Edge Glow** indicator, and native SwiftUI Settings & About windows

---

## Install the finished app on another Mac

You need an **Apple Silicon Mac (M1 or newer)** running **macOS 14 or newer**. Intel Macs are not supported. The finished `MacDictate.app` includes its speech model and runtime, so the person installing it does not need Xcode, Swift, or a separate model download.

1. Obtain the complete `MacDictate.app` bundle from a trusted build. If it arrives in a ZIP, double-click the ZIP in Finder to extract it. Keep the entire `.app` together; do not copy just its executable.
2. Drag `MacDictate.app` into **Applications** in Finder, or into `~/Applications` for your user account. If replacing an existing copy, quit it and move the old copy aside first.
3. Open MacDictate from that installed location. Its waveform icon appears in the menu bar; it does not keep a Dock icon.
4. In MacDictate Settings, allow **Microphone** and **Accessibility**. If macOS asks you to quit and reopen the app, do that. Use **Test microphone** to check the input.
5. Click a text field in an editor, hold **Ctrl+Option**, speak, then release. Press **Esc** (or another key) while holding to cancel.

> **Note on Gatekeeper / notarization:** Locally built copies are ad-hoc signed and **not notarized by Apple**, so a downloaded copy may be blocked on first launch. If you trust the build, try opening it and then use **System Settings → Privacy & Security → Open Anyway** (see [Apple's instructions for opening apps safely](https://support.apple.com/en-gb/102445)).

To share a locally built app with another Mac, right-click `MacDictate.app` in Finder and choose **Compress “MacDictate.app”**. The bundled speech model is ~631 MiB before compression.

---

## Build from source

Requires Xcode or Apple's Command Line Tools (Swift 5.10+), Apple Silicon (`arm64`), Python 3 (for `Info.plist` generation), and local copies of Microsoft ONNX Runtime **1.32.0** and the four pinned Parakeet model files. There are no remote Swift package dependencies and neither build script downloads anything.

1. Clone this repository:

   ```sh
   git clone https://github.com/WebisityStudio/macdictate.git
   cd macdictate
   ```

2. Obtain [Microsoft.ML.OnnxRuntime 1.32.0 from NuGet](https://www.nuget.org/packages/Microsoft.ML.OnnxRuntime/1.32.0). Its `.nupkg` is a ZIP archive—extract it locally and use `runtimes/osx-arm64/native/libonnxruntime.dylib` plus the complete `build/native/include/` directory. *(NuGet is only a convenient source of the native C library; MacDictate does not run .NET.)*
3. Download these four files from the [pinned Parakeet TDT 0.6B v2 ONNX export](https://huggingface.co/istupakov/parakeet-tdt-0.6b-v2-onnx/tree/0bbb45a3365852604aef28b538a8f066f4ccaa85) (exact sizes and SHA-256 hashes are recorded in [`model.json`](model.json)):
   - `nemo128.onnx`
   - `encoder-model.int8.onnx`
   - `decoder_joint-model.int8.onnx`
   - `vocab.txt`
   *(Use the INT8 files, not the full-precision export. Both the build script and the app refuse mismatched sizes or SHA-256 hashes.)*
4. Point the build at those local files, run tests, and build/install `MacDictate.app`:

   ```sh
   export ORT_LIB="$HOME/Developer/onnxruntime-1.32.0/runtimes/osx-arm64/native/libonnxruntime.dylib"
   export ORT_INCLUDE_DIR="$HOME/Developer/onnxruntime-1.32.0/build/native/include"
   export MACDICTATE_MODELS="$HOME/Developer/parakeet-tdt-0.6b-v2"
   ./prepare-runtime.sh
   swift test
   ./build-app.sh --install
   open "$HOME/Applications/MacDictate.app"
   ```

Run `./build-app.sh` without `--install` to build `dist/MacDictate.app` only. Use `MACDICTATE_INSTALL_DIR=/Applications` if you prefer installing system-wide. Existing installations are never overwritten silently.

---

## Features & privacy

- **100% offline & zero network code:** All four model files must pass size and SHA-256 verification before any ONNX session loads. ONNX Runtime telemetry is explicitly disabled; static tests fail if network APIs, model downloaders, transcript history, or audio file writers appear in `Sources/`.
- **In-memory audio, wiped after use:** Microphone PCM is captured at 16 kHz mono float32 in bounded memory, silence-gated and trimmed (200 ms padding), split cleanly at quiet pauses for clips over 90 s (5-minute cap), and zeroed on completion, cancel, or error.
- **Quiet, non-activating UI:** Choose **Glass Pill** (translucent capsule with live waveform and target app name—never the window title) or **Edge Glow**, with eight shortcut presets (`Ctrl+Option`, `Cmd+Option`, `Cmd+Shift`, `Option+Shift`, `Right Option`, `Right Command`, `Right Ctrl`, `Ctrl+Shift`).
- **Safe text insertion & clipboard hygiene:** Captures target app PID and focused Accessibility element at hotkey-down; if focus moves, text goes to a temporary recovery clipboard rather than the wrong app. Paste mode marks writes with `Transient`, `Concealed`, and `AutoGenerated` pasteboard types and restores plain text after 300 ms (or falls back to Unicode typing when the clipboard holds images/files/rich content). Undelivered recovery text and **Copy last dictation** expire after 2 minutes (sleep-aware monotonic clock) and on quit.
- **Deterministic post-processing:** Strips non-speech annotations, unambiguous hesitation fillers (`um`, `uh`, `er`, `erm`), and immediate accidental repeated function words, plus optional user-configured **Custom words** (`GDPR, MacDictate` for exact casing; `heard=written` for whole-word replacements). No generative rewriting.
- **Minimal local storage:** `~/Library/Application Support/MacDictate/` stores only `settings.json` and a bounded operational `macdictate.log` using a fixed enum of event names (no transcripts, audio, or clipboard payloads can be passed to the logger).

---

## Headless verification

Verify the bundled model hashes without requesting Microphone or Accessibility permission:

```sh
dist/MacDictate.app/Contents/MacOS/MacDictate --verify-model
```

Run a real offline transcription check with macOS's built-in voice synthesizer:

```sh
say -v Daniel -o /tmp/macdictate-test.aiff "Please send the quarterly report to the finance team by Friday. Transfer 5,000 pounds to the client's account."
afconvert -f WAVE -d LEI16@16000 -c 1 /tmp/macdictate-test.aiff /tmp/macdictate-test.wav
dist/MacDictate.app/Contents/MacOS/MacDictate --transcribe-wav /tmp/macdictate-test.wav
rm -f /tmp/macdictate-test.aiff /tmp/macdictate-test.wav
```

On Apple Silicon, a 6.9 s spoken fixture transcribes in ~0.14 s (~50× faster than real time) with exact punctuation and currency formatting (`£5,000`).

---

## Licence

MacDictate's source code is released under the **MIT License** — see [`LICENSE`](LICENSE).

- **Microsoft ONNX Runtime 1.32.0:** MIT License
- **NVIDIA Parakeet TDT 0.6B v2 weights:** Creative Commons Attribution 4.0 International (**CC-BY-4.0**), converted and INT8-quantised to ONNX
- **`onnx-asr` ONNX export & `nemo128.onnx` preprocessor:** MIT License

Full attributions and licence texts are in [`Resources/THIRD-PARTY-NOTICES.txt`](Resources/THIRD-PARTY-NOTICES.txt). Model weights, native runtime binaries, and built `.app` bundles are not committed to this repository.
