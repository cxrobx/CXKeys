# CXKeys

CXKeys is an independent iPhone keyboard fork of [Hex](https://github.com/anomalyco/hex). It includes an optional [Mac library editor](../CXKeysMac/README.md). The Rust desktop app in the rest of the repository is upstream Hex.

## Get started

1. Open CXKeys and run setup. In Settings → General → Keyboard → Keyboards → Add New Keyboard, pick CXKeys. Allow Full Access for dictation, networking, clipboard access and sharing with the app.
2. Switch with the globe key. Choose the full keyboard in the app. The tool row appears in an empty field and between words. A correction, paste offer or dictation notice can take its place. Select text in the host app to bring back the tools for that selection.
3. Open **Keyboard tools** in CXKeys. In **Toolbar and layout**, drag the tools to reorder them, hide individual buttons, pick key colors and adjust haptics. The Duo has separate split modes for the cover and the inner display. Thumb reach pulls the halves toward the middle. A narrow portrait cover always stays joined.
4. In **Snippets, links and clips**, add a trigger such as `zdate` with the body `Today is {date}`. Type the trigger and a space. Other variables include `{time}`, `{datetime}`, `{date:yyyy-MM-dd}` and `{clipboard}`. Folders are available on the keyboard and search is in the app. Quicklinks can be inserted, copied or opened where iOS allows. Save clips explicitly and clear them from the same panel. Saved clips are separate from the upstream experimental clipboard recorder.
5. Select text before using **AI** or **Translate**. Choose a command or target language, check the preview, then tap Apply. If the host changes the field or selection, reopen the tool. Configure your voice and custom commands in **Writing and translation**.
6. To find GIFs, select a query of up to 60 characters or choose a suggested topic. Tap the topic to send it to Wikimedia Commons. Tap a still preview to copy the animated file and paste it into the receiving app. Share link also offers the file page with licensing and attribution information. Results are limited to small animations.
7. To share the library with your Mac, turn on **Mac and iCloud** on iPhone and **Settings** in the Mac app, using the same iCloud account. Reopen the iPhone app after editing clips on the keyboard. Saved clips need a separate opt-in on both devices.

## Parakeet Ultra

Open CXKeys after upgrading from the personal build. The App Group build imports missing preferences and library entries once and selects **Parakeet Ultra** if there is no prior shared model choice. In **Settings → Dictation**, enable **Speech model in keyboard** and choose **Parakeet Ultra** for 25 languages or **Parakeet V2** for English. The app and keyboard share one download. If the model is missing, open CXKeys on Wi-Fi to let it download.

Allow Full Access, open the keyboard in a text field and leave it visible during the first compilation. Return to Dictation settings to check for **Ready in the keyboard**. Apple Speech covers preparation, unsupported languages and low memory. Turn off the separate Labs two-language mode to use Ultra for multilingual dictation. An authenticated writing endpoint may need its token saved again because the App Group build uses a different Keychain group.

## Data and providers

Audio processing stays on device. The keyboard uses Apple Intelligence when available and Apple Translation for installed language pairs. In Automatic mode a configured HTTPS endpoint can receive selected text and instructions when the device model is unavailable. Choose **On this iPhone** to keep writing local. To use a Mac or cloud model, enter the HTTPS base URL (including the API path, usually `/v1`) and model of an OpenAI-compatible chat completions server. Use a private, authenticated endpoint. Tokens are bound to the configured URL in the device Keychain. Test endpoint uses a fixed sample sentence. CXKeys does not install or expose a model server.

iCloud key-value sync is off by default. It covers snippets, links, custom commands and vocabulary. It excludes model credentials, transcripts, audio, typing logs and the current pasteboard. Syncing saved clips can transfer sensitive text. Turning off sync stops updates and does not erase copies already saved elsewhere.

## Build profiles

Generate with XcodeGen in `ios`. Select your development team for device builds. The host and extensions use the original internal target names so shared tests and imports stay compatible.

- Standard builds use `group.com.cx.cxkeys`. Assign it to `com.cx.cxkeys` and `com.cx.cxkeys.keyboard` in the Apple Developer portal. This profile supports the shared Parakeet and typing model directories and the warm dictation session.
- Pass `CX_PROFILE=CX_PERSONAL` to xcodebuild for a personal install without a shared filesystem. The host publishes preferences as it leaves the foreground. With Full Access the keyboard reloads them when shown. Saved clips and access reports use separate device-only Keychain items. Inline dictation on iOS 26+ uses Apple Speech unless you include Parakeet V2 as described below. Shared downloaded models, cross-process typing history and warm-session handoff are unavailable. The Mac companion shares the host's iCloud store in either profile.

Run the CXKeys tests with the HEXMobile scheme, including CXKeysUITests and the CX-prefixed HEXMobileTests classes. The Mac sync checks run with `CXKeysMac/scripts/test.sh`. Real-device checks include microphone permissions, dictation, host-app text handling, GIF pasting, Keychain sharing and two-device iCloud delivery.


## Offline English dictation on the personal profile

The optional personal build embeds one read-only copy of [FluidInference’s Core ML conversion](https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v2-coreml) of NVIDIA Parakeet V2 in the keyboard. This adds about 464 MB to the installation. The weights stay outside Git. The app can read its embedded keyboard bundle, so it does not need another English download. The standard App Group profile continues to use downloadable models.

From the iOS directory, choose a model cache outside the checkout and run the following commands. The fetcher pins a revision and checks each file. Xcode verifies the staged files offline before signing.

```sh
model="$HOME/Library/Caches/CXKeys/ParakeetV2"
python3 scripts/cx-parakeet.py "$model"
xcodegen generate
xcodebuild -project HEXMobile.xcodeproj -scheme HEXMobile -destination 'generic/platform=iOS' \
  CX_PROFILE=CX_PERSONAL CX_PARAKEET_DIR="$model" DEVELOPMENT_TEAM="$TEAM_ID" build
```

Allow Full Access, choose English and turn on **Settings → Dictation → Speech model in keyboard**. Open the keyboard in a text field and leave it visible for the first compilation. Return to CXKeys to check for **Ready in the keyboard**. The keyboard sends its load status and memory measurements to the app through a device-only Keychain item. Apple Speech handles dictation during compilation, when the keyboard lacks memory, when the Neural Engine cannot run the model, and for unsupported languages. Disabling the switch stops use of the bundled model. The signed copy remains until the build is replaced or uninstalled.
