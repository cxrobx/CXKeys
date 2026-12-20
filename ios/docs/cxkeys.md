# CXKeys

CXKeys is an independent iPhone keyboard fork of [Hex](https://github.com/anomalyco/hex). It includes an optional [Mac library editor](../CXKeysMac/README.md). The Rust desktop app in the rest of the repository is upstream Hex.

## Get started

1. Open CXKeys and run setup. In Settings → General → Keyboard → Keyboards → Add New Keyboard, pick CXKeys. Allow Full Access for dictation, networking, clipboard access and sharing with the app.
2. Switch with the globe key. Choose the full keyboard in the app. A grid opens the tools on narrow keyboards. Wider keyboards show individual tools and a More button if needed. When the Duo keyboard is split, tools sit above the opposite half from suggestions. Turn off **Keep tools beside suggestions** for the previous behavior.
3. Open **Keyboard tools** in CXKeys. In **Toolbar and layout**, drag the tools to reorder them, hide individual buttons, pick key colors and adjust haptics. On the Duo, choose **Folded** for the cover screen or **Unfolded** for the inner screen. **Split** enables a split in landscape. **Automatic** keeps landscape joined and splits only on the upright inner screen. **Joined** turns splitting off in both orientations. Thumb reach pulls the halves toward the middle.
4. In **Snippets, links and clips**, add a trigger such as `zdate` with the body `Today is {date}`. Type the trigger and a space. Other variables include `{time}`, `{datetime}`, `{date:yyyy-MM-dd}` and `{clipboard}`. Folders are available on the keyboard and search is in the app. Quicklinks can be inserted, copied or opened where iOS allows. Save clips explicitly and clear them from the same panel. Saved clips are separate from the upstream experimental clipboard recorder.
5. Select text before using **AI** or **Translate**. Choose a command or target language, check the preview, then tap Apply. **AI → Proofread** checks short English passages offline. It offers individual fixes for repeated words, agreement, common grammar slips, capitalization and punctuation. Tap a fix to skip it. A mid-sentence selection can trigger an unwanted initial capital. If the host changes the field or selection, reopen the tool. Configure your voice and custom commands in **Writing and translation**.
6. To find GIFs, select a query of up to 60 characters or choose a suggested topic. Tap the topic to send it to Wikimedia Commons. Visible results loop automatically when iOS allows animated images. Use the play/pause button above the topics to change playback. Tap any preview, even while paused, to copy the original GIF and paste it into the receiving app. Share link also offers the file page with licensing and attribution information. Results are limited to 3 MB per GIF. Previews of GIFs larger than 512 × 512 pixels in total area loop up to the first 36 frames to limit keyboard memory use.
7. To share the library with your Mac, turn on **Mac and iCloud** on iPhone and **Settings** in the Mac app, using the same iCloud account. Reopen the iPhone app after editing clips on the keyboard. Saved clips need a separate opt-in on both devices.

## Predictions and vocabulary

Open **Keyboard tools → Predictions and vocabulary**. Balanced keeps the original correction behavior. Conservative automatically fixes fewer typos. Assertive tries more near misses on unknown words. Suggest only keeps fixes available to tap. Explicit shortcuts and snippets can still expand.

- Hold a prediction and confirm **Never suggest**. Restore individual entries or the whole list in **Hidden suggestions**. You can still type a hidden word yourself.
- Hold your own spelling and confirm **Add to vocabulary**, or add terms in **Shared vocabulary**. Repeated manual corrections can appear for review. Only spellings you add enter the shared list. The keyboard uses these terms for typing and swiping. Turn on **Use in dictation** to apply them to transcripts too.
- **Personal phrases** is off by default. With **Learn how I type** enabled, it learns sequences of up to four words in ordinary text fields. For example, after typing “see you tomorrow morning” in two messages, typing “see you ” can offer “tomorrow morning”. Tap a suggestion to insert it. Secure fields, addresses, web searches and pasted text do not teach the phrase model. It stores up to 4,096 salted hashes of one-off sequences and up to 2,000 repeated patterns with words, split by language. Clearing phrase history keeps your saved vocabulary, snippets and hidden entries. Deleting learned data in Typing insights also clears phrase history. Hidden suggestions and learned phrases are excluded from CXKeys iCloud sync.

### How we check typing changes

Run `AutocorrectBenchmarkTests` on the same simulator runtime before and after a change. The seeded test checks the word committed on Space, the top three choices, clean inputs (including URLs and email fields), and typing the same word again after undo. It times the simulated Space tap. The build 3 baseline and build 4 development run with Balanced selected and phrase learning off both scored 1,036/1,050 on the first choice and 1,040/1,050 in the top three. Both kept all 1,050 clean inputs and passed 80/80 retype cases. These simulator numbers do not measure personal phrase recall or physical-device latency.

`CXPhraseTests` replays typed messages with isolated storage. `CXLayoutPreferencesTests` mounts the keyboard at 390, 466, 669 and 951 points and checks which controls receive taps. The UI suite uses fixture text to test the tools, proofreader and settings. To include the optional neural tests, export `TEST_RUNNER_HEX_TYPING_LM_DIR` pointing at a folder with the compiled HexTypingLM model and tokenizer before running the HEXMobile test scheme.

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
