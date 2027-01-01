<p align="center"><img src="Ink.png" width="96" alt="Ink speech bubble"></p>

<h1 align="center">Ink for macOS</h1>

<p align="center">Select a sentence. See the translation right below it, on your Mac.</p>

<p align="center">
  <a href="https://skillissuelab.com/ink.html"><strong>Download Ink</strong></a> ·
  <a href="https://skillissuelab.com/ink.html#demo">Watch the full demo</a> ·
  <a href="#build">Build from source</a>
</p>

<p align="center">
  <a href="https://skillissuelab.com/ink.html#demo"><img src="Ink-demo.gif" width="900" alt="Selecting an English sentence and clicking Ink to see translations in Vietnamese, French, Japanese, Italian and German."></a>
</p>

Ink uses Apple’s on-device language model and a native [Blood](https://github.com/anomalyco/blood) window, with Swift handling macOS integration and settings. Arabic, Finnish, Hebrew, Hindi, Indonesian, Malay, Polish, Russian, Thai and Ukrainian use Apple Translation and require both languages to be downloaded on your Mac.

**Requires** Apple silicon, macOS 27 or later and Apple Intelligence enabled with the model downloaded.

## Updates

Switch between light and dark in **Settings**. Ink remembers the choice for the translator, settings and selection popup. A red and white pixel wave reveals the new theme. Enable Reduce Motion in macOS for instant switching. Turn on **Open at Login** to launch Ink when you sign in to macOS.

Watch the [translation popup in action](https://skillissuelab.com/ink.html#popup). A crimson wave moves while Ink translates, then the result fades in.

Install the latest version manually if you’re using 1.0 or 1.1. From 1.1.1 onward, Settings checks for updates when first opened and offers **Check for Updates**. Sparkle verifies signed update archives before installation. If the feed is unavailable, Ink checks the public GitHub release version. Update checks send no selected text. Ad hoc builds may require renewed Accessibility approval.

## Get started

1. Open the DMG, drag Ink to Applications, then launch it from Applications. This preview is ad hoc signed and has no Apple notarization. Gatekeeper may block it. You can also build from source below.
2. Choose **INK → Settings** in the menu bar. Pick a language and either **Show icon first** or **Translate immediately**. Click **‹ Translate** to return in the same window.
3. Choose **Open Accessibility…**, drag the guide’s Ink icon into the Accessibility list and turn on Ink. Alternatively, click **+** and select `/Applications/Ink.app`. If `INK !` persists after an update, remove the old entry with **−** and add the new copy. Reopen the guide from **Ink → Settings → Setup guide**. Choose **Not now** to use paste or clipboard translation without granting access.
4. Select a passage in another app. If the app hides its selection, copy the passage and press **Control + Option + Command + T** or use **INK → Translate Clipboard**.

<img src="Settings-preview.png" width="560" alt="Ink settings with language, popup modes, clipboard shortcut and Accessibility status">

## Privacy and limits

Accessibility is a broad macOS permission. When selection detection is enabled, Ink observes mouse and keyboard events and requests selected text from the active app. Icon mode reads the selection before you click; immediate mode also starts translation. You can pause detection in Settings and still use Paste or Services.

Ink keeps the current text in memory, saves preferences locally, and has no translation server or history database. The clipboard is read on request. The input limit is 6,000 UTF-8 bytes. Model output can contain errors.

## Build

The first build downloads and verifies Sparkle 2.11.2.

Use an Apple silicon Mac with Xcode 27 and [Blood 0.0.28](https://github.com/anomalyco/blood/releases/tag/v0.0.28) on your PATH. Alternatively, set `BLOOD` to the absolute path of the compiler.

```sh
bash build.sh
open dist/Ink.app
```

Run `blood check`, `blood lint`, and `blood test --engine vm` from `ink/`. For the integration tests, quit Ink first and run these commands from the repository root:

```sh
mkdir -p .toolchain
swiftc Bridge.swift Selection.swift Settings.swift TestBridge.swift -o .toolchain/test-bridge
.toolchain/test-bridge
```

The tests open sample windows and exercise the local model. The cross-process selection check runs only when the test host has Accessibility access. Blood’s license and dependency notices are in [notices](notices/).
